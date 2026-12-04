// Timed lyrics from the public LRCLIB API (no key required), plus the
// provider's album name (used only as a fallback; YouTube metadata is
// preferred). Ported from `Net.kt` (`fetchLyricsAndAlbum` and friends).
//
// The word-sync providers (Better Lyrics, Unison, LyricsPlus, KuGou) live
// here too, each behind its own fetch: the app asks them in the order the
// user set, so none of them has to know about the others.

import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:nixietube/core/innertube/inner_tube.dart' show InnerTube;
import 'package:nixietube/core/innertube/json.dart';
import 'package:nixietube/core/innertube/lyric_formats.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/sys/http_client.dart';

export 'lyric_formats.dart';

const _lrclibUa = 'NixieTube/1.0';

/// Thrown when a lyrics provider never answered, so the caller does not
/// record "no lyrics" for a track it never asked about successfully.
class LyricsUnavailable implements Exception {
  /// Creates the failure, which carries no message of its own: it only says
  /// that no provider answered for the track.
  const LyricsUnavailable();
}

/// How many extra attempts a flaky LRCLIB call gets.
const _lrclibRetries = 2;

/// Delay before the first retry; doubles on each further one.
/// Tests shrink it to zero.
Duration lrclibRetryDelay = const Duration(milliseconds: 800);

/// HTTP answers the providers tell apart: a rate limit, the first of the
/// transient server errors, and the two codes that settle a lookup (found,
/// or LRCLIB's "no such lyrics").
const _httpTooManyRequests = 429;
const _httpServerError = 500;
const _httpOk = 200;
const _httpNotFound = 404;

/// How long a KuGou answer has to be before its length means anything:
/// the provider also lists 30-second clips for full songs.
const _plausibleDurationMs = 60000;

/// Seconds of slack allowed between a candidate's length and the track's
/// before the candidate is rejected as a different song.
const _durationToleranceSec = 20;

/// Status codes worth retrying: rate limiting (429) and
/// transient server errors. Anything else — a 404 is LRCLIB's
/// "no such lyrics" answer — is final.
bool _retryable(int status) =>
    status == _httpTooManyRequests || status >= _httpServerError;

/// Shared HTTP client: keeps connections warm across lookups
/// instead of handshaking per track change.
final Dio _sharedClient = newHttpClient();

/// GETs [url] with a retry + backoff for transient failures
/// (rate limits, 5xx, dropped connections). A 404 or a
/// successful response is returned as-is.
Future<Response<String>> _getWithRetry(Dio client, Uri url) async {
  var delay = lrclibRetryDelay;
  for (var attempt = 0; ; attempt++) {
    Response<String>? res;
    try {
      res = await client
          .getUri<String>(
            url,
            options: Options(headers: {'User-Agent': _lrclibUa}),
          )
          .timeout(const Duration(seconds: 30));
    } catch (_) {
      if (attempt >= _lrclibRetries) rethrow;
    }
    if (res != null &&
        (!_retryable(res.statusCode ?? 0) || attempt >= _lrclibRetries)) {
      return res;
    }
    await Future<void>.delayed(delay);
    delay = delay * 2;
  }
}

/// One LRCLIB lyric candidate with the metadata used to rank it.
class _Candidate {
  _Candidate(
    this.lines,
    this.album,
    this.title,
    this.artist,
    this.durationSec, {
    this.id,
  });

  final List<LyricLine> lines;
  final String? album;
  final String title;
  final String artist;
  final int durationSec;

  /// LRCLIB entry id, for de-duplicating merged search rounds.
  final int? id;

  /// True when this candidate can be sung word by word.
  bool get wordSynced => _hasWordLines(lines);

  /// How well this record's version matches [requestedTitle] (0..3).
  int versionRank(String requestedTitle) =>
      versionRankOf(requestedTitle, title);

  /// True when this record is the same arrangement as [requestedTitle].
  bool sameVersion(String requestedTitle) => versionRank(requestedTitle) >= 2;

