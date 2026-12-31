// Minimal YouTube Music InnerTube client over the public WEB_REMIX client.
//
// Anonymous by default; [AuthSession] headers (cookie + `SAPISIDHASH`)
// unlock library, likes and playlists, with an async [authProvider] hook
// (a token refresh) consulted before every request.

import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import 'package:dio/dio.dart';
import 'package:nixietube/core/innertube/auth_session.dart';
import 'package:nixietube/core/innertube/json.dart';
import 'package:nixietube/core/innertube/metadata.dart';
import 'package:nixietube/core/innertube/parse.dart';
import 'package:nixietube/core/innertube/track_merge.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/database/local_cache.dart';
import 'package:nixietube/sys/http_client.dart';
import 'package:nixietube/sys/log.dart';

const _base = 'https://music.youtube.com/youtubei/v1';
const _origin = 'https://music.youtube.com';

/// Server-side search filter `params` tokens (the same ones YouTube
/// Music's own filter chips send), keyed by lowercase category. Built
/// from the shared base/tail with the per-category middle segment.
const _searchFilterBase = 'EgWKAQ';
const _searchFilterTail = 'AWoMEA4QChADEAQQCRAF';

/// The server-side `params` token of each search filter chip, keyed by
/// lowercase category.
const Map<String, String> searchFilterParams = {
  'songs': '${_searchFilterBase}II$_searchFilterTail',
  'videos': '${_searchFilterBase}IQ$_searchFilterTail',
  'albums': '${_searchFilterBase}IY$_searchFilterTail',
  'artists': '${_searchFilterBase}Ig$_searchFilterTail',
  'playlists': '${_searchFilterBase}Io$_searchFilterTail',
};
const _userAgent =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:88.0) Gecko/20100101 Firefox/88.0';

/// Per-playback watchtime contexts kept (one entry per track playback).
const _watchtimeContextCacheSize = 16;

/// First rtn counter per playback; rti chains the previous value.
const _watchtimeInitialRtn = 28;

/// rtn increment between watchtime heartbeats of one playback.
const _watchtimeRtnStep = 10;

/// Client ID the real YTM web client uses in stats beacon URLs.
const _beaconClientId = '985604239';

/// Browser UA for stats beacons, matching the captured web client.
const _beaconUa =
    'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/153.0.0.0 Safari/537.36';

/// Browser version label for the cbrver beacon param.
const _beaconCbrVer = '153.0.0.0';

/// Fixed plausible offset between cmt and the rt beacon param.
const _beaconRtOffsetSec = 25.529;

/// The playback state a watchtime beacon reports.
enum WatchtimeState {
  /// The track is playing.
  playing('playing'),

  /// The track is paused or stopped.
  paused('paused');

  const WatchtimeState(this.wireName);

  /// The state name the beacon URL carries.
  final String wireName;
}

/// One watchtime beacon: the track it reports and the playback state
/// it was in.
class WatchtimeBeacon {
  /// Names the playback a beacon reports and the span of it the report
  /// covers.
  const WatchtimeBeacon({
    required this.videoId,
    required this.cpn,
    required this.startSec,
    required this.currentSec,
    required this.state,
    required this.durationSec,
    this.playlistId,
  });

  /// The reported track.
  final String videoId;

  /// The client playback nonce of the playback.
  final String cpn;

  /// The position the reported segment started at, in seconds.
  final double startSec;

  /// The position the report was taken at, in seconds.
  final double currentSec;

  /// The playback state at the reported position.
  final WatchtimeState state;

  /// The track length in seconds.
  final double durationSec;

  /// The playlist the track played from, when known.
  final String? playlistId;
}

/// Per-playback watchtime session tokens from the InnerTube player
/// response.
///
/// `ei`/`plid`/`of`/`vm` are minted fresh for EVERY player call, so they
/// must be fetched once per track playback (keyed by cpn) and reused for
/// that track's heartbeats, never shared across plays. Verified against
/// the real YTM web client: beacons built from these tokens land in
/// `FEmusic_history`; hand-built URLs without them 204 but never record.
/// The identity/session tail carried by every stats/* beacon.
class _BeaconTail {
  const _BeaconTail({
    required this.ctx,
    required this.videoId,
    this.playlistId,
  });
  final WatchtimeContext ctx;
  final String videoId;
  final String? playlistId;
}

/// The session tokens one track playback's heartbeats have to carry.
class WatchtimeContext {
  /// Takes the tokens as the player response minted them, with the track's
  /// length and, when the response carried one, its ptracking URL.
  const WatchtimeContext({
    required this.ei,
    required this.plid,
    required this.of,
    required this.vm,
    required this.lenSec,
    this.ptrackingUrl,
  });

  /// Session event id from the playbackTracking base URL.
  final String ei;

  /// Session playlist id from the playbackTracking base URL.
  final String plid;

  /// Opaque session token from the playbackTracking base URL.
  final String of;

  /// Opaque session token from the playbackTracking base URL.
  final String vm;

  /// Track length in seconds from videoDetails.
  final double lenSec;

  /// ptracking base URL, fired once per playback.
  final String? ptrackingUrl;
}

/// Thrown when a cover lookup could not reach a verdict (transport
/// failure, throttling, error body) — distinct from a lookup that
/// answered "no square art exists for this video".
class _CoverLookupUnavailable implements Exception {
  const _CoverLookupUnavailable();
}

/// What a session check found, as opposed to whether it got an answer.
///
/// [rejected] is a verdict about the cookie; [unreachable] means the check
/// never reached YouTube, so it says nothing about the session and must
/// not be presented as an expiry.
enum LoginCheck {
  /// YouTube accepted the cookie.
  ok,

  /// YouTube refused the cookie, so the session is over.
  rejected,

  /// The check never reached YouTube, so the cookie is neither confirmed nor
  /// spent.
  unreachable,
}

/// InnerTube client: anonymous by default, authenticated via [AuthSession].
/// InnerTube diagnostics.
const _log = TaggedLog('inner');

/// The YouTube Music API client: one session, and every music endpoint the app
/// reads behind it.
class InnerTube {
  /// Talks to YouTube as `auth`, or anonymously when it is null. `dio` is the
  /// client a test supplies; [localCache] backs resolved square covers in
  /// SQLite when supplied.
  InnerTube({AuthSession? auth, Dio? dio, this.localCache})
    : _auth = auth ?? const AuthSession.anonymous(),
      _dio =
          dio ??
          newResilientClient(
            // Cover lookups already retry at the call level (and a
            // burst of tiles resolves at once), so keep the wire
            // budget small here: the layers must not multiply into a
            // storm when the backend is throttling.
            policy: const RetryPolicy(
              maxAttempts: 3,
              maxDelay: Duration(seconds: 5),
            ),
          );

  /// Optional hook consulted before every request (e.g. a token refresh).
  Future<AuthSession?> Function()? authProvider;

  /// The WEB client version used for channel pages, which the music
  /// client does not answer.
  static const webClientVersion = '2.20250101.00.00';

  AuthSession _auth;

  final Dio _dio;

  /// Album details fetched during track enrichment.
  ///
  /// Bounded: this is a tray app that can stay up for days, radio
  /// enriches one album per track, and each entry is a whole parsed page.
  final Map<String, AlbumDetail> _albumDetailsCache = {};
  static const _albumCacheCap = 200;

  // ---------- Square cover resolution (SQLite-backed) ----------

  /// videoId → resolved square cover URL, persisted in SQLite via
  /// [localCache] so lists can show the same square album art the player
  /// does without re-fetching on every launch.
  final Map<String, String> _squareCovers = {};
  final Map<String, Future<String?>> _squareCoverInflight = {};
  final Set<String> _squareCoverMissing = {};

  /// Optional SQLite database backing resolved square covers across launches.
  final LocalCache? localCache;
  Future<void>? _squareCoversLoad;
  Future<void> _squareCoverWrites = Future<void>.value();

  /// Bound on remembered square covers in memory (one entry per track).
  static const _squareCoversCap = 2000;

  /// Album pages fetched for cover resolution, memoized by album id:
  /// lists routinely hold a dozen tracks off one album, and without
  /// this every tile would re-browse the same page while scrolling.
  final Map<String, AlbumDetail> _coverAlbums = {};

  /// Cap on concurrent square-cover resolutions: a list can surface many
  /// frame-only tracks at once, and this keeps the burst polite while
  /// still draining fast scrolls (matches the enrich batch width).
  static const _maxSquareCoverInflight = 8;
  int _squareCoverActive = 0;
  Completer<void>? _squareCoverSlot;

  /// Pending cover-fetch backoff waits, cancelled on [close] so no
  /// timer outlives the client (widget tests fail on stray timers).
  final Map<Timer, Completer<void>> _coverRetryWaits = {};

  /// Cover-fetch retry generation, bumped on [close]: a superseded
  /// waiter returns null instead of resolving into a dead client.
  int _coverRetryGen = 0;

  /// Coalesces in-flight identical requests (path + body) so a burst of
  /// the same call shares one request instead of hitting the network N
  /// times. Responses are NOT cached beyond the request itself — InnerTube
  /// responses are small and cheap, and serving a 5-minute-old
  /// `browse`/`search`/`next` response would make refresh and session
  /// changes look stale.
  final Map<String, Future<dynamic>> _requestCache = {};

  /// Per-cpn watchtime contexts (one entry per track playback, bounded).
  final Map<String, WatchtimeContext> _watchtimeContexts = {};

  /// Wall-clock start per cpn, for the `lact` beacon param.
  final Map<String, int> _watchtimeStartMs = {};

  /// Last `rtn` counter per cpn (`rti` chains the previous value).
  final Map<String, int> _watchtimeLastRtn = {};

  /// Bearer token WEB_REMIX already rejected: skip straight to a working
  /// session instead of paying a doomed request every time. Reset when the
  /// token rotates.
  String? _bearerBrokenFor;

  /// Upper bound on continuation pages walked for one list. A big
  /// liked-songs list runs to ~10 pages; the cap only guards against
  /// a server that keeps handing out tokens.
  static const _maxBrowsePages = 40;

  /// Endpoints that change something on the account. Everything InnerTube
  /// does is a POST, so the HTTP method says nothing about whether a send
  /// is safe to repeat: these are the ones where it is not, and a re-fire
  /// after a timeout creates the playlist twice, adds the same track twice
  /// or flips a like back. Reads are marked replayable for the retry
  /// interceptor in [_request]; these are left alone and are never retried
  /// by [_postWithAuth] either.
  ///
  /// Every entry must be spelled the way [post] is called, or the rule
  /// silently stops applying to that endpoint.
  static const _writePaths = {
    'playlist/create',
    'playlist/delete',
    'browse/edit_playlist',
    'subscription/subscribe',
    'subscription/unsubscribe',
    'like/like',
    'like/dislike',
    'like/removelike',
    // Playback telemetry (play/pause/progress beacons): repeating one
    // records the same play twice in the account's history.
    'feedback',
  };

  /// YouTube's Charts feed: per-country and worldwide music charts.
  static const _chartsBrowseId = 'FEmusic_charts';

  /// Region code the Charts feed gives its worldwide (global) chart.
  static const _globalChartCode = 'ZZ';
  int? _likedCount;

  /// When the last session-token scrape failed, so the next heartbeat
  /// does not start another one straight away.
  DateTime? _xsrfFailedAt;
  static const _xsrfRetryAfter = Duration(minutes: 5);

  /// The 2xx band of HTTP statuses: success starts at 200, and the next class
  /// (redirection) at 300.
  static const _httpOk = 200;
  static const _httpRedirect = 300;

  /// Statuses that say the server is at fault rather than the session:
  /// throttling and an internal error. Neither is evidence a cookie is dead.
  static const _httpTooManyRequests = 429;
  static const _httpServerError = 500;

  /// Characters of a response a log line keeps.
  static const _logClipChars = 200;

  /// Digits the client version pads the year to (`1.YYYYMMDD.01.00`).
  static const _versionYearDigits = 4;

  /// Current auth session used (with fallbacks) for requests.
  AuthSession get auth => _auth;

  /// The song count YouTube reports for the liked-music playlist.
  ///
  /// The playlist's header counts every entry of the playlist ("524
  /// songs"), while its shelf only renders the entries it can show —
  /// so the count and the number of rows differ, exactly as they do
  /// in YouTube Music itself. Null until a playlist page was read.
  int? get likedCount => _likedCount;
  set auth(AuthSession value) {
    if (identical(value, _auth)) return;
    _auth = value;
    // A new session gets its own token scrape.
    _xsrfFailedAt = null;
    // Coalesced requests are keyed by path and body, which carry no
    // credential: an answer still in flight under the previous session must
    // not be handed to a caller asking about the new one (a verify right
    // after a login would inherit the old cookie's verdict).
    _requestCache.clear();
  }

  /// Release native resources.
  void close() {
    _dio.close();
    _requestCache.clear();
    // Settle pending cover retries now: their timers must not outlive
    // the client, and their late answers belong to nobody.
    _coverRetryGen++;
    for (final entry in _coverRetryWaits.entries) {
      entry.key.cancel();
      if (!entry.value.isCompleted) entry.value.complete();
    }
    _coverRetryWaits.clear();
    unawaited(flushSquareCovers());
  }

  /// Loads persisted square covers from SQLite into memory once.
  Future<void> loadSquareCovers() => _squareCoversLoad ??= _loadSquareCovers();

  /// Waits for all queued square-cover writes to reach SQLite (used on quit
  /// and in tests).
  Future<void> flushSquareCovers() => _squareCoverWrites;

  /// Drops every remembered square cover (memory + SQLite) so they
  /// re-resolve on the next display. Used by "Clear artwork cache".
  void clearSquareCovers() {
    _squareCovers.clear();
    // The skip list goes with the covers: the action promises a full
    // re-resolve, and a condemned track would never be looked up again.
    _squareCoverMissing.clear();
    _squareCoversLoad = Future<void>.value();
    final db = localCache;
    if (db != null) {
      _enqueueSquareCoverWrite(db.clearSquareCovers);
    }
  }

  /// Remembers a resolved square cover for [videoId] (memory + SQLite).
  void noteSquareCover(String videoId, String url) {
    if (videoId.isEmpty || url.isEmpty) return;
    if (_squareCovers[videoId] == url) return;
    _squareCovers[videoId] = url;
    if (_squareCovers.length > _squareCoversCap) {
      final excess = _squareCovers.length - _squareCoversCap;
      for (final key in _squareCovers.keys.take(excess).toList()) {
        _squareCovers.remove(key);
        _squareCoverMissing.removeWhere((m) => m.startsWith('$key|'));
      }
    }
    final db = localCache;
    if (db != null) {
      _enqueueSquareCoverWrite(() => db.saveSquareCover(videoId, url));
    }
  }

  /// Synchronous lookup of a previously-resolved square cover, or null.
  String? cachedSquareCover(String videoId) => _squareCovers[videoId];

  /// Resolves and caches the square cover for [videoId] (one album
  /// call on miss when the album id is known, else one `next` call),
  /// coalescing concurrent lookups and bounding concurrency.
  /// Tracks with no square cover are remembered per (video, album)
  /// so a retry with a newly known album id re-attempts, while
  /// identical repeats never refetch.
  Future<String?> squareCoverOf(String videoId, {String? albumId}) async {
    await loadSquareCovers();
    final cached = _squareCovers[videoId];
    if (cached != null) return cached;
    final missingKey = _missingKey(videoId, albumId);
    if (_squareCoverMissing.contains(missingKey)) return null;
    final inflight = _squareCoverInflight[videoId];
    if (inflight != null) return inflight;
    final future = _resolveSquareCoverBounded(videoId, albumId: albumId);
    _squareCoverInflight[videoId] = future;
    try {
      final url = await future;
      if (url != null && url.isNotEmpty) {
        noteSquareCover(videoId, url);
      } else {
        _squareCoverMissing.add(missingKey);
      }

      return url;
    } on _CoverLookupUnavailable {
      // The lookup itself failed, so nothing can be concluded about
      // this track's art: it is deliberately not remembered as
      // missing, and the next tile to ask tries again.
      return null;
    } finally {
      unawaited(_squareCoverInflight.remove(videoId));
    }
  }

