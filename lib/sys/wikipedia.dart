// Wikipedia article summaries and lookup.
//
// The REST summary endpoint answers with the article's lead section as
// plain text plus a thumbnail, so no wiki markup has to be stripped. The
// action API is used for the two things the summary endpoint cannot do:
// finding an article by words, and following a Wikidata entity to its
// English article. Neither needs a key; both want a descriptive
// User-Agent.

import 'dart:convert' show jsonDecode;

import 'package:dio/dio.dart';

import 'package:nixietube/sys/http_client.dart' show newResilientClient;
import 'package:nixietube/sys/title_match.dart' show normalizeTitle;
import 'package:nixietube/sys/version.dart' show appUserAgent;

/// Wikipedia REST root: `summary/{title}` answers with the article's lead.
const wikipediaSummaryUrl =
    'https://en.wikipedia.org/api/rest_v1/page/summary/';

/// MediaWiki action API, for the search that finds an article by words.
const wikipediaApiUrl = 'https://en.wikipedia.org/w/api.php';

/// Wikidata's action API, for the English article of an entity and the logo
/// it declares.
const wikidataApiUrl = 'https://www.wikidata.org/w/api.php';

/// Width a Wikidata logo is asked for, in pixels. The artist hero draws a
/// wordmark at most 388 dp wide, so this covers it on a 2x screen without
/// paying for a press kit's full size.
const wikipediaLogoWidthPx = 800;

/// The lead section of one Wikipedia article.
class WikipediaSummary {
  /// Creates a summary; every field defaults to empty, which is how an
  /// article that answered with nothing is represented.
  const WikipediaSummary({
    this.title = '',
    this.extract = '',
    this.url = '',
    this.description = '',
  });

  /// The article's title as Wikipedia spells it.
  final String title;

  /// The article's lead section as plain text.
  final String extract;

  /// The article's address in a desktop browser.
  final String url;

  /// Wikipedia's one-line description of the subject ("English pop rock
  /// band", "Calendar year"), empty when the article declares none.
  final String description;

  /// The descriptions a period article carries. It is the field Wikipedia's
  /// own search reads, and some period pages leave it empty, which is why
  /// the lead is read as well.
  static final _timeSpanDescription = RegExp(
    r'\b(calendar year|common year|leap year|year|decade|century|millennium)\b',
  );

  /// How a bare year's lead opens: "1991 was a common year starting on
  /// Tuesday…".
  static final _timeSpanExtract = RegExp(r'\bwas a (common|leap) year\b');

  /// Descriptions a page about a name carries: "Name list", "German
  /// masculine given name", "surname".
  static final _nameDescription = RegExp(
    r'\b(given name|first name|middle name|family name|surname|last name|'
    r'name list|personal name)\b',
    caseSensitive: false,
  );

  /// Leads that introduce a name rather than a person: "Conrad is a German
  /// masculine given name and a surname."
  static final _nameExtract = RegExp(
    r'\bis a .{0,40}\b(given name|first name|family name|surname|'
    r'last name)\b',
    caseSensitive: false,
  );

  /// Descriptions that clearly mark a song, album, film, book, or other
  /// non-artist work/concept so searching for an artist like "Original Sin"
  /// never returns Elton John's song of the same name.
  static final _nonArtistDescription = RegExp(
    r'\b(song|single|track|ballad|hymn|composition|instrumental|'
    'album|studio album|live album|compilation album|soundtrack album|'
    'mixtape|extended play|ep|music video|record label|'
    'film|movie|documentary|television series|tv series|episode|'
    'novel|book|poem|play|video game|comic|manga|franchise|'
    'doctrine|theology|theological|concept|phrase|idiom|expression|'
    'city|town|village|county|district|island|mountain|river|lake|'
    'species|genus|plant|animal|software|company|corporation|'
    r'organization|holiday|sport)\b',
    caseSensitive: false,
  );

  /// Opening sentences introducing a song, album, or other non-artist work.
  /// Stops before relative-clause words (`who`/`whose`/`which`/`that`) and
  /// caps modifiers so `"is a producer whose debut album…"` never matches.
  static final _nonArtistExtract = RegExp(
    r'^.{0,120}\b(?:is|was)\s+(?:a|an|the)\s+'
    r"(?:(?!\b(?:who|whose|which|that)\b)[a-z0-9\-']+\s+){0,4}"
    '(?:song|single|track|ballad|hymn|composition|instrumental|'
    'album|mixtape|extended play|ep|soundtrack|music video|record label|'
    'film|movie|documentary|novel|book|video game|'
    r'television series|tv series|episode|doctrine)\b',
    caseSensitive: false,
  );

