// The lyrics parsers, checked against payloads captured from the real
// providers: Better Lyrics' TTML, LyricsPlus' JSON, KuGou's KRC (including
// its binary envelope) and LRCLIB's word-sync `lyricsfile`.

import 'dart:convert';
import 'dart:io' show ZLibEncoder;

import 'package:flutter_test/flutter_test.dart';
import 'package:nixietube/core/innertube/lyrics.dart';
import 'package:nixietube/core/models/models.dart';

/// A TTML body as Better Lyrics serves it, trimmed of the parts the parser
/// should ignore (`head`, agents, translations).
const _ttml =
    '<?xml version="1.0" encoding="UTF-8"?>'
    '<tt xmlns="http://www.w3.org/ns/ttml" '
    'xmlns:itunes="http://music.apple.com/lyric-ttml-internal" '
    'xmlns:ttm="http://www.w3.org/ns/ttml#metadata" itunes:timing="Word" '
    'xml:lang="en"><head><metadata><ttm:agent type="person" xml:id="v1"/>'
    '</metadata></head><body dur="2:33.181">'
    '<div begin="0.000" end="44.140" itunes:songPart="Intro">'
    '<p begin="18.130" end="21.800" itunes:key="L1" ttm:agent="v1">'
    '<span begin="18.130" end="18.368">On </span>'
    '<span begin="18.368" end="18.547">the </span>'
    '<span begin="18.547" end="19.102">highway &amp; </span></p>'
    '<p begin="0.000" end="2.710"><span begin="0.000" end="0.451">I </span>'
    '<span begin="0.451" end="1.000">love</span></p>'
    '<p begin="44.500" end="48.000">Untimed row</p>'
    '</div></body></tt>';

/// What `_ttml` says, as the parser has to read it: the first row's first
/// word and its own end, the second row's stamp, and the span-less row that
/// carries nothing but a start.
const _ttmlFirstWordEndMs = 451;
const _ttmlFirstRowEndMs = 2710;
const _ttmlSecondRowMs = 18130;
const _ttmlUntimedRowMs = 44500;

/// `[686,208]`: a KuGou row at 686 ms lasting 208 ms, cut into 4 syllables
/// whose second one starts 49 ms in — 735 ms.
const _krcFirstRowMs = 686;
const _krcWordCount = 4;
const _krcSecondWordMs = 735;
const _krcFirstRowEndMs = 894;

/// `[3400,9420]<0,260,0>got<260,0,0> <690,1190,0>a`: the second word runs
/// from 3400+260 to 3400+690, and the last one ends 1880 ms into the row.
const _krcSecondWordStartMs = 3660;
const _krcSecondWordEndMs = 4090;
const _krcLastWordEndMs = 5280;

/// Two LyricsPlus rows, each ending where its stamp and duration add up:
/// 351+1039 and 3323+4271.
const _plusFirstRowEndMs = 1390;
const _plusSecondRowEndMs = 7594;

/// LRCLIB's `lyricsfile`: the first row's `end_ms`, and the chorus the
/// out-of-order document puts at 30 s.
const _fileFirstRowEndMs = 2710;
const _chorusAtMs = 30000;

/// The enhanced LRC row: its own stamp, and where its first word ends.
const _enhancedLineMs = 12340;
const _enhancedFirstWordEndMs = 12600;

/// The rows the singer fixtures hand a voice: 8 verses, hooks from 900 ms
/// on, and 5 rows each for the evenly split pair, whose second voice comes
/// in at 600 ms.
const _verseRowCount = 8;
const _hookRowsAtMs = 900;
const _splitVoiceRowCount = 5;
const _splitSecondVoiceMs = 600;

/// Untimed rows: enough of them that an unstable sort would show.
const _untimedRowCount = 40;

