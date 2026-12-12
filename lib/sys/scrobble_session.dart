// The service-independent half of scrobbling: one player emission handled at
// a time, one play tracked across pauses and seeks, and one submission
// retried a bounded number of times. Last.fm and ListenBrainz differ only in
// what they send, which [ScrobbleSession] leaves to them.

import 'dart:async';

import 'package:flutter/foundation.dart' show ChangeNotifier;
import 'package:nixietube/core/models/models.dart' show Track;
import 'package:nixietube/core/player/player_state.dart' show PlayerState;

/// Minimum track length worth scrobbling, in seconds (the services' rule).
const minScrobbleDurationSec = 30;

/// Scrobble once playback passes this many seconds regardless of track length.
const scrobbleCapSec = 240;

/// Backward seek that counts as a restarted play rather than a position update.
const seekBackToleranceMs = 2000;

/// How many times one play may try to submit a scrobble before giving up.
const maxScrobbleAttempts = 3;

/// Playback that must pass before a refused scrobble is tried again. The
/// threshold stays true for the rest of the track, so retrying on every
/// emission would send one request every 500 ms for as long as it plays.
const scrobbleRetryDelayMs = 20000;

/// One play's scrobble bookkeeping, reset on every new track or restart.
class ScrobbleProgress {
  /// The track this bookkeeping belongs to, or null before anything played.
  String? videoId;

  /// The play's start as Unix seconds, which is the timestamp the scrobble
  /// reports.
  int startEpochSec = 0;

  /// The position the engine last reported, in milliseconds, which is what a
  /// backwards jump is measured against.
  int lastPositionMs = 0;

  /// Whether the scrobble for this play has already been accepted.
  bool scrobbled = false;

  /// Submissions this play has already failed.
  int failures = 0;

  /// Position the next submission may be tried at, after a failure.
  int retryAtMs = 0;

  /// Whether "now playing" has gone out for this play. A restored session
  /// emits its track paused, so the announcement waits for the first
  /// audible emission instead of being lost.
  bool announced = false;

  /// Starts the bookkeeping over: a new track, or the same one restarted.
  void restart(String? videoId, int startEpochSec) {
    this.videoId = videoId;
    this.startEpochSec = startEpochSec;
    lastPositionMs = 0;
    scrobbled = false;
    failures = 0;
    retryAtMs = 0;
    announced = false;
  }
}

/// The shared scrobble pipeline: a [ChangeNotifier] whose subclass says how to
/// reach its service.
///
/// It owns the emission queue and the per-play bookkeeping; the subclass owns
/// the payload ([announce] and [submit]).
abstract class ScrobbleSession extends ChangeNotifier {
  final ScrobbleProgress _progress = ScrobbleProgress();

  /// The newest emission waiting to be handled.
  ///
  /// Emissions arrive twice a second and each one may wait on an HTTP round
  /// trip, so only the latest is kept: serialising them one by one let a
  /// stalled request build a backlog of positions (and delayed the scrobble
  /// behind it by the whole stall).
  PlayerState? _pending;

  /// Set while [_drain] is running; every emission that arrives meanwhile
  /// shares it, so two emissions can never both send the same play.
  Completer<void>? _drain;

  /// Whether the integration can send at all: enabled and authenticated.
  bool get readyToSend;

  /// Tells the service [track] is the one playing.
  Future<void> announce(Track track);

  /// Submits one play of [track], which started at [timestampSec] and lasts
  /// [durationSec]. Returns whether the service took it.
  Future<bool> submit(
    Track track, {
    required int timestampSec,
    required int durationSec,
  });

  /// Called after a refused submission, with the attempt count: the service
  /// may log it. Nothing to do by default.
  void onScrobbleFailed(Track track, int failures) {}

  /// Hands one player emission over to be handled: a now-playing update on a
  /// new track, one scrobble per play once the threshold is passed.
  ///
  /// Only the newest emission is kept while an earlier one is still being
  /// handled, and the returned future completes once that queue has drained,
  /// so two emissions can never send the same play twice.
  Future<void> update(PlayerState s) {
    _pending = s;
    final running = _drain;
    if (running != null) return running.future;
    final completer = Completer<void>();
    _drain = completer;
    unawaited(_drainStates(completer));

    return completer.future;
  }

  Future<void> _drainStates(Completer<void> completer) async {
    try {
      while (true) {
        final next = _pending;
        if (next == null) return;
        _pending = null;
        try {
          await _handleState(next);
        } on Object catch (_) {
          // One failed emission must not stall the ones behind it.
        }
      }
    } finally {
      if (identical(_drain, completer)) _drain = null;
      if (!completer.isCompleted) completer.complete();
    }
  }

  /// Routes one player emission to a track start or a progress update.
  Future<void> _handleState(PlayerState s) async {
    final progress = _progress;
    final track = s.current;
    final videoId = track?.videoId;
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    if (videoId == null || videoId != progress.videoId) {
      progress.restart(videoId, nowSec);
      // A restored session emits the track it was left on with the player
      // paused: announcing it would show "now playing" for a song the user
      // never started.
      if (videoId != null && track != null && readyToSend && s.playing) {
        progress.announced = true;
        await announce(track);
      }

      return;
    }
    if (track == null) {
      progress.lastPositionMs = s.positionMs;

      return;
    }
    // The same track can start over (repeat-one, a seek to the top, the
    // first row again), which is a new play even when the previous one was
    // already scrobbled: this has to run before the scrobbled latch.
    if (s.positionMs < progress.lastPositionMs - seekBackToleranceMs) {
      progress.restart(videoId, nowSec);
      if (readyToSend && s.playing) {
        progress.announced = true;
        await announce(track);
      }
      progress.lastPositionMs = s.positionMs;

      return;
    }
    // The first audible emission of a restored session announces the track:
    // the restore itself came in paused, so nothing was sent then, and
    // without this the song you resumed was never shown as playing.
    if (readyToSend && s.playing && !progress.announced) {
      progress.announced = true;
      await announce(track);
    }
    if (readyToSend && !progress.scrobbled) {
      await _handleProgress(s, track);
    }
    progress.lastPositionMs = s.positionMs;
  }

  /// Scrobbles once playback passes the threshold.
  Future<void> _handleProgress(PlayerState s, Track track) async {
    final progress = _progress;
    var durationSec = track.durationSec;
    if (durationSec <= 0) {
      final fromState = s.durationMs ~/ 1000;
      durationSec = fromState > 0 ? fromState : 0;
    }
    if (durationSec <= 0) return;
    if (durationSec <= minScrobbleDurationSec) return;
    final half = durationSec * 1000 ~/ 2;
    final thresholdMs = half < scrobbleCapSec * 1000
        ? half
        : scrobbleCapSec * 1000;
    if (!s.playing || s.positionMs < thresholdMs) return;
    if (progress.failures >= maxScrobbleAttempts) return;
    if (s.positionMs < progress.retryAtMs) return;
    final ok = await submit(
      track,
      timestampSec: progress.startEpochSec,
      durationSec: durationSec,
    );
    if (ok) {
      progress.scrobbled = true;

      return;
    }
    progress.failures++;
    progress.retryAtMs = s.positionMs + scrobbleRetryDelayMs;
    onScrobbleFailed(track, progress.failures);
  }
}
