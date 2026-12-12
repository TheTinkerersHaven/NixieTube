// Song and album facts for the info panels, assembled from keyless sources:
// MusicBrainz for the entities and their genres, Wikipedia for the prose,
// TheAudioDB for the producers Wikipedia never wrote up, and Deezer for a
// release the community database has not catalogued yet.
//
// Nothing here needs an API key, and every answer is cached on disk for a
// fortnight, so a panel opened on a song that was looked up last week costs
// no network at all. An answer that came back empty is not cached: a single
// released this morning has nothing today and everything next week.

import 'dart:convert' show jsonDecode, jsonEncode;

import 'package:nixietube/core/models/models.dart' show Track;
import 'package:nixietube/sys/cache_store.dart' show CacheStore;
import 'package:nixietube/sys/deezer.dart' show DeezerAlbum, DeezerService;
import 'package:nixietube/sys/lastfm.dart'
    show cleanInfoTitle, lastfmArtistName;
import 'package:nixietube/sys/musicbrainz.dart'
    show
        MusicBrainzArtist,
        MusicBrainzRecording,
        MusicBrainzRelease,
        MusicBrainzService;
import 'package:nixietube/sys/theaudiodb.dart' show TheAudioDbService;
import 'package:nixietube/sys/wikipedia.dart'
    show WikipediaService, WikipediaSummary;

/// How long an assembled answer stays good. Sources that describe a record
/// change slowly, and a release's label does not move at all.
const factsTtl = Duration(days: 14);

/// The cache file the assembled answers live in.
const factsCacheName = 'metadata-facts';

/// Ceiling on one assembled answer. The sources each carry their own
/// request timeout, and a chain of three of them must still not leave a
/// panel spinning: whatever has arrived by then is what is shown.
const factsTimeout = Duration(seconds: 12);

/// Genres a panel carries before it stops: a line of them, not the whole
/// folksonomy.
const factsGenreCap = 6;

/// Answers kept in memory (and on disk) before the oldest is dropped.
const factsCacheCap = 250;

/// Which source a fact came from, so the row can name it.
enum FactsSource {
  /// Nothing answered.
  none,

  /// MusicBrainz.
  musicBrainz,

  /// Wikipedia.
  wikipedia,

  /// TheAudioDB.
  theAudioDb,

  /// Deezer.
  deezer,
}

/// What the source of a fact is called on screen.
extension FactsSourceLabel on FactsSource {
  /// The name the panel prints beside the source, empty for [FactsSource.none].
  String get label => switch (this) {
    FactsSource.none => '',
    FactsSource.musicBrainz => 'MusicBrainz',
    FactsSource.wikipedia => 'Wikipedia',
    FactsSource.theAudioDb => 'TheAudioDB',
    FactsSource.deezer => 'Deezer',
  };
}

/// What the song info panel shows about one track beyond the rows the app
/// already holds itself.
class TrackFacts {
  /// Creates an answer; every field defaults to empty, which is how a track
  /// no source knows is represented.
  const TrackFacts({
    this.genres = const [],
    this.album = '',
    this.label = '',
    this.released = '',
    this.about = '',
    this.aboutUrl = '',
    this.aboutSource = FactsSource.none,
    this.releaseSource = FactsSource.none,
  });

  /// Reads an answer back from [toJson].
  factory TrackFacts.fromJson(Map<dynamic, dynamic> json) => TrackFacts(
    genres: _stringList(json['genres']),
    album: '${json['album'] ?? ''}',
    label: '${json['label'] ?? ''}',
    released: '${json['released'] ?? ''}',
    about: '${json['about'] ?? ''}',
    aboutUrl: '${json['aboutUrl'] ?? ''}',
    aboutSource: _sourceOf(json['aboutSource']),
    releaseSource: _sourceOf(json['releaseSource']),
  );

  /// Genres and tags the track and its artist share, most-voted first.
  final List<String> genres;

  /// The release the track appeared on, empty when no source names one.
  final String album;

  /// Label that released it, empty when unknown.
  final String label;