void main() {
  group('parseTtml', () {
    final lines = parseTtml(_ttml);

    test('reads rows in time order with their syllables', () {
      expect(lines.length, 3);
      expect(lines[0].timeMs, 0);
      expect(lines[0].text, 'I love');
      expect(lines[0].words.map((w) => w.text), ['I ', 'love']);
      expect(lines[0].words.first.startMs, 0);
      expect(lines[0].words.first.endMs, _ttmlFirstWordEndMs);
      expect(lines[0].endMs, _ttmlFirstRowEndMs);
    });

    test('keeps word starts as the provider stamped them', () {
      final row = lines[1];
      expect(row.timeMs, _ttmlSecondRowMs);
      expect(row.words.map((w) => w.startMs), [18130, 18368, 18547]);
      expect(row.words.map((w) => w.endMs), [18368, 18547, 19102]);
    });

    test('decodes entities and leaves span-less rows line-synced', () {
      expect(lines[1].text, 'On the highway & ');
      expect(lines[2].timeMs, _ttmlUntimedRowMs);
      expect(lines[2].text, 'Untimed row');
      expect(lines[2].wordTimed, isFalse);
    });

    test('clock values parse as seconds, m:ss and h:mm:ss', () {
      final ms = parseTtml(
        '<tt><body><div>'
        '<p begin="12.345"><span begin="12.345" end="13.000">a</span></p>'
        '<p begin="1:02.345"><span begin="1:02.345">b</span></p>'
        '<p begin="01:02:03.456"><span begin="01:02:03.456">c</span></p>'
        '</div></body></tt>',
      );
      expect(ms.map((l) => l.timeMs), [12345, 62345, 3723456]);
    });

    test('keeps lead words before interleaved x-bg spans', () {
      final lines = parseTtml(
        '<tt><body><div>'
        '<p begin="00:01.000" end="00:04.000">'
        '<span begin="00:01.000" end="00:01.500">Bring</span> '
        '<span ttm:role="x-bg">(<span begin="00:01.200" end="00:01.400">'
        'Bring</span> <span begin="00:01.600" end="00:02.000">me</span>)'
        '</span> '
        '<span begin="00:01.500" end="00:02.000">me</span> '
        '<span begin="00:02.000" end="00:02.500">to</span> '
        '<span begin="00:02.500" end="00:03.000">life</span>'
        '</p></div></body></tt>',
      );
      expect(lines.single.text.trim(), 'Bring me to life (Bring me)');
    });
  });

  group('decodeKrcContent', () {
    // The envelope KuGou serves: base64 of "krc1", the compressed body
    // XORed with the 16-byte key, zlib.
    String envelope(String text) {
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

    test('unpacks the envelope and parses the row grammar', () {
      const text =
          '[686,208]<0,49,0>曲：<49,49,0>周<49,49,0>杰<147,61,0>伦\n'
          '[894,1854]<0,170,0>为<171,163,0>你<334,122,0>翘<457,278,0>课\n';
      final lines = decodeKrcContent(envelope(text));
      expect(lines.length, 2);
      expect(lines[0].timeMs, _krcFirstRowMs);
      expect(lines[0].text, '曲：周杰伦');
      expect(lines[0].words.length, _krcWordCount);
      expect(lines[0].words[1].startMs, _krcSecondWordMs);
      expect(lines[0].endMs, _krcFirstRowEndMs);
      expect(lines[1].text, '为你翘课');
    });

    test('a body that is not KRC is a miss, not a throw', () {
      expect(decodeKrcContent('not base64 at all'), isEmpty);
      expect(decodeKrcContent(base64Encode(utf8.encode('plain'))), isEmpty);
    });
  });

  group('parseKrc', () {
    test('derives real ends from the next segment when dur is 0', () {
      final lines = parseKrc('[3400,9420]<0,260,0>got<260,0,0> <690,1190,0>a');
      expect(lines.single.text, 'got a');
      expect(lines.single.words[1].startMs, _krcSecondWordStartMs);
      expect(lines.single.words[1].endMs, _krcSecondWordEndMs);
      expect(lines.single.words.last.endMs, _krcLastWordEndMs);
    });

    test('skips metadata rows and keeps lines in time order', () {
      final lines = parseKrc(
        '[id:\$00000000]\n[ti:A song]\n'
        '[2000,1000]<0,500,0>second\n'
        '[1000,500]<0,500,0>first\n',
      );
      expect(lines.map((l) => l.text), ['first', 'second']);
    });
  });

  group('parseLyricsPlusJson', () {
    test('maps word-timed rows and their syllables', () {
      final json = jsonDecode(
        '{"type":"Word","lyrics":['
        '{"time":351,"duration":1039,"text":"I love",'
        '"syllabus":[{"time":351,"duration":397,"text":"I "},'
        '{"time":748,"duration":642,"text":"love"}]},'
        '{"time":3323,"duration":4271,"text":"no tokens"}]}',
      );
      final lines = parseLyricsPlusJson(json);
      expect(lines.length, 2);
      expect(lines[0].text, 'I love');
      expect(lines[0].endMs, _plusFirstRowEndMs);
      expect(lines[0].words.map((w) => w.startMs), [351, 748]);
      expect(lines[0].words.map((w) => w.endMs), [748, 1390]);
      expect(lines[1].text, 'no tokens');
      expect(lines[1].wordTimed, isFalse);
      expect(lines[1].endMs, _plusSecondRowEndMs);
    });

    test('keeps lead words before interleaved background vocals', () {
      final json = jsonDecode(
        '{"type":"Word","lyrics":[{"time":1000,"duration":3000,"text":"",'
        '"syllabus":['
        '{"time":1000,"duration":500,"text":"Bring ","isBackground":false},'
        '{"time":1200,"duration":400,"text":"(Bring ","isBackground":true},'
        '{"time":1500,"duration":500,"text":"me ","isBackground":false},'
        '{"time":1600,"duration":400,"text":"me)","isBackground":true},'
        '{"time":2000,"duration":500,"text":"to ","isBackground":false},'
        '{"time":2500,"duration":500,"text":"life","isBackground":false}]}]}',
      );
      final lines = parseLyricsPlusJson(json);
      expect(lines.length, 1);
      expect(lines[0].text, 'Bring me to life (Bring me)');
      expect(lines[0].words.map((w) => w.startMs), [
        1000,
        1500,
        2000,
        2500,
        1200,
        1600,
      ]);
    });

    test('an error payload yields nothing', () {
      expect(parseLyricsPlusJson(jsonDecode('{"error":"nope"}')), isEmpty);
      expect(parseLyricsPlusJson(null), isEmpty);
    });
  });

  group('parseLyricsFile', () {
    // LRCLIB's word-sync document, as `GET /api/get` returns it.
    const file =
        "version: '1.0'\n"
        'metadata:\n'
        '  title: E85\n'
        '  artist: Don Toliver\n'
        '  duration_ms: 154000\n'
        'lines:\n'
        '- text: (I love, I lo-)\n'
        '  start_ms: 0\n'
        '  end_ms: 2710\n'
        '  words:\n'
        "  - text: '(I '\n"
        '    start_ms: 0\n'
        "  - text: 'love, '\n"
        '    start_ms: 423\n'
        "  - text: 'I ''quoted'' '\n"
        '    start_ms: 1787\n'
        '- text: plain row\n'
        '  start_ms: 2710\n'
        '  end_ms: 9970\n';

    test('reads lines, words and their escaping', () {
      final lines = parseLyricsFile(file);
      expect(lines.length, 2);
      expect(lines[0].timeMs, 0);
      expect(lines[0].text, "(I love, I 'quoted' ");
      expect(lines[0].words.map((w) => w.text), [
        '(I ',
        'love, ',
        "I 'quoted' ",
      ]);
      expect(lines[0].words.map((w) => w.startMs), [0, 423, 1787]);
      expect(lines[0].words.last.endMs, _fileFirstRowEndMs);
      expect(lines[0].endMs, _fileFirstRowEndMs);
      expect(lines[1].text, 'plain row');
      expect(lines[1].wordTimed, isFalse);
    });

    test('a document without lines yields nothing', () {
      expect(parseLyricsFile("version: '1.0'\nlines:\n"), isEmpty);
    });
  });

  group('parseLrc', () {
    test('plain rows keep their line stamps', () {
      final lines = parseLrc('[00:00.03] (I love)\n[00:02.70]second\n');
      expect(lines.map((l) => l.timeMs), [30, 2700]);
      expect(lines.first.text, '(I love)');
      expect(lines.first.wordTimed, isFalse);
    });

    test('enhanced rows carry their word stamps', () {
      final lines = parseLrc(
        '[00:12.34]<00:12.34>On <00:12.60>the <00:13.00>highway',
      );
      final line = lines.single;
      expect(line.timeMs, _enhancedLineMs);
      expect(line.words.map((w) => w.text), ['On ', 'the ', 'highway']);
      expect(line.words.map((w) => w.startMs), [12340, 12600, 13000]);
      expect(line.words.first.endMs, _enhancedFirstWordEndMs);
      expect(line.text, 'On the highway');
    });

    test('a repeated row becomes one entry per stamp', () {
      final lines = parseLrc('[00:12.00][00:45.00]chorus');
      expect(lines.map((l) => l.timeMs), [12000, 45000]);
      expect(lines.map((l) => l.text), ['chorus', 'chorus']);
    });

    test('blank rows are skipped', () {
      expect(parseLrc('[00:10.00]\n   \n'), isEmpty);
    });
  });

  group('credits', () {
    /// The rows from a KuGou submission, as they arrive.
    List<LyricLine> kuGouRows() => [
      const LyricLine(timeMs: 0, text: 'Lyrics by : Vivian Graves'),
      const LyricLine(timeMs: 400, text: 'Composed by : Vivian Graves'),
      const LyricLine(timeMs: 900, text: "It's the thrill of the chase"),
      const LyricLine(timeMs: 2000, text: "It's the look on their face"),
    ];

    test('leading credit rows are dropped, the sung lines kept', () {
      final lines = withoutLeadingCredits(
        kuGouRows(),
        artist: 'Vivian Graves',
        title: 'Thrill',
      );
      expect(lines.map((l) => l.text), [
        "It's the thrill of the chase",
        "It's the look on their face",
      ]);
    });

    test('the CJK forms KuGou and QQ write are credits too', () {
      for (final text in ['作词：周杰伦', '作曲: 周杰伦', '編曲 林邁可', '词：周杰伦', '작사: 아이유']) {
        expect(isLyricCredit(text), isTrue, reason: text);
      }
    });

    test('a sung line that opens with the same word survives', () {
      for (final text in [
        "Words can't describe what I feel",
        'Music is my only friend',
        'Lyrics of my life',
        "It's the thrill of the chase",
      ]) {
        expect(isLyricCredit(text), isFalse, reason: text);
      }
    });

    test('a credit row further down the song is left alone', () {
      final lines = withoutLeadingCredits(
        [
          const LyricLine(timeMs: 0, text: 'First line'),
          const LyricLine(timeMs: 1000, text: 'Composed by : Someone'),
        ],
        artist: 'A',
        title: 'T',
      );
      expect(lines.length, 2);
    });

    test('the KuGou title row still goes with them', () {
      final lines = withoutLeadingCredits(
        [
          const LyricLine(timeMs: 0, text: 'Blank Space - Taylor Swift'),
          const LyricLine(timeMs: 100, text: 'Lyrics by : Taylor Swift'),
          const LyricLine(timeMs: 2000, text: 'Nice to meet you'),
        ],
        artist: 'Taylor Swift',
        title: 'Blank Space',
      );
      expect(lines.single.text, 'Nice to meet you');
    });
  });

  group('who sings what', () {
    test('TTML agents tag their lines and carry their names', () {
      final lines = parseTtml(
        '<tt xmlns:ttm="http://www.w3.org/ns/ttml#metadata"><head><metadata>'
        '<ttm:agent xml:id="v1" type="person">'
        '<ttm:name type="full">Eminem</ttm:name></ttm:agent>'
        '<ttm:agent xml:id="v2" type="person">'
        '<ttm:name type="full"> Juice WRLD </ttm:name></ttm:agent>'
        '</metadata></head><body><div>'
        '<p begin="1.000" end="2.000" ttm:agent="v1">'
        '<span begin="1.000" end="2.000">Verse</span></p>'
        '<p begin="2.000" end="3.000" ttm:agent="v2">'
        '<span begin="2.000" end="3.000">Hook</span></p>'
        '</div></body></tt>',
      );
      expect(lines.map((l) => l.singer), ['v1', 'v2']);
      expect(lines.map((l) => l.singerName), ['Eminem', 'Juice WRLD']);
    });

    test('an agent with no name stays unattributed', () {
      final lines = parseTtml(
        '<tt><head><metadata><ttm:agent xml:id="v1"/></metadata></head><body>'
        '<div><p begin="1.000" ttm:agent="v1">'
        '<span begin="1.000">Alone</span></p></div></body></tt>',
      );
      expect(lines.single.singer, 'v1');
      expect(lines.single.singerName, isNull);
    });

    test('an escaped ampersand in an agent name is decoded', () {
      final lines = parseTtml(
        '<tt xmlns:ttm="http://www.w3.org/ns/ttml#metadata"><head><metadata>'
        '<ttm:agent xml:id="v1" type="person">'
        '<ttm:name type="full">Derek &amp; The Dominos</ttm:name>'
        '</ttm:agent></metadata></head><body><div>'
        '<p begin="1.000" ttm:agent="v1">'
        '<span begin="1.000">Layla</span></p></div></body></tt>',
      );
      // The name is XML text: the entity is an ampersand, not five
      // characters to show.
      expect(lines.single.singerName, 'Derek & The Dominos');
    });

    test('LyricsPlus rows carry their singer and its agent name', () {
      final lines = parseLyricsPlusJson(
        jsonDecode(
          '{"type":"Word","metadata":{"agents":{'
          '"v1":{"type":"person","name":"Eminem"},'
          '"v2":{"type":"person","name":""}}},'
          '"lyrics":['
          '{"time":0,"duration":10,"text":"a","element":{"singer":"v1"},'
          '"syllabus":[{"time":0,"duration":10,"text":"a"}]},'
          '{"time":20,"duration":10,"text":"b","element":{"singer":"v2"},'
          '"syllabus":[{"time":20,"duration":10,"text":"b"}]}]}',
        ),
      );
      expect(lines.map((l) => l.singer), ['v1', 'v2']);
      expect(lines.map((l) => l.singerName), ['Eminem', null]);
    });

    test('a guest named only in the title gets the voice that sings least', () {
      // Godzilla: two voices, the credits list Eminem alone, the title names
      // Juice WRLD, and he sings the shorter part.
      final lines = withSingerNames(
        [
          for (var i = 0; i < _verseRowCount; i++)
            LyricLine(timeMs: i * 100, text: 'verse $i', singer: 'v1'),
          for (var i = 0; i < 2; i++)
            LyricLine(
              timeMs: _hookRowsAtMs + i * 100,
              text: 'hook $i',
              singer: 'v2',
            ),
        ],
        artists: ['Eminem'],
        title: 'Godzilla (feat. Juice WRLD)',
      );
      expect(lines.map((l) => l.singerName).toSet(), {'Eminem', 'Juice WRLD'});
      expect(lines.first.singerName, 'Eminem');
      expect(lines.last.singerName, 'Juice WRLD');
    });

    test('a title that merely spells ft invents no guest', () {
      // "ft" inside "left" used to be read as a feature credit, and the rest
      // of the sentence came back as the guest's name.
      final lines = withSingerNames(
        [
          for (var i = 0; i < _verseRowCount; i++)
            LyricLine(timeMs: i * 100, text: 'verse $i', singer: 'v1'),
          for (var i = 0; i < 2; i++)
            LyricLine(
              timeMs: _hookRowsAtMs + i * 100,
              text: 'hook $i',
              singer: 'v2',
            ),
        ],
        artists: ['Eminem'],
        title: 'You left me hanging',
      );
      expect(lines.every((l) => l.singerName == null), isTrue);
    });

    test('an evenly split pair is left unattributed', () {
      // Guessing the guest from a 50/50 split would mislabel half a song.
      final lines = withSingerNames(
        [
          for (var i = 0; i < _splitVoiceRowCount; i++)
            LyricLine(timeMs: i * 100, text: 'a$i', singer: 'v1'),
          for (var i = 0; i < _splitVoiceRowCount; i++)
            LyricLine(
              timeMs: _splitSecondVoiceMs + i * 100,
              text: 'b$i',
              singer: 'v2',
            ),
        ],
        artists: ['Eminem'],
        title: 'Song (feat. Guest)',
      );
      expect(lines.every((l) => l.singerName == null), isTrue);
    });

    test('a title naming two guests leaves the voices unnamed', () {
      final lines = withSingerNames(
        [
          for (var i = 0; i < _verseRowCount; i++)
            LyricLine(timeMs: i * 100, text: 'a$i', singer: 'v1'),
          for (var i = 0; i < 2; i++)
            LyricLine(timeMs: _hookRowsAtMs, text: 'b$i', singer: 'v2'),
        ],
        artists: ['Lead'],
        title: 'Song (feat. First & Second)',
      );
      expect(lines.every((l) => l.singerName == null), isTrue);
    });

    test('credits name the voices when the provider did not', () {
      List<LyricLine> rows() => [
        const LyricLine(timeMs: 0, text: 'verse', singer: 'v1'),
        const LyricLine(timeMs: 10, text: 'hook', singer: 'v2'),
        const LyricLine(timeMs: 20, text: 'verse again', singer: 'v1'),
      ];
      final named = withSingerNames(rows(), artists: ['Eminem', 'Juice WRLD']);
      expect(named.map((l) => l.singerName), [
        'Eminem',
        'Juice WRLD',
        'Eminem',
      ]);

      // A provider that already named them keeps its own answer.
      final kept = withSingerNames(
        [
          const LyricLine(
            timeMs: 0,
            text: 'x',
            singer: 'v1',
            singerName: 'Someone Else',
          ),
        ],
        artists: ['Eminem'],
      );
      expect(kept.single.singerName, 'Someone Else');

      // Counts that do not line up stay unattributed: a wrong name is
      // worse than none.
      final mismatched = withSingerNames(
        rows(),
        artists: ['Eminem', 'Juice WRLD', 'X'],
      );
      expect(mismatched.map((l) => l.singerName), [null, null, null]);
    });
  });

  test('every parser derives text from its words', () {
    final all = <LyricLine>[
      ...parseTtml(_ttml),
      ...parseLyricsPlusJson(
        jsonDecode(
          '{"lyrics":[{"time":1,"duration":2,"text":"I love",'
          '"syllabus":[{"time":1,"duration":1,"text":"I "},'
          '{"time":2,"duration":1,"text":"love"}]}]}',
        ),
      ),
      ...parseKrc('[1000,500]<0,250,0>ab<250,250,0>cd'),
      ...parseLrc('[00:01.00]<00:01.00>ab <00:01.50>cd'),
    ];
    for (final line in all.where((l) => l.wordTimed)) {
      expect(
        line.words.map((w) => w.text).join(),
        line.text,
        reason: 'the karaoke row must measure like the plain one',
      );
    }
  });
  test('plain lyrics keep the order they were written in', () {
    // Every row is untimed, so a comparison that sorts on the stamp alone
    // has nothing to go on — and Dart's sort is not stable, so the last
    // verse could come out first. Forty rows is past the size where that is
    // guaranteed to bite.
    final lines = [
      for (var i = 0; i < _untimedRowCount; i++)
        LyricLine(timeMs: -1, text: 'verse $i'),
    ];
    expect(inSongOrder(lines).map((l) => l.text), lines.map((l) => l.text));
  });

  test('a row the provider never stamped waits at the end', () {
    final lines = [
      const LyricLine(timeMs: -1, text: 'credit'),
      const LyricLine(timeMs: 2000, text: 'second'),
      const LyricLine(timeMs: 1000, text: 'first'),
    ];

    expect(inSongOrder(lines).map((l) => l.text), [
      'first',
      'second',
      'credit',
    ]);
  });

  test('rows out of order are put in song order, and sealed against it', () {
    // LRCLIB's `lyricsfile` is written in the file's own order: a chorus
    // listed first used to render first, and sealing read the row above as
    // its end, so a line could stop before it started.
    final lines = parseLyricsFile(
      'lines:\n'
      '- text: chorus\n  start_ms: 30000\n'
      '- text: verse\n  start_ms: 1000\n',
    );

    expect(lines.map((l) => l.text), ['verse', 'chorus']);
    // The verse now ends where the chorus starts; the last row stays open.
    expect(lines.first.endMs, _chorusAtMs);
    expect(lines.last.endMs, -1);
  });

  test(
    'overlapping word timestamps inside a line keep their reading order',
    () {
      // A karaoke row lights each word by its own timestamp, so words with
      // overlapping timings (such as bracketed backing vocals at the end of
      // a line) must keep their reading order instead of being sorted by time.
      final lines = inSongOrder([
        const LyricLine(
          timeMs: 1000,
          text: 'Bring me to life (Bring me)',
          words: [
            LyricWord(startMs: 1000, endMs: 1500, text: 'Bring '),
            LyricWord(startMs: 1500, endMs: 2000, text: 'me '),
            LyricWord(startMs: 2000, endMs: 2500, text: 'to '),
            LyricWord(startMs: 2500, endMs: 3000, text: 'life '),
            LyricWord(startMs: 1200, endMs: 1600, text: '(Bring '),
            LyricWord(startMs: 1600, endMs: 2000, text: 'me)'),
          ],
          endMs: 3000,
        ),
      ]);

      expect(lines.single.words.map((w) => w.startMs), [
        1000,
        1500,
        2000,
        2500,
        1200,
        1600,
      ]);
      expect(
        lines.single.words.map((w) => w.text).join(),
        'Bring me to life (Bring me)',
      );
    },
  );
  test('a LyricsPlus answer that declares no timing stays untimed', () {
    // The real shape of an untimed LyricsPlus record (`type: "None"`): a
    // full list of rows, every one stamped at 0. Read literally, that is
    // thirty lines starting at once — the view highlights the last and
    // never moves again while the song plays on.
    final lines = parseLyricsPlusJson({
      'type': 'None',
      'metadata': {'source': 'Apple', 'agents': <String, dynamic>{}},
      'lyrics': [
        for (final text in ['Welcome to the news', 'Bosh!', 'Blaow'])
          {'time': 0, 'duration': 0, 'text': text, 'syllabus': <dynamic>[]},
      ],
    });

    expect(lines.map((l) => l.text), ['Welcome to the news', 'Bosh!', 'Blaow']);
    expect(lines.every((l) => l.timeMs == -1), isTrue);
    expect(lyricTimingOf(lines), LyricTiming.plain);
    expect(lyricsCarryTiming(lines), isFalse);
  });

  test('a payload that claims timing but stamps one value is text', () {
    // The declaration can lie; the stamps are the evidence.
    final lines = parseLyricsPlusJson({
      'type': 'Line',
      'lyrics': [
        for (final text in ['one', 'two'])
          {'time': 0, 'duration': 0, 'text': text},
      ],
    });

    expect(lines.every((l) => l.timeMs == -1), isTrue);
    expect(lyricsCarryTiming(lines), isFalse);
  });
}