  /// Today's WEB_REMIX client version string (`1.YYYYMMDD.01.00`).
  static String clientVersion([DateTime? now]) {
    final today = (now ?? DateTime.now()).toUtc();
    final y = today.year.toString().padLeft(_versionYearDigits, '0');
    final m = today.month.toString().padLeft(2, '0');
    final d = today.day.toString().padLeft(2, '0');

    return '1.$y$m$d.01.00';
  }

  /// Posts to an InnerTube endpoint with cookie/Bearer/anonymous auth
  /// fallback.
  ///
  /// Identical concurrent requests are coalesced so a burst of the same
  /// call shares one in-flight request.
  Future<dynamic> post(String path, Map<String, dynamic> body) async {
    final bodyString = jsonEncode(body);
    final cacheKey = _createCacheKey(path, bodyString);

    // Reuse an in-flight identical request instead of duplicating it.
    final inflight = _requestCache[cacheKey];
    if (inflight != null) return inflight;

    late final Future<dynamic> requestFuture;
    requestFuture = _postWithAuth(path, bodyString, null);
    _requestCache[cacheKey] = requestFuture;
    // Drop the entry when it settles. `.ignore()` marks the derived
    // future's error as handled, so a failed request never surfaces as an
    // unhandled async error (the real callers await [requestFuture]).
    requestFuture.whenComplete(() async {
      await _requestCache.remove(cacheKey);
    }).ignore();

    return requestFuture;
  }

  /// Like [post], but [parse] runs where the body is decoded, so a large
  /// reply arrives here as models instead of a document this isolate has to
  /// rebuild map by map. Null when the request ended in an error body.
  ///
  /// Deliberately outside [post]'s in-flight cache: that cache holds one
  /// future per request, and two callers asking for different parses of the
  /// same body would collide. What uses this is cached a level up (the album
  /// memo, the shelf state), which is where the duplicates come from.
  Future<T?> postParsed<T>(
    String path,
    Map<String, dynamic> body,
    T Function(dynamic json) parse,
  ) async {
    final value = await _postWithAuth(path, jsonEncode(body), parse);

    return value is T ? value : null;
  }

  /// Loads the home feed shelves plus the mood filter chips
  /// (chipCloudRenderer titles), empty when the response has no tabs.
  Future<({List<Shelf> shelves, List<String> moods})> home() async {
    final feed = await postParsed(
      'browse',
      _bodyWith({'browseId': 'FEmusic_home'}),
      _homeFeed,
    );

    return feed ?? (shelves: const <Shelf>[], moods: const <String>[]);
  }

  /// Loads YouTube's Explore feed. Unlike the personalized home feed,
  /// which rotates and routinely omits sections, Explore carries stable
  /// editorial shelves ("New albums & singles", "Trending", "Moods &
  /// genres", …) that the home screen pins as fixed sections. Empty
  /// when the response has no tabs.
  Future<List<Shelf>> explore() async {
    final shelves = await postParsed(
      'browse',
      _bodyWith({'browseId': 'FEmusic_explore'}),
      _browseShelvesFrom,
    );

    return shelves ?? const <Shelf>[];
  }

  /// Loads the next page of items for [continuation] (a shelf's load-more
  /// token) using the same signed `browse` request the home feed uses, with
  /// the continuation token in place of `browseId`. Returns the additional
  /// items plus any continuation token the response carries for a further
  /// page, or null when the shelf is exhausted.
  Future<({List<ShelfItem> items, String? continuation})> loadMoreShelf(
    String continuation,
  ) async {
    final res = await post('browse', _bodyWith({'continuation': continuation}));
    // A continued page is not a page: it arrives as the appended items of
    // an `appendContinuationItemsAction` (or a `continuationContents`
    // renderer), which is why reading it as a tab layout found nothing and
    // the load-more button never grew its row.
    final appended =
        _appendedItems(res) ??
        nav(res, const [
          'continuationContents',
          'sectionListContinuation',
          'contents',
        ]);
    if (appended is List) {
      final items = <ShelfItem>[];
      for (final el in appended) {
        final row = parseShelfItem(el);
        if (row != null) {
          items.add(row);
          continue;
        }
        // A continuation can also carry whole shelves rather than rows:
        // read each of those and keep their items.
        final shelf = parseShelf(el);
        if (shelf != null) items.addAll(shelf.items);
      }
      if (items.isNotEmpty) {
        return (items: items, continuation: _tokenInRows(appended));
      }
    }
    // Some shelves answer with a renderer instead: read it like a page.
    final shelves = _browseShelvesFrom(res);
    if (shelves.isEmpty) {
      return (items: const <ShelfItem>[], continuation: null);
    }
    final first = shelves.first;

    return (items: first.items, continuation: first.continuation);
  }

  /// The home screen's trending sources, read from the Charts feed: the
  /// display name of the user's own country plus the worldwide chart's
  /// tracks.
  ///
  /// Explore's "Trending" shelf is region-derived (it follows the
  /// region the request comes from), so only the country row can use
  /// it; the worldwide chart lives on the Charts page behind its
  /// country filter, which starts on the request's region and lists the
  /// worldwide chart only once switched to Global. So this reads the
  /// filter first (the country's name and the Global option), switches
  /// the filter to Global and loads the chart playlist the feed then
  /// offers. Either half comes back empty when the feed, the option or
  /// the playlist is unavailable — the row just loses its name/hides.
  Future<({String? country, List<Track> tracks})> charts() async {
    final options = _chartCountryOptions(
      await post('browse', _bodyWith({'browseId': _chartsBrowseId})),
    );
    String? country;
    String? globalKey;
    final region = systemRegion();
    for (final option in options) {
      if (option.code == region) country = option.title;
      if (option.code == _globalChartCode) globalKey = option.key;
    }

    return (country: country, tracks: await _globalChartTracks(globalKey));
  }

  /// Searches YouTube Music and normalizes results into stable categories
  /// ("Songs", "Albums/EP/Singles", "Artists"), plus the best-match
  /// entity of the top-result card when the response carries one.
  ///
  /// [filter] is a server-side category key from [searchFilterParams]
  /// ("songs", "albums", …) — the same `params` token YouTube Music's own
  /// filter chips send, so a filtered search is ranked and complete
  /// server-side instead of being carved out of the "All" response.
  Future<SearchResults> search(String query, {String? filter}) async {
    final body = _bodyWith({'query': query});
    final params = filter == null ? null : searchFilterParams[filter];
    if (params != null) body['params'] = params;
    final res = await post('search', body);
    final tabs = nav(res, const [
      'contents',
      'tabbedSearchResultsRenderer',
      'tabs',
    ]);
    if (tabs is! List || tabs.isEmpty) return const SearchResults(sections: {});
    final sections = nav(tabs.first, const [
      'tabRenderer',
      'content',
      'sectionListRenderer',
      'contents',
    ]);
    if (sections is! List) return const SearchResults(sections: {});

    final collected = _collectSearchShelves(sections);
    final groups = _groupSearchItems(
      collected.raw,
      videoIds: collected.videoIds,
      audioIds: collected.audioIds,
    );
    if (canonicalMetadata(query).isNotEmpty) {
      await _completeSearchMatches(query, groups);
    } else {
      _dedupeVideoDuplicates(groups);
    }

    return SearchResults(
      sections: _searchResultSections(groups),
      // Filtered searches answer with a plain shelf, no card; the best
      // match only belongs to the "All" response.
      bestMatch: filter == null
          ? _preferAudioVersion(collected.bestMatch, groups)
          : null,
    );
  }

  /// Autocomplete suggestions for [query] via `music/get_search_suggestions`
  /// — what YouTube Music shows under the search box while typing.
  Future<List<String>> searchSuggestions(String query) async {
    final res = await post(
      'music/get_search_suggestions',
      _bodyWith({'input': query}),
    );
    final contents = nav(res, const ['contents']);
    if (contents is! List || contents.isEmpty) return const [];
    final section = nav(contents.first, const [
      'searchSuggestionsSectionRenderer',
      'contents',
    ]);
    if (section is! List) return const [];
    final out = <String>[];
    for (final item in section) {
      if (item is! Map) continue;
      final suggestion = nav(item, const [
        'searchSuggestionRenderer',
        'suggestion',
      ]);
      if (suggestion is String) {
        if (suggestion.isNotEmpty) out.add(suggestion);
        continue;
      }
      if (suggestion is Map) {
        final runs = nav(suggestion, const ['runs']);
        if (runs is List) {
          final text = runs
              .whereType<Map<dynamic, dynamic>>()
              .map((r) => r['text'])
              .whereType<String>()
              .join();
          if (text.isNotEmpty) out.add(text);
        }
      }
    }

    return out;
  }

  /// Opens an album/release page, backfilling track artists/artwork.
  ///
  /// The page lists each track as whichever upload YouTube holds for it, which
  /// for most releases is the music video; the release's own playlist holds the
  /// audio track for the very same slot. When the page points at videos, one
  /// more browse is spent so the tracks play as songs — the header, the running
  /// order and the credits stay exactly as the page gave them. [audioTracks]
  /// turns that second read off for a caller that only wants the artwork, since
  /// a page of video covers is a page of the same covers.
  Future<AlbumDetail?> album(String browseId, {bool audioTracks = true}) async {
    final res = await post('browse', _bodyWith({'browseId': browseId}));
    if (_isErrorResponse(res)) return null;
    if (!audioTracks) return buildAlbum(res, browseId);

    return buildAlbum(res, browseId, audioIds: await _albumAudioIds(res));
  }

  /// Opens an artist page (top songs + classified carousels).
  Future<ArtistDetail?> artist(String browseId) async {
    return postParsed<ArtistDetail?>(
      'browse',
      _bodyWith({'browseId': browseId}),
      buildArtist,
    );
  }

  /// Opens a playlist page, with every one of its songs.
  ///
  /// Raw `PL…` ids answer HTTP 400, so the canonical `VL…` form is tried as
  /// well, keeping the first non-error response. The playlist page carries
  /// the first rows and the token for the next ones, so the rest of the
  /// playlist is paged in: a long playlist lists all of its songs, not just
  /// the first page.
  Future<PlaylistDetail?> playlist(String browseId, {String? params}) async {
    final ids = _playlistBrowseIds(browseId);
    for (final id in ids) {
      final extra = {'browseId': id};
      if (params != null && params.isNotEmpty) extra['params'] = params;
      dynamic res;
      try {
        res = await post('browse', _bodyWith(extra));
      } on Object catch (_) {
        continue;
      }
      if (_isErrorResponse(res)) continue;
      final detail = buildPlaylist(res);
      if (detail != null) {
        final tracks = await _playlistSongs(res, detail.tracks);

        return PlaylistDetail(
          title: detail.title,
          subtitle: detail.subtitle,
          thumbnails: detail.thumbnails,
          tracks: tracks,
          author: detail.author,
          id: browseId.startsWith('VL') ? browseId.substring(2) : browseId,
          editable: detail.editable,
        );
      }
    }

    return null;
  }

  /// Resolves just the artwork of a playlist, trying the PL/VL id variants.
  Future<List<Thumbnail>> playlistArtwork(
    String browseId, {
    String? params,
  }) async {
    if (browseId.trim().isEmpty) return [];
    final ids = _playlistBrowseIds(browseId);
    for (final id in ids) {
      final extra = {'browseId': id};
      if (params != null && params.isNotEmpty) extra['params'] = params;
      dynamic res;
      try {
        res = await post('browse', _bodyWith(extra));
      } on Object catch (_) {
        continue;
      }
      final thumbs = playlistArtworkThumbs(res);
      if (thumbs.isNotEmpty) return thumbs;
    }

    return [];
  }

  /// Returns the up-next queue for a video, optionally within a playlist.
  Future<List<Track>> upNext(String videoId, {String? playlistId}) async {
    final res = await _nextResponse(videoId, playlistId: playlistId);
    if (_isErrorResponse(res)) return [];

    return panelsOf(res);
  }

  /// Liked songs of the signed-in account.
  ///
  /// The list is YouTube's "Liked Music" playlist (`VLLM`) — the
  /// playlist the YouTube Music sidebar links to as *Liked songs* —
  /// and nothing else: no library shelf, no other source. Every
  /// entry of that playlist is listed, whatever it holds: official
  /// music videos, user uploads and album tracks all count as liked
  /// songs.
  ///
  /// The playlist is read in its "Newest first" order, so the list
  /// reads newest-like first (and the first page already is the newest
  /// songs, not an arbitrary slice of the playlist). The rows also
  /// carry the like timestamp (`playlistItemData.voteSortValue`), which
  /// orders the list when the sorted order is unavailable.
  ///
  /// The count the playlist's header reports ([likedCount]) counts every
  /// entry of the playlist, while its shelf renders only the ones it
  /// can show, so the two differ — as they do in YouTube Music itself.
  ///
  /// Null when the playlist could not be read (a transport failure or an
  /// error answer): the caller keeps what it had instead of showing an
  /// empty liked list.
  Future<List<Track>?> likedVideos({int max = 2000}) async {
    if (auth == const AuthSession.anonymous()) return const [];
    try {
      final rows = await _likedRows(limit: max);
      if (rows == null) return null;
      final seen = <String>{};
      final dated = <({Track track, int likedAt, int order})>[];
      final undated = <Track>[];
      for (final row in rows) {
        if (!seen.add(row.track.videoId)) continue;
        final likedAt = row.likedAt;
        if (likedAt == null) {
          undated.add(row.track);
        } else {
          dated.add((track: row.track, likedAt: likedAt, order: dated.length));
        }
      }
      // Newest like first; songs liked within the same second keep the
      // order the playlist listed them in.
      dated.sort((a, b) {
        final byTime = b.likedAt.compareTo(a.likedAt);

        return byTime != 0 ? byTime : a.order.compareTo(b.order);
      });
      final out = <Track>[...dated.map((e) => e.track), ...undated];

      return out.length <= max ? out : out.sublist(0, max);
    } on Object catch (_) {
      return null;
    }
  }

  /// Account playlists from the library's "liked playlists" page.
  ///
  /// The page lists the account's own playlists (`VL…` browse ids)
  /// plus the special rows YouTube mixes in (liked music, radio
  /// mixes, the episode queue). Only real playlists are returned, with
  /// their `PL…` id so edits and opens address the same playlist.
  ///
  /// Null when the page could not be read: an empty library and a failed
  /// one must not look the same to the caller.
  Future<List<AccountPlaylist>?> libraryPlaylists() async {
    if (auth == const AuthSession.anonymous()) return const [];
    try {
      final res = await post(
        'browse',
        _bodyWith({'browseId': 'FEmusic_liked_playlists'}),
      );
      if (_isErrorResponse(res)) return null;
      final out = <AccountPlaylist>[];
      for (final node in findAll(res, 'musicTwoRowItemRenderer')) {
        final pl = _parseLibraryPlaylistNode(node);
        if (pl != null) out.add(pl);
      }

      return out;
    } on Object catch (_) {
      return null;
    }
  }

  /// Followed artists (channels the account subscribes to) from the
  /// library's artist corpus; null when it could not be read.
  Future<List<BrowseItem>?> libraryArtists({int max = 50}) async {
    if (auth == const AuthSession.anonymous()) return const [];
    try {
      final res = await post(
        'browse',
        _bodyWith({'browseId': 'FEmusic_library_corpus_artists'}),
      );
      if (_isErrorResponse(res)) return null;
      final out = <BrowseItem>[];
      for (final li in findAll(res, 'musicResponsiveListItemRenderer')) {
        final item = parseBrowseItem(li);
        if (item == null) continue;
        out.add(item);
        if (out.length >= max) break;
      }

      return out;
    } on Object catch (_) {
      return null;
    }
  }

