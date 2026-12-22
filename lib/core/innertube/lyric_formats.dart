// Lyrics come in five shapes and the Now Playing view wants one: lines,
// optionally carrying the timing of their words so the row can be sung
// word by word. This file holds the parsers — LRC (plain and enhanced),
// TTML (Better Lyrics, Unison, Apple), KuGou's KRC, LyricsPlus' JSON and
// LRCLIB's `lyricsfile` — and nothing that touches the network.
//
// Every parser derives a line's text by concatenating its words: the
// karaoke row then measures exactly like the plain row, so a line never
// re-wraps when it starts lighting up.

import 'dart:convert';
import 'dart:io' show ZLibDecoder;

import 'package:nixietube/core/models/models.dart';

// ---------- LRC ----------

final _lrcRe = RegExp(r'\[(\d+):(\d+)(?:[.:](\d+))?\]');

/// Parses synced `[mm:ss.xx] text` lyric lines, skipping blank rows.
///
/// A line may carry several stamps (`[00:12.00][00:45.00]chorus`), the way
/// LRC files write a repeated line: each one becomes its own entry with the
/// same text. The list comes back in time order, which is what the lyric
/// view's "current line" walk assumes.
///
/// Enhanced LRC puts a stamp before each word (`[00:12.34]<00:12.34>On
/// <00:12.60>the`); those rows also carry their words.
List<LyricLine> parseLrc(String lrc) {
  final out = <LyricLine>[];
  for (final line in lrc.split('\n')) {
    var rest = line.trim();
    final stamps = <int>[];
    // Stamps only ever come as a prefix: stop at the first thing that is
    // not one, leaving the sung text.
    while (true) {
      final m = _lrcRe.matchAsPrefix(rest);
      if (m == null) break;
      final at = _stampMs(m);
      if (at == null) break;
      stamps.add(at);
      rest = rest.substring(m.end);
    }
    final text = rest.trim();
    if (text.isEmpty) continue;
    final words = _lrcWords(rest);
    for (final stamp in stamps) {
      if (words.isEmpty) {
        out.add(LyricLine(timeMs: stamp, text: text));
      } else {
        out.add(
          LyricLine(
            timeMs: stamp,
            text: words.map((w) => w.text).join(),
            words: _absolutize(words, stamp),
          ),
        );
      }
    }
  }

  return _sealEnds(out);
}

/// Milliseconds in a minute: the minutes field of an LRC stamp.
const _msPerMinute = 60000;

int? _stampMs(Match m) {
  final min = int.tryParse(m.group(1) ?? '');
  final sec = int.tryParse(m.group(2) ?? '');
  final fracStr = (m.group(3) ?? '').padRight(3, '0').substring(0, 3);
  final frac = int.tryParse(fracStr) ?? 0;
  if (min == null || sec == null) return null;

  return min * _msPerMinute + sec * 1000 + frac;
}

final _lrcWordRe = RegExp(r'<(\d+):(\d+)(?:[.:](\d+))?>');

/// Splits an enhanced-LRC row into its stamped words. A stamp shorter than
/// the row's own time is relative to the line, longer is absolute.
List<LyricWord> _lrcWords(String rest) {
  final stamps = <int>[];
  final texts = <String>[];
  var i = 0;
  while (i < rest.length) {
    final m = _lrcWordRe.matchAsPrefix(rest, i);
    if (m == null) break;
    final at = _stampMs(m);
    if (at == null) break;
    stamps.add(at);
    final next = _lrcWordRe.firstMatch(rest.substring(m.end));
    final end = next == null ? rest.length : m.end + next.start;
    texts.add(rest.substring(m.end, end));
    i = end;
  }
  if (stamps.isEmpty) return const [];

  return [
    for (var w = 0; w < stamps.length; w++)
      LyricWord(
        startMs: stamps[w],
        endMs: w + 1 < stamps.length ? stamps[w + 1] : -1,
        text: texts[w],
      ),
  ];
}

/// Line-relative word stamps (shorter than the line's own time) become
/// absolute milliseconds.
List<LyricWord> _absolutize(List<LyricWord> words, int lineMs) {
  final absolute = words.first.startMs >= lineMs;
  if (absolute) return words;

  return [
    for (final w in words)
      LyricWord(
        startMs: lineMs + w.startMs,
        endMs: w.endMs < 0 ? -1 : lineMs + w.endMs,
        text: w.text,
      ),
  ];
}

