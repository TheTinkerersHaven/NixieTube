// Tests for the wordmark resolver: which sources are asked in which order,
// what is remembered, and how an artist name becomes a cache key.

import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nixietube/sys/artist_logo.dart';
import 'package:nixietube/sys/cache_store.dart';
import 'package:nixietube/sys/musicbrainz.dart';
import 'package:nixietube/sys/theaudiodb.dart';
import 'package:nixietube/sys/wikipedia.dart';

import 'mock_dio.dart';

/// The artist the fixtures are about, and the ids and addresses the sources
/// answer with.
const _artist = 'Daft Punk';
const _mbid = 'artist-1';
const _qid = 'Q185828';
const _commonsFile = 'Daft Punk logo.svg';
const _audioDbLogo = 'https://r2.theaudiodb.com/images/media/artist/logo/x.png';

/// Sources one full lookup touches: the artist search and its relations.
const _musicbrainzCallsPerLookup = 2;

/// A fresh cache dir for one test.
String _tempDir() {
  final dir = Directory.systemTemp.createTempSync('nixie_logos');
  addTearDown(() => dir.deleteSync(recursive: true));

  return dir.path;
}

/// MusicBrainz: the artist search, then the relations that name the
/// Wikidata entity.
Dio _musicbrainz({void Function()? onRequest}) => mockDio((options) async {
  onRequest?.call();
  if (options.uri.path == '/ws/2/artist/') {
    return (
      200,
      jsonEncode({
        'artists': [
          {'id': _mbid, 'name': _artist},
        ],
      }),
    );
  }

  return (
    200,
    jsonEncode({
      'name': _artist,
      'relations': [
        {
          'type': 'wikidata',
          'url': {'resource': 'https://www.wikidata.org/wiki/$_qid'},
        },
      ],
    }),
  );
});

/// Wikidata's `P154` claim, or none when [file] is empty.
Dio _wikidata({String file = _commonsFile, void Function()? onRequest}) =>
    mockDio((options) async {
      onRequest?.call();
      if (file.isEmpty) {
        return (200, jsonEncode({'claims': <String, Object?>{}}));
      }

      return (
        200,
        jsonEncode({
          'claims': {
            'P154': [
              {
                'mainsnak': {
                  'datavalue': {'value': file},
                },
              },
            ],
          },
        }),
      );
    });

/// TheAudioDB's record, or none when [logo] is empty.
Dio _audioDb({String logo = _audioDbLogo, void Function()? onRequest}) =>
    mockDio((options) async {
      onRequest?.call();
      if (logo.isEmpty) return (200, jsonEncode({'artists': null}));

      return (
        200,
        jsonEncode({
          'artists': [
            {'strArtist': _artist, 'strArtistLogo': logo},
          ],
        }),
      );
    });

/// A resolver over the scripted sources.
ArtistLogoService _service({
  required String dir,
  Dio? musicbrainz,
  Dio? wikipedia,
  Dio? audioDb,
  DateTime Function()? now,
}) => ArtistLogoService(
  musicbrainz: MusicBrainzService(
    dio: musicbrainz ?? _musicbrainz(),
    minInterval: Duration.zero,
  ),
  wikipedia: WikipediaService(dio: wikipedia ?? _wikidata()),
  audioDb: TheAudioDbService(dio: audioDb ?? _audioDb()),
  cache: CacheStore(dir: dir),
  now: now,
);