  /// Tracks of one account playlist, in playlist order.
  ///
  /// The playlist page is browsed by its `VL` browse id and the rows are
  /// parsed like any other list. Continuations are walked until the list
  /// runs out, [max] rows are read or 40 pages are spent, so a long
  /// playlist arrives whole and a huge one is cut rather than crawled
  /// forever.
  Future<List<Track>> playlistTracks(
    String playlistId, {
    int max = 5000,
  }) async {
    if (playlistId.trim().isEmpty) return const [];
    try {
      final out = <Track>[];
      var page = await postParsed(
        'browse',
        _bodyWith({'browseId': 'VL$playlistId'}),
        _playlistTracksPage,
      );
      if (page != null && page.error) return const [];
      for (var i = 0; i < _maxBrowsePages; i++) {
        if (page == null) break;
        out.addAll(page.tracks);
        if (out.length >= max) return out.take(max).toList();
        final token = page.continuation;
        if (token == null) break;
        page = await postParsed(
          'browse',
          _bodyWith({'continuation': token}),
          _playlistTracksPage,
        );
      }

      return out;
    } on Object catch (_) {
      return const [];
    }
  }

  /// The `setVideoId` of a track inside an account playlist, or null
  /// when the playlist does not contain it. The id is what the
  /// playlist-edit endpoint needs to remove the row.
  Future<String?> playlistItemId(String playlistId, String videoId) async {
    if (playlistId.trim().isEmpty || videoId.trim().isEmpty) return null;
    try {
      var res = await post('browse', _bodyWith({'browseId': 'VL$playlistId'}));
      if (_isErrorResponse(res)) return null;
      for (var page = 0; page < _maxBrowsePages; page++) {
        for (final node in findAll(res, 'playlistEditEndpoint')) {
          final bid = str(nav(node, const ['playlistId']));
          if (bid != null && bid != playlistId) continue;
          final actions = nav(node, const ['actions']);
          if (actions is! List) continue;
          for (final a in actions) {
            if (str(nav(a, const ['action'])) != 'ACTION_REMOVE_VIDEO') {
              continue;
            }
            if (str(nav(a, const ['removedVideoId'])) != videoId) continue;

            return str(nav(a, const ['setVideoId']));
          }
        }
        final token = _continuationToken(res);
        if (token == null) break;
        res = await post('browse', _bodyWith({'continuation': token}));
        if (_isErrorResponse(res)) break;
      }

      return null;
    } on Object catch (_) {
      return null;
    }
  }

  /// Creates a playlist and returns its `PL…` id, or null on failure.
  Future<String?> createPlaylist(String title) async {
    try {
      final res = await post(
        'playlist/create',
        _bodyWith({'title': title, 'privacyStatus': 'PRIVATE'}),
      );
      if (_isErrorResponse(res)) return null;
      final id = str(nav(res, const ['playlistId']));

      return (id != null && id.isNotEmpty) ? id : null;
    } on Object catch (_) {
      return null;
    }
  }

  /// Renames a playlist. Returns true when YouTube confirms the edit.
  Future<bool> renamePlaylist(String playlistId, String title) async {
    if (playlistId.trim().isEmpty) return false;
    try {
      final res = await post('browse/edit_playlist', {
        ..._bodyWith({}),
        'playlistId': playlistId,
        'actions': [
          {'action': 'ACTION_SET_PLAYLIST_NAME', 'playlistName': title},
        ],
      });

      return str(nav(res, const ['status'])) == 'STATUS_SUCCEEDED';
    } on Object catch (_) {
      return false;
    }
  }

  /// Deletes a playlist. Returns true when YouTube confirms the delete.
  Future<bool> deletePlaylist(String playlistId) async {
    if (playlistId.trim().isEmpty) return false;
    try {
      final res = await post(
        'playlist/delete',
        _bodyWith({'playlistId': playlistId}),
      );

      return !_isErrorResponse(res);
    } on Object catch (_) {
      return false;
    }
  }

  /// Adds a track to a playlist.
  Future<bool> addToPlaylist(String playlistId, String videoId) async {
    if (playlistId.trim().isEmpty || videoId.trim().isEmpty) return false;
    try {
      final res = await post('browse/edit_playlist', {
        ..._bodyWith({}),
        'playlistId': playlistId,
        'actions': [
          {'action': 'ACTION_ADD_VIDEO', 'addedVideoId': videoId},
        ],
      });

      return str(nav(res, const ['status'])) == 'STATUS_SUCCEEDED';
    } on Object catch (_) {
      return false;
    }
  }

  /// Removes a track from a playlist. [setVideoId] comes from
  /// [playlistItemId]; without it the row cannot be addressed.
  Future<bool> removeFromPlaylist(
    String playlistId,
    String videoId,
    String setVideoId,
  ) async {
    if (playlistId.trim().isEmpty || setVideoId.trim().isEmpty) return false;
    try {
      final res = await post('browse/edit_playlist', {
        ..._bodyWith({}),
        'playlistId': playlistId,
        'actions': [
          {
            'setVideoId': setVideoId,
            'action': 'ACTION_REMOVE_VIDEO',
            'removedVideoId': videoId,
          },
        ],
      });

      return str(nav(res, const ['status'])) == 'STATUS_SUCCEEDED';
    } on Object catch (_) {
      return false;
    }
  }

  /// Subscribes to a channel. Returns true when YouTube confirms it.
  Future<bool> subscribeTo(String channelId) =>
      _setSubscription('subscription/subscribe', channelId);

  /// Unsubscribes from a channel.
  Future<bool> unsubscribeFrom(String channelId) =>
      _setSubscription('subscription/unsubscribe', channelId);

  /// The signed-in channel's own id, read from the account menu's
  /// "Your channel" entry.
  Future<String?> ownChannelId() async {
    try {
      final res = await post('account/account_menu', _bodyWith({}));
      if (_isErrorResponse(res)) return null;
      for (final node in findAll(res, 'compactLinkRenderer')) {
        final title = runsText(nav(node, const ['title', 'runs']));
        if (title != 'Your channel') continue;
        final id = str(
          nav(node, const ['navigationEndpoint', 'browseEndpoint', 'browseId']),
        );
        if (id != null && id.isNotEmpty) return id;
      }

      return null;
    } on Object catch (_) {
      return null;
    }
  }

  /// The signed-in account's own channel avatar (square profile pic).
  Future<String?> accountAvatar() async {
    try {
      final res = await post('account/account_menu', _bodyWith({}));
      if (_isErrorResponse(res)) return null;
      for (final node in findAll(res, 'accountPhoto')) {
        final thumbs = nav(node, const ['thumbnails']);
        if (thumbs is List && thumbs.isNotEmpty) {
          return str((thumbs.last as Map?)?['url']);
        }
      }

      return null;
    } on Object catch (_) {
      return null;
    }
  }

  /// Square avatar of one channel, read from the channel's own page.
  ///
  /// Channel pages only render under the WEB client (the music client
  /// answers them empty), so this request uses that client context.
  Future<String?> channelAvatar(String channelId) async {
    if (channelId.trim().isEmpty) return null;
    try {
      final res = await post('browse', {
        'context': {
          'client': {
            'clientName': 'WEB',
            'clientVersion': webClientVersion,
            'hl': 'en',
          },
          'user': <String, dynamic>{},
        },
        'browseId': channelId,
      });
      if (_isErrorResponse(res)) return null;
      for (final node in findAll(res, 'decoratedAvatarViewModel')) {
        final sources =
            nav(node, const [
              'avatar',
              'avatarViewModel',
              'image',
              'sources',
            ]) ??
            nav(node, const ['avatarViewModel', 'image', 'sources']);
        if (sources is! List || sources.isEmpty) continue;
        var best = '';
        var bestWidth = -1;
        for (final s in sources) {
          final w = intOrNull(nav(s, const ['width'])) ?? 0;
          if (w > bestWidth) {
            bestWidth = w;
            best = str(nav(s, const ['url'])) ?? '';
          }
        }
        if (best.isNotEmpty) return best;
      }

      return null;
    } on Object catch (_) {
      return null;
    }
  }

  /// Avatars of several channels, keyed by channel id. Channels whose
  /// avatar cannot be read are absent from the map.
  Future<Map<String, String>> channelAvatars(
    List<String> ids, {
    int concurrency = 8,
  }) async {
    final unique = _uniqueIds(ids);
    if (unique.isEmpty) return const {};
    final out = <String, String>{};
    // One request per artist, so a library page must not fire them all at
    // once: a signed-in library holds hundreds of them.
    final results = await _inBatches(unique, concurrency, (id) async {
      try {
        return (id, await channelAvatar(id));
      } on Object catch (_) {
        return (id, null);
      }
    });
    for (final (id, url) in results) {
      if (url != null && url.isNotEmpty) out[id] = url;
    }

    return out;
  }

  /// Public like count of a video, read from the watch-next response.
  ///
  /// The response carries one count per possible like state; the one
  /// matching the viewer's current state is the real count.
  Future<int?> videoLikeCount(String videoId) async {
    if (videoId.trim().isEmpty) return null;
    try {
      final res = await post(
        'next',
        _bodyWith({'videoId': videoId, 'queueContext': ''}),
      );
      if (_isErrorResponse(res)) return null;
      final entity = findFirst(res, 'likeCountEntity');
      if (entity is! Map) return null;
      final status = str(nav(res, const ['likeStatus']));
      final key = switch (status) {
        'LIKE' => 'likeCountIfLikedNumber',
        'DISLIKE' => 'likeCountIfDislikedNumber',
        _ => 'likeCountIfIndifferentNumber',
      };
      final raw =
          str(nav(entity, [key])) ??
          str(nav(entity, const ['likeCountIfIndifferentNumber']));

      return int.tryParse(raw ?? '');
    } on Object catch (_) {
      return null;
    }
  }

  /// Reads the YTM watch-history page (`FEmusic_history`): per-video
  /// play counts plus the parsed tracks (most recent first) so heavy
  /// rotation from other sessions can join the quick-picks pool on
  /// this device. History lists every play, so repeats count like
  /// the local play-count map does. Empty when signed out or on any
  /// failure — callers keep existing counts then. One page only
  /// (a few hundred entries); no continuation chasing.
  /// The watch history's per-section counts and its tracks, or null when the
  /// history could not be read (a failed read must not look like an empty
  /// one).
  Future<({Map<String, int> counts, List<Track> tracks})?> historySnapshot({
    int maxItems = 500,
  }) async {
    if (auth == const AuthSession.anonymous()) {
      return (counts: <String, int>{}, tracks: const <Track>[]);
    }
    try {
      final res = await post(
        'browse',
        _bodyWith({'browseId': 'FEmusic_history'}),
      );
      if (_isErrorResponse(res)) return null;

      return parseHistory(res, maxItems: maxItems);
    } on Object catch (_) {
      return null;
    }
  }

  /// Resolves full metadata (artists/album/artwork/like-state) for one
  /// track without playing it: one watch-next call carries the canonical
  /// panel data plus the like state, then the album page fills kind/year.
  Future<Track> enrichTrack(Track track) async {
    var result = track;
    dynamic res;
    try {
      res = await _nextResponse(track.videoId);
    } on Object catch (_) {
      res = null;
    }
    final panel = res == null ? null : panelFor(res, track.videoId);

    if (result.rating == RatingStatus.unknown) {
      final fetched = _fetchedRating(res, panel);
      if (fetched != RatingStatus.unknown) {
        result = result.copyWith(rating: fetched);
      }
    }
    if (panel != null) {
      result = _applyPanel(result, panel);
      // Remember the resolved square cover so lists can show it too.
      final sqCover = _largestSquareThumb(result.thumbnails);
      if (sqCover != null) noteSquareCover(result.videoId, sqCover);
    }

    return _fillAlbumDetails(result);
  }

  /// Enriches many tracks concurrently while preserving order; failures
  /// keep the input.
  Future<List<Track>> enrichTracks(
    List<Track> tracks, {
    int concurrency = 8,
  }) async {
    if (tracks.isEmpty) return tracks;
    final results = await _inBatches(tracks, concurrency, (t) async {
      try {
        return MapEntry(t.videoId, await enrichTrack(t));
      } on Object catch (_) {
        return MapEntry(t.videoId, t);
      }
    });
    final enriched = {for (final e in results) e.key: e.value};

    return tracks.map((t) => enriched[t.videoId] ?? t).toList();
  }

  /// One watch-next read for [videoId]: its like state plus the lengths of
  /// every queue row the response carries.
  ///
  /// The signed-in queue pass already makes this call per row to read like
  /// states, and those responses carry the queue's `lengthText` values
  /// (always for the row itself, and for album/playlist/radio plays for
  /// the whole context) — so queue durations cost no extra request.
  ///
  /// Returns null when the request itself failed; a result with an unknown
  /// rating and no entry for [videoId] means the response carried no
  /// length for that row.
  Future<({RatingStatus rating, Map<String, int> durations})?> watchInfo(
    String videoId,
  ) async {
    if (videoId.trim().isEmpty) return null;
    dynamic res;
    try {
      res = await post(
        'next',
        _bodyWith({'videoId': videoId, 'queueContext': ''}),
      );
    } on Object catch (_) {
      return null;
    }
    if (res == null || _isErrorResponse(res)) return null;
    final durations = <String, int>{};
    var rating = RatingStatus.unknown;
    for (final panel in findAll(res, 'playlistPanelVideoRenderer')) {
      final t = parsePanelVideo(panel);
      if (t == null) continue;
      if (t.durationSec > 0) durations[t.videoId] = t.durationSec;
      if (t.videoId == videoId) rating = t.rating;
    }
    final overlay = _overlayLikeStatus(res);
    if (overlay != null && overlay.trim().isNotEmpty) {
      rating = RatingStatus.fromValue(overlay);
    }

    return (rating: rating, durations: durations);
  }

  /// Batch [watchInfo] reads with bounded concurrency, keyed by the
  /// requested id. Failed reads are absent from the map, so callers keep
  /// their current state instead of caching a gap.
  Future<Map<String, ({RatingStatus rating, Map<String, int> durations})>>
  watchInfos(List<String> videoIds, {int concurrency = 8}) async {
    final ids = _uniqueIds(videoIds);
    final out = <String, ({RatingStatus rating, Map<String, int> durations})>{};
    if (ids.isEmpty) return out;
    final values = await _inBatches(
      ids,
      concurrency,
      (id) async => MapEntry(id, await watchInfo(id)),
    );
    for (final e in values) {
      final info = e.value;
      if (info != null) out[e.key] = info;
    }

    return out;
  }

  /// Reads the like state of a video from the player overlay or queue panel.
  Future<RatingStatus> rating(String videoId) async =>
      (await watchInfo(videoId))?.rating ?? RatingStatus.unknown;

  /// Reads like states for many videos concurrently, skipping unknown ones.
  Future<Map<String, RatingStatus>> ratings(
    List<String> videoIds, {
    int concurrency = 8,
  }) async {
    final ids = _uniqueIds(videoIds);
    if (ids.isEmpty) return {};
    final out = <String, RatingStatus>{};
    final values = await _inBatches(
      ids,
      concurrency,
      (id) async => MapEntry(id, await rating(id)),
    );
    for (final e in values) {
      if (e.value != RatingStatus.unknown) out[e.key] = e.value;
    }

    return out;
  }

  /// Sets the like state of a video. Dislikes work here.
  Future<bool> rate(String videoId, RatingStatus rating) async {
    if (videoId.trim().isEmpty || rating == RatingStatus.unknown) {
      return false;
    }
    final endpoint = switch (rating) {
      RatingStatus.like => 'like/like',
      RatingStatus.dislike => 'like/dislike',
      RatingStatus.indifferent => 'like/removelike',
      RatingStatus.unknown => null,
    };
    if (endpoint == null) return false;
    try {
      final res = await post(endpoint, {
        'context': _context(),
        'target': {'videoId': videoId},
      });

      return !_isErrorResponse(res);
    } on Object catch (_) {
      return false;
    }
  }

