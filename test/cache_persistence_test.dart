// SQLite cache persistence for AppState: recents, play counts, track
// enrichment and artist avatars load capped and survive restarts, and queued
// writes coalesce into a microtask and flush cleanly.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nixietube/core/artwork/artwork_store.dart';
import 'package:nixietube/core/innertube/inner_tube.dart';
import 'package:nixietube/core/innertube/stream_resolver.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/core/player/player_controller.dart';
import 'package:nixietube/database/json_migration.dart';
import 'package:nixietube/database/local_cache.dart';
import 'package:nixietube/sys/artist_logo.dart';
import 'package:nixietube/sys/deezer.dart';
import 'package:nixietube/sys/facts.dart';
import 'package:nixietube/sys/musicbrainz.dart';
import 'package:nixietube/sys/sys_config.dart';
import 'package:nixietube/sys/theaudiodb.dart';
import 'package:nixietube/sys/wikipedia.dart';
import 'package:nixietube/ui/app_state.dart';

import 'fakes.dart';
import 'mock_dio.dart';

/// Ids the play-count store is seeded with: five past the cap, so the five
/// least played fall off.
const _seededPlayCountRows = 305;

/// How many played ids the store keeps.
const _playCountCap = 300;

/// The count the last seeded id carries: the heaviest rotation, kept.
const _topPlayCount = 305;

