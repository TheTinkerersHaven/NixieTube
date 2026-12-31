// PlayerController tests with a fake engine and scripted stream/radio
// resolution: queue flow, shuffle/repeat, seeks, session round-trip, and
// metadata merges. No network, no audio.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nixietube/core/innertube/inner_tube.dart';
import 'package:nixietube/core/innertube/stream_resolver.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/core/player/loudness.dart';
import 'package:nixietube/core/player/player_controller.dart';
import 'package:nixietube/core/player/player_engine.dart';
import 'package:nixietube/core/player/player_state.dart';
import 'package:nixietube/sys/platform_features.dart';

// Fixture numbers, named: each test reads as intent rather than raw
// milliseconds and decibels.

/// Bitrate the fake resolver reports for an ordinary stream.
const _streamBitrateBps = 128000;

/// Bitrate of the opus stream the output-gain tests resolve.
const _opusBitrateBps = 160000;

/// Gap the fake settings leave between tracks when seamless is off.
const _trackGapMs = 80;

/// Polls an asynchronous fixture waits for before asserting its result.
const _pollAttempts = 50;

/// Length of the fake engine's track, in milliseconds.
const _trackDurationMs = 200000;

/// A position partway through a track: seeked, saved and resumed.
const _resumePositionMs = 30000;

/// A position past the 3s restart threshold, so `previous` goes back a track.
const _pastRestartPositionMs = 5000;

/// A seek past the end of the track, which clamps to its duration.
const _pastEndPositionMs = 999999;

/// A seek before the start of the track, which clamps to zero.
const _beforeStartPositionMs = -5;

/// A volume above the maximum, which clamps to 100.
const _overMaxVolume = 150;

/// The seek the retry and restart tests resume from, in milliseconds.
const _seekTargetMs = 42000;

/// How many seeks a still-opening backend drops before one lands, and
/// how many retry windows the test waits through for the landing one.
const _droppedSeeks = 3;
const _retryWindowFactor = 4;

/// The year stamped on the queue file to prove it is never rewritten.
const _queueFileYear = 2001;

/// The volume stored in a session file, restored on the next run.
const _sessionVolume = 55;

/// The volume a pre-split legacy session file carries.
const _legacySessionVolume = 70;

/// A saved position, restored onto the row that was playing.
const _savedPositionMs = 15000;

/// Length reported for the first row by a bulk `updateTrackDurations` call.
const _firstTrackLengthSec = 145;

/// Length reported for the second row by the same bulk update.
const _secondTrackLengthSec = 222;

/// Length the player response reports for a row that had none.
const _resolvedStreamLengthSec = 187;

/// Length the metadata panel reports, which never beats a catalog one.
const _panelDurationSec = 178;

/// Length a track already carries in the catalog.
const _catalogDurationSec = 200;

/// A dislike count the stats update has to keep when it sees -1.
const _dislikeCount = 5;

/// The old track's ghost position, near the end of its duration.
const _ghostPositionMs = 180000;

/// The ghost keepings advancing past the first reading.
const _advancingGhostPositionMs = 181500;

/// What the held bar publishes once the fresh-start hold expires.
const _postHoldPositionMs = 2500;

/// The first position the engine reports for a freshly opened track.
const _firstPollPositionMs = 900;

/// Where the user skipped to, two seconds in.
const _skippedToPositionMs = 2000;

/// A reading far ahead of the old track's floor, so never hidden as a tail.
const _farAheadPositionMs = 210000;

/// A reading in the old floor's neighbourhood, reached minutes later.
const _nearOldFloorPositionMs = 208000;

/// Where the outgoing track stopped: the tail the backend keeps reporting.
const _oldTailPositionMs = 120000;

/// The new track's own position once the tail has let go.
const _afterTailPositionMs = 3000;

/// A row index past the end of the queue.
const _rowIndexOutOfRange = 5;

/// A move target past the end of the queue.
const _targetIndexOutOfRange = 9;

/// An index `removeAt` reports as absent.
const _removedIndexOutOfRange = 7;

/// A 6 dB cut, as the Settings page stores it.
const _attenuationDb = 6.0;

/// A 20 dB cut: a tenth of the amplitude.
const _heavyAttenuationDb = 20;

/// How far a loud master sits above the reference, in dB.
const _loudLoudnessDb = 6.0;

/// How far a quiet master sits below the reference, in dB.
const _quietLoudnessDb = -6.0;

/// A master far enough above the reference to ask for more than the cap.
const _veryLoudLoudnessDb = 30.0;

/// A master far enough below the reference to ask for more than the cap.
const _veryQuietLoudnessDb = -30.0;

/// The cut and boost caps the normaliser enforces, in dB.
const _cappedCutDb = maxNormalizationCutDb;
const _cappedBoostDb = maxNormalizationBoostDb;

/// Slack for comparing the decibel corrections, which go through a `pow`.
const _exactTolerance = 1e-9;

/// The volume a 6 dB boost from [_defaultVolume] reaches: 80 × 10^(6/20) =
/// 159.6, past full scale and taken up by the engine where the host allows.
const _boostedVolume = 160;

/// What a full slider under the +6 dB boost cap asks for:
/// 100 × 10^(6/20) = 199.5 ≈ 200.
const _cappedBoostVolume = 200;

/// The unattenuated volume the slider sits at.
const _defaultVolume = 80;

/// The volume left after a 6 dB cut from [_defaultVolume].
const _attenuatedVolume = 40;

/// The volume left after a 20 dB cut from [_defaultVolume].
const _heavyAttenuationVolume = 8;

/// A phone player's ceiling: unity, as a percentage.
const _unityCeilingPercent = 100;

/// mpv's amplitude ceiling: (130/100)³ ≈ 2.19, as a percentage.
const _mpvCeilingPercent = 219;

/// Tolerance for comparisons against rounded boost values.
const _mpvBoostTolerance = 0.01;

/// Positions and timings used by the deferred-seek tests: the seek parked
/// while the stream opens, the one that arrives while it is applied, the
/// pause that lets the open reach each step, and the short settle after.
const _parkedSeekMs = 4000;
const _earlyDropSeekMs = 2000;
const _veryEarlySeekMs = 500;
const _midTrackMs = 60000;
const _lateSeekMs = 100000;
const _gateHoldMs = 50;
const _stepSettleMs = 100;

/// Headroom a unity player leaves at the default 80 % slider, in dB, and
/// the volume that leaves it (20·log10(100/80) ≈ 1.938 dB).
const _unityHeadroomBoostDb = 1.938;
const _unityVolumeAtHeadroom = 99;
const _gainTolerance = 0.01;
const _volumeTolerance = 1;

class FakeEngine implements PlayerEngine {
  final List<PlayerEngineListener> listeners = [];
  bool playResult = true;

  /// Reason reported by a failing open, so tests can assert the backend's
  /// own cause reaches the user instead of a blanket "failed".
  String playFailure = 'the stream was refused';

  /// Overrides play when set (e.g. a never-completing future to
  /// simulate a hung backend open).
  Future<String?> Function(String url)? playHook;

  /// Scripted per-call play outcomes (consumed in order); falls back to
  /// [playResult] when empty.
  final List<bool> playScript = [];
  final List<String> playedUrls = [];

  /// URL of the entry last handed to [setNext] (null: window cleared).
  String? queued;
  final List<String?> window = [];
  int promotes = 0;
  String? lastUrl;
  int pos = 0;
  int dur = 0;
  bool playing = false;
  int volume = 80;

  /// Seeks handed to the engine, including the ones it dropped.
  int seekCalls = 0;

  /// How many upcoming seeks the backend throws away, the way a player that
  /// is still opening the stream does.
  int dropSeeks = 0;
  bool released = false;
  int stopCalls = 0;

  /// Simulates the backend reporting an error nobody is waiting on — a
  /// stream that dies after it started.
  void emitError(String message) {
    for (final l in List.of(listeners)) {
      l.onError(message);
    }
  }

  @override
  Future<void> setNext(String? url) async {
    queued = url;
    window.add(url);
  }

  @override
  Future<void> promoteNext() async {
    promotes++;
  }

  @override
  Future<String?> play(String url, {String? nextUrl}) async {
    final hook = playHook;
    if (hook != null) return hook(url);
    lastUrl = url;
    playedUrls.add(url);
    queued = nextUrl;
    final ok = playScript.isNotEmpty ? playScript.removeAt(0) : playResult;
    if (ok) {
      playing = true;

      return null;
    }

    return playFailure;
  }

  @override
  Future<void> pause() async {
    playing = false;
  }

  @override
  Future<void> resume() async {
    playing = true;
  }

  @override
  Future<void> stop() async {
    stopCalls++;
    playing = false;
    pos = 0;
  }

  @override
  Future<void> seekTo(int ms) async {
    seekCalls++;
    // Backends that are still opening the stream drop the seek outright.
    if (dropSeeks > 0) {
      dropSeeks--;

      return;
    }
    pos = ms;
  }

  OutputGain lastGain = (linearVolume: 1.0, boostDb: 0.0);

  @override
  Future<void> setOutputGain(OutputGain gain) async {
    lastGain = gain;
    volume = LoudnessNormalizer.percentOf(gain);
  }

  @override
  int positionMs() => pos;

  @override
  int durationMs() => dur;

  @override
  bool isPlaying() => playing;

  @override
  Future<void> release() async {
    released = true;
  }

  @override
  void addListener(PlayerEngineListener listener) {
    listeners.add(listener);
  }

  @override
  void removeListener(PlayerEngineListener listener) {
    listeners.remove(listener);
  }

  void finish() {
    for (final l in List.of(listeners)) {
      l.onFinished();
    }
  }

  /// Simulates the backend moving into the queued entry on its own.
  void advance() {
    for (final l in List.of(listeners)) {
      l.onAdvanced();
    }
  }

  void fail(String message) {
    for (final l in List.of(listeners)) {
      l.onError(message);
    }
  }
}

class FakeTube extends InnerTube {
  List<Track> upcoming = [];

  @override
  Future<List<Track>> upNext(String videoId, {String? playlistId}) async {
    return List.of(upcoming);
  }
}

Track _track(String id, {int secs = 200, String artist = 'A'}) => Track(
  videoId: id,
  title: 'Title $id',
  artists: [ArtistRef(artist)],
  durationSec: secs,
);

/// A backend that holds a seek until [gate] completes, so a test can seek
/// again while a parked seek is still being applied to the engine.
class _BlockingSeekEngine extends FakeEngine {
  final Completer<void> gate = Completer<void>();

  @override
  Future<void> seekTo(int ms) async {
    if (ms == _parkedSeekMs) await gate.future;
    pos = ms;
  }
}

class _VeryEarlyDroppingEngine extends FakeEngine {
  @override
  Future<void> seekTo(int ms) async {
    seekCalls++;
    if (ms == _veryEarlySeekMs) return;

    pos = ms;
  }
}

/// A backend that drops every seek to the early position, the way one
/// that has not finished opening its stream does, but still takes a later
/// seek. The early seek must not pin the bar or swallow the next one.
class _EarlyDroppingEngine extends FakeEngine {
  @override
  Future<void> seekTo(int ms) async {
    seekCalls++;
    if (ms == _earlyDropSeekMs) return;

    pos = ms;
  }
}

PlayerController _controller(
  FakeEngine engine, {
  Map<String, ResolvedStream?>? streams,
  List<Track>? radio,
  String? configDir,
  int Function()? onRefresh,
  int Function(String id)? onResolve,
  ResolveFailure Function()? resolveFailure,
}) {
  final tube = FakeTube();
  if (radio != null) tube.upcoming = radio;
  final c = PlayerController(
    engine: engine,
    tube: tube,
    resolveStream: (id) async {
      onResolve?.call(id);

      return streams == null
          ? ResolvedStream(url: 'https://x/$id', bitrate: _streamBitrateBps)
          : streams[id];
    },
    refreshStream: onRefresh == null
        ? null
        : () async {
            onRefresh();
          },
    resolveFailure: resolveFailure,
    configDirPath:
        configDir ?? Directory.systemTemp.createTempSync('nt-player-test').path,
  );
  addTearDown(c.dispose);

  return c;
}

Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 20));