  /// Words that mark a Wikipedia article as being about a musical act or
  /// recording artist (checked on unlinked artist searches).
  static final _artistRole = RegExp(
    r'\b(musician|singer|songwriter|singer-songwriter|rapper|vocalist|'
    'band|duo|trio|quartet|quintet|ensemble|orchestra|choir|supergroup|'
    'collective|producer|record producer|dj|disc jockey|deejay|composer|'
    'lyricist|multi-instrumentalist|instrumentalist|guitarist|bassist|'
    'drummer|pianist|keyboardist|violinist|saxophonist|trumpeter|cellist|'
    'beatmaker|emcee|mc|frontman|recording artist|music artist|'
    'musical artist|musical act|musical project|music project|music duo|'
    r'music group|music collective|boy band|girl group)\b',
    caseSensitive: false,
  );

  /// Maximum length of the opening sentence inspected for subject type.
  static const _leadSentenceLimit = 220;

  /// True when the article describes a stretch of time rather than a
  /// subject: a calendar year, a decade, a century.
  ///
  /// An artist who took a year for a name ("1991") would otherwise be
  /// handed that year's history as their biography.
  bool get isAboutATimeSpan =>
      _timeSpanDescription.hasMatch(description.toLowerCase()) ||
      _timeSpanExtract.hasMatch(extract);

  /// True when the article describes a name rather than a subject: a
  /// given-name list or a surname page.
  ///
  /// An artist named after a common first name ("Conrad") would otherwise
  /// be handed the name's etymology as their biography.
  bool get isAboutAName =>
      _nameDescription.hasMatch(description) || _nameExtract.hasMatch(extract);

  /// True when the article describes a song, album, film, book, doctrine, or
  /// other non-artist subject.
  bool get isAboutANonArtist {
    final lead = _leadClause(extract);

    return _nonArtistDescription.hasMatch(description) ||
        _nonArtistExtract.hasMatch(lead);
  }

  /// True when the article describes a musician, band, producer, DJ, or other
  /// musical act — and is not a year, name, song, album, or unrelated work.
  bool get isAboutAnArtist {
    if (isAboutATimeSpan || isAboutAName || isAboutANonArtist) return false;
    final lead = _leadClause(extract);

    return _artistRole.hasMatch(description) || _artistRole.hasMatch(lead);
  }

  static String _leadClause(String text) {
    final capped = text.length > _leadSentenceLimit
        ? text.substring(0, _leadSentenceLimit)
        : text;
    final dot = capped.indexOf('. ');

    return dot > 0 ? capped.substring(0, dot) : capped;
  }
}

/// Wikipedia client: article summaries and the searches that find them.
class WikipediaService {
  /// Creates the client; [dio] is the seam a test hands its own client to.
  WikipediaService({Dio? dio}) : _dio = dio ?? newResilientClient();

  final Dio _dio;

  /// Answers by article title, misses included, so a page Wikipedia does
  /// not have is not asked for twice.
  final Map<String, WikipediaSummary?> _cache = {};

  /// Logo addresses by Wikidata entity, misses included.
  final Map<String, String> _logos = {};

  static const _timeout = Duration(seconds: 8);
  static const _searchLimit = 5;
  static const _cacheCap = 100;

  /// A page that lists many subjects instead of being about one. The summary
  /// endpoint follows redirects silently, so a title can land on a list of
  /// artists/records and hand back that list's lead as if it were a biography.
  static final _listTitle = RegExp(r'^lists? of\b', caseSensitive: false);

  /// The status a page that exists answers with.
  static const _okStatus = 200;

  /// The lead section of the article titled [title], or null when there is
  /// no such article (or it is a disambiguation page, which says nothing).
  Future<WikipediaSummary?> summary(String title) async {
    final clean = title.trim();
    if (clean.isEmpty) return null;
    if (_cache.containsKey(clean)) return _cache[clean];
    final body = await _get(
      '$wikipediaSummaryUrl${Uri.encodeComponent(clean.replaceAll(' ', '_'))}',
    );
    final summary = _parseSummary(body);
    if (summary != null &&
        !_sameTitle(clean, summary.title) &&
        _isListTitle(summary.title)) {
      // The endpoint followed a redirect to a list of subjects ("Bad
      // Computer" redirects to the list of Monstercat artists). That lead
      // is not an article about the requested title, so answer nothing and
      // let the caller search or fall back to the database.
      _remember(clean, null);

      return null;
    }
    _remember(clean, summary);

    return summary;
  }

