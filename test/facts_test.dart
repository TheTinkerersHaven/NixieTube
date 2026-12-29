// Tests for the facts the info panels are built from: the chain each one
// walks, the fallbacks when a source has nothing, and the on-disk cache
// that keeps a repeat play free.

import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/database/local_cache.dart';
import 'package:nixietube/sys/deezer.dart';
import 'package:nixietube/sys/facts.dart';
import 'package:nixietube/sys/musicbrainz.dart';
import 'package:nixietube/sys/theaudiodb.dart';
import 'package:nixietube/sys/wikipedia.dart';

import 'mock_dio.dart';

/// The track the panels are opened on: a video title carrying the noise a
/// catalogue does not.
const _track = Track(
  videoId: 'v1',
  title: 'Language (Official Video)',
  artists: [ArtistRef('Porter Robinson')],
  durationSec: 368,
);

/// The article the artist's MusicBrainz link points at.
const _article = 'Porter Robinson';

/// A track by an artist whose name is also a year.
const _yearTrack = Track(
  videoId: 'v2',
  title: 'Stepping Stone',
  artists: [ArtistRef('1991')],
  durationSec: 200,
);

/// The year's own article, which must never stand in for the artist.
const _yearArticle = {
  'type': 'standard',
  'title': '1991',
  'description': 'Calendar year',
  'extract':
      '1991 (MCMXCI) was a common year starting on Tuesday of the Gregorian '
      'calendar.',
  'content_urls': {
    'desktop': {'page': 'https://en.wikipedia.org/wiki/1991'},
  },
};

/// A MusicBrainz answer that knows the recording and links no article, so
/// the walk has to search by name.
Dio _yearMusicbrainz() => mockDio(
  (_) async => (
    200,
    jsonEncode({
      'recordings': [
        {
          'id': 'rec-2',
          'title': 'Stepping Stone',
          'length': 200000,
          'artist-credit': [
            {
              'name': '1991',
              'artist': {'id': 'artist-1991', 'name': '1991'},
            },
          ],
        },
      ],
    }),
  ),
);

/// Sources one track walk asks: the recording, then its artist.
const _sourcesPerWalk = 2;

/// A Dio whose every answer is a 404: that source has nothing to say.
Dio _silent() => mockDio((_) async => (404, ''));

/// A fresh in-memory SQLite cache for one test.
LocalCache _newCache() {
  final cache = LocalCache.inMemory();
  addTearDown(cache.close);

  return cache;
}

/// The MusicBrainz client a test scripts, with its rate gate off.
MusicBrainzService _musicbrainz(Dio dio) =>
    MusicBrainzService(dio: dio, minInterval: Duration.zero);

/// A service over the four scripted sources.
FactsService _service({
  required LocalCache cache,
  Dio? musicbrainz,
  Dio? wikipedia,
  Dio? deezer,
  Dio? audioDb,
  DateTime Function()? now,
  Duration ttl = factsTtl,
}) => FactsService(
  musicbrainz: _musicbrainz(musicbrainz ?? _silent()),
  wikipedia: WikipediaService(dio: wikipedia ?? _silent()),
  deezer: DeezerService(dio: deezer ?? _silent()),
  audioDb: TheAudioDbService(dio: audioDb ?? _silent()),
  localCache: cache,
  now: now,
  ttl: ttl,
);