  /// Release date as a source writes it: `YYYY`, `YYYY-MM` or `YYYY-MM-DD`.
  final String released;

  /// A paragraph about the artist or the song, empty when none was found.
  final String about;

  /// Where [about] was read, empty when it has no article.
  final String aboutUrl;

  /// Which source [about] came from.
  final FactsSource aboutSource;

  /// Which source [album], [label] and [released] came from.
  final FactsSource releaseSource;

  /// True when no source had anything to say.
  bool get isEmpty =>
      genres.isEmpty &&
      album.isEmpty &&
      label.isEmpty &&
      released.isEmpty &&
      about.isEmpty;

  /// The answer as a JSON map, for the on-disk cache.
  Map<String, Object?> toJson() => {
    'genres': genres,
    'album': album,
    'label': label,
    'released': released,
    'about': about,
    'aboutUrl': aboutUrl,
    'aboutSource': aboutSource.name,
    'releaseSource': releaseSource.name,
  };
}

/// What the album info panel adds to the facts the album page already
/// carries itself.
class AlbumFacts {
  /// Creates an answer; every field defaults to empty.
  const AlbumFacts({
    this.genres = const [],
    this.about = '',
    this.aboutUrl = '',
    this.aboutSource = FactsSource.none,
    this.release,
    this.releaseSource = FactsSource.none,
  });

  /// Reads an answer back from [toJson].
  factory AlbumFacts.fromJson(Map<dynamic, dynamic> json) {
    final release = json['release'];

    return AlbumFacts(
      genres: _stringList(json['genres']),
      about: '${json['about'] ?? ''}',
      aboutUrl: '${json['aboutUrl'] ?? ''}',
      aboutSource: _sourceOf(json['aboutSource']),
      release: release is Map ? MusicBrainzRelease.fromJson(release) : null,
      releaseSource: _sourceOf(json['releaseSource']),
    );
  }

  /// Genres the album is filed under, empty when no source lists any.
  final List<String> genres;

  /// The album's Wikipedia lead section, empty when it has no article.
  final String about;

  /// Where [about] was read, empty when it has no article.
  final String aboutUrl;

  /// Which source [about] came from.
  final FactsSource aboutSource;

  /// Release facts — date, label, country, type — or null when no source
  /// knows the release.
  final MusicBrainzRelease? release;

  /// Which source [release] came from.
  final FactsSource releaseSource;

  /// True when no source had anything to say.
  bool get isEmpty => genres.isEmpty && about.isEmpty && release == null;

  /// The answer as a JSON map, for the on-disk cache.
  Map<String, Object?> toJson() => {
    'genres': genres,
    'about': about,
    'aboutUrl': aboutUrl,
    'aboutSource': aboutSource.name,
    'release': release?.toJson(),
    'releaseSource': releaseSource.name,
  };
}

/// Assembles the info panels' facts from the keyless sources, walking the
/// chain that fits each one and caching what comes back.
class FactsService {
  /// Creates the service.
  ///
  /// Each source is injectable so a test can script the answers it cares
  /// about; the ones left out are built over the live services. [ttl] is how
  /// long a cached answer stays good and [now] is the clock it is measured
  /// against.
  FactsService({
    MusicBrainzService? musicbrainz,
    WikipediaService? wikipedia,
    TheAudioDbService? audioDb,
    DeezerService? deezer,
    CacheStore? cache,
    this.ttl = factsTtl,
    DateTime Function()? now,
  }) : _musicbrainz = musicbrainz ?? MusicBrainzService(),
       _wikipedia = wikipedia ?? WikipediaService(),
       _audioDb = audioDb ?? TheAudioDbService(),
       _deezer = deezer ?? DeezerService(),
       _cache = cache ?? CacheStore(),
       _now = now ?? DateTime.now;

  /// How long an answer stays good.
  final Duration ttl;

  final MusicBrainzService _musicbrainz;
  final WikipediaService _wikipedia;
  final TheAudioDbService _audioDb;
  final DeezerService _deezer;
  final CacheStore _cache;
  final DateTime Function() _now;