  /// True when this candidate's title/artist match the requested track.
  /// Titles match normalized-equal, or with every parenthesized /
  /// bracketed segment stripped — either side may carry "(extended)"
  /// or `"[Remix]"` credits the other lacks. Artists match when either
  /// token set contains the other, so "UK Apache, SHY FX" still hits
  /// a "UK Apache"-only entry and vice versa.
  bool matches(String requestedTitle, String requestedArtist) {
    final wantTitle = normalizeLrc(requestedTitle);
    final gotTitle = normalizeLrc(title);
    final wantBase = _baseTitle(requestedTitle);
    final gotBase = _baseTitle(title);
    final titleOk =
        (wantTitle.isNotEmpty && wantTitle == gotTitle) ||
        (wantBase.isNotEmpty && wantBase == gotBase);
    if (!titleOk) return false;
    final requested = normalizeLrc(requestedArtist);
    final actual = normalizeLrc(artist);
    if (requested.isEmpty || actual.isEmpty) return requested.isEmpty;
    final requestedTokens = _tokens(requested);
    final actualTokens = _tokens(actual);
    if (actualTokens.containsAll(requestedTokens) ||
        requestedTokens.containsAll(actualTokens)) {
      return true;
    }
    // Punctuation-asymmetric credits ("ACDC" vs "AC/DC"): fall
    // back to spaceless containment either way.
    final rf = requested.replaceAll(' ', '');
    final af = actual.replaceAll(' ', '');

    return af.contains(rf) || rf.contains(af);
  }
}

/// Normalizes a title/artist for fuzzy matching by stripping features,
/// editions and punctuation. Artist separators (slash, ampersand,
/// comma, …) become spaces BEFORE punctuation is stripped, so
/// "knock2/dillon" tokenizes as two artists instead of gluing
/// into "knock2dillon".
String normalizeLrc(String value) {
  var n = value.toLowerCase();
  n = n.replaceAll(
    // The marker has to start a word of its own: an unbounded `ft` matched
    // inside "left" and `con` inside "Icon", and the clause then took the
    // rest of the word or title with it.
    RegExp(r'''\s*[\(\[]?\b(feat\.?|ft\.?|with|con)\b[^)\]]*[\)\]]?'''),
    '',
  );
  n = n.replaceAll(
    RegExp(
      r'\s*[–—-]\s*(remaster|remix|edit|live|acoustic|sped up|slowed|mix|version|single|ep|extended)\b.*$',
    ),
    '',
  );
  n = n.replaceAll(RegExp('[/&,;+×•|]+'), ' ');
  // Letters and digits of any script: an ASCII-only filter erased Japanese,
  // Korean, Cyrillic and Greek titles, which then matched nothing at all.
  n = n.replaceAll(RegExp(r'[^\p{L}\p{N} ]+', unicode: true), '');
  n = n.replaceAll(RegExp(r'\s+'), ' ');

  return n.trim();
}

/// Title with every parenthesized/bracketed segment removed, then
/// normalized: "rampage (extended) (feat. DJ SS)" and "rampage"
/// both become "rampage", tolerating edition leftovers on either
/// side of the comparison.
String _baseTitle(String title) => normalizeLrc(
  title
      .replaceAll(RegExp(r'\([^)]*\)'), '')
      .replaceAll(RegExp(r'\[[^\]]*\]'), ''),
);

/// Words that name a different arrangement of one song.
///
/// A remix moves verses, drops a bridge and runs to another length, so its
/// words are not an answer to a request for the original and the original's
/// are not an answer to a remix's: the lines drift against the audio, which
/// is what makes a later verse show up under an earlier one. Words that only
/// talk about a re-release ("version", "deluxe", "bonus") are not here —
/// they keep the arrangement.
const versionWords = <String>{
  'remix',
  'remixed',
  'mix',
  'rework',
  'edit',
  'extended',
  'live',
  'acoustic',
  'instrumental',
  'karaoke',
  'demo',
  'reprise',
  'mashup',
  'medley',
  'bootleg',
  'dub',
  'cover',
  'orchestral',
  'piano',
  'sped',
  'slowed',
  'nightcore',
};

/// The version words [title] carries, from its bracketed segments and its
/// ` - suffix`: "Original Nuttah 25 [Chase & Status Remix]" names a remix.
Set<String> versionWordsOf(String title) {
  final segments = <String>[];
  for (final match in RegExp(r'\(([^)]*)\)|\[([^\]]*)\]').allMatches(title)) {
    segments.add(match.group(1) ?? match.group(2) ?? '');
  }
  final suffix = RegExp(r'\s+[-–—]\s+(.+)$').firstMatch(title);
  if (suffix != null) segments.add(suffix.group(1) ?? '');
  final found = <String>{};
  for (final segment in segments) {
    for (final token in normalizeLrc(segment).split(' ')) {
      if (versionWords.contains(token)) found.add(token);
    }
  }

  return found;
}

/// How well a record called [candidateTitle] answers a request for
/// [requestedTitle].
///
/// 3 — the same version: both plain, or both naming the same one.
/// 2 — one names a part of the other ("Remix" against "Chase & Status
///     Remix"): the same arrangement, named more or less fully.
/// 1 — one names no version at all: usable when nothing better exists, but
///     it is the other arrangement and its lines will drift.
/// 0 — two different versions ("Live" against "Remix").
int versionRankOf(String requestedTitle, String candidateTitle) {
  final want = versionWordsOf(requestedTitle);
  final got = versionWordsOf(candidateTitle);
  if (want.isEmpty && got.isEmpty) return 3;
  if (want.isEmpty || got.isEmpty) return 1;
  if (want.containsAll(got) || got.containsAll(want)) return 2;

  return 0;
}