/// A MusicBrainz answer that knows the recording and the artist, with the
/// artist linked to [wiki] (defaults to [_article]).
Dio _linkedMusicbrainz({
  String wiki = _article,
  void Function()? onRequest,
}) => mockDio((options) async {
  onRequest?.call();
  final path = options.uri.path;
  if (path == '/ws/2/recording/') {
    return (
      200,
      jsonEncode({
        'recordings': [
          {
            'id': 'rec-1',
            'title': 'Language',
            'length': 368000,
            'first-release-date': '2012-08-12',
            'tags': [
              {'name': 'electronic'},
            ],
            'artist-credit': [
              {
                'name': 'Porter Robinson',
                'artist': {'id': 'artist-1', 'name': 'Porter Robinson'},
              },
            ],
            'releases': [
              {
                'id': 'rel-1',
                'title': 'Language',
                'date': '2012-08-12',
                'label-info': [
                  {
                    'label': {'name': 'Astralwerks'},
                  },
                ],
                'release-group': {'primary-type': 'Single'},
              },
            ],
          },
        ],
      }),
    );
  }

  return (
    200,
    jsonEncode({
      'name': 'Porter Robinson',
      'genres': [
        {'name': 'electronic', 'count': 12},
        {'name': 'synth-pop', 'count': 7},
      ],
      'tags': [
        {'name': 'edm', 'count': 5},
      ],
      'relations': [
        {
          'type': 'wikipedia',
          'url': {'resource': 'https://en.wikipedia.org/wiki/$wiki'},
        },
      ],
    }),
  );
});

/// A Wikipedia client that answers with one article's text.
Dio _wikipedia(String extract) => mockDio((_) async {
  return (
    200,
    jsonEncode({
      'type': 'standard',
      'title': _article,
      'extract': extract,
      'content_urls': {
        'desktop': {'page': 'https://en.wikipedia.org/wiki/porter'},
      },
    }),
  );
});

