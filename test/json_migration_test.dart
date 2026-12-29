// Tests for the legacy JSON-to-SQLite migration system.
//
// Covers every pre-Drift cache file, legacy `config.properties` fallbacks,
// synthetic-to-real ID promotion across sources, idempotent re-runs,
// corrupted-file isolation, and cleanup policies.

import 'dart:convert' show jsonEncode;
import 'dart:io' show Directory, File;

import 'package:flutter_test/flutter_test.dart';
import 'package:nixietube/core/models/models.dart'
    show AlbumRef, ArtistRef, RatingStatus, ReleaseKind, Thumbnail, Track;
import 'package:nixietube/database/database.dart'
    hide ArtistLogo, ArtistLogoUrl;
import 'package:nixietube/database/json_migration.dart';
import 'package:nixietube/database/local_cache.dart';
import 'package:nixietube/sys/sys_config.dart';

const int _fixedNowSec = 1760000000;
const int _fixedNowMs = _fixedNowSec * 1000;
const int _olderLogoSec = 1750000000;
const int _olderLogoMs = _olderLogoSec * 1000;
const int _newerLogoMs = 1770000000000;
const int _factsSec = 1755000000;
const int _factsMs = _factsSec * 1000;
const int _trackDurationSec = 248;
const int _trackDurationMs = _trackDurationSec * 1000;
const int _remoteLikeCount = 42000;
const int _playCountV1 = 17;
const int _playCountV3 = 9;
const int _higherLivePlayCount = 40;
const int _releaseYear2001 = 2001;
const int _releaseYear2013 = 2013;
const int _thumbSide544 = 544;
const int _thumbSide120 = 120;
const int _thumbWideW = 480;
const int _thumbWideH = 360;
const int _liveRecentTs = 1765000000000;

DateTime _fixedClock() =>
    DateTime.fromMillisecondsSinceEpoch(_fixedNowMs, isUtc: true);

