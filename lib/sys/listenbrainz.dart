// ListenBrainz scrobbling over the submit-listens API: a user token from
// listenbrainz.org/settings, now-playing updates on track start, and one
// scrobble per play once the standard threshold is reached (half the track
// or 4 minutes, tracks over 30 seconds). The token lives in the platform
// secret store via [SysConfig].

import 'dart:async';
import 'dart:convert' show jsonEncode;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show ChangeNotifier;

import 'package:nixietube/core/models/models.dart' show Track;
import 'package:nixietube/core/player/player_state.dart' show PlayerState;
import 'package:nixietube/sys/http_client.dart' show newResilientClient;
import 'package:nixietube/sys/lastfm.dart'
    show
        ScrobbleProgress,
        cleanScrobbleTitle,
        lastfmArtistName,
        maxScrobbleAttempts,
        minScrobbleDurationSec,
        scrobbleCapSec,
        scrobbleRetryDelayMs,
        seekBackToleranceMs;
import 'package:nixietube/sys/sys_config.dart' show SysConfig;
import 'package:nixietube/sys/version.dart' show appVersion;

/// ListenBrainz listens endpoint.
const listenBrainzSubmitUrl = 'https://api.listenbrainz.org/1/submit-listens';

/// The 2xx window: ListenBrainz answers 200 when it accepted the listen.
const _httpOkFirst = 200;
const _httpOkLimit = 300;

/// User-Agent sent with ListenBrainz calls.
const _listenBrainzUserAgent =
    'NixieTube/$appVersion (https://github.com/TheTinkerersHaven/NixieTube)';

/// ListenBrainz client: now-playing updates and scrobbles.
///
/// The user token comes from Settings (stored in the secret store); all
/// network use is opt-in via `SysConfig.listenbrainzEnabled`. A
/// [ChangeNotifier] so the Settings card can watch [status].
class ListenBrainzService extends ChangeNotifier {
  /// Creates the client over [config] and reads its status from it at
  /// once; `dio` is the seam a test hands its own client to.
  ListenBrainzService({required this.config, Dio? dio})
    : _dio = dio ?? newResilientClient() {
    refreshStatus();
  }

  /// The settings the token and the opt-in toggle are read from; written
  /// only to clear the token on sign-out.
  final SysConfig config;
  final Dio _dio;
  final ScrobbleProgress _progress = ScrobbleProgress();

  String _status = 'disabled';

  /// Watches one player emission: now-playing on each new track, one
  /// scrobble per play once the standard threshold passes.
  /// The newest emission waiting to be handled; see the Last.fm service for
  /// why only the latest is kept.
  PlayerState? _pending;

  /// Set while [_drain] runs: every emission arriving meanwhile shares it, so
  /// two emissions can never both send the same play.
  Completer<void>? _drain;

  /// Short status for the Settings card: `disabled`, `token needed` or
  /// `token set`.
  String get status => _status;

  /// True when the toggle is on and a token is present.
  bool ready() =>
      config.listenbrainzEnabled && config.listenbrainzToken.trim().isNotEmpty;

  /// Recomputes [status] from the current settings.
  void refreshStatus() {
    final next = !config.listenbrainzEnabled
        ? 'disabled'
        : config.listenbrainzToken.trim().isEmpty
        ? 'token needed'
        : 'token set';
    if (next == _status) return;
    _status = next;
    notifyListeners();
  }

  /// Drops the stored token (Settings → sign out).
  void logout() {
    config.listenbrainzToken = '';
    refreshStatus();
  }

  /// Hands one player emission over to be handled: a now-playing update
  /// on a new track, one scrobble per play once the threshold is passed.
  ///
  /// Only the newest emission is kept while an earlier one is still being
  /// handled, and the returned future completes once that queue has
  /// drained, so two emissions can never send the same play twice.
  Future<void> update(PlayerState s) {
    _pending = s;
    final running = _drain;
    if (running != null) return running.future;
    final completer = Completer<void>();
    _drain = completer;
    unawaited(_drainStates(completer));

    return completer.future;
  }

