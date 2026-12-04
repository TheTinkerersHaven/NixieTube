// MusicBrainz metadata lookups: the release facts the album info panel
// shows, and the recording/artist pair the song info panel is assembled
// from.
//
// The public web service needs no auth, but it does require a descriptive
// User-Agent and asks clients to stay at one request a second, so every
// call waits its turn in [MusicBrainzService]'s gate and every answer is
// cached per lookup: a cold panel costs two requests, a repeat costs none.

import 'dart:async' show Completer;
import 'dart:convert' show jsonDecode;

import 'package:dio/dio.dart';

import 'package:nixietube/sys/http_client.dart' show newResilientClient;
import 'package:nixietube/sys/title_match.dart' show normalizeTitle;
import 'package:nixietube/sys/version.dart' show appUserAgent;

/// MusicBrainz web-service root.
const musicBrainzApiUrl = 'https://musicbrainz.org/ws/2/';

/// Spacing MusicBrainz asks for between requests from one client: a
/// sustained one a second, so the gate leaves a little margin on top.
const musicBrainzMinInterval = Duration(milliseconds: 1100);

/// A release looked up by artist and title.
class MusicBrainzRelease {
  /// Creates a release record; every field defaults to empty, which is how
  /// a lookup that answered nothing is represented.
  const MusicBrainzRelease({
    this.title = '',
    this.date = '',
    this.country = '',
    this.label = '',
    this.primaryType = '',
    this.secondaryTypes = const [],
    this.disambiguation = '',
    this.mbid = '',
  });

  /// Reads a release back from [toJson].
  factory MusicBrainzRelease.fromJson(Map<dynamic, dynamic> json) {
    final secondary = json['secondaryTypes'];

    return MusicBrainzRelease(
      title: '${json['title'] ?? ''}',
      date: '${json['date'] ?? ''}',
      country: '${json['country'] ?? ''}',
      label: '${json['label'] ?? ''}',
      primaryType: '${json['primaryType'] ?? ''}',
      secondaryTypes: secondary is List
          ? [for (final t in secondary) '$t']
          : const [],
      disambiguation: '${json['disambiguation'] ?? ''}',
      mbid: '${json['mbid'] ?? ''}',
    );
  }

  /// Release title as MusicBrainz writes it.
  final String title;

  /// Release date as MusicBrainz reports it: `YYYY`, `YYYY-MM` or
  /// `YYYY-MM-DD`.
  final String date;

  /// Country the release was issued in, as a MusicBrainz area code.
  final String country;

  /// Label that released it, joined when the answer names several.
  final String label;

  /// Release group's primary type — Album, Single, EP, Broadcast.
  final String primaryType;

  /// Further types of the same release group, such as Compilation.
  final List<String> secondaryTypes;

  /// The comment MusicBrainz attaches to tell two similar releases apart.
  final String disambiguation;

  /// MusicBrainz identifier of the release.
  final String mbid;

  /// The release as a JSON map, for the on-disk metadata cache.
  Map<String, Object?> toJson() => {
    'title': title,
    'date': date,
    'country': country,
    'label': label,
    'primaryType': primaryType,
    'secondaryTypes': secondaryTypes,
    'disambiguation': disambiguation,
    'mbid': mbid,
  };
}

/// A recording (one song performance) matched to a MusicBrainz id.
class MusicBrainzRecording {
  /// Creates a recording record; every field defaults to empty.
  const MusicBrainzRecording({
    this.mbid = '',
    this.title = '',
    this.artistMbid = '',
    this.artistName = '',
    this.genres = const [],
    this.firstReleaseDate = '',
    this.release,
  });

  /// MusicBrainz identifier of the recording.
  final String mbid;

  /// Recording title as MusicBrainz writes it.
  final String title;

  /// MusicBrainz identifier of the credited artist.
  final String artistMbid;

  /// Name of the credited artist.
  final String artistName;

  /// Genres and folksonomy tags attached to the recording, most-voted
  /// first; usually empty, because recordings carry far fewer tags than
  /// the artist does.
  final List<String> genres;

  /// Earliest date the recording appeared on a release, empty when no
  /// release is dated.
  final String firstReleaseDate;

  /// The earliest release the recording appears on, or null when the
  /// search answer carried none.
  final MusicBrainzRelease? release;
}