/// [lines] in the order the song says them, with untimed rows last.
///
/// Stable on purpose. `List.sort` is not, and a plain answer has every stamp
/// at -1, so sorting one scrambled its verses: the last chorus could come
/// out first. Untimed rows are kept as a block at the end rather than
/// sorted to the front, where a file that stamps most lines would show its
/// uncompressed ones above the first verse.
List<LyricLine> inSongOrder(List<LyricLine> lines) {
  final timed = <LyricLine>[];
  final untimed = <LyricLine>[];
  for (final line in lines) {
    (line.timeMs < 0 ? untimed : timed).add(line);
  }
  if (untimed.isEmpty) {
    // Already ascending: the rows stay where they are.
    var ordered = true;
    for (var i = 1; i < timed.length; i++) {
      if (timed[i].timeMs < timed[i - 1].timeMs) {
        ordered = false;
        break;
      }
    }
    if (ordered) return lines;
  }
  final indexed = [for (var i = 0; i < timed.length; i++) (i, timed[i])]
    ..sort((a, b) {
      final byTime = a.$2.timeMs.compareTo(b.$2.timeMs);

      return byTime != 0 ? byTime : a.$1.compareTo(b.$1);
    });

  return [for (final entry in indexed) entry.$2, ...untimed];
}

/// [lines] with their stamps dropped when they order nothing.
///
/// A provider can say it is timed and still stamp every row at 0 — LyricsPlus
/// answers an untimed record with a full `lyrics` array whose `time` is 0
/// throughout. Those rows are not early, they are unordered: following them
/// pins the view on the last line for the whole song. Two rows sharing one
/// stamp carry no timing, so they become text.
List<LyricLine> withoutEmptyTiming(List<LyricLine> lines) {
  if (lines.length < 2) return lines;
  final stamps = <int>{};
  var timed = 0;
  for (final line in lines) {
    if (line.timeMs < 0) continue;
    timed++;
    stamps.add(line.timeMs);
  }
  if (timed < 2 || stamps.length > 1) return lines;

  return [
    for (final line in lines)
      LyricLine(
        timeMs: -1,
        text: line.text,
        singer: line.singer,
        singerName: line.singerName,
      ),
  ];
}

/// Closes open-ended words and lines on the next start: providers that only
/// stamp beginnings leave the ends to whoever follows.
///
/// The rows are put in song order first: a line's end is read from the row
/// below it, so sealing an unsorted answer gives a line an end before its
/// own start.
List<LyricLine> _sealEnds(List<LyricLine> lines) {
  final ordered = withoutEmptyTiming(inSongOrder(lines));
  for (var i = 0; i < ordered.length; i++) {
    final line = ordered[i];
    final next = i + 1 < ordered.length ? ordered[i + 1].timeMs : -1;
    final words = [
      for (var w = 0; w < line.words.length; w++)
        LyricWord(
          startMs: line.words[w].startMs,
          endMs: line.words[w].endMs < 0
              ? (w + 1 < line.words.length
                    ? line.words[w + 1].startMs
                    : (line.endMs >= 0 ? line.endMs : next))
              : line.words[w].endMs,
          text: line.words[w].text,
        ),
    ];
    ordered[i] = LyricLine(
      timeMs: line.timeMs,
      text: line.text,
      words: words,
      endMs: line.endMs >= 0 ? line.endMs : next,
      // Sealing only closes timings: whoever sings the line is carried
      // through untouched.
      singer: line.singer,
      singerName: line.singerName,
    );
  }

  return ordered;
}

/// Reorders [tagged] so lead words stay together before any background
/// words (e.g. `isBackground` in LyricsPlus or `ttm:role="x-bg"` in TTML),
/// preventing timestamp-interleaved background vocals from splitting a line.
List<LyricWord> _orderLeadBeforeBackground(
  List<({LyricWord word, bool background})> tagged,
) {
  final lead = <LyricWord>[];
  final bg = <LyricWord>[];
  for (final entry in tagged) {
    (entry.background ? bg : lead).add(entry.word);
  }
  if (lead.isEmpty || bg.isEmpty) {
    return [for (final entry in tagged) entry.word];
  }
  // Ensure a single space separates lead and background when neither side
  // already provides whitespace at the boundary.
  final lastLead = lead.last.text;
  final firstBg = bg.first.text;
  if (!lastLead.endsWith(' ') && !firstBg.startsWith(' ')) {
    bg[0] = LyricWord(
      startMs: bg.first.startMs,
      endMs: bg.first.endMs,
      text: ' $firstBg',
    );
  }

  return [...lead, ...bg];
}