void main() {
  test('the press-kit logo comes before the database one', () async {
    final candidates = await _service(
      dir: _tempDir(),
    ).candidates(_artist);

    expect(candidates, hasLength(2));
    expect(candidates.first.source, ArtistLogoSource.wikidata);
    expect(
      candidates.first.url,
      WikipediaService.commonsFilePath(_commonsFile),
    );
    expect(candidates.last.source, ArtistLogoSource.theAudioDb);
    expect(candidates.last.url, _audioDbLogo);
  });

  test('without a Wikidata entity only the database is asked', () async {
    // No relations at all: no Q-ID to follow.
    final candidates = await _service(
      dir: _tempDir(),
      musicbrainz: mockDio(
        (options) async => options.uri.path == '/ws/2/artist/'
            ? (
                200,
                jsonEncode({
                  'artists': [
                    {'id': _mbid, 'name': _artist},
                  ],
                }),
              )
            : (200, jsonEncode({'name': _artist})),
      ),
    ).candidates(_artist);

    expect(candidates, hasLength(1));
    expect(candidates.single.source, ArtistLogoSource.theAudioDb);
  });

  test('the same address from two sources is offered once', () async {
    final candidates = await _service(
      dir: _tempDir(),
      wikipedia: mockDio(
        (_) async => (
          200,
          jsonEncode({
            'claims': {
              'P154': [
                {
                  'mainsnak': {
                    'datavalue': {'value': _commonsFile},
                  },
                },
              ],
            },
          }),
        ),
      ),
      // The database answering with the press-kit address itself.
      audioDb: _audioDb(logo: WikipediaService.commonsFilePath(_commonsFile)),
    ).candidates(_artist);

    expect(candidates, hasLength(1));
  });

  test('a miss is remembered, so the next session asks nothing', () async {
    final dir = _tempDir();
    final first = await _service(
      dir: dir,
      wikipedia: _wikidata(file: ''),
      audioDb: _audioDb(logo: ''),
    ).candidates(_artist);
    expect(first, isEmpty);

    var calls = 0;
    final second = await _service(
      dir: dir,
      musicbrainz: _musicbrainz(onRequest: () => calls++),
      wikipedia: _wikidata(file: '', onRequest: () => calls++),
      audioDb: _audioDb(logo: '', onRequest: () => calls++),
    ).candidates(_artist);
    expect(second, isEmpty);
    expect(calls, 0);
  });

  test('a miss is asked again once its budget is spent', () async {
    final dir = _tempDir();
    final now = DateTime.utc(2026, 6);
    await _service(
      dir: dir,
      wikipedia: _wikidata(file: ''),
      audioDb: _audioDb(logo: ''),
      now: () => now,
    ).candidates(_artist);

    var calls = 0;
    final later = await _service(
      dir: dir,
      musicbrainz: _musicbrainz(onRequest: () => calls++),
      wikipedia: _wikidata(file: '', onRequest: () => calls++),
      audioDb: _audioDb(logo: '', onRequest: () => calls++),
      now: () => now.add(const Duration(days: 15)),
    ).candidates(_artist);
    expect(later, isEmpty);
    expect(calls, greaterThan(0));
  });

  test('a found logo outlives a miss', () async {
    final dir = _tempDir();
    final now = DateTime.utc(2026, 6);
    await _service(dir: dir, now: () => now).candidates(_artist);

    var calls = 0;
    final later = await _service(
      dir: dir,
      musicbrainz: _musicbrainz(onRequest: () => calls++),
      now: () => now.add(const Duration(days: 40)),
    ).candidates(_artist);
    expect(later, hasLength(2));
    expect(calls, 0);
  });

  test('two pages asking at once pay for one lookup', () async {
    var calls = 0;
    final service = _service(
      dir: _tempDir(),
      musicbrainz: _musicbrainz(onRequest: () => calls++),
    );
    final answers = await Future.wait([
      service.candidates(_artist),
      service.candidates(_artist),
    ]);

    expect(answers.first, hasLength(2));
    expect(answers.last, hasLength(2));
    expect(calls, _musicbrainzCallsPerLookup);
  });

  test('the key drops a YouTube channel suffix and nothing else', () {
    expect(
      artistLogoKey('Porter Robinson - Topic'),
      artistLogoKey('porter robinson'),
    );
    expect(
      artistLogoKey('  Porter   Robinson  '),
      artistLogoKey('Porter Robinson'),
    );
    // A comma or an ampersand inside a name is part of the name.
    expect(artistLogoKey('Earth, Wind & Fire'), 'earthwindfire');
    expect(artistLogoKey('Simon & Garfunkel'), 'simongarfunkel');
  });
}