  /// Reports a player event to YouTube's feedback pipeline.
  Future<bool> feedback(
    String videoId,
    String type,
    int currentTimeMs, {
    String cpn = '',
  }) async {
    if (videoId.trim().isEmpty) return false;
    try {
      final event = {
        'videoId': videoId,
        'currentTime': currentTimeMs,
        'type': type,
        if (cpn.isNotEmpty) 'cpn': cpn,
      };
      final res = await post('feedback', {
        'context': _context(),
        'actions': [
          {'action': 'playerEvent', 'playerEvent': event},
        ],
      });

      return !_isErrorResponse(res);
    } on Object catch (_) {
      return false;
    }
  }

  /// Play count for [videoId] from the player endpoint's `videoDetails`.
  /// Queue and playlist rows carry no views string, and search "1.2M plays"
  /// is a display string — the raw count lives only in `videoDetails`.
  /// Returns 0 on failure or when the field is missing.
  Future<int> viewCount(String videoId) async {
    if (videoId.trim().isEmpty) return 0;
    try {
      final res = await post('player', {
        'context': _context(),
        'videoId': videoId,
        'racyCheckOk': true,
        'contentCheckOk': true,
      });
      if (_isErrorResponse(res)) return 0;
      final vc = str(nav(res, const ['videoDetails', 'viewCount']));

      return int.tryParse(vc ?? '') ?? 0;
    } on Object catch (_) {
      return 0;
    }
  }

  /// Fetches fresh watchtime session tokens for [videoId] via the player
  /// endpoint. Needs `racyCheckOk`/`contentCheckOk` or the endpoint
  /// answers 400.
  Future<WatchtimeContext?> watchtimeContext(String videoId) async {
    if (videoId.trim().isEmpty) return null;
    try {
      final res = await post('player', {
        'context': _context(),
        'videoId': videoId,
        'playbackContext': {
          'contentPlaybackContext': {'html5Preference': 'HTML5_PREF_WANTS'},
        },
        'racyCheckOk': true,
        'contentCheckOk': true,
      });
      if (_isErrorResponse(res)) return null;
      final base =
          str(
            nav(res, const [
              'playbackTracking',
              'videostatsWatchtimeUrl',
              'baseUrl',
            ]),
          ) ??
          '';
      final query = <String, String>{};
      final queryString = base.contains('?')
          ? base.split('?').sublist(1).join('?')
          : '';
      for (final part in queryString.split('&')) {
        final i = part.indexOf('=');
        if (i < 0) continue;
        query[part.substring(0, i)] = part.substring(i + 1);
      }
      final ei = query['ei'] ?? '';
      final plid = query['plid'] ?? '';
      if (ei.isEmpty || plid.isEmpty) return null;
      final lenStr = str(nav(res, const ['videoDetails', 'lengthSeconds']));
      final len =
          double.tryParse(lenStr ?? '') ??
          double.tryParse(query['len'] ?? '') ??
          0.0;

      return WatchtimeContext(
        ei: ei,
        plid: plid,
        of: query['of'] ?? '',
        vm: query['vm'] ?? '',
        lenSec: len,
        ptrackingUrl: str(
          nav(res, const ['playbackTracking', 'ptrackingUrl', 'baseUrl']),
        ),
      );
    } on Object catch (_) {
      return null;
    }
  }

  /// Reports playback to YouTube's watchtime endpoints so
  /// history/recaps record the listen.
  ///
  /// Mirrors the real YTM web client (captured 2026-09-27): for new tracks
  /// (`startSec == 0.0`) fires the `ptracking` pixel, then a
  /// `stats/playback` POST to create the watch record, then
  /// `stats/watchtime` POST heartbeats; every stats POST carries
  /// `{"session_token": <XSRF_TOKEN>}` as a JSON body plus the
  /// player-minted `ei`/`plid`/`of`/`vm` session params. A `feedback` POST
  /// with a playerEvent is also sent, it returns structured JSON, giving
  /// a real success/failure signal, since the beacons answer HTTP 204
  /// (blind ack) for all well-formed requests.
  ///
  /// End-to-end verified: this sequence lands in `FEmusic_history` within
  /// ~2 minutes; the previous hand-built URLs (form-encoded token, no
  /// session params) never did.
  /// Sends the watchtime beacon sequence for [beacon]: the opening
  /// `stats/playback` record for new tracks, the `stats/watchtime`
  /// heartbeat, and the structured `feedback` playerEvent. Returns true
  /// when at least one beacon accepted the request.
  Future<bool> reportWatchtime(WatchtimeBeacon beacon) async {
    final videoId = beacon.videoId;
    final cpn = beacon.cpn;
    final startSec = beacon.startSec;
    final currentSec = beacon.currentSec;
    final state = beacon.state.wireName;
    if (videoId.trim().isEmpty || cpn.trim().isEmpty) return false;
    final referer = 'https://music.youtube.com/watch?v=$videoId';
    final token = await _resolveXsrfToken();
    // Per-playback session tokens: fetched once per cpn, reused for the
    // track's heartbeats. A later heartbeat retries the fetch when the
    // first attempt failed transiently.
    final ctx = await _resolveWatchtimeContext(videoId, cpn);
    final (:lactMs, :rtn, :rti) = _beaconTiming(cpn);

    var beaconOk = false;
    if (state == 'playing' && startSec == 0.0) {
      // stats/playback creates the watch record that stats/watchtime
      // then updates. Fires only for new tracks so we don't spam
      // playback-record creation on every heartbeat.
      if (ctx != null) {
        final ptracking = ctx.ptrackingUrl;
        if (ptracking != null && ptracking.isNotEmpty) {
          try {
            await getBeacon(ptracking, referer);
          } on Object catch (_) {}
        }
        try {
          await postBeacon(_playbackUrl(ctx, beacon, lactMs), referer, token);
        } on Object catch (_) {}
        try {
          final code = await postBeacon(
            _watchtimeUrl(ctx, beacon, lactMs, rtn, rti),
            referer,
            token,
          );
          beaconOk = code >= _httpOk && code < _httpRedirect;
        } on Object catch (_) {}
      }
    } else if (ctx != null) {
      try {
        final code = await postBeacon(
          _watchtimeUrl(ctx, beacon, lactMs, rtn, rti),
          referer,
          token,
        );
        beaconOk = code >= _httpOk && code < _httpRedirect;
      } on Object catch (_) {}
    }

    // The stats/watchtime beacon returns 204 (blind ack) for all
    // well-formed requests, so always also fire a feedback playerEvent:
    // the InnerTube POST returns a structured response, giving us a
    // real success/failure signal.
    final eventType = state == 'playing' && startSec == 0.0
        ? 'playerPlay'
        : state == 'paused'
        ? 'playerPause'
        : 'progressHeartbeat';
    var fb = false;
    try {
      fb = await feedback(
        videoId,
        eventType,
        (currentSec * 1000).toInt(),
        cpn: cpn,
      );
    } on Object catch (_) {}

    return beaconOk || fb;
  }