/// An artist looked up by name or id.
class MusicBrainzArtist {
  /// Creates an artist record; every field defaults to empty.
  const MusicBrainzArtist({
    this.mbid = '',
    this.name = '',
    this.genres = const [],
    this.wikipedia = '',
    this.wikidata = '',
  });

  /// MusicBrainz identifier of the artist.
  final String mbid;

  /// Artist name as MusicBrainz writes it.
  final String name;

  /// Genres and tags the community attached to the artist, most-voted
  /// first and de-duplicated.
  final List<String> genres;

  /// English Wikipedia article title from the artist's url relations, or
  /// empty when MusicBrainz links none.
  final String wikipedia;

  /// Wikidata entity id from the artist's url relations, or empty.
  final String wikidata;
}

/// MusicBrainz client: release, recording and artist metadata.
class MusicBrainzService {
  /// Creates the client.
  ///
  /// [dio] is the seam a test hands its own client to. [minInterval] is how
  /// long one call waits for the previous one: the live service asks for a
  /// second between requests, so tests that do not care pass
  /// [Duration.zero].
  MusicBrainzService({
    Dio? dio,
    this.minInterval = musicBrainzMinInterval,
  }) : _dio = dio ?? newResilientClient();

  /// How long one request waits for the previous one: the live service asks
  /// for a second between calls from a client.
  final Duration minInterval;

  final Dio _dio;
  final Map<String, MusicBrainzRelease> _cache = {};
  final Map<String, MusicBrainzRecording> _recordings = {};
  final Map<String, MusicBrainzArtist> _artists = {};

  /// Monotonic clock the gate measures its spacing against.
  final Stopwatch _clock = Stopwatch()..start();

  /// Tail of the request queue; each call awaits the turn before its own.
  Future<void> _queue = Future<void>.value();

  /// When the last request went out, null until the first one does.
  int? _lastTurnMs;

  static const _cacheCap = 100;
  static const _timeout = Duration(seconds: 8);

  /// Score a release earns when its date starts with the year the album page
  /// reported: enough to outrank a matching title (+2).
  static const _yearMatchScore = 4;

  /// How many search hits one lookup considers.
  static const _searchLimit = 5;

  /// Scores a recording search hit can earn; a hit has to clear
  /// [_minRecordingScore] to be shown, so a same-titled song by a
  /// different act never answers for this one.
  static const _exactTitleScore = 6;
  static const _partialTitleScore = 3;
  static const _exactArtistScore = 2;
  static const _closeDurationScore = 2;
  static const _nearDurationScore = 1;
  static const _minRecordingScore = 5;

  /// How far a hit's length may sit from the playing length the app knows
  /// and still count as the same recording, in seconds.
  static const _closeDurationSec = 5;
  static const _nearDurationSec = 15;

  /// Miliseconds in a second: MusicBrainz reports lengths in milliseconds.
  static const _msPerSec = 1000;

  /// Genres a lookup carries before it stops: the panels show a line of
  /// them, not the whole folksonomy.
  static const _genreCap = 8;

  /// A tag that is only a four-digit year.
  static final _yearOnly = RegExp(r'^\d{4}$');

  /// Looks up [album] by [artist] and returns the best release match, or
  /// null when nothing matches or the request fails. [year] (the year the
  /// album page reported) breaks ties between editions.
  Future<MusicBrainzRelease?> lookupRelease(
    String artist,
    String album, {
    String? year,
  }) async {
    final cleanArtist = artist.trim();
    final cleanAlbum = album.trim();
    final cleanYear = year?.trim() ?? '';
    if (cleanArtist.isEmpty || cleanAlbum.isEmpty) return null;
    final key =
        '${cleanArtist.toLowerCase()}|${cleanAlbum.toLowerCase()}|$cleanYear';
    final cached = _cache[key];
    if (cached != null) return cached;

    final data = await _get('release/', {
      'query':
          'release:"${_escape(cleanAlbum)}" AND artist:"${_escape(cleanArtist)}"',
      'limit': '$_searchLimit',
    });
    final releases = data?['releases'];
    if (releases is! List) return null;

    MusicBrainzRelease? best;
    var bestScore = -1;
    for (final raw in releases) {
      if (raw is! Map) continue;
      final map = Map<String, dynamic>.from(raw);
      final release = _parse(map);
      if (release == null) continue;
      var score = 0;
      final title = _string(map['title'])?.toLowerCase() ?? '';
      if (title == cleanAlbum.toLowerCase()) score += 2;
      if (cleanYear.isNotEmpty && release.date.startsWith(cleanYear)) {
        score += _yearMatchScore;
      }
      // Prefer the earliest date when scores tie, so a plain album page
      // lands on the original release rather than a later reissue.
      if (best == null ||
          score > bestScore ||
          (score == bestScore && _earlier(release.date, best.date))) {
        best = release;
        bestScore = score;
      }
    }
    if (best == null) return null;
    _rememberIn(_cache, key, best);

    return best;
  }

