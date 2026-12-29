// Schema smoke tests for the local metadata database: pragmas, constraints,
// foreign keys and the cascade/update rules the repositories rely on.

import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nixietube/database/database.dart';

void main() {
  late Directory dir;
  late LocalDatabase db;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('nt-db-test');
    db = LocalDatabase(
      DatabaseConnection(
        NativeDatabase(File('${dir.path}/test.db')),
        closeStreamsSynchronously: true,
      ),
    );
  });

  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });

  test('enables foreign keys and WAL on a file connection', () async {
    final foreignKeys = await db
        .customSelect('PRAGMA foreign_keys')
        .getSingle()
        .then((row) => row.read<int>('foreign_keys'));
    final journalMode = await db
        .customSelect('PRAGMA journal_mode')
        .getSingle()
        .then((row) => row.read<String>('journal_mode'));

    expect(foreignKeys, 1);
    expect(journalMode.toLowerCase(), 'wal');
  });

  test('stores an artist, album and song with their links', () async {
    const now = 1;
    await db
        .into(db.artists)
        .insert(
          ArtistsCompanion.insert(
            artistId: 'UC1',
            name: 'Test Artist',
            updatedAt: now,
          ),
        );
    await db
        .into(db.albums)
        .insert(
          AlbumsCompanion.insert(
            albumId: 'MPRE1',
            title: 'Test Album',
            updatedAt: now,
          ),
        );
    await db
        .into(db.songs)
        .insert(
          SongsCompanion.insert(
            videoId: 'abc123',
            title: 'Test Song',
            playCount: const Value(0),
            rating: const Value('unknown'),
            explicit: const Value(0),
            discNumber: const Value(1),
            albumId: const Value('MPRE1'),
            updatedAt: now,
          ),
        );
    await db
        .into(db.songArtists)
        .insert(
          SongArtistsCompanion.insert(
            videoId: 'abc123',
            position: 0,
            artistId: 'UC1',
          ),
        );

    final song = await db.songs.select().getSingle();
    expect(song.title, 'Test Song');
    expect(song.albumId, 'MPRE1');
    expect(song.discNumber, 1);
  });

  test('rejects duplicate credits and album track positions', () async {
    await db
        .into(db.artists)
        .insert(
          ArtistsCompanion.insert(
            artistId: 'UC1',
            name: 'Artist',
            updatedAt: 1,
          ),
        );
    await db
        .into(db.artists)
        .insert(
          ArtistsCompanion.insert(
            artistId: 'UC2',
            name: 'Artist Two',
            updatedAt: 1,
          ),
        );
    await db
        .into(db.songs)
        .insert(
          SongsCompanion.insert(
            videoId: 'one',
            title: 'One',
            playCount: const Value(0),
            rating: const Value('unknown'),
            explicit: const Value(0),
            discNumber: const Value(1),
            updatedAt: 1,
          ),
        );

    await db
        .into(db.songArtists)
        .insert(
          SongArtistsCompanion.insert(
            videoId: 'one',
            position: 0,
            artistId: 'UC1',
          ),
        );
    await expectLater(
      db
          .into(db.songArtists)
          .insert(
            SongArtistsCompanion.insert(
              videoId: 'one',
              position: 1,
              artistId: 'UC1',
            ),
          ),
      throwsA(anything),
    );

    await db
        .into(db.genres)
        .insert(
          GenresCompanion.insert(genreId: 'rock', name: 'Rock'),
        );
    await db
        .into(db.songGenres)
        .insert(
          SongGenresCompanion.insert(
            videoId: 'one',
            genreId: 'rock',
            position: 0,
          ),
        );
    await expectLater(
      db
          .into(db.songGenres)
          .insert(
            SongGenresCompanion.insert(
              videoId: 'one',
              genreId: 'rock',
              position: 1,
            ),
          ),
      throwsA(anything),
    );
  });

  test('enforces rating, count and track-number constraints', () async {
    await expectLater(
      db
          .into(db.songs)
          .insert(
            SongsCompanion.insert(
              videoId: 'bad-rating',
              title: 'Bad Rating',
              playCount: const Value(0),
              rating: const Value('liked'),
              explicit: const Value(0),
              discNumber: const Value(1),
              updatedAt: 1,
            ),
          ),
      throwsA(anything),
    );

    await expectLater(
      db
          .into(db.songs)
          .insert(
            SongsCompanion.insert(
              videoId: 'negative-plays',
              title: 'Negative Plays',
              playCount: const Value(-1),
              rating: const Value('unknown'),
              explicit: const Value(0),
              discNumber: const Value(1),
              updatedAt: 1,
            ),
          ),
      throwsA(anything),
    );

    await expectLater(
      db
          .into(db.songs)
          .insert(
            SongsCompanion.insert(
              videoId: 'bad-track',
              title: 'Bad Track',
              playCount: const Value(0),
              rating: const Value('unknown'),
              explicit: const Value(0),
              discNumber: const Value(1),
              trackNumber: const Value(0),
              updatedAt: 1,
            ),
          ),
      throwsA(anything),
    );
  });

  test('cascades song links and updates artist ids', () async {
    await db
        .into(db.artists)
        .insert(
          ArtistsCompanion.insert(
            artistId: 'UC1',
            name: 'Artist',
            updatedAt: 1,
          ),
        );
    await db
        .into(db.songs)
        .insert(
          SongsCompanion.insert(
            videoId: 'abc',
            title: 'Song',
            playCount: const Value(0),
            rating: const Value('unknown'),
            explicit: const Value(0),
            discNumber: const Value(1),
            updatedAt: 1,
          ),
        );
    await db
        .into(db.songArtists)
        .insert(
          SongArtistsCompanion.insert(
            videoId: 'abc',
            position: 0,
            artistId: 'UC1',
          ),
        );

    await db.customStatement(
      "UPDATE artists SET artist_id = 'UC2' WHERE artist_id = 'UC1'",
    );
    final link = await db.songArtists.select().getSingle();
    expect(link.artistId, 'UC2');

    await db.songs.deleteWhere((s) => s.videoId.equals('abc'));
    final links = await db.songArtists.select().get();
    expect(links, isEmpty);
  });

  test('sets a song album to null when the album is deleted', () async {
    await db
        .into(db.albums)
        .insert(
          AlbumsCompanion.insert(
            albumId: 'MPRE1',
            title: 'Album',
            updatedAt: 1,
          ),
        );
    await db
        .into(db.songs)
        .insert(
          SongsCompanion.insert(
            videoId: 'abc',
            title: 'Song',
            playCount: const Value(0),
            rating: const Value('unknown'),
            explicit: const Value(0),
            discNumber: const Value(1),
            albumId: const Value('MPRE1'),
            updatedAt: 1,
          ),
        );

    await db.albums.deleteWhere((a) => a.albumId.equals('MPRE1'));
    final song = await db.songs.select().getSingle();
    expect(song.albumId, equals(null));
  });
}