  /// Authenticated beacons for stats/* endpoints. The YTM web client sends
  /// stats/playback and stats/watchtime as POST with JSON
  /// `{"session_token": <value>}` in the body, that, together with the
  /// player-minted ei/plid/of/vm session params, is what causes plays to
  /// be recorded in listening history.
  ///
  /// stats/* beacons return 204 as a *blind ack* for ALL well-formed
  /// requests, even anonymous ones. The server does not tell us whether
  /// the watch record was actually created. We MUST try every available
  /// auth candidate, not short-circuit on the first 204.
  Future<int> postBeacon(
    String url,
    String referer,
    String? sessionToken,
  ) async {
    AuthSession? provided;
    try {
      provided = await authProvider?.call();
    } on Object catch (_) {
      provided = null;
    }
    final session = provided ?? auth;
    final cookieAuth = auth;
    final bearerAuth = session;

    final candidates = <AuthSession>[];
    // 1. Cookie + SAPISIDHASH (primary: web-client auth pattern).
    if ((cookieAuth.cookie ?? '').isNotEmpty) {
      candidates.add(cookieAuth);
    }
    // 2. Combined: Cookie + Bearer (no SAPISIDHASH, let server choose).
    if (!identical(cookieAuth, bearerAuth) &&
        (cookieAuth.cookie ?? '').isNotEmpty &&
        (bearerAuth.accessToken ?? '').isNotEmpty) {
      candidates.add(
        AuthSession(
          cookie: cookieAuth.cookie,
          accessToken: bearerAuth.accessToken,
        ),
      );
    }
    // 3. Bearer only (fallback for token-only sessions).
    if (!identical(cookieAuth, bearerAuth) &&
        (bearerAuth.cookie ?? '').isEmpty &&
        (bearerAuth.accessToken ?? '').isNotEmpty) {
      candidates.add(bearerAuth);
    }

    var lastStatus = -1;
    for (final candidate in candidates) {
      try {
        final int status;
        if (sessionToken != null && sessionToken.isNotEmpty) {
          final safeToken = sessionToken
              .replaceAll(r'\', r'\\')
              .replaceAll('"', r'\"');
          final headers = _beaconHeaders(referer, candidate, json: true);
          final res = await _dio
              .postUri<String>(
                Uri.parse(url),
                data: '{"session_token":"$safeToken"}',
                options: Options(headers: headers),
              )
              .timeout(const Duration(seconds: 30));
          status = res.statusCode ?? -1;
        } else {
          status = await _getBeaconStatus(url, referer, candidate);
        }
        if (status >= _httpOk && status < _httpRedirect) lastStatus = status;
        // DO NOT return on first 204, it's a blind ack. Try ALL
        // candidates so a valid cookie session is always exercised even
        // when Bearer succeeds first.
      } on Object catch (_) {}
    }

    return lastStatus;
  }

  /// Authenticated GET pixel (ptracking). Best-effort: ignores status.
  Future<void> getBeacon(String url, String referer) async {
    AuthSession? provided;
    try {
      provided = await authProvider?.call();
    } on Object catch (_) {
      provided = null;
    }
    final session = provided ?? auth;
    final candidates = <AuthSession>[];
    for (final candidate in [auth, session]) {
      if ((candidate.cookie ?? '').isEmpty &&
          (candidate.accessToken ?? '').isEmpty) {
        continue;
      }
      if (candidates.any(
        (c) =>
            c.cookie == candidate.cookie &&
            c.sapisidHash == candidate.sapisidHash &&
            c.accessToken == candidate.accessToken,
      )) {
        continue;
      }
      candidates.add(candidate);
    }
    for (final candidate in candidates) {
      try {
        final headers = _beaconHeaders(referer, candidate);
        await _dio
            .getUri<String>(Uri.parse(url), options: Options(headers: headers))
            .timeout(const Duration(seconds: 30));
      } on Object catch (_) {}
    }
  }

  /// Fetches the `XSRF-TOKEN` session token from the YTM page HTML so stats
  /// beacons record listening history.
  Future<String?> fetchSessionToken() async {
    final cookie = auth.cookie;
    if (cookie == null) return null;
    try {
      final res = await _dio
          .getUri<String>(
            Uri.parse(_origin),
            options: Options(
              headers: {
                'User-Agent': _userAgent,
                'Cookie': cookie,
                'Accept-Language': 'en-US,en;q=0.5',
              },
            ),
          )
          .timeout(const Duration(seconds: 30));
      final m = RegExp(r'''["']XSRF_TOKEN["'\s]*:\s*["']([^"']+)["']''')
          .firstMatch(res.data ?? '');
      final token = m?.group(1);
      if (token == null || token.trim().isEmpty) return null;

      return token;
    } on Object catch (_) {
      return null;
    }
  }

  /// Checks whether the saved session can actually read the library
  /// (stronger than account_menu, which is finicky about auth shape).
  /// Logs diagnostics.
  ///
  /// The verdict separates a rejected cookie from a check that never got
  /// an answer: one timeout used to read as an expired session, which
  /// showed the "session expired" banner to a signed-in user and threw
  /// away a valid cookie they had just pasted.
  Future<LoginCheck> verifyLogin() async {
    final dynamic res;
    try {
      res = await post(
        'browse',
        _bodyWith({'browseId': 'FEmusic_library_landing'}),
      );
    } on Object catch (e) {
      _log.d('library: unreachable ${_clip(e.toString(), _logClipChars)}');

      return LoginCheck.unreachable;
    }
    if (_isErrorResponse(res)) {
      final text = _clip(res.toString(), _logClipChars);
      _log.d('library: top-level error: $text');

      // A throttled or failing server says nothing about the cookie.
      return _looksServerSide(res)
          ? LoginCheck.unreachable
          : LoginCheck.rejected;
    }
    final blocks =
        findAll(res, 'musicShelfRenderer').length +
        findAll(res, 'musicCarouselShelfRenderer').length +
        findAll(res, 'gridRenderer').length;
    _log.d('library: content blocks=$blocks');
    if (blocks > 0) return LoginCheck.ok;

    // An answer with no shelves is not a refusal: a brand-new account with
    // nothing saved renders exactly this, and so does a page whose shape
    // YouTube reshaped. A dead cookie comes back as an error body (above)
    // or as a sign-in page with its own cards, so nothing here is proof.
    return LoginCheck.unreachable;
  }

  /// Returns the signed-in account name, or null when anonymous/failing.
  Future<String?> accountName() async {
    if (auth == const AuthSession.anonymous()) return null;
    try {
      final res = await post('account/account_menu', _contextBlock());
      for (final node in findAll(res, 'accountName')) {
        final text = runsText(nav(node, const ['runs']));
        if (text.trim().isNotEmpty) return text;
      }
      for (final node in findAll(res, 'accountName')) {
        final text = str(nav(node, const ['simpleText']));
        if (text != null && text.trim().isNotEmpty) return text;
      }

      return null;
    } on Object catch (_) {
      return null;
    }
  }

  /// Missing-cover key: the video plus its known album (empty when
  /// unknown), so gaining an album id retries a track condemned
  /// without one.
  static String _missingKey(String videoId, String? albumId) =>
      '$videoId|${(albumId != null && albumId.isNotEmpty) ? albumId : ''}';

  /// The audio track id of each slot of the release [res] lists.
  ///
  /// Empty when the page already lists audio tracks, when it names no release
  /// playlist, or when that playlist cannot be read: the page is then left
  /// exactly as it came. Continuations are followed like any other playlist's,
  /// so a release too long for one page still maps whole.
  Future<Map<String, String>> _albumAudioIds(dynamic res) async {
    if (!albumPlaysVideos(res)) return const {};
    final playlistId = albumAudioPlaylistId(res);
    if (playlistId == null) return const {};
    final out = <String, String>{};
    try {
      var page = await post('browse', _bodyWith({'browseId': 'VL$playlistId'}));
      for (var i = 0; i < _maxBrowsePages; i++) {
        if (_isErrorResponse(page)) break;
        out.addAll(albumAudioIds(page));
        final token = _continuationToken(page);
        if (token == null) break;
        page = await post('browse', _bodyWith({'continuation': token}));
      }
    } on Object catch (_) {
      // The extra read refines the page; failing it is no reason to fail the
      // album that carries it.
    }

    return out;
  }

  /// Album page for cover resolution, memoized (failures re-fetch).
  Future<AlbumDetail?> _albumForCover(String albumId) async {
    final hit = _coverAlbums[albumId];
    if (hit != null) return hit;
    final detail = await album(albumId, audioTracks: false);
    if (detail != null) {
      _trimAlbumCache(_coverAlbums);
      _coverAlbums[albumId] = detail;
    }

    return detail;
  }

  /// Drops the oldest entries of [cache] past [_albumCacheCap].
  static void _trimAlbumCache(Map<String, AlbumDetail> cache) {
    while (cache.length >= _albumCacheCap) {
      cache.remove(cache.keys.first);
    }
  }

  Future<void> _loadSquareCovers() async {
    final db = localCache;
    if (db == null) return;
    try {
      final stored = await db.loadAllSquareCovers();
      stored.forEach((videoId, url) {
        _squareCovers.putIfAbsent(videoId, () => url);
      });
    } on Object catch (_) {}
  }

  void _enqueueSquareCoverWrite(Future<void> Function() write) {
    _squareCoverWrites = _squareCoverWrites.then((_) async {
      try {
        await write();
      } on Object catch (_) {}
    });
  }

  Future<String?> _resolveSquareCoverBounded(
    String videoId, {
    String? albumId,
  }) async {
    while (_squareCoverActive >= _maxSquareCoverInflight) {
      final slot = _squareCoverSlot ??= Completer<void>();
      await slot.future;
    }
    _squareCoverActive++;
    try {
      return await _resolveSquareCover(videoId, albumId: albumId);
    } finally {
      _squareCoverActive--;
      final slot = _squareCoverSlot;
      _squareCoverSlot = null;
      slot?.complete();
    }
  }

  /// Resolves the square cover for [videoId] from the watch-next
  /// panel's own row: for songs its last thumbnail is the square
  /// hi-res art, taken as-is — no ranking, no detour. Taken only
  /// when square (explicit dimensions or the `=w-h` URL shape):
  /// music-video rows end in a 16:9 still, which falls through to
  /// the fetched album art, then to missing. Only the row's own art
  /// ever counts — the first panel track carrying square art is
  /// often a *different* song, and stamping that as this video's
  /// cover would be wrong, not just letterboxed. A lookup that never
  /// answered (throttled, timed out, error body) throws instead of
  /// answering, so one hiccup cannot condemn the track for the
  /// session; only a real panel that carries no square art does.
  Future<String?> _resolveSquareCover(String videoId, {String? albumId}) async {
    final res = await _fetchWithRetry(() => _nextResponse(videoId));
    if (res == null || _isErrorResponse(res)) {
      throw const _CoverLookupUnavailable();
    }
    final url = _ownRowLastThumb(res, videoId);
    if (url != null) return url;
    if (albumId != null && albumId.isNotEmpty) {
      final detail = await _fetchWithRetry(() => _albumForCover(albumId));
      if (detail != null) {
        final url = _largestSquareThumb(detail.thumbnails);
        if (url != null) return url;
      }
    }

    return null;
  }

  /// Last thumbnail of the watch-next row for [videoId], or null
  /// unless it is square. Reads the raw response (not the merged
  /// track thumbs) so the pick is exactly the row's final entry.
  static String? _ownRowLastThumb(dynamic res, String videoId) {
    final contents = nav(res, const [
      'contents',
      'singleColumnMusicWatchNextResultsRenderer',
      'tabbedRenderer',
      'watchNextTabbedResultsRenderer',
      'tabs',
      0,
      'tabRenderer',
      'content',
      'musicQueueRenderer',
      'content',
      'playlistPanelRenderer',
      'contents',
    ]);
    if (contents is! List) return null;
    for (final entry in contents) {
      final row = nav(entry, const ['playlistPanelVideoRenderer']);
      if (row is! Map) continue;
      final id = str(
        nav(row, const ['navigationEndpoint', 'watchEndpoint', 'videoId']),
      );
      if (id != videoId) continue;
      final thumbs = nav(row, const ['thumbnail', 'thumbnails']);
      if (thumbs is! List || thumbs.isEmpty) return null;
      final last = thumbs.last;
      if (last is! Map) return null;
      final url = str(last['url']);
      if (url == null || url.isEmpty) return null;
      final thumb = Thumbnail(
        url,
        width: (last['width'] as num?)?.toInt() ?? 0,
        height: (last['height'] as num?)?.toInt() ?? 0,
      );

      return thumb.isSquare ? url : null;
    }

    return null;
  }

  /// Runs [fetch] until it answers (error bodies and empty parses
  /// count as answers), retrying transport throws with backoff.
  /// Only timeouts and Dio transport failures retry: parse-level
  /// throws are deterministic, and retrying them would just burn
  /// timers (which also keeps widget tests clean — no stray waits).
  Future<T?> _fetchWithRetry<T>(Future<T?> Function() fetch) async {
    const delays = [Duration(milliseconds: 300), Duration(milliseconds: 700)];
    final gen = _coverRetryGen;
    for (var attempt = 0; ; attempt++) {
      try {
        return await fetch();
      } on Object catch (e) {
        if (!_isRetryableCoverError(e)) return null;
        if (attempt >= delays.length) return null;
        // Checked before the wait too: an error caught after close() would
        // otherwise start a fresh timer that nobody cancels.
        if (gen != _coverRetryGen) return null;
        await _coverRetryDelay(delays[attempt]);
        if (gen != _coverRetryGen) return null;
      }
    }
  }

  /// Transport blips worth another attempt: timeouts and Dio
  /// connection-level failures. HTTP error statuses never throw
  /// (validateStatus accepts everything) and parse throws mean the
  /// body itself is unusable.
  static bool _isRetryableCoverError(Object e) =>
      e is TimeoutException || e is DioException;

  /// Cancellable backoff wait; [close] fires all waiters early.
  Future<void> _coverRetryDelay(Duration delay) {
    final wait = Completer<void>();
    late final Timer timer;
    timer = Timer(delay, () {
      _coverRetryWaits.remove(timer);
      if (!wait.isCompleted) wait.complete();
    });
    _coverRetryWaits[timer] = wait;

    return wait.future.then((_) => _coverRetryWaits.remove(timer));
  }

  static String? _largestSquareThumb(List<Thumbnail> thumbs) {
    // Last wins ties (including missing dimensions): YouTube orders
    // thumbnail sizes ascending, so the final square entry is the
    // biggest — the `thumbnails[-1]` rule for song rows.
    Thumbnail? best;
    var bestW = -1;
    for (final t in thumbs) {
      if (t.isSquare && t.width >= bestW) {
        bestW = t.width;
        best = t;
      }
    }

    return best?.url;
  }

  Map<String, dynamic> _contextBlock() => {
    'context': {
      'client': {
        'clientName': 'WEB_REMIX',
        'clientVersion': clientVersion(),
        'hl': 'en',
      },
      'user': <String, dynamic>{if (!auth.isAnonymous) 'isSignedIn': true},
    },
  };

  Map<String, dynamic> _bodyWith(Map<String, dynamic> extra) => {
    'context': _context(),
    ...extra,
  };

  /// The InnerTube request context shared by every request body.
  Map<String, dynamic> _context() =>
      _contextBlock()['context'] as Map<String, dynamic>;

  /// Runs [call] over [items] in batches of at most [concurrency],
  /// preserving order. Each batch is awaited as a whole, so at most
  /// [concurrency] calls are in flight.
  static Future<List<R>> _inBatches<T, R>(
    List<T> items,
    int concurrency,
    Future<R> Function(T item) call,
  ) async {
    final size = concurrency < 1 ? 1 : concurrency;
    final out = <R>[];
    for (var i = 0; i < items.length; i += size) {
      final end = (i + size < items.length) ? i + size : items.length;
      out.addAll(await Future.wait(items.sublist(i, end).map(call)));
    }

    return out;
  }

  /// Trims [ids], drops blanks and duplicates, preserving order.
  static List<String> _uniqueIds(List<String> ids) {
    final seen = <String>{};
    final out = <String>[];
    for (final raw in ids) {
      final id = raw.trim();
      if (id.isEmpty) continue;
      if (seen.add(id)) out.add(id);
    }

    return out;
  }

  static bool _isErrorResponse(dynamic res) =>
      res is Map && res.containsKey('error');

  /// Whether sending [path] again cannot duplicate its effect.
  static bool _replayablePath(String path) => !_writePaths.contains(path);

  /// Creates a unique cache key for request deduplication.
  /// Uses path and body content to identify identical requests.
  String _createCacheKey(String path, String bodyString) {
    // Simple but effective: path + body hash
    // For consistent hashing across runs, we use the body content directly
    // since the order and content of the body determines the request identity
    return '$path:$bodyString';
  }

  /// Decodes [body] and judges it where the parse runs.
  ///
  /// The auth loop needs two verdicts about a body before it can pick which
  /// session answers: whether it is an error, and whether the error is the
  /// server's rather than the session's. Computing them beside the parse is
  /// what lets a multi-megabyte browse reply stay off this isolate — the
  /// decode was never the stall, the decoded document coming back was.
  static Future<({bool error, bool serverSide, Object? value})> _judgeBody(
    String body,
    Object? Function(dynamic json)? parse,
  ) {
    if (body.length < isolateJsonThreshold) {
      return Future.value(_judgeDecoded(body, parse));
    }

    return Isolate.run(() => _judgeDecoded(body, parse));
  }

  static ({bool error, bool serverSide, Object? value}) _judgeDecoded(
    String body,
    Object? Function(dynamic json)? parse,
  ) {
    final dynamic json;
    try {
      json = jsonDecode(body);
    } on Object catch (_) {
      return (error: true, serverSide: false, value: null);
    }
    final error = _isErrorResponse(json);

    return (
      error: error,
      serverSide: error && _looksServerSide(json),
      // A parsed caller is handed nothing for an error body: there are no
      // models in it, and the loop is about to ask another session.
      value: error && parse != null
          ? null
          : (parse == null ? json : parse(json)),
    );
  }

  /// Internal method to handle authenticated requests with auth fallbacks.
  Future<Object?> _postWithAuth(
    String path,
    String bodyString,
    Object? Function(dynamic json)? parse,
  ) async {
    AuthSession? provided;
    try {
      provided = await authProvider?.call();
    } on Object catch (_) {
      provided = null;
    }
    final session = provided ?? auth;
    final saved = auth;
    final token = session.accessToken;
    final isFeedback = path == 'feedback';
    final skipBearer =
        token != null && _bearerBrokenFor == token && !isFeedback;
    final sessions = <AuthSession>[];
    void add(AuthSession s) {
      if (!sessions.contains(s)) sessions.add(s);
    }

    if (isFeedback) {
      // feedback: Bearer first (valid), then cookie, then anonymous.
      if (!skipBearer) add(session);
      if ((saved.cookie ?? '').isNotEmpty && saved != session) add(saved);
    } else {
      // all other paths: cookie first, then Bearer, then anonymous.
      if ((saved.cookie ?? '').isNotEmpty && saved != session) add(saved);
      if (!skipBearer) add(session);
    }
    if (saved != session) add(saved);
    add(const AuthSession.anonymous());

    Object? last;
    var bearerFailed = false;
    for (final candidate in sessions) {
      // Transport blips (timeout, reset) throw; auth verdicts come back as
      // error bodies. Nothing is re-sent here: the Dio retry interceptor
      // already re-ran every replayable request, and cover lookups have
      // their own [_fetchWithRetry] ladder on top, so another attempt in
      // this loop only multiplies the storm they were tuned to avoid.
      final body = await _request(path, bodyString, candidate);
      final judged = await _judgeBody(body, parse);
      if (!judged.error) {
        if (bearerFailed && token != null) _bearerBrokenFor = token;

        return judged.value;
      }
      if (candidate.accessToken != null && candidate.accessToken == token) {
        bearerFailed = true;
      }
      last = judged.value;
      // Throttling and 5xx are verdicts about the request, not the
      // session: re-sending them anonymously (or as the anonymous
      // session) doubles the load and cannot succeed.
      if (judged.serverSide) break;
      if (!_canUseAnonymousFallback(path, bodyString)) break;
    }

    return last ?? <String, dynamic>{};
  }

  /// True when an authed error response may be retried with other sessions.
  bool _canUseAnonymousFallback(String path, String bodyString) {
    switch (path) {
      case 'search':
      case 'next':
      case 'feedback':
        return true;
      case 'browse':
        // Public music browse is safe to retry, but a library browse must
        // remain an honest authentication check (verifyLogin relies on it).
        return !bodyString.contains('FEmusic_library_landing');
      default:
        return false;
    }
  }

  /// Executes a single authenticated InnerTube POST. Shape mirrors
  /// ytmusicapi: no API key, `alt=json`, Firefox UA, always Origin;
  /// `X-Goog-Request-Time` only for Bearer sessions.
  Future<String> _request(
    String path,
    String bodyString,
    AuthSession session,
  ) async {
    final headers = <String, String>{
      'Content-Type': 'application/json',
      'User-Agent': _userAgent,
      'Origin': _origin,
      'X-Youtube-Client-Name': '67',
      'X-Youtube-Client-Version': clientVersion(),
      'X-Goog-AuthUser': '0',
      'Referer': 'https://music.youtube.com/',
    };
    if (!session.isAnonymous) {
      headers['X-Youtube-Bootstrap-Logged-In'] = 'true';
    }
    if (session.accessToken != null) {
      headers['Authorization'] = 'Bearer ${session.accessToken}';
      headers['X-Goog-Request-Time'] =
          (DateTime.now().millisecondsSinceEpoch ~/ 1000).toString();
    } else {
      final cookie = session.cookie;
      if (cookie != null) headers['Cookie'] = cookie;
      final sapisid = session.sapisidHash;
      if (sapisid != null && sapisid.isNotEmpty) {
        headers['Authorization'] = 'SAPISIDHASH $sapisid';
      }
    }
    final res = await _dio
        .postUri<String>(
          Uri.parse('$_base/$path?alt=json'),
          data: bodyString,
          options: Options(
            headers: headers,
            extra: {retryIdempotentKey: _replayablePath(path)},
          ),
        )
        .timeout(const Duration(seconds: 30));

    return res.data ?? '';
  }

  /// The home feed as the screen wants it: shelves plus mood chips.
  static ({List<Shelf> shelves, List<String> moods}) _homeFeed(dynamic res) =>
      (shelves: _browseShelvesFrom(res), moods: parseHomeMoods(res));

  /// Selectable chart regions in a Charts response: each option's region
  /// code, display name and the key to submit when switching to it.
  static List<({String code, String title, String key})> _chartCountryOptions(
    dynamic res,
  ) {
    final options = nav(res, const [
      'contents',
      'singleColumnBrowseResultsRenderer',
      'tabs',
      0,
      'tabRenderer',
      'content',
      'sectionListRenderer',
      'contents',
      0,
      'musicShelfRenderer',
      'subheaders',
      0,
      'musicSideAlignedItemRenderer',
      'startItems',
      0,
      'musicSortFilterButtonRenderer',
      'menu',
      'musicMultiSelectMenuRenderer',
      'options',
    ]);
    if (options is! List) return const [];
    const item = 'musicMultiSelectMenuItemRenderer';
    final out = <({String code, String title, String key})>[];
    for (final option in options) {
      final title = runsText(nav(option, const [item, 'title', 'runs']));
      final key =
          nav(option, const [item, 'formItemEntityKey'])?.toString() ?? '';
      final code = _chartCountryCode(key);
      if (title.isEmpty || code == null) continue;
      out.add((code: code, title: title, key: key));
    }

    return out;
  }

  /// Region code a chart country option encodes in its key: the key is
  /// base64 of an opaque form id ending in the region's ISO code
  /// ("ZZ" for the worldwide chart).
  static String? _chartCountryCode(String key) {
    if (key.isEmpty) return null;
    try {
      final text = utf8.decode(
        base64.decode(Uri.decodeComponent(key)),
        allowMalformed: true,
      );
      final tail = text.replaceAll(RegExp('[^A-Za-z0-9]'), '');
      if (tail.length < 2) return null;
      final code = tail.substring(tail.length - 2).toUpperCase();

      return RegExp(r'^[A-Z]{2}$').hasMatch(code) ? code : null;
    } on Object catch (_) {
      return null;
    }
  }

  /// Tracks of the worldwide chart: switch the Charts country filter to
  /// the option [globalKey] stands for, then load the chart playlist the
  /// feed lists (it names worldwide charts in its own words, so match
  /// "global" and prefer the top-100 chart).
  Future<List<Track>> _globalChartTracks(String? globalKey) async {
    if (globalKey == null) return const [];
    final res = await post('browse', {
      'context': _context(),
      'browseId': _chartsBrowseId,
      'formData': {
        'selectedValues': [globalKey],
      },
    });
    final candidates = [
      for (final shelf in _browseShelvesFrom(res))
        for (final item in shelf.items.whereType<BrowseItem>())
          if (item.browseId.isNotEmpty &&
              item.title.toLowerCase().contains('global'))
            item,
    ];
    for (final candidate in candidates) {
      if (candidate.title.toLowerCase().contains('top 100')) {
        return (await playlist(candidate.browseId))?.tracks ?? const [];
      }
    }
    if (candidates.isEmpty) return const [];

    return (await playlist(candidates.first.browseId))?.tracks ?? const [];
  }

  /// Parses the section list of a `browse` response into shelves; the
  /// shared shape behind [home] and [explore].
  static List<Shelf> _browseShelvesFrom(dynamic res) {
    final tabs = nav(res, const [
      'contents',
      'singleColumnBrowseResultsRenderer',
      'tabs',
    ]);
    if (tabs is! List || tabs.isEmpty) return const [];
    final content = nav(tabs.first, const [
      'tabRenderer',
      'content',
      'sectionListRenderer',
      'contents',
    ]);
    if (content is! List) return const [];
    final out = <Shelf>[];
    for (final el in content) {
      final shelf = parseShelf(el);
      if (shelf != null) out.add(shelf);
    }

    return out;
  }

  /// Whether two tracks share at least one canonical artist name (or one of
  /// them carries no artist credits at all).
  static bool _artistsCompatible(Track first, Track second) {
    final firstArtists = first.artists
        .map((it) => canonicalMetadata(it.name))
        .where((s) => s.isNotEmpty)
        .toSet();
    final secondArtists = second.artists
        .map((it) => canonicalMetadata(it.name))
        .where((s) => s.isNotEmpty)
        .toSet();
    if (firstArtists.isEmpty || secondArtists.isEmpty) return true;

    return firstArtists.any(secondArtists.contains);
  }

  /// Drops music-video rows from `groups.songs` whenever an audio-only
  /// release with the same title and compatible artist is already present,
  /// while keeping videos that have no audio-only counterpart.
  void _dedupeVideoDuplicates(_SearchGroups groups) {
    if (groups.videoIds.isEmpty) return;
    final audioByTitle = <String, List<Track>>{};
    for (final song in groups.songs.values) {
      if (groups.videoIds.contains(song.track.videoId)) continue;
      final canon = canonicalMetadata(song.track.title);
      if (canon.isEmpty) continue;
      audioByTitle.putIfAbsent(canon, () => []).add(song.track);
    }
    if (audioByTitle.isEmpty) return;
    groups.songs.removeWhere((id, item) {
      if (!groups.videoIds.contains(id)) return false;
      final canon = canonicalMetadata(item.track.title);
      final matches = audioByTitle[canon];
      if (matches == null) return false;

      return matches.any((audio) => _artistsCompatible(audio, item.track));
    });
  }

  /// When the best-match card links to a music video rather than the
  /// audio-only recording, swap in the same-titled audio-only song from
  /// `groups.songs`, so playback, likes and history land on the audio
  /// release, not the video. The card's own artwork is kept when the audio
  /// row carries none.
  ShelfItem? _preferAudioVersion(ShelfItem? best, _SearchGroups groups) {
    if (best is! SongItem) return best;
    final track = best.track;
    final isVideo = groups.videoIds.contains(track.videoId);
    // Already a confirmed audio-only song: nothing to swap.
    if (!isVideo &&
        (groups.audioIds.contains(track.videoId) ||
            groups.songs.containsKey(track.videoId))) {
      return best;
    }
    final canon = canonicalMetadata(track.title);
    if (canon.isEmpty) return best;
    Track? fallback;
    for (final audio in groups.songs.values) {
      if (groups.videoIds.contains(audio.track.videoId)) continue;
      if (canonicalMetadata(audio.track.title) != canon) continue;
      if (_artistsCompatible(audio.track, track)) {
        final t = audio.track;

        return SongItem(
          t.thumbnails.isEmpty && track.thumbnails.isNotEmpty
              ? t.copyWith(thumbnails: track.thumbnails)
              : t,
        );
      }
      fallback ??= audio.track;
    }
    if (fallback != null) {
      return SongItem(
        fallback.thumbnails.isEmpty && track.thumbnails.isNotEmpty
            ? fallback.copyWith(thumbnails: track.thumbnails)
            : fallback,
      );
    }

    return best;
  }

  /// Collects the raw shelves of a search response, the best-match entity of
  /// its top-result card shelf, and which video ids belong to videos vs
  /// audio-only releases.
  ///
  /// Shelves sit at the top level or inside an `itemSectionRenderer`;
  /// both are collected, and the loose song rows are kept apart.
  ({
    Map<String, List<ShelfItem>> raw,
    ShelfItem? bestMatch,
    Set<String> videoIds,
    Set<String> audioIds,
  })
  _collectSearchShelves(List<dynamic> sections) {
    final raw = <String, List<ShelfItem>>{};
    final directSongs = <SongItem>[];
    final videoIds = <String>{};
    final audioIds = <String>{};
    ShelfItem? bestMatch;
    for (final section in sections) {
      if (section is! Map) continue;
      for (final candidate in _searchCandidates(section)) {
        final card = candidate['musicCardShelfRenderer'];
        if (card != null || candidate.containsKey('musicShelfRenderer')) {
          // The card shelf is the best match: parse the entity the card
          // itself stands for, then its rows like any other shelf.
          if (card != null && bestMatch == null) {
            bestMatch = parseSearchCardShelf(card);
            if (bestMatch case final SongItem song) {
              if (isSearchCardVideo(card)) {
                videoIds.add(song.track.videoId);
              } else if (isSearchCardAudio(card)) {
                audioIds.add(song.track.videoId);
              }
            }
          }
          parseSearchShelf(
            candidate,
            raw,
            videoIds: videoIds,
            audioIds: audioIds,
          );
          continue;
        }
        _collectSearchRow(
          candidate,
          raw,
          directSongs,
          videoIds: videoIds,
          audioIds: audioIds,
        );
      }
    }
    if (directSongs.isNotEmpty) {
      raw.putIfAbsent('Songs', () => []).addAll(directSongs);
    }
    // Confirmed audio-only ids always win if a song appeared in both shelves.
    videoIds.removeAll(audioIds);

    return (
      raw: raw,
      bestMatch: bestMatch,
      videoIds: videoIds,
      audioIds: audioIds,
    );
  }

  /// The renderers of one search section, unwrapping the item section.
  List<Map<dynamic, dynamic>> _searchCandidates(Map<dynamic, dynamic> section) {
    final candidates = <Map<dynamic, dynamic>>[section];
    final inner = nav(section, const ['itemSectionRenderer', 'contents']);
    if (inner is List) {
      for (final item in inner) {
        if (item is Map) candidates.add(item);
      }
    }

    return candidates;
  }

  /// Parses one loose search row into a song or a browse item.
  void _collectSearchRow(
    Map<dynamic, dynamic> candidate,
    Map<String, List<ShelfItem>> raw,
    List<SongItem> directSongs, {
    required Set<String> videoIds,
    required Set<String> audioIds,
  }) {
    final renderer = candidate['musicResponsiveListItemRenderer'];
    if (renderer == null) return;
    final song = parseListItem(renderer);
    if (song != null) {
      if (isSearchRowVideo(renderer)) {
        videoIds.add(song.videoId);
      } else if (isSearchRowAudio(renderer)) {
        audioIds.add(song.videoId);
      }
      directSongs.add(SongItem(song));

      return;
    }
    final browse = parseBrowseItem(renderer);
    if (browse != null) {
      raw.putIfAbsent('Browse', () => []).add(browse);
    }
  }

  /// Groups the raw shelves into the stable result categories.
  _SearchGroups _groupSearchItems(
    Map<String, List<ShelfItem>> raw, {
    Set<String> videoIds = const {},
    Set<String> audioIds = const {},
  }) {
    final songs = <String, SongItem>{};
    final releases = <String, BrowseItem>{};
    final artists = <String, BrowseItem>{};
    for (final items in raw.values) {
      for (final item in items) {
        if (item is SongItem) {
          songs.putIfAbsent(item.track.videoId, () => item);
        } else if (item is BrowseItem) {
          if (item.browseId.startsWith('MPRE')) {
            releases.putIfAbsent(item.browseId, () => item);
          } else if (item.browseId.startsWith('UC')) {
            artists.putIfAbsent(item.browseId, () => item);
          }
        }
      }
    }

    return _SearchGroups(
      songs: songs,
      releases: releases,
      artists: artists,
      videoIds: Set<String>.of(videoIds),
      audioIds: Set<String>.of(audioIds),
    );
  }

  /// Completes the result set for a query that names a recording.
  ///
  /// Fills in the tracks of a matching single/EP, pulls the named
  /// recording from the artist's catalog when the results lack it, drops
  /// video duplicates when an audio-only release is present, and ranks
  /// everything by audio-only preference + text match.
  Future<void> _completeSearchMatches(
    String query,
    _SearchGroups groups,
  ) async {
    final queryCanon = canonicalMetadata(query);
    final dominantNames = groups.dominantArtistNames;
    final isDominantRelease = groups.isDominantRelease;

    await _addMatchingReleaseTracks(queryCanon, groups, isDominantRelease);
    await _addArtistTrackMatches(queryCanon, groups);
    _dedupeVideoDuplicates(groups);
    _rankSearchGroups(query, groups, dominantNames, isDominantRelease);
  }

  /// Adds the tracks of a release whose title matches the query.
  ///
  /// A single/EP sometimes arrives with no dedicated song row; when the
  /// query names such a release exactly, its title tracks come first.
  Future<void> _addMatchingReleaseTracks(
    String queryCanon,
    _SearchGroups groups,
    bool Function(BrowseItem) isDominantRelease,
  ) async {
    final candidates =
        groups.releases.values
            .where(
              (it) =>
                  (it.kind == ReleaseKind.single ||
                      it.kind == ReleaseKind.ep) &&
                  canonicalMetadata(it.title) == queryCanon,
            )
            .toList()
          ..sort(
            (a, b) =>
                (isDominantRelease(b) ? 1 : 0) - (isDominantRelease(a) ? 1 : 0),
          );
    final added = <Track>[];
    for (final release in candidates.take(2)) {
      try {
        final detail = await album(release.browseId);
        if (detail != null) added.addAll(detail.tracks);
      } on Object catch (_) {}
    }
    final fresh = added
        .where(
          (t) =>
              canonicalMetadata(t.title) == queryCanon &&
              !groups.songs.containsKey(t.videoId),
        )
        .toList();
    if (fresh.isEmpty) return;
    final distinct = <String, SongItem>{
      for (final t in fresh) t.videoId: SongItem(t),
    };
    for (final t in fresh) {
      groups.audioIds.add(t.videoId);
      groups.videoIds.remove(t.videoId);
    }
    for (final entry in groups.songs.entries) {
      distinct.putIfAbsent(entry.key, () => entry.value);
    }
    groups.songs
      ..clear()
      ..addAll(distinct);
  }

  /// Pulls the named recording from the artist's catalog.
  ///
  /// "Title artist" queries sometimes return the artist's other songs but
  /// not the named recording itself (e.g. "kid again ivycomb" lists
  /// ivycomb tracks without "Kid Again"). When no song matches both the
  /// title and an artist word, the queried artist's top songs are fetched
  /// (one extra request) and any title match is merged in.
  Future<void> _addArtistTrackMatches(
    String queryCanon,
    _SearchGroups groups,
  ) async {
    final queryTokens = _wordSet(queryCanon);
    bool namesTitleAndArtist(SongItem song) {
      final titleWords = _wordSet(song.track.title);
      if (titleWords.isEmpty || !titleWords.every(queryTokens.contains)) {
        return false;
      }
      final artistWords = song.track.artists.expand((a) => _wordSet(a.name));

      return artistWords.any(queryTokens.contains);
    }

    if (groups.songs.values.any(namesTitleAndArtist)) return;
    final targets = groups.artists.values
        .where((artist) {
          final nameWords = _wordSet(artist.title);

          return nameWords.isNotEmpty && nameWords.every(queryTokens.contains);
        })
        .take(1);
    for (final target in targets) {
      final hits = await _artistTitleMatches(target, queryTokens, groups);
      if (hits.isEmpty) continue;
      final merged = <String, SongItem>{
        for (final track in hits) track.videoId: SongItem(track),
      };
      for (final track in hits) {
        groups.audioIds.add(track.videoId);
        groups.videoIds.remove(track.videoId);
      }
      for (final entry in groups.songs.entries) {
        merged.putIfAbsent(entry.key, () => entry.value);
      }
      groups.songs
        ..clear()
        ..addAll(merged);
    }
  }

  /// The tracks of [target] whose title matches the query tokens.
  Future<List<Track>> _artistTitleMatches(
    BrowseItem target,
    Set<String> queryTokens,
    _SearchGroups groups,
  ) async {
    bool titleMatches(Track track) {
      final titleWords = _wordSet(track.title);

      return titleWords.isNotEmpty &&
          titleWords.every(queryTokens.contains) &&
          !groups.songs.containsKey(track.videoId);
    }

    ArtistDetail? detail;
    try {
      detail = await artist(target.browseId);
    } on Object catch (_) {}
    if (detail == null) return const [];

    var hits = detail.topSongs.where(titleMatches).toList();
    // Top songs only skim the catalog: older cuts (e.g. a "Kid Again"
    // buried past the latest singles) surface through the artist's full
    // songs playlist instead.
    final songsPlaylistId = detail.songsPlaylistId;
    if (hits.isEmpty && songsPlaylistId != null) {
      try {
        final full = await playlist(
          songsPlaylistId,
          params: detail.songsPlaylistParams,
        );
        hits = (full?.tracks ?? []).where(titleMatches).toList();
      } on Object catch (_) {}
    }

    return hits;
  }

  /// Ranks the songs by text match and the releases by artist match.
  void _rankSearchGroups(
    String query,
    _SearchGroups groups,
    Set<String> dominantNames,
    bool Function(BrowseItem) isDominantRelease,
  ) {
    // Best text match first (exact titles, then title+artist token
    // overlap so "title artist" queries surface the right recording),
    // ties keeping YouTube's order.
    final ranked = rankSearchSongs(
      groups.songs.values,
      query,
      dominantIds: groups.dominantArtistIds,
      dominantNames: dominantNames,
      videoIds: groups.videoIds,
    );
    groups.songs.clear();
    for (final song in ranked) {
      groups.songs[song.track.videoId] = song;
    }
    // Same preference inside releases.
    if (dominantNames.isEmpty) return;
    final own = groups.releases.values.where(isDominantRelease).toList();
    final other = groups.releases.values
        .where((release) => !isDominantRelease(release))
        .toList();
    groups.releases.clear();
    for (final release in [...own, ...other]) {
      groups.releases[release.browseId] = release;
    }
  }

  /// The stable result sections of a completed search.
  Map<String, List<ShelfItem>> _searchResultSections(_SearchGroups groups) {
    final out = <String, List<ShelfItem>>{};
    if (groups.songs.isNotEmpty) out['Songs'] = groups.songs.values.toList();
    if (groups.releases.isNotEmpty) {
      out['Albums/EP/Singles'] = groups.releases.values.toList();
    }
    if (groups.artists.isNotEmpty) {
      out['Artists'] = groups.artists.values.toList();
    }

    return out;
  }

  /// The browse ids a playlist page may answer to, cheapest first: the
  /// canonical `VL…` form, which is what answers, then the raw id the row
  /// carried (a `PL…` id on its own answers HTTP 400).
  static List<String> _playlistBrowseIds(String browseId) =>
      browseId.startsWith('VL') ? [browseId] : ['VL$browseId', browseId];

  /// The songs of a playlist: the page's own rows plus every page its
  /// continuation leads to.
  Future<List<Track>> _playlistSongs(dynamic page, List<Track> first) async {
    final out = List<Track>.of(first);
    var token = _playlistShelfToken(page);
    for (var p = 0; p < _maxBrowsePages && token != null; p++) {
      dynamic res;
      try {
        res = await post('browse', _bodyWith({'continuation': token}));
      } on Object catch (_) {
        break;
      }
      if (_isErrorResponse(res)) break;
      final items = _appendedItems(res);
      if (items == null) break;
      for (final item in items) {
        final li = nav(item, const ['musicResponsiveListItemRenderer']);
        if (li == null) continue;
        final t = parseListItem(li);
        if (t == null) continue;
        // Playlist rows keep the running time in the fixed columns.
        final duration = parseRowDuration(li);
        out.add(duration > 0 ? t.copyWith(durationSec: duration) : t);
      }
      token = _tokenInRows(items);
    }

    return out;
  }

  /// The token that continues the playlist shelf in [res].
  ///
  /// Scoped to the playlist shelf: a playlist page carries other
  /// shelves (the description, recommendations) whose tokens lead
  /// somewhere else entirely.
  String? _playlistShelfToken(dynamic res) {
    final shelf =
        findFirst(res, 'musicPlaylistShelfRenderer') ??
        findFirst(res, 'musicPlaylistShelfContinuation');
    if (shelf is Map) {
      final contents = nav(shelf, const ['contents']);
      if (contents is List) {
        final token = _tokenInRows(contents);
        if (token != null) return token;
      }
    }
    final items = _appendedItems(res);
    if (items != null) return _tokenInRows(items);

    return null;
  }

  /// The rows a continued page appends: the row list and its trailing
  /// continuation row in one place.
  static List<dynamic>? _appendedItems(dynamic res) {
    final actions = nav(res, const ['onResponseReceivedActions']);
    if (actions is List) {
      for (final action in actions) {
        final items = nav(action, const [
          'appendContinuationItemsAction',
          'continuationItems',
        ]);
        if (items is List && items.isNotEmpty) return items;
      }
    }

    return null;
  }

  Future<dynamic> _nextResponse(String videoId, {String? playlistId}) {
    final extra = {'videoId': videoId, 'queueContext': ''};
    if (playlistId != null) extra['playlistId'] = playlistId;

    return post('next', _bodyWith(extra));
  }

  /// Pages the liked-music playlist, pairing every row with the like
  /// timestamp it carries (null when the row exposes none). Null when the
  /// first page could not be read.
  Future<List<({Track track, int? likedAt})>?> _likedRows({
    int limit = 2000,
  }) async {
    final out = <({Track track, int? likedAt})>[];
    final page = await post('browse', _bodyWith({'browseId': 'VLLM'}));
    if (_isErrorResponse(page)) return null;
    // The count the playlist's header reports: every entry of the
    // playlist, not only the ones its shelf renders.
    _likedCount = _playlistSongCount(page);
    // The playlist in its "Newest first" order: the server sorts, so
    // even the first page is the newest songs.
    final newestFirst = _sortContinuation(page, 'VLLM_NEWEST_ADDED');
    Future<List<int>> readPage() =>
        _shelfRows(out, () async => page, limit: limit);
    List<int> sizes;
    if (newestFirst != null) {
      sizes = await _shelfRows(
        out,
        () => post('browse', _bodyWith({'continuation': newestFirst})),
        limit: limit,
      );
      // The sorted reload can answer nothing (a token the server has
      // dropped, a throttled request) while the page itself still lists
      // the newest rows: read it rather than report an empty list.
      if (out.isEmpty) {
        _log.d(
          '[liked] the newest-first reload gave no rows, reading the page',
        );
        sizes = await readPage();
      }
    } else {
      sizes = await readPage();
    }
    // The shelf renders the entries it can show while the header
    // counts all of them, so the two differ by design. A wider gap
    // means the walk lost rows on the way, and the page sizes say
    // which page it was.
    final counted = _likedCount;
    if (counted != null && out.length < counted) {
      _log.d(
        '[liked] the playlist counts $counted songs, the shelf rendered '
        '${out.length} (pages: $sizes)',
      );
    }

    return out;
  }

  /// The song count the playlist page's header reports ("524 songs").
  static int? _playlistSongCount(dynamic page) {
    int? found;
    void walk(dynamic node) {
      if (found != null) return;
      if (node is Map) {
        final subtitle = node['secondSubtitle'];
        if (subtitle is Map) {
          final runs = subtitle['runs'];
          if (runs is List) {
            final text = runs
                .map((r) => r is Map ? (r['text'] ?? '') : '')
                .join(' ');
            final m = RegExp(r'(\d+)\s+songs?\b').firstMatch(text);
            if (m != null) {
              found = int.tryParse(m.group(1) ?? '');

              return;
            }
          }
        }
        node.forEach((k, v) => walk(v));
      } else if (node is List) {
        for (final v in node) {
          walk(v);
          if (found != null) return;
        }
      }
    }

    walk(page);

    return found;
  }

  /// Walks a shelf, appending its rows to [out] until [limit] is
  /// reached or the shelf runs out of pages.
  ///
  /// Returns the number of rows every page carried, so the caller can
  /// tell a clean walk from one that lost rows on the way.
  ///
  /// The pages of a shelf all carry the same number of rows, so a page
  /// that comes back with fewer of them lost rows in the response: it
  /// is fetched once more and the fuller of the two answers is used.
  Future<List<int>> _shelfRows(
    List<({Track track, int? likedAt})> out,
    Future<dynamic> Function() fetch, {
    required int limit,
  }) async {
    final sizes = <int>[];
    var request = fetch;
    var res = await request();
    if (_isErrorResponse(res)) return sizes;
    var full = 0;
    for (var page = 0; page < _maxBrowsePages; page++) {
      var shelf = _likedShelf(res);
      if (shelf == null) break;
      var tracks = _shelfTracks(shelf.rows);
      if (tracks.length > full) full = tracks.length;
      if (tracks.length < full && shelf.token != null) {
        // The page came back short: its response dropped rows. Fetch
        // it again and keep whichever answer carries more of them.
        _log.d(
          '[liked] page $page came back short: ${tracks.length} of '
          '$full rows',
        );
        final retry = await request();
        if (!_isErrorResponse(retry)) {
          final again = _likedShelf(retry);
          if (again != null) {
            final refetched = _shelfTracks(again.rows);
            if (refetched.length > tracks.length) {
              _log.d('[liked] page $page refetched: ${refetched.length} rows');
              shelf = again;
              tracks = refetched;
            }
          }
        }
      }
      sizes.add(tracks.length);
      out.addAll(tracks);
      if (out.length >= limit) return sizes;
      final token = shelf.token;
      if (token == null) break;
      request = () => post('browse', _bodyWith({'continuation': token}));
      res = await request();
      if (_isErrorResponse(res)) break;
    }

    return sizes;
  }

  /// The tracks the shelf rows carry, with their like timestamp and
  /// their duration.
  List<({Track track, int? likedAt})> _shelfTracks(List<dynamic> rows) {
    final out = <({Track track, int? likedAt})>[];
    for (final row in rows) {
      if (row is! Map) continue;
      final inner = row['musicResponsiveListItemRenderer'];
      final t = parseListItem(inner ?? row);
      if (t == null || t.videoId.isEmpty) continue;
      final likedAt =
          nav(row, const ['playlistItemData', 'voteSortValue']) ??
          nav(inner, const ['playlistItemData', 'voteSortValue']);
      final duration = parseRowDuration(inner ?? row);
      out.add((
        track: duration > 0 ? t.copyWith(durationSec: duration) : t,
        likedAt: likedAt is num ? likedAt.toInt() : null,
      ));
    }

    return out;
  }

  /// The rows of the liked shelf in [res] and the token that continues
  /// them, or null when the response carries no shelf rows.
  ///
  /// Shelf-scoped on purpose: the liked pages carry side shelves and
  /// carousels ("Listen again", "Forgotten favorites", "Recaps") whose
  /// rows are not liked songs, and reading the whole response would
  /// mix them into the list.
  ({List<dynamic> rows, String? token})? _likedShelf(dynamic res) {
    // A continued page arrives as appended items: the row list and
    // its trailing continuation row in one place.
    final appended = _appendedItems(res);
    if (appended != null) {
      return (rows: appended, token: _tokenInRows(appended));
    }
    // The shelf page: the playlist shelf when there is one (the
    // "Liked Music" playlist), else the plain music shelf (the
    // library's "Songs" list).
    List<dynamic>? playlistRows;
    List<dynamic>? musicRows;
    String? shelfToken;
    void walk(dynamic node) {
      if (playlistRows != null && musicRows != null) return;
      if (node is Map) {
        for (final entry in node.entries) {
          final key = entry.key;
          if (key is String) {
            final lower = key.toLowerCase();
            // Carousels ("Listen again", "Forgotten favorites") hold
            // rows that are not liked songs.
            final isShelf =
                lower.endsWith('shelfrenderer') ||
                lower.endsWith('shelfcontinuation');
            if (isShelf && !lower.contains('carousel')) {
              final contents = nav(entry.value, const ['contents']);
              if (contents is List && contents.isNotEmpty) {
                // Some shelves carry their token in a `continuations`
                // block next to the rows.
                final continuations = nav(entry.value, const ['continuations']);
                if (continuations is List) {
                  for (final c in continuations) {
                    final next = nav(c, const [
                      'nextContinuationData',
                      'continuation',
                    ]);
                    if (next is String && next.isNotEmpty) {
                      shelfToken = next;
                      break;
                    }
                  }
                }
                if (lower.contains('playlist')) {
                  playlistRows = contents;

                  return;
                }
                musicRows ??= contents;
              }
            }
          }
          walk(entry.value);
        }
      } else if (node is List) {
        for (final v in node) {
          walk(v);
          if (playlistRows != null) return;
        }
      }
    }

    walk(res);
    final rows = playlistRows ?? musicRows;
    if (rows == null) return null;

    return (rows: rows, token: _tokenInRows(rows) ?? shelfToken);
  }

  /// The continuation that reloads a browse page in one of its sort
  /// orders, or null when the page offers no such order.
  ///
  /// The sort options arrive as entity commands; the page also ships
  /// the matching reload continuations in its `frameworkUpdates`.
  /// The command key names the order in plain text
  /// (`music_sort_option_command_entity_key_VLLM_NEWEST_ADDED`),
  /// which is what picks the wanted one out of the batch.
  String? _sortContinuation(dynamic res, String marker) {
    final mutations = nav(res, const [
      'frameworkUpdates',
      'entityBatchUpdate',
      'mutations',
    ]);
    if (mutations is! List) return null;
    for (final mutation in mutations) {
      final key = str(nav(mutation, const ['entityKey']));
      if (key == null || !_entityKeyNames(key, marker)) continue;
      final token = str(
        nav(mutation, const [
          'payload',
          'commandEntity',
          'command',
          'browseSectionListReloadEndpoint',
          'continuation',
          'reloadContinuationData',
          'continuation',
        ]),
      );
      if (token != null && token.isNotEmpty) return token;
    }

    return null;
  }

  /// True when an entity command key names [marker]. The key is a
  /// base64 blob that carries the command name in plain text.
  static bool _entityKeyNames(String key, String marker) {
    try {
      final decoded = base64.decode(Uri.decodeComponent(key));

      return String.fromCharCodes(decoded).contains(marker);
    } on Object catch (_) {
      return false;
    }
  }

  /// The continuation token that continues the rows of [res], or null
  /// when they are complete.
  ///
  /// Scoping matters: a page carries several tokens, and the one on the
  /// section list itself loads *other* shelves (recommended albums and
  /// the like), not more rows of this one. Only a token that continues
  /// the row list may be followed, so a short playlist stops at its own
  /// last track instead of bleeding into the rest of the page.
  static String? _continuationToken(dynamic res) {
    // A continued page arrives as appended items, the row list and its
    // trailing continuation row in one place.
    final actions = nav(res, const ['onResponseReceivedActions']);
    if (actions is List) {
      for (final action in actions) {
        final items = nav(action, const [
          'appendContinuationItemsAction',
          'continuationItems',
        ]);
        if (items is List) {
          final token = _tokenInRows(items);
          if (token != null) return token;
        }
      }
    }
    // A shelf page carries its rows plus the token for the next page.
    String? found;
    void walk(dynamic node) {
      if (found != null) return;
      if (node is Map) {
        for (final entry in node.entries) {
          final key = entry.key;
          if (key is String &&
              (key.endsWith('ShelfRenderer') ||
                  key.endsWith('ShelfContinuation'))) {
            final shelf = entry.value;
            final contents = nav(shelf, const ['contents']);
            if (contents is List) {
              final token = _tokenInRows(contents);
              if (token != null) {
                found = token;

                return;
              }
            }
            // Some shelves (the liked-songs list) carry their token in
            // a `continuations` block next to the rows.
            final continuations = nav(shelf, const ['continuations']);
            if (continuations is List) {
              for (final c in continuations) {
                final next = nav(c, const [
                  'nextContinuationData',
                  'continuation',
                ]);
                if (next is String && next.isNotEmpty) {
                  found = next;

                  return;
                }
              }
            }
          }
          walk(entry.value);
        }
      } else if (node is List) {
        for (final v in node) {
          walk(v);
          if (found != null) return;
        }
      }
    }

    walk(res);

    return found;
  }

  /// The continuation token carried by a row list: the trailing
  /// `continuationItemRenderer` row, or a `nextContinuationData` block.
  static String? _tokenInRows(List<Object?> rows) {
    for (final row in rows) {
      final token = nav(row, const [
        'continuationItemRenderer',
        'continuationEndpoint',
        'continuationCommand',
        'token',
      ]);
      if (token is String && token.isNotEmpty) return token;
    }
    for (final row in rows) {
      if (row is! Map) continue;
      final next = nav(row, const ['nextContinuationData', 'continuation']);
      if (next is String && next.isNotEmpty) return next;
    }

    return null;
  }

  /// Parses one account playlist row into an [AccountPlaylist], or null
  /// when the row is not an editable playlist ("New playlist", YouTube's
  /// own rows, or a missing id).
  AccountPlaylist? _parseLibraryPlaylistNode(dynamic node) {
    final title = runsText(nav(node, const ['title', 'runs']));
    if (title.isEmpty || title == 'New playlist') return null;
    final browseId =
        str(
          nav(node, const ['navigationEndpoint', 'browseEndpoint', 'browseId']),
        ) ??
        '';
    // Only the account's own playlists (`VL` + `PL…`) are
    // editable; the rest are YouTube's own rows.
    if (!browseId.startsWith('VLPL')) return null;
    final id = browseId.substring(2);
    var count = 0;
    final subtitle = runsText(nav(node, const ['subtitle', 'runs']));
    final m = RegExp(r'(\d+)\s+(?:track|song)s?').firstMatch(subtitle);
    if (m != null) count = int.tryParse(m.group(1) ?? '') ?? 0;
    String? art;
    final thumbs = nav(node, const [
      'thumbnailRenderer',
      'musicThumbnailRenderer',
      'thumbnail',
      'thumbnails',
    ]);
    if (thumbs is List && thumbs.isNotEmpty) {
      art = str((thumbs.last as Map?)?['url']);
    }
    // The owner is the first subtitle run linking to the owner's channel.
    final owner = _ownerOfSubtitleRuns(nav(node, const ['subtitle', 'runs']));

    return AccountPlaylist(
      id: id,
      title: title,
      itemCount: count,
      art: art,
      arts: art == null ? const [] : [art],
      owner: owner.$1,
      ownerId: owner.$2,
    );
  }

  /// The channel owner of subtitle runs, or ('', '').
  (String, String) _ownerOfSubtitleRuns(dynamic runs) {
    if (runs is! List || runs.isEmpty) return ('', '');
    for (final r in runs) {
      final owner = _ownerOfOneRun(r);
      if (owner.$1.isNotEmpty) return owner;
    }
    final first = runs.first;

    return _ownerOfOneRun(first);
  }

  /// The channel owner of one subtitle run, or ('', '').
  (String, String) _ownerOfOneRun(dynamic r) {
    final text = (str(nav(r, const ['text'])) ?? '').trim();
    final lower = text.toLowerCase();
    if (lower == 'public' ||
        lower == 'unlisted' ||
        lower == 'public playlist' ||
        lower == 'unlisted playlist' ||
        (lower.contains('playlist') &&
            (lower.startsWith('public') || lower.startsWith('unlisted')))) {
      return ('', '');
    }
    final id =
        str(
          nav(r, const ['navigationEndpoint', 'browseEndpoint', 'browseId']),
        ) ??
        '';

    return (text, id);
  }

  /// One page of a playlist's rows: its tracks, the token for the page
  /// after it, and whether the body was an error rather than a page.
  ///
  /// A 5000-track playlist page is the largest reply the app reads, and this
  /// is what runs on the worker for it: the rows are models by the time they
  /// reach the isolate that draws.
  static ({List<Track> tracks, String? continuation, bool error})
  _playlistTracksPage(dynamic res) {
    if (_isErrorResponse(res)) {
      return (tracks: const <Track>[], continuation: null, error: true);
    }
    final tracks = <Track>[];
    for (final li in findAll(res, 'musicResponsiveListItemRenderer')) {
      final t = parseListItem(li);
      if (t == null) continue;
      // Playlist rows keep the running time in the fixed columns.
      final duration = parseRowDuration(li);
      tracks.add(duration > 0 ? t.copyWith(durationSec: duration) : t);
    }

    return (
      tracks: tracks,
      continuation: _continuationToken(res),
      error: false,
    );
  }

  /// Posts a subscription change for [channelId]; false when the id is
  /// blank, YouTube reports an error, or the call fails.
  Future<bool> _setSubscription(String path, String channelId) async {
    if (channelId.trim().isEmpty) return false;
    try {
      final res = await post(
        path,
        _bodyWith({
          'channelIds': [channelId],
        }),
      );

      return !_isErrorResponse(res);
    } on Object catch (_) {
      return false;
    }
  }

  /// The `likeStatus` a watch-next/player response's overlay carries, or
  /// null when it has none.
  static String? _overlayLikeStatus(dynamic res) => str(
    nav(res, const [
      'playerOverlays',
      'playerOverlayRenderer',
      'actions',
      0,
      'likeButtonRenderer',
      'likeStatus',
    ]),
  );

  /// The rating a watch-next response carries for the track.
  RatingStatus _fetchedRating(dynamic res, Track? panel) {
    if (res == null) return RatingStatus.unknown;
    final overlay = _overlayLikeStatus(res);
    final overlayRating = overlay == null
        ? RatingStatus.unknown
        : RatingStatus.fromValue(overlay);
    if (overlayRating != RatingStatus.unknown) return overlayRating;

    return panel?.rating ?? RatingStatus.unknown;
  }

  /// The track as the watch-next panel describes it.
  ///
  /// The panel wins over thin or generic credits, fills a missing
  /// duration and ORs the explicit badge, while the catalog reference
  /// and title keep their precedence (see [mergeTrack]).
  Track _applyPanel(Track track, Track panel) => mergeTrack(track, panel);

  /// The track with the album kind and year filled in.
  Future<Track> _fillAlbumDetails(Track track) async {
    final ref = track.album;
    final refId = ref?.browseId;
    if (ref == null || refId == null) return track;
    if (ref.kind != null && ref.year.isNotEmpty) return track;
    AlbumDetail? detail = _albumDetailsCache[refId];
    detail ??= await album(refId, audioTracks: false).catchError((_) => null);
    if (detail == null) return track;
    _trimAlbumCache(_albumDetailsCache);
    _albumDetailsCache[refId] = detail;

    return track.copyWith(
      album: AlbumRef(
        detail.title.isEmpty ? ref.name : detail.title,
        browseId: refId,
        kind: detail.kind ?? ref.kind,
        year: detail.year.isNotEmpty ? detail.year : ref.year,
      ),
    );
  }

  /// The XSRF token that makes beacons record history: cached session
  /// token, fetched lazily on first use after launch/login.
  ///
  /// A failed scrape is remembered for [_xsrfRetryAfter]: the token is
  /// asked for on every watchtime heartbeat (ten seconds), and without
  /// this an expired cookie turned each heartbeat into a fresh homepage
  /// download for the rest of the session.
  Future<String?> _resolveXsrfToken() async {
    var token = auth.sessionToken;
    if (token != null && token.isNotEmpty) return token;
    final failedAt = _xsrfFailedAt;
    if (failedAt != null &&
        DateTime.now().difference(failedAt) < _xsrfRetryAfter) {
      return null;
    }
    try {
      token = await fetchSessionToken();
    } on Object catch (_) {
      token = null;
    }
    if (token == null || token.isEmpty) {
      _xsrfFailedAt = DateTime.now();

      return null;
    }
    _xsrfFailedAt = null;
    final s = auth;
    auth = AuthSession(
      cookie: s.cookie,
      sapisidHash: s.sapisidHash,
      accessToken: s.accessToken,
      sessionToken: token,
    );

    return token;
  }

  /// Per-playback session tokens: fetched once per cpn, reused for the
  /// track's heartbeats. A later heartbeat retries the fetch when the
  /// first attempt failed transiently.
  Future<WatchtimeContext?> _resolveWatchtimeContext(
    String videoId,
    String cpn,
  ) async {
    var ctx = _watchtimeContexts[cpn];
    if (ctx == null) {
      try {
        ctx = await watchtimeContext(videoId);
      } on Object catch (_) {
        ctx = null;
      }
      if (ctx != null) {
        if (_watchtimeContexts.length > _watchtimeContextCacheSize) {
          final old = _watchtimeContexts.keys.isNotEmpty
              ? _watchtimeContexts.keys.first
              : null;
          if (old != null) {
            _watchtimeContexts.remove(old);
            _watchtimeStartMs.remove(old);
            _watchtimeLastRtn.remove(old);
          }
        }
        _watchtimeContexts[cpn] = ctx;
      }
    }

    return ctx;
  }

  /// The timing counters of one watchtime beacon: lactMs, rtn, rti.
  ///
  /// rtn chains the previous per-cpn value; rti lags it by one step.
  ({int lactMs, int rti, int rtn}) _beaconTiming(String cpn) {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final startMs = _watchtimeStartMs.putIfAbsent(cpn, () => nowMs);
    var lactMs = nowMs - startMs;
    if (lactMs < 0) lactMs = 0;
    final rtn =
        (_watchtimeLastRtn[cpn] ?? _watchtimeInitialRtn) + _watchtimeRtnStep;
    final rti = rtn - _watchtimeRtnStep;
    _watchtimeLastRtn[cpn] = rtn;

    return (lactMs: lactMs, rtn: rtn, rti: rti);
  }

  /// Formats seconds for beacon params, clamping negatives to zero.
  String _fmtSec(double v) => (v < 0 ? 0.0 : v).toStringAsFixed(3);

  /// Builds a `stats/playback` URL in the real web client's shape.
  String _playbackUrl(
    WatchtimeContext ctx,
    WatchtimeBeacon beacon,
    int lactMs,
  ) {
    final len = beacon.durationSec > 0.0 ? beacon.durationSec : ctx.lenSec;
    final videoId = beacon.videoId;
    final cpn = beacon.cpn;
    final currentSec = beacon.currentSec;
    final playlistId = beacon.playlistId;
    final out = StringBuffer()
      ..write('https://music.youtube.com/api/stats/playback')
      ..write('?ns=yt&el=detailpage&cpn=$cpn')
      ..write('&ver=2&cmt=${_fmtSec(currentSec)}')
      ..write('&fmt=0&fs=0&rt=${_fmtSec(currentSec + _beaconRtOffsetSec)}')
      ..write('&euri&lact=$lactMs')
      ..write('&cl=$_beaconClientId')
      ..write('&mos=0&volume=100')
      ..write('&cbr=Chrome&cbrver=$_beaconCbrVer')
      ..write('&c=WEB_REMIX&cver=${clientVersion()}')
      ..write('&cplayer=UNIPLAYER&cos=X11&cplatform=DESKTOP')
      ..write('&hl=en_US&cr=US&uga=m18')
      ..write('&len=${_fmtSec(len)}');
    _appendBeaconTail(
      out,
      _BeaconTail(ctx: ctx, videoId: videoId, playlistId: playlistId),
    );

    return out.toString();
  }

  /// Builds a `stats/watchtime` URL in the real web client's shape.
  String _watchtimeUrl(
    WatchtimeContext ctx,
    WatchtimeBeacon beacon,
    int lactMs,
    int rtn,
    int rti,
  ) {
    final len = beacon.durationSec > 0.0 ? beacon.durationSec : ctx.lenSec;
    final videoId = beacon.videoId;
    final cpn = beacon.cpn;
    final startSec = beacon.startSec;
    final currentSec = beacon.currentSec;
    final state = beacon.state.wireName;
    final playlistId = beacon.playlistId;
    final out = StringBuffer()
      ..write('https://music.youtube.com/api/stats/watchtime')
      ..write('?ns=yt&el=detailpage&cpn=$cpn')
      ..write('&ver=2&cmt=${_fmtSec(currentSec)}')
      ..write('&fmt=0&fs=0&rt=${_fmtSec(currentSec + _beaconRtOffsetSec)}')
      ..write('&euri&lact=$lactMs')
      ..write('&cl=$_beaconClientId')
      ..write('&state=$state')
      ..write('&volume=100')
      ..write('&cbr=Chrome&cbrver=$_beaconCbrVer')
      ..write('&c=WEB_REMIX&cver=${clientVersion()}')
      ..write('&cplayer=UNIPLAYER&cos=X11&cplatform=DESKTOP')
      ..write('&hl=en_US&cr=US&uga=m18')
      ..write('&len=${_fmtSec(len)}')
      ..write('&rtn=$rtn&afmt=251&idpj=-8&ldpj=-16&rti=$rti')
      ..write('&st=${_fmtSec(startSec)}&et=${_fmtSec(currentSec)}')
      ..write('&muted=0&vis=10');
    _appendBeaconTail(
      out,
      _BeaconTail(ctx: ctx, videoId: videoId, playlistId: playlistId),
    );
    // final=1 on pause signals end-of-session so YT finalises the watch record.
    if (beacon.state == WatchtimeState.paused) out.write('&final=1');

    return out.toString();
  }

  /// Appends the identity/session tail (`docid`, `ei`, `plid`, `referrer`,
  /// `of`, `vm`).
  void _appendBeaconTail(StringBuffer out, _BeaconTail tail) {
    out.write('&docid=${tail.videoId}');
    out.write('&ei=${tail.ctx.ei}');
    out.write('&plid=${tail.ctx.plid}');
    final playlistId = tail.playlistId;
    if (playlistId != null && playlistId.isNotEmpty) {
      out.write(
        '&referrer=${Uri.encodeComponent('https://music.youtube.com/playlist?list=$playlistId')}',
      );
      out.write('&list=$playlistId');
    } else {
      out.write(
        '&referrer=${Uri.encodeComponent('https://music.youtube.com/watch?v=${tail.videoId}')}',
      );
    }
    out.write('&of=${tail.ctx.of}');
    out.write('&vm=${tail.ctx.vm}');
  }

  /// Fallback GET beacon with SAPISIDHASH/Bearer header (204s but may not
  /// record history without session_token). Shared with [postBeacon].
  Future<int> _getBeaconStatus(
    String url,
    String referer,
    AuthSession candidate,
  ) async {
    final headers = _beaconHeaders(referer, candidate);
    final res = await _dio
        .getUri<String>(Uri.parse(url), options: Options(headers: headers))
        .timeout(const Duration(seconds: 30));

    return res.statusCode ?? -1;
  }

  /// Headers for a stats beacon, choosing the cookie authorization when
  /// available and falling back to a Bearer token.
  Map<String, String> _beaconHeaders(
    String referer,
    AuthSession candidate, {
    bool json = false,
  }) {
    final headers = <String, String>{
      'User-Agent': _beaconUa,
      'Origin': _origin,
      'Referer': referer,
      if (json) 'Content-Type': 'application/json',
    };
    final cookie = candidate.cookie;
    if (cookie != null && cookie.isNotEmpty) headers['Cookie'] = cookie;
    final sapisid = candidate.sapisidHash;
    final bearer = candidate.accessToken;
    if (sapisid != null && sapisid.isNotEmpty) {
      headers['Authorization'] = 'SAPISIDHASH $sapisid';
    } else if (bearer != null && bearer.isNotEmpty) {
      headers['Authorization'] = 'Bearer $bearer';
    }

    return headers;
  }

  /// Whether an error body is the server's problem rather than the
  /// session's: throttling and 5xx are retried or reported as such
  /// elsewhere, and must not be read as "this cookie is dead".
  static bool _looksServerSide(dynamic res) {
    final error = res is Map ? res['error'] : null;
    final code = error is Map ? error['code'] : null;
    if (code is int) {
      return code == _httpTooManyRequests || code >= _httpServerError;
    }
    final status = error is Map ? error['status'] : null;
    if (status is String) {
      return status.contains('RESOURCE_EXHAUSTED') ||
          status.contains('INTERNAL') ||
          status.contains('UNAVAILABLE');
    }

    return false;
  }

  /// First [n] characters of [s], for debug logging.
  static String _clip(String s, int n) => s.length <= n ? s : s.substring(0, n);
}

/// The grouped result categories of a search, before they are turned
/// into the stable response sections.
/// The parsed answer of a search: the categorized result sections plus
/// the "best match" entity from the top-result card shelf, when the
/// response carries one (unfiltered searches only).
class SearchResults {
  /// Takes the parsed categories, and the top-result entity when the response
  /// carried one.
  const SearchResults({required this.sections, this.bestMatch});