  /// Looks [title] up by [artist] and returns the closest recording, or
  /// null when nothing is close enough. [durationSec] — the playing length
  /// the app knows — tells a studio cut from a live or radio edit.
  Future<MusicBrainzRecording?> lookupRecording(
    String artist,
    String title, {
    int durationSec = 0,
  }) async {
    final cleanArtist = artist.trim();
    final cleanTitle = title.trim();
    if (cleanArtist.isEmpty || cleanTitle.isEmpty) return null;
    final key = '${cleanArtist.toLowerCase()}|${cleanTitle.toLowerCase()}';
    final cached = _recordings[key];
    if (cached != null) return cached;

    final data = await _get('recording/', {
      'query':
          'recording:"${_escape(cleanTitle)}" AND artist:"${_escape(cleanArtist)}"',
      'limit': '$_searchLimit',
    });
    final recordings = data?['recordings'];
    if (recordings is! List) return null;

    final wantedTitle = normalizeTitle(cleanTitle);
    final wantedArtist = normalizeTitle(cleanArtist);
    MusicBrainzRecording? best;
    var bestScore = _minRecordingScore - 1;
    for (final raw in recordings) {
      if (raw is! Map) continue;
      final map = Map<String, dynamic>.from(raw);
      final score = _recordingScore(
        map,
        wantedTitle: wantedTitle,
        wantedArtist: wantedArtist,
        durationSec: durationSec,
      );
      if (score <= bestScore) continue;
      final recording = _parseRecording(map);
      if (recording == null) continue;
      best = recording;
      bestScore = score;
    }
    if (best == null) return null;
    _rememberIn(_recordings, key, best);

    return best;
  }

  /// Looks [name] up and returns its genres and article links, or null when
  /// the artist is unknown. [mbid] — usually the one a recording lookup
  /// already answered with — saves the name search, one request instead of
  /// two.
  Future<MusicBrainzArtist?> lookupArtist(
    String name, {
    String mbid = '',
  }) async {
    final cleanName = name.trim();
    var id = mbid.trim();
    final key = cleanName.isEmpty ? id.toLowerCase() : cleanName.toLowerCase();
    if (key.isEmpty) return null;
    final cached = _artists[key];
    if (cached != null) return cached;

    if (id.isEmpty) {
      final found = await _get('artist/', {
        'query': 'artist:"${_escape(cleanName)}"',
        'limit': '$_searchLimit',
      });
      final artists = found?['artists'];
      if (artists is! List) return null;
      id = _bestArtistId(artists, normalizeTitle(cleanName));
      if (id.isEmpty) return null;
    }
    final data = await _get('artist/$id', {'inc': 'genres+tags+url-rels'});
    if (data == null) return null;
    final artist = _parseArtist(data, id);
    if (artist == null) return null;
    _rememberIn(_artists, key, artist);

    return artist;
  }

  /// GETs [path] and returns the decoded body, waiting for the gate first.
  /// A transport failure or an error body is null, never an exception.
  Future<Map<String, dynamic>?> _get(
    String path,
    Map<String, String> query,
  ) async {
    await _awaitTurn();
    try {
      final res = await _dio
          .get(
            '$musicBrainzApiUrl$path',
            queryParameters: {...query, 'fmt': 'json'},
            options: Options(headers: {'User-Agent': appUserAgent}),
          )
          .timeout(_timeout);

      return _decode(res.data);
    } on Object catch (_) {
      return null;
    }
  }