/// Space-separated tokens of an already-normalized string.
Set<String> _tokens(String normalized) =>
    normalized.split(' ').where((t) => t.isNotEmpty).toSet();

/// First artist chunk ("UK Apache, SHY FX" → "UK Apache") for the
/// simplified fallback query.
String _primaryArtist(String artist) {
  final parts = artist.split(
    RegExp(
      r'\s*(?:,|&|;|/|[+×]|\bfeat\.?|\bft\.?|\bwith\b)\s*',
      caseSensitive: false,
    ),
  );
  final first = parts.firstWhere((p) => p.trim().isNotEmpty, orElse: () => '');
  final t = first.trim();

  return t.isEmpty ? artist.trim() : t;
}

_Candidate? _candidateFrom(dynamic el) {
  if (el is! Map) return null;
  final title = (el['trackName'] is String
      ? (el['trackName'] as String).trim()
      : '');
  final artist = (el['artistName'] is String
      ? (el['artistName'] as String).trim()
      : '');
  if (title.isEmpty || artist.isEmpty) return null;
  final album = el['albumName'] is String
      ? (el['albumName'] as String).trim()
      : '';
  final duration = el['duration'];
  final durationSec = duration is num
      ? duration.toInt()
      : int.tryParse((duration as String?) ?? '') ?? 0;
  final id = el['id'];

  return _Candidate(
    _lyricsFrom(el),
    album.isEmpty ? null : album,
    title,
    artist,
    durationSec,
    id: id is num ? id.toInt() : null,
  );
}

/// True when any line is timestamped.
bool _hasSyncedLines(List<LyricLine> lines) =>
    lines.any((line) => line.timeMs >= 0);

/// True when any line carries word timing, which outranks a line-synced
/// match: the same song usually has both kinds of record on LRCLIB.
bool _hasWordLines(List<LyricLine> lines) =>
    lines.any((line) => line.wordTimed);

/// Extracts lyric lines from one LRCLIB JSON object, preferring the
/// word-synced document over synced lyrics over the plain text.
List<LyricLine> _lyricsFrom(dynamic el) {
  if (el is! Map) return [];
  // `lyricsfile` is the word-synced document (LRCLIB's `hasWordSync`):
  // per-word start times, and plain line text for records that only carry
  // words on some rows.
  final file = el['lyricsfile'];
  if (file is String && file.trim().isNotEmpty) {
    final parsed = parseLyricsFile(file);
    if (parsed.isNotEmpty) return parsed;
  }
  final synced = el['syncedLyrics'];
  if (synced is String && synced.trim().isNotEmpty) {
    final parsed = parseLrc(synced);
    if (parsed.isNotEmpty) return parsed;
  }
  final plain = el['plainLyrics'];
  if (plain is String && plain.trim().isNotEmpty) {
    return plain
        .split('\n')
        .where((line) => line.trim().isNotEmpty)
        .map((line) => LyricLine(timeMs: -1, text: line))
        .toList();
  }

  return [];
}

