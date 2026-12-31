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
  String title = 'Porter Robinson',
  String description = '',
}) => {
  'type': type,
  'title': title,
  'description': description,
  'extract': extract,
  'content_urls': {
    'desktop': {'page': page},
  },
  'thumbnail': {'source': 'https://upload.wikimedia.org/porter.png'},
};

/// The lead a bare year's article opens with.
const _yearLead =
    '1991 (MCMXCI) was a common year starting on Tuesday of the Gregorian '
    'calendar, the 1991st year of the Common Era.';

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
      // The same article is not asked for twice.
      await wikipedia.summary('Porter Robinson');
      expect(calls, 1);
    },
  );

  test(
    "a redirect to a list of artists is not the artist's summary",
    () async {
      // "Bad Computer" is a redirect to the list of Monstercat artists; the
      // summary endpoint follows it silently and would hand back the list's
      // lead as a biography.
      final wikipedia = WikipediaService(
        dio: mockDio(
          (_) async => (
            200,
            jsonEncode(
              _summary(
                title: 'List of Monstercat artists',
                page:
                    'https://en.wikipedia.org/wiki/List_of_Monstercat_artists',
                extract:
                    'This is a list of artists who are recording for or once '
                    'recorded for Monstercat.',
              ),
            ),
          ),
        ),
      );
      expect(await wikipedia.summary('Bad Computer'), isNull);
    },
  );

  test(
    "a redirect to another article about the artist is still followed",
    () async {
      final wikipedia = WikipediaService(
        dio: mockDio(
          (_) async => (
            200,
            jsonEncode(
              _summary(
                title: 'Bad Computer (artist)',
                extract: 'An American electronic producer.',
              ),
            ),
          ),
        ),
      );
      expect(
        (await wikipedia.summary('Bad Computer'))?.extract,
        'An American electronic producer.',
      );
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

  test(
    'a calendar year is not a subject, and a band that is one is not a year',
    () async {
      final year = WikipediaService(
        dio: mockDio(
          (_) async => (
            200,
            jsonEncode(
              _summary(
                title: '1991',
                description: 'Calendar year',
                extract: _yearLead,
              ),
            ),
          ),
        ),
      );
      expect((await year.summary('1991'))?.isAboutATimeSpan, isTrue);

      final band = WikipediaService(
        dio: mockDio(
          (_) async => (
            200,
            jsonEncode(
              _summary(
                title: 'The 1975',
                description: 'English pop rock band',
                extract:
                    'The 1975 are an English pop rock band formed in '
                    'Manchester in 2002.',
              ),
            ),
          ),
        ),
      );
      expect((await band.summary('The 1975'))?.isAboutATimeSpan, isFalse);
    },
  );

  test('a name page is told apart from an article about a person', () async {
    final wikipedia = WikipediaService(
      dio: mockDio((options) async {
        final isName = options.uri.path.contains('name');

        return (
          200,
          jsonEncode(
            isName
                ? _summary(
                    title: 'Conrad (name)',
                    description: 'Name list',
                    extract:
                        'Conrad is a German masculine given name and a '
                        'surname.',
                  )
                : _summary(
                    title: 'Conrad Keely',
                    description: 'American musician',
                    extract: 'Conrad Keely is an American musician.',
                  ),
          ),
        );
      }),
    );
    final name = await wikipedia.summary('Conrad (name)');
    final person = await wikipedia.summary('Conrad Keely');
    expect(name?.isAboutAName, isTrue);
    expect(person?.isAboutAName, isFalse);
  });

  test(
    'a year page that declares no description is read from its lead',
    () async {
      // "1991 in film" and its neighbours carry no description at all, so the
      // lead is the only thing left to tell a period from a person.
      final wikipedia = WikipediaService(
        dio: mockDio(
          (_) async => (
            200,
            jsonEncode(_summary(title: '1991', extract: _yearLead)),
          ),
        ),
      );
      expect((await wikipedia.summary('1991'))?.isAboutATimeSpan, isTrue);
    },
  );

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

  test(
    'a search for a subject takes the name, not a page carrying it',
    () async {
      final wikipedia = WikipediaService(
        dio: mockDio(
          (_) async => (
            200,
            jsonEncode({
              'query': {
                'search': [
                  {'title': '1991 in film'},
                  {'title': '1991 Soviet coup attempt'},
                  {'title': '1991 (rapper)'},
                ],
              },
            }),
          ),
        ),
      );

      expect(
        await wikipedia.searchTitle(
          '1991 musician',
          mustMention: '1991',
          exactTitle: true,
        ),
        '1991 (rapper)',
      );
    },
  );

  test('subject classifiers reject songs and doctrines for artists', () {
    const eltonSong = WikipediaSummary(
      title: 'Original Sin',
      description: '2002 single by Elton John',
      extract:
          '"Original Sin" is a song by British musician Elton John and '
          "lyricist Bernie Taupin from John's twenty-sixth studio album.",
    );
    expect(eltonSong.isAboutANonArtist, isTrue);
    expect(eltonSong.isAboutAnArtist, isFalse);

    const doctrine = WikipediaSummary(
      title: 'Original sin',
      description: 'Christian doctrine',
      extract: 'Original sin is the Christian doctrine of a state of sin.',
    );
    expect(doctrine.isAboutANonArtist, isTrue);
    expect(doctrine.isAboutAnArtist, isFalse);

    const artist = WikipediaSummary(
      title: 'Original Sin (DJ)',
      description: 'British drum and bass producer and DJ',
      extract:
          'Original Sin is a British drum and bass producer whose debut '
          'album came out in 2009.',
    );
    expect(artist.isAboutANonArtist, isFalse);
    expect(artist.isAboutAnArtist, isTrue);
  });

  test(
    'a subject search answers nothing when no page is the name itself',
    () async {
      final wikipedia = WikipediaService(
        dio: mockDio(
          (_) async => (
            200,
            jsonEncode({
              'query': {
                'search': [
                  {'title': '1991 in film'},
                  {'title': '1991 in music'},
                ],
              },
            }),
          ),
        ),
      );

      expect(
        await wikipedia.searchTitle(
          '1991 musician',
          mustMention: '1991',
          exactTitle: true,
        ),
        isNull,
      );
      // The same hits still answer a loose search, which is what the album
      // walk relies on.
      expect(
        await wikipedia.searchTitle('1991 musician', mustMention: '1991'),
        '1991 in film',
      );
    },
  );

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