// ---------- TTML ----------

/// Parses Apple-style TTML, which is what Better Lyrics and Unison serve:
/// `<p begin end>` rows whose `<span begin end>` children are the sung
/// syllables. Rows without spans stay line-synced.
List<LyricLine> parseTtml(String xml) {
  final out = <LyricLine>[];
  _TtmlLine? line;
  _TtmlWord? word;
  // Agents live in the head (`<ttm:agent xml:id="v1">` with a
  // `<ttm:name>` child) and each `<p>` names its own with `ttm:agent`.
  final agentNames = <String, String>{};
  String? agentId;
  var inAgentName = false;
  var spanDepth = 0;
  int? bgSpanDepth;

  void flushWord() {
    final w = word;
    word = null;
    final l = line;
    if (w == null || l == null) return;
    w.text = _decodeEntities(w.text);
    if (w.text.isEmpty) return;
    l.words.add(w);
  }

  void flushLine() {
    flushWord();
    final l = line;
    line = null;
    if (l == null) return;
    final words = _sealLineWords(l.words);
    final text = words.isEmpty
        ? _decodeEntities(l.text).trim()
        : words.map((w) => w.text).join();
    if (text.trim().isEmpty) return;
    // The agent's name is XML text like everything else in the document:
    // "&amp;" is an ampersand, not five characters to show.
    final name = l.agent == null
        ? null
        : _decodeEntities(agentNames[l.agent] ?? '');
    out.add(
      LyricLine(
        timeMs: l.begin >= 0
            ? l.begin
            : (words.isEmpty ? -1 : words.first.startMs),
        text: text,
        words: words,
        endMs: l.end,
        singer: l.agent,
        singerName: name == null || name.isEmpty ? null : name,
      ),
    );
  }

  void addText(String text) {
    if (text.isEmpty) return;
    if (inAgentName) {
      final id = agentId;
      if (id != null) agentNames[id] = (agentNames[id] ?? '') + text;

      return;
    }
    final w = word;
    if (w != null) {
      w.text += text;

      return;
    }
    final l = line;
    if (l == null) return;
    // TTML puts the spaces *between* the spans (`<span>I</span> <span>lo`)
    // and a `<br/>` sits between words too: that run belongs to the word
    // before it, or the line text stops matching its words.
    if (l.words.isNotEmpty) {
      l.words.last.text += text;

      return;
    }
    l.text += text;
  }

  var i = 0;
  while (i < xml.length) {
    final open = xml.indexOf('<', i);
    if (open < 0) {
      addText(xml.substring(i));
      break;
    }
    addText(xml.substring(i, open));
    final close = xml.indexOf('>', open);
    if (close < 0) break;
    final tag = xml.substring(open + 1, close).trim();
    i = close + 1;
    if (tag.isEmpty) continue;
    final closing = tag.startsWith('/');
    final name = (closing ? tag.substring(1) : tag)
        .split(RegExp(r'[\s/]'))
        .first
        .toLowerCase();
    switch (name) {
      case 'p':
        if (closing) {
          flushLine();
        } else {
          flushLine();
          line = _TtmlLine(
            begin: _ttmlMs(_attr(tag, 'begin')),
            end: _ttmlMs(_attr(tag, 'end')),
            agent: _attr(tag, 'ttm:agent'),
          );
        }
      case 'span':
        if (closing) {
          flushWord();
          if (spanDepth == bgSpanDepth) bgSpanDepth = null;
          if (spanDepth > 0) spanDepth--;
        } else {
          flushWord();
          spanDepth++;
          if (bgSpanDepth == null && _attr(tag, 'ttm:role') == 'x-bg') {
            bgSpanDepth = spanDepth;
          }
          word = _TtmlWord(
            startMs: _ttmlMs(_attr(tag, 'begin')),
            endMs: _ttmlMs(_attr(tag, 'end')),
            text: '',
            isBackground: bgSpanDepth != null,
          );
        }
      case 'ttm:agent':
        if (closing) {
          agentId = null;
        } else {
          agentId = _attr(tag, 'xml:id');
          agentNames.putIfAbsent(agentId ?? '', () => '');
        }
      case 'ttm:name':
        inAgentName = !closing;
      case 'br':
        addText(' ');
    }
  }
  flushLine();

  // Documents are normally in order, but the view's "current line" walk
  // assumes it: sort rather than trust the provider.
  return [
    for (final line in _sealEnds(out))
      LyricLine(
        timeMs: line.timeMs,
        text: line.text,
        words: line.words,
        endMs: line.endMs,
        singer: line.singer,
        // Apple pads the name element with whitespace, and an agent that
        // never got a name is the common case — it stays unattributed.
        singerName: switch (line.singerName?.trim()) {
          final name? when name.isNotEmpty => name,
          _ => null,
        },
      ),
  ];
}