/// Fetches lyrics from LRCLIB, preferring a direct match and falling back
/// to the best search hit. Returns the lines with the provider's album name
/// (null when nothing matches or on failure).
Future<({List<LyricLine> lines, String? album, bool ok})> fetchLyricsAndAlbum(
  String artist,
  String title,
  String album,
  int durationSec, {
  Dio? dio,
}) async {
  final client = dio ?? _sharedClient;
  // Whether LRCLIB gave a verdict at all: a 200 or a 404 answers the
  // question, a throttled or unreachable one does not.
  var answered = false;
  bool isAnswer(int? status) => status == _httpOk || status == _httpNotFound;
  Future<_Candidate?> tryGet(String url) async {
    try {
      final res = await _getWithRetry(client, Uri.parse(url));
      if (isAnswer(res.statusCode)) answered = true;

      return _candidateFrom(jsonDecode(res.data ?? ''));
    } on Object catch (_) {
      return null;
    }
  }

  final params = {
    'artist_name': artist,
    'track_name': title,
    if (album.trim().isNotEmpty) 'album_name': album,
    if (durationSec > 0) 'duration': '$durationSec',
  };
  final direct = await tryGet(
    'https://lrclib.net/api/get?${Uri(queryParameters: params).query}',
  );
  // A word-synced direct hit wins immediately. A line-synced or
  // plain-only one is kept as fallback while search looks for a
  // word-synced cut of the same song.
  final candidates = <_Candidate>[];
  final directMatch = direct != null && direct.matches(title, artist)
      ? direct
      : null;
  final directAlbum = directMatch?.album;
  if (directMatch != null && directMatch.lines.isNotEmpty) {
    // A word-synced hit of the same version is the answer outright. One for
    // the *other* version is not: it goes into the comparison below, where
    // the search's candidates get a chance to name the right arrangement.
    if (directMatch.wordSynced && directMatch.sameVersion(title)) {
      return (lines: directMatch.lines, album: directMatch.album, ok: true);
    }
    candidates.add(directMatch);
  }
  final searchParams = {'track_name': title, 'artist_name': artist};
  // Search LRCLIB with progressively simpler queries: the verbatim
  // YTM metadata first (exact-ish hits, cheapest when it lands),
  // then the normalized title (YTM titles like "[Chase & Status
  // Remix] (feat. IRAH)" otherwise match nothing server-side),
  // then normalized title plus the primary artist (featured
  // credits otherwise filter everything out). Stops at the first
  // round yielding synced lyrics; queries identical to an
  // earlier round are skipped.
  final normTitle = normalizeLrc(title);
  final queries = <Map<String, String>>[searchParams];
  if (normTitle.isNotEmpty && normTitle != title.toLowerCase()) {
    queries.add({'track_name': normTitle, 'artist_name': artist});
  }
  final primaryArtist = _primaryArtist(artist);
  if (primaryArtist.isNotEmpty &&
      primaryArtist.toLowerCase() != artist.trim().toLowerCase()) {
    queries.add({
      'track_name': normTitle.isNotEmpty ? normTitle : title,
      'artist_name': primaryArtist,
    });
  }
  final seenIds = <int>{};
  for (final params in queries) {
    try {
      final res = await _getWithRetry(
        client,
        Uri.parse(
          'https://lrclib.net/api/search?${Uri(queryParameters: params).query}',
        ),
      );
      if (isAnswer(res.statusCode)) answered = true;
      final arr = jsonDecode(res.data ?? '');
      if (arr is List) {
        for (final el in arr) {
          final c = _candidateFrom(el);
          if (c == null || !c.matches(title, artist)) continue;
          final id = c.id;
          if (id != null && !seenIds.add(id)) continue;
          candidates.add(c);
        }
      }
    } on Object catch (_) {}
    // Only a synced record of the *same version* is worth stopping for.
    if (candidates.any(
      (c) => c.sameVersion(title) && (c.wordSynced || _hasSyncedLines(c.lines)),
    )) {
      break;
    }
  }
  _Candidate? best;
  int bestVersion = -1;
  int bestTiming = -1;
  int bestLength = -1;
  int bestAlbum = -1;
  for (final c in candidates) {
    // Version outranks everything: a word-synced answer from the wrong
    // arrangement drifts against the audio, which reads worse than plain
    // timed lines from the right one.
    final version = c.versionRank(title);
    final timing = c.wordSynced
        ? 2
        : (c.lines.any((line) => line.timeMs >= 0) ? 1 : 0);
    final length = (durationSec > 0 && c.durationSec > 0)
        ? 100 - (c.durationSec - durationSec).abs().clamp(0, 100)
        : 0;
    final album = (c.album?.isEmpty ?? true) ? 0 : 1;
    final better =
        version > bestVersion ||
        (version == bestVersion &&
            (timing > bestTiming ||
                (timing == bestTiming &&
                    (length > bestLength ||
                        (length == bestLength && album > bestAlbum)))));
    if (!better) continue;
    best = c;
    bestVersion = version;
    bestTiming = timing;
    bestLength = length;
    bestAlbum = album;
  }
  if (best != null) {
    return (lines: best.lines, album: best.album ?? directAlbum, ok: true);
  }

  return (
    lines: directMatch?.lines ?? <LyricLine>[],
    album: directAlbum,
    ok: answered,
  );
}

// ---------- YouTube Music lyrics ----------

/// Lyrics provider options for the Now Playing lyrics tab.
///
/// Declared in their default priority: the word-synced sources first
/// (Better Lyrics, Unison, LyricsPlus and KuGou can stamp every word),
/// then LRCLIB — line-synced, word-synced on the records that carry it —
/// and YouTube Music's untimed shelf text as the last resort.
enum LyricsSource {
  /// Apple-backed TTML with a start and end per syllable.
  betterLyrics('Better Lyrics'),

  /// Community TTML/LRC, word-timed when the submission carries it.
  unison('Unison'),