void main() {
  late Directory dir;

  setUp(() => dir = Directory.systemTemp.createTempSync('nt-cache-persist'));
  tearDown(() {
    try {
      dir.deleteSync(recursive: true);
    } on Object catch (_) {}
  });

  /// Boots an AppState backed by [localCache] on [dir].
  AppState boot(LocalCache localCache) {
    final tube = InnerTube(localCache: localCache);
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
    final state = AppState(
      tube: tube,
      player: player,
      art: art,
      config: SysConfig(configPath: '${dir.path}/config.properties'),
      openUrl: (_) async {},
      localCache: localCache,
    );
    addTearDown(state.dispose);

    return state;
  }

  test('recents load deduped and newest first from SQLite', () async {
    final cache = await LocalCache.openInMemory();
    addTearDown(cache.close);
    await cache.saveLocalRecents(const [
      Track(videoId: 'v1', title: 'One'),
      Track(videoId: 'v2', title: 'Two'),
      Track(videoId: 'v1', title: 'One (again)'),
      Track(videoId: '', title: 'Broken'),
    ]);

    final state = boot(cache);
    await state.loadLocalCaches();

    expect(state.localRecents.map((t) => t.videoId).toList(), ['v1', 'v2']);
    expect(state.localRecents.first.title, 'One');
  });

  test('play counts load capped to the most played', () async {
    final cache = await LocalCache.openInMemory();
    addTearDown(cache.close);
    await cache.savePlayCounts({
      for (var i = 0; i < _seededPlayCountRows; i++) 'v$i': i + 1,
    });

    final state = boot(cache);
    await state.loadLocalCaches();

    expect(state.playCounts.length, _playCountCap);
    // The least played fall off, the heavy rotation stays.
    expect(state.playCounts.containsKey('v0'), isFalse);
    expect(state.playCounts['v304'], _topPlayCount);
  });

  test('a play persists both hot caches to SQLite across restarts', () async {
    final dbPath = '${dir.path}/nixietube.db';
    final cache1 = await LocalCache.open(path: dbPath);
    final state1 = boot(cache1);

    state1.player.playTracks([const Track(videoId: 'v9', title: 'Nine')]);
    await Future<void>.delayed(Duration.zero);
    await state1.flushCaches();
    await cache1.close();

    final cache2 = await LocalCache.open(path: dbPath);
    addTearDown(cache2.close);
    final state2 = boot(cache2);
    await state2.loadLocalCaches();

    expect(state2.localRecents.map((t) => t.videoId).toList(), ['v9']);
    expect(state2.playCounts, {'v9': 1});
  });

  test('flushCaches is safe with nothing queued', () async {
    final cache = await LocalCache.openInMemory();
    addTearDown(cache.close);
    final state = boot(cache);

    await state.flushCaches();
    await state.flushCaches();

    expect(await cache.loadLocalRecents(), isEmpty);
  });

  test(
    'legacy JSON setup migrates into SQLite and feeds all wired services',
    () async {
      final cacheDir = Directory('${dir.path}/cache')..createSync();
      final now = DateTime.utc(2026, 6);
      final nowSec = now.millisecondsSinceEpoch ~/ 1000;

      File('${dir.path}/localRecents.json').writeAsStringSync(
        jsonEncode([
          const Track(
            videoId: 'v1',
            title: 'Digital Love',
            artists: [ArtistRef('Daft Punk', browseId: 'UCdaft')],
            album: AlbumRef('Discovery', browseId: 'MPREdisc', year: '2001'),
          ).toJson(),
        ]),
      );
      File('${dir.path}/playCounts.json').writeAsStringSync(
        jsonEncode({'v1': 5}),
      );
      File('${cacheDir.path}/square-covers.json').writeAsStringSync(
        jsonEncode({'v1': 'https://lh3.googleusercontent.com/sq1=w544-h544'}),
      );
      File('${dir.path}/artist-logos.json').writeAsStringSync(
        jsonEncode({
          artistLogoKey('Daft Punk'): {
            'at': nowSec,
            'urls': [
              {'url': 'https://commons/daft.svg', 'source': 'wikidata'},
            ],
          },
        }),
      );
      File('${dir.path}/metadata-facts.json').writeAsStringSync(
        jsonEncode({
          'track|daft punk|digital love': {
            'at': nowSec,
            'facts': {
              'genres': ['French House'],
              'album': 'Discovery',
              'label': 'Virgin',
              'released': '2001-03-12',
              'about': 'French electronic duo.',
              'aboutSource': 'wikipedia',
              'releaseSource': 'musicBrainz',
            },
          },
        }),
      );

      final dbPath = '${dir.path}/nixietube.db';
      final localCache = await LocalCache.open(path: dbPath);
      addTearDown(localCache.close);
      final config = SysConfig(configPath: '${dir.path}/config.properties');

      final migrator = JsonCacheMigrator(
        cache: localCache,
        configDirPath: dir.path,
        cacheDirPath: cacheDir.path,
        config: config,
        now: () => now,
      );
      expect(migrator.hasPendingLegacyData(), isTrue);
      final report = await migrator.migrate();
      expect(report.hasFailures, isFalse);
      expect(migrator.hasPendingLegacyData(), isFalse);

      // AppState reads migrated recents and play counts.
      final state = boot(localCache);
      await state.loadLocalCaches();
      expect(state.localRecents.map((t) => t.videoId).toList(), ['v1']);
      expect(state.playCounts, {'v1': 5});

      // InnerTube reads migrated square covers.
      final tube = InnerTube(localCache: localCache);
      addTearDown(tube.close);
      await tube.loadSquareCovers();
      expect(
        tube.cachedSquareCover('v1'),
        'https://lh3.googleusercontent.com/sq1=w544-h544',
      );

      final offlineDio = mockDio((_) async => throw StateError('no network'));

      // ArtistLogoService reads migrated logo candidates with no network call.
      final logos = ArtistLogoService(
        musicbrainz: MusicBrainzService(
          dio: offlineDio,
          minInterval: Duration.zero,
        ),
        wikipedia: WikipediaService(dio: offlineDio),
        audioDb: TheAudioDbService(dio: offlineDio),
        localCache: localCache,
        now: () => now.add(const Duration(days: 1)),
      );
      final candidates = await logos.candidates('Daft Punk');
      expect(candidates.map((c) => c.url).toList(), [
        'https://commons/daft.svg',
      ]);

      // FactsService reads migrated track facts without network calls.
      final facts = FactsService(
        musicbrainz: MusicBrainzService(
          dio: offlineDio,
          minInterval: Duration.zero,
        ),
        wikipedia: WikipediaService(dio: offlineDio),
        audioDb: TheAudioDbService(dio: offlineDio),
        deezer: DeezerService(dio: offlineDio),
        localCache: localCache,
        now: () => now.add(const Duration(days: 1)),
      );
      final resolved = await facts.trackFacts(state.localRecents.first);
      expect(resolved.genres, ['French House']);
      expect(resolved.about, 'French electronic duo.');
      expect(resolved.aboutSource, FactsSource.wikipedia);
      expect(resolved.label, 'Virgin');
      expect(resolved.released, '2001-03-12');
      expect(resolved.releaseSource, FactsSource.musicBrainz);
    },
  );
}
