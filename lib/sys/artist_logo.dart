// The artist wordmark resolver: which addresses might hold an act's logo,
// in the order worth trying.
//
// It runs off the artist page and never in front of a frame: MusicBrainz
// names the artist and its Wikidata entity, Wikidata may declare a
// press-kit logo (`P154`), and TheAudioDB carries one for the acts its
// contributors drew. Nothing here needs an API key.
//
// What comes back is remembered on disk — including nothing at all, so an
// act with no logo is not looked up again next week — and two answers of
// the same artist are never paid for twice at once.

import 'package:nixietube/database/local_cache.dart' show LocalCache;
import 'package:nixietube/sys/musicbrainz.dart' show MusicBrainzService;
import 'package:nixietube/sys/theaudiodb.dart' show TheAudioDbService;
import 'package:nixietube/sys/title_match.dart' show normalizeTitle;
import 'package:nixietube/sys/wikipedia.dart' show WikipediaService;

/// Cache file the resolved logo addresses live in.
const artistLogoCacheName = 'artist-logos';

/// How long a found address stays good: a wordmark changes when the act
/// rebrands, which is a matter of years.
const artistLogoHitTtl = Duration(days: 60);

/// How long a miss stays good. Shorter than a hit, because a logo can be
/// drawn upstream next month and the act is worth another look.
const artistLogoMissTtl = Duration(days: 14);

/// Answers held in memory (and on disk) before the oldest is dropped.
const artistLogoCacheCap = 200;

/// Where a wordmark address came from.
enum ArtistLogoSource {
  /// Wikidata's `P154` claim: a press-kit mark on Commons.
  wikidata,

  /// TheAudioDB's artist record.
  theAudioDb,
}

/// The source of a wordmark, as the settings and the log name it.
extension ArtistLogoSourceLabel on ArtistLogoSource {
  /// The name the source is called by.
  String get label => switch (this) {
    ArtistLogoSource.wikidata => 'Wikidata',
    ArtistLogoSource.theAudioDb => 'TheAudioDB',
  };
}

/// One address that may hold an artist's wordmark.
class ArtistLogoCandidate {
  /// Creates a candidate address and the source that named it.
  const ArtistLogoCandidate({required this.url, required this.source});

  /// The address to fetch.
  final String url;

  /// Where the address came from.
  final ArtistLogoSource source;
}

/// Finds and remembers artist wordmark addresses.
class ArtistLogoService {
  /// Creates the resolver.
  ///
  /// Every source is injectable so a test can script the answers it cares
  /// about; the ones left out are built over the live services. [hitTtl] and
  /// [missTtl] are how long a found address and a miss stay good, and [now]
  /// is the clock both are measured against.
  ArtistLogoService({
    MusicBrainzService? musicbrainz,
    WikipediaService? wikipedia,
    TheAudioDbService? audioDb,
    this.localCache,
    this.hitTtl = artistLogoHitTtl,
    this.missTtl = artistLogoMissTtl,
    DateTime Function()? now,
  }) : _musicbrainz = musicbrainz ?? MusicBrainzService(),
       _wikipedia = wikipedia ?? WikipediaService(),
       _audioDb = audioDb ?? TheAudioDbService(),
       _now = now ?? DateTime.now;

  /// SQLite database backing cached logo candidates and misses, or null for
  /// memory-only tests.
  final LocalCache? localCache;

  /// How long a found address stays good.
  final Duration hitTtl;

  /// How long a miss stays good.
  final Duration missTtl;

  final MusicBrainzService _musicbrainz;
  final WikipediaService _wikipedia;
  final TheAudioDbService _audioDb;
  final DateTime Function() _now;

  /// Cached answers, with the moment each was fetched.
  final Map<String, _Stored> _memory = {};

  /// Lookups in flight, so two pages asking at once pay for one.
  final Map<String, Future<List<ArtistLogoCandidate>>> _pending = {};

  /// Candidate addresses for [artist], best first; empty when no source has
  /// one. Concurrent asks for the same act share one lookup.
  Future<List<ArtistLogoCandidate>> candidates(String artist) {
    final key = artistLogoKey(artist);
    if (key.isEmpty) return Future.value(const []);
    final pending = _pending[key];
    if (pending != null) return pending;
    // A block body: `remove` hands back the future it takes out, and a
    // returned future is one `whenComplete` waits for.
    final future = _resolve(key, artist.trim()).whenComplete(() {
      _pending.remove(key)?.ignore();
    });
    _pending[key] = future;

    return future;
  }