  /// Word- and syllable-timed JSON, aggregated from Apple and QQ Music.
  lyricsPlus('LyricsPlus'),

  /// KuGou's KRC: a stamp per character (Chinese) or word (Latin).
  kugou('KuGou'),

  /// Community lyrics from LRCLIB, timestamped when the match is synced.
  lrclib('LRCLIB'),

  /// Official lyrics from YouTube Music (Musixmatch), untimed lines.
  ytmusic('YouTube Music');

  const LyricsSource(this.label);

  /// Settings-sheet label.
  final String label;

  /// Parses a persisted key, or null when the key names no provider.
  static LyricsSource? tryFromKey(String key) {
    for (final s in LyricsSource.values) {
      if (s.name == key) return s;
    }

    return null;
  }

  /// Parses a persisted key, falling back to LRCLIB.
  static LyricsSource fromKey(String key) =>
      tryFromKey(key) ?? LyricsSource.lrclib;
}

const _ytmLyricsUa =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:88.0) '
    'Gecko/20100101 Firefox/88.0';
const _ytmLyricsOrigin = 'https://music.youtube.com';
const _ytmLyricsBase = 'https://music.youtube.com/youtubei/v1';

/// Page type of the watch-next Lyrics tab endpoint.
const _ytmLyricsPageType = 'MUSIC_PAGE_TYPE_TRACK_LYRICS';

/// Finds the lyrics-page browseId in a `next` response: the watch-next
/// tab whose endpoint page type is track-lyrics. Null when YTM has no
/// lyrics for the track (the tab is missing or marked unselectable).
String? ytmLyricsBrowseId(dynamic res) {
  final tabs = nav(res, const [
    'contents',
    'singleColumnMusicWatchNextResultsRenderer',
    'tabbedRenderer',
    'watchNextTabbedResultsRenderer',
    'tabs',
  ]);
  if (tabs is! List) return null;
  String? titled;
  for (final t in tabs) {
    if (t is! Map) continue;
    final renderer = t['tabRenderer'];
    if (renderer is! Map) continue;
    final endpoint = renderer['endpoint'];
    final browse = endpoint is Map ? endpoint['browseEndpoint'] : null;
    if (browse is! Map) continue;
    final id = browse['browseId'];
    if (id is! String || id.isEmpty) continue;
    if (renderer['unselectable'] == true) continue;
    final pageType = nav(browse, const [
      'browseEndpointContextSupportedConfigs',
      'browseEndpointContextMusicConfig',
      'pageType',
    ]);
    if (pageType == _ytmLyricsPageType) return id;
    if (renderer['title'] == 'Lyrics') titled ??= id;
  }

  return titled;
}

/// Parses YT Music lyrics text from a lyrics-browse response: the
/// `musicDescriptionShelfRenderer` runs concatenated, one untimed line
/// per non-blank row. Empty when YTM has no lyrics (the unavailable
/// message renders a different shelf).
List<LyricLine> ytmLyricsFromJson(dynamic res) {
  final sections = nav(res, const [
    'contents',
    'sectionListRenderer',
    'contents',
  ]);
  if (sections is! List) return [];
  final buf = StringBuffer();
  for (final s in sections) {
    if (s is! Map) continue;
    final shelf = s['musicDescriptionShelfRenderer'];
    if (shelf is! Map) continue;
    final runs = nav(shelf, const ['description', 'runs']);
    if (runs is! List) continue;
    for (final r in runs) {
      if (r is Map && r['text'] is String) buf.write(r['text']);
    }
  }

  return buf
      .toString()
      .split('\n')
      .where((line) => line.trim().isNotEmpty)
      .map((line) => LyricLine(timeMs: -1, text: line.trim()))
      .toList();
}

/// Fetches lyrics from YouTube Music for [videoId]: the `next`
/// response's Lyrics tab gives a browseId whose page carries the
/// provider's (untimed) lyrics text. Empty when YTM has none.
Future<List<LyricLine>> fetchYtmLyrics(String videoId, {Dio? dio}) async {
  final client = dio ?? _sharedClient;
  Future<String> post(String path, Map<String, dynamic> body) async {
    final res = await client
        .postUri<String>(
          Uri.parse('$_ytmLyricsBase/$path?alt=json'),
          data: jsonEncode({
            'context': {
              'client': {
                'clientName': 'WEB_REMIX',
                'clientVersion': InnerTube.clientVersion(),
                'hl': 'en',
              },
            },
            ...body,
          }),
          options: Options(
            headers: {
              'User-Agent': _ytmLyricsUa,
              'Origin': _ytmLyricsOrigin,
              'Content-Type': 'application/json',
            },
          ),
        )
        .timeout(const Duration(seconds: 30));

    return res.data ?? '';
  }

  final browseId = ytmLyricsBrowseId(
    await decodeJsonResponse(await post('next', {'videoId': videoId})),
  );
  if (browseId == null) return [];

  return ytmLyricsFromJson(
    await decodeJsonResponse(await post('browse', {'browseId': browseId})),
  );
}

