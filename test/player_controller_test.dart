// PlayerController tests with a fake engine and scripted stream/radio
// resolution: queue flow, shuffle/repeat, seeks, session round-trip, and
// metadata merges. No network, no audio.

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nixietube/core/player/player_engine.dart';
import 'package:nixietube/core/innertube/inner_tube.dart';
import 'package:nixietube/core/innertube/stream_resolver.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/core/player/player_controller.dart';
import 'package:nixietube/core/player/player_state.dart';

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
    if (playHook != null) return playHook!(url);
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

  @override
  Future<void> setVolume(int volume) async {
    this.volume = volume;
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

PlayerController _controller(
  FakeEngine engine, {
  Map<String, ResolvedStream?>? streams,
  List<Track>? radio,
  String? configDir,
  int Function()? onRefresh,
  int Function(String id)? onResolve,
}) {
  final tube = FakeTube();
  if (radio != null) tube.upcoming = radio;
  final c = PlayerController(
    engine: engine,
    tube: tube,
    resolveStream: (id) async {
      onResolve?.call(id);
      return streams == null
          ? ResolvedStream(url: 'https://x/$id', bitrate: 128000)
          : streams[id];
    },
    refreshStream: onRefresh == null
        ? null
        : () async {
            onRefresh();
          },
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
            ResolvedStream(url: 'https://x/$id', bitrate: 128000),
        seamlessPlayback: () => false,
        trackGapMs: () => 80,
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
      expect(engine.playedUrls, [
        'https://x/v1',
      ], reason: 'the gap is still running');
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
      c.seekTo(30000);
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
            bitrate: 128000,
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
            ResolvedStream(url: 'https://x/$id', bitrate: 128000),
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
      c.seekTo(5000);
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
      c.stop();
      expect(c.state.stopped, isTrue);
      // The delete goes through the save chain, so a write queued a moment
      // earlier cannot recreate the file behind it.
      await c.flushSession();
      expect(File('$dir/playback-session.json').existsSync(), isFalse);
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
      c.playTracks([_track('v1', secs: 200)]);
      await _settle();
      final epoch = c.state.seekEpoch;
      c.seekTo(999999);
      expect(c.state.positionMs, 200000);
      expect(c.state.seekEpoch, epoch + 1);
      c.seekTo(-5);
      expect(c.state.positionMs, 0);
    });

    test('volume clamps to 0..100', () {
      final engine = FakeEngine();
      final c = _controller(engine);
      c.setVolume(150);
      expect(c.state.volume, 100);
      c.setVolume(-3);
      expect(c.state.volume, 0);
    });

    test('a seek dropped while the song starts is asked for again', () async {
      // Seeking as a song comes up hands the seek to a player that is still
      // opening its stream, and that one throws it away: the bar showed the
      // tapped position while the audio kept playing from where it was.
      final engine = FakeEngine();
      final c = _controller(engine);
      c.playTracks([_track('v1', secs: 200)]);
      await _settle();
      engine.dropSeeks = 1;
      c.seekTo(42000);
      expect(engine.seekCalls, 1);
      expect(c.state.positionMs, 42000);

      // Rather than giving up on the target, it is asked for again once the
      // first attempt has had its window.
      await Future<void>.delayed(seekRetryAfter * 2);
      expect(engine.seekCalls, 2);
      expect(engine.pos, 42000);
      expect(c.state.positionMs, 42000);
    });

    test('a seek that lands is only asked for once', () async {
      final engine = FakeEngine();
      final c = _controller(engine);
      c.playTracks([_track('v1', secs: 200)]);
      await _settle();
      c.seekTo(42000);
      await Future<void>.delayed(seekRetryAfter + tickerInterval);
      expect(engine.seekCalls, 1);
      expect(c.state.positionMs, 42000);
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
      c.playTracks([_track('v1', secs: 200), _track('v2')]);
      await _settle();
      c.next();
      await _settle();
      c.seekTo(30000);
      c.togglePlayPause();
      await c.flushSession();
      final engine2 = FakeEngine();
      final c2 = _controller(engine2, configDir: dir);
      expect(await c2.restoreSession(), isTrue);
      expect(c2.state.current?.videoId, 'v2');
      expect(c2.state.index, 1);
      expect(c2.state.positionMs, 30000);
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
      c.seekTo(30000);
      c.togglePlayPause();
      await c.flushSession();
      final engine2 = FakeEngine();
      final c2 = _controller(engine2, configDir: dir);
      expect(await c2.restoreSession(), isTrue);
      // Playing the restored row starts where it was left, not at 0:00.
      c2.togglePlayPause();
      await _settle();
      expect(engine2.pos, 30000);
      expect(c2.state.playing, isTrue);
    });

    test('restore fails without a session', () async {
      final engine = FakeEngine();
      final c = _controller(engine);
      expect(await c.restoreSession(), isFalse);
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
      expect(c.state.current?.durationSec, 145);
      expect(c.state.queue[0].durationSec, 145);
      expect(c.state.queue[1].durationSec, 222);
      // Known lengths are never overwritten; junk and empties are no-ops.
      expect(c.updateTrackDurations({'v1': 55}), 0);
      expect(c.state.queue[0].durationSec, 145);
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
      expect(c.state.current?.durationSec, 187);
      expect(c.state.queue[0].durationSec, 187);
      // A row that never resolved yet keeps its unknown length.
      expect(c.state.queue[1].durationSec, 0);
    });

    test('stats never overwrite known counts with -1', () async {
      final engine = FakeEngine();
      final c = _controller(engine);
      c.playTracks([_track('v1')]);
      await _settle();
      c.updateTrackStats('v1', 100, 5);
      expect(c.state.current?.likeCount, 100);
      c.updateTrackStats('v1', -1, -1);
      expect(c.state.current?.likeCount, 100);
      expect(c.state.current?.dislikeCount, 5);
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
      final t = c.state.current!;
      expect(t.artistNames(), 'Real');
      expect(t.album?.kind, ReleaseKind.single);
      expect(t.thumbnails.map((e) => e.url), ['https://x/a.jpg']);
    });

    test('metadata backfills duration and ORs explicit', () async {
      final engine = FakeEngine();
      final c = _controller(engine);
      c.playTracks([
        const Track(videoId: 'v1', title: 'T', durationSec: 0),
        const Track(videoId: 'v2', title: 'U', durationSec: 200),
      ]);
      await _settle();
      // Search rows carry no length: the panel duration fills it in.
      c.updateTrackMetadata('v1', durationSec: 178, explicit: true);
      expect(c.state.queue[0].durationSec, 178);
      expect(c.state.queue[0].explicit, isTrue);
      // Catalog durations win over later panel values.
      c.updateTrackMetadata('v2', durationSec: 178);
      expect(c.state.queue[1].durationSec, 200);
      // Explicit never unmarks.
      c.updateTrackMetadata('v1', durationSec: 178);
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
      final t = c.state.current!;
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
            bitrate: 128000,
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

    test('dead resolve family recovers after reset + fresh engine', () async {
      final first = FakeEngine();
      var n = 0;
      final (c, _, made, calls) = build(
        first: first,
        resolve: (id) async {
          n++;
          // First family is dead (edge rejects it); post-reset mint works.
          if (n == 1) return null;
          return ResolvedStream(url: 'https://x/$id#fresh', bitrate: 128000);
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
      c.seekTo(42000);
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
      expect(made.single.pos, 42000);
    });

    test('hung engine open times out instead of wedging the track', () async {
      final first = FakeEngine()..playHook = (_) => Completer<String?>().future;
      final c = PlayerController(
        engine: first,
        tube: FakeTube(),
        resolveStream: (id) async =>
            ResolvedStream(url: 'https://x/$id', bitrate: 128000),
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
      c.moveQueue(5, 0);
      c.moveQueue(0, 9);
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
      expect(c.removeAt(7), isFalse);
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
      final engine = FakeEngine()..dur = 200000;
      final c = await playingQueue(engine, ['v1', 'v2']);
      c.next();
      await _settle();
      expect(c.state.current?.videoId, 'v2');
      expect(c.state.positionMs, 0);
      // The engine still reports the old track's position on the
      // first polls: held at 0 instead of teleporting the slider.
      engine.pos = 180000;
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect(c.state.positionMs, 0);
      // The engine restarts at 0: the hold releases and progress flows.
      engine.pos = 0;
      await Future<void>.delayed(const Duration(milliseconds: 600));
      engine.pos = 2500;
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect(c.state.positionMs, 2500);
    });

    test('a ghost that keeps advancing is still held at the start', () async {
      final engine = FakeEngine()..dur = 200000;
      final c = await playingQueue(engine, ['v1', 'v2']);
      c.next();
      await _settle();
      expect(c.state.current?.videoId, 'v2');
      expect(c.state.positionMs, 0);
      // The outgoing track's position keeps running for a poll or two
      // after the next one opens. Moving is not proof of a restart: the
      // bar has to stay at the start instead of jumping forward and
      // sweeping back.
      engine.pos = 180000;
      await Future<void>.delayed(const Duration(milliseconds: 600));
      engine.pos = 181500;
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect(c.state.positionMs, 0);
      // Back near zero is the restart: progress flows from there.
      engine.pos = 0;
      await Future<void>.delayed(const Duration(milliseconds: 600));
      engine.pos = 900;
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect(c.state.positionMs, 900);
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

  group('the outgoing track\'s tail', () {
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
      engine.pos = 900;
      await poll();
      engine.pos = 2000;
      await poll();
      expect(c.state.positionMs, 2000);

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
      engine.pos = 900;
      await poll();
      engine.pos = 210000;
      await poll();
      expect(c.state.positionMs, 210000);

      // Skipped at the very end, so the new track reaches the old floor's
      // neighbourhood minutes later: that read is progress, not a tail.
      c.next();
      await _settle();
      engine.pos = 0;
      await poll();
      engine.pos = 208000;
      await poll();
      expect(c.state.positionMs, 208000);
    });

    test('the old tail is still hidden when it arrives late', () async {
      final engine = FakeEngine();
      final c = _controller(engine);
      c.playTracks([_track('v1'), _track('v2')]);
      await _settle();
      engine.pos = 900;
      await poll();
      engine.pos = 120000;
      await poll();
      expect(c.state.positionMs, 120000);

      // The backend keeps reporting where the last song stopped for a poll.
      c.next();
      await _settle();
      engine.pos = 120000;
      await poll();
      expect(c.state.positionMs, 0);
      engine.pos = 0;
      await poll();
      engine.pos = 3000;
      await poll();
      expect(c.state.positionMs, 3000);
    });
  });

  group('output gain', () {
    /// A controller whose stream carries [loudnessDb], under a live read of
    /// the two settings the Settings page writes.
    PlayerController gainController(
      FakeEngine engine, {
      double Function()? attenuation,
      bool Function()? normalize,
      double? loudnessDb,
    }) {
      final c = PlayerController(
        engine: engine,
        tube: FakeTube(),
        resolveStream: (id) async => ResolvedStream(
          url: 'https://x/$id',
          bitrate: 160000,
          codec: 'opus',
          loudnessDb: loudnessDb,
        ),
        attenuationDb: attenuation,
        normalizeLoudness: normalize,
        configDirPath: Directory.systemTemp
            .createTempSync('nt-player-gain')
            .path,
      );
      addTearDown(c.dispose);
      return c;
    }

    test('attenuation comes off the engine volume, not the slider', () async {
      final engine = FakeEngine();
      final c = gainController(engine, attenuation: () => 6);
      c.playTracks([_track('v1')]);
      await _settle();

      // 6 dB is a hair over half the amplitude: 80 * 10^(-6/20) = 40.1.
      expect(engine.volume, 40);
      expect(c.state.volume, 80);
    });

    test(
      'a loud track is brought to the reference, a quiet one left',
      () async {
        final engine = FakeEngine();
        final c = gainController(engine, normalize: () => true, loudnessDb: 6);
        c.playTracks([_track('v1')]);
        await _settle();
        expect(engine.volume, 40);

        // The same correction is a no-op on a track already at or below the
        // reference: normalisation never amplifies.
        final quietEngine = FakeEngine();
        final quietC = gainController(
          quietEngine,
          normalize: () => true,
          loudnessDb: -6,
        );
        quietC.playTracks([_track('v2')]);
        await _settle();
        expect(quietEngine.volume, 80);
        // The loudness the resolver reported is on the state too, which is
        // where the pill reads it.
        expect(quietC.state.quality?.loudnessDb, -6);
      },
    );

    test('the correction is off unless asked for', () async {
      final engine = FakeEngine();
      final loudnessDb = 6.0;
      var normalize = false;
      final c = gainController(
        engine,
        normalize: () => normalize,
        loudnessDb: loudnessDb,
      );
      c.playTracks([_track('v1')]);
      await _settle();
      expect(engine.volume, 80);

      // Turning it on applies to the track already playing, rather than
      // waiting for the next one.
      normalize = true;
      c.refreshGain();
      await _settle();
      expect(engine.volume, 40);
    });

    test('the trim applies with no track loaded', () async {
      final engine = FakeEngine();
      var attenuation = 0;
      final c = gainController(
        engine,
        attenuation: () => attenuation.toDouble(),
      );
      expect(engine.volume, 80);

      attenuation = 20;
      c.refreshGain();
      await _settle();
      // 20 dB is a tenth of the amplitude.
      expect(engine.volume, 8);
    });

    test('a skip re-applies the new track\'s own loudness', () async {
      final engine = FakeEngine();
      var loudness = -2.0;
      final c = PlayerController(
        engine: engine,
        tube: FakeTube(),
        resolveStream: (id) async => ResolvedStream(
          url: 'https://x/$id',
          bitrate: 160000,
          codec: 'opus',
          loudnessDb: id == 'v2' ? 6.0 : loudness,
        ),
        normalizeLoudness: () => true,
        configDirPath: Directory.systemTemp
            .createTempSync('nt-player-skip-gain')
            .path,
      );
      addTearDown(c.dispose);
      c.playTracks([_track('v1')]);
      await _settle();
      expect(engine.volume, 80);

      loudness = 6;
      c.playTracks([_track('v1'), _track('v2')], 1);
      await _settle();
      expect(engine.volume, 40);
    });

    test('a stopped queue forgets the loudness', () async {
      final engine = FakeEngine();
      final c = gainController(engine, normalize: () => true, loudnessDb: 6);
      c.playTracks([_track('v1')]);
      await _settle();
      expect(c.state.quality, isNotNull);

      c.stop();
      await _settle();
      expect(c.state.quality, isNull);
      // Back to the unnormalised slider.
      expect(engine.volume, 80);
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
}