void main() {
  test(
    'a track takes its genres from the catalogue and prose from the article',
    () async {
      final facts = _service(
        cache: _newCache(),
        musicbrainz: _linkedMusicbrainz(),
        wikipedia: _wikipedia('An American producer.'),
      );

      final track = await facts.trackFacts(_track);
      expect(track.genres, ['electronic', 'synth-pop', 'edm']);
      expect(track.album, 'Language');
      expect(track.label, 'Astralwerks');
      expect(track.released, '2012-08-12');
      expect(track.releaseSource, FactsSource.musicBrainz);
      expect(track.about, 'An American producer.');
      expect(track.aboutSource, FactsSource.wikipedia);
    },
  );

  test(
    'a producer with no Wikipedia article gets the database biography',
    () async {
      final facts = _service(
        cache: _newCache(),
        musicbrainz: mockDio(
          (_) async => (
            200,
            jsonEncode({
              'recordings': [
                {
                  'id': 'rec-1',
                  'title': 'Language',
                  'length': 368000,
                  'artist-credit': [
                    {
                      'name': 'Porter Robinson',
                      'artist': {'id': 'artist-1', 'name': 'Porter Robinson'},
                    },
                  ],
                },
              ],
            }),
          ),
        ),
        wikipedia: mockDio(
          (_) async => (200, jsonEncode({'query': <String, Object?>{}})),
        ),
        audioDb: mockDio(
          (_) async => (
            200,
            jsonEncode({
              'artists': [
                {
                  'strArtist': 'Porter Robinson',
                  'strBiography': 'Biography:\nA producer from Chapel Hill.',
                  'strGenre': 'Electronic',
                },
              ],
            }),
          ),
        ),
      );

      final track = await facts.trackFacts(_track);
      expect(track.about, 'A producer from Chapel Hill.');
      expect(track.aboutSource, FactsSource.theAudioDb);
    },
  );

  test(
    'an artist link that redirects to a list of artists falls back to the database',
    () async {
      // The relation points at a redirect that the summary endpoint follows
      // to the list of Monstercat artists. That lead must not stand in for
      // the artist; the walk falls through to the search and then TheAudioDB.
      final facts = _service(
        cache: _newCache(),
        musicbrainz: _linkedMusicbrainz(wiki: 'Bad Computer'),
        wikipedia: mockDio((options) async {
          if (options.uri.path == '/w/api.php') {
            return (200, jsonEncode({'query': <String, Object?>{}}));
          }

          return (
            200,
            jsonEncode({
              'type': 'standard',
              'title': 'List of Monstercat artists',
              'extract':
                  'This is a list of artists who are recording for or once '
                  'recorded for Monstercat.',
              'content_urls': {
                'desktop': {
                  'page': 'https://en.wikipedia.org/wiki/List_of_Monstercat_artists',
                },
              },
            }),
          );
        }),
        audioDb: mockDio(
          (_) async => (
            200,
            jsonEncode({
              'artists': [
                {
                  'strArtist': 'Porter Robinson',
                  'strBiography': 'A producer from Chapel Hill.',
                },
              ],
            }),
          ),
        ),
      );

      final track = await facts.trackFacts(_track);
      expect(track.about, 'A producer from Chapel Hill.');
      expect(track.aboutSource, FactsSource.theAudioDb);
    },
  );

  test(
    'an artist named after a year is not given that year article',
    () async {
      // MusicBrainz knows the recording and links nothing, so the walk falls
      // back to a search by name — where the year used to answer through
      // "1991 in film", a title that merely carries the artist's name.
      var summaries = 0;
      final facts = _service(
        cache: _newCache(),
        musicbrainz: _yearMusicbrainz(),
        wikipedia: mockDio((options) async {
          if (options.uri.path == '/w/api.php') {
            return (
              200,
              jsonEncode({
                'query': {
                  'search': [
                    {'title': '1991 in film'},
                  ],
                },
              }),
            );
          }
          summaries++;

          return (200, jsonEncode(_yearArticle));
        }),
      );

      final track = await facts.trackFacts(_yearTrack);
      expect(track.about, isEmpty);
      expect(track.aboutSource, FactsSource.none);
      // The title alone settled it: the year's page was never fetched.
      expect(summaries, 0);
    },
  );

  test(
    'a year article that answers the name itself is still not the artist',
    () async {
      // The page titled exactly "1991" passes the title check, so the guard
      // that stops it is the one reading what the article is about.
      var summaries = 0;
      final facts = _service(
        cache: _newCache(),
        musicbrainz: _yearMusicbrainz(),
        wikipedia: mockDio((options) async {
          if (options.uri.path == '/w/api.php') {
            return (
              200,
              jsonEncode({
                'query': {
                  'search': [
                    {'title': '1991'},
                  ],
                },
              }),
            );
          }
          summaries++;

          return (200, jsonEncode(_yearArticle));
        }),
      );

      final track = await facts.trackFacts(_yearTrack);
      expect(track.about, isEmpty);
      expect(track.aboutSource, FactsSource.none);
      expect(summaries, 1);
    },
  );

  test(
    'an artist named after a common first name is not given the name page',
    () async {
      // Searching "Conrad musician" answers "Conrad (name)", which passes
      // the exact-title check; its lead ("a German masculine given
      // name") is about the name, not the artist.
      const track = Track(
        videoId: 'v3',
        title: 'Song',
        artists: [ArtistRef('Conrad')],
        durationSec: 200,
      );
      var summaries = 0;
      final facts = _service(
        cache: _newCache(),
        musicbrainz: mockDio(
          (_) async => (
            200,
            jsonEncode({
              'recordings': [
                {
                  'id': 'rec-3',
                  'title': 'Song',
                  'length': 200000,
                  'artist-credit': [
                    {
                      'name': 'Conrad',
                      'artist': {'id': 'artist-conrad', 'name': 'Conrad'},
                    },
                  ],
                },
              ],
            }),
          ),
        ),
        wikipedia: mockDio((options) async {
          if (options.uri.path == '/w/api.php') {
            return (
              200,
              jsonEncode({
                'query': {
                  'search': [
                    {'title': 'Conrad (name)'},
                  ],
                },
              }),
            );
          }
          summaries++;

          return (
            200,
            jsonEncode({
              'type': 'standard',
              'title': 'Conrad (name)',
              'description': 'Name list',
              'extract':
                  'Conrad is a German masculine given name and a surname.',
              'content_urls': {
                'desktop': {
                  'page': 'https://en.wikipedia.org/wiki/Conrad_(name)',
                },
              },
            }),
          );
        }),
      );

      final trackFacts = await facts.trackFacts(track);
      expect(trackFacts.about, isEmpty);
      expect(trackFacts.aboutSource, FactsSource.none);
      expect(summaries, 1);
    },
  );

  test('a release the catalogue has not got comes from Deezer', () async {
    final facts = _service(
      cache: _newCache(),
      musicbrainz: mockDio(
        (_) async => (200, jsonEncode({'recordings': [], 'artists': []})),
      ),
      deezer: mockDio((options) async {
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

        return (
          200,
          jsonEncode({
            'title': 'Language',
            'release_date': '2012-08-12',
            'label': 'Astralwerks',
          }),
        );
      }),
    );

    final track = await facts.trackFacts(_track);
    expect(track.album, 'Language');
    expect(track.released, '2012-08-12');
    expect(track.label, 'Astralwerks');
    expect(track.releaseSource, FactsSource.deezer);
  });

  test(
    'the album panel merges the catalogue release with Deezer genres',
    () async {
      final facts = _service(
        cache: _newCache(),
        musicbrainz: mockDio(
          (_) async => (
            200,
            jsonEncode({
              'releases': [
                {
                  'id': 'rel-1',
                  'title': 'Nurture',
                  'date': '2021-04-23',
                  'label-info': [
                    {
                      'label': {'name': 'Mom+Pop'},
                    },
                  ],
                  'release-group': {'primary-type': 'Album'},
                },
              ],
            }),
          ),
        ),
        deezer: mockDio((options) async {
          if (options.uri.path == '/search/album') {
            return (
              200,
              jsonEncode({
                'data': [
                  {'id': 7, 'title': 'Nurture'},
                ],
              }),
            );
          }

          return (
            200,
            jsonEncode({
              'title': 'Nurture',
              'release_date': '2021-04-23',
              'genres': {
                'data': [
                  {'name': 'Electro'},
                ],
              },
            }),
          );
        }),
        wikipedia: mockDio((options) async {
          if (options.uri.path == '/w/api.php') {
            return (
              200,
              jsonEncode({
                'query': {
                  'search': [
                    {'title': 'Nurture'},
                  ],
                },
              }),
            );
          }

          return (
            200,
            jsonEncode({
              'type': 'standard',
              'title': 'Nurture',
              'extract': 'The second album.',
            }),
          );
        }),
      );

      final album = await facts.albumFacts('Porter Robinson', 'Nurture');
      expect(album.release?.title, 'Nurture');
      expect(album.release?.label, 'Mom+Pop');
      expect(album.releaseSource, FactsSource.musicBrainz);
      expect(album.genres, ['Electro']);
      expect(album.about, 'The second album.');
      expect(album.aboutSource, FactsSource.wikipedia);
    },
  );

  test('an answer is cached on disk for a fortnight', () async {
    final cache = _newCache();
    var calls = 0;
    final now = DateTime.utc(2026, 6);
    final facts = _service(
      cache: cache,
      musicbrainz: _linkedMusicbrainz(onRequest: () => calls++),
      wikipedia: _wikipedia('An American producer.'),
      now: () => now,
    );

    final first = await facts.trackFacts(_track);
    expect(first.about, 'An American producer.');
    final asked = calls;
    expect(asked, 2);

    // The same service answers from memory.
    await facts.trackFacts(_track);
    expect(calls, asked);

    // A service starting fresh over the same SQLite database answers without
    // touching the network at all.
    final reopened = _service(
      cache: cache,
      musicbrainz: _linkedMusicbrainz(onRequest: () => calls++),
      wikipedia: _wikipedia('An American producer.'),
      now: () => now.add(const Duration(days: 1)),
    );
    final again = await reopened.trackFacts(_track);
    expect(again.genres, first.genres);
    expect(again.about, first.about);
    expect(again.aboutSource, FactsSource.wikipedia);
    expect(again.releaseSource, FactsSource.musicBrainz);
    expect(calls, asked);

    // A day past the fortnight the answer is asked for again; the sources
    // are silent here, so what comes back is empty.
    final stale = _service(
      cache: cache,
      musicbrainz: _linkedMusicbrainz(onRequest: () => calls++),
      wikipedia: _wikipedia('An American producer.'),
      now: () => now.add(const Duration(days: 15)),
    );
    final refetched = await stale.trackFacts(_track);
    expect(refetched.about, 'An American producer.');
    expect(calls, greaterThan(asked));
  });

  test('an answer that carries nothing is not cached', () async {
    var calls = 0;
    final facts = _service(
      cache: _newCache(),
      musicbrainz: mockDio((_) async {
        calls++;

        return (404, '');
      }),
    );

    final first = await facts.trackFacts(_track);
    expect(first.isEmpty, isTrue);
    await facts.trackFacts(_track);
    // Two sources per walk, and the empty answer left the cache alone.
    expect(calls, _sourcesPerWalk * 2);
  });

  test('a blank track skips every source', () async {
    var calls = 0;
    final facts = _service(
      cache: _newCache(),
      musicbrainz: mockDio((_) async {
        calls++;

        return (404, '');
      }),
    );

    final unknown = await facts.trackFacts(
      const Track(videoId: 'v2', title: 'Song'),
    );
    expect(unknown.isEmpty, isTrue);
    expect(calls, 0);
  });

  test(
    'album facts round-trip through SQLite without hitting the network',
    () async {
      final cache = _newCache();
      var calls = 0;
      final now = DateTime.utc(2026, 6);
      final facts = _service(
        cache: cache,
        now: () => now,
        musicbrainz: mockDio((_) async {
          calls++;

          return (
            200,
            jsonEncode({
              'releases': [
                {
                  'id': 'rel-1',
                  'title': 'Nurture',
                  'date': '2021-04-23',
                  'country': 'US',
                  'label-info': [
                    {
                      'label': {'name': 'Mom+Pop'},
                    },
                  ],
                  'release-group': {'primary-type': 'Album'},
                },
              ],
            }),
          );
        }),
        deezer: mockDio((options) async {
          calls++;
          if (options.uri.path == '/search/album') {
            return (
              200,
              jsonEncode({
                'data': [
                  {'id': 7, 'title': 'Nurture'},
                ],
              }),
            );
          }

          return (
            200,
            jsonEncode({
              'title': 'Nurture',
              'release_date': '2021-04-23',
              'genres': {
                'data': [
                  {'name': 'Electro'},
                ],
              },
            }),
          );
        }),
        wikipedia: mockDio((options) async {
          calls++;
          if (options.uri.path == '/w/api.php') {
            return (
              200,
              jsonEncode({
                'query': {
                  'search': [
                    {'title': 'Nurture'},
                  ],
                },
              }),
            );
          }

          return (
            200,
            jsonEncode({
              'type': 'standard',
              'title': 'Nurture',
              'extract': 'The second album.',
            }),
          );
        }),
      );

      final first = await facts.albumFacts('Porter Robinson', 'Nurture');
      final asked = calls;
      expect(asked, greaterThan(0));

      final reopened = _service(
        cache: cache,
        now: () => now.add(const Duration(days: 1)),
        musicbrainz: mockDio((_) async {
          calls++;

          return (500, '');
        }),
      );
      final again = await reopened.albumFacts('Porter Robinson', 'Nurture');
      expect(calls, asked);
      expect(again.genres, first.genres);
      expect(again.about, 'The second album.');
      expect(again.aboutSource, FactsSource.wikipedia);
      expect(again.release?.title, 'Nurture');
      expect(again.release?.date, '2021-04-23');
      expect(again.release?.country, 'US');
      expect(again.release?.label, 'Mom+Pop');
      expect(again.release?.primaryType, 'Album');
      expect(again.releaseSource, FactsSource.musicBrainz);
    },
  );
}