/// Word ends inside one `<p>`: a missing `end` runs to the next word, and
/// the last one to the row's end.
List<LyricWord> _sealLineWords(List<_TtmlWord> raw) {
  final sealed = [
    for (var w = 0; w < raw.length; w++)
      (
        word: LyricWord(
          startMs: raw[w].startMs,
          endMs: raw[w].endMs >= 0
              ? raw[w].endMs
              : (w + 1 < raw.length ? raw[w + 1].startMs : -1),
          text: raw[w].text,
        ),
        background: raw[w].isBackground,
      ),
  ];

  return _orderLeadBeforeBackground(sealed);
}

class _TtmlLine {
  _TtmlLine({required this.begin, required this.end, this.agent});

  final int begin;
  final int end;
  final String? agent;
  String text = '';
  final List<_TtmlWord> words = [];
}

class _TtmlWord {
  _TtmlWord({
    required this.startMs,
    required this.endMs,
    required this.text,
    this.isBackground = false,
  });

  final int startMs;
  final int endMs;
  String text;
  final bool isBackground;
}

/// Reads an attribute of one serialized tag, either quote style.
String? _attr(String tag, String name) {
  final m = RegExp(
    '\\b${RegExp.escape(name)}\\s*=\\s*(?:"([^"]*)"|\'([^\']*)\')',
  ).firstMatch(tag);
  if (m == null) return null;

  return m.group(1) ?? m.group(2);
}

/// TTML clock values: `12.345` seconds, `1:02.345`, `01:02:03.456`.
int _ttmlMs(String? value) {
  final v = value?.trim();
  if (v == null || v.isEmpty) return -1;
  final parts = v.split(':');
  if (parts.length == 1) {
    final sec = double.tryParse(parts.first);

    return sec == null ? -1 : (sec * 1000).round();
  }
  var ms = 0.0;
  for (final part in parts) {
    final n = double.tryParse(part);
    if (n == null) return -1;
    ms = ms * 60 + n;
  }

  return (ms * 1000).round();
}

const _entities = {
  'amp': '&',
  'lt': '<',
  'gt': '>',
  'quot': '"',
  'apos': "'",
  'nbsp': ' ',
};

/// Radices a `&#...;` entity is written in: hex after `#x`, decimal after
/// a bare `#`.
const _hexRadix = 16;
const _decimalRadix = 10;

String _decodeEntities(String text) =>
    text.replaceAllMapped(RegExp('&(#x?[0-9a-fA-F]+|[a-zA-Z]+);'), (m) {
      final body = m.group(1) ?? '';
      // The whole match, taken from the input: group 0 always exists once
      // the pattern matched, but its type says otherwise.
      final whole = text.substring(m.start, m.end);
      if (body.startsWith('#')) {
        final hex = body.startsWith('#x') || body.startsWith('#X');
        final code = int.tryParse(
          body.substring(hex ? 2 : 1),
          radix: hex ? _hexRadix : _decimalRadix,
        );

        return code == null ? whole : String.fromCharCode(code);
      }

      return _entities[body.toLowerCase()] ?? whole;
    });

// ---------- KuGou KRC ----------