// ---------- Timing quality ----------

/// How well a provider's answer is timed, best last: a caller comparing two
/// answers keeps the later one, because the enum's own order is the ranking.
enum LyricTiming {
  /// Untimed text: readable, but the view cannot follow the song.
  plain,

  /// A stamp per line.
  line,

  /// A stamp per word (or syllable): the line can be sung word by word.
  word,
}

/// How many voices [lines] tell apart, 0 when they name none.
///
/// Named or not: Apple ships agents with no name at all on a duet, and the
/// id is still two of them.
/// How many voices [lines] tell apart, 0 when they name none.
///
/// Named or not: Apple ships agents with no name at all on a duet, and the
/// id is still two of them.
int lyricVoiceCount(List<LyricLine> lines) {
  final voices = <String>{};
  for (final line in lines) {
    final key = (line.singerName ?? line.singer)?.trim();
    if (key != null && key.isNotEmpty) voices.add(key);
  }

  return voices.length;
}

/// What one provider has for the song on screen.
///
/// The lyrics sheet shows one row per provider: what it would give, and
/// whether it is the one on screen.
class LyricsOffer {
  /// Creates the offer, with the lines the provider gave for the track —
  /// none when it has nothing.
  const LyricsOffer({required this.lines});

  /// The lines it would show; empty when it has nothing for this track.
  final List<LyricLine> lines;

  /// Whether the provider has anything for this track.
  bool get found => lines.isNotEmpty;

  /// The finest timing the lines carry, which is what the sheet words the
  /// offer by.
  LyricTiming get timing => lyricTimingOf(lines);

  /// How many voices it tells apart, 0 when none.
  int get voices => lyricVoiceCount(lines);

  /// One phrase for the sheet: "Word by word · 2 voices".
  String get label {
    if (!found) return 'Nothing for this song';

    return switch (timing) {
      LyricTiming.plain => 'Plain text',
      LyricTiming.line => 'Timed lines',
      LyricTiming.word =>
        voices > 1 ? 'Word by word · $voices voices' : 'Word by word',
    };
  }
}

/// The best timing [lines] carry.
///
/// One word-timed line is enough: providers that stamp some rows and not
/// others still let the view follow the song word by word where it can. Line
/// timing needs two different stamps to be timing at all — see
/// [lyricsCarryTiming].
LyricTiming lyricTimingOf(List<LyricLine> lines) {
  for (final line in lines) {
    if (line.wordTimed) return LyricTiming.word;
  }

  return lyricsCarryTiming(lines) ? LyricTiming.line : LyricTiming.plain;
}

/// Whether [lines] can be followed at all.
///
/// Two rows sharing one stamp order nothing: a provider with no timing at all
/// stamps every row at 0, and following that leaves the view on the last line
/// while the song plays on.
bool lyricsCarryTiming(List<LyricLine> lines) {
  final stamps = <int>{};
  var timed = 0;
  for (final line in lines) {
    if (line.timeMs < 0) continue;
    timed++;
    stamps.add(line.timeMs);
    if (stamps.length > 1) return true;
  }

  // One stamped row is trivially in order; several sharing one stamp are not.
  return timed == 1;
}

// ---------- Word-synced providers ----------
//
// Each fetcher answers with lines (word-timed where the provider has them)
// or an empty list. None of them throws: an unreachable host, a rate limit
// or a 404 is simply "this provider has nothing", and the priority chain
// moves on to the next one.

const _lyricsUa = 'NixieTube/1.0';

/// Budget for one word-sync provider. They answer fast or not at all, and
/// the tab must not sit on a skeleton for a dead host while another
/// provider could have sung the track already.
const _providerTimeout = Duration(seconds: 8);

/// Rows for providers that fall back to unsynced lyrics.
List<LyricLine> _plainLines(String text) => text
    .split('\n')
    .where((line) => line.trim().isNotEmpty)
    .map((line) => LyricLine(timeMs: -1, text: line.trim()))
    .toList();

