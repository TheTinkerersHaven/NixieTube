// Tests for the TheAudioDB client: the record it picks when the search
// answers with several acts, the biography and logo it reads, and the
// shapes the service answers with when the database has nothing.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nixietube/sys/theaudiodb.dart';

import 'mock_dio.dart';

/// The logo address the fixtures serve.
const _logoUrl = 'https://r2.theaudiodb.com/images/media/artist/logo/x.png';

void main() {
  test('a record carries the biography, the facts and the logo', () async {
    var calls = 0;
    final audioDb = TheAudioDbService(
      dio: mockDio((options) async {
        calls++;
        expect(options.uri.queryParameters['s'], 'Porter Robinson');

        return (
          200,
          jsonEncode({
            'artists': [
              {
                'strArtist': 'Porter Robinson',
                'strBiography': 'Biography:\nA producer from Chapel Hill.',
                'strGenre': 'Electronic',
                'strStyle': 'Electro house',
                'intFormedYear': '2010',
                'strLabel': 'Mom + Pop',
                'strArtistLogo': _logoUrl,
              },
            ],
          }),
        );
      }),
    );

    final artist = await audioDb.lookupArtist('Porter Robinson');
    if (artist == null) fail('the artist should be found');
    expect(artist.name, 'Porter Robinson');
    expect(artist.biography, 'A producer from Chapel Hill.');
    expect(artist.genre, 'Electronic');
    expect(artist.style, 'Electro house');
    expect(artist.formedYear, '2010');
    expect(artist.label, 'Mom + Pop');
    expect(artist.logo, _logoUrl);

    // The same name is not asked for twice.
    await audioDb.lookupArtist('Porter Robinson');
    expect(calls, 1);
  });

  test('a logo is read even when the record has no biography', () async {
    final audioDb = TheAudioDbService(
      dio: mockDio(
        (_) async => (
          200,
          jsonEncode({
            'artists': [
              {'strArtist': 'INZO', 'strArtistLogo': _logoUrl},
            ],
          }),
        ),
      ),
    );

    final artist = await audioDb.lookupArtist('INZO');
    expect(artist?.logo, _logoUrl);
    expect(artist?.biography, isEmpty);
  });

  test(
    'a same-named act further down the answer is not taken for this one',
    () async {
      // The search is fuzzy: a tribute band listed first must not lend the
      // real artist its biography or its wordmark.
      final audioDb = TheAudioDbService(
        dio: mockDio(
          (_) async => (
            200,
            jsonEncode({
              'artists': [
                {
                  'strArtist': 'Daft Punk Tribute',
                  'strBiography': 'A cover band.',
                  'strArtistLogo': 'https://artwork.invalid/tribute.png',
                },
                {
                  'strArtist': 'Daft Punk',
                  'strBiography': 'A French duo.',
                  'strArtistLogo': _logoUrl,
                },
              ],
            }),
          ),
        ),
      );

      final artist = await audioDb.lookupArtist('Daft Punk');
      expect(artist?.name, 'Daft Punk');
      expect(artist?.biography, 'A French duo.');
      expect(artist?.logo, _logoUrl);
    },
  );

  test('a MusicBrainz id finds the record without a name check', () async {
    var calls = 0;
    final audioDb = TheAudioDbService(
      dio: mockDio((options) async {
        calls++;
        expect(options.uri.path, '/api/v1/json/123/artist-mb.php');
        expect(options.uri.queryParameters['i'], 'mbid-1');

        return (
          200,
          jsonEncode({
            'artists': [
              {'strArtist': 'Daft Punk', 'strArtistLogo': _logoUrl},
            ],
          }),
        );
      }),
    );

    final artist = await audioDb.lookupArtistByMbid('mbid-1');
    expect(artist?.logo, _logoUrl);
    // Cached under the id, so the second ask costs nothing.
    await audioDb.lookupArtistByMbid('mbid-1');
    expect(calls, 1);
  });

  test('an artist the database does not know is null', () async {
    final audioDb = TheAudioDbService(
      dio: mockDio((_) async => (200, jsonEncode({'artists': null}))),
    );
    expect(await audioDb.lookupArtist('Nobody Known'), isNull);
  });

  test('blank name skips the request', () async {
    var calls = 0;
    final audioDb = TheAudioDbService(
      dio: mockDio((_) async {
        calls++;

        return (200, '{}');
      }),
    );
    expect(await audioDb.lookupArtist(''), isNull);
    expect(await audioDb.lookupArtist('   '), isNull);
    expect(calls, 0);
  });
}
