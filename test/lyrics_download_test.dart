// Lyrics travel with a kept download: the chain's winner is saved beside the
// audio, and playing the song reads it back instead of asking the providers
// again — which is what makes the words available offline.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nixietube/core/artwork/artwork_store.dart';
import 'package:nixietube/core/innertube/lyrics.dart';
import 'package:nixietube/core/innertube/stream_resolver.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/core/player/audio_cache.dart';
import 'package:nixietube/core/player/downloads.dart';
import 'package:nixietube/core/player/player_controller.dart';
import 'package:nixietube/sys/sys_config.dart';
import 'package:nixietube/ui/app_state.dart';

import 'fakes.dart';

const _track = Track(
  videoId: 'v1',
  title: 'Song',
  artists: [ArtistRef('Artist')],
  durationSec: 60,
);

/// The answer the fake provider gives: two timed lines.
const _lines = [
  LyricLine(timeMs: 0, text: 'First line', endMs: 1000),
  LyricLine(timeMs: 1000, text: 'Second line', endMs: 2000),
];

/// The stored file's bytes, arbitrary but distinctive.
const _body = [1, 2, 3, 4];

/// Turns the event loop over until [check] holds, up to about a second.
Future<void> _until(bool Function() check) async {
  for (var turn = 0; turn < 100 && !check(); turn++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  /// A state with one kept download on disk and a fake lyrics provider.
  Future<({AppState state, Downloads downloads, int Function() calls})> boot(
    List<LyricLine> Function() answer,
  ) async {
    final dir = Directory.systemTemp.createTempSync('nt-lyrics-dl');
    addTearDown(() => dir.deleteSync(recursive: true));
    final cacheDir = Directory('${dir.path}/cache')..createSync();
    final downloadsDir = Directory('${dir.path}/downloads')..createSync();
    File('${downloadsDir.path}/v1.audio').writeAsBytesSync(_body);
    final cache = AudioCache(
      resolveUrl: (_) async => null,
      dirPath: cacheDir.path,
      downloadsDirPath: downloadsDir.path,
    );
    addTearDown(cache.close);
    final downloads = Downloads(cache);
    addTearDown(downloads.dispose);
    final tube = FakeTube();
    addTearDown(tube.close);
    final player = PlayerController(
      engine: FakeEngine(),
      tube: tube,
      resolveStream: (id) async =>
          ResolvedStream(url: 'https://x/$id', bitrate: 1),
      configDirPath: dir.path,
    );
    addTearDown(player.dispose);
    final art = ArtworkStore(cacheDirPath: '${dir.path}/art');
    addTearDown(art.close);
    var calls = 0;
    final state = AppState(
      tube: tube,
      player: player,
      art: art,
      config: SysConfig(configPath: '${dir.path}/config.properties'),
      openUrl: (_) async {},
      downloads: downloads,
      lyricFetchers: {
        LyricsSource.lrclib: (_) async {
          calls++;

          return answer();
        },
      },
    );
    addTearDown(state.dispose);
    state.setLyricsProviders([LyricsSource.lrclib]);

    return (state: state, downloads: downloads, calls: () => calls);
  }

  test("a download keeps the chain's winner beside the track", () async {
    final (:state, :downloads, :calls) = await boot(() => _lines);

    await state.downloadTrack(_track);

    expect(calls(), 1);
    final stored = downloads.lyricsOf('v1');
    expect(stored, isNotNull);
    expect(stored?['source'], LyricsSource.lrclib.name);
    expect(stored?['lines'], hasLength(_lines.length));

    // Playing the song reads the saved words: no second lookup, and the tab
    // shows them with the provider that answered.
    state.player.playTracks([_track]);
    await _until(() => state.lyrics.isNotEmpty);
    expect(state.lyrics.map((line) => line.text), [
      'First line',
      'Second line',
    ]);
    expect(state.lyricsProvider, LyricsSource.lrclib);
    expect(calls(), 1);
  });

  test('a chain that misses stores no lyrics', () async {
    final (:state, :downloads, :calls) = await boot(() => const []);

    await state.downloadTrack(_track);

    expect(calls(), greaterThan(0));
    expect(downloads.lyricsOf('v1'), isNull);
  });

  test('removing the download takes its lyrics with it', () async {
    final (:state, :downloads, :calls) = await boot(() => _lines);
    await state.downloadTrack(_track);
    expect(downloads.lyricsOf('v1'), isNotNull);

    downloads.remove('v1');

    expect(downloads.lyricsOf('v1'), isNull);
  });
}