  /// Cached answers, oldest first, with the moment each was fetched.
  final Map<String, _Stored> _memory = {};

  /// Answers being assembled, so two panels asking at once pay for one.
  final Map<String, Future<TrackFacts>> _pendingTracks = {};
  final Map<String, Future<AlbumFacts>> _pendingAlbums = {};

  /// Set once the cache file has been read, so the first lookup pays for it.
  bool _loaded = false;

  /// The facts about [track]: its genres, its release context and a
  /// paragraph about the artist.
  Future<TrackFacts> trackFacts(Track track) {
    final artist = lastfmArtistName(track).trim();
    final title = cleanInfoTitle(track.title);
    if (artist.isEmpty || title.isEmpty) {
      return Future.value(const TrackFacts());
    }
    final key = 'track|${artist.toLowerCase()}|${title.toLowerCase()}';
    final pending = _pendingTracks[key];
    if (pending != null) return pending;
    // The callback body must be a block: `remove` hands back the future it
    // takes out, and a returned future is one `whenComplete` waits for —
    // the one being completed, which never would be.
    final future = _loadTrack(key, track, artist, title)
        .timeout(factsTimeout, onTimeout: () => const TrackFacts())
        .whenComplete(() {
          _pendingTracks.remove(key)?.ignore();
        });
    _pendingTracks[key] = future;

    return future;
  }

  /// The facts about [album] by [artist]: its release details with the
  /// genres and the article behind them.
  Future<AlbumFacts> albumFacts(
    String artist,
    String album, {
    String year = '',
  }) {
    final cleanArtist = artist.trim();
    final cleanAlbum = album.trim();
    if (cleanArtist.isEmpty || cleanAlbum.isEmpty) {
      return Future.value(const AlbumFacts());
    }
    final key =
        'album|${cleanArtist.toLowerCase()}|${cleanAlbum.toLowerCase()}';
    final pending = _pendingAlbums[key];
    if (pending != null) return pending;
    final future = _loadAlbum(key, cleanArtist, cleanAlbum, year.trim())
        .timeout(factsTimeout, onTimeout: () => const AlbumFacts())
        .whenComplete(() {
          _pendingAlbums.remove(key)?.ignore();
        });
    _pendingAlbums[key] = future;

    return future;
  }

  /// Walks the track chain: the recording, then its artist for the genres
  /// and the article link, then whichever source has prose about the act.
  Future<TrackFacts> _loadTrack(
    String key,
    Track track,
    String artist,
    String title,
  ) async {
    final cached = _read(key);
    if (cached != null) return TrackFacts.fromJson(cached);

    final recording = await _musicbrainz.lookupRecording(
      artist,
      title,
      durationSec: track.durationSec,
    );
    final performer = await _musicbrainz.lookupArtist(
      artist,
      mbid: recording?.artistMbid ?? '',
    );
    final release = await _releaseOf(recording, artist, title);
    final about = await _aboutArtist(performer, artist);
    final facts = TrackFacts(
      genres: _dedupe(<String>[
        ...?recording?.genres,
        ...?performer?.genres,
      ]),
      album: release.album,
      label: release.label,
      released: release.released,
      about: about.text,
      aboutUrl: about.url,
      aboutSource: about.source,
      releaseSource: release.source,
    );
    _write(key, facts.toJson(), empty: facts.isEmpty);

    return facts;
  }