  /// Waits until this client may send its next request: the previous one
  /// plus [minInterval]. Calls queue rather than race,
  /// so two panels opening at once still cost one request a second.
  Future<void> _awaitTurn() async {
    final previous = _queue;
    final turn = Completer<void>();
    _queue = turn.future;
    await previous;
    final last = _lastTurnMs;
    if (last != null) {
      final waited = _clock.elapsedMilliseconds - last;
      final gap = minInterval.inMilliseconds - waited;
      if (gap > 0) {
        await Future<void>.delayed(Duration(milliseconds: gap));
      }
    }
    _lastTurnMs = _clock.elapsedMilliseconds;
    turn.complete();
  }

  /// Scores one search hit against the title, artist and length the app
  /// knows; 0 means it is not the same recording, whatever the service
  /// thought of its own score.
  int _recordingScore(
    Map<String, dynamic> raw, {
    required String wantedTitle,
    required String wantedArtist,
    required int durationSec,
  }) {
    final title = normalizeTitle(_string(raw['title']) ?? '');
    var score = 0;
    if (title == wantedTitle) {
      score += _exactTitleScore;
    } else if (wantedTitle.isNotEmpty &&
        (title.contains(wantedTitle) || wantedTitle.contains(title))) {
      score += _partialTitleScore;
    } else {
      return 0;
    }
    // A title alone is not enough: a cover, or a search that answered with
    // somebody else's song under the same name, has to show one more
    // signal — the artist, or a length the app recognises.
    var verified = false;
    final credit = raw['artist-credit'];
    if (credit is List) {
      for (final rawCredit in credit) {
        if (rawCredit is! Map) continue;
        final artist = rawCredit['artist'];
        if (artist is! Map) continue;
        final name = normalizeTitle(_string(artist['name']) ?? '');
        if (name == wantedArtist) {
          score += _exactArtistScore;
          verified = true;
          break;
        }
      }
    }
    final lengthMs = _number(raw['length']);
    if (durationSec > 0 && lengthMs != null) {
      final lengthSec = (lengthMs / _msPerSec).round();
      final delta = (lengthSec - durationSec).abs();
      if (delta <= _closeDurationSec) {
        score += _closeDurationScore;
        verified = true;
      } else if (delta <= _nearDurationSec) {
        score += _nearDurationScore;
        verified = true;
      }
    }

    return verified ? score : 0;
  }

  /// The id of the artist whose name matches [wanted] exactly, else the
  /// first one the search answered with.
  String _bestArtistId(List<dynamic> artists, String wanted) {
    var first = '';
    for (final raw in artists) {
      if (raw is! Map) continue;
      final id = _string(raw['id']) ?? '';
      if (id.isEmpty) continue;
      if (normalizeTitle(_string(raw['name']) ?? '') == wanted) return id;
      if (first.isEmpty) first = id;
    }

    return first;
  }

  /// Reads one recording search hit into a [MusicBrainzRecording], taking
  /// the earliest release as its album context.
  MusicBrainzRecording? _parseRecording(Map<String, dynamic> raw) {
    final mbid = _string(raw['id']) ?? '';
    if (mbid.isEmpty) return null;
    var artistMbid = '';
    var artistName = '';
    final credit = raw['artist-credit'];
    if (credit is List) {
      for (final rawCredit in credit) {
        if (rawCredit is! Map) continue;
        final artist = rawCredit['artist'];
        if (artist is! Map) continue;
        artistMbid = _string(artist['id']) ?? '';
        artistName = _string(artist['name']) ?? '';
        if (artistMbid.isNotEmpty) break;
      }
    }
    final genres = <String>[];
    _collectNames(raw['genres'], genres);
    _collectNames(raw['tags'], genres);
    MusicBrainzRelease? release;
    final releases = raw['releases'];
    if (releases is List) {
      for (final item in releases) {
        if (item is! Map) continue;
        final parsed = _parse(Map<String, dynamic>.from(item));
        if (parsed == null) continue;
        if (release == null || _earlier(parsed.date, release.date)) {
          release = parsed;
        }
      }
    }

    return MusicBrainzRecording(
      mbid: mbid,
      title: _string(raw['title']) ?? '',
      artistMbid: artistMbid,
      artistName: artistName,
      genres: genres.take(_genreCap).toList(),
      firstReleaseDate: _string(raw['first-release-date']) ?? '',
      release: release,
    );
  }