/// The 16-byte key KuGou XORs its compressed KRC bodies with, cycling.
const _krcKey = [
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

/// Bytes of the `krc1` magic a KRC payload opens with.
const _krcMagicLength = 4;

/// Base64 → `krc1` magic → XOR → zlib → text. Returns no lines rather than
/// throwing: a body that does not decode is a provider miss, not a crash.
List<LyricLine> decodeKrcContent(String base64Content) {
  List<int> bytes;
  try {
    bytes = base64Decode(base64Content.trim());
  } on Object catch (_) {
    return const [];
  }
  if (bytes.length <= _krcMagicLength) return const [];
  final magic = String.fromCharCodes(bytes.take(_krcMagicLength));
  final body = bytes.sublist(_krcMagicLength);
  if (magic == 'krc1') {
    for (var i = 0; i < body.length; i++) {
      body[i] ^= _krcKey[i % _krcKey.length];
    }
  }
  List<int> plain;
  try {
    plain = ZLibDecoder().convert(body);
  } on Object catch (_) {
    return const [];
  }

  return parseKrc(utf8.decode(plain, allowMalformed: true));
}

final _krcLineRe = RegExp(r'^\[(\d+),(\d+)\](.*)$');
final _krcSegRe = RegExp(r'<(\d+),(\d+)(?:,-?\d+)?>([^<]*)');

/// Parses KuGou KRC text: `[lineStart,lineDur]<offset,dur,0>word…`, the
/// offset relative to the line. Chinese rows split per character, Latin
/// ones per word.
List<LyricLine> parseKrc(String text) {
  final out = <LyricLine>[];
  for (final raw in text.split('\n')) {
    final row = _krcLineRe.matchAsPrefix(raw.trim());
    if (row == null) continue;
    final lineStart = int.tryParse(row.group(1) ?? '');
    final lineDur = int.tryParse(row.group(2) ?? '');
    if (lineStart == null) continue;
    final offs = <int>[];
    final durs = <int>[];
    final texts = <String>[];
    for (final seg in _krcSegRe.allMatches(row.group(3) ?? '')) {
      final off = int.tryParse(seg.group(1) ?? '');
      if (off == null) continue;
      offs.add(off);
      durs.add(int.tryParse(seg.group(2) ?? '') ?? 0);
      texts.add(seg.group(3) ?? '');
    }
    if (offs.isEmpty) continue;
    final words = [
      for (var w = 0; w < offs.length; w++)
        LyricWord(
          startMs: lineStart + offs[w],
          // KuGou writes 0 for many segments (a bare space, typically): the
          // next segment's offset is the real end.
          endMs:
              lineStart +
              (w + 1 < offs.length
                  ? (durs[w] > 0 && offs[w] + durs[w] <= offs[w + 1]
                        ? offs[w] + durs[w]
                        : offs[w + 1])
                  : (durs[w] > 0 ? offs[w] + durs[w] : offs[w])),
          text: texts[w],
        ),
    ];
    final joined = words.map((w) => w.text).join();
    if (joined.trim().isEmpty) continue;
    out.add(
      LyricLine(
        timeMs: lineStart,
        text: joined,
        words: words,
        endMs: lineDur == null ? -1 : lineStart + lineDur,
      ),
    );
  }

  return _sealEnds(out);
}

// ---------- LyricsPlus JSON ----------

/// Parses the LyricsPlus `/v2/lyrics/get` payload. `type` is `Word` when the
/// rows carry `syllabus` tokens, `Line`/`None` otherwise; times are already
/// milliseconds.
List<LyricLine> parseLyricsPlusJson(dynamic json) {
  if (json is! Map) return const [];
  final rows = json['lyrics'];
  if (rows is! List) return const [];
  final names = _lyricsPlusAgentNames(json);
  // The payload declares its own timing: `Word`, `Line`, or `None`. An
  // untimed record still ships a full `lyrics` array, and stamps every row
  // at 0 — read literally that is thirty lines all starting at once, and
  // the view pins its highlight on the last of them for the whole song
  // instead of following anything.
  final kind = json['type'];
  final declared = kind is String ? kind.trim().toLowerCase() : '';
  final wordy = rows.any(
    (row) =>
        row is Map &&
        row['syllabus'] is List &&
        (row['syllabus'] as List).isNotEmpty,
  );
  final timed = declared != 'none' || wordy;
  final out = <LyricLine>[];
  for (final row in rows) {
    if (row is! Map) continue;
    final element = row['element'];
    final singer = element is Map && element['singer'] is String
        ? (element['singer'] as String).trim()
        : '';
    final start = _int(row['time']);
    if (start == null) continue;
    final dur = _int(row['duration']) ?? 0;
    final tokens = row['syllabus'];
    final tagged = <({LyricWord word, bool background})>[];
    if (tokens is List) {
      for (final token in tokens) {
        if (token is! Map) continue;
        final text = token['text'];
        final at = _int(token['time']);
        if (text is! String || at == null) continue;
        final d = _int(token['duration']) ?? 0;
        tagged.add((
          word: LyricWord(startMs: at, endMs: d > 0 ? at + d : -1, text: text),
          background: token['isBackground'] == true,
        ));
      }
    }
    final words = _orderLeadBeforeBackground(tagged);
    final lineText = row['text'];
    final text = words.isEmpty
        ? (lineText is String ? lineText.trim() : '')
        : words.map((w) => w.text).join();
    if (text.trim().isEmpty) continue;
    out.add(
      LyricLine(
        timeMs: timed ? start : -1,
        text: text,
        words: words,
        endMs: timed && dur > 0 ? start + dur : -1,
        singer: singer.isEmpty ? null : singer,
        singerName: names[singer],
      ),
    );
  }

  return _sealEnds(out);
}

/// A credit line folded for comparison: no spaces, no punctuation, no case.
/// Providers write the title/artist or a writer list into the lyric body
/// itself, and no two of them punctuate it alike.
String lyricCreditKey(String text) =>
    text.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), '');

