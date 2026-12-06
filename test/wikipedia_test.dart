// Tests for the Wikipedia client: the summary endpoint's shapes, the
// disambiguation and missing-page cases, the article a Wikidata entity
// resolves to, and the search that finds an article by words.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nixietube/sys/wikipedia.dart';

import 'mock_dio.dart';

/// A summary body as the REST endpoint writes it.
Map<String, Object?> _summary({
  String type = 'standard',
  String extract = 'An American producer.',
  String page = 'https://en.wikipedia.org/wiki/Porter_Robinson',
}) => {
  'type': type,
  'title': 'Porter Robinson',
  'extract': extract,
  'content_urls': {
    'desktop': {'page': page},
  },
  'thumbnail': {'source': 'https://upload.wikimedia.org/porter.png'},
};

void main() {
  test(
    'a summary answer carries the text, the address and the image',
    () async {
      var calls = 0;
      final wikipedia = WikipediaService(
        dio: mockDio((options) async {
          calls++;
          expect(options.uri.path, '/api/rest_v1/page/summary/Porter_Robinson');

          return (200, jsonEncode(_summary()));
        }),
      );

      final summary = await wikipedia.summary('Porter Robinson');
      expect(summary?.title, 'Porter Robinson');
      expect(summary?.extract, 'An American producer.');
      expect(summary?.url, 'https://en.wikipedia.org/wiki/Porter_Robinson');
      expect(summary?.thumbnail, 'https://upload.wikimedia.org/porter.png');
      // The same article is not asked for twice.
      await wikipedia.summary('Porter Robinson');
      expect(calls, 1);
    },
  );

  test('a disambiguation page says nothing', () async {
    final wikipedia = WikipediaService(
      dio: mockDio(
        (_) async => (200, jsonEncode(_summary(type: 'disambiguation'))),
      ),
    );
    expect(await wikipedia.summary('Nurture'), isNull);
  });

  test('a missing page is null and is remembered as missing', () async {
    var calls = 0;
    final wikipedia = WikipediaService(
      dio: mockDio((_) async {
        calls++;

        return (404, '');
      }),
    );
    expect(await wikipedia.summary('Nobody Known'), isNull);
    expect(await wikipedia.summary('Nobody Known'), isNull);
    expect(calls, 1);
  });

  test('an article linked from MusicBrainz is followed by its title', () async {
    String? asked;
    final wikipedia = WikipediaService(
      dio: mockDio((options) async {
        asked = options.uri.path;

        return (200, jsonEncode(_summary()));
      }),
    );

    final summary = await wikipedia.summaryForUrl(
      'https://en.wikipedia.org/wiki/Porter_Robinson',
    );
    expect(summary?.extract, 'An American producer.');
    expect(asked, '/api/rest_v1/page/summary/Porter_Robinson');
  });

  test('a link to another language is not an English article', () async {
    var calls = 0;
    final wikipedia = WikipediaService(
      dio: mockDio((_) async {
        calls++;

        return (200, jsonEncode(_summary()));
      }),
    );
    expect(
      await wikipedia.summaryForUrl('https://de.wikipedia.org/wiki/Porter'),
      isNull,
    );
    expect(calls, 0);
  });

  test('a Wikidata entity resolves through its English sitelink', () async {
    final wikipedia = WikipediaService(
      dio: mockDio((options) async {
        if (options.uri.host == 'www.wikidata.org') {
          expect(options.uri.queryParameters['ids'], 'Q21084');
          expect(options.uri.queryParameters['sitefilter'], 'enwiki');

          return (
            200,
            jsonEncode({
              'entities': {
                'Q21084': {
                  'sitelinks': {
                    'enwiki': {'title': 'Porter Robinson'},
                  },
                },
              },
            }),
          );
        }

        return (200, jsonEncode(_summary()));
      }),
    );

    final summary = await wikipedia.summaryForWikidata('Q21084');
    expect(summary?.extract, 'An American producer.');
  });

  test('a Wikidata logo becomes a Commons address', () async {
    final wikipedia = WikipediaService(
      dio: mockDio((options) async {
        expect(options.uri.host, 'www.wikidata.org');
        expect(options.uri.queryParameters['action'], 'wbgetclaims');
        expect(options.uri.queryParameters['entity'], 'Q185828');
        expect(options.uri.queryParameters['property'], 'P154');

        return (
          200,
          jsonEncode({
            'claims': {
              'P154': [
                {
                  'mainsnak': {
                    'datavalue': {'value': 'Daft Punk logo.svg'},
                  },
                },
              ],
            },
          }),
        );
      }),
    );

    expect(
      await wikipedia.logoUrl('Q185828'),
      'https://commons.wikimedia.org/wiki/Special:FilePath/'
      'Daft%20Punk%20logo.svg?width=800',
    );
  });

  test('an entity that declares no logo answers empty', () async {
    final wikipedia = WikipediaService(
      dio: mockDio(
        (_) async => (200, jsonEncode({'claims': <String, Object?>{}})),
      ),
    );

    expect(await wikipedia.logoUrl('Q1'), isEmpty);
  });

  test('a blank entity asks nothing', () async {
    var calls = 0;
    final wikipedia = WikipediaService(
      dio: mockDio((_) async {
        calls++;

        return (200, '{}');
      }),
    );

    expect(await wikipedia.logoUrl(''), isEmpty);
    expect(calls, 0);
  });

  test('the search keeps a hit that names the artist', () async {
    String? asked;
    final wikipedia = WikipediaService(
      dio: mockDio((options) async {
        asked = options.uri.queryParameters['srsearch'];

        return (
          200,
          jsonEncode({
            'query': {
              'search': [
                {'title': 'Porter (disambiguation)'},
                {'title': 'Porter Robinson'},
              ],
            },
          }),
        );
      }),
    );

    expect(
      await wikipedia.searchTitle(
        'Porter Robinson musician',
        mustMention: 'Porter Robinson',
      ),
      'Porter Robinson',
    );
    expect(asked, 'Porter Robinson musician');
  });

  test('the search gives up when no hit names what was asked for', () async {
    final wikipedia = WikipediaService(
      dio: mockDio(
        (_) async => (
          200,
          jsonEncode({
            'query': {
              'search': [
                {'title': 'Something Else Entirely'},
              ],
            },
          }),
        ),
      ),
    );

    expect(
      await wikipedia.searchTitle('Nurture', mustMention: 'Nurture'),
      isNull,
    );
  });

  test('englishArticleTitle reads only English article addresses', () {
    expect(
      WikipediaService.englishArticleTitle(
        'https://en.wikipedia.org/wiki/Random_Access_Memories',
      ),
      'Random Access Memories',
    );
    expect(
      WikipediaService.englishArticleTitle(
        'https://en.wikipedia.org/wiki/Nurture',
      ),
      'Nurture',
    );
    expect(
      WikipediaService.englishArticleTitle('https://en.wikipedia.org/'),
      '',
    );
    expect(
      WikipediaService.englishArticleTitle('https://example.com/wiki/Song'),
      '',
    );
    expect(WikipediaService.englishArticleTitle(''), '');
    expect(
      WikipediaService.englishArticleTitle(
        'https://en.wikipedia.org/wiki/Caf%C3%A9',
      ),
      'Café',
    );
  });
}