  /// Asks every source in turn, cheapest and most likely first.
  Future<List<ArtistLogoCandidate>> _lookup(String artist) async {
    final performer = await _musicbrainz.lookupArtist(artist);
    final found = <ArtistLogoCandidate>[];
    final qid = performer?.wikidata ?? '';
    if (qid.isNotEmpty) {
      final url = await _wikipedia.logoUrl(qid);
      if (url.isNotEmpty) {
        found.add(
          ArtistLogoCandidate(url: url, source: ArtistLogoSource.wikidata),
        );
      }
    }
    final mbid = performer?.mbid ?? '';
    final record = mbid.isEmpty
        ? await _audioDb.lookupArtist(artist)
        : await _audioDb.lookupArtistByMbid(mbid);
    final logo = record?.logo ?? '';
    if (logo.isNotEmpty && !found.any((c) => c.url == logo)) {
      found.add(
        ArtistLogoCandidate(url: logo, source: ArtistLogoSource.theAudioDb),
      );
    }

    return found;
  }

  Future<List<ArtistLogoCandidate>> _resolve(String key, String artist) async {
    final cached = await _read(key);
    if (cached != null) return cached;
    final found = await _lookup(artist);
    await _write(key, found);

    return found;
  }

  /// The cached answer for [key], or null when there is none or it has aged
  /// past the budget its kind gets.
  Future<List<ArtistLogoCandidate>?> _read(String key) async {
    final stored = _memory[key];
    if (stored != null) {
      final budget = stored.candidates.isEmpty ? missTtl : hitTtl;
      if (_now().toUtc().difference(stored.at) <= budget) {
        return stored.candidates;
      }
      _memory.remove(key);
    }

    final db = localCache;
    if (db == null) return null;
    final entry = await db.loadArtistLogo(key);
    if (entry == null) return null;
    final at = DateTime.fromMillisecondsSinceEpoch(
      entry.fetchedAt,
      isUtc: true,
    );
    final candidates = [
      for (final item in entry.urls)
        ArtistLogoCandidate(url: item.url, source: _sourceOf(item.source)),
    ];
    final budget = candidates.isEmpty ? missTtl : hitTtl;
    if (_now().toUtc().difference(at) > budget) return null;
    _rememberInMemory(key, _Stored(at, candidates));

    return candidates;
  }

  /// Remembers [found] under [key] — an empty answer included, which is what
  /// keeps a logo-less act from being asked about again — and writes it to
  /// SQLite.
  Future<void> _write(String key, List<ArtistLogoCandidate> found) async {
    final at = _now().toUtc();
    _rememberInMemory(key, _Stored(at, found));
    final db = localCache;
    if (db == null) return;
    await db.saveArtistLogo(
      key,
      fetchedAt: at.millisecondsSinceEpoch,
      urls: [
        for (final candidate in found)
          (url: candidate.url, source: candidate.source.name),
      ],
    );
  }

  void _rememberInMemory(String key, _Stored stored) {
    if (_memory.length >= artistLogoCacheCap && !_memory.containsKey(key)) {
      _memory.remove(_memory.keys.first);
    }
    _memory[key] = stored;
  }

  /// The [ArtistLogoSource] [value] names, the database when it names one
  /// this build does not know.
  static ArtistLogoSource _sourceOf(Object? value) {
    final name = '${value ?? ''}';
    for (final source in ArtistLogoSource.values) {
      if (source.name == name) return source;
    }

    return ArtistLogoSource.theAudioDb;
  }
}

/// The ` - Topic` suffix YouTube appends to an artist's auto-generated
/// channel, which is not part of the act's name.
final _topicSuffix = RegExp(r'\s*-\s*Topic\s*$', caseSensitive: false);

/// The key an artist is filed under: the ` - Topic` suffix dropped, then
/// [normalizeTitle]'s punctuation- and case-insensitive form.
///
/// Nothing is split off the name. `Earth, Wind & Fire` and
/// `Simon & Garfunkel` are one act each, so the usual advice — take the part
/// before the comma or the ampersand — would look up half of a band that
/// does not exist.
String artistLogoKey(String name) =>
    normalizeTitle(name.replaceAll(_topicSuffix, ' '));

/// One cached answer and when it was fetched.
class _Stored {
  const _Stored(this.at, this.candidates);

  /// The moment the answer was assembled.
  final DateTime at;

  /// The addresses it holds; empty is a remembered miss.
  final List<ArtistLogoCandidate> candidates;
}