/// Better Lyrics' TTML endpoint, the same one its browser extension uses.
/// Cache hits are keyless; a track the service has never seen answers 401
/// without an API key, which reads as a miss here.
Future<List<LyricLine>> fetchBetterLyrics(
  String artist,
  String title,
  String album,
  int durationSec, {
  Dio? dio,
}) async {
  final client = dio ?? _sharedClient;
  try {
    final res = await client
        .getUri<String>(
          Uri.parse('https://lyrics-api.boidu.dev/getLyrics').replace(
            queryParameters: {
              'song': title,
              'artist': artist,
              if (album.trim().isNotEmpty) 'album': album.trim(),
              if (durationSec > 0) 'duration': '$durationSec',
            },
          ),
          options: Options(headers: {'User-Agent': _lyricsUa}),
        )
        .timeout(_providerTimeout);
    if (res.statusCode != _httpOk) return const [];
    final body = jsonDecode(res.data ?? '');
    if (body is! Map) return const [];
    final ttml = body['ttml'];
    if (ttml is! String || ttml.trim().isEmpty) return const [];

    return parseTtml(ttml);
  } on Object catch (_) {
    return const [];
  }
}

/// LyricsPlus hosts, tried in order: the service runs a primary and a
/// mirror, and a host that is down should not cost the track its karaoke.
const _lyricsPlusHosts = [
  'https://lyricsplus.prjktla.my.id',
  'https://lyricsplus.binimum.org',
];

/// LyricsPlus' `/v2/lyrics/get`: word- and syllable-timed JSON.
Future<List<LyricLine>> fetchLyricsPlus(
  String artist,
  String title,
  String album,
  int durationSec, {
  Dio? dio,
}) async {
  final client = dio ?? _sharedClient;

  Future<List<LyricLine>> attempt(String? source) async {
    for (final host in _lyricsPlusHosts) {
      try {
        final res = await client
            .getUri<String>(
              Uri.parse('$host/v2/lyrics/get').replace(
                queryParameters: {
                  'title': title,
                  'artist': artist,
                  if (album.trim().isNotEmpty) 'album': album.trim(),
                  if (durationSec > 0) 'duration': '$durationSec',
                  'source': ?source,
                },
              ),
              options: Options(headers: {'User-Agent': _lyricsUa}),
            )
            .timeout(_providerTimeout);
        if (res.statusCode != _httpOk) continue;
        final lines = parseLyricsPlusJson(jsonDecode(res.data ?? ''));
        if (lines.isNotEmpty) return lines;
      } on Object catch (_) {
        // Host down or rate-limited: try the mirror.
      }
    }

    return const [];
  }

  final lines = await attempt(null);
  if (lines.isEmpty || lines.any((l) => l.singer != null)) return lines;
  // Its default record for this song may come from a source that never says
  // who sings what (Deezer ships no agents at all). On a duet that is worth
  // one more ask, steered at the sources that do.
  // The guest often appears only in the title ("Godzilla (feat. Juice
  // WRLD)") while the credit is the lead alone, so both count.
  if (!lyricsPlusLooksLikeDuet('$artist $title')) return lines;
  final steered = await attempt(_lyricsPlusSingerSources);
  if (!steered.any((l) => l.singer != null)) return lines;

  // Never trade word timing for the attribution.
  return lyricTimingOf(steered).index >= lyricTimingOf(lines).index
      ? steered
      : lines;
}

/// Sources to steer LyricsPlus at when the answer names no singers: the two
/// whose records carry agents.
const _lyricsPlusSingerSources = 'apple,qq';

/// True when the credit names more than one artist, the only case where a
/// record without agents is worth a second request.
bool lyricsPlusLooksLikeDuet(String artist) =>
    RegExp(r'[,&/]|\bfeat\.?|\bft\.?', caseSensitive: false).hasMatch(artist);

/// KuGou: search, then download the body and decode it.
///
/// KuGou indexes artist first, so the keyword is "artist - title": the
/// other order returns no candidates at all for western tracks. KRC
/// carries a stamp per character or word; the LRC fallback only lines.
Future<List<LyricLine>> fetchKugouLyrics(
  String artist,
  String title,
  int durationSec, {
  Dio? dio,
}) async {
  final client = dio ?? _sharedClient;
  final keyword = artist.trim().isEmpty ? title : '${artist.trim()} - $title';
  final List<({int id, String key, int durationMs})> found;
  try {
    final res = await client
        .getUri<String>(
          Uri.parse('https://lyrics.kugou.com/search').replace(
            queryParameters: {
              'ver': '1',
              'man': 'yes',
              'client': 'pc',
              'keyword': keyword,
              if (durationSec > 0) 'duration': '${durationSec * 1000}',
            },
          ),
          options: Options(headers: {'User-Agent': _lyricsUa}),
        )
        .timeout(_providerTimeout);
    if (res.statusCode != _httpOk) return const [];
    final body = jsonDecode(res.data ?? '');
    if (body is! Map) return const [];
    final candidates = body['candidates'];
    if (candidates is! List) return const [];
    found = [
      for (final c in candidates)
        if (c is Map)
          if (_kugouId(c['id']) case final id?)
            (
              id: id,
              key: c['accesskey'] is String ? c['accesskey'] as String : '',
              durationMs: c['duration'] is num
                  ? (c['duration'] as num).toInt()
                  : 0,
            ),
    ];
  } on Object catch (_) {
    return const [];
  }
  if (found.isEmpty) return const [];
  final chosen = _closestKugou(found, durationSec);
  final krc = await _kugouBody(client, chosen.id, chosen.key, 'krc');
  if (krc != null) {
    final worded = withoutLeadingCredits(
      decodeKrcContent(krc),
      artist: artist,
      title: title,
    );
    if (worded.isNotEmpty) return worded;
  }
  final lrc = await _kugouBody(client, chosen.id, chosen.key, 'lrc');
  if (lrc == null) return const [];
  try {
    return withoutLeadingCredits(
      parseLrc(utf8.decode(base64Decode(lrc.trim()))),
      artist: artist,
      title: title,
    );
  } on Object catch (_) {
    return const [];
  }
}