  /// Walks the album chain: the release from MusicBrainz with Deezer asked
  /// at the same time, and Wikipedia for the article behind it.
  Future<AlbumFacts> _loadAlbum(
    String key,
    String artist,
    String album,
    String year,
  ) async {
    final cached = _read(key);
    if (cached != null) return AlbumFacts.fromJson(cached);

    final releaseFuture = _musicbrainz.lookupRelease(
      artist,
      album,
      year: year,
    );
    final deezerFuture = _deezer.lookupAlbum(artist, album);
    final aboutFuture = _albumAbout(album, artist);
    final release = await releaseFuture;
    final deezer = await deezerFuture;
    final about = await aboutFuture;

    var facts = release;
    var source = FactsSource.musicBrainz;
    if (facts == null) {
      facts = _fromDeezer(deezer);
      source = FactsSource.deezer;
    }
    final factsOut = AlbumFacts(
      genres: _dedupe(<String>[...?deezer?.genres]),
      about: about.text,
      aboutUrl: about.url,
      aboutSource: about.source,
      release: facts,
      releaseSource: facts == null ? FactsSource.none : source,
    );
    _write(key, factsOut.toJson(), empty: factsOut.isEmpty);

    return factsOut;
  }

  /// The release a recording sits on: MusicBrainz's own answer first, then
  /// Deezer for a track the community database has not catalogued.
  Future<({String album, String label, String released, FactsSource source})>
  _releaseOf(
    MusicBrainzRecording? recording,
    String artist,
    String title,
  ) async {
    final release = recording?.release;
    if (release != null && release.title.isNotEmpty) {
      return (
        album: release.title,
        label: release.label,
        released: release.date,
        source: FactsSource.musicBrainz,
      );
    }
    final deezer = await _deezer.albumForTrack(artist, title);
    if (deezer != null && deezer.title.isNotEmpty) {
      return (
        album: deezer.title,
        label: deezer.label,
        released: deezer.releaseDate,
        source: FactsSource.deezer,
      );
    }
    final date = recording?.firstReleaseDate ?? '';

    return (
      album: release?.title ?? '',
      label: release?.label ?? '',
      released: date,
      source: date.isEmpty ? FactsSource.none : FactsSource.musicBrainz,
    );
  }

  /// The prose about [artist]: the article MusicBrainz links, else the one
  /// Wikidata points at, else the article a search finds, else the
  /// database's own biography.
  ///
  /// The search has to land on the artist themselves, because a name is not
  /// always a subject: an artist called 1991 is not the year, and the
  /// article titled after that year is not their biography.
  Future<({String text, String url, FactsSource source})> _aboutArtist(
    MusicBrainzArtist? performer,
    String artist,
  ) async {
    if (performer != null) {
      final WikipediaSummary? linked;
      if (performer.wikipedia.isNotEmpty) {
        linked = await _wikipedia.summary(performer.wikipedia);
      } else if (performer.wikidata.isNotEmpty) {
        linked = await _wikipedia.summaryForWikidata(performer.wikidata);
      } else {
        linked = null;
      }
      if (linked != null && linked.extract.isNotEmpty) {
        return (
          text: linked.extract,
          url: linked.url,
          source: FactsSource.wikipedia,
        );
      }
    }
    // Nothing linked: a search by name, then the database.
    final title = await _wikipedia.searchTitle(
      '$artist musician',
      mustMention: artist,
      exactTitle: true,
    );
    final searched = title == null ? null : await _wikipedia.summary(title);
    if (searched != null &&
        searched.extract.isNotEmpty &&
        !searched.isAboutATimeSpan) {
      return (
        text: searched.extract,
        url: searched.url,
        source: FactsSource.wikipedia,
      );
    }
    final biography = await _audioDb.lookupArtist(artist);
    if (biography != null && biography.biography.isNotEmpty) {
      return (
        text: biography.biography,
        url: '',
        source: FactsSource.theAudioDb,
      );
    }

    return (text: '', url: '', source: FactsSource.none);
  }

  /// The prose about [album] by [artist], from the article a search finds.
  Future<({String text, String url, FactsSource source})> _albumAbout(
    String album,
    String artist,
  ) async {
    final title = await _wikipedia.searchTitle(
      '$album $artist album',
      mustMention: album,
    );
    // A year's page is never an album's either, so the same guard applies:
    // a record titled after a year would otherwise inherit that year.
    final summary = title == null ? null : await _wikipedia.summary(title);
    if (summary == null ||
        summary.extract.isEmpty ||
        summary.isAboutATimeSpan) {
      return (text: '', url: '', source: FactsSource.none);
    }

    return (
      text: summary.extract,
      url: summary.url,
      source: FactsSource.wikipedia,
    );
  }