void main() {
  group('starting', () {
    test('pending prefetch is discarded after dispose', () async {
      final engine = FakeEngine();
      final pending = Completer<ResolvedStream>();
      final tube = FakeTube();
      final c = PlayerController(
        engine: engine,
        tube: tube,
        resolveStream: (id) => pending.future,
        configDirPath: Directory.systemTemp
            .createTempSync('nt-player-dispose')
            .path,
      );
      c.playTracks([_track('v1'), _track('v2')]);
      c.dispose();
      pending.complete(
        const ResolvedStream(url: 'https://x/v2', bitrate: 128000),
      );
      await _settle();
      expect(c.state.queue, isNotEmpty);
      expect(c.state.queueSourceName, 'Your queue');
    });

    test('playTracks resolves and plays', () async {
      final engine = FakeEngine();
      final c = _controller(engine);
      c.playTracks([_track('v1'), _track('v2')]);
      expect(c.state.loading, isTrue);
      expect(c.state.current?.videoId, 'v1');
      await _settle();
      expect(engine.lastUrl, 'https://x/v1');
      expect(c.state.playing, isTrue);
      expect(c.state.loading, isFalse);
    });

    test('a gap holds the next track back when seamless is off', () async {
      final engine = FakeEngine();
      final c = PlayerController(
        engine: engine,
        tube: FakeTube(),
        resolveStream: (id) async =>
            ResolvedStream(url: 'https://x/$id', bitrate: _streamBitrateBps),
        seamlessPlayback: () => false,
        trackGapMs: () => _trackGapMs,
        configDirPath: Directory.systemTemp
            .createTempSync('nt-player-gap')
            .path,
      );
      addTearDown(c.dispose);
      c.playTracks([_track('v1'), _track('v2')]);
      await _settle();

      // Nothing rides behind the playing entry, so the boundary is a real
      // one the backend reports instead of sliding over.
      expect(engine.playedUrls, ['https://x/v1']);
      expect(engine.queued, isNull);

      engine.finish();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(
        engine.playedUrls,
        [
          'https://x/v1',
        ],
        reason: 'the gap is still running',
      );
      expect(c.state.playing, isFalse);

      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(engine.playedUrls.last, 'https://x/v2');
    });

    test('re-entrant _update during state delivery does not crash', () async {
      // Mirrors AppState._onPlayerState -> _stampQueueMetadata ->
      // updateTrackRatings -> _update: a listener synchronously re-enters
      // _update while the broadcast controller is mid-delivery. Without the
      // microtask deferral this throws "Cannot fire new event".
      final engine = FakeEngine();
      final c = _controller(engine);
      var reentered = false;
      c.states.listen((_) {
        if (!reentered) {
          reentered = true;
          c.enqueueNext(_track('extra'));
        }
      });
      c.playTracks([_track('v1')]);
      await _settle();
      // The deferred re-entrant update lands after delivery completes.
      expect(c.state.queue, hasLength(2));
      expect(c.state.queue.map((t) => t.videoId), ['v1', 'extra']);
      expect(c.state.error, isNull);
    });

    test('unresolvable stream surfaces an error', () async {
      final engine = FakeEngine();
      final c = _controller(engine, streams: {});
      c.playTracks([_track('v9')]);
      await _settle();
      expect(c.state.playing, isFalse);
      expect(c.state.error, contains('No playable stream'));
    });

    test('a resolve that never reached YouTube says so', () async {
      final engine = FakeEngine();
      final c = _controller(
        engine,
        streams: {},
        resolveFailure: () => ResolveFailure.offline,
      );
      c.playTracks([_track('v9')]);
      await _settle();

      expect(c.state.error, contains('No connection'));
      // The track is not the problem, so the message must not blame it.
      expect(c.state.error, isNot(contains('region')));
    });

    test('a track YouTube will not serve still names region or age', () async {
      final engine = FakeEngine();
      final c = _controller(
        engine,
        streams: {},
        resolveFailure: () => ResolveFailure.unplayable,
      );
      c.playTracks([_track('v9')]);
      await _settle();

      expect(c.state.error, contains('No playable stream'));
    });

    test('engine refusal surfaces an error', () async {
      final engine = FakeEngine()..playResult = false;
      final c = _controller(engine);
      c.playTracks([_track('v1')]);
      await _settle();
      expect(c.state.error, contains('Playback failed to start'));
    });

    test(
      "the backend's reason reaches the user, not a blanket failure",
      () async {
        // A signed CDN URL refused by the edge looks nothing like a missing
        // stream, and only the backend knows which it was. The URL itself is
        // noise in a settings row, so it is stripped.
        final engine = FakeEngine()
          ..playResult = false
          ..playFailure = 'HTTP 403 from rr1---sn-45nufxc-925e.googlevideo.com';
        final c = _controller(engine);
        c.playTracks([_track('v1')]);
        await _settle();
        expect(c.state.error, contains('HTTP 403'));
        expect(c.state.error, contains('googlevideo.com'));
      },
    );

    test(
      'a cached row that cannot open gives way to the next cached row',
      () async {
        final engine = FakeEngine()..playScript.addAll([false, true]);
        final c = PlayerController(
          engine: engine,
          tube: FakeTube(),
          resolveStream: (id) async => null,
          cachedUrlFor: (id) async => 'cache://$id',
          isCached: (id) => id == 'v2',
          configDirPath: Directory.systemTemp
              .createTempSync('nt-player-open-fallback')
              .path,
        );
        addTearDown(c.dispose);

        c.playTracks([_track('v1'), _track('v2'), _track('v3')]);
        await _settle();
        await _settle();

        expect(c.state.current?.videoId, 'v2');
        expect(c.state.playing, isTrue);
        expect(c.state.error, isNull);
        expect(engine.playedUrls, ['cache://v1', 'cache://v2']);
      },
    );

    test('a stream that dies under us is re-resolved and resumed', () async {
      // The backend reports this through its error stream when no open is
      // in flight. Before the engine forwarded it, the controller's whole
      // recovery path was unreachable and playback just stopped.
      final engine = FakeEngine();
      final c = _controller(engine);
      c.playTracks([_track('v1')]);
      await _settle();
      expect(c.state.playing, isTrue);
      expect(engine.playedUrls, hasLength(1));
      c.seekTo(_resumePositionMs);
      await _settle();

      engine.emitError('the stream was refused');
      await _settle();
      await _settle();

      // A second URL was minted and playback carried on from where it was,
      // rather than the track being left dead.
      expect(engine.playedUrls, hasLength(2));
      expect(c.state.playing, isTrue);
      expect(c.state.error, isNull);
    });

    test('a pause during error recovery stays paused', () async {
      final engine = FakeEngine();
      final recovery = Completer<ResolvedStream?>();
      var resolves = 0;
      final c = PlayerController(
        engine: engine,
        tube: FakeTube(),
        resolveStream: (id) async {
          resolves++;
          if (resolves == 2) return recovery.future;

          return ResolvedStream(
            url: 'https://x/$id#$resolves',
            bitrate: _streamBitrateBps,
          );
        },
        configDirPath: Directory.systemTemp
            .createTempSync('nt-player-pause-recovery')
            .path,
      );
      addTearDown(c.dispose);
      c.playTracks([_track('v1')]);
      await _settle();

      engine.emitError('stream died');
      for (var i = 0; i < _pollAttempts && resolves < 2; i++) {
        await _settle();
      }
      expect(resolves, 2);
      c.togglePlayPause();
      expect(c.state.playing, isFalse);

      recovery.complete(
        const ResolvedStream(
          url: 'https://x/v1#recovery',
          bitrate: _streamBitrateBps,
        ),
      );
      await _settle();
      await _settle();

      expect(c.state.playing, isFalse);
      expect(engine.playing, isFalse);
      expect(engine.playedUrls, ['https://x/v1#1']);
    });

    test('a pause while recovery opens clears the loading state', () async {
      final engine = FakeEngine();
      final open = Completer<String?>();
      var resolves = 0;
      final c = PlayerController(
        engine: engine,
        tube: FakeTube(),
        resolveStream: (id) async {
          resolves++;

          return ResolvedStream(
            url: 'https://x/$id#$resolves',
            bitrate: _streamBitrateBps,
          );
        },
        configDirPath: Directory.systemTemp
            .createTempSync('nt-player-pause-open')
            .path,
      );
      addTearDown(c.dispose);
      c.playTracks([_track('v1')]);
      await _settle();
      engine.playHook = (url) {
        engine.lastUrl = url;
        engine.playedUrls.add(url);

        return open.future;
      };

      engine.emitError('stream died');
      for (var i = 0; i < _pollAttempts && !c.state.loading; i++) {
        await _settle();
      }
      expect(c.state.loading, isTrue);
      c.pause();
      expect(c.state.playing, isFalse);

      open.complete(null);
      engine.playing = true;
      await _settle();
      await _settle();

      expect(c.state.loading, isFalse);
      expect(c.state.playing, isFalse);
      expect(engine.playing, isFalse);
    });

    test('a seek during recovery open wins over the old position', () async {
      const draggedSeekMs = 90000;
      const followUpSeekMs = 5000;
      final engine = FakeEngine();
      final open = Completer<String?>();
      var resolves = 0;
      final c = PlayerController(
        engine: engine,
        tube: FakeTube(),
        resolveStream: (id) async {
          resolves++;

          return ResolvedStream(
            url: 'https://x/$id#$resolves',
            bitrate: _streamBitrateBps,
          );
        },
        configDirPath: Directory.systemTemp
            .createTempSync('nt-player-recovery-seek')
            .path,
      );
      addTearDown(c.dispose);
      c.playTracks([_track('v1')]);
      await _settle();
      c.seekTo(_resumePositionMs);
      await _settle();
      engine.playHook = (url) {
        engine.lastUrl = url;
        engine.playedUrls.add(url);

        return open.future;
      };

      engine.emitError('stream died');
      for (var i = 0; i < _pollAttempts && engine.playedUrls.length < 2; i++) {
        await _settle();
      }
      expect(c.state.loading, isTrue);
      c.seekTo(draggedSeekMs);
      open.complete(null);
      engine.playing = true;
      await _settle();
      await _settle();

      expect(engine.pos, draggedSeekMs);
      expect(c.state.positionMs, draggedSeekMs);

      c.seekTo(followUpSeekMs);
      await _settle();
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect(engine.pos, followUpSeekMs);
      expect(c.state.positionMs, followUpSeekMs);
    });

    test('a later seek clears a target parked by a failed reopen', () async {
      const parkedSeekMs = 90000;
      const followUpSeekMs = 5000;
      final engine = FakeEngine();
      final open = Completer<String?>();
      var resolves = 0;
      final c = PlayerController(
        engine: engine,
        tube: FakeTube(),
        resolveStream: (id) async {
          resolves++;

          return ResolvedStream(
            url: 'https://x/$id#$resolves',
            bitrate: _streamBitrateBps,
          );
        },
        configDirPath: Directory.systemTemp
            .createTempSync('nt-player-failed-reopen-seek')
            .path,
      );
      addTearDown(c.dispose);
      c.playTracks([_track('v1')]);
      await _settle();
      engine.playHook = (url) {
        engine.lastUrl = url;
        engine.playedUrls.add(url);

        return open.future;
      };

      engine.emitError('stream died');
      for (var i = 0; i < _pollAttempts && engine.playedUrls.length < 2; i++) {
        await _settle();
      }
      expect(c.state.loading, isTrue);
      c.seekTo(parkedSeekMs);
      open.complete('refused');
      await _settle();
      await _settle();
      expect(c.state.loading, isFalse);

      c.seekTo(followUpSeekMs);
      await Future<void>.delayed(const Duration(milliseconds: 600));

      expect(engine.pos, followUpSeekMs);
      expect(c.state.positionMs, followUpSeekMs);
    });

    test('a stale error recovery cannot reopen a restarted track', () async {
      final engine = FakeEngine();
      final recovery = Completer<ResolvedStream?>();
      var resolves = 0;
      final c = PlayerController(
        engine: engine,
        tube: FakeTube(),
        resolveStream: (id) async {
          resolves++;
          if (resolves == 2) return recovery.future;

          return ResolvedStream(
            url: 'https://x/$id#$resolves',
            bitrate: _streamBitrateBps,
          );
        },
        configDirPath: Directory.systemTemp
            .createTempSync('nt-player-stale-recovery')
            .path,
      );
      addTearDown(c.dispose);
      c.playTracks([_track('v1')]);
      await _settle();
      expect(engine.playedUrls, ['https://x/v1#1']);

      // The error recovery is waiting on its fresh resolve. Restarting the
      // same row starts a new token, but leaves the current video id equal.
      engine.emitError('stream died');
      await _settle();
      c.playAt(0);
      for (var i = 0; i < _pollAttempts && engine.playedUrls.length < 2; i++) {
        await _settle();
      }
      expect(engine.playedUrls, ['https://x/v1#1', 'https://x/v1#3']);

      recovery.complete(
        const ResolvedStream(
          url: 'https://x/v1#stale',
          bitrate: _streamBitrateBps,
        ),
      );
      await _settle();
      await _settle();

      expect(engine.playedUrls, ['https://x/v1#1', 'https://x/v1#3']);
      expect(engine.lastUrl, 'https://x/v1#3');
      expect(c.state.playing, isTrue);
    });

    test('dead open URL retries under a fresh resolve context', () async {
      final engine = FakeEngine()..playScript.addAll([false, true]);
      var refreshes = 0;
      var resolves = 0;
      final tube = FakeTube();
      final c = PlayerController(
        engine: engine,
        tube: tube,
        resolveStream: (id) async {
          resolves++;

          return ResolvedStream(
            url: 'https://x/$id#$resolves',
            bitrate: _streamBitrateBps,
          );
        },
        refreshStream: () async {
          refreshes++;
        },
        configDirPath: Directory.systemTemp
            .createTempSync('nt-player-test')
            .path,
      );
      addTearDown(c.dispose);
      c.playTracks([_track('v1')]);
      await _settle();
      // One forced refresh, then the retry plays the re-resolved URL.
      expect(refreshes, 1);
      expect(engine.playedUrls, ['https://x/v1#1', 'https://x/v1#2']);
      expect(c.state.playing, isTrue);
      expect(c.state.error, isNull);
    });

    test('mid-stream failure refreshes and resumes', () async {
      final engine = FakeEngine();
      var refreshes = 0;
      final tube = FakeTube();
      final c = PlayerController(
        engine: engine,
        tube: tube,
        resolveStream: (id) async =>
            ResolvedStream(url: 'https://x/$id', bitrate: _streamBitrateBps),
        refreshStream: () async {
          refreshes++;
        },
        configDirPath: Directory.systemTemp
            .createTempSync('nt-player-test')
            .path,
      );
      addTearDown(c.dispose);
      c.playTracks([_track('v1')]);
      await _settle();
      expect(c.state.playing, isTrue);
      engine.fail('stream died');
      await _settle();
      expect(refreshes, 1);
      expect(c.state.playing, isTrue);
      expect(c.state.error, isNull);
    });

    test('empty queue is ignored', () {
      final engine = FakeEngine();
      final c = _controller(engine);
      c.playTracks([]);
      expect(c.state.current, isNull);
      expect(engine.lastUrl, isNull);
    });
  });

  group('queue flow', () {
    test('next/previous walk linearly', () async {
      final engine = FakeEngine();
      final c = _controller(engine);
      c.playTracks([_track('v1'), _track('v2'), _track('v3')]);
      await _settle();
      c.next();
      await _settle();
      expect(c.state.current?.videoId, 'v2');
      c.previous();
      await _settle();
      expect(c.state.current?.videoId, 'v1');
    });

    test('previous restarts past 3s', () async {
      final engine = FakeEngine();
      final c = _controller(engine);
      c.playTracks([_track('v1'), _track('v2')]);
      await _settle();
      c.next();
      await _settle();
      c.seekTo(_pastRestartPositionMs);
      c.previous();
      expect(c.state.current?.videoId, 'v2');
      expect(engine.pos, 0);
    });

    test('repeat all wraps, repeat one replays on finish', () async {
      final engine = FakeEngine();
      final c = _controller(engine);
      c.playTracks([_track('v1'), _track('v2')]);
      await _settle();
      c.setRepeat(RepeatMode.all);
      c.next();
      await _settle();
      expect(c.state.current?.videoId, 'v2');
      c.next();
      await _settle();
      expect(c.state.current?.videoId, 'v1');
      c.setRepeat(RepeatMode.one);
      engine.finish();
      await _settle();
      expect(c.state.current?.videoId, 'v1');
    });

    test('duplicate finish events advance only once', () async {
      final engine = FakeEngine();
      final c = _controller(engine);
      c.playTracks([_track('v1'), _track('v2'), _track('v3')]);
      await _settle();
      engine.finish();
      engine.finish();
      await _settle();
      expect(c.state.current?.videoId, 'v2');
    });

    test('shuffle never repeats itself and backtracks', () async {
      final engine = FakeEngine();
      final c = _controller(engine);
      c.playTracks([_track('v1'), _track('v2'), _track('v3')]);
      await _settle();
      c.setShuffle(true);
      final first = c.state.current?.videoId;
      c.next();
      await _settle();
      expect(c.state.current?.videoId, isNot(first));
      c.previous();
      await _settle();
      expect(c.state.current?.videoId, first);
    });

    test('queue end with autoplay off stops', () async {
      final engine = FakeEngine();
      final c = _controller(engine);
      c.playTracks([_track('v1')]);
      await _settle();
      c.toggleAutoplay();
      c.next();
      await _settle();
      expect(c.state.playing, isFalse);
    });

    test(
      'queue end with autoplay off pauses the engine and stays paused',
      () async {
        final engine = FakeEngine();
        final c = _controller(engine);
        c.playTracks([_track('v1')]);
        await _settle();
        c.toggleAutoplay();

        c.next();
        await Future<void>.delayed(const Duration(milliseconds: 600));

        expect(engine.playing, isFalse);
        expect(c.state.playing, isFalse);
      },
    );

    test('queue end with autoplay continues radio', () async {
      final engine = FakeEngine();
      final c = _controller(engine, radio: [_track('rx')]);
      c.playTracks([_track('v1')]);
      await _settle();
      c.next();
      await _settle();
      expect(c.state.queue.length, 2);
      expect(c.state.current?.videoId, 'rx');
    });

    test('a track gap does not cancel radio at the queue end', () async {
      final engine = FakeEngine();
      final tube = FakeTube()..upcoming = [_track('rx')];
      final c = PlayerController(
        engine: engine,
        tube: tube,
        resolveStream: (id) async =>
            ResolvedStream(url: 'https://x/$id', bitrate: _streamBitrateBps),
        seamlessPlayback: () => false,
        trackGapMs: () => _trackGapMs,
        configDirPath: Directory.systemTemp
            .createTempSync('nt-player-gap-radio')
            .path,
      );
      addTearDown(c.dispose);
      c.playTracks([_track('v1')]);
      await _settle();

      engine.finish();
      await Future<void>.delayed(const Duration(milliseconds: 300));

      expect(c.state.queue.length, 2);
      expect(c.state.current?.videoId, 'rx');
      expect(c.state.playing, isTrue);
    });

    test('prepareAt pauses live playback and invalidates its ticker', () async {
      final engine = FakeEngine();
      final c = _controller(engine);
      c.playTracks([_track('v1'), _track('v2')]);
      await _settle();

      c.prepareAt(1);
      await Future<void>.delayed(const Duration(milliseconds: 600));

      expect(c.state.current?.videoId, 'v2');
      expect(c.state.playing, isFalse);
      expect(engine.playing, isFalse);
    });

    test('prepareAt fences a start that is still opening', () async {
      final engine = FakeEngine();
      final opening = Completer<ResolvedStream?>();
      final c = PlayerController(
        engine: engine,
        tube: FakeTube(),
        resolveStream: (id) => id == 'v1'
            ? opening.future
            : Future.value(
                ResolvedStream(
                  url: 'https://x/$id',
                  bitrate: _streamBitrateBps,
                ),
              ),
        configDirPath: Directory.systemTemp
            .createTempSync('nt-player-prepare-open')
            .path,
      );
      addTearDown(c.dispose);
      c.playTracks([_track('v1'), _track('v2')]);
      expect(c.state.loading, isTrue);

      c.prepareAt(1);
      opening.complete(
        const ResolvedStream(url: 'https://x/v1', bitrate: _streamBitrateBps),
      );
      await _settle();
      await _settle();

      expect(c.state.current?.videoId, 'v2');
      expect(c.state.playing, isFalse);
      expect(engine.playedUrls, isEmpty);
    });

    test('togglePlayPause pauses and resumes', () async {
      final engine = FakeEngine();
      final c = _controller(engine);
      c.playTracks([_track('v1')]);
      await _settle();
      c.togglePlayPause();
      expect(c.state.playing, isFalse);
      c.togglePlayPause();
      expect(c.state.playing, isTrue);
    });

    test('stop clears and deletes the session', () async {
      final engine = FakeEngine();
      final dir = Directory.systemTemp.createTempSync('nt-stop').path;
      final c = _controller(engine, configDir: dir);
      c.playTracks([_track('v1')]);
      await _settle();
      expect(File('$dir/playback-session.json').existsSync(), isTrue);
      expect(File('$dir/playback-queue.json').existsSync(), isTrue);
      c.stop();
      expect(c.state.stopped, isTrue);
      // The delete goes through the save chain, so a write queued a moment
      // earlier cannot recreate the file behind it.
      await c.flushSession();
      expect(File('$dir/playback-session.json').existsSync(), isFalse);
      expect(File('$dir/playback-queue.json').existsSync(), isFalse);
    });

    test('engine error retries once then surfaces', () async {
      final engine = FakeEngine();
      final c = _controller(engine);
      c.playTracks([_track('v1')]);
      await _settle();
      engine.playResult = false;
      engine.fail('boom');
      await _settle();
      // First failure retries with a fresh URL (engine still refuses).
      engine.fail('boom');
      await _settle();
      engine.fail('boom');
      await _settle();
      expect(c.state.error, 'boom');
      expect(c.state.playing, isFalse);
    });
  });

  group('seeks and volume', () {
    test('seek clamps to duration and bumps the epoch', () async {
      final engine = FakeEngine();
      final c = _controller(engine);
      c.playTracks([_track('v1')]);
      await _settle();
      final epoch = c.state.seekEpoch;
      c.seekTo(_pastEndPositionMs);
      expect(c.state.positionMs, _trackDurationMs);
      expect(c.state.seekEpoch, epoch + 1);
      c.seekTo(_beforeStartPositionMs);
      expect(c.state.positionMs, 0);
    });

    test('volume clamps to 0..100', () {
      final engine = FakeEngine();
      final c = _controller(engine);
      c.setVolume(_overMaxVolume);
      expect(c.state.volume, 100);
      c.setVolume(-3);
      expect(c.state.volume, 0);
    });

    test('a seek to the start followed by a later seek is accepted', () async {
      final engine = FakeEngine();
      final c = _controller(engine);
      c.playTracks([_track('v1')]);
      await _settle();
      c.seekTo(0);
      await _settle();
      expect(c.state.positionMs, 0);
      c.seekTo(_midTrackMs);
      await _settle();
      expect(c.state.positionMs, _midTrackMs);
      expect(engine.pos, _midTrackMs);
    });

    test('a later seek after an early one is accepted', () async {
      final engine = FakeEngine();
      final c = _controller(engine);
      c.playTracks([_track('v1')]);
      await _settle();
      c.seekTo(_earlyDropSeekMs);
      await _settle();
      expect(c.state.positionMs, _earlyDropSeekMs);
      expect(engine.pos, _earlyDropSeekMs);
      c.seekTo(_midTrackMs);
      await _settle();
      expect(c.state.positionMs, _midTrackMs);
      expect(engine.pos, _midTrackMs);
    });

    test('a later seek is accepted when an early seek never lands', () async {
      final engine = _EarlyDroppingEngine();
      final c = _controller(engine);
      c.playTracks([_track('v1')]);
      await _settle();
      c.seekTo(_earlyDropSeekMs);
      await _settle();
      expect(c.state.positionMs, _earlyDropSeekMs);
      expect(engine.pos, isZero, reason: 'the early seek was dropped');

      c.seekTo(_midTrackMs);
      await _settle();
      expect(c.state.positionMs, _midTrackMs);
      expect(engine.pos, _midTrackMs);
    });

    test(
      'a seek parked while the stream opens is applied when it lands',
      () async {
        final engine = FakeEngine();
        final gate = Completer<ResolvedStream>();
        final c = PlayerController(
          engine: engine,
          tube: FakeTube(),
          resolveStream: (id) => gate.future,
          configDirPath: Directory.systemTemp
              .createTempSync('nt-player-deferred-seek')
              .path,
        );
        addTearDown(c.dispose);
        c.playTracks([_track('v1')]);
        await Future<void>.delayed(const Duration(milliseconds: _gateHoldMs));
        expect(c.state.loading, isTrue);

        // Asked for while the open is still in flight: it is parked, not lost.
        c.seekTo(_parkedSeekMs);
        expect(c.state.positionMs, _parkedSeekMs);

        gate.complete(
          const ResolvedStream(url: 'https://x/v1', bitrate: _opusBitrateBps),
        );
        await _settle();
        await Future<void>.delayed(const Duration(milliseconds: _stepSettleMs));
        expect(c.state.loading, isFalse);
        expect(c.state.positionMs, _parkedSeekMs);
        expect(engine.pos, _parkedSeekMs);
      },
    );

    test(
      'a seek that arrives while a parked seek is applied is not lost',
      () async {
        final engine = _BlockingSeekEngine();
        final gate = Completer<ResolvedStream>();
        final c = PlayerController(
          engine: engine,
          tube: FakeTube(),
          resolveStream: (id) => gate.future,
          configDirPath: Directory.systemTemp
              .createTempSync('nt-player-deferred-seek')
              .path,
        );
        addTearDown(c.dispose);
        c.playTracks([_track('v1')]);
        await Future<void>.delayed(const Duration(milliseconds: _gateHoldMs));
        expect(c.state.loading, isTrue);

        // Parked while the open is still resolving, then applied when it lands.
        c.seekTo(_parkedSeekMs);
        expect(c.state.positionMs, _parkedSeekMs);
        gate.complete(
          const ResolvedStream(url: 'https://x/v1', bitrate: _opusBitrateBps),
        );
        await Future<void>.delayed(const Duration(milliseconds: _gateHoldMs));
        expect(c.state.loading, isTrue);

        // The engine holds the parked seek; a second seek now arrives in the
        // window between applying it and closing the open. It must be applied
        // too, not left sitting in the deferred slot behind the first one.
        c.seekTo(_lateSeekMs);
        expect(c.state.positionMs, _lateSeekMs);

        engine.gate.complete();
        await _settle();
        await Future<void>.delayed(const Duration(milliseconds: _stepSettleMs));
        expect(c.state.loading, isFalse);
        expect(c.state.positionMs, _lateSeekMs);
        expect(engine.pos, _lateSeekMs);
      },
    );

    test(
      'a very early seek that never lands does not block the next seek',
      () async {
        // A target inside the arrival window looks landed while the engine
        // is still at the start; the next seek must not inherit that state.
        final engine = _VeryEarlyDroppingEngine();
        final c = _controller(engine);
        c.playTracks([_track('v1')]);
        await _settle();
        c.seekTo(_veryEarlySeekMs);
        await _settle();
        expect(c.state.positionMs, _veryEarlySeekMs);
        expect(engine.pos, isZero, reason: 'the early seek was dropped');

        c.seekTo(_midTrackMs);
        await _settle();
        expect(c.state.positionMs, _midTrackMs);
        expect(engine.pos, _midTrackMs);
      },
    );

    test(
      'a later seek after an early seek that lands only on retry is accepted',
      () async {
        final engine = FakeEngine();
        final c = _controller(engine);
        c.playTracks([_track('v1')]);
        await _settle();
        engine.dropSeeks = 1;
        c.seekTo(_earlyDropSeekMs);
        await Future<void>.delayed(seekRetryAfter * 2);
        expect(engine.pos, _earlyDropSeekMs);
        c.seekTo(_midTrackMs);
        await _settle();
        expect(c.state.positionMs, _midTrackMs);
        expect(engine.pos, _midTrackMs);
      },
    );

    test('a seek dropped while the song starts is asked for again', () async {
      // Seeking as a song comes up hands the seek to a player that is still
      // opening its stream, and that one throws it away: the bar showed the
      // tapped position while the audio kept playing from where it was.
      final engine = FakeEngine();
      final c = _controller(engine);
      c.playTracks([_track('v1')]);
      await _settle();
      engine.dropSeeks = 1;
      c.seekTo(_seekTargetMs);
      expect(engine.seekCalls, 1);
      expect(c.state.positionMs, _seekTargetMs);

      // Rather than giving up on the target, it is asked for again once the
      // first attempt has had its window.
      await Future<void>.delayed(seekRetryAfter * 2);
      expect(engine.seekCalls, 2);
      expect(engine.pos, _seekTargetMs);
      expect(c.state.positionMs, _seekTargetMs);
    });

    test(
      'a seek dropped through a long open is still asked for again',
      () async {
        // A backend still opening its stream drops every seek handed to
        // it meanwhile, and a slow open (HLS manifest, deciphered song)
        // can outlast a couple of retries: the seek then expired while
        // the bar showed the target, and the song played from its start.
        final engine = FakeEngine();
        final c = _controller(engine);
        c.playTracks([_track('v1')]);
        await _settle();
        engine.dropSeeks = _droppedSeeks;
        c.seekTo(_seekTargetMs);

        await Future<void>.delayed(seekRetryAfter * _retryWindowFactor);
        expect(engine.seekCalls, _droppedSeeks + 1);
        expect(engine.pos, _seekTargetMs);
        expect(c.state.positionMs, _seekTargetMs);
      },
    );

    test('a seek that lands is only asked for once', () async {
      final engine = FakeEngine();
      final c = _controller(engine);
      c.playTracks([_track('v1')]);
      await _settle();
      c.seekTo(_seekTargetMs);
      await Future<void>.delayed(seekRetryAfter + tickerInterval);
      expect(engine.seekCalls, 1);
      expect(c.state.positionMs, _seekTargetMs);
    });
  });

  group('sleep timer', () {
    test('end of track pauses at the handoff, not only at the end', () async {
      final engine = FakeEngine();
      final c = _controller(engine);
      c.playTracks([_track('v1'), _track('v2')]);
      await _settle();
      expect(c.state.playing, isTrue);
      c.setSleepTimerEndOfTrack();
      // The backend moves into the queued entry by itself: that is the
      // case the timer has to catch, and it used to play on.
      engine.advance();
      await _settle();
      expect(c.state.current?.videoId, 'v2');
      expect(c.state.playing, isFalse);
      expect(c.state.sleepTimerMode, SleepTimerMode.off);
    });

    test('end of queue pauses at the last row', () async {
      final engine = FakeEngine();
      final c = _controller(engine);
      c.playTracks([_track('v1')]);
      await _settle();
      c.setSleepTimerEndOfQueue();
      // One row, and it is the last: the finish is the queue's end.
      engine.finish();
      await _settle();
      expect(c.state.playing, isFalse);
      expect(c.state.sleepTimerMode, SleepTimerMode.off);
    });

    test('end of queue pauses under shuffle too', () async {
      final engine = FakeEngine();
      final c = _controller(engine);
      c.playTracks([_track('v1'), _track('v2')]);
      await _settle();
      c.setSleepTimerEndOfQueue();
      c.toggleShuffle();
      await _settle();
      expect(c.state.shuffle, isTrue);
      // Shuffle has no last row, so the next finish is the one it promised.
      engine.finish();
      await _settle();
      expect(c.state.playing, isFalse);
      expect(c.state.sleepTimerMode, SleepTimerMode.off);
    });
  });

  group('session', () {
    test('save/restore round-trips paused', () async {
      final dir = Directory.systemTemp.createTempSync('nt-sess').path;
      final engine = FakeEngine();
      final c = _controller(engine, configDir: dir);
      c.playTracks([_track('v1'), _track('v2')]);
      await _settle();
      c.next();
      await _settle();
      c.seekTo(_resumePositionMs);
      c.togglePlayPause();
      await c.flushSession();
      final engine2 = FakeEngine();
      final c2 = _controller(engine2, configDir: dir);
      expect(await c2.restoreSession(), isTrue);
      expect(c2.state.current?.videoId, 'v2');
      expect(c2.state.index, 1);
      expect(c2.state.positionMs, _resumePositionMs);
      expect(c2.state.playing, isFalse);
      expect(engine2.lastUrl, isNull);
    });

    test('restored position is sought on the first play', () async {
      final dir = Directory.systemTemp.createTempSync('nt-sess-resume').path;
      final engine = FakeEngine();
      final c = _controller(engine, configDir: dir);
      c.playTracks([_track('v1'), _track('v2')]);
      await _settle();
      c.next();
      await _settle();
      c.seekTo(_resumePositionMs);
      c.togglePlayPause();
      await c.flushSession();
      final engine2 = FakeEngine();
      final c2 = _controller(engine2, configDir: dir);
      expect(await c2.restoreSession(), isTrue);
      // Playing the restored row starts where it was left, not at 0:00.
      c2.togglePlayPause();
      await _settle();
      expect(engine2.pos, _resumePositionMs);
      expect(c2.state.playing, isTrue);
    });

    test('an explicit stop clears a restored resume offset', () async {
      final dir = Directory.systemTemp
          .createTempSync('nt-sess-stop-resume')
          .path;
      File('$dir/playback-queue.json').writeAsStringSync(
        jsonEncode({
          'version': 1,
          'queue': [_track('v1').toJson()],
        }),
      );
      File('$dir/playback-session.json').writeAsStringSync(
        jsonEncode({
          'version': 2,
          'videoId': 'v1',
          'index': 0,
          'positionMs': _savedPositionMs,
          'volume': 80,
        }),
      );
      final engine = FakeEngine();
      final c = _controller(engine, configDir: dir);
      expect(await c.restoreSession(), isTrue);

      c.stop();
      c.play();
      await _settle();
      await _settle();

      expect(engine.pos, 0);
    });

    test('restore fails without a session', () async {
      final engine = FakeEngine();
      final c = _controller(engine);
      expect(await c.restoreSession(), isFalse);
    });

    test(
      'a restore landing after a user choice leaves that choice alone',
      () async {
        final dir = Directory.systemTemp
            .createTempSync('nt-sess-user-race')
            .path;
        File('$dir/playback-queue.json').writeAsStringSync(
          jsonEncode({
            'version': 1,
            'queue': [_track('saved').toJson()],
          }),
        );
        File('$dir/playback-session.json').writeAsStringSync(
          jsonEncode({
            'version': 2,
            'videoId': 'saved',
            'index': 0,
            'positionMs': _savedPositionMs,
            'volume': 80,
          }),
        );
        final c = _controller(FakeEngine(), configDir: dir);

        final restoring = c.restoreSession();
        c.playTracks([_track('user')]);

        expect(await restoring, isFalse);
        await _settle();
        expect(c.state.current?.videoId, 'user');
        expect(c.state.queue.map((t) => t.videoId), ['user']);
      },
    );

    test('a restore landing after stop leaves the session forgotten', () async {
      final dir = Directory.systemTemp.createTempSync('nt-sess-stop-race').path;
      File('$dir/playback-queue.json').writeAsStringSync(
        jsonEncode({
          'version': 1,
          'queue': [_track('saved').toJson()],
        }),
      );
      File('$dir/playback-session.json').writeAsStringSync(
        jsonEncode({
          'version': 2,
          'videoId': 'saved',
          'index': 0,
          'positionMs': _savedPositionMs,
          'volume': 80,
        }),
      );
      final c = _controller(FakeEngine(), configDir: dir);

      final restoring = c.restoreSession();
      c.stop();

      expect(await restoring, isFalse);
      expect(c.state.current, isNull);
      expect(c.state.stopped, isTrue);
      await c.flushSession();
      expect(File('$dir/playback-queue.json').existsSync(), isFalse);
      expect(File('$dir/playback-session.json').existsSync(), isFalse);
    });

    test('a resumption restore joins the startup flight, once', () async {
      final dir = Directory.systemTemp.createTempSync('nt-sess-ensure').path;
      final c = _controller(FakeEngine(), configDir: dir);
      c.playTracks([_track('v1'), _track('v2')]);
      await _settle();
      c.next();
      await _settle();
      c.seekTo(_resumePositionMs);
      c.togglePlayPause();
      await c.flushSession();
      final c2 = _controller(FakeEngine(), configDir: dir);
      // Startup restore still in flight when the session asks to resume:
      // both callers land on the same restored queue.
      final started = c2.restoreSession();
      final joined = c2.ensureSessionRestored();
      expect(await started, isTrue);
      expect(await joined, isTrue);
      expect(c2.state.current?.videoId, 'v2');
      expect(c2.state.positionMs, _resumePositionMs);

      // With a queue in hand the ensure never re-reads over live playback.
      c2.playTracks([_track('v1')]);
      await _settle();
      expect(await c2.ensureSessionRestored(), isTrue);
      expect(c2.state.current?.videoId, 'v1');
    });

    test('the queue is written once, the position on its own', () async {
      final dir = Directory.systemTemp.createTempSync('nt-sess-split').path;
      final c = _controller(FakeEngine(), configDir: dir);
      c.playTracks([_track('v1'), _track('v2')]);
      await _settle();
      await c.flushSession();
      final queueFile = File('$dir/playback-queue.json');
      final cursorFile = File('$dir/playback-session.json');
      expect(queueFile.existsSync(), isTrue);
      expect(cursorFile.existsSync(), isTrue);
      final queueJson = queueFile.readAsStringSync();
      final cursorJson = cursorFile.readAsStringSync();

      // Moving on replaces the state around the queue, never the queue: only
      // the cursor is rewritten, and the queue file is not even touched.
      queueFile.setLastModifiedSync(DateTime(2001));
      c.next();
      await _settle();
      c.seekTo(_resumePositionMs);
      await _settle();
      c.togglePlayPause();
      await c.flushSession();
      expect(queueFile.readAsStringSync(), queueJson);
      expect(queueFile.lastModifiedSync().year, _queueFileYear);
      final cursor =
          jsonDecode(cursorFile.readAsStringSync()) as Map<String, dynamic>;
      expect(cursor['videoId'], 'v2');
      expect(cursor['positionMs'], _resumePositionMs);
      // The cursor carries no queue of its own any more.
      expect(cursor.containsKey('queue'), isFalse);
      expect(cursorJson, isNot(cursorFile.readAsStringSync()));
    });

    test('a cursor the queue no longer holds starts at the top', () async {
      final dir = Directory.systemTemp.createTempSync('nt-sess-stale').path;
      File('$dir/playback-queue.json').writeAsStringSync(
        jsonEncode({
          'version': 1,
          'queue': [_track('v1').toJson(), _track('v2').toJson()],
        }),
      );
      // The queue was rewritten after this was written: the row it names is
      // now a different track, so the id is the only trustworthy part.
      File('$dir/playback-session.json').writeAsStringSync(
        jsonEncode({
          'version': 2,
          'videoId': 'gone',
          'index': 1,
          'positionMs': 42000,
          'volume': 55,
        }),
      );
      final c = _controller(FakeEngine(), configDir: dir);
      expect(await c.restoreSession(), isTrue);
      expect(c.state.current?.videoId, 'v1');
      expect(c.state.index, 0);
      // A position that belonged to another track is not inherited.
      expect(c.state.positionMs, 0);
      expect(c.state.volume, _sessionVolume);
    });

    test('the same track twice restores the row that was playing', () async {
      final dir = Directory.systemTemp.createTempSync('nt-sess-dupe').path;
      File('$dir/playback-queue.json').writeAsStringSync(
        jsonEncode({
          'version': 1,
          'queue': [
            _track('v1').toJson(),
            _track('v2').toJson(),
            _track('v1').toJson(),
          ],
        }),
      );
      File('$dir/playback-session.json').writeAsStringSync(
        jsonEncode({
          'version': 2,
          'videoId': 'v1',
          'index': 2,
          'positionMs': 15000,
          'volume': 80,
        }),
      );
      final c = _controller(FakeEngine(), configDir: dir);
      expect(await c.restoreSession(), isTrue);
      // The last row, not the first one carrying the same id.
      expect(c.state.index, 2);
      expect(c.state.positionMs, _savedPositionMs);
    });

    test('a pre-split session file is read as both halves', () async {
      final dir = Directory.systemTemp.createTempSync('nt-sess-legacy').path;
      // One file holding the queue and the position, as 0.5 shipped it.
      File('$dir/playback-session.json').writeAsStringSync(
        jsonEncode({
          'version': 1,
          'queue': [_track('v1').toJson(), _track('v2').toJson()],
          'index': 1,
          'positionMs': 30000,
          'volume': 70,
        }),
      );
      final c = _controller(FakeEngine(), configDir: dir);
      expect(await c.restoreSession(), isTrue);
      expect(c.state.current?.videoId, 'v2');
      expect(c.state.positionMs, _resumePositionMs);
      expect(c.state.volume, _legacySessionVolume);

      // Saving again splits it: the queue gets its own file and the cursor
      // stops carrying one.
      c.next();
      await _settle();
      c.togglePlayPause();
      await _settle();
      await c.flushSession();
      expect(File('$dir/playback-queue.json').existsSync(), isTrue);
      final cursor = jsonDecode(
        File('$dir/playback-session.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      expect(cursor.containsKey('queue'), isFalse);
      expect(cursor['videoId'], 'v2');
    });
  });

  group('track updates', () {
    test('rating updates queue and current', () async {
      final engine = FakeEngine();
      final c = _controller(engine);
      c.playTracks([_track('v1'), _track('v2')]);
      await _settle();
      c.updateTrackRating('v2', RatingStatus.like);
      expect(c.state.queue[1].rating, RatingStatus.like);
      c.updateTrackRating('v1', RatingStatus.dislike);
      expect(c.state.current?.rating, RatingStatus.dislike);
    });

    test('bulk ratings restamp in one pass', () async {
      final engine = FakeEngine();
      final c = _controller(engine);
      c.playTracks([_track('v1'), _track('v2')]);
      await _settle();
      final changed = c.updateTrackRatings({
        'v2': RatingStatus.like,
        'v9': RatingStatus.like,
      });
      expect(changed, 1);
      expect(c.state.queue[1].rating, RatingStatus.like);
      expect(c.state.current?.rating, isNot(RatingStatus.like));
      expect(c.updateTrackRatings({'v2': RatingStatus.like}), 0);
      expect(c.updateTrackRatings({}), 0);
    });

    test('bulk lengths fill only rows that have none', () async {
      final engine = FakeEngine();
      final c = _controller(engine);
      c.playTracks([_track('v1', secs: 0), _track('v2', secs: 0)]);
      await _settle();
      // The current row is also queue[0], so it tallies twice — the same
      // count bulk ratings report.
      final changed = c.updateTrackDurations({'v1': 145, 'v2': 222});
      expect(changed, 3);
      expect(c.state.current?.durationSec, _firstTrackLengthSec);
      expect(c.state.queue[0].durationSec, _firstTrackLengthSec);
      expect(c.state.queue[1].durationSec, _secondTrackLengthSec);
      // Known lengths are never overwritten; junk and empties are no-ops.
      expect(c.updateTrackDurations({'v1': 55}), 0);
      expect(c.state.queue[0].durationSec, _firstTrackLengthSec);
      expect(c.updateTrackDurations({'v1': 0, 'v2': -3, 'v9': 30}), 0);
      expect(c.updateTrackDurations(<String, int>{}), 0);
    });

    test('a resolved stream length lands on its queue row', () async {
      final engine = FakeEngine();
      final c = _controller(
        engine,
        streams: {
          'v1': const ResolvedStream(
            url: 'https://x/v1',
            bitrate: 128000,
            durationSec: 187,
          ),
        },
      );
      c.playTracks([_track('v1', secs: 0), _track('v2', secs: 0)]);
      await _settle();
      // Sources like home shelves ship no length, so the player response
      // is the only place this row's duration can come from.
      expect(c.state.current?.durationSec, _resolvedStreamLengthSec);
      expect(c.state.queue[0].durationSec, _resolvedStreamLengthSec);
      // A row that never resolved yet keeps its unknown length.
      expect(c.state.queue[1].durationSec, 0);
    });

    test('stats never overwrite known counts with -1', () async {
      final engine = FakeEngine();
      final c = _controller(engine);
      c.playTracks([_track('v1')]);
      await _settle();
      c.updateTrackStats('v1', 100, _dislikeCount);
      expect(c.state.current?.likeCount, 100);
      c.updateTrackStats('v1', -1, -1);
      expect(c.state.current?.likeCount, 100);
      expect(c.state.current?.dislikeCount, _dislikeCount);
    });

    test('metadata replaces generic artists and merges thumbs', () async {
      final engine = FakeEngine();
      final c = _controller(engine);
      c.playTracks([
        const Track(videoId: 'v1', title: 'T', artists: [ArtistRef('Release')]),
      ]);
      await _settle();
      c.updateTrackMetadata(
        'v1',
        artists: const [ArtistRef('Real', browseId: 'UC1')],
        album: const AlbumRef('R', kind: ReleaseKind.single),
        thumbnails: const [Thumbnail('https://x/a.jpg')],
        title: ' T ',
      );
      final t = c.state.current;
      if (t == null) fail('the played track is not current');
      expect(t.artistNames(), 'Real');
      expect(t.album?.kind, ReleaseKind.single);
      expect(t.thumbnails.map((e) => e.url), ['https://x/a.jpg']);
    });

    test('metadata backfills duration and ORs explicit', () async {
      final engine = FakeEngine();
      final c = _controller(engine);
      c.playTracks([
        const Track(videoId: 'v1', title: 'T'),
        const Track(videoId: 'v2', title: 'U', durationSec: 200),
      ]);
      await _settle();
      // Search rows carry no length: the panel duration fills it in.
      c.updateTrackMetadata(
        'v1',
        durationSec: _panelDurationSec,
        explicit: true,
      );
      expect(c.state.queue[0].durationSec, _panelDurationSec);
      expect(c.state.queue[0].explicit, isTrue);
      // Catalog durations win over later panel values.
      c.updateTrackMetadata('v2', durationSec: _panelDurationSec);
      expect(c.state.queue[1].durationSec, _catalogDurationSec);
      // Explicit never unmarks.
      c.updateTrackMetadata('v1', durationSec: _panelDurationSec);
      expect(c.state.queue[0].explicit, isTrue);
    });

    test('album kind merges, incoming name wins when set', () async {
      final engine = FakeEngine();
      final c = _controller(engine);
      c.playTracks([
        const Track(videoId: 'v1', title: 'T', album: AlbumRef('Kept')),
      ]);
      await _settle();
      c.updateTrackMetadata(
        'v1',
        album: const AlbumRef('Other', kind: ReleaseKind.ep, year: '2024'),
      );
      final t = c.state.current;
      if (t == null) fail('the played track is not current');
      expect(t.album?.name, 'Other');
      expect(t.album?.kind, ReleaseKind.ep);
      expect(t.album?.year, '2024');
      // Blank incoming name keeps the existing one (kind already known
      // stays untouched).
      c.updateTrackMetadata(
        'v1',
        album: const AlbumRef('', kind: ReleaseKind.album),
      );
      expect(c.state.current?.album?.name, 'Other');
      expect(c.state.current?.album?.kind, ReleaseKind.ep);
    });

    test('cycleRepeat walks OFF ALL ONE', () {
      final engine = FakeEngine();
      final c = _controller(engine);
      expect(c.state.repeat, RepeatMode.off);
      c.cycleRepeat();
      expect(c.state.repeat, RepeatMode.all);
      c.cycleRepeat();
      expect(c.state.repeat, RepeatMode.one);
      c.cycleRepeat();
      expect(c.state.repeat, RepeatMode.off);
    });
  });

  group('replaceUpcoming', () {
    test('swaps the tail, keeps history, index and playback', () async {
      final engine = FakeEngine();
      final c = _controller(engine);
      c.playTracks([_track('h0'), _track('cur'), _track('stale')]);
      c.playAt(1);
      await _settle();
      final plays = engine.playedUrls.length;
      final queued = c.replaceUpcoming([_track('cur'), _track('n1')]);
      expect(queued, 1);
      expect(c.state.queue.map((t) => t.videoId), ['h0', 'cur', 'n1']);
      expect(c.state.index, 1);
      expect(c.state.current?.videoId, 'cur');
      expect(engine.playedUrls.length, plays);
    });

    test('nothing new keeps the tail', () async {
      final engine = FakeEngine();
      final c = _controller(engine);
      c.playTracks([_track('a'), _track('b')]);
      c.playAt(1);
      await _settle();
      // Mix of only already-played tracks: nothing to swap in.
      expect(c.replaceUpcoming([_track('a'), _track('b')]), 0);
      expect(c.state.queue.map((t) => t.videoId), ['a', 'b']);
      expect(c.state.index, 1);
    });
  });

  group('backend restart recovery', () {
    /// Controller with a failing first engine, a factory minting fresh
    /// engines, and counted resolve/reset hooks.
    (PlayerController, FakeEngine, List<FakeEngine>, Map<String, int>) build({
      required FakeEngine first,
      bool failFresh = false,
      Future<ResolvedStream?> Function(String id)? resolve,
    }) {
      final made = <FakeEngine>[];
      final calls = <String, int>{};
      var resolves = 0;
      final c = PlayerController(
        engine: first,
        tube: FakeTube(),
        resolveStream: (id) async {
          calls['resolve'] = (calls['resolve'] ?? 0) + 1;
          resolves++;
          if (resolve != null) return resolve(id);

          return ResolvedStream(
            url: 'https://x/$id#$resolves',
            bitrate: _streamBitrateBps,
          );
        },
        resetStream: () async {
          calls['reset'] = (calls['reset'] ?? 0) + 1;
        },
        createEngine: () {
          final e = FakeEngine()..playResult = !failFresh;
          made.add(e);

          return e;
        },
        configDirPath: Directory.systemTemp
            .createTempSync('nt-restart-test')
            .path,
      );
      addTearDown(c.dispose);

      return (c, first, made, calls);
    }

    test('a stale failed start cannot overwrite a newer row', () async {
      final engine = FakeEngine();
      final resetStarted = Completer<void>();
      final resetGate = Completer<void>();
      final c = PlayerController(
        engine: engine,
        tube: FakeTube(),
        resolveStream: (id) async => id == 'v1'
            ? null
            : ResolvedStream(
                url: 'https://x/$id',
                bitrate: _streamBitrateBps,
              ),
        resetStream: () async {
          if (!resetStarted.isCompleted) resetStarted.complete();
          await resetGate.future;
        },
        configDirPath: Directory.systemTemp
            .createTempSync('nt-player-stale-start')
            .path,
      );
      addTearDown(c.dispose);

      c.playTracks([_track('v1'), _track('v2')]);
      await resetStarted.future;
      c.playAt(1);
      await _settle();
      await _settle();
      expect(c.state.current?.videoId, 'v2');
      expect(c.state.playing, isTrue);
      expect(c.state.error, isNull);

      resetGate.complete();
      await _settle();
      await _settle();

      expect(c.state.current?.videoId, 'v2');
      expect(c.state.playing, isTrue);
      expect(c.state.error, isNull);
    });

    test('dead resolve family recovers after reset + fresh engine', () async {
      final first = FakeEngine();
      var n = 0;
      final (c, _, made, calls) = build(
        first: first,
        resolve: (id) async {
          n++;
          // First family is dead (edge rejects it); post-reset mint works.
          if (n == 1) return null;

          return ResolvedStream(
            url: 'https://x/$id#fresh',
            bitrate: _streamBitrateBps,
          );
        },
      );
      c.playTracks([_track('v1')]);
      await _settle();
      await _settle();
      expect(c.state.playing, isTrue);
      expect(c.state.error, isNull);
      expect(made, hasLength(1));
      expect(first.released, isTrue);
      expect(calls['reset'], 1);
      expect(first.playedUrls, isEmpty);
      expect(made.single.playedUrls, ['https://x/v1#fresh']);
    });

    test(
      'dead engine opens recycle once, then play on the new handle',
      () async {
        final first = FakeEngine()..playResult = false;
        final (c, _, made, _) = build(first: first);
        c.playTracks([_track('v1')]);
        await _settle();
        await _settle();
        expect(c.state.playing, isTrue);
        expect(made, hasLength(1));
        // Initial open + same-handle retry both failed; the new handle
        // played exactly once.
        expect(first.playedUrls, hasLength(2));
        expect(made.single.playedUrls, hasLength(1));
      },
    );

    test(
      'a recycled backend that still fails surfaces the error once',
      () async {
        final first = FakeEngine()..playResult = false;
        final (c, _, made, _) = build(first: first, failFresh: true);
        c.playTracks([_track('v1')]);
        await _settle();
        await _settle();
        expect(c.state.playing, isFalse);
        expect(c.state.error, contains('Playback failed to start'));
        // One restart per episode: no recycle loop on a hopeless track.
        expect(made, hasLength(1));
      },
    );

    test('mid-stream failure resumes on the new handle', () async {
      final first = FakeEngine();
      final (c, _, made, _) = build(first: first);
      c.playTracks([_track('v1')]);
      await _settle();
      c.seekTo(_seekTargetMs);
      await _settle();
      first.playScript.add(false);
      first.fail('boom');
      await _settle();
      await _settle();
      expect(c.state.playing, isTrue);
      expect(c.state.error, isNull);
      expect(made, hasLength(1));
      expect(first.released, isTrue);
      // Resumed where the old handle died, not from zero.
      expect(made.single.pos, _seekTargetMs);
    });

    test('a timed out open stops the engine before giving up', () async {
      final engine = FakeEngine()
        ..playHook = (_) => Completer<String?>().future;
      final c = PlayerController(
        engine: engine,
        tube: FakeTube(),
        resolveStream: (id) async =>
            ResolvedStream(url: 'https://x/$id', bitrate: _streamBitrateBps),
        playTimeout: const Duration(milliseconds: 30),
        configDirPath: Directory.systemTemp
            .createTempSync('nt-player-timeout-stop')
            .path,
      );
      addTearDown(c.dispose);

      c.playTracks([_track('v1')]);
      await Future<void>.delayed(const Duration(milliseconds: 200));

      expect(engine.stopCalls, greaterThan(0));
    });

    test('hung engine open times out instead of wedging the track', () async {
      final first = FakeEngine()..playHook = (_) => Completer<String?>().future;
      final c = PlayerController(
        engine: first,
        tube: FakeTube(),
        resolveStream: (id) async =>
            ResolvedStream(url: 'https://x/$id', bitrate: _streamBitrateBps),
        playTimeout: const Duration(milliseconds: 200),
        configDirPath: Directory.systemTemp.createTempSync('nt-hang-test').path,
      );
      addTearDown(c.dispose);
      c.playTracks([_track('v1')]);
      // Two hung opens (initial + same-handle retry) at 200ms each,
      // then the error surfaces instead of spinning forever.
      await Future<void>.delayed(const Duration(seconds: 1));
      expect(c.state.playing, isFalse);
      expect(c.state.loading, isFalse);
      expect(c.state.error, contains('Playback failed to start'));
    });
  });

  group('queue edits', () {
    Future<PlayerController> playingQueue(
      FakeEngine engine,
      List<String> ids,
    ) async {
      final c = _controller(engine);
      c.playTracks(ids.map(_track).toList());
      await _settle();

      return c;
    }

    List<String> queueIds(PlayerController c) =>
        c.state.queue.map((t) => t.videoId).toList();

    test('enqueueTracks appends behind the queue and keeps playing', () async {
      final engine = FakeEngine();
      final c = await playingQueue(engine, ['v1', 'v2']);

      expect(c.enqueueTracks([_track('x1'), _track('x2')]), 2);
      expect(queueIds(c), ['v1', 'v2', 'x1', 'x2']);
      // The current song keeps its slot, its stream and its position.
      expect(c.state.index, 0);
      expect(c.state.current?.videoId, 'v1');
      expect(engine.playedUrls, ['https://x/v1']);
      expect(c.state.playing, isTrue);
      // Nothing to add is not an edit.
      expect(c.enqueueTracks(const []), 0);
      expect(queueIds(c), ['v1', 'v2', 'x1', 'x2']);
    });

    test('a repeat of a song already queued is kept', () async {
      final engine = FakeEngine();
      final c = await playingQueue(engine, ['v1', 'v2']);
      c.enqueueTracks([_track('v2')]);
      // Queueing a record twice is a request, not a slip to correct.
      expect(queueIds(c), ['v1', 'v2', 'v2']);
    });

    test('moveQueue reorders and tracks the current song', () async {
      final engine = FakeEngine();
      final c = await playingQueue(engine, ['v1', 'v2', 'v3', 'v4']);
      // Drag v1 (index 0, current) down past v2/v3 (adjusted target).
      c.moveQueue(0, 2);
      expect(queueIds(c), ['v2', 'v3', 'v1', 'v4']);
      expect(c.state.index, 2);
      expect(c.state.current?.videoId, 'v1');
      // Drag the last song above the current one: the current index
      // shifts down to keep pointing at v1.
      c.moveQueue(3, 0);
      expect(queueIds(c), ['v4', 'v2', 'v3', 'v1']);
      expect(c.state.index, 3);
      expect(c.state.current?.videoId, 'v1');
    });

    test('moveQueue ignores identity and out-of-range moves', () async {
      final engine = FakeEngine();
      final c = await playingQueue(engine, ['v1', 'v2']);
      final before = queueIds(c);
      c.moveQueue(0, 0);
      c.moveQueue(_rowIndexOutOfRange, 0);
      c.moveQueue(0, _targetIndexOutOfRange);
      expect(queueIds(c), before);
      expect(c.state.index, 0);
    });

    test('removeAt drops later songs without interrupting', () async {
      final engine = FakeEngine();
      final c = await playingQueue(engine, ['v1', 'v2', 'v3']);
      expect(c.removeAt(2), isTrue);
      expect(queueIds(c), ['v1', 'v2']);
      expect(c.state.index, 0);
      expect(c.state.current?.videoId, 'v1');
      expect(c.state.playing, isTrue);
      expect(c.removeAt(_removedIndexOutOfRange), isFalse);
    });

    test('removeAt before the current song shifts the index', () async {
      final engine = FakeEngine();
      final c = await playingQueue(engine, ['v1', 'v2', 'v3']);
      c.playAt(2);
      await _settle();
      expect(c.removeAt(0), isTrue);
      expect(queueIds(c), ['v2', 'v3']);
      expect(c.state.index, 1);
      expect(c.state.current?.videoId, 'v3');
    });

    test('removeAt on the current song advances to what lands there', () async {
      final engine = FakeEngine();
      final c = await playingQueue(engine, ['v1', 'v2', 'v3']);
      expect(c.removeAt(0), isTrue);
      await _settle();
      expect(queueIds(c), ['v2', 'v3']);
      expect(c.state.index, 0);
      expect(c.state.current?.videoId, 'v2');
      expect(engine.lastUrl, 'https://x/v2');
    });

    test('removing the last song clears the queue and stops', () async {
      final engine = FakeEngine();
      final c = await playingQueue(engine, ['v1']);
      expect(c.removeAt(0), isTrue);
      expect(c.state.queue, isEmpty);
      expect(c.state.index, -1);
      expect(c.state.current, isNull);
      expect(c.state.playing, isFalse);
    });

    test('fresh-start hold masks the old track ghost position', () async {
      final engine = FakeEngine()..dur = _trackDurationMs;
      final c = await playingQueue(engine, ['v1', 'v2']);
      c.next();
      await _settle();
      expect(c.state.current?.videoId, 'v2');
      expect(c.state.positionMs, 0);
      // The engine still reports the old track's position on the
      // first polls: held at 0 instead of teleporting the slider.
      engine.pos = _ghostPositionMs;
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect(c.state.positionMs, 0);
      // The engine restarts at 0: the hold releases and progress flows.
      engine.pos = 0;
      await Future<void>.delayed(const Duration(milliseconds: 600));
      engine.pos = _postHoldPositionMs;
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect(c.state.positionMs, _postHoldPositionMs);
    });

    test('a ghost that keeps advancing is still held at the start', () async {
      final engine = FakeEngine()..dur = _trackDurationMs;
      final c = await playingQueue(engine, ['v1', 'v2']);
      c.next();
      await _settle();
      expect(c.state.current?.videoId, 'v2');
      expect(c.state.positionMs, 0);
      // The outgoing track's position keeps running for a poll or two
      // after the next one opens. Moving is not proof of a restart: the
      // bar has to stay at the start instead of jumping forward and
      // sweeping back.
      engine.pos = _ghostPositionMs;
      await Future<void>.delayed(const Duration(milliseconds: 600));
      engine.pos = _advancingGhostPositionMs;
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect(c.state.positionMs, 0);
      // Back near zero is the restart: progress flows from there.
      engine.pos = 0;
      await Future<void>.delayed(const Duration(milliseconds: 600));
      engine.pos = _firstPollPositionMs;
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect(c.state.positionMs, _firstPollPositionMs);
    });

    test('insertAt restores a removed song for undo', () async {
      final engine = FakeEngine();
      final c = await playingQueue(engine, ['v1', 'v2', 'v3']);
      c.playAt(1);
      await _settle();
      final removed = c.state.queue[2];
      expect(c.removeAt(2), isTrue);
      expect(queueIds(c), ['v1', 'v2']);
      c.insertAt(2, removed);
      expect(queueIds(c), ['v1', 'v2', 'v3']);
      expect(c.state.index, 1);
      expect(c.state.current?.videoId, 'v2');
    });

    test('clearQueue keeps the current song playing', () async {
      final engine = FakeEngine();
      final c = await playingQueue(engine, ['v1', 'v2']);
      c.playAt(1);
      await _settle();
      c.clearQueue();
      expect(queueIds(c), ['v2']);
      expect(c.state.index, 0);
      expect(c.state.current?.videoId, 'v2');
      expect(c.state.playing, isTrue);
      expect(c.state.stopped, isFalse);
    });
  });
  group('sleep timer', () {
    Future<PlayerController> playing(
      FakeEngine engine,
      List<String> ids,
    ) async {
      final c = _controller(engine);
      c.playTracks(ids.map(_track).toList());
      await _settle();
      expect(c.state.playing, isTrue);

      return c;
    }

    test('duration pauses and disarms, keeping the stream', () async {
      final engine = FakeEngine();
      final c = await playing(engine, ['v1']);
      c.setSleepTimerDuration(const Duration(milliseconds: 40));
      expect(c.state.sleepTimerMode, SleepTimerMode.duration);
      expect(c.state.sleepTimerEndsAtMs, isNotNull);
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(c.state.playing, isFalse);
      expect(c.state.stopped, isFalse);
      expect(engine.playing, isFalse);
      expect(c.state.sleepTimerMode, SleepTimerMode.off);
      expect(c.state.sleepTimerEndsAtMs, isNull);
      // Stream kept loaded: resume continues instantly.
      c.play();
      expect(c.state.playing, isTrue);
    });

    test('cancel disarms the timer', () async {
      final engine = FakeEngine();
      final c = await playing(engine, ['v1']);
      c.setSleepTimerDuration(const Duration(milliseconds: 40));
      c.cancelSleepTimer();
      expect(c.state.sleepTimerMode, SleepTimerMode.off);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(c.state.playing, isTrue);
    });

    test('end of track pauses instead of advancing', () async {
      final engine = FakeEngine();
      final c = await playing(engine, ['v1', 'v2']);
      c.setSleepTimerEndOfTrack();
      engine.finish();
      await _settle();
      expect(c.state.current?.videoId, 'v1');
      expect(c.state.playing, isFalse);
      expect(c.state.sleepTimerMode, SleepTimerMode.off);
    });

    test('end of queue pauses at the tail without radio', () async {
      final engine = FakeEngine();
      final c = await playing(engine, ['v1', 'v2']);
      c.next();
      await _settle();
      expect(c.state.current?.videoId, 'v2');
      c.setSleepTimerEndOfQueue();
      engine.finish();
      await _settle();
      expect(c.state.current?.videoId, 'v2');
      expect(c.state.playing, isFalse);
      expect(c.state.sleepTimerMode, SleepTimerMode.off);
      // Queue untouched: no loop, no radio continuation.
      expect(c.state.queue.map((t) => t.videoId).toList(), ['v1', 'v2']);
    });

    test('end of queue mid-queue advances normally', () async {
      final engine = FakeEngine();
      final c = await playing(engine, ['v1', 'v2']);
      c.setSleepTimerEndOfQueue();
      engine.finish();
      await _settle();
      expect(c.state.current?.videoId, 'v2');
      expect(c.state.playing, isTrue);
      expect(c.state.sleepTimerMode, SleepTimerMode.endOfQueue);
    });

    test('setters ignore an empty player', () async {
      final engine = FakeEngine();
      final c = _controller(engine);
      c.setSleepTimerDuration(const Duration(minutes: 30));
      c.setSleepTimerEndOfTrack();
      c.setSleepTimerEndOfQueue();
      expect(c.state.sleepTimerMode, SleepTimerMode.off);
      expect(c.state.sleepTimerEndsAtMs, isNull);
    });

    test('stop clears an armed timer', () async {
      final engine = FakeEngine();
      final c = await playing(engine, ['v1']);
      c.setSleepTimerDuration(const Duration(milliseconds: 40));
      c.stop();
      expect(c.state.sleepTimerMode, SleepTimerMode.off);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(c.state.stopped, isTrue);
    });
  });

  group("the outgoing track's tail", () {
    /// One poll of the player's own ticker.
    Future<void> poll() =>
        Future<void>.delayed(const Duration(milliseconds: 600));

    test('a skip two seconds in does not pin the bar at 0:00', () async {
      final engine = FakeEngine();
      final c = _controller(engine);
      c.playTracks([_track('v1'), _track('v2')]);
      await _settle();

      // The engine starts the track and its first reports arrive, then the
      // user skips two seconds in — a floor low enough that the outgoing
      // tail's guard used to cover every position the new track could reach.
      engine.pos = _firstPollPositionMs;
      await poll();
      engine.pos = _skippedToPositionMs;
      await poll();
      expect(c.state.positionMs, _skippedToPositionMs);

      c.next();
      await _settle();
      engine.pos = 0;
      await poll();
      expect(c.state.positionMs, 0);

      // The tail may swallow a read or two, never more: within the cap the
      // bar has let go and is publishing the new track's own position.
      final reads = [2500, 3000, 3500, 4000];
      for (final pos in reads) {
        engine.pos = pos;
        await poll();
      }
      expect(
        c.state.positionMs,
        reads.last,
        reason: 'the bar cannot stay at 0:00 past the tail guard',
      );
    });

    test('a read far from the old floor is never hidden', () async {
      final engine = FakeEngine();
      final c = _controller(engine);
      c.playTracks([_track('v1'), _track('v2')]);
      await _settle();
      engine.pos = _firstPollPositionMs;
      await poll();
      engine.pos = _farAheadPositionMs;
      await poll();
      expect(c.state.positionMs, _farAheadPositionMs);

      // Skipped at the very end, so the new track reaches the old floor's
      // neighbourhood minutes later: that read is progress, not a tail.
      c.next();
      await _settle();
      engine.pos = 0;
      await poll();
      engine.pos = _nearOldFloorPositionMs;
      await poll();
      expect(c.state.positionMs, _nearOldFloorPositionMs);
    });

    test('the old tail is still hidden when it arrives late', () async {
      final engine = FakeEngine();
      final c = _controller(engine);
      c.playTracks([_track('v1'), _track('v2')]);
      await _settle();
      engine.pos = _firstPollPositionMs;
      await poll();
      engine.pos = _oldTailPositionMs;
      await poll();
      expect(c.state.positionMs, _oldTailPositionMs);

      // The backend keeps reporting where the last song stopped for a poll.
      c.next();
      await _settle();
      engine.pos = _oldTailPositionMs;
      await poll();
      expect(c.state.positionMs, 0);
      engine.pos = 0;
      await poll();
      engine.pos = _afterTailPositionMs;
      await poll();
      expect(c.state.positionMs, _afterTailPositionMs);
    });
  });

  group('output gain', () {
    /// A controller whose stream carries [loudnessDb], under a live read of
    /// the two settings the Settings page writes.
    PlayerController gainController(
      FakeEngine engine, {
      double Function()? attenuation,
      bool Function()? normalize,
      NormalizationLevel Function()? level,
      int Function()? ceilingPercent,
      double Function()? maxBoostDb,
      bool fixedUnityVolume = false,
      double? Function(String videoId)? cachedLoudnessFor,
      void Function(String videoId, double loudnessDb)? onLoudnessResolved,
      Future<String?> Function(String videoId)? cachedUrlFor,
      double? loudnessDb,
    }) {
      final c = PlayerController(
        engine: engine,
        tube: FakeTube(),
        resolveStream: (id) async => ResolvedStream(
          url: 'https://x/$id',
          bitrate: _opusBitrateBps,
          codec: 'opus',
          loudnessDb: loudnessDb,
        ),
        attenuationDb: attenuation,
        normalizeLoudness: normalize,
        normalizationLevel: level ?? () => NormalizationLevel.normal,
        volumeCeilingPercent: ceilingPercent,
        maxBoostDb: maxBoostDb,
        fixedUnityVolume: fixedUnityVolume,
        cachedLoudnessFor: cachedLoudnessFor,
        onLoudnessResolved: onLoudnessResolved,
        cachedUrlFor: cachedUrlFor,
        configDirPath: Directory.systemTemp
            .createTempSync('nt-player-gain')
            .path,
      );
      addTearDown(c.dispose);

      return c;
    }

    test('attenuation comes off the engine volume, not the slider', () async {
      final engine = FakeEngine();
      final c = gainController(engine, attenuation: () => _attenuationDb);
      c.playTracks([_track('v1')]);
      await _settle();

      // 6 dB is a hair over half the amplitude: 80 * 10^(-6/20) = 40.1.
      expect(engine.volume, _attenuatedVolume);
      expect(c.state.volume, _defaultVolume);
    });

    test('a loud track comes down and a quiet one comes up', () async {
      final engine = FakeEngine();
      final c = gainController(
        engine,
        normalize: () => true,
        loudnessDb: _loudLoudnessDb,
      );
      c.playTracks([_track('v1')]);
      await _settle();
      expect(engine.volume, _attenuatedVolume);
      expect(c.normalizationGainDb, closeTo(-_loudLoudnessDb, _exactTolerance));

      // The other direction: a master below the reference is lifted towards
      // it, so the toggle no longer only ever takes level away.
      final quietEngine = FakeEngine();
      final quietC = gainController(
        quietEngine,
        normalize: () => true,
        loudnessDb: _quietLoudnessDb,
      );
      quietC.playTracks([_track('v2')]);
      await _settle();
      expect(quietEngine.volume, _boostedVolume);
      expect(
        quietC.normalizationGainDb,
        closeTo(-_quietLoudnessDb, _exactTolerance),
      );
      // The state keeps the slider's own value, so the bar still reads what
      // the user set.
      expect(quietC.state.volume, _defaultVolume);
      // The loudness the resolver reported is on the state too, which is
      // where the pill reads it.
      expect(quietC.state.quality?.loudnessDb, _quietLoudnessDb);
    });

    test('the correction stops at the asymmetric caps (-12 / +6 dB)', () async {
      final loud = gainController(
        FakeEngine(),
        normalize: () => true,
        loudnessDb: _veryLoudLoudnessDb,
      );
      loud.playTracks([_track('v1')]);
      await _settle();
      expect(
        loud.normalizationGainDb,
        closeTo(-_cappedCutDb, _exactTolerance),
      );

      final quiet = gainController(
        FakeEngine(),
        normalize: () => true,
        loudnessDb: _veryQuietLoudnessDb,
      );
      quiet.playTracks([_track('v2')]);
      await _settle();
      expect(
        quiet.normalizationGainDb,
        closeTo(_cappedBoostDb, _exactTolerance),
      );
    });

    test('a boost passes full scale, and the host bounds how far', () async {
      final engine = FakeEngine();
      final c = gainController(
        engine,
        normalize: () => true,
        loudnessDb: _veryQuietLoudnessDb,
      );
      c.setVolume(100);
      c.playTracks([_track('v1')]);
      await _settle();

      // The controller asks for the +6 dB boost cap; clipping it to the
      // fader is what left quiet tracks quiet at the top of the slider.
      expect(engine.volume, _cappedBoostVolume);
      expect(engine.lastGain.linearVolume, 1.0);
      expect(engine.lastGain.boostDb, closeTo(_cappedBoostDb, _exactTolerance));
      // Desktop (mpv) and Android (LoudnessEnhancer) both amplify above unity;
      // iOS stops at full scale.
      expect(engineVolumeCeiling(AppPlatform.linux), greaterThan(100));
      expect(engineVolumeCeiling(AppPlatform.android), greaterThan(100));
      expect(engineVolumeCeiling(AppPlatform.ios), 100);
    });

    test(
      'mobile fixedUnityVolume stays at 100% and splits boost to boostDb',
      () async {
        final engine = FakeEngine();
        final c = gainController(
          engine,
          normalize: () => true,
          level: () => NormalizationLevel.loud,
          maxBoostDb: () => engineMaxBoostDb(AppPlatform.android),
          fixedUnityVolume: true,
          loudnessDb: 0.0, // -14 LUFS -> +3 dB to reach Loud (-11 LUFS)
        );
        expect(c.state.volume, 100);
        c.playTracks([_track('v1')]);
        await _settle();

        expect(c.normalizationGainDb, closeTo(3.0, _exactTolerance));
        expect(engine.lastGain.linearVolume, 1.0);
        expect(engine.lastGain.boostDb, closeTo(3.0, _exactTolerance));
      },
    );

    test('cached tracks restore saved loudnessDb for normalization', () async {
      final saved = <String, double>{};
      final firstEngine = FakeEngine();
      final online = gainController(
        firstEngine,
        normalize: () => true,
        level: () => NormalizationLevel.loud,
        fixedUnityVolume: true,
        onLoudnessResolved: (id, db) => saved[id] = db,
        loudnessDb: _loudLoudnessDb, // -8 LUFS -> -3 dB under Loud (-11 LUFS)
      );
      online.playTracks([_track('v1')]);
      await _settle();
      expect(saved['v1'], _loudLoudnessDb);

      final offlineEngine = FakeEngine();
      final offline = gainController(
        offlineEngine,
        normalize: () => true,
        level: () => NormalizationLevel.loud,
        fixedUnityVolume: true,
        cachedUrlFor: (id) async => 'http://127.0.0.1/cache/$id',
        cachedLoudnessFor: (id) => saved[id],
      );
      offline.playTracks([_track('v1')]);
      await _settle();
      expect(offline.normalizationGainDb, closeTo(-3.0, _exactTolerance));
      expect(offlineEngine.lastGain.boostDb, 0.0);
    });

    test(
      'on a unity-ceiling host cuts land in full and boosts stop at headroom',
      () async {
        // A unity-only host (iOS) stops at 100 %. A loud master is turned down
        // cleanly, and a quiet one can only be lifted by the headroom the
        // slider leaves before full scale — at 80 % about 1.9 dB, at full
        // scale none, because there is no headroom left to spend.
        final loud = gainController(
          FakeEngine(),
          normalize: () => true,
          ceilingPercent: () => _unityCeilingPercent,
          loudnessDb: _loudLoudnessDb,
        );
        loud.playTracks([_track('v1')]);
        await _settle();
        expect(
          loud.normalizationGainDb,
          closeTo(-_loudLoudnessDb, _exactTolerance),
        );
        expect(loud.engineVolume, _attenuatedVolume);

        final quiet = gainController(
          FakeEngine(),
          normalize: () => true,
          ceilingPercent: () => _unityCeilingPercent,
          loudnessDb: _quietLoudnessDb,
        );
        quiet.playTracks([_track('v2')]);
        await _settle();
        // 20·log10(100/80) ≈ 1.938 dB of headroom at the default 80 %.
        expect(
          quiet.normalizationGainDb,
          closeTo(_unityHeadroomBoostDb, _gainTolerance),
        );
        expect(
          quiet.engineVolume,
          closeTo(_unityVolumeAtHeadroom, _volumeTolerance),
        );

        // At full scale a unity player has no headroom left to boost into.
        final full = gainController(
          FakeEngine(),
          normalize: () => true,
          ceilingPercent: () => _unityCeilingPercent,
          loudnessDb: _quietLoudnessDb,
        );
        full.setVolume(100);
        full.playTracks([_track('v3')]);
        await _settle();
        expect(full.normalizationGainDb, closeTo(0, _exactTolerance));
        expect(full.engineVolume, 100);
      },
    );

    test(
      'on an amplifying host a boost stops at the +6 dB safety cap',
      () async {
        // mpv reaches 219 % (+6.8 dB), so the normaliser's +6 dB safety cap
        // wins cleanly without ever hitting mpv's hard ceiling.
        final veryQuiet = gainController(
          FakeEngine(),
          normalize: () => true,
          ceilingPercent: () => _mpvCeilingPercent,
          loudnessDb: _veryQuietLoudnessDb,
        );
        veryQuiet.setVolume(100);
        veryQuiet.playTracks([_track('v1')]);
        await _settle();
        expect(
          veryQuiet.normalizationGainDb,
          closeTo(_cappedBoostDb, _mpvBoostTolerance),
        );
        expect(veryQuiet.engineVolume, _cappedBoostVolume);
      },
    );

    test('an unknown loudness gets no correction', () async {
      // A downloaded file (or an HLS recovery) carries no loudness. Guessing
      // a cut for it would make it quieter than the user set; with no data
      // there is no correction, and it plays at the slider.
      final engine = FakeEngine();
      final c = gainController(
        engine,
        normalize: () => true,
        ceilingPercent: () => _unityCeilingPercent,
      );
      c.playTracks([_track('v1')]);
      await _settle();
      expect(c.normalizationGainDb, isNull);
      expect(engine.volume, _defaultVolume);
    });

    test('nothing is corrected unless normalisation is on', () async {
      final engine = FakeEngine();
      final c = gainController(
        engine,
        normalize: () => false,
        loudnessDb: _quietLoudnessDb,
      );
      c.playTracks([_track('v1')]);
      await _settle();
      expect(c.normalizationGainDb, isNull);
      expect(engine.volume, _defaultVolume);
    });

    test('the correction is off unless asked for', () async {
      final engine = FakeEngine();
      const loudnessDb = 6.0;
      var normalize = false;
      final c = gainController(
        engine,
        normalize: () => normalize,
        loudnessDb: loudnessDb,
      );
      c.playTracks([_track('v1')]);
      await _settle();
      expect(engine.volume, _defaultVolume);

      // Turning it on applies to the track already playing, rather than
      // waiting for the next one.
      normalize = true;
      c.refreshGain();
      await _settle();
      expect(engine.volume, _attenuatedVolume);
    });

    test('the trim applies with no track loaded', () async {
      final engine = FakeEngine();
      var attenuation = 0;
      final c = gainController(
        engine,
        attenuation: () => attenuation.toDouble(),
      );
      expect(engine.volume, _defaultVolume);

      attenuation = _heavyAttenuationDb;
      c.refreshGain();
      await _settle();
      // 20 dB is a tenth of the amplitude.
      expect(engine.volume, _heavyAttenuationVolume);
    });

    test("a skip re-applies the new track's own loudness", () async {
      final engine = FakeEngine();
      // A master sitting exactly at the reference leaves the volume alone,
      // so the skip below is what moves it.
      var loudness = 0.0;
      final c = PlayerController(
        engine: engine,
        tube: FakeTube(),
        resolveStream: (id) async => ResolvedStream(
          url: 'https://x/$id',
          bitrate: _opusBitrateBps,
          codec: 'opus',
          loudnessDb: id == 'v2' ? _loudLoudnessDb : loudness,
        ),
        normalizeLoudness: () => true,
        normalizationLevel: () => NormalizationLevel.normal,
        configDirPath: Directory.systemTemp
            .createTempSync('nt-player-skip-gain')
            .path,
      );
      addTearDown(c.dispose);
      c.playTracks([_track('v1')]);
      await _settle();
      expect(engine.volume, _defaultVolume);

      loudness = _loudLoudnessDb;
      c.playTracks([_track('v1'), _track('v2')], 1);
      await _settle();
      expect(engine.volume, _attenuatedVolume);
    });

    test('a stopped queue forgets the loudness', () async {
      final engine = FakeEngine();
      final c = gainController(
        engine,
        normalize: () => true,
        loudnessDb: _loudLoudnessDb,
      );
      c.playTracks([_track('v1')]);
      await _settle();
      expect(c.state.quality, isNotNull);

      c.stop();
      await _settle();
      expect(c.state.quality, isNull);
      // Back to the unnormalised slider.
      expect(engine.volume, _defaultVolume);
    });
  });

  group('missing audio backend', () {
    test('play refuses to start and explains, without the engine', () async {
      final engine = FakeEngine();
      final c = _controller(engine);
      // What a failed startup probe does before any play attempt.
      c.backendUnavailable = true;
      c.backendUnavailableReason = 'Install mpv, then restart.';
      c.playTracks([_track('v1')]);
      await _settle();
      expect(c.state.playing, isFalse);
      expect(c.state.loading, isFalse);
      expect(c.state.error, 'Install mpv, then restart.');
      // The engine is never touched: no open, no 20s hang.
      expect(engine.playedUrls, isEmpty);
    });

    test('a later play also fails fast while unavailable', () async {
      final engine = FakeEngine();
      final c = _controller(engine);
      c.playTracks([_track('v1'), _track('v2')]);
      await _settle();
      c.backendUnavailable = true;
      c.backendUnavailableReason = 'No backend.';
      c.next();
      await _settle();
      expect(c.state.playing, isFalse);
      expect(c.state.error, 'No backend.');
    });
  });

  group('a stream cut mid-track', () {
    // Where the edge's per-stream budget stopped this track.
    const wallMs = 55000;

    PlayerController withHls(
      FakeEngine engine, {
      required Future<ResolvedStream?> Function(String) hls,
    }) {
      final c = PlayerController(
        engine: engine,
        tube: FakeTube(),
        resolveStream: (id) async =>
            ResolvedStream(url: 'https://x/$id', bitrate: _streamBitrateBps),
        resolveHlsStream: hls,
        configDirPath: Directory.systemTemp
            .createTempSync('nt-player-hls')
            .path,
      );
      addTearDown(c.dispose);

      return c;
    }

    test('is reopened over HLS where it stopped', () async {
      final engine = FakeEngine();
      var hlsAsked = 0;
      final c = withHls(
        engine,
        hls: (id) async {
          hlsAsked++;

          return ResolvedStream(
            url: 'https://hls/$id',
            bitrate: 0,
            codec: 'hls',
            cacheable: false,
          );
        },
      );
      c.playTracks([_track('v1'), _track('v2')]);
      await _settle();
      engine.pos = wallMs;
      // A seek publishes the position at once (the fresh-start hold would
      // otherwise mask it for seconds); it is what the recovery resumes from.
      c.seekTo(wallMs);
      await _settle();

      await c.recoverStalledStream('v1', wallMs);
      expect(hlsAsked, 1);
      expect(engine.lastUrl, 'https://hls/v1');
      expect(engine.pos, wallMs, reason: 'resumes where the wall stopped it');
      expect(c.state.current?.videoId, 'v1');
      expect(c.state.playing, isTrue);
      expect(c.state.error, isNull);

      // One attempt per track: a second stall does not reopen it again.
      await c.recoverStalledStream('v1', wallMs);
      expect(hlsAsked, 1);
    });

    test('a pause during HLS recovery stays paused', () async {
      final engine = FakeEngine();
      final hlsGate = Completer<ResolvedStream?>();
      var hlsAsked = 0;
      final c = withHls(
        engine,
        hls: (id) async {
          hlsAsked++;

          return hlsGate.future;
        },
      );
      c.playTracks([_track('v1')]);
      await _settle();

      final recovery = c.recoverStalledStream('v1', wallMs);
      for (var i = 0; i < _pollAttempts && hlsAsked == 0; i++) {
        await _settle();
      }
      expect(hlsAsked, 1);
      c.togglePlayPause();
      expect(c.state.playing, isFalse);
      hlsGate.complete(
        const ResolvedStream(
          url: 'https://hls/v1',
          bitrate: 0,
          codec: 'hls',
          cacheable: false,
        ),
      );
      await recovery;

      expect(c.state.playing, isFalse);
      expect(engine.playing, isFalse);
      expect(engine.playedUrls, ['https://x/v1']);
    });

    test('a row adopted by the window gets a fresh HLS attempt', () async {
      final engine = FakeEngine();
      var hlsAsked = 0;
      final c = withHls(
        engine,
        hls: (id) async {
          hlsAsked++;

          return ResolvedStream(
            url: 'https://hls/$id',
            bitrate: 0,
            codec: 'hls',
            cacheable: false,
          );
        },
      );
      c.setRepeat(RepeatMode.one);
      c.playTracks([_track('v1')]);
      await _settle();

      await c.recoverStalledStream('v1', wallMs);
      expect(hlsAsked, 1);
      for (
        var i = 0;
        i < _pollAttempts && engine.queued != 'https://hls/v1';
        i++
      ) {
        await _settle();
      }
      expect(engine.queued, 'https://hls/v1');

      // Repeat-one hands the same row back through the rolling window. It
      // is a new playback episode, not a second stall of the old one.
      engine.advance();
      await _settle();
      await c.recoverStalledStream('v1', wallMs);

      expect(hlsAsked, 2);
    });

    test(
      'parks on the track with an error when HLS resolves nothing',
      () async {
        final engine = FakeEngine();
        final c = withHls(engine, hls: (id) async => null);
        c.playTracks([_track('v1'), _track('v2')]);
        for (var i = 0; i < _pollAttempts && engine.queued == null; i++) {
          await _settle();
        }
        expect(engine.queued, 'https://x/v2');

        await c.recoverStalledStream('v1', wallMs);
        expect(c.state.current?.videoId, 'v1');
        expect(c.state.playing, isFalse);
        expect(c.state.error, 'This track could not be streamed in full');
        expect(engine.queued, isNull);

        // The backend sliding into the queued entry is not adopted.
        engine.advance();
        await _settle();
        expect(c.state.current?.videoId, 'v1');
        expect(c.state.index, 0);
      },
    );
  });
}