  /// The article a MusicBrainz `wikipedia` relation points at, or null when
  /// the link is not an English article.
  Future<WikipediaSummary?> summaryForUrl(String url) async {
    final title = englishArticleTitle(url);
    if (title.isEmpty) return null;

    return summary(title);
  }

  /// The English article for the Wikidata entity [qid], or null when the
  /// entity has no English article.
  Future<WikipediaSummary?> summaryForWikidata(String qid) async {
    final clean = qid.trim();
    if (clean.isEmpty) return null;
    final body = await _get(wikidataApiUrl, {
      'action': 'wbgetentities',
      'ids': clean,
      'props': 'sitelinks',
      'sitefilter': 'enwiki',
      'format': 'json',
    });
    final entities = body?['entities'];
    if (entities is! Map) return null;
    final entity = entities[clean];
    if (entity is! Map) return null;
    final sitelinks = entity['sitelinks'];
    if (sitelinks is! Map) return null;
    final enwiki = sitelinks['enwiki'];
    if (enwiki is! Map) return null;
    final title = '${enwiki['title'] ?? ''}'.trim();
    if (title.isEmpty) return null;

    return summary(title);
  }

  /// The logo the Wikidata entity [qid] declares in `P154`, as an address
  /// ready to fetch: Commons rasterises a vector wordmark into a PNG of
  /// [wikipediaLogoWidthPx] pixels, so an SVG press-kit mark arrives as
  /// something the artwork store can cut out. Empty when the entity declares
  /// no logo.
  Future<String> logoUrl(String qid) async {
    final clean = qid.trim();
    if (clean.isEmpty) return '';
    final cached = _logos[clean];
    if (cached != null) return cached;
    final body = await _get(wikidataApiUrl, {
      'action': 'wbgetclaims',
      'entity': clean,
      'property': 'P154',
      'format': 'json',
    });
    final claims = body?['claims'];
    var url = '';
    if (claims is Map) {
      final statements = claims['P154'];
      if (statements is List) {
        for (final statement in statements) {
          if (statement is! Map) continue;
          final snak = statement['mainsnak'];
          if (snak is! Map) continue;
          final value = snak['datavalue'];
          if (value is! Map) continue;
          final file = '${value['value'] ?? ''}'.trim();
          if (file.isEmpty) continue;
          url = commonsFilePath(file);
          break;
        }
      }
    }
    _rememberLogo(clean, url);

    return url;
  }

  /// The address Commons serves [file] at, rasterized to [width] pixels
  /// wide — PNG, WebP or an SVG turned into a PNG, whichever the file is.
  static String commonsFilePath(
    String file, {
    int width = wikipediaLogoWidthPx,
  }) =>
      'https://commons.wikimedia.org/wiki/Special:FilePath/'
      '${Uri.encodeComponent(file)}?width=$width';

  /// Searches Wikipedia for [query] and returns the best article title, or
  /// null when no hit names what was asked for. [mustMention] rejects a hit
  /// whose title does not contain it, which is how a search for a niche
  /// album avoids answering with an unrelated article.
  ///
  /// [exactTitle] is stricter: the hit has to *be* the subject — the same
  /// title, or the subject with a disambiguator of its own ("1991
  /// (rapper)") — rather than a page that merely carries its words. An
  /// artist named after a year is the case that needs it: "1991 musician"
  /// answers "1991 in film" first, whose title contains the name without
  /// being about it.
  Future<String?> searchTitle(
    String query, {
    String mustMention = '',
    bool exactTitle = false,
  }) async {
    final titles = await searchTitles(
      query,
      mustMention: mustMention,
      exactTitle: exactTitle,
    );

    return titles.isEmpty ? null : titles.first;
  }