  @override
  void dispose() {
    _dio.close();
    super.dispose();
  }

  Future<void> _drainStates(Completer<void> completer) async {
    try {
      while (true) {
        final next = _pending;
        if (next == null) return;
        _pending = null;
        try {
          await _handleState(next, _progress);
        } on Object catch (_) {
          // One failed emission must not stall the ones behind it.
        }
      }
    } finally {
      if (identical(_drain, completer)) _drain = null;
      if (!completer.isCompleted) completer.complete();
    }
  }

  Future<void> _handleState(PlayerState s, ScrobbleProgress progress) async {
    final track = s.current;
    final videoId = track?.videoId;
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    if (videoId == null || videoId != progress.videoId) {
      progress.restart(videoId, nowSec);
      // A restored session emits its track paused: announcing it would show
      // "now playing" for a song the user never started.
      if (videoId != null && track != null && ready() && s.playing) {
        progress.announced = true;
        await _submit('playing_now', [_metadata(track)]);
      }

      return;
    }
    if (track == null) {
      progress.lastPositionMs = s.positionMs;

      return;
    }
    // A restarted track is a new play even after the previous one was
    // submitted, so this runs before the submitted latch.
    if (s.positionMs < progress.lastPositionMs - seekBackToleranceMs) {
      progress.restart(videoId, nowSec);
      if (ready() && s.playing) {
        progress.announced = true;
        await _submit('playing_now', [_metadata(track)]);
      }
      progress.lastPositionMs = s.positionMs;

      return;
    }
    // The restored session came in paused, so its announcement waits for
    // the first audible emission here.
    if (ready() && s.playing && !progress.announced) {
      progress.announced = true;
      await _submit('playing_now', [_metadata(track)]);
    }
    if (ready() && !progress.scrobbled) {
      await _handleProgress(s, track, progress);
    }
    progress.lastPositionMs = s.positionMs;
  }

  Future<void> _handleProgress(
    PlayerState s,
    Track track,
    ScrobbleProgress progress,
  ) async {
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
    final ok = await _submit('single', [
      _metadata(track, listenedAtSec: progress.startEpochSec),
    ]);
    if (ok) {
      progress.scrobbled = true;

      return;
    }
    progress.failures++;
    progress.retryAtMs = s.positionMs + scrobbleRetryDelayMs;
  }

  /// Submits one listen (now-playing or scrobble) and reports success.
  Future<bool> _submit(
    String listenType,
    List<Map<String, dynamic>> payload,
  ) async {
    if (!ready()) return false;
    try {
      final res = await _dio.postUri<String>(
        Uri.parse(listenBrainzSubmitUrl),
        data: jsonEncode({'listen_type': listenType, 'payload': payload}),
        options: Options(
          headers: {
            'Authorization': 'Token ${config.listenbrainzToken.trim()}',
            'Content-Type': 'application/json',
            'User-Agent': _listenBrainzUserAgent,
          },
        ),
      );

      final status = res.statusCode;

      return status != null && status >= _httpOkFirst && status < _httpOkLimit;
    } on Object catch (_) {
      return false;
    }
  }

  /// One listen payload. [listenedAtSec] is present for scrobbles, not
  /// for now-playing.
  Map<String, dynamic> _metadata(Track track, {int? listenedAtSec}) {
    final album = track.album?.name.trim() ?? '';
    final payload = <String, dynamic>{
      'track_metadata': {
        'artist_name': lastfmArtistName(track),
        'track_name': cleanScrobbleTitle(track.title),
        if (album.isNotEmpty) 'release_name': album,
        'additional_info': {
          'media_player': 'NixieTube',
          'submission_client': 'NixieTube',
          'submission_client_version': appVersion,
          if (track.durationSec > 0) 'duration_ms': track.durationSec * 1000,
          if (track.videoId.isNotEmpty)
            'origin_url': 'https://youtu.be/${track.videoId}',
        },
      },
    };
    if (listenedAtSec != null) payload['listened_at'] = listenedAtSec;

    return payload;
  }
}
