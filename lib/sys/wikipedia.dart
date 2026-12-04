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

/// Wikidata's action API, for the English article of an entity.
const wikidataApiUrl = 'https://www.wikidata.org/w/api.php';

/// The lead section of one Wikipedia article.
class WikipediaSummary {
  /// Creates a summary; every field defaults to empty, which is how an
  /// article that answered with nothing is represented.
  const WikipediaSummary({
    this.title = '',
    this.extract = '',
    this.url = '',
    this.thumbnail = '',
  });

  /// The article's title as Wikipedia spells it.
  final String title;

  /// The article's lead section as plain text.
  final String extract;

  /// The article's address in a desktop browser.
  final String url;

  /// Lead image, empty when the article has none.
  final String thumbnail;
}

/// Wikipedia client: article summaries and the searches that find them.
class WikipediaService {
  /// Creates the client; [dio] is the seam a test hands its own client to.
  WikipediaService({Dio? dio}) : _dio = dio ?? newResilientClient();

  final Dio _dio;

  /// Answers by article title, misses included, so a page Wikipedia does
  /// not have is not asked for twice.
  final Map<String, WikipediaSummary?> _cache = {};

  static const _timeout = Duration(seconds: 8);
  static const _searchLimit = 5;
  static const _cacheCap = 100;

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

  /// Searches Wikipedia for [query] and returns the best article title, or
  /// null when no hit names what was asked for. [mustMention] rejects a hit
  /// whose title does not contain it, which is how a search for a niche
  /// album avoids answering with an unrelated article.
  Future<String?> searchTitle(String query, {String mustMention = ''}) async {
    final clean = query.trim();
    if (clean.isEmpty) return null;
    final body = await _get(wikipediaApiUrl, {
      'action': 'query',
      'list': 'search',
      'srsearch': clean,
      'srlimit': '$_searchLimit',
      'srnamespace': '0',
      'format': 'json',
    });
    final result = body?['query'];
    if (result is! Map) return null;
    final hits = result['search'];
    if (hits is! List) return null;
    final wanted = normalizeTitle(mustMention);
    for (final hit in hits) {
      if (hit is! Map) continue;
      final title = '${hit['title'] ?? ''}'.trim();
      if (title.isEmpty) continue;
      if (wanted.isEmpty || normalizeTitle(title).contains(wanted)) {
        return title;
      }
    }

    return null;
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
    final thumbnail = body['thumbnail'];
    final image = thumbnail is Map ? '${thumbnail['source'] ?? ''}'.trim() : '';

    return WikipediaSummary(
      title: '${body['title'] ?? ''}'.trim(),
      extract: extract,
      url: url,
      thumbnail: image,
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
}
