// TheAudioDB artist records: the biography that stands in for the
// producers and labels which never meet Wikipedia's notability bar, and
// the wordmark an artist page draws in place of the name.
//
// The public API needs a key in the path, and `123` is the test key its
// own documentation hands out for read-only use. Nothing else in the app
// depends on it, so an artist the database does not have simply leaves the
// panel without an About row and the hero with its name text.

import 'dart:convert' show jsonDecode;

import 'package:dio/dio.dart';

import 'package:nixietube/sys/http_client.dart' show newResilientClient;
import 'package:nixietube/sys/title_match.dart' show normalizeTitle;
import 'package:nixietube/sys/version.dart' show appUserAgent;

/// TheAudioDB root, ending in its public test key.
const theAudioDbApiUrl = 'https://www.theaudiodb.com/api/v1/json/123/';

/// What TheAudioDB knows about one artist.
class AudioDbArtist {
  /// Creates an artist record; every field defaults to empty, which is how
  /// a database that has nothing on the artist is represented.
  const AudioDbArtist({
    this.name = '',
    this.biography = '',
    this.genre = '',
    this.style = '',
    this.formedYear = '',
    this.label = '',
    this.logo = '',
  });

  /// Artist name as TheAudioDB spells it.
  final String name;

  /// The artist's biography as plain text, empty when it has none.
  final String biography;

  /// The database's genre line for the artist.
  final String genre;

  /// The database's style line for the artist.
  final String style;

  /// Year the act formed, as text, empty when the database does not say.
  final String formedYear;

  /// Label the database associates with the artist.
  final String label;

  /// Address of the artist's logo: usually a PNG wordmark cut out of its
  /// background, empty when the database has none.
  final String logo;
}

/// TheAudioDB client: artist biographies.
class TheAudioDbService {
  /// Creates the client; [dio] is the seam a test hands its own client to.
  TheAudioDbService({Dio? dio}) : _dio = dio ?? newResilientClient();

  final Dio _dio;
  final Map<String, AudioDbArtist?> _cache = {};

  static const _timeout = Duration(seconds: 8);
  static const _cacheCap = 100;

  /// Prefix the record cache files MusicBrainz-id answers under, so they
  /// cannot collide with a name.
  static const _mbidKeyPrefix = 'mbid:';

  /// The `Biography:` marker the database puts in front of the text.
  static final _biographyMarker = RegExp(
    r'^Biography:?\s*',
    caseSensitive: false,
  );

  /// The artist named [name], or null when the database has no record of
  /// it or the request fails.
  Future<AudioDbArtist?> lookupArtist(String name) async {
    final clean = name.trim();
    if (clean.isEmpty) return null;
    if (_cache.containsKey(clean)) return _cache[clean];
    final artist = await _fetch('search.php', {'s': clean}, match: clean);
    _remember(clean, artist);

    return artist;
  }

  /// The record for the artist with MusicBrainz id [mbid], or null when the
  /// database has none.
  ///
  /// The id is the identity, so the name check [lookupArtist] needs does not
  /// apply here — but the same database answers both, and this is the query
  /// that cannot land on a tribute band.
  Future<AudioDbArtist?> lookupArtistByMbid(String mbid) async {
    final clean = mbid.trim();
    if (clean.isEmpty) return null;
    final key = _mbidKey(clean);
    if (_cache.containsKey(key)) return _cache[key];
    final artist = await _fetch('artist-mb.php', {'i': clean});
    _remember(key, artist);

    return artist;
  }

  /// GETs [endpoint] and returns the record it answers with, or null.
  /// [match] — the name that was asked for — has to name the record, since
  /// the search is fuzzy and a tribute band's biography on the real artist's
  /// page is worse than none.
  Future<AudioDbArtist?> _fetch(
    String endpoint,
    Map<String, String> query, {
    String match = '',
  }) async {
    final Map<String, dynamic>? body;
    try {
      final res = await _dio
          .get(
            '$theAudioDbApiUrl$endpoint',
            queryParameters: query,
            options: Options(headers: {'User-Agent': appUserAgent}),
          )
          .timeout(_timeout);
      final data = res.data;
      final decoded = data is String ? jsonDecode(data) : data;
      body = decoded is Map ? Map<String, dynamic>.from(decoded) : null;
    } on Object catch (_) {
      return null;
    }
    final artists = body?['artists'];
    if (artists is! List) return null;
    final wanted = normalizeTitle(match);
    for (final raw in artists) {
      if (raw is! Map) continue;
      final parsed = _parse(Map<String, dynamic>.from(raw));
      if (parsed == null) continue;
      if (wanted.isNotEmpty && normalizeTitle(parsed.name) != wanted) continue;

      return parsed;
    }

    return null;
  }

  static String _mbidKey(String mbid) => '$_mbidKeyPrefix$mbid';

  /// Reads one artist record. A biography and a logo come and go
  /// independently — plenty of acts have one and not the other — so the
  /// record only has to name an artist to be worth keeping.
  static AudioDbArtist? _parse(Map<String, dynamic> raw) {
    final name = '${raw['strArtist'] ?? ''}'.trim();
    if (name.isEmpty) return null;

    return AudioDbArtist(
      name: name,
      biography: _clean(raw['strBiographyEN'] ?? raw['strBiography']),
      genre: '${raw['strGenre'] ?? ''}'.trim(),
      style: '${raw['strStyle'] ?? ''}'.trim(),
      formedYear: '${raw['intFormedYear'] ?? ''}'.trim(),
      label: '${raw['strLabel'] ?? ''}'.trim(),
      logo: '${raw['strArtistLogo'] ?? ''}'.trim(),
    );
  }

  /// Collapses the biography's line breaks and drops the `Biography:`
  /// marker the database puts in front of the text.
  static String _clean(Object? raw) {
    final text = '${raw ?? ''}'.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (text.isEmpty) return '';

    return text.replaceFirst(_biographyMarker, '').trim();
  }

  void _remember(String key, AudioDbArtist? artist) {
    if (_cache.length >= _cacheCap && !_cache.containsKey(key)) {
      _cache.remove(_cache.keys.first);
    }
    _cache[key] = artist;
  }
}