  /// Deezer's release facts as a [MusicBrainzRelease], so the panel can lay
  /// them out the same way whichever source answered.
  static MusicBrainzRelease? _fromDeezer(DeezerAlbum? album) {
    if (album == null) return null;
    if (album.releaseDate.isEmpty && album.label.isEmpty) return null;

    return MusicBrainzRelease(
      title: album.title,
      date: album.releaseDate,
      label: album.label,
    );
  }

  /// The cached answer for [key], or null when there is none or it has
  /// aged past [ttl].
  Map<String, Object?>? _read(String key) {
    _loadCache();
    final stored = _memory[key];
    if (stored == null) return null;
    if (_now().toUtc().difference(stored.at) > ttl) {
      _memory.remove(key);

      return null;
    }

    return stored.facts;
  }

  /// Remembers [json] under [key] and rewrites the cache file. An answer
  /// with nothing in it is left out, so it is asked again next session.
  void _write(
    String key,
    Map<String, Object?> json, {
    required bool empty,
  }) {
    if (empty) return;
    _loadCache();
    if (_memory.length >= factsCacheCap && !_memory.containsKey(key)) {
      _memory.remove(_memory.keys.first);
    }
    _memory[key] = _Stored(_now().toUtc(), json);
    _persist();
  }

  /// Reads the cache file once, keeping every entry: an aged one is dropped
  /// when it is asked for, which is also when the file is rewritten.
  void _loadCache() {
    if (_loaded) return;
    _loaded = true;
    final raw = _cache.read(factsCacheName);
    if (raw == null) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      for (final entry in decoded.entries) {
        final value = entry.value;
        if (value is! Map) continue;
        final at = value['at'];
        final facts = value['facts'];
        if (at is! int || facts is! Map) continue;
        _memory['${entry.key}'] = _Stored(
          DateTime.fromMillisecondsSinceEpoch(
            at * _msPerSec,
            isUtc: true,
          ),
          Map<String, Object?>.from(facts),
        );
      }
    } on Object catch (_) {
      // A cache written by an older build is simply forgotten.
    }
  }

  /// Rewrites the cache file from memory, oldest entries first.
  void _persist() {
    final out = <String, Object?>{};
    for (final entry in _memory.entries) {
      out[entry.key] = {
        'at': entry.value.at.millisecondsSinceEpoch ~/ _msPerSec,
        'facts': entry.value.facts,
      };
    }
    _cache.write(factsCacheName, jsonEncode(out));
  }

  /// [genres] without blanks, repeats or case variants, capped at
  /// [factsGenreCap].
  static List<String> _dedupe(List<String> genres) {
    final out = <String>[];
    for (final genre in genres) {
      final name = genre.trim();
      if (name.isEmpty) continue;
      if (out.any((kept) => kept.toLowerCase() == name.toLowerCase())) {
        continue;
      }
      out.add(name);
      if (out.length >= factsGenreCap) break;
    }

    return out;
  }
}

/// Milliseconds in a second: the cache file stores whole seconds.
const _msPerSec = 1000;

/// One cached answer and when it was fetched.
class _Stored {
  const _Stored(this.at, this.facts);

  /// The moment the answer was assembled.
  final DateTime at;

  /// The answer as it was written to the cache file.
  final Map<String, Object?> facts;
}

/// [value] as a list of non-empty strings, empty when it is not a list.
List<String> _stringList(Object? value) {
  if (value is! List) return const [];
  final out = <String>[];
  for (final item in value) {
    final text = '${item ?? ''}'.trim();
    if (text.isNotEmpty) out.add(text);
  }

  return out;
}

/// The [FactsSource] [value] names, [FactsSource.none] when it names none.
FactsSource _sourceOf(Object? value) {
  final name = '${value ?? ''}';
  for (final source in FactsSource.values) {
    if (source.name == name) return source;
  }

  return FactsSource.none;
}