  /// Reads one artist lookup into a [MusicBrainzArtist].
  MusicBrainzArtist? _parseArtist(Map<String, dynamic> raw, String id) {
    final genres = <String>[];
    _collectNames(raw['genres'], genres);
    _collectNames(raw['tags'], genres);
    var wikipedia = '';
    var wikidata = '';
    final relations = raw['relations'];
    if (relations is List) {
      for (final rel in relations) {
        if (rel is! Map) continue;
        final url = rel['url'];
        if (url is! Map) continue;
        final resource = _string(url['resource']) ?? '';
        if (resource.isEmpty) continue;
        if (wikidata.isEmpty && resource.contains('wikidata.org/')) {
          wikidata = _lastSegment(resource);
        } else if (wikipedia.isEmpty && resource.contains('wikipedia.org/')) {
          wikipedia = _lastSegment(resource);
        }
      }
    }

    return MusicBrainzArtist(
      mbid: id,
      name: _string(raw['name']) ?? '',
      genres: genres.take(_genreCap).toList(),
      wikipedia: wikipedia,
      wikidata: wikidata,
    );
  }

  /// Collects the `name` of every entry in a MusicBrainz tag/genre list,
  /// skipping years (a `2022` tag names a release, not a genre) and
  /// repeats of names already taken.
  static void _collectNames(Object? raw, List<String> out) {
    if (raw is! List) return;
    for (final entry in raw) {
      if (entry is! Map) continue;
      final name = _string(entry['name']) ?? '';
      if (name.isEmpty || _yearOnly.hasMatch(name)) continue;
      if (out.any((existing) => existing.toLowerCase() == name.toLowerCase())) {
        continue;
      }
      out.add(name);
    }
  }

  /// The last path segment of [url], URL-decoded and underscored-to-spaced:
  /// how a Wikipedia article title travels inside a relation URL.
  static String _lastSegment(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.pathSegments.isEmpty) return '';
    final title = uri.pathSegments.last;
    if (title.isEmpty) return '';

    return Uri.decodeComponent(title).replaceAll('_', ' ');
  }

  static bool _earlier(String a, String b) {
    if (a.isEmpty) return false;
    if (b.isEmpty) return true;

    return a.compareTo(b) < 0;
  }

  void _rememberIn<T>(Map<String, T> cache, String key, T value) {
    if (cache.length >= _cacheCap && !cache.containsKey(key)) {
      cache.remove(cache.keys.first);
    }
    cache[key] = value;
  }

  MusicBrainzRelease? _parse(Map<String, dynamic> best) {
    final group = best['release-group'];
    final rg = group is Map ? Map<String, dynamic>.from(group) : null;
    final labels = best['label-info'];
    String label = '';
    if (labels is List) {
      for (final raw in labels) {
        if (raw is! Map) continue;
        final info = raw['label'];
        if (info is Map && info['name'] is String) {
          label = info['name'] as String;
          break;
        }
      }
    }
    final secondary = <String>[];
    final rawSecondary = rg?['secondary-types'];
    if (rawSecondary is List) {
      for (final t in rawSecondary) {
        if (t is String && t.isNotEmpty) secondary.add(t);
      }
    }
    final date =
        _string(best['date']) ?? _string(rg?['first-release-date']) ?? '';
    if (date.isEmpty && label.isEmpty && rg == null) return null;

    return MusicBrainzRelease(
      title: _string(best['title']) ?? '',
      date: date,
      country: _string(best['country']) ?? '',
      label: label,
      primaryType: _string(rg?['primary-type']) ?? '',
      secondaryTypes: secondary,
      disambiguation:
          _string(best['disambiguation']) ??
          _string(rg?['disambiguation']) ??
          '',
      mbid: _string(best['id']) ?? '',
    );
  }

  /// Lower-cases [value] and drops everything that is not a letter or a
  /// digit, so `Song (Live)` and `Song - Live` compare as equals.
  static String? _string(Object? value) {
    if (value is! String) return null;
    final trimmed = value.trim();

    return trimmed.isEmpty ? null : trimmed;
  }

  static num? _number(Object? value) => value is num ? value : null;

  static Map<String, dynamic>? _decode(Object? data) {
    final decoded = data is String ? jsonDecode(data) : data;

    return decoded is Map ? Map<String, dynamic>.from(decoded) : null;
  }

  /// Escapes a Lucene query term: MusicBrainz search uses a query parser,
  /// so embedded quotes and backslashes must not break the query.
  static String _escape(String value) =>
      value.replaceAll(r'\', r'\\').replaceAll('"', r'\"');
}