  /// Result sections keyed by category ("Songs", "Albums/EP/Singles", …).
  final Map<String, List<ShelfItem>> sections;

  /// The entity the top-result card (`musicCardShelfRenderer`) stands
  /// for — a song, artist, album or playlist.
  final ShelfItem? bestMatch;
}

class _SearchGroups {
  _SearchGroups({
    required this.songs,
    required this.releases,
    required this.artists,
    Set<String>? videoIds,
    Set<String>? audioIds,
  }) : videoIds = videoIds ?? <String>{},
       audioIds = audioIds ?? <String>{};

  /// The songs, keyed by video id.
  final Map<String, SongItem> songs;

  /// The releases, keyed by browse id.
  final Map<String, BrowseItem> releases;

  /// The artists, keyed by browse id.
  final Map<String, BrowseItem> artists;

  /// Video ids known to come from music-video / UGC rows (`OMV`/`UGC` or
  /// the `Videos` shelf) rather than audio-only releases.
  final Set<String> videoIds;

  /// Video ids confirmed as audio-only releases (`MUSIC_VIDEO_TYPE_ATV`, the
  /// `Songs` shelf, or album/artist catalog lookups).
  final Set<String> audioIds;

  /// The browse ids of the artists in the result.
  Set<String> get dominantArtistIds =>
      artists.values.map((artist) => artist.browseId).toSet();

  /// The canonical names of the artists in the result.
  Set<String> get dominantArtistNames => artists.values
      .map((artist) => canonicalMetadata(artist.title))
      .where((name) => name.isNotEmpty)
      .toSet();

  /// Whether [release] belongs to one of the artists in the result.
  bool isDominantRelease(BrowseItem release) {
    final names = dominantArtistNames;
    if (names.isEmpty) return false;
    final subtitle = ' ${canonicalMetadata(release.subtitle)} ';

    return names.any((name) => subtitle.contains(' $name '));
  }
}

/// The canonical words of [value], for token-based text matching.
Set<String> _wordSet(String value) =>
    canonicalMetadata(value)
        .split(' ')
        .where((word) => word.isNotEmpty)
        .toSet();
