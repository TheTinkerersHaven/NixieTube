// Tests for the MusicBrainz release lookup: parsing, cache and failure
// behaviour.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:nixietube/sys/musicbrainz.dart';

import 'mock_dio.dart';

/// Length of the recording the fixtures describe, in seconds.
const _languageSec = 368;

void main() {
  test('lookupRelease parses the release facts and caches them', () async {
    var calls = 0;
    final musicbrainz = MusicBrainzService(
      minInterval: Duration.zero,
      dio: mockDio((options) async {
        calls++;
        expect(
          options.uri.queryParameters['query'],
          'release:"Random Access Memories" AND artist:"Daft Punk"',
        );

        return (
          200,
          jsonEncode({
            'releases': [
              {
                'id': 'mbid-1',
                'title': 'Random Access Memories',
                'date': '2013-05-17',
                'country': 'GB',
                'label-info': [
                  {
                    'label': {'name': 'Columbia'},
                  },
                ],
                'release-group': {
                  'primary-type': 'Album',
                  'secondary-types': ['Remix'],
                },
              },
            ],
          }),
        );
      }),
    );

    final release = await musicbrainz.lookupRelease(
      'Daft Punk',
      'Random Access Memories',
    );
    if (release == null) fail('the release should be found');
    expect(release.date, '2013-05-17');
    expect(release.label, 'Columbia');
    expect(release.country, 'GB');
    expect(release.primaryType, 'Album');
    expect(release.secondaryTypes, ['Remix']);

    // A second lookup is served from the cache.
    final again = await musicbrainz.lookupRelease(
      'Daft Punk',
      'Random Access Memories',
    );
    expect(again, same(release));
    expect(calls, 1);
  });

  test('year hint picks the matching edition', () async {
    final musicbrainz = MusicBrainzService(
      minInterval: Duration.zero,
      dio: mockDio(
        (_) async => (
          200,
          jsonEncode({
            'releases': [
              {'title': 'Random Access Memories', 'date': '2023-05-12'},
              {'title': 'Random Access Memories', 'date': '2013-05-17'},
            ],
          }),
        ),
      ),
    );
    final release = await musicbrainz.lookupRelease(
      'Daft Punk',
      'Random Access Memories',
      year: '2013',
    );
    expect(release?.date, '2013-05-17');
  });

  test('without a year hint the earliest release wins', () async {
    final musicbrainz = MusicBrainzService(
      minInterval: Duration.zero,
      dio: mockDio(
        (_) async => (
          200,
          jsonEncode({
            'releases': [
              {'title': 'Random Access Memories', 'date': '2023-05-12'},
              {'title': 'Random Access Memories', 'date': '2013-05-17'},
            ],
          }),
        ),
      ),
    );
    final release = await musicbrainz.lookupRelease(
      'Daft Punk',
      'Random Access Memories',
    );
    expect(release?.date, '2013-05-17');
  });

  test('no release match yields null', () async {
    final musicbrainz = MusicBrainzService(
      minInterval: Duration.zero,
      dio: mockDio((_) async => (200, jsonEncode({'releases': []}))),
    );
    expect(await musicbrainz.lookupRelease('Nobody', 'Nothing'), isNull);
  });

  test('a failed request yields null', () async {
    final musicbrainz = MusicBrainzService(
      minInterval: Duration.zero,
      dio: mockDio((_) async => (503, 'busy')),
    );
    expect(await musicbrainz.lookupRelease('Nobody', 'Nothing'), isNull);
  });

  test('blank artist or album skips the request', () async {
    var calls = 0;
    final musicbrainz = MusicBrainzService(
      minInterval: Duration.zero,
      dio: mockDio((_) async {
        calls++;

        return (200, '{}');
      }),
    );
    expect(await musicbrainz.lookupRelease('', 'Album'), isNull);
    expect(await musicbrainz.lookupRelease('Artist', ''), isNull);
    expect(calls, 0);
  });
  test('lookupRecording takes the closest hit and reads its release', () async {
    final musicbrainz = MusicBrainzService(
      minInterval: Duration.zero,
      dio: mockDio((options) async {
        expect(options.uri.path, '/ws/2/recording/');
        expect(
          options.uri.queryParameters['query'],
          'recording:"Language" AND artist:"Porter Robinson"',
        );

        return (
          200,
          jsonEncode({
            'recordings': [
              {
                'id': 'rec-radio',
                'title': 'Language (Radio Edit)',
                'length': 220000,
                'artist-credit': [
                  {
                    'name': 'Porter Robinson',
                    'artist': {'id': 'artist-1', 'name': 'Porter Robinson'},
                  },
                ],
              },
              {
                'id': 'rec-1',
                'title': 'Language',
                'length': 368000,
                'first-release-date': '2012-08-12',
                'tags': [
                  {'name': 'electronic'},
                  {'name': '2022'},
                ],
                'artist-credit': [
                  {
                    'name': 'Porter Robinson',
                    'artist': {'id': 'artist-1', 'name': 'Porter Robinson'},
                  },
                ],
                'releases': [
                  {'id': 'rel-2', 'title': 'Language', 'date': '2014-01-01'},
                  {
                    'id': 'rel-1',
                    'title': 'Language',
                    'date': '2012-08-12',
                    'country': 'US',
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
      }),
    );

    final recording = await musicbrainz.lookupRecording(
      'Porter Robinson',
      'Language',
      durationSec: _languageSec,
    );
    if (recording == null) fail('the recording should be found');
    expect(recording.mbid, 'rec-1');
    expect(recording.artistMbid, 'artist-1');
    expect(recording.genres, ['electronic']);
    expect(recording.firstReleaseDate, '2012-08-12');
    expect(recording.release?.title, 'Language');
    expect(recording.release?.date, '2012-08-12');
    expect(recording.release?.label, 'Astralwerks');
    expect(recording.release?.primaryType, 'Single');

    // The cache answers the second call.
    final again = await musicbrainz.lookupRecording(
      'Porter Robinson',
      'Language',
    );
    expect(again, same(recording));
  });

  test('lookupRecording rejects a same-titled song by another act', () async {
    final musicbrainz = MusicBrainzService(
      minInterval: Duration.zero,
      dio: mockDio(
        (_) async => (
          200,
          jsonEncode({
            'recordings': [
              {
                'id': 'rec-other',
                'title': 'Language',
                'artist-credit': [
                  {
                    'name': 'Some Other Band',
                    'artist': {'id': 'other', 'name': 'Some Other Band'},
                  },
                ],
              },
            ],
          }),
        ),
      ),
    );

    expect(
      await musicbrainz.lookupRecording('Porter Robinson', 'Language'),
      isNull,
    );
  });

  test('lookupArtist reads genres, tags and the article links', () async {
    var calls = 0;
    final musicbrainz = MusicBrainzService(
      minInterval: Duration.zero,
      dio: mockDio((options) async {
        calls++;
        if (options.uri.path == '/ws/2/artist/') {
          return (
            200,
            jsonEncode({
              'artists': [
                {'id': 'artist-1', 'name': 'Porter Robinson'},
                {'id': 'artist-2', 'name': 'Porter Robinson Tribute Band'},
              ],
            }),
          );
        }
        expect(options.uri.path, '/ws/2/artist/artist-1');
        expect(options.uri.queryParameters['inc'], 'genres+tags+url-rels');

        return (
          200,
          jsonEncode({
            'name': 'Porter Robinson',
            'genres': [
              {'name': 'electronic', 'count': 12},
              {'name': 'synth-pop', 'count': 7},
            ],
            'tags': [
              {'name': 'Electronic', 'count': 12},
              {'name': '2022', 'count': 1},
              {'name': 'edm', 'count': 5},
            ],
            'relations': [
              {
                'type': 'wikidata',
                'url': {'resource': 'https://www.wikidata.org/wiki/Q21084'},
              },
              {
                'type': 'wikipedia',
                'url': {
                  'resource': 'https://en.wikipedia.org/wiki/Porter_Robinson',
                },
              },
            ],
          }),
        );
      }),
    );

    final artist = await musicbrainz.lookupArtist('Porter Robinson');
    if (artist == null) fail('the artist should be found');
    // The exact name wins over the first hit, and the year tag is dropped.
    expect(artist.mbid, 'artist-1');
    expect(artist.genres, ['electronic', 'synth-pop', 'edm']);
    expect(artist.wikipedia, 'Porter Robinson');
    expect(artist.wikidata, 'Q21084');
    expect(calls, 2);
  });

  test('lookupArtist with an id skips the name search', () async {
    var calls = 0;
    final musicbrainz = MusicBrainzService(
      minInterval: Duration.zero,
      dio: mockDio((options) async {
        calls++;
        expect(options.uri.path, '/ws/2/artist/artist-9');

        return (200, jsonEncode({'name': 'Someone'}));
      }),
    );

    final artist = await musicbrainz.lookupArtist('Someone', mbid: 'artist-9');
    expect(artist?.mbid, 'artist-9');
    expect(artist?.genres, isEmpty);
    expect(calls, 1);
  });

  test('requests keep the one-a-second spacing', () async {
    // A short interval stands in for the service's second, so the test
    // measures the gate rather than waiting on it.
    const interval = Duration(milliseconds: 120);
    final musicbrainz = MusicBrainzService(
      minInterval: interval,
      dio: mockDio((_) async => (200, jsonEncode({'releases': []}))),
    );
    final clock = Stopwatch()..start();
    await musicbrainz.lookupRelease('First', 'Album');
    await musicbrainz.lookupRelease('Second', 'Album');
    clock.stop();
    expect(
      clock.elapsedMilliseconds,
      greaterThanOrEqualTo(interval.inMilliseconds),
    );
  });
}