/// Agent display names from a LyricsPlus payload (`metadata.agents`), keyed
/// by the id its rows point at. The records Apple backs usually name them;
/// the Deezer- and QQ-backed ones ship an empty name or no agents at all.
Map<String, String> _lyricsPlusAgentNames(Map<dynamic, dynamic> json) {
  final meta = json['metadata'];
  if (meta is! Map) return const {};
  final agents = meta['agents'];
  if (agents is! Map) return const {};
  final out = <String, String>{};
  for (final entry in agents.entries) {
    final id = entry.key is String ? (entry.key as String).trim() : '';
    final agent = entry.value;
    if (id.isEmpty || agent is! Map) continue;
    final name = agent['name'];
    if (name is String && name.trim().isNotEmpty) out[id] = name.trim();
  }

  return out;
}

int? _int(dynamic v) {
  if (v is int) return v;
  if (v is num) return v.round();
  if (v is String) return int.tryParse(v.trim());

  return null;
}

// ---------- Credits ----------

/// Words that open a credit row: who wrote, composed, arranged, mixed or
/// performed the song. KuGou submissions often carry several above the
/// first sung line ("Lyrics by : Vivian Graves"), and they are not lyrics.
const _creditLabels = [
  'lyrics', 'lyric', 'lyricist', 'composed', 'composer', 'composition',
  'written', 'writer', 'words', 'music', 'arranged', 'arrangement',
  'produced', 'producer', 'production', 'mixed', 'mixing', 'mastered',
  'mastering', 'recorded', 'recording', 'vocals', 'performed', 'performer',
  // CJK credits, as KuGou, QQ and NetEase write them.
  '作词', '作詞', '作曲', '编曲', '編曲', '制作', '製作', '制作人', '监制', '監製',
  '混音', '母带', '母帶', '录音', '錄音', '演唱', '和声', '和聲', '出品', '发行',
  '發行', '词', '詞', '曲', '작사', '작곡', '편곡',
];

/// Highest code unit of ASCII: a label above it carries CJK characters.
const _asciiMaxCodeUnit = 0x7f;

/// True when [text] names the people behind the song rather than being sung.
///
/// The label has to be followed by a separator or `by`, so an actual line
/// that happens to start with one of these words ("Words can't describe",
/// "Music is my life") survives.
bool isLyricCredit(String text) {
  final t = text.trim().toLowerCase();
  if (t.isEmpty) return false;
  for (final label in _creditLabels) {
    if (!t.startsWith(label)) continue;
    final rest = t.substring(label.length).trimLeft();
    if (rest.isEmpty) continue;
    // "Lyrics : X", "作词：X" — the separator alone is enough.
    if (':：-–—'.contains(rest[0])) return true;
    // "Lyrics by : X", "Arranged by：X": a `by` on its own boundary, however
    // the provider spaces it.
    if (RegExp(r'^by\b').hasMatch(rest)) return true;
    final cjk = label.codeUnits.any((c) => c > _asciiMaxCodeUnit);
    // CJK credits put the name straight after the label, a space apart
    // (`編曲 林邁可`). One-character labels are common lyric openings too
    // (`曲终人散`), so they still need the separator.
    if (cjk && label.length > 1) return true;
  }

  return false;
}