void main() {
  late Directory tempDir;
  late Directory configDir;
  late Directory cacheDir;
  late LocalCache cache;

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('nixietube_json_mig_');
    configDir = Directory('${tempDir.path}/config')..createSync();
    cacheDir = Directory('${tempDir.path}/cache')..createSync();
    cache = await LocalCache.openInMemory();
  });

  tearDown(() async {
    await cache.close();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  test('clean setup reports no pending data and all sources absent', () async {
    final migrator = JsonCacheMigrator(
      cache: cache,
      configDirPath: configDir.path,
      cacheDirPath: cacheDir.path,
      now: _fixedClock,
    );

    expect(migrator.hasPendingLegacyData(), isFalse);
    final report = await migrator.migrate();
    expect(report.hasWork, isFalse);
    expect(report.hasFailures, isFalse);
    expect(report.totalImported, 0);
    for (final result in report.results) {
      expect(result.status, JsonMigrationStatus.absent);
    }
  });

  test(
    'migrates all legacy JSON caches, promotes ids, and deletes source files',
    () async {
      // 1. localRecents.json: v1 has an unlinked artist & album that trackMeta
      //    will promote to real UC/MPRE ids; v2 is second most recent.
      const track1 = Track(
        videoId: 'v1',
        title: 'Digital Love',
        artists: [ArtistRef('Daft Punk')],
        album: AlbumRef('Discovery', year: '2001'),
        durationSec: _trackDurationSec,
        thumbnails: [
          Thumbnail(
            'https://lh3.googleusercontent.com/cover1=w544-h544-l90-rj',
            width: _thumbSide544,
            height: _thumbSide544,
          ),
        ],
        rating: RatingStatus.like,
        likeCount: _remoteLikeCount,
      );
      const track2 = Track(
        videoId: 'v2',
        title: 'Instant Crush',
        artists: [
          ArtistRef('Daft Punk', browseId: 'UCdaft'),
          ArtistRef('Julian Casablancas', browseId: 'UCjulian'),
        ],
        album: AlbumRef(
          'Random Access Memories',
          browseId: 'MPREram',
          kind: ReleaseKind.album,
          year: '2013',
        ),
        thumbnails: [
          Thumbnail(
            'https://i.ytimg.com/vi/v2/hqdefault.jpg',
            width: _thumbWideW,
            height: _thumbWideH,
          ),
        ],
      );
      File('${configDir.path}/localRecents.json').writeAsStringSync(
        jsonEncode([track1.toJson(), track2.toJson(), track1.toJson()]),
      );

      // 2. trackMeta.json: links v1's artist & album to real ids and marks
      //    explicit; v4 exercises null-omitted `al` format ([name, kind, year]).
      File('${configDir.path}/trackMeta.json').writeAsStringSync(
        jsonEncode({
          'v1': {
            'a': [
              ['Daft Punk', 'UCdaft'],
            ],
            'al': ['Discovery', 'MPREdisc', 'album', '2001'],
            'e': 1,
          },
          'v4': {
            'a': [
              ['Solo Act'],
            ],
            'al': ['Untitled EP', 'ep', '2013'],
          },
        }),
      );

      // 3. playCounts.json: updates existing v1 and inserts minimal row for v3.
      File('${configDir.path}/playCounts.json').writeAsStringSync(
        jsonEncode({'v1': _playCountV1, 'v3': _playCountV3, 'bad': 0}),
      );

      // 4. artistAvatars.json: real avatar for UCdaft plus negative cache ''.
      File('${configDir.path}/artistAvatars.json').writeAsStringSync(
        jsonEncode({
          'UCdaft': 'https://yt3.ggpht.com/daft_avatar=s120-c-k-no',
          'UCempty': '',
        }),
      );

      // 5. square-covers.json + .log: log overrides snapshot and survives a
      //    torn trailing line.
      File('${cacheDir.path}/square-covers.json').writeAsStringSync(
        jsonEncode({
          'v2': 'https://lh3.googleusercontent.com/ram_old=w120-h120-l90-rj',
          'v3': 'https://lh3.googleusercontent.com/v3sq=w544-h544-l90-rj',
        }),
      );
      File('${cacheDir.path}/square-covers.json.log').writeAsStringSync(
        '${jsonEncode(['v2', 'https://lh3.googleusercontent.com/ram_new=w544-h544-l90-rj'])}\n'
        '{"torn json\n',
      );

      // 6. artist-logos.json: one hit (with duplicate URL deduped) and one miss.
      File('${configDir.path}/artist-logos.json').writeAsStringSync(
        jsonEncode({
          'daft punk': {
            'at': _olderLogoSec,
            'urls': [
              {'url': 'https://commons/daft.svg', 'source': 'wikidata'},
              {'url': 'https://commons/daft.svg', 'source': 'theAudioDb'},
              {'url': 'https://audiodb/daft.png', 'source': 'theAudioDb'},
            ],
          },
          'unknown band': {'at': _olderLogoSec, 'urls': <Object>[]},
        }),
      );

      // 7. metadata-facts.json: track facts place artist prose on `artists`
      //    (not `songs.about`) and genres on `song_genres`; album facts enrich
      //    the real `MPREdisc` row.
      File('${configDir.path}/metadata-facts.json').writeAsStringSync(
        jsonEncode({
          'track|daft punk|digital love': {
            'at': _factsSec,
            'facts': {
              'genres': ['French House', 'Electronic', 'electronic'],
              'album': 'Discovery',
              'label': 'Virgin Records',
              'released': '2001-03-12',
              'about': 'Daft Punk were a French electronic music duo.',
              'aboutSource': 'wikipedia',
              'releaseSource': 'musicBrainz',
            },
          },
          'album|daft punk|discovery': {
            'at': _factsSec,
            'facts': {
              'genres': ['House', 'Synth-pop'],
              'about': 'Discovery is the second studio album by Daft Punk.',
              'aboutSource': 'wikipedia',
              'release': {
                'title': 'Discovery',
                'date': '2001-02-26',
                'label': 'Virgin Records',
                'primaryType': 'Album',
                'secondaryTypes': <String>[],
              },
              'releaseSource': 'musicBrainz',
            },
          },
        }),
      );

      final migrator = JsonCacheMigrator(
        cache: cache,
        configDirPath: configDir.path,
        cacheDirPath: cacheDir.path,
        now: _fixedClock,
      );

      expect(migrator.hasPendingLegacyData(), isTrue);
      final report = await migrator.migrate();

      expect(report.hasWork, isTrue);
      expect(report.hasFailures, isFalse);
      expect(migrator.hasPendingLegacyData(), isFalse);

      // Verify songs.
      final song1 = await cache.songById('v1');
      expect(song1?.title, 'Digital Love');
      expect(song1?.durationMs, _trackDurationMs);
      expect(song1?.playCount, _playCountV1);
      expect(song1?.rating, 'like');
      expect(song1?.remoteLikeCount, _remoteLikeCount);
      expect(song1?.explicit, 1);
      expect(song1?.albumId, 'MPREdisc');
      expect(song1?.releaseYear, _releaseYear2001);
      expect(song1?.about, isNull);
      expect(song1?.enrichedAt, _fixedNowMs);
      expect(await cache.songArtistIds('v1'), ['UCdaft']);
      expect(await cache.songGenreNames('v1'), ['French House', 'Electronic']);

      // Synthetic Daft Punk and Discovery rows were promoted into real ids.
      expect(await cache.artistById('local:artist:daft punk'), isNull);
      expect(await cache.albumById('local:album:daft punk|discovery'), isNull);

      // Verify artist prose, avatar, and absence of negative-cache stub.
      final daft = await cache.artistById('UCdaft');
      expect(daft?.name, 'Daft Punk');
      expect(daft?.about, 'Daft Punk were a French electronic music duo.');
      expect(daft?.aboutSource, 'wikipedia');
      expect(daft?.aboutUpdatedAt, _factsMs);
      expect(daft?.avatarCoverArtId, isNotNull);
      expect(await cache.artistById('UCempty'), isNull);

      // Verify album facts landed on MPREdisc.
      final discovery = await cache.albumById('MPREdisc');
      expect(discovery?.title, 'Discovery');
      expect(discovery?.label, 'Virgin Records');
      expect(discovery?.releaseYear, _releaseYear2001);
      expect(discovery?.kind, 'album');
      expect(
        discovery?.about,
        'Discovery is the second studio album by Daft Punk.',
      );
      expect(await cache.albumGenreNames('MPREdisc'), ['House', 'Synth-pop']);

      // Verify trackMeta null-omitted `al` format parsed kind and year.
      final song4 = await cache.songById('v4');
      expect(song4?.albumId, isNotNull);
      final ep = await cache.albumById(song4?.albumId ?? '');
      expect(ep?.title, 'Untitled EP');
      expect(ep?.kind, 'ep');
      expect(ep?.releaseYear, _releaseYear2013);

      // Verify square-covers log override won over snapshot.
      final song2 = await cache.songById('v2');
      expect(song2?.squareCoverArtId, isNotNull);
      final v2Square = await cache.coverByKey(
        'https://lh3.googleusercontent.com/ram_new',
      );
      expect(v2Square?.coverId, song2?.squareCoverArtId);
      expect(
        report.resultFor(LegacyJsonSource.squareCovers).skippedCount,
        1,
      );

      // Verify play count minimal song row + square cover.
      final song3 = await cache.songById('v3');
      expect(song3?.playCount, _playCountV3);
      expect(song3?.squareCoverArtId, isNotNull);
      expect(
        report.resultFor(LegacyJsonSource.playCounts).skippedCount,
        1,
      );

      // Verify recents preserved most-recent-first order and deduped v1.
      final recents = await cache.loadRecents();
      expect(recents.map((r) => r.videoId).toList(), ['v1', 'v2']);

      // Verify artist logos (hit with deduped URL + cached miss).
      final daftLogo = await cache.loadArtistLogo('daft punk');
      expect(daftLogo?.fetchedAt, _olderLogoMs);
      expect(daftLogo?.urls, [
        (url: 'https://commons/daft.svg', source: 'wikidata'),
        (url: 'https://audiodb/daft.png', source: 'theAudioDb'),
      ]);
      final missLogo = await cache.loadArtistLogo('unknown band');
      expect(missLogo?.fetchedAt, _olderLogoMs);
      expect(missLogo?.urls, isEmpty);

      // Verify all source files (including `.log`) were deleted after commit.
      expect(File('${configDir.path}/localRecents.json').existsSync(), isFalse);
      expect(File('${configDir.path}/trackMeta.json').existsSync(), isFalse);
      expect(File('${configDir.path}/playCounts.json').existsSync(), isFalse);
      expect(
        File('${configDir.path}/artistAvatars.json').existsSync(),
        isFalse,
      );
      expect(File('${cacheDir.path}/square-covers.json').existsSync(), isFalse);
      expect(
        File('${cacheDir.path}/square-covers.json.log').existsSync(),
        isFalse,
      );
      expect(File('${configDir.path}/artist-logos.json').existsSync(), isFalse);
      expect(
        File('${configDir.path}/metadata-facts.json').existsSync(),
        isFalse,
      );
    },
  );

  test(
    'migrates legacy home.* properties from config.properties and removes them',
    () async {
      final configFile = File('${configDir.path}/config.properties');
      final config = SysConfig(configPath: configFile.path);
      config.set('home.playCounts', jsonEncode({'v1': _playCountV1}));
      config.set(
        'home.trackMeta',
        jsonEncode({
          'v1': {
            'a': [
              ['Legacy Artist', 'UClegacy'],
            ],
            'e': 1,
          },
        }),
      );

      final migrator = JsonCacheMigrator(
        cache: cache,
        configDirPath: configDir.path,
        cacheDirPath: cacheDir.path,
        config: config,
        now: _fixedClock,
      );

      expect(migrator.hasPendingLegacyData(), isTrue);
      final report = await migrator.migrate();

      expect(report.hasFailures, isFalse);
      expect(migrator.hasPendingLegacyData(), isFalse);
      expect((await cache.songById('v1'))?.playCount, _playCountV1);
      expect((await cache.songById('v1'))?.explicit, 1);
      expect(await cache.songArtistIds('v1'), ['UClegacy']);
      expect(config.get('home.playCounts'), isEmpty);
      expect(config.get('home.trackMeta'), isEmpty);
    },
  );

  test(
    'is idempotent and preserves newer live database values on re-run',
    () async {
      File('${configDir.path}/playCounts.json').writeAsStringSync(
        jsonEncode({'v1': _playCountV1}),
      );
      File('${configDir.path}/localRecents.json').writeAsStringSync(
        jsonEncode([
          const Track(videoId: 'v1', title: 'Old Song').toJson(),
        ]),
      );
      File('${configDir.path}/artist-logos.json').writeAsStringSync(
        jsonEncode({
          'daft punk': {
            'at': _olderLogoSec,
            'urls': [
              {'url': 'https://old/logo.svg', 'source': 'wikidata'},
            ],
          },
        }),
      );

      final migrator = JsonCacheMigrator(
        cache: cache,
        configDirPath: configDir.path,
        cacheDirPath: cacheDir.path,
        cleanup: JsonMigrationCleanup.keep,
        now: _fixedClock,
      );

      final firstReport = await migrator.migrate();
      expect(firstReport.hasFailures, isFalse);
      expect(migrator.hasPendingLegacyData(), isTrue);

      // Simulate newer live updates written directly to SQLite.
      await cache.upsertSong(
        videoId: 'v1',
        playCount: _higherLivePlayCount,
      );
      await cache.upsertSong(videoId: 'vLive', title: 'Brand New Song');
      await cache.replaceRecents(const [
        Recent(videoId: 'vLive', playedAt: _liveRecentTs, seq: 2),
        Recent(videoId: 'v1', playedAt: _fixedNowMs, seq: 1),
      ]);
      await cache.saveArtistLogo(
        'daft punk',
        fetchedAt: _newerLogoMs,
        urls: const [(url: 'https://new/logo.png', source: 'theAudioDb')],
      );

      // Re-run migration: must not downgrade counts, recents, or newer logos.
      final secondReport = await migrator.migrate();
      expect(secondReport.hasFailures, isFalse);
      expect((await cache.songById('v1'))?.playCount, _higherLivePlayCount);
      expect(
        (await cache.loadRecents()).map((r) => r.videoId).toList(),
        ['vLive', 'v1'],
      );
      final logo = await cache.loadArtistLogo('daft punk');
      expect(logo?.fetchedAt, _newerLogoMs);
      expect(logo?.urls, [(url: 'https://new/logo.png', source: 'theAudioDb')]);
    },
  );

  test(
    'isolates a corrupted file without blocking valid sources or deleting the bad file',
    () async {
      final broken = File('${configDir.path}/playCounts.json')
        ..writeAsStringSync('{not valid json');
      final valid = File('${configDir.path}/artist-logos.json')
        ..writeAsStringSync(
          jsonEncode({
            'band': {
              'at': _olderLogoSec,
              'urls': [
                {'url': 'https://example/logo.svg', 'source': 'wikidata'},
              ],
            },
          }),
        );

      final migrator = JsonCacheMigrator(
        cache: cache,
        configDirPath: configDir.path,
        cacheDirPath: cacheDir.path,
        now: _fixedClock,
      );

      final report = await migrator.migrate();
      expect(report.hasFailures, isTrue);
      expect(
        report.resultFor(LegacyJsonSource.playCounts).status,
        JsonMigrationStatus.failed,
      );
      expect(
        report.resultFor(LegacyJsonSource.artistLogos).status,
        JsonMigrationStatus.migrated,
      );
      expect(broken.existsSync(), isTrue);
      expect(valid.existsSync(), isFalse);
      expect(await cache.loadArtistLogo('band'), isNotNull);
    },
  );

  test('archive cleanup renames migrated files to .migrated', () async {
    final countsFile = File('${configDir.path}/playCounts.json')
      ..writeAsStringSync(jsonEncode({'v1': _playCountV1}));
    final coversLog = File('${cacheDir.path}/square-covers.json.log')
      ..writeAsStringSync(
        '${jsonEncode(['v1', 'https://lh3.googleusercontent.com/c=w120-h120'])}\n',
      );

    final migrator = JsonCacheMigrator(
      cache: cache,
      configDirPath: configDir.path,
      cacheDirPath: cacheDir.path,
      cleanup: JsonMigrationCleanup.archive,
      now: _fixedClock,
    );

    final report = await migrator.migrate();
    expect(report.hasFailures, isFalse);
    expect(migrator.hasPendingLegacyData(), isFalse);
    expect(countsFile.existsSync(), isFalse);
    expect(File('${countsFile.path}.migrated').existsSync(), isTrue);
    expect(coversLog.existsSync(), isFalse);
    expect(File('${coversLog.path}.migrated').existsSync(), isTrue);
    final cover = await cache.coverByKey(
      'https://lh3.googleusercontent.com/c',
    );
    expect(cover?.width, _thumbSide120);
  });
}