  /// Searches Wikipedia for [query] and returns all matching article titles
  /// in search rank order so callers can skip wrong-subject hits (for example
  /// skipping a song titled "Original Sin" to reach "Original Sin (DJ)").
  Future<List<String>> searchTitles(
    String query, {
    String mustMention = '',
    bool exactTitle = false,
  }) async {
    final clean = query.trim();
    if (clean.isEmpty) return const [];
    final body = await _get(wikipediaApiUrl, {
      'action': 'query',
      'list': 'search',
      'srsearch': clean,
      'srlimit': '$_searchLimit',
      'srnamespace': '0',
      'format': 'json',
    });
    final result = body?['query'];
    if (result is! Map) return const [];
    final hits = result['search'];
    if (hits is! List) return const [];
    final wanted = normalizeTitle(mustMention);
    final matches = <String>[];
    for (final hit in hits) {
      if (hit is! Map) continue;
      final title = '${hit['title'] ?? ''}'.trim();
      if (title.isEmpty) continue;
      if (exactTitle) {
        if (namesTheSubject(title, wanted)) matches.add(title);
        continue;
      }
      if (wanted.isEmpty || normalizeTitle(title).contains(wanted)) {
        matches.add(title);
      }
    }

    return matches;
  }

  /// True when [title] is the subject [wanted] itself — the same title, or
  /// the subject with a parenthesised tag of its own ("1991 (rapper)") —
  /// rather than a page that carries its words ("1991 in film", "1991
  /// Soviet coup attempt"). [wanted] is already normalized.
  static bool namesTheSubject(String title, String wanted) {
    if (wanted.isEmpty) return false;
    final clean = title.trim();
    if (normalizeTitle(clean) == wanted) return true;
    if (!clean.endsWith(')')) return false;
    final open = clean.indexOf('(');
    if (open <= 0) return false;

    return normalizeTitle(clean.substring(0, open)) == wanted;
  }

  /// The article title inside an English Wikipedia address, or empty when
  /// [url] is not one. `https://en.wikipedia.org/wiki/Porter_Robinson`
  /// answers `Porter Robinson`.
  static String englishArticleTitle(String url) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null) return '';
    if (uri.host != 'en.wikipedia.org') return '';
    const wikiPrefix = '/wiki/';
    if (!uri.path.startsWith(wikiPrefix)) return '';
    final slug = uri.path.substring(wikiPrefix.length);
    if (slug.isEmpty) return '';

    return Uri.decodeComponent(slug).replaceAll('_', ' ');
  }

  /// True when [title] names a list page rather than a subject.
  static bool _isListTitle(String title) => _listTitle.hasMatch(title.trim());

  /// True when [requested] and [actual] are the same article, ignoring case
  /// and punctuation the way the rest of the lookup does.
  static bool _sameTitle(String requested, String actual) =>
      normalizeTitle(requested) == normalizeTitle(actual);

  /// Reads one summary answer, or null when it holds no text.
  static WikipediaSummary? _parseSummary(Map<String, dynamic>? body) {
    if (body == null) return null;
    // A disambiguation page lists titles; it says nothing about the artist.
    if ('${body['type'] ?? ''}' == 'disambiguation') return null;
    final extract = '${body['extract'] ?? ''}'.trim();
    if (extract.isEmpty) return null;
    final urls = body['content_urls'];
    var url = '';
    if (urls is Map) {
      final desktop = urls['desktop'];
      if (desktop is Map) url = '${desktop['page'] ?? ''}'.trim();
    }

    return WikipediaSummary(
      title: '${body['title'] ?? ''}'.trim(),
      extract: extract,
      url: url,
      description: '${body['description'] ?? ''}'.trim(),
    );
  }

  /// GETs [url] and returns the decoded JSON body, or null on a failure or
  /// an error status.
  Future<Map<String, dynamic>?> _get(
    String url, [
    Map<String, String>? query,
  ]) async {
    try {
      final res = await _dio
          .get(
            url,
            queryParameters: query,
            options: Options(headers: {'User-Agent': appUserAgent}),
          )
          .timeout(_timeout);
      if (res.statusCode != _okStatus) return null;
      final data = res.data;
      final decoded = data is String ? jsonDecode(data) : data;

      return decoded is Map ? Map<String, dynamic>.from(decoded) : null;
    } on Object catch (_) {
      return null;
    }
  }

  void _remember(String key, WikipediaSummary? summary) {
    if (_cache.length >= _cacheCap && !_cache.containsKey(key)) {
      _cache.remove(_cache.keys.first);
    }
    _cache[key] = summary;
  }

  /// Stores one logo address under the same cap as the summaries: a long
  /// session would otherwise keep one entry per artist ever looked up.
  void _rememberLogo(String key, String url) {
    if (_logos.length >= _cacheCap && !_logos.containsKey(key)) {
      _logos.remove(_logos.keys.first);
    }
    _logos[key] = url;
  }
}
