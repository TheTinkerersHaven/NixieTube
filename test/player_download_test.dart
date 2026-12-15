// Download-ahead: how many queue rows the controller asks the cache to
// keep, and that the Settings value is what decides it. No audio, no
// network.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:nixietube/core/innertube/stream_resolver.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/core/player/player_controller.dart';

import 'fakes.dart';

/// How long the fixture tracks run.
const _trackDurationSec = 200;

/// Turns the settling wait gets before it gives up: about a second at 20 ms
/// a turn.
const _untilTurns = 50;

/// Bitrate the fake stream resolver answers with.
const _streamBitrate = 128000;

/// Queue lengths the tests play: one longer than the window, one short, and
/// a long one for the runaway count.
const _queueTracks = 10;
const _shortQueueTracks = 4;
const _longQueueTracks = 20;

/// Download-ahead counts the tests set in Settings, and the ceiling the
/// controller stops a runaway one at (the slider's own limit).
const _aheadRows = 5;
const _runawayAheadRows = 40;
const _aheadCeilingRows = 10;

Track _track(String id) => Track(
  videoId: id,
  title: 'Song $id',
  artists: const [ArtistRef('Artist')],
  album: const AlbumRef('Album'),
  durationSec: _trackDurationSec,
);

/// Waits until [check] holds, up to about a second.
Future<void> _until(bool Function() check) async {
  for (var i = 0; i < _untilTurns && !check(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

void main() {
  late List<String> downloads;
  late int ahead;
  late PlayerController controller;

  void build() {
    final dir = Directory.systemTemp.createTempSync('nt-download');
    addTearDown(() => dir.deleteSync(recursive: true));
    downloads = [];
    controller = PlayerController(
      engine: FakeEngine(),
      tube: FakeTube(),
      resolveStream: (id) async =>
          ResolvedStream(url: 'https://x/$id', bitrate: _streamBitrate),
      downloadTrack: (videoId) async {
        downloads.add(videoId);
      },
      downloadAhead: () => ahead,
      configDirPath: dir.path,
    );
    addTearDown(controller.dispose);
  }

  List<Track> queue(int count) => [
    for (var i = 1; i <= count; i++) _track('v$i'),
  ];

  test(
    'the setting decides how many rows past the current one download',
    () async {
      build();
      ahead = _aheadRows;

      controller.playTracks(queue(_queueTracks));

      await _until(() => downloads.length >= _aheadRows);
      // Never the track being played: the proxy captures that one.
      expect(downloads, ['v2', 'v3', 'v4', 'v5', 'v6']);
    },
  );

  test('a count below one still downloads the immediate next row', () async {
    build();
    ahead = 0;

    controller.playTracks(queue(_shortQueueTracks));

    await _until(() => downloads.isNotEmpty);
    expect(downloads, ['v2']);
  });

  test('a downloaded row opens without a resolve at all', () async {
    var resolves = 0;
    final dir = Directory.systemTemp.createTempSync('nt-download');
    addTearDown(() => dir.deleteSync(recursive: true));
    final player = PlayerController(
      engine: FakeEngine(),
      tube: FakeTube(),
      resolveStream: (id) async {
        resolves++;

        return ResolvedStream(url: 'https://x/$id', bitrate: _streamBitrate);
      },
      cachedUrlFor: (id) async =>
          id == 'v1' ? 'http://127.0.0.1:9/cached/v1' : null,
      isCached: (id) => id == 'v1',
      configDirPath: dir.path,
    );
    addTearDown(player.dispose);

    player.playTracks(queue(2));
    await _until(() => player.state.current?.videoId == 'v1');

    expect(player.state.error, isNull);
    expect(player.state.current?.videoId, 'v1');
    // The whole point of a download: the network is never asked.
    expect(resolves, 0);
  });

  test(
    'a row that cannot be opened gives way to the next downloaded one',
    () async {
      final dir = Directory.systemTemp.createTempSync('nt-download');
      addTearDown(() => dir.deleteSync(recursive: true));
      final player = PlayerController(
        engine: FakeEngine(),
        tube: FakeTube(),
        resolveStream: (id) async => id == 'v2'
            ? null
            : ResolvedStream(url: 'https://x/$id', bitrate: _streamBitrate),
        cachedUrlFor: (id) async =>
            id == 'v3' ? 'http://127.0.0.1:9/cached/v3' : null,
        isCached: (id) => id == 'v3',
        configDirPath: dir.path,
      );
      addTearDown(player.dispose);

      player.playTracks(queue(3));
      await _until(() => player.state.current?.videoId == 'v1');
      player.next();

      // v2 has no stream, so the queue moves to the downloaded row behind it
      // instead of stopping on the error.
      await _until(() => player.state.index == 2);
      expect(player.state.current?.videoId, 'v3');
      expect(player.state.error, isNull);
    },
  );

  test('a runaway count stops at the slider ceiling', () async {
    build();
    ahead = _runawayAheadRows;

    controller.playTracks(queue(_longQueueTracks));

    await _until(() => downloads.length >= _aheadCeilingRows);
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(downloads, hasLength(_aheadCeilingRows));
    expect(downloads.last, 'v11');
  });

  test(
    'a song enqueued into the window downloads without a track change',
    () async {
      build();
      ahead = _aheadRows;

      controller.playTracks(queue(_shortQueueTracks));
      await _until(() => downloads.isNotEmpty);
      downloads.clear();

      // Played next, and appended behind the last row: both land inside the
      // window, and both are asked for now rather than when the next track
      // opens.
      controller.enqueueNext(_track('n1'));
      controller.enqueueTracks([_track('n2')]);

      await _until(
        () => downloads.contains('n1') && downloads.contains('n2'),
      );
      expect(downloads, containsAll(['n1', 'n2']));
      // The song playing is still the proxy's to capture.
      expect(downloads, isNot(contains('v1')));
    },
  );
}