/// KuGou's lyric id, which the search sends as a string on some deploys and
/// as a number on others.
int? _kugouId(dynamic raw) {
  if (raw is num) return raw.toInt();
  if (raw is String) return int.tryParse(raw.trim());

  return null;
}

/// Picks the candidate nearest the track length. KuGou's durations are
/// unreliable — a 4-minute song can be listed as 30 s — so a candidate is
/// only rejected on length when it reports a plausible one and another
/// candidate is closer; otherwise the first is taken.
({int id, String key, int durationMs}) _closestKugou(
  List<({int id, String key, int durationMs})> found,
  int durationSec,
) {
  final plausible = [
    for (final c in found)
      if (c.durationMs >= _plausibleDurationMs) c,
  ];
  if (durationSec <= 0 || plausible.isEmpty) return found.first;
  plausible.sort((a, b) {
    final da = (a.durationMs ~/ 1000 - durationSec).abs();
    final db = (b.durationMs ~/ 1000 - durationSec).abs();

    return da.compareTo(db);
  });
  final best = plausible.first;

  return (best.durationMs ~/ 1000 - durationSec).abs() <= _durationToleranceSec
      ? best
      : found.first;
}

/// One KuGou download call: the base64 `content` of the requested format.
Future<String?> _kugouBody(
  Dio client,
  int id,
  String accessKey,
  String fmt,
) async {
  try {
    final res = await client
        .getUri<String>(
          Uri.parse('https://lyrics.kugou.com/download').replace(
            queryParameters: {
              'ver': '1',
              'client': 'pc',
              'fmt': fmt,
              'charset': 'utf8',
              'id': '$id',
              'accesskey': accessKey,
            },
          ),
          options: Options(headers: {'User-Agent': _lyricsUa}),
        )
        .timeout(_providerTimeout);
    if (res.statusCode != _httpOk) return null;
    final body = jsonDecode(res.data ?? '');
    if (body is! Map) return null;
    final content = body['content'];

    return content is String && content.trim().isNotEmpty ? content : null;
  } on Object catch (_) {
    return null;
  }
}

/// Unison: a community TTML/LRC store keyed by YouTube id, or by song and
/// artist. Its catalogue is young, so a miss is the common case.
Future<List<LyricLine>> fetchUnisonLyrics(
  String videoId,
  String artist,
  String title,
  int durationSec, {
  Dio? dio,
}) async {
  final client = dio ?? _sharedClient;
  final params = videoId.isNotEmpty
      ? {'v': videoId}
      : {
          'song': title,
          'artist': artist,
          if (durationSec > 0) 'duration': '$durationSec',
        };
  try {
    final res = await client
        .getUri<String>(
          Uri.parse('https://unison.boidu.dev/lyrics')
              .replace(queryParameters: params),
          options: Options(
            headers: {'User-Agent': _lyricsUa, 'Accept': 'application/json'},
          ),
        )
        .timeout(_providerTimeout);
    if (res.statusCode != _httpOk) return const [];
    final body = jsonDecode(res.data ?? '');
    if (body is! Map || body['success'] != true) return const [];
    final data = body['data'];
    if (data is! Map) return const [];
    final lyrics = data['lyrics'];
    if (lyrics is! String || lyrics.trim().isEmpty) return const [];
    final format = data['format'];

    return switch (format is String ? format.toLowerCase() : '') {
      'ttml' => parseTtml(lyrics),
      'lrc' => parseLrc(lyrics),
      _ => _plainLines(lyrics),
    };
  } on Object catch (_) {
    return const [];
  }
}
