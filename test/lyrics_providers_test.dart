// The word-sync providers, over a scripted Dio: request shapes, format
// handling, and the misses that must stay quiet instead of throwing.

import 'dart:convert';
import 'dart:io' show ZLibEncoder;

import 'package:flutter_test/flutter_test.dart';
import 'package:nixietube/core/innertube/lyrics.dart';
import 'package:nixietube/core/models/models.dart';

import 'mock_dio.dart';

// Fixture track lengths: every provider is queried with the playing track's
// duration, and each test's track has its own.

/// Don Toliver's "E85".
const _e85DurationSec = 154;

/// Eminem's "Godzilla".
const _godzillaDurationSec = 214;

/// Taylor Swift's "Blank Space".
const _blankSpaceDurationSec = 231;

/// The plain fixture album track.
const _albumTrackDurationSec = 200;

/// "Original Nuttah 25", the long title the search has to survive.
const _nuttahDurationSec = 200;

/// Where the KuGou fixture's last word ends, in milliseconds.
const _kugouWordEndMs = 3000;

/// KuGou's envelope: base64 of "krc1", the zlib body XORed with the
/// 16-byte key.
String krcEnvelope(String text) {
  const key = [
    64,
    71,
    97,
    119,
    94,
    50,
    116,
    71,
    81,
    54,
    49,
    45,
    206,
    210,
    110,
    105,
  ];
  final packed = ZLibEncoder().convert(utf8.encode(text));
  final bytes = <int>[0x6b, 0x72, 0x63, 0x31];
  for (var i = 0; i < packed.length; i++) {
    bytes.add(packed[i] ^ key[i % key.length]);
  }

  return base64Encode(bytes);
}

const _ttml =
    '<tt xmlns:itunes="http://music.apple.com/lyric-ttml-internal">'
    '<body><div><p begin="1.000" end="2.000">'
    '<span begin="1.000" end="1.400">On </span>'
    '<span begin="1.400" end="2.000">the</span></p></div></body></tt>';