/// Drops the rows KuGou writes above the song: its `title - artist`
/// header, and the "Lyrics by : …" / "作词：…" credits some submissions
/// start with.
///
/// Only leading rows go: the first line that is not one of these is where
/// the lyric starts, and a sung line further in is never touched.
List<LyricLine> withoutLeadingCredits(
  List<LyricLine> lines, {
  required String artist,
  required String title,
}) {
  final header = {
    lyricCreditKey('$artist - $title'),
    lyricCreditKey('$title - $artist'),
  };
  var start = 0;
  while (start < lines.length) {
    final line = lines[start];
    final isHeader =
        artist.trim().isNotEmpty && header.contains(lyricCreditKey(line.text));
    if (!isHeader && !isLyricCredit(line.text)) break;
    start++;
  }

  return start == 0 ? lines : lines.sublist(start);
}

// ---------- Who sings what ----------

/// Share of the lines a voice may sing and still count as the guest: below
/// this the provider's two ids are the lead and a featured artist.
const _minorShareThreshold = 0.4;

/// Fills in the singer of each line when the provider only gave ids.
///
/// Apple's records name their agents far less often than they ship them, so
/// the track's own credits are the only source left. When the lyrics have
/// exactly as many voices as the track has artists, the voices are matched
/// to the credits in the order they start singing — the ordinary duet, and
/// wrong only if a guest sings out of turn. Any other count is left
/// unattributed: a wrong name is worse than no name.
List<LyricLine> withSingerNames(
  List<LyricLine> lines, {
  required List<String> artists,
  String? title,
}) {
  final credited = [
    for (final artist in artists)
      if (artist.trim().isNotEmpty) artist.trim(),
  ];
  final ids = <String>[];
  for (final line in lines) {
    final id = line.singer;
    if (id != null && !ids.contains(id)) ids.add(id);
  }
  if (ids.isEmpty || credited.isEmpty) return lines;

  var names = <String, String>{};
  if (ids.length == credited.length) {
    names = {for (var i = 0; i < ids.length; i++) ids[i]: credited[i]};
  } else if (ids.length == 2 && credited.length == 1) {
    // A lead with a guest named only in the title: the credits list the
    // lead alone, the title names the guest. The voice that sings least is
    // the guest — true of the ordinary feature verse, and the reason the
    // rule is skipped when the two voices are close to evenly matched.
    final guest = _featuredName(title);
    if (guest != null && guest != credited.first) {
      final linesBy = {for (final id in ids) id: 0};
      for (final line in lines) {
        final id = line.singer;
        if (id != null) linesBy[id] = (linesBy[id] ?? 0) + 1;
      }
      final sorted = ids.toList()
        ..sort((a, b) => (linesBy[a] ?? 0).compareTo(linesBy[b] ?? 0));
      final minor = sorted.first;
      final major = sorted.last;
      final total = linesBy.values.fold(0, (sum, n) => sum + n);
      final minorShare = total == 0 ? 1.0 : (linesBy[minor] ?? 0) / total;
      if (minorShare < _minorShareThreshold) {
        names = {major: credited.first, minor: guest};
      }
    }
  }
  if (names.isEmpty) return lines;

  return [
    for (final line in lines)
      if (line.singerName != null || line.singer == null)
        line
      else
        LyricLine(
          timeMs: line.timeMs,
          text: line.text,
          words: line.words,
          endMs: line.endMs,
          singer: line.singer,
          singerName: names[line.singer],
        ),
  ];
}

