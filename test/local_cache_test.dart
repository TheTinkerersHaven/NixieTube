// Tests for the Drift cache operations: logo refresh, cover deduplication
// and orphan cleanup, and recents replacement/order.

import 'package:drift/drift.dart' as drift;
import 'package:flutter_test/flutter_test.dart';
import 'package:nixietube/database/database.dart';
import 'package:nixietube/database/local_cache.dart';

const int initialFetchedAt = 10;
const int refreshedFetchedAt = 20;
const int missFetchedAt = 30;
const int smallSide = 100;
const int mediumSide = 200;
const int largeSide = 300;

void main() {
  late LocalCache cache;

  setUp(() async {
    cache = await LocalCache.openInMemory();
  });

  tearDown(() async {
    await cache.close();
  });

  test(
    'artist logo refresh replaces old candidates, including misses',
    () async {
      await cache.saveArtistLogo(
        'artist',
        fetchedAt: 10,
        urls: const [(url: 'old', source: 'wikidata')],
      );

      var entry = await cache.loadArtistLogo('artist');
      expect(entry?.fetchedAt, initialFetchedAt);
      expect(entry?.urls, [(url: 'old', source: 'wikidata')]);

      await cache.saveArtistLogo(
        'artist',
        fetchedAt: refreshedFetchedAt,
        urls: const [(url: 'new', source: 'theAudioDb')],
      );
      entry = await cache.loadArtistLogo('artist');
      expect(entry?.fetchedAt, refreshedFetchedAt);
      expect(entry?.urls, [(url: 'new', source: 'theAudioDb')]);

      await cache.saveArtistLogo(
        'artist',
        fetchedAt: missFetchedAt,
        urls: const [],
      );
      entry = await cache.loadArtistLogo('artist');
      expect(entry?.fetchedAt, missFetchedAt);
      expect(entry?.urls, isEmpty);
    },
  );

  test('covers deduplicate by canonical key and clean orphans', () async {
    final first = await cache.upsertCover(
      canonicalKey: 'canonical-1',
      url: 'https://example/1.jpg',
      width: smallSide,
      height: smallSide,
      isSquare: true,
    );
    final second = await cache.upsertCover(
      canonicalKey: 'canonical-2',
      url: 'https://example/2.jpg',
      width: mediumSide,
      height: mediumSide,
      isSquare: true,
    );

    final updated = await cache.upsertCover(
      canonicalKey: 'canonical-1',
      url: 'https://example/1-hq.jpg',
      width: largeSide,
      height: largeSide,
      isSquare: true,
    );
    expect(updated, first);

    final cover = await cache.coverByKey('canonical-1');
    expect(cover?.url, 'https://example/1-hq.jpg');
    expect(cover?.width, largeSide);

    await cache.database
        .into(cache.database.songs)
        .insert(
          SongsCompanion.insert(
            videoId: 'song1',
            title: 'Song',
            playCount: const drift.Value(0),
            rating: const drift.Value('unknown'),
            explicit: const drift.Value(0),
            discNumber: const drift.Value(1),
            coverArtId: drift.Value(first),
            updatedAt: 1,
          ),
        );

    await cache.deleteOrphanCovers();

    expect(await cache.coverByKey('canonical-1'), isNotNull);
    expect(await cache.coverByKey('canonical-2'), isNull);
    expect(second, isNotNull);
  });

  test('recents replace the list and load newest first', () async {
    for (final videoId in ['one', 'two']) {
      await cache.database
          .into(cache.database.songs)
          .insert(
            SongsCompanion.insert(
              videoId: videoId,
              title: 'Song $videoId',
              playCount: const drift.Value(0),
              rating: const drift.Value('unknown'),
              explicit: const drift.Value(0),
              discNumber: const drift.Value(1),
              updatedAt: 1,
            ),
          );
    }

    await cache.replaceRecents([
      const Recent(videoId: 'two', playedAt: 20, seq: 2),
      const Recent(videoId: 'one', playedAt: 10, seq: 1),
    ]);

    final recents = await cache.loadRecents();
    expect(recents.map((r) => r.videoId).toList(), ['two', 'one']);

    await cache.replaceRecents([
      const Recent(videoId: 'one', playedAt: 30, seq: 3),
    ]);
    final replaced = await cache.loadRecents();
    expect(replaced.map((r) => r.videoId).toList(), ['one']);
  });

  test(
    'upsertCoverUrl canonicalizes Google image URLs and keeps higher resolution',
    () async {
      const highRes =
          'https://lh3.googleusercontent.com/abc123=w544-h544-l90-rj';
      const lowRes = 'https://lh3.googleusercontent.com/abc123=w60-h60-l90-rj';
      const expectedHighSide = 544;

      final firstId = await cache.upsertCoverUrl(highRes);
      final secondId = await cache.upsertCoverUrl(lowRes);

      expect(firstId, isNotNull);
      expect(secondId, firstId);
      final cover = await cache.coverByKey(canonicalCoverKey(highRes));
      expect(cover?.url, highRes);
      expect(cover?.width, expectedHighSide);
      expect(cover?.height, expectedHighSide);
      expect(cover?.isSquare, 1);
    },
  );

  test('upsertGenre deduplicates across Unicode case variants', () async {
    final first = await cache.upsertGenre('  Música   Popular  ');
    final second = await cache.upsertGenre('música popular');
    final third = await cache.upsertGenre('MÚSICA POPULAR');

    expect(first, 'música popular');
    expect(second, first);
    expect(third, first);
  });

  test(
    'mergeOrPromoteArtistId cascades promotion and merges collisions',
    () async {
      await cache.upsertArtist(
        artistId: 'local:artist:daft punk',
        name: 'Daft Punk',
        about: 'French electronic duo.',
        aboutSource: 'wikipedia',
        aboutUpdatedAt: refreshedFetchedAt,
      );
      await cache.upsertArtist(artistId: 'UCother', name: 'Pharrell');
      await cache.upsertSong(videoId: 'v1', title: 'Get Lucky');
      await cache.replaceSongArtists('v1', [
        'local:artist:daft punk',
        'UCother',
      ]);

      // Promotion via ON UPDATE CASCADE when target id does not exist yet.
      await cache.mergeOrPromoteArtistId(
        fromArtistId: 'local:artist:daft punk',
        toArtistId: 'UCdaft',
      );
      expect(await cache.artistById('local:artist:daft punk'), isNull);
      expect(
        (await cache.artistById('UCdaft'))?.about,
        'French electronic duo.',
      );
      expect(await cache.songArtistIds('v1'), ['UCdaft', 'UCother']);

      // Collision merge when both rows exist and share a song credit.
      await cache.upsertArtist(
        artistId: 'local:artist:dup',
        name: 'Daft Punk',
        description: 'Duo description',
      );
      await cache.upsertSong(videoId: 'v2', title: 'One More Time');
      await cache.replaceSongArtists('v2', ['local:artist:dup', 'UCdaft']);

      await cache.mergeOrPromoteArtistId(
        fromArtistId: 'local:artist:dup',
        toArtistId: 'UCdaft',
      );
      expect(await cache.artistById('local:artist:dup'), isNull);
      expect(
        (await cache.artistById('UCdaft'))?.description,
        'Duo description',
      );
      expect(await cache.songArtistIds('v2'), ['UCdaft']);
    },
  );

  test(
    'mergeOrPromoteAlbumId cascades links and resolves track-number collisions',
    () async {
      await cache.upsertArtist(artistId: 'UC1', name: 'Artist');
      await cache.upsertAlbum(
        albumId: 'local:album:artist|record',
        title: 'Record',
        label: 'Virgin',
      );
      await cache.replaceAlbumArtists('local:album:artist|record', ['UC1']);
      await cache.replaceAlbumGenres('local:album:artist|record', [
        'Electronic',
      ]);
      await cache.upsertSong(
        videoId: 's1',
        title: 'Track 1',
        albumId: 'local:album:artist|record',
        discNumber: 1,
        trackNumber: 1,
      );

      // Promotion via ON UPDATE CASCADE updates songs, album_artists & album_genres.
      await cache.mergeOrPromoteAlbumId(
        fromAlbumId: 'local:album:artist|record',
        toAlbumId: 'MPRE1',
      );
      expect(await cache.albumById('local:album:artist|record'), isNull);
      expect((await cache.songById('s1'))?.albumId, 'MPRE1');
      expect(await cache.albumArtistIds('MPRE1'), ['UC1']);
      expect(await cache.albumGenreNames('MPRE1'), ['Electronic']);

      // Collision merge: incoming album also has disc 1, track 1.
      await cache.upsertAlbum(
        albumId: 'local:album:dup',
        title: 'Record',
        about: 'Classic album.',
        aboutSource: 'wikipedia',
        aboutUpdatedAt: refreshedFetchedAt,
      );
      await cache.upsertSong(
        videoId: 's2',
        title: 'Duplicate Slot Track',
        albumId: 'local:album:dup',
        discNumber: 1,
        trackNumber: 1,
      );
      await cache.upsertSong(
        videoId: 's3',
        title: 'Track 2',
        albumId: 'local:album:dup',
        discNumber: 1,
        trackNumber: 2,
      );

      await cache.mergeOrPromoteAlbumId(
        fromAlbumId: 'local:album:dup',
        toAlbumId: 'MPRE1',
      );

      expect(await cache.albumById('local:album:dup'), isNull);
      expect((await cache.albumById('MPRE1'))?.about, 'Classic album.');
      expect((await cache.songById('s1'))?.trackNumber, 1);
      expect((await cache.songById('s2'))?.albumId, 'MPRE1');
      expect((await cache.songById('s2'))?.trackNumber, isNull);
      expect((await cache.songById('s3'))?.albumId, 'MPRE1');
      expect((await cache.songById('s3'))?.trackNumber, 2);
    },
  );
}