void main() {
  group('lyricTimingOf', () {
    test('ranks word timing over line timing over plain text', () {
      expect(
        lyricTimingOf([const LyricLine(timeMs: 0, text: 'x')]),
        LyricTiming.line,
      );
      expect(
        lyricTimingOf([const LyricLine(timeMs: -1, text: 'x')]),
        LyricTiming.plain,
      );
      expect(
        lyricTimingOf([
          const LyricLine(timeMs: 0, text: 'sung'),
          const LyricLine(
            timeMs: 500,
            text: 'worded',
            words: [LyricWord(startMs: 500, endMs: 900, text: 'worded')],
          ),
        ]),
        LyricTiming.word,
        reason: 'one word-timed row is enough to sing along',
      );
      expect(lyricTimingOf(const []), LyricTiming.plain);
    });
  });

  group('fetchBetterLyrics', () {
    test('asks with the track metadata and parses the TTML', () async {
      late Uri asked;
      final dio = mockDio((options) async {
        asked = options.uri;

        return (200, jsonEncode({'ttml': _ttml}));
      });

      final lines = await fetchBetterLyrics(
        'Don Toliver',
        'E85',
        'OCTANE',
        _e85DurationSec,
        dio: dio,
      );

      expect(asked.host, 'lyrics-api.boidu.dev');
      expect(asked.path, '/getLyrics');
      expect(asked.queryParameters, {
        'song': 'E85',
        'artist': 'Don Toliver',
        'album': 'OCTANE',
        'duration': '154',
      });
      expect(lines.single.text, 'On the');
      expect(lines.single.words.length, 2);
      expect(lines.single.timeMs, 1000);
    });

    test('an uncached track (401, no key) is a miss', () async {
      final dio = mockDio((options) async => (401, '{"error":"key"}'));
      expect(await fetchBetterLyrics('a', 'b', '', 0, dio: dio), isEmpty);
    });
  });

  group('fetchLyricsPlus', () {
    const payload =
        '{"type":"Word","lyrics":[{"time":351,"duration":1039,'
        '"text":"I love","syllabus":[{"time":351,"duration":397,"text":"I "},'
        '{"time":748,"duration":642,"text":"love"}]}]}';

    test('falls through to the mirror when the primary fails', () async {
      final hosts = <String>[];
      final dio = mockDio((options) async {
        hosts.add(options.uri.host);
        if (options.uri.host == 'lyricsplus.prjktla.my.id') {
          return (503, 'down');
        }

        return (200, payload);
      });

      final lines = await fetchLyricsPlus('a', 'b', '', 0, dio: dio);

      expect(hosts, ['lyricsplus.prjktla.my.id', 'lyricsplus.binimum.org']);
      expect(lines.single.text, 'I love');
      expect(lines.single.words.map((w) => w.startMs), [351, 748]);
    });

    test(
      'asks again with the singing sources when a duet names nobody',
      () async {
        const anonymous =
            '{"type":"Word","metadata":{"source":"Deezer"},"lyrics":['
            '{"time":0,"duration":10,"text":"a",'
            '"syllabus":[{"time":0,"duration":10,"text":"a"}]}]}';
        const sung =
            '{"type":"Word","metadata":{"agents":{"v1":{"name":""},'
            '"v2":{"name":""}}},"lyrics":['
            '{"time":0,"duration":10,"text":"a","element":{"singer":"v1"},'
            '"syllabus":[{"time":0,"duration":10,"text":"a"}]},'
            '{"time":20,"duration":10,"text":"b","element":{"singer":"v2"},'
            '"syllabus":[{"time":20,"duration":10,"text":"b"}]}]}';
        final sources = <String?>[];
        final dio = mockDio((options) async {
          final source = options.uri.queryParameters['source'];
          sources.add(source);

          return (200, source == null ? anonymous : sung);
        });

        final lines = await fetchLyricsPlus(
          'Eminem, Juice WRLD',
          'Godzilla',
          '',
          _godzillaDurationSec,
          dio: dio,
        );

        expect(sources, [null, 'apple,qq']);
        expect(lines.map((l) => l.singer), ['v1', 'v2']);
      },
    );

    test('a feature named only in the title still earns it', () async {
      final sources = <String?>[];
      final dio = mockDio((options) async {
        sources.add(options.uri.queryParameters['source']);

        return (200, '{"type":"Line","lyrics":[{"time":0,"text":"a"}]}');
      });

      await fetchLyricsPlus(
        'Eminem',
        'Godzilla (feat. Juice WRLD)',
        '',
        _godzillaDurationSec,
        dio: dio,
      );

      expect(sources, [null, 'apple,qq']);
    });

    test('a single artist never pays for the second request', () async {
      var calls = 0;
      final dio = mockDio((options) async {
        calls++;

        return (200, '{"type":"Line","lyrics":[{"time":0,"text":"a"}]}');
      });

      await fetchLyricsPlus(
        'Eminem',
        'Godzilla',
        '',
        _godzillaDurationSec,
        dio: dio,
      );

      expect(calls, 1);
    });

    test('a 200 without lyrics is a miss', () async {
      final dio = mockDio((options) async => (200, '{"type":"None"}'));
      expect(await fetchLyricsPlus('a', 'b', '', 0, dio: dio), isEmpty);
    });
  });

  group('fetchKugouLyrics', () {
    test('searches artist-first and decodes the KRC body', () async {
      final urls = <String>[];
      final dio = mockDio((options) async {
        urls.add(options.uri.path);
        if (options.uri.path == '/search') {
          expect(
            options.uri.queryParameters['keyword'],
            'Taylor Swift - Blank Space',
          );

          return (
            200,
            jsonEncode({
              'candidates': [
                // KuGou sends the id as a string.
                {'id': '42', 'accesskey': 'k', 'duration': 231000},
              ],
            }),
          );
        }

        return (
          200,
          jsonEncode({
            'content': krcEnvelope(
              '[1000,2000]<0,900,0>Blank<900,1100,0>Space',
            ),
          }),
        );
      });

      final lines = await fetchKugouLyrics(
        'Taylor Swift',
        'Blank Space',
        _blankSpaceDurationSec,
        dio: dio,
      );

      expect(urls, ['/search', '/download']);
      expect(lines.single.text, 'BlankSpace');
      expect(lines.single.words.length, 2);
      expect(lines.single.words.first.startMs, 1000);
      expect(lines.single.words.last.endMs, _kugouWordEndMs);
    });

    test('drops the title row KuGou writes into the body', () async {
      final dio = mockDio((options) async {
        if (options.uri.path == '/search') {
          return (
            200,
            jsonEncode({
              'candidates': [
                {'id': 1, 'accesskey': 'k', 'duration': 231000},
              ],
            }),
          );
        }

        return (
          200,
          jsonEncode({
            'content': krcEnvelope(
              '[0,900]<0,900,0>Blank Space - Taylor Swift\n'
              '[1200,600]<0,600,0>Lyrics by : Taylor Swift\n'
              '[1800,600]<0,600,0>Composed by : Max Martin\n'
              '[2000,1000]<0,1000,0>Nice to meet you',
            ),
          }),
        );
      });

      final lines = await fetchKugouLyrics(
        'Taylor Swift',
        'Blank Space',
        _blankSpaceDurationSec,
        dio: dio,
      );
      expect(lines.map((l) => l.text), ['Nice to meet you']);
    });

    test('no candidates is a miss', () async {
      final dio = mockDio((options) async => (200, '{"candidates":[]}'));
      expect(await fetchKugouLyrics('a', 'b', 0, dio: dio), isEmpty);
    });

    test(
      'a KRC body that will not decode falls back to the LRC body',
      () async {
        final fmts = <String>[];
        final dio = mockDio((options) async {
          if (options.uri.path == '/search') {
            return (
              200,
              jsonEncode({
                'candidates': [
                  {'id': 1, 'accesskey': 'k', 'duration': 100000},
                ],
              }),
            );
          }
          final fmt = options.uri.queryParameters['fmt'];
          if (fmt == null) fail('no fmt parameter on the request');
          fmts.add(fmt);
          if (fmt == 'krc') return (200, jsonEncode({'content': 'garbage'}));

          return (
            200,
            jsonEncode({
              'content': base64Encode(utf8.encode('[00:02.00]line')),
            }),
          );
        });

        final lines = await fetchKugouLyrics('a', 'b', 100, dio: dio);
        expect(fmts, ['krc', 'lrc']);
        expect(lines.single.text, 'line');
        expect(lines.single.wordTimed, isFalse);
      },
    );
  });

  group('fetchUnisonLyrics', () {
    test('asks by video id and parses whichever format came back', () async {
      late Uri asked;
      final dio = mockDio((options) async {
        asked = options.uri;

        return (
          200,
          jsonEncode({
            'success': true,
            'data': {'format': 'ttml', 'lyrics': _ttml},
          }),
        );
      });

      final lines = await fetchUnisonLyrics('vid1', 'a', 'b', 100, dio: dio);
      expect(asked.queryParameters, {'v': 'vid1'});
      expect(lines.single.words.length, 2);
    });

    test('a not-found answer is a miss', () async {
      final dio = mockDio(
        (options) async =>
            (404, '{"success":false,"error":"Lyrics not found"}'),
      );
      expect(await fetchUnisonLyrics('v', 'a', 'b', 100, dio: dio), isEmpty);
    });
  });

  test('a multi-artist credit earns the second request', () {
    expect(lyricsPlusLooksLikeDuet('Eminem, Juice WRLD'), isTrue);
    expect(lyricsPlusLooksLikeDuet('Eminem & Juice WRLD'), isTrue);
    expect(lyricsPlusLooksLikeDuet('Eminem feat. Juice WRLD'), isTrue);
    expect(lyricsPlusLooksLikeDuet('Eminem'), isFalse);
    // A band with a slash in its name reads as a duet: the cost is one
    // extra request, while guessing "single artist" would cost the
    // attribution on every slash-credited collaboration.
    expect(lyricsPlusLooksLikeDuet('AC/DC'), isTrue);
  });

  test('LRCLIB prefers the word-synced document for a direct hit', () async {
    final entry = jsonEncode({
      'id': 1,
      'trackName': 'One',
      'artistName': 'Uno',
      'albumName': 'Alb',
      'duration': 200.0,
      'hasWordSync': true,
      'syncedLyrics': '[00:10.00]line only',
      'lyricsfile':
          "version: '1.0'\nlines:\n- text: On the road\n  start_ms: 10000\n"
          "  end_ms: 12000\n  words:\n  - text: 'On '\n    start_ms: 10000\n"
          "  - text: 'the '\n    start_ms: 10500\n"
          '  - text: road\n    start_ms: 11000\n',
    });
    final dio = mockDio((options) async => (200, entry));

    final result = await fetchLyricsAndAlbum(
      'Uno',
      'One',
      'Alb',
      _albumTrackDurationSec,
      dio: dio,
    );

    expect(result.ok, isTrue);
    expect(result.lines.single.wordTimed, isTrue);
    expect(result.lines.single.words.length, 3);
    expect(result.lines.single.text, 'On the road');
  });

  test(
    'a line-synced direct hit still searches for a word-synced cut',
    () async {
      final requests = <String>[];
      final direct = jsonEncode({
        'id': 1,
        'trackName': 'One',
        'artistName': 'Uno',
        'duration': 200.0,
        'hasWordSync': false,
        'syncedLyrics': '[00:10.00]line only',
      });
      final search = jsonEncode([
        {
          'id': 2,
          'trackName': 'One',
          'artistName': 'Uno',
          'duration': 200.0,
          'hasWordSync': true,
          'lyricsfile':
              "lines:\n- text: sung\n  start_ms: 500\n  end_ms: 900\n"
              '  words:\n  - text: sung\n    start_ms: 500\n',
        },
      ]);
      final dio = mockDio((options) async {
        requests.add(options.uri.path);

        return options.uri.path == '/api/get' ? (200, direct) : (200, search);
      });

      final result = await fetchLyricsAndAlbum(
        'Uno',
        'One',
        '',
        _albumTrackDurationSec,
        dio: dio,
      );

      expect(requests, ['/api/get', '/api/search']);
      expect(result.lines.single.wordTimed, isTrue);
      expect(result.lines.single.text, 'sung');
    },
  );
  group('versions', () {
    test('a remix title names its version, a plain one names none', () {
      expect(versionWordsOf('Original Nuttah 25 [Chase & Status Remix]'), {
        'remix',
      });
      expect(versionWordsOf('Song - Live at Wembley'), {'live'});
      expect(versionWordsOf('Song (Acoustic)'), {'acoustic'});
      expect(versionWordsOf('Original Nuttah 25'), isEmpty);
      // A re-release keeps the arrangement, so it is the same version.
      expect(versionWordsOf('Song (Deluxe Edition)'), isEmpty);
    });

    test('the ranking says how far apart two versions are', () {
      // Same, named fully, named partly, one silent, unrelated.
      expect(versionRankOf('Song', 'Song'), 3);
      expect(versionRankOf('Song (Remix)', 'Song (Chase & Status Remix)'), 2);
      expect(versionRankOf('Song (Chase & Status Remix)', 'Song (Remix)'), 2);
      expect(versionRankOf('Song [Remix]', 'Song'), 1);
      expect(versionRankOf('Song', 'Song (Live)'), 1);
      expect(versionRankOf('Song (Live)', 'Song (Remix)'), 0);
    });

    test('a remix request takes the remix record, not the original', () async {
      // LRCLIB's direct lookup answers with the original, word-synced; the
      // search knows the remix. The right arrangement wins even though the
      // other answer is the better-timed one.
      final direct = jsonEncode({
        'id': 1,
        'trackName': 'Original Nuttah 25',
        'artistName': 'UK Apache',
        'duration': 200.0,
        'hasWordSync': true,
        'lyricsfile':
            "lines:\n- text: original words\n  start_ms: 1000\n"
            '  end_ms: 2000\n  words:\n  - text: original \n    start_ms: 1000\n',
      });
      final search = jsonEncode([
        {
          'id': 2,
          'trackName': 'Original Nuttah 25 [Chase & Status Remix]',
          'artistName': 'UK Apache',
          'duration': 200.0,
          'hasWordSync': false,
          'syncedLyrics': '[00:01.00]remix words',
        },
      ]);
      final dio = mockDio(
        (options) async =>
            options.uri.path == '/api/get' ? (200, direct) : (200, search),
      );

      final result = await fetchLyricsAndAlbum(
        'UK Apache',
        'Original Nuttah 25 [Chase & Status Remix]',
        '',
        _nuttahDurationSec,
        dio: dio,
      );

      expect(result.lines.single.text, 'remix words');
    });

    test('with only the other version available, its lines are used', () async {
      final direct = jsonEncode({
        'id': 1,
        'trackName': 'Original Nuttah 25',
        'artistName': 'UK Apache',
        'duration': 200.0,
        'hasWordSync': false,
        'syncedLyrics': '[00:01.00]original words',
      });
      final dio = mockDio(
        (options) async => options.uri.path == '/api/get'
            ? (200, direct)
            : (200, jsonEncode(const [])),
      );

      final result = await fetchLyricsAndAlbum(
        'UK Apache',
        'Original Nuttah 25 [Chase & Status Remix]',
        '',
        _nuttahDurationSec,
        dio: dio,
      );

      // Better the other arrangement's words than a blank tab: the dialog
      // says which version they came from.
      expect(result.lines.single.text, 'original words');
    });
  });
}