/// The guest named in a title — `Song (feat. Guest)`, `Song ft. Guest`,
/// `Song with Guest` — or null when the title names nobody extra.
///
/// The marker has to start a word of its own: an unbounded `ft` read the
/// "left" of "You left me hanging" as a credit and handed the rest of the
/// title back as the guest's name.
String? _featuredName(String? title) {
  if (title == null) return null;
  final match = RegExp(
    r'\b(?:feat\.?|ft\.?|with)\s+([^\)\]\}]+)',
    caseSensitive: false,
  ).firstMatch(title);
  if (match == null) return null;
  final name = match.group(1)?.trim();
  if (name == null || name.isEmpty) return null;
  // Two guests cannot be told apart by voice count, so leave those alone.
  if (RegExp('[,&/]').hasMatch(name)) return null;

  return name;
}

// ---------- LRCLIB `lyricsfile` ----------

/// Length of the `- text:` key a lines row opens with, and the indent that
/// puts a `text` one level deeper, inside a line's `words` block.
const _yamlTextPrefixLength = 7;
const _yamlWordIndent = 4;

/// Parses LRCLIB's word-sync document. It is a small YAML subset:
///
/// ```yaml
/// lines:
/// - text: On the highway
///   start_ms: 18130
///   end_ms: 21800
///   words:
///   - text: 'On '
///     start_ms: 18130
/// ```
///
/// Only the `lines` block matters; `metadata` is ignored.
List<LyricLine> parseLyricsFile(String yaml) {
  final out = <LyricLine>[];
  var inLines = false;
  _YamlLine? current;
  _YamlWord? word;

  void flushWord() {
    final w = word;
    final line = current;
    word = null;
    if (w == null || line == null) return;
    line.words.add(LyricWord(startMs: w.startMs, endMs: -1, text: w.text));
  }

  void flushLine() {
    flushWord();
    final l = current;
    current = null;
    if (l == null || l.startMs < 0) return;
    final words = _sealEnds([
      LyricLine(timeMs: l.startMs, text: '', words: l.words, endMs: l.endMs),
    ]).first.words;
    final text = words.isEmpty
        ? l.text.trim()
        : words.map((w) => w.text).join();
    if (text.trim().isEmpty) return;
    out.add(
      LyricLine(timeMs: l.startMs, text: text, words: words, endMs: l.endMs),
    );
  }

  for (final raw in yaml.split('\n')) {
    final t = raw.trim();
    if (t.isEmpty) continue;
    // Indentation is the whole grammar here: `- text:` at the left edge
    // opens a line, an indented one opens a word inside the current line,
    // and the indented `start_ms` / `end_ms` keys belong to whichever is
    // open.
    final indent = raw.length - raw.trimLeft().length;
    if (!inLines) {
      if (t == 'lines:') inLines = true;
      continue;
    }
    if (t == 'words:') continue;
    if (t.startsWith('- text:')) {
      final text = _yamlScalar(t.substring(_yamlTextPrefixLength));
      if (indent == 0) {
        flushLine();
        current = _YamlLine(text: text);
      } else {
        flushWord();
        word = _YamlWord(text);
      }
      continue;
    }
    final at = _yamlKeyMs(t, 'start_ms:');
    if (at != null) {
      if (indent >= _yamlWordIndent) {
        final w = word;
        if (w != null) w.startMs = at;
      } else {
        final l = current;
        if (l != null) l.startMs = at;
      }
      continue;
    }
    final end = _yamlKeyMs(t, 'end_ms:');
    if (end != null) {
      final l = current;
      if (l != null) l.endMs = end;
    }
  }
  flushLine();

  return _sealEnds(out);
}

int? _yamlKeyMs(String line, String key) {
  if (!line.startsWith(key)) return null;

  return int.tryParse(line.substring(key.length).trim());
}

class _YamlLine {
  _YamlLine({required this.text});

  final String text;
  int startMs = -1;
  int endMs = -1;
  final List<LyricWord> words = [];
}

class _YamlWord {
  _YamlWord(this.text);

  final String text;
  int startMs = -1;
}

/// Single-quoted YAML scalar (`''` escapes a quote), or a bare value.
String _yamlScalar(String value) {
  final v = value.trim();
  if (v.length >= 2 && v.startsWith("'") && v.endsWith("'")) {
    return v.substring(1, v.length - 1).replaceAll("''", "'");
  }
  if (v.length >= 2 && v.startsWith('"') && v.endsWith('"')) {
    return v
        .substring(1, v.length - 1)
        .replaceAll(r'\"', '"')
        .replaceAll(r'\\', r'\');
  }

  return v;
}
