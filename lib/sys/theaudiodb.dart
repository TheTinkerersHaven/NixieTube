// TheAudioDB artist biographies: the fallback for the producers and
// labels that never meet Wikipedia's notability bar.
//
// The public API needs a key in the path, and `123` is the test key its
// own documentation hands out for read-only use. Nothing else in the app
// depends on it, so a biography that the database does not have simply
// leaves the panel without an About row.

import 'dart:convert' show jsonDecode;

import 'package:dio/dio.dart';

import 'package:nixietube/sys/http_client.dart' show newResilientClient;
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
}

/// TheAudioDB client: artist biographies.
class TheAudioDbService {
  /// Creates the client; [dio] is the seam a test hands its own client to.
  TheAudioDbService({Dio? dio}) : _dio = dio ?? newResilientClient();

  final Dio _dio;
  final Map<String, AudioDbArtist?> _cache = {};

  static const _timeout = Duration(seconds: 8);
  static const _cacheCap = 100;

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
    final Map<String, dynamic>? body;
    try {
      final res = await _dio
          .get(
            '${theAudioDbApiUrl}search.php',
            queryParameters: {'s': clean},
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
    AudioDbArtist? artist;
    if (artists is List) {
      for (final raw in artists) {
        if (raw is! Map) continue;
        final parsed = _parse(Map<String, dynamic>.from(raw));
        if (parsed == null) continue;
        artist = parsed;
        break;
      }
    }
    _remember(clean, artist);

    return artist;
  }

  /// Reads one artist record; without a biography it is of no use here.
  static AudioDbArtist? _parse(Map<String, dynamic> raw) {
    final biography = _clean(raw['strBiographyEN'] ?? raw['strBiography']);
    if (biography.isEmpty) return null;

    return AudioDbArtist(
      name: '${raw['strArtist'] ?? ''}'.trim(),
      biography: biography,
      genre: '${raw['strGenre'] ?? ''}'.trim(),
      style: '${raw['strStyle'] ?? ''}'.trim(),
      formedYear: '${raw['intFormedYear'] ?? ''}'.trim(),
      label: '${raw['strLabel'] ?? ''}'.trim(),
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
