// Deezer's public API: release facts for what MusicBrainz does not have.
//
// No key, no OAuth and no strict rate limit for the read-only endpoints
// used here, which makes it the fallback for a brand-new single that the
// community database has not catalogued yet. Deezer's own genres are
// coarse ("Electro"), so they are only taken when MusicBrainz has none.

import 'dart:convert' show jsonDecode;

import 'package:dio/dio.dart';

import 'package:nixietube/sys/http_client.dart' show newResilientClient;
import 'package:nixietube/sys/title_match.dart' show normalizeTitle;
import 'package:nixietube/sys/version.dart' show appUserAgent;

/// Deezer API root.
const deezerApiUrl = 'https://api.deezer.com/';

/// An album Deezer knows, as the info panels show it.
class DeezerAlbum {
  /// Creates an album record; every field defaults to empty.
  const DeezerAlbum({
    this.id = '',
    this.title = '',
    this.artist = '',
    this.releaseDate = '',
    this.label = '',
    this.genres = const [],
  });

  /// Deezer's album id.
  final String id;

  /// Album title as Deezer spells it.
  final String title;

  /// The album's credited artist.
  final String artist;

  /// Release date as `YYYY-MM-DD`, empty when Deezer does not date it.
  final String releaseDate;

  /// Label that released it, empty when Deezer does not name one.
  final String label;

  /// The album's genres, coarsest first — Deezer keeps a handful of them
  /// for a whole catalogue.
  final List<String> genres;
}

/// Deezer client: album lookups by artist and title.
class DeezerService {
  /// Creates the client; [dio] is the seam a test hands its own client to.
  DeezerService({Dio? dio}) : _dio = dio ?? newResilientClient();

  final Dio _dio;
  final Map<String, DeezerAlbum?> _cache = {};

  static const _timeout = Duration(seconds: 8);
  static const _searchLimit = 5;
  static const _cacheCap = 100;

  /// Genres an album carries before it stops: Deezer's list is short and
  /// broad, so a couple of names is all it is worth showing.
  static const _genreCap = 3;

  /// The album named [album] by [artist], or null when Deezer has no match
  /// or the request fails.
  Future<DeezerAlbum?> lookupAlbum(String artist, String album) async {
    final cleanArtist = artist.trim();
    final cleanAlbum = album.trim();
    if (cleanArtist.isEmpty || cleanAlbum.isEmpty) return null;
    final key =
        'album|${cleanArtist.toLowerCase()}|${cleanAlbum.toLowerCase()}';
    if (_cache.containsKey(key)) return _cache[key];
    final hits = await _search(
      'album',
      'artist:"${_escape(cleanArtist)}" album:"${_escape(cleanAlbum)}"',
    );
    final wanted = normalizeTitle(cleanAlbum);
    String id = '';
    for (final hit in hits) {
      final title = normalizeTitle('${hit['title'] ?? ''}');
      if (title != wanted) continue;
      id = '${hit['id'] ?? ''}'.trim();
      if (id.isNotEmpty) break;
    }
    final found = id.isEmpty ? null : await _albumDetail(id);
    _remember(key, found);

    return found;
  }

  /// The album a track named [title] by [artist] belongs to, or null when
  /// Deezer has no match. Used for the release context of a track whose
  /// recording MusicBrainz does not know.
  Future<DeezerAlbum?> albumForTrack(String artist, String title) async {
    final cleanArtist = artist.trim();
    final cleanTitle = title.trim();
    if (cleanArtist.isEmpty || cleanTitle.isEmpty) return null;
    final key =
        'track|${cleanArtist.toLowerCase()}|${cleanTitle.toLowerCase()}';
    if (_cache.containsKey(key)) return _cache[key];
    final hits = await _search(
      'track',
      'artist:"${_escape(cleanArtist)}" track:"${_escape(cleanTitle)}"',
    );
    final wanted = normalizeTitle(cleanTitle);
    final wantedArtist = normalizeTitle(cleanArtist);
    String albumId = '';
    for (final hit in hits) {
      if (normalizeTitle('${hit['title'] ?? ''}') != wanted) continue;
      final owner = hit['artist'];
      if (owner is Map &&
          normalizeTitle('${owner['name'] ?? ''}') != wantedArtist) {
        continue;
      }
      final album = hit['album'];
      albumId = album is Map ? '${album['id'] ?? ''}'.trim() : '';
      if (albumId.isNotEmpty) break;
    }
    final found = albumId.isEmpty ? null : await _albumDetail(albumId);
    _remember(key, found);

    return found;
  }

  /// Searches Deezer's [kind] endpoint (`album` or `track`) and returns the
  /// raw hits, empty on a failure or an error body.
  Future<List<Map<String, dynamic>>> _search(String kind, String query) async {
    final body = await _get(
      'search/$kind',
      {'q': query, 'limit': '$_searchLimit'},
    );
    final data = body?['data'];
    if (data is! List) return const [];
    final hits = <Map<String, dynamic>>[];
    for (final raw in data) {
      if (raw is! Map) continue;
      hits.add(Map<String, dynamic>.from(raw));
    }

    return hits;
  }

  /// Reads one album's release facts.
  Future<DeezerAlbum?> _albumDetail(String id) async {
    final body = await _get('album/$id');
    if (body == null) return null;
    final title = '${body['title'] ?? ''}'.trim();
    if (title.isEmpty) return null;
    final artist = body['artist'];
    final genres = <String>[];
    final rawGenres = body['genres'];
    if (rawGenres is Map) {
      final list = rawGenres['data'];
      if (list is List) {
        for (final raw in list) {
          if (raw is! Map) continue;
          final name = '${raw['name'] ?? ''}'.trim();
          if (name.isNotEmpty && !genres.contains(name)) genres.add(name);
        }
      }
    }

    return DeezerAlbum(
      id: id,
      title: title,
      artist: artist is Map ? '${artist['name'] ?? ''}'.trim() : '',
      releaseDate: '${body['release_date'] ?? ''}'.trim(),
      label: '${body['label'] ?? ''}'.trim(),
      genres: genres.take(_genreCap).toList(),
    );
  }

  /// GETs [path] under the API root and returns the decoded body, or null
  /// on a failure or an error body (Deezer answers 200 with `error`).
  Future<Map<String, dynamic>?> _get(
    String path, [
    Map<String, String>? query,
  ]) async {
    try {
      final res = await _dio
          .get(
            '$deezerApiUrl$path',
            queryParameters: query,
            options: Options(headers: {'User-Agent': appUserAgent}),
          )
          .timeout(_timeout);
      final data = res.data;
      final decoded = data is String ? jsonDecode(data) : data;
      if (decoded is! Map) return null;
      final body = Map<String, dynamic>.from(decoded);
      if (body['error'] != null) return null;

      return body;
    } on Object catch (_) {
      return null;
    }
  }

  /// Escapes the quotes a Deezer field query would otherwise end on.
  static String _escape(String value) => value.replaceAll('"', r'\"');

  void _remember(String key, DeezerAlbum? album) {
    if (_cache.length >= _cacheCap && !_cache.containsKey(key)) {
      _cache.remove(_cache.keys.first);
    }
    _cache[key] = album;
  }
}
