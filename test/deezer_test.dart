// Tests for the Deezer client: the album search that has to land on the
// exact title, the track-to-album fallback, and the error body Deezer
// answers with.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nixietube/sys/deezer.dart';

import 'mock_dio.dart';

/// The album detail body: the release facts the panels show.
Map<String, Object?> _album() => {
  'title': 'Nurture',
  'release_date': '2021-04-23',
  'label': 'Mom+Pop',
  'genres': {
    'data': [
      {'name': 'Electro'},
      {'name': 'Electro'},
      {'name': 'Dance'},
      {'name': 'Pop'},
    ],
  },
};

void main() {
  test(
    'lookupAlbum takes the exact title and reads the release facts',
    () async {
      final deezer = DeezerService(
        dio: mockDio((options) async {
          if (options.uri.path == '/search/album') {
            expect(
              options.uri.queryParameters['q'],
              'artist:"Porter Robinson" album:"Nurture"',
            );

            return (
              200,
              jsonEncode({
                'data': [
                  {'id': 1, 'title': 'Nurture (Deluxe)'},
                  {'id': 7, 'title': 'Nurture'},
                ],
              }),
            );
          }
          expect(options.uri.path, '/album/7');

          return (200, jsonEncode(_album()));
        }),
      );

      final album = await deezer.lookupAlbum('Porter Robinson', 'Nurture');
      expect(album?.id, '7');
      expect(album?.releaseDate, '2021-04-23');
      expect(album?.label, 'Mom+Pop');
      // Repeats are dropped and the list stops at the cap.
      expect(album?.genres, ['Electro', 'Dance', 'Pop']);
    },
  );

  test('albumForTrack follows the track hit to its album', () async {
    final deezer = DeezerService(
      dio: mockDio((options) async {
        if (options.uri.path == '/search/track') {
          return (
            200,
            jsonEncode({
              'data': [
                {
                  'title': 'Language',
                  'artist': {'name': 'Porter Robinson'},
                  'album': {'id': 11},
                },
              ],
            }),
          );
        }
        expect(options.uri.path, '/album/11');

        return (200, jsonEncode(_album()));
      }),
    );

    final album = await deezer.albumForTrack('Porter Robinson', 'Language');
    expect(album?.title, 'Nurture');
  });

  test('a hit by another act is not taken for the track', () async {
    var detailCalls = 0;
    final deezer = DeezerService(
      dio: mockDio((options) async {
        if (options.uri.path == '/search/track') {
          return (
            200,
            jsonEncode({
              'data': [
                {
                  'title': 'Language',
                  'artist': {'name': 'Some Other Band'},
                  'album': {'id': 11},
                },
              ],
            }),
          );
        }
        detailCalls++;

        return (200, jsonEncode(_album()));
      }),
    );

    expect(await deezer.albumForTrack('Porter Robinson', 'Language'), isNull);
    expect(detailCalls, 0);
  });

  test('an error body reads as no answer', () async {
    final deezer = DeezerService(
      dio: mockDio(
        (_) async => (
          200,
          jsonEncode({
            'error': {'type': 'Exception', 'message': 'no data', 'code': 800},
          }),
        ),
      ),
    );

    expect(await deezer.lookupAlbum('Nobody', 'Nothing'), isNull);
  });

  test('blank artist or album skips the request', () async {
    var calls = 0;
    final deezer = DeezerService(
      dio: mockDio((_) async {
        calls++;

        return (200, '{}');
      }),
    );

    expect(await deezer.lookupAlbum('', 'Nurture'), isNull);
    expect(await deezer.lookupAlbum('Porter Robinson', ''), isNull);
    expect(await deezer.albumForTrack('', 'Language'), isNull);
    expect(calls, 0);
  });
}
