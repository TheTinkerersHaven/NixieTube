// Central UI state holder wiring navigation, content, library, ratings
// and playback reporting.
//
// [AppState] is a Riverpod Notifier publishing immutable [AppSnapshot]s.
// Widgets watch the domain providers in state/app_state_provider.dart,
// which select one slice of that snapshot, and send commands through
// `appStateProvider.notifier`. Async jobs are fenced with generation
// counters, so a stale load never publishes over a newer one.

import 'dart:async';
import 'dart:io' show SocketException;
import 'dart:math' show Random;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/painting.dart' show PaintingBinding;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart'
    show BuildContext, Color, ColorScheme, ValueNotifier;
import 'package:nixietube/core/artwork/artwork_store.dart';
import 'package:nixietube/core/innertube/account_library.dart';
import 'package:nixietube/core/innertube/auth_session.dart';
import 'package:nixietube/core/innertube/inner_tube.dart';
import 'package:nixietube/core/innertube/lyrics.dart';
import 'package:nixietube/core/innertube/metadata.dart'
    show hasGenericReleaseArtist;
import 'package:nixietube/core/innertube/parse.dart';
import 'package:nixietube/core/innertube/stream_resolver.dart';
import 'package:nixietube/core/innertube/track_merge.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/core/player/downloads.dart';
import 'package:nixietube/core/player/player_controller.dart';
import 'package:nixietube/core/player/player_state.dart';
import 'package:nixietube/database/local_cache.dart'
    show LocalCache, TrackMetaEntry;
import 'package:nixietube/sys/haptics.dart';
import 'package:nixietube/sys/log.dart';
import 'package:nixietube/sys/sys_config.dart';
import 'package:nixietube/sys/updater.dart';
import 'package:nixietube/ui/playback_reporter.dart';
import 'package:nixietube/ui/state/app_snapshot.dart';
import 'package:nixietube/ui/state/navigation_state.dart'
    show NavEntry, Screen, NavigationController, sameNavigationName;
import 'package:nixietube/ui/state/pinned_picks_state.dart'
    show PinnedPicksState;
import 'package:nixietube/ui/state/player_providers.dart'
    show playerControllerProvider;
import 'package:nixietube/ui/state/player_state_compare.dart'
    show isProgressOnlyUpdate, isVolumeOnlyUpdate;
import 'package:nixietube/ui/state/quick_picks.dart' show rankPickSongs;
import 'package:nixietube/ui/state/rating_service.dart' show RatingService;
import 'package:nixietube/ui/state/search_state.dart'
    show SearchState, SearchUiState;
import 'package:nixietube/ui/state/service_providers.dart'
    show
        appConfigurationProvider,
        appUpdatesProvider,
        artworkStoreProvider,
        downloadsProvider,
        innerTubeProvider,
        localCacheProvider,
        openUrlProvider,
        streamResolverProvider;
import 'package:nixietube/ui/theme.dart' show ThemeSource, resolveColorScheme;
import 'package:nixietube/ui/widgets/app_message.dart'
    show AppMessageKind, reportAppMessage;
import 'package:nixietube/ui/widgets/browser_login_mobile.dart'
    show clearSystemCookies;

export 'state/app_snapshot.dart' show HomeUiState;
export 'state/navigation_state.dart'
    show NavEntry, NavigationController, Screen;
export 'state/search_state.dart' show SearchUiState;

/// Loads one track's LRCLIB lyrics (with the album LRCLIB knows).
typedef LrclibLyrics =
    Future<({List<LyricLine> lines, String? album})> Function(Track track);

/// Loads one track's lyrics from YouTube Music.
typedef YtmLyrics = Future<List<LyricLine>> Function(Track track);

/// Loads one track's lyrics from one provider of the priority chain.
typedef LyricsFetch = Future<List<LyricLine>> Function(Track track);

/// Loaded state of the home feed.
///
/// Entries the "Trending globally" home row previews. The worldwide
/// chart is a 100-track playlist and every row costs an artwork load
/// plus a cover lookup, so the row carries a preview the size of the
/// screen's other rows instead of the whole chart.
const _globalTrendingMax = 25;

/// The library's own liked-songs list. YouTube serves it as a playlist, but
/// the app already holds every row, so its page is built from the state.
const likedPlaylistId = '__liked';

const _log = TaggedLog('app');

/// Central UI state holder, owned by Riverpod as a [Notifier].
///
/// The notifier keeps the mutable working state and publishes an immutable
/// [AppSnapshot] on every change. The domain providers select one slice of
/// that snapshot, so a change in one domain never wakes a watcher of
/// another. Tests may build it directly with the services under test; the
/// provider path reads those services from the container instead.
class AppState extends Notifier<AppSnapshot> {
  /// Wires the state to the services it drives. Everything else starts
  /// empty and unloaded; [loadLibrary] fills it once the session is read.
  ///
  /// The service arguments are optional only for the provider path: when
  /// they are omitted, [build] reads them from the app's service providers.
  /// Direct construction (tests and standalone use) passes them explicitly
  /// and works before the state is attached to a container.
  AppState({
    InnerTube? tube,
    PlayerController? player,
    ArtworkStore? art,
    SysConfig? config,

    /// The navigation controller that owns the stack. Bootstrap injects one;
    /// tests and standalone use may omit it and let the state create one.
    NavigationController? navigation,
    Future<void> Function(String url)? openUrl,
    LocalCache? localCache,
    Downloads? downloads,
    StreamResolver? streamResolver,
    Updater? updater,
    // Test seams: the Lyrics tab's provider lookups. Production uses
    // LRCLIB and YT Music over the network.
    LrclibLyrics? lrclibLyrics,
    YtmLyrics? ytmLyrics,
    // Test seam: replaces any of the chain's providers wholesale.
    Map<LyricsSource, LyricsFetch>? lyricFetchers,
  }) : _nav = navigation ?? NavigationController() {
    _pendingLocalCache = localCache;
    _pendingDownloads = downloads;
    _pendingStreamResolver = streamResolver;
    _pendingUpdater = updater;
    _pendingLrclibLyrics = lrclibLyrics;
    _pendingYtmLyrics = ytmLyrics;
    _pendingLyricFetchers = lyricFetchers;
    if (tube != null &&
        player != null &&
        art != null &&
        config != null &&
        openUrl != null) {
      _initialize(
        tube: tube,
        player: player,
        art: art,
        config: config,
        openUrl: openUrl,
        localCache: localCache,
        downloads: downloads,
        streamResolver: streamResolver,
        updater: updater,
        lrclibLyrics: lrclibLyrics,
        ytmLyrics: ytmLyrics,
        lyricFetchers: lyricFetchers,
      );
    }
  }

  bool _initialized = false;
  bool _attached = false;
  LocalCache? _pendingLocalCache;
  Downloads? _pendingDownloads;
  StreamResolver? _pendingStreamResolver;
  Updater? _pendingUpdater;
  LrclibLyrics? _pendingLrclibLyrics;
  YtmLyrics? _pendingYtmLyrics;
  Map<LyricsSource, LyricsFetch>? _pendingLyricFetchers;

  void _initialize({
    required InnerTube tube,
    required PlayerController player,
    required ArtworkStore art,
    required SysConfig config,
    required Future<void> Function(String url) openUrl,
    LocalCache? localCache,
    Downloads? downloads,
    StreamResolver? streamResolver,
    Updater? updater,
    LrclibLyrics? lrclibLyrics,
    YtmLyrics? ytmLyrics,
    Map<LyricsSource, LyricsFetch>? lyricFetchers,
  }) {
    _tube = tube;
    _player = player;
    _art = art;
    _library = AccountLibrary(tube: tube);
    _config = config;
    _localCache = localCache;
    Haptics.enabled = config.haptics;
    _openUrl = openUrl;
    _downloads = downloads;
    _lrclibLyrics = lrclibLyrics ?? _fetchLrclibLyrics;
    _ytmLyrics = ytmLyrics ?? _fetchYtmLyrics;
    _lyricFetchers = {
      LyricsSource.betterLyrics: _fetchBetterLyrics,
      LyricsSource.unison: _fetchUnisonLyrics,
      LyricsSource.lyricsPlus: _fetchLyricsPlus,
      LyricsSource.kugou: _fetchKugou,
      LyricsSource.lrclib: _lrclibChainFetch,
      LyricsSource.ytmusic: _ytmLyrics,
      ...?lyricFetchers,
    };
    _streamResolver = streamResolver ?? StreamResolver();
    _updater = updater ?? Updater();
    _rating = RatingService(likesTrack: _isLikedTrack);
    _searchState = SearchState(
      tube: tube,
      stampSections: _stampSearchSections,
      formatError: friendlyError,
      recordEnrichedRating: _recordEnrichedRating,
      configDirPath: _config.directory,
      onChanged: _safeNotify,
    );
    _playback = PlaybackReporter(tube: tube, notify: _safeNotify);
    _playerSub = _player.states.listen(_onPlayerState);
    _pins.load();
    // Seed the published scheme from the remembered system accent:
    // the tray/window icon renders before the async platform fetch
    // lands, so without this it would start on the built-in fallback
    // every launch. The themed shell republishes live values after.
    displayScheme.value = resolveColorScheme(
      source: ThemeSource.fromKey(_config.themeSource),
      seedColor: _config.themeSeedColor,
      rememberedSystemPrimary: _config.themeSystemPrimary,
      primaryOverride: _config.themePrimaryOverride,
      secondaryOverride: _config.themeSecondaryOverride,
      tertiaryOverride: _config.themeTertiaryOverride,
      surfaceOverride: _config.themeSurfaceOverride,
    );
    _initialized = true;
  }

  @override
  AppSnapshot build() {
    if (!_initialized) {
      _initialize(
        tube: ref.read(innerTubeProvider),
        player: ref.read(playerControllerProvider),
        art: ref.read(artworkStoreProvider),
        config: ref.read(appConfigurationProvider),
        openUrl: ref.read(openUrlProvider),
        localCache: _pendingLocalCache ?? ref.read(localCacheProvider),
        downloads: _pendingDownloads ?? ref.read(downloadsProvider),
        streamResolver:
            _pendingStreamResolver ?? ref.read(streamResolverProvider),
        updater: _pendingUpdater ?? ref.read(appUpdatesProvider),
        lrclibLyrics: _pendingLrclibLyrics,
        ytmLyrics: _pendingYtmLyrics,
        lyricFetchers: _pendingLyricFetchers,
      );
    }
    if (!_attached) {
      _attached = true;
      ref.onDispose(_disposeInternal);
    }

    return _snapshot();
  }

  AppSnapshot _snapshot() => (
    config: _configSnapshot(),
    account: _accountSnapshot(),
    library: _librarySnapshot(),
    home: _homeSnapshot(),
    updates: _updatesSnapshot(),
    shell: _shellSnapshot(),
    nowPlaying: _nowPlayingSnapshot(),
    lyrics: _lyricsSnapshot(),
    lyricsUi: LyricsUiState(
      offers: Map.unmodifiable(_lyricsOffers),
      asking: Set.unmodifiable(_lyricsAsking),
      providers: List.unmodifiable(lyricsProviders),
      pinned: _lyricsPinned,
      autoSource: _lyricsAutoSource,
    ),
    playlistDialog: _playlistDialogSnapshot(),
    navigation: NavigationSnapshot(
      screen: _nav.screen,
      detailItem: _nav.detailItem,
      parentScreen: _nav.parentScreen,
      canGoBack: _nav.canGoBack,
      pages: _nav.pages,
    ),
    search: SearchSnapshot(
      search: _searchState.search,
      searchSuggestions: _searchState.searchSuggestions,
      searchHistory: _searchState.searchHistory,
    ),
    subscribedChannels: _subscribedSnapshot,
    artworkTicks: (cache: _artworkCacheTick, squareCover: _squareCoverTick),
    paletteTick: _paletteTick,
    progressTick: _progressTick,
    volumeTick: _volumeTick,
    likedRevision: _likedRevision,
    playlistRevision: _playlistRevision,
  );

  ConfigSnapshot _configSnapshot() {
    final config = _config;

    return (
      audioQuality: config.audioQuality,
      audioCacheEnabled: config.audioCacheEnabled,
      audioCacheMb: config.audioCacheMb,
      audioDownloadAhead: config.audioDownloadAhead,
      seamlessPlayback: config.seamlessPlayback,
      trackGapMs: config.trackGapMs,
      audioAttenuationDb: config.audioAttenuationDb,
      loudnessNormalization: config.loudnessNormalization,
      normalizationLevel: config.normalizationLevel,
      showArtistLogos: config.showArtistLogos,
      spotifyCanvasEnabled: config.spotifyCanvasEnabled,
      spotifyConnected: config.spotifySpDc.trim().isNotEmpty,
      spotifyCanvasHash: config.spotifyCanvasHash,
      spotifyRemoteConfigUrl: config.spotifyRemoteConfigUrl,
      haptics: config.haptics,
      highContrast: config.highContrast,
      reducedMotion: config.reducedMotion,
      underlineLinks: config.underlineLinks,
      lyricsProviders: config.lyricsProviders,
      themeSource: config.themeSource,
      themeSeedColor: config.themeSeedColor,
      themePrimaryOverride: config.themePrimaryOverride,
      themeSecondaryOverride: config.themeSecondaryOverride,
      themeTertiaryOverride: config.themeTertiaryOverride,
      themeSurfaceOverride: config.themeSurfaceOverride,
      themeSystemPrimary: config.themeSystemPrimary,
      reportPlayback: config.reportPlayback,
      shareTemplate: config.shareTemplate,
      lastfmEnabled: config.lastfmEnabled,
      lastfmApiKey: config.lastfmApiKey,
      lastfmSecret: config.lastfmSecret,
      lastfmSessionKey: config.lastfmSessionKey,
      lastfmUsername: config.lastfmUsername,
      listenbrainzEnabled: config.listenbrainzEnabled,
      listenbrainzToken: config.listenbrainzToken,
      mprisEnabled: config.mprisEnabled,
      discordEnabled: config.discordEnabled,
      discordAppId: config.discordAppId,
      discordStatusText: config.discordStatusText,
      discordPauseHideMinutes: config.discordPauseHideMinutes,
    );
  }

  AccountSnapshot _accountSnapshot() => (
    account: account,
    accountAvatar: accountAvatar,
    hasCookieSession: hasCookieSession,
    loginValid: loginValid,
    loginBusy: loginBusy,
    loginDetail: loginDetail,
    authLoaded: authLoaded,
    libraryAvailable: libraryAvailable,
    signedIn: signedIn,
  );

  LibrarySnapshot _librarySnapshot() => (
    playlists: _playlists,
    liked: _liked,
    artists: _artists,
    recentArtists: _recentArtists,
    libraryLoading: _libraryLoading,
    likedLoadNote: likedLoadNote,
  );

  HomeSnapshot _homeSnapshot() => (
    home: home,
    activity: _activity,
    playCounts: _playCounts,
    historyTracks: _historyTracks,
    discover: _discover,
    discoverLoading: _discoverLoading,
    quickPicksLoading: _quickPicksLoading,
    pinnedPicks: pinnedPicks,
    localRecents: _localRecents,
  );

  UpdatesSnapshot _updatesSnapshot() => (
    info: _updateInfo,
    checking: _updateChecking,
    checked: _updateChecked,
    applying: _updateApplying,
    applied: _updateApplied,
    failed: _updateFailed,
    bannerDismissed: _dismissedUpdateBanner,
    focusAppUpdates: _focusAppUpdates,
  );

  AppShellSnapshot _shellSnapshot() => (
    needsOnboarding: needsOnboarding,
    offline: _offline,
    audioBackendUnavailable: _audioBackendError != null,
    sessionBannerDismissed: _dismissedSessionBanner,
    transientMessage: transientMessage,
    downloads: _downloads,
  );

  NowPlayingUiSnapshot _nowPlayingSnapshot() => (
    nowOpen: _nowOpen,
    nowReady: _nowReady,
    lyricsFull: _lyricsFull,
    lyricsSheetPending: _lyricsSheetPending,
    nowPlayingTabIndex: _nowPlayingTabIndex,
    nowPlayingTransitionDuration: nowPlayingTransitionDuration,
    coverPalette: _coverPalette,
  );

  LyricsSnapshot _lyricsSnapshot() => (
    lyrics: _lyrics,
    lyricsLoading: _lyricsLoading,
    lyricsProvider: _lyricsProvider,
    lyricsProvidersDone: _lyricsProvidersDone,
    lyricsProvidersTotal: _lyricsProvidersTotal,
  );

  PlaylistDialogSnapshot _playlistDialogSnapshot() => (
    track: _playlistDialogTrack,
    membership: _playlistMembership,
    loading: _playlistDialogLoading,
    error: _playlistDialogError,
  );

  @override
  bool updateShouldNotify(AppSnapshot previous, AppSnapshot next) =>
      previous != next;

  // ---------- Home / search / detail ----------

  /// What the home screen shows: its shelves, its loading and error state.
  HomeUiState home = HomeUiState();

  /// Test-only sign-in stub: widget tests set this (with
  /// [libraryOverride]) to reach signed-in UI without running
  /// the login flow, which would touch the real auth files
  /// on disk and the network.
  @visibleForTesting
  String? testAccount;

  /// Test-only library stub (avoids network in widget tests).
  @visibleForTesting
  AccountLibrary? libraryOverride;

  /// Per-launch shuffle nonce for the quick-picks grid: mixed into
  /// the deterministic picks seed so the grid rotates every app
  /// start instead of looking frozen while the library is static.
  /// Final per AppState, so the order never jumps mid-session.
  final int quickPicksNonce = Random().nextInt(_intCeiling);

  /// How many tracks the lyrics cache holds before the oldest is evicted.
  static const lyricsCacheCap = 96;

  /// Counts player updates that carry only playback progress. Sliders and
  /// time labels read the derived provider; everything else uses domains.
  int _progressTick = 0;

  /// Counts player updates that carry only a volume change.
  int _volumeTick = 0;

  /// Effective UI color scheme for non-widget consumers (tray icon),
  /// published by the themed shell next to MaterialApp. This remains a
  /// [ValueNotifier] because the tray renders outside the widget tree.
  final ValueNotifier<ColorScheme?> displayScheme = ValueNotifier(null);

  // ---------- Square cover resolution for lists ----------

  /// Counts resolutions of square covers, so artwork widgets re-check the
  /// cached cover through the artwork tick provider.
  int _squareCoverTick = 0;

  /// Counts palette resolutions; the backdrop washes select this through
  /// the palette tick provider instead of watching the whole app state.
  int _paletteTick = 0;

  /// Counts clears of the on-disk artwork cache, so visible artwork tiles
  /// re-fetch through the artwork tick provider.
  int _artworkCacheTick = 0;

  /// Test hooks bumping a generation counter the way a real resolution or
  /// cache clear does.
  /// Bumps the palette generation and republishes the snapshot.
  @visibleForTesting
  void bumpPaletteTick() {
    _paletteTick++;
    _safeNotify();
  }

  /// Bumps the square-cover generation and republishes the snapshot.
  @visibleForTesting
  void bumpSquareCoverTick() {
    _squareCoverTick++;
    _safeNotify();
  }

  /// Bumps the artwork-cache generation and republishes the snapshot.
  @visibleForTesting
  void bumpArtworkCacheTick() {
    _artworkCacheTick++;
    _safeNotify();
  }

  /// Number of progress-only player updates seen.
  int get progressTickCount => _progressTick;

  /// Number of volume-only player updates seen.
  int get volumeTickCount => _volumeTick;

  /// Number of palette resolutions; the backdrop washes select it.
  int get paletteTickCount => _paletteTick;

  /// Number of square-cover resolutions, so tiles re-check the cache.
  int get squareCoverTickCount => _squareCoverTick;

  /// Number of artwork-cache clears, so tiles re-fetch.
  int get artworkCacheTickCount => _artworkCacheTick;

  /// One-shot message for the shell's SnackBar: a user action that failed
  /// somewhere without a place of its own to show it.
  ///
  /// Unlike [playerState]'s error this is not about playback, and it is
  /// cleared once the shell has shown it.
  String? transientMessage;

  /// What the SnackBar's action does, when the failure has one (retrying
  /// a page that did not load).
  void Function()? transientAction;

  /// Duration of the overlay slide/fade (mirrored by
  /// `_NowPlayingOverlay`). Palette results landing inside this window
  /// are held until it ends so isolate completions don't rebuild
  /// mid-transition.
  static const nowPlayingTransition = Duration(milliseconds: 250);

  late final InnerTube _tube;
  late final PlaybackReporter _playback;
  late final PlayerController _player;
  late final ArtworkStore _art;

  /// Download state for the interface, when the app wired one in: the track
  /// menus, the queue rows and the settings page all read it, and it is null
  /// under a test double that has no cache.
  Downloads? _downloads;

  /// Whether the offline interface is in force (see [offline]).
  bool _offline = false;

  /// Whether the online feeds (library and home) have been started. The
  /// first run holds them back while the setup covers the window; see
  /// [startFeeds].
  bool _feedsStarted = false;
  late final AccountLibrary _library;
  late final SysConfig _config;
  late final Future<void> Function(String url) _openUrl;
  late final StreamResolver _streamResolver;
  late final Updater _updater;
  late final RatingService _rating;
  final NavigationController _nav;
  late final SearchState _searchState;
  StreamSubscription<PlayerState>? _playerSub;

  /// Set on dispose: fire-and-forget chains (lyrics, palette) can
  /// outlive the state in tests when the network lags past teardown,
  /// and must not notify afterwards.
  bool _disposed = false;

  /// Set by the startup audio probe when the native backend is
  /// unusable: playback refuses to start and the shell shows why,
  /// instead of a console message and a frozen transport.
  String? _audioBackendError;

  /// Startup update-check state: the newer release (if any), whether a
  /// check is in flight, and whether it has completed.
  UpdateInfo? _updateInfo;
  bool _updateChecking = false;
  bool _updateChecked = false;
  bool _updateApplying = false;
  bool _updateApplied = false;
  bool _updateFailed = false;
  bool _dismissedUpdateBanner = false;
  bool _focusAppUpdates = false;
  bool _dismissedSessionBanner = false;

  String _playbackSourceName = 'Your queue';

  /// Albums opened from a card's info menu, keyed by browse id.
  final Map<String, AlbumDetail> _albumInfoCache = {};

  /// How many album pages [_albumInfoCache] keeps, oldest evicted first.
  static const int _albumInfoCap = 32;

  List<Shelf>? _rankedShelvesCache;
  String _rankedShelvesKey = '';

  /// What the ranking above (and the quick-pick pool) last read, so a
  /// rebuild that changed none of it costs a comparison instead of a walk
  /// over the library.
  List<Shelf>? _rankedShelvesInput;
  List<Track>? _rankedActivity;
  List<Track>? _rankedLiked;
  List<BrowseItem>? _rankedRecentArtists;
  List<BrowseItem>? _rankedArtists;
  List<ShelfItem> _quickPickPool = const [];
  List<Track>? _pickActivity;
  List<Track>? _pickLiked;
  List<Track>? _pickHistory;
  Map<String, int>? _pickCounts;
  int _pickNonce = 0;
  final Set<String> _loadingMoreShelves = {};

  int _homeGen = 0;

  /// Library generation: bumped whenever the lists are cleared (sign-out),
  /// so a fetch that started under the old session cannot republish its
  /// rows over the cleared state.
  int _libraryGen = 0;

  /// Last queue identity seen on the player stream (video ids only;
  /// rating restamps must not retrigger). A change means new tracks
  /// entered Up Next, so their like states need a stamp pass.
  String _lastQueueKey = '';

  /// The queue a [_queueKey] value was built from, and that value.
  ///
  /// The ticker emits twice a second with the same queue list, so building
  /// the key anew meant a full join (tens of KB for a big playlist) on
  /// every tick, asleep or paused. Every queue edit allocates a new list,
  /// so the instance is a sound key.
  List<Track>? _queueKeySource;
  String _queueKeyValue = '';

  // ---------- Account / library ----------

  String? _account;

  String? _accountAvatar;

  /// Whether the stored session has been read.
  ///
  /// The credentials come from the secret store, so the session is
  /// restored asynchronously: until this is true the app does not know
  /// yet whether the account is signed in.
  bool _authLoaded = false;

  /// Whether the setup is being re-run on request.
  bool _onboardingRequested = false;

  List<AccountPlaylist> _playlists = [];

  /// Playlists whose header artwork is fetched at once.
  static const _playlistArtworkBatchSize = 4;

  /// Track covers a playlist card's collage takes from the top of the
  /// playlist, and therefore how many it reads when it has no header art.
  static const _playlistCollageCovers = 4;

  List<Track> _liked = [];

  /// Bumped whenever the liked list changes, so the liked playlist page
  /// can repaint from the library instead of holding its own copy.
  int _likedRevision = 0;

  /// Bumped whenever a playlist's membership changes, so an open playlist
  /// page refreshes instead of showing its stale rows.
  int _playlistRevision = 0;

  /// Test hooks bumping the revision counters the way a like or playlist
  /// edit does.
  @visibleForTesting
  void bumpLikedRevision() {
    _likedRevision++;
    _safeNotify();
  }

  /// Bumps the playlist-membership generation and republishes the snapshot.
  @visibleForTesting
  void bumpPlaylistRevision() {
    _playlistRevision++;
    _safeNotify();
  }

  /// The liked-list revision; an open liked page watches it.
  int get likedRevisionCount => _likedRevision;

  /// The playlist-membership revision; an open playlist page watches it.
  int get playlistRevisionCount => _playlistRevision;

  /// The song count YouTube reports for the liked-music playlist.
  ///
  /// It counts every entry of the playlist, while the shelf renders
  /// only the ones it can show, so it can be larger than the number
  /// of listed rows — exactly as in YouTube Music itself.
  int? _likedCount;

  /// `1 << 31`: the ceiling a count or a random nonce only needs an upper
  /// bound for, since nothing this class clamps or draws can reach it.
  static const _intCeiling = 1 << _intCeilingBits;
  static const _intCeilingBits = 31;

  /// YouTube's own cover for the liked-music playlist.
  String? _likedCover;

  /// Smallest cover width the liked-music card accepts: the card is
  /// small, so the 1200px original would be a needless download.
  static const _likedCoverMinWidthPx = 512;

  List<BrowseItem> _artists = [];

  bool _libraryLoading = false;

  /// Whether the two slots the quick-picks grid reads — liked songs and
  /// recent activity — are still on their way. Playlists and followed
  /// artists take longer and only feed the library screen, so the grid
  /// stops shimmering as soon as its own data is in.
  bool _quickPicksLoading = false;

  /// Whether the Discover rail is still being built; the home reserves
  /// its slot meanwhile instead of inserting the rail seconds later.
  bool _discoverLoading = false;

  /// How many liked songs the first fetch serves — enough to fill the
  /// grid and the rail — and therefore which slice the background tail
  /// fetch must leave untouched to avoid repainting visible rows.
  static const _likedHead = 150;

  List<Track> _activity = [];

  /// Entries the activity list keeps: enough for the quick-picks pool and
  /// the recent-artists row without holding a whole session's plays.
  static const _activityCap = 50;

  /// Enriched track metadata remembered across launches (panel artists,
  /// album, explicit flag), keyed by video id. Library lists (liked,
  /// activity) carry thin credits — single channel artist, tag album
  /// or none, never explicit — and only a watch-next panel fills them
  /// in. Stamping the cache paints full rows instantly on cold start;
  /// the background refresh heals whatever the cache misses,
  /// chunk by chunk. Trimmed to the most recently verified entries.
  static const _trackMetaCap = 500;
  final Map<String, TrackMetaEntry> _trackMeta = {};

  /// Pages of tracks the enrichment pass asks for at once: each one is a
  /// player read, so a wide burst would queue behind the track playing.
  static const _trackEnrichConcurrency = 6;

  /// Drift-backed SQLite cache, or null in standalone unit tests without one.
  LocalCache? _localCache;

  /// Memoized startup load of persisted local caches from SQLite.
  Future<void>? _localCachesLoad;

  /// Serial write chain for queued SQLite cache flushes.
  Future<void> _dbWrites = Future<void>.value();

  /// Dirty slices queued for the next coalesced microtask flush to SQLite.
  final Map<String, TrackMetaEntry> _dirtyTrackMeta = {};
  final Map<String, int> _dirtyPlayCounts = {};
  final Map<String, String> _dirtyArtistAvatars = {};
  bool _localRecentsDirty = false;
  bool _cacheSaveScheduled = false;

  /// Locally-played tracks (this session plus persisted recents from
  /// previous ones), most recent first. Server history lags behind
  /// what just played, so these are merged ahead of it on every
  /// library load — otherwise just-played songs vanish from quick
  /// picks until the server catches up.
  static const _localRecentCap = 30;
  List<Track> _localRecents = [];

  /// Local play counts by video id, bumped every time a new track
  /// starts and persisted across launches. Quick picks ranks recent
  /// songs by these ("most listened first"); entries for songs long
  /// out of rotation are pruned on save so the map stays small.
  /// Counts only cover this device — server history carries no play
  /// numbers, so those songs rank 0.
  static const _playCountCap = 300;
  Map<String, int> _playCounts = {};

  /// Imports YouTube watch history into the local play counts:
  /// history entries repeat per play, so occurrence counts merge
  /// with local counts, max wins. Max (not sum), because the
  /// history window overlaps recent local plays and summing would
  /// double-count them. Runs on login and session restore (effectively
  /// once per launch); empty remote results keep existing counts.
  /// The top history tracks are also kept for the quick-picks pool
  /// (in memory only) so heavy rotation from other sessions can
  /// surface here. Both maps are reassigned (not mutated) so the
  /// home selects fire and quick picks re-rank.
  List<Track> _historyTracks = [];

  /// How many of the imported history's most-played tracks are kept for
  /// the quick-picks pool.
  static const _historyTrackCap = 30;

  List<Track> _discover = [];

  /// Seeds the Discover rail is built from: a mix of recent and liked
  /// songs that is trimmed to this many before the rail is filled.
  static const _discoverSeedCount = 5;

  /// Tracks the Discover rail holds.
  static const _discoverPickLimit = 20;

  /// User-pinned quick picks, most recent pin last.
  late final PinnedPicksState _pins = PinnedPicksState(
    read: _config.get,
    write: _config.set,
  );

  List<BrowseItem> _recentArtists = [];

  /// Artists the recent-artists row shows.
  static const _recentArtistLimit = 20;

  final Map<String, String> _artistAvatarCache = {};

  /// Channel ids resolved per avatar request: the API takes a batch and
  /// each batch persists on its own, so a slow walk still makes progress.
  static const _artistAvatarBatchSize = 50;

  /// Bound on remembered avatar URLs (one per artist displayed).
  static const _artistAvatarCap = 300;

  final Map<String, bool> _artistPageCache = {};
  String? _ownChannelId;
  bool _ownChannelIdLoaded = false;

  /// Track lengths (seconds) learned for queue rows from the queue
  /// metadata pass, so a re-queued or re-opened row never costs another
  /// read. Ids an answer came back for without a length are remembered
  /// separately: asking again would only repeat the same empty answer.
  final Map<String, int> _knownDurations = {};
  final Set<String> _durationMisses = {};

  String? _loginDetail;

  bool _loginBusy = false;

  int _discoverGen = 0;
  int _avatarGen = 0;

  // ---------- Playlist dialog ----------

  Track? _playlistDialogTrack;

  Map<String, bool> _playlistMembership = {};

  final Map<String, String> _playlistItemIds = {};

  bool _playlistDialogLoading = false;

  String? _playlistDialogError;

  // ---------- Lyrics / enrichment ----------

  // YTM play counts: queue and playlist rows carry no views string, so
  // they are fetched lazily from the player endpoint and cached per
  // session (keyed by videoId). Failures stay uncached and refetch.
  final Map<String, int> _ytmPlays = <String, int>{};
  final Map<String, Future<int>> _ytmPlayJobs = <String, Future<int>>{};

  // Public like counts learned for the song-info panel, keyed by video
  // id. Rows from lists carry no count, so opening the dialog fetches it
  // once; later opens (and the now-playing panel) reuse the answer.
  final Map<String, int> _songInfoLikes = <String, int>{};

  /// The tab's provider lookups, keyed by source: production fetches, or
  /// the seams a test injects. Each provider is asked on its own — none
  /// ever answers for another — and the chain below decides which one the
  /// tab ends up showing.
  late final LrclibLyrics _lrclibLyrics;
  late final YtmLyrics _ytmLyrics;
  late final Map<LyricsSource, LyricsFetch> _lyricFetchers;

  List<LyricLine> _lyrics = [];

  /// Provider the shown lyrics came from: null while fetching, and null
  /// when every enabled provider missed the track.
  LyricsSource? _lyricsProvider;

  /// True while the chain is still asking providers (cache hits publish
  /// immediately and never flash a skeleton). Drives the shimmering
  /// placeholder lines.
  bool _lyricsLoading = false;

  /// How many lyrics providers in the current lookup chain have answered, and
  /// how many are enabled in total (both 0 when no chain is running).
  int _lyricsProvidersDone = 0;
  int _lyricsProvidersTotal = 0;

  /// Fences concurrent chains (track skips, a reorder mid-fetch): only the
  /// latest one may publish its result.
  int _lyricsGen = 0;

  /// One track's resolved lyrics with the provider that answered, so a
  /// revisit or a provider switch costs nothing. Only resolved lookups are
  /// stored — an empty one included, because every enabled provider was
  /// asked and the answer is the answer. Evicts the oldest entry past
  /// [lyricsCacheCap] so a long queue cannot grow the map without bound.
  final Map<String, ({LyricsSource source, List<LyricLine> lines})>
  _lyricsCache = {};

  /// The best rank [_lyricsRank] can give: word timing with two voices.
  static final int _lyricsTopRank = _lyricsRank(const [
    LyricLine(
      timeMs: 0,
      text: 'a',
      words: [LyricWord(startMs: 0, endMs: 1, text: 'a')],
      singer: 'v1',
    ),
    LyricLine(
      timeMs: 2,
      text: 'b',
      words: [LyricWord(startMs: 2, endMs: 3, text: 'b')],
      singer: 'v2',
    ),
  ]);

  /// What each enabled provider has for the song on screen, filling in as
  /// the answers land.
  ///
  /// Separate from [_loadLyrics], which stops as soon as it has the best
  /// answer it can hope for: the sheet has to name what *every* provider
  /// would give before the user can pick between them.
  final Map<LyricsSource, LyricsOffer> _lyricsOffers = {};

  /// The providers [collectLyricsOffers] is still waiting on.
  final Set<LyricsSource> _lyricsAsking = {};

  /// What the chain itself chose for this song, so "automatic" can be put
  /// back without asking again.
  LyricsSource? _lyricsAutoSource;

  /// The provider the user picked for this song, or null while the chain is
  /// choosing. Cleared when the song changes: the choice is about the track
  /// in front of them, not a new default.
  LyricsSource? _lyricsPinned;

  /// Cover palette bands for the Now Playing backdrop; empty until the
  /// artwork loads.
  List<Color> _coverPalette = [];
  final Map<String, List<Color>> _paletteCache = {};

  String? _lastLyricKey;
  String? _lastRatingVideoId;

  /// Last snapshot seen on the player stream, for progress detection.
  PlayerState? _lastNotified;

  /// Bumped per palette request, so a late decode cannot publish over a
  /// newer one.
  int _paletteGen = 0;

  /// Full-screen Now Playing overlay visibility.
  bool _nowOpen = false;

  /// End of the current transition hold, if any.
  DateTime? _paletteHoldUntil;

  /// The release timer for [openNow]/[closeNow]; cancelled in
  /// [dispose] so no fired timer can notify after the state is gone.
  Timer? _paletteHoldTimer;

  /// Palette computed mid-transition, applied when the hold releases.
  List<Color>? _pendingPalette;

  /// Whether the overlay slide completed. The heavy tab contents stay
  /// out until then so the transition's first frames stay cheap.
  bool _nowReady = false;

  /// Full-screen lyrics mode inside Now Playing: big auto-scrolling
  /// lyrics with the mini player bar at the bottom. Reset on close so
  /// reopening always lands on the standard two-column view.
  bool _lyricsFull = false;

  /// Set when fullscreen lyrics was opened from the phone's bottom
  /// sheet, so leaving fullscreen can bring that sheet back on Lyrics.
  bool _lyricsSheetPending = false;

  /// Remembered tab index (Up next / Lyrics / Info) for the Now
  /// Playing overlay, so reopening lands on the last tab used.
  /// The pane the Now Playing view remembers (Up next 0, Lyrics 1, Info 2).
  /// Lyrics is the default: the desktop stage opens on them, and the phone
  /// sheet names the pane it wants when it opens.
  int _nowPlayingTabIndex = 1;

  // ---------- Subscriptions ----------

  final Set<String> _subscribed = {};
  Set<String> _subscribedSnapshot = const {};
  final Set<String> _subscribeBusy = {};

  void _refreshSubscribedSnapshot() {
    _subscribedSnapshot = Set.unmodifiable(_subscribed);
  }

  /// The InnerTube client: library reads, search and stream resolution.
  InnerTube get tube => _tube;

  /// The playback controller this state mirrors.
  PlayerController get player => _player;

  /// The on-disk artwork store the views load covers through.
  ArtworkStore get art => _art;

  /// Download state for the interface; null when no audio cache was wired in.
  Downloads? get downloads => _downloads;

  /// Whether the offline interface is in force: the downloaded library
  /// stands in for the online one until the user goes back online.
  bool get offline => _offline;

  /// The settings store every toggle reads and writes.
  SysConfig get config => _config;

  /// The rating cache and write queue behind the like buttons.
  RatingService get rating => _rating;

  /// True when the native audio backend failed the startup probe.
  bool get audioBackendUnavailable => _audioBackendError != null;

  /// A newer release available on GitHub, or null when up to date.
  UpdateInfo? get updateInfo => _updateInfo;

  /// True while the startup update check is in flight.
  bool get updateChecking => _updateChecking;

  /// True when the startup update check has completed (available or not).
  bool get updateChecked => _updateChecked;

  /// True while an update is downloading or being handed to the installer.
  bool get updateApplying => _updateApplying;

  /// True once an AppImage was replaced or Android's installer was opened.
  bool get updateApplied => _updateApplied;

  /// True when the update could not be installed or handed to Android.
  bool get updateFailed => _updateFailed;

  /// True when the update banner asked Settings to show the App updates
  /// section; the screen scrolls there and clears the flag.
  bool get focusAppUpdates => _focusAppUpdates;

  /// Whether this build has an install flow: an AppImage replacement on
  /// desktop, or Android's system package installer on a phone.
  bool get canInstallUpdates => _updater.canInstall;

  /// Whether installing replaces the running binary directly, rather than
  /// asking Android's package installer to confirm an APK.
  bool get canInstallUpdatesInPlace => _updater.canInstallInPlace;

  /// Whether the user dismissed the update-available banner this session.
  bool get updateBannerDismissed => _dismissedUpdateBanner;

  /// Whether the user dismissed the expired-session banner this session.
  bool get sessionBannerDismissed => _dismissedSessionBanner;

  /// Latest player snapshot for selective UI reads.
  PlayerState get playerState => _player.state;

  /// Name of the album, playlist, mix or radio that supplied the current
  /// playback queue. This is captured when playback starts rather than
  /// inferred from the current track's album metadata.
  String get playbackSourceName => _playbackSourceName;

  /// The account library (playlists, likes, artists, subscriptions).
  AccountLibrary get library => _library;

  // ---------- Navigation ----------

  /// The current screen.
  Screen get screen => _nav.screen;

  /// The detail item shown by the detail screen.
  BrowseItem? get detailItem => _nav.detailItem;

  /// The last top-level destination before the current pushed screen.
  Screen? get parentScreen => _nav.parentScreen;

  /// Whether the user can navigate back.
  bool get canGoBack => _nav.canGoBack;

  /// The navigation stack, oldest first. The shell renders one route per
  /// entry; the list only changes when the stack does.
  List<NavEntry> get navPages => _nav.pages;

  /// The controller that owns the stack (injected by bootstrap, or created
  /// by this state). The navigation provider exposes it reactively; there is
  /// no second notifier mirroring it.
  NavigationController get navigationController => _nav;

  /// InnerTube-supplied custom mixes lifted out of the home shelves
  /// for the Mixed-for-you section: `VLRD…` mix playlist pages plus
  /// personalized mix seed cards (`RDEM…`/`RDCLAK…` watch cards such
  /// as My Mix or Discover Mix).
  List<HomeMix> get mixes => mixesOfShelves(home.shelves);

  /// The search controller. `searchStateProvider` exposes it reactively, so
  /// search updates no longer bump this state's revision.
  SearchState get searchState => _searchState;

  /// The current search results.
  SearchUiState get search => _searchState.search;

  /// The recorded search queries, newest first.
  List<String> get searchHistory => _searchState.searchHistory;

  /// Live autocomplete suggestions for the query being typed.
  List<String> get searchSuggestions => _searchState.searchSuggestions;

  /// The signed-in account's name, or null when signed out.
  String? get account => testAccount ?? _account;

  /// URL of the account's own avatar, when YouTube sends one.
  String? get accountAvatar => _accountAvatar;

  /// Full InnerTube access needs cookie + derived hash; Bearer-only
  /// sessions are limited.
  bool get authFull {
    final s = _tube.auth;

    return (s.cookie?.isNotEmpty ?? false) &&
        (s.sapisidHash?.isNotEmpty ?? false);
  }

  /// Whether a cookie session is saved at all.
  bool get hasCookieSession => (_tube.auth.cookie ?? '').isNotEmpty;

  /// True when the saved cookie session still reads the library.
  /// Re-checked at most every five minutes (the interval lives in
  /// `playback_reporter.dart`); starts
  /// optimistic so the UI doesn't flash "expired" before the
  /// first check lands.
  bool get loginValid => _playback.loginValid;

  /// True when the account library is reachable (signed in).
  bool get libraryAvailable => account != null;

  /// True when the account session is usable: the browser cookie
  /// session carries the library (playlists, liked songs, recent
  /// activity, followed artists), so one sign-in covers them all.
  bool get signedIn => hasCookieSession;

  /// Whether the stored session has been read yet.
  bool get authLoaded => _authLoaded;

  /// Whether the first-run setup still has to be shown.
  ///
  /// It shows once, on the first start: a fresh install has no
  /// session yet, while an account that is already signed in has
  /// nothing to set up. The session is read asynchronously, so the
  /// setup waits for it — otherwise a returning user would see it
  /// flash by.
  bool get needsOnboarding =>
      _onboardingRequested ||
      (!config.getBool('onboarding.done') && !hasCookieSession && _authLoaded);

  /// The account's own playlists, as the library list shows them.
  List<AccountPlaylist> get playlists => _playlists;

  /// The liked-songs shelf, head of the playlist followed by later pages.
  List<Track> get liked => _liked;

  /// A short note when the liked list holds fewer songs than the
  /// playlist counts, null when every song of it is listed.
  ///
  /// YouTube's playlist header counts every entry of the playlist while
  /// its shelf only renders the ones it can serve, so the two differ
  /// and the list has to say so.
  String? get likedLoadNote {
    final count = _likedCount;
    if (count == null || _liked.length >= count) return null;

    return '${_liked.length} of $count songs loaded';
  }

  /// The account library in use, including a test override.
  AccountLibrary get api => libraryOverride ?? _library;

  /// The channels the account follows.
  List<BrowseItem> get artists => _artists;

  /// True while the library's first payload is still loading.
  bool get libraryLoading => _libraryLoading;

  /// Whether the two slots the quick-picks grid reads are still on their
  /// way.
  bool get quickPicksLoading => _quickPicksLoading;

  /// Whether the Discover rail is still being built.
  bool get discoverLoading => _discoverLoading;

  /// The account's recent activity, newest first.
  List<Track> get activity => _activity;

  /// The most recent tracks played on this device, newest first,
  /// deduped by id and capped at [_localRecentCap].
  List<Track> get localRecents => _localRecents;

  /// Local play counts by video id (read-only use).
  Map<String, int> get playCounts => _playCounts;

  /// Top watch-history tracks by merged play count, for the
  /// quick-picks pool. In-memory only; refreshed by [importHistoryCounts].
  List<Track> get historyTracks => _historyTracks;

  /// Songs the Discover rail offers, built from recent and liked seeds.
  List<Track> get discover => _discover;

  /// The pinned quick picks, most recent pin last.
  List<ShelfItem> get pinnedPicks => _pins.picks;

  /// Channels the account has played lately.
  List<BrowseItem> get recentArtists => _recentArtists;

  /// The progress line the sign-in flow shows, if any.
  String? get loginDetail => _loginDetail;

  /// True while a sign-in job is running, so the button can disable itself.
  bool get loginBusy => _loginBusy;

  /// The track the add-to-playlist dialog is open for, if it is open.
  Track? get playlistDialogTrack => _playlistDialogTrack;

  /// Which playlists already hold [playlistDialogTrack], by playlist id.
  Map<String, bool> get playlistMembership => _playlistMembership;

  /// True while the dialog's membership read is in flight.
  bool get playlistDialogLoading => _playlistDialogLoading;

  /// Why the dialog's membership read failed, when it did.
  String? get playlistDialogError => _playlistDialogError;

  // ---------- Ratings ----------

  /// Whether ratings can be written: they need an account, and an
  /// anonymous session has nowhere to store them.
  bool get ratingsAvailable => _account != null || !_tube.auth.isAnonymous;

  /// Providers the priority chain asks, highest first: the persisted order
  /// minus anything switched off.
  List<LyricsSource> get lyricsProviders {
    final out = <LyricsSource>[];
    for (final key in _config.lyricsProviders.split(',')) {
      final source = LyricsSource.tryFromKey(key.trim());
      if (source != null && !out.contains(source)) out.add(source);
    }

    return out;
  }

  /// The lyrics shown on the Lyrics tab, empty until a provider answers.
  List<LyricLine> get lyrics => _lyrics;

  /// The provider the shown lyrics came from: null while fetching, and
  /// null when every enabled provider missed the track.
  LyricsSource? get lyricsProvider => _lyricsProvider;

  /// True while the lyrics chain is still asking providers.
  bool get lyricsLoading => _lyricsLoading;

  /// What the chain itself chose for this song, so "automatic" can be put
  /// back without asking again.
  LyricsSource? get lyricsAutoSource => _lyricsAutoSource;

  /// The provider the user picked for this song, or null while the chain
  /// is choosing.
  LyricsSource? get lyricsPinned => _lyricsPinned;

  /// What each provider has for the current track. Missing entries are
  /// providers that have not been asked yet.
  Map<LyricsSource, LyricsOffer> get lyricsOffers =>
      Map.unmodifiable(_lyricsOffers);

  /// The sources the chain is still asking for the current track.
  Set<LyricsSource> get lyricsAskingSources => Set.unmodifiable(_lyricsAsking);

  /// Cover palette bands for the Now Playing backdrop; empty until the
  /// artwork loads.
  List<Color> get coverPalette => _coverPalette;

  /// Whether the full-screen Now Playing overlay is showing.
  bool get nowOpen => _nowOpen;

  /// The overlay transition duration, collapsed to zero when the
  /// reduced-motion accessibility setting is on, so the Now Playing
  /// slide (and the palette hold that mirrors it) is instant.
  Duration get nowPlayingTransitionDuration =>
      config.reducedMotion ? Duration.zero : nowPlayingTransition;

  /// Whether the overlay's slide has completed, so its tabs may mount.
  bool get nowReady => _nowReady;

  /// Whether Now Playing is in its full-screen lyrics mode.
  bool get lyricsFull => _lyricsFull;

  /// Whether leaving full-screen lyrics should reopen the phone's sheet.
  bool get lyricsSheetPending => _lyricsSheetPending;

  /// The pane the Now Playing view remembers (Up next 0, Lyrics 1, Info 2).
  int get nowPlayingTabIndex => _nowPlayingTabIndex;

  /// The liked list's revision, exposed to Riverpod page providers.
  int get likedRevision => _likedRevision;

  /// The playlist membership revision, exposed to Riverpod page providers.
  int get playlistRevision => _playlistRevision;

  /// The channel ids currently known as subscribed, as a read-only view
  /// for the subscription domain provider.
  Set<String> get subscribedChannels => _subscribedSnapshot;

  /// The account library in use: the test stub when set, the
  /// InnerTube-backed one otherwise.
  AccountLibrary get _api => libraryOverride ?? _library;

  /// Remembers [v] as the pane to reopen on, notifying the shell.
  set nowPlayingTabIndex(int v) {
    if (v == _nowPlayingTabIndex) return;
    _nowPlayingTabIndex = v;
    _safeNotify();
  }

  /// The liked-songs page as the library holds it. When the list is still
  /// empty and a session exists, asks the library to load it first.
  Future<PlaylistDetail> likedPlaylistDetail() async {
    if (_liked.isEmpty && !_libraryLoading && hasCookieSession) {
      await loadLibrary();
    }

    return _likedDetail();
  }

  /// The account library row for [id], when it is one of the account's
  /// playlists. Used to resolve editability and owner for playlist pages.
  AccountPlaylist? playlistRow(String id) =>
      _playlists.where((p) => p.id == id).firstOrNull;

  /// Opens [url] in the system's external browser (see the `openUrl`
  /// wiring in `main.dart`).
  Future<void> openUrl(String url) => _openUrl(url);

  /// Opens the latest release in the system browser, for builds that
  /// cannot replace themselves.
  Future<void> openReleasesPage() => _openUrl(_updater.releasesPageUrl);

  /// Records a failed audio backend: the player refuses playback
  /// (see `PlayerController.backendUnavailable`) and the shell shows
  /// this text until restart.
  void reportAudioBackendUnavailable(String message) {
    if (_audioBackendError != null) return;
    _audioBackendError = message;
    _player.backendUnavailable = true;
    _player.backendUnavailableReason = message;
    _safeNotify();
  }

  /// Checks GitHub for a newer release once at startup, or again when
  /// [force] is set from the settings card. Best-effort: a failure is
  /// logged and leaves the state up to date.
  Future<void> checkForUpdates({bool force = false}) async {
    if (_updateChecking) return;
    if (_updateChecked && !force) return;
    _updateChecking = true;
    if (force) {
      _updateApplied = false;
      _updateFailed = false;
    }
    _safeNotify();
    UpdateInfo? info;
    try {
      info = await _updater.checkForUpdates();
    } on Object catch (_) {}
    if (_disposed) return;
    _updateInfo = info;
    _updateChecked = true;
    _updateChecking = false;
    _safeNotify();
  }

  /// Applies a downloaded update: replaces the running AppImage on desktop,
  /// or opens Android's package installer for the downloaded APK.
  /// Best-effort and never throws.
  Future<void> applyUpdate() async {
    final info = _updateInfo;
    if (info == null || _updateApplying) return;
    _updateApplying = true;
    _updateFailed = false;
    _safeNotify();
    String? path;
    try {
      path = await _updater.applyUpdate(info);
    } on Object catch (_) {}
    if (_disposed) return;
    _updateApplying = false;
    _updateApplied = path != null;
    _updateFailed = path == null;
    _safeNotify();
  }

  /// Opens Settings with the App updates section in view, reusing the
  /// startup check instead of asking the user to scan again.
  void openAppUpdates() {
    _focusAppUpdates = true;
    go(Screen.settings);
  }

  /// Clears the Settings focus request once the screen scrolled to it.
  void clearAppUpdatesFocus() {
    if (!_focusAppUpdates) return;
    _focusAppUpdates = false;
    _safeNotify();
  }

  /// Dismisses the update-available banner for the rest of this session.
  void dismissUpdateBanner() {
    if (_dismissedUpdateBanner) return;
    _dismissedUpdateBanner = true;
    _safeNotify();
  }

  /// Dismisses the expired-session banner for the rest of this session.
  void dismissSessionBanner() {
    if (_dismissedSessionBanner) return;
    _dismissedSessionBanner = true;
    _safeNotify();
  }

  /// Tears down the state once, whether the owning provider or a direct
  /// caller (a test) disposes it. Idempotent, because both paths may run.
  void dispose() => _disposeInternal();

  void _disposeInternal() {
    if (_disposed) return;
    _disposed = true;
    // Never lose a queued cache update on a normal teardown.
    _flushCacheSaves();
    _paletteHoldTimer?.cancel();
    _paletteHoldTimer = null;
    unawaited(_playerSub?.cancel());
    displayScheme.dispose();
    _rating.dispose();
    _searchState.dispose();
  }

  /// Navigates forward, pushing [screen] on top of the current page.
  void go(Screen screen, {BrowseItem? detail}) {
    final from = _nav.screen;
    if (!_nav.go(screen, detail: detail)) return;
    // A section left behind starts fresh: moving on to another tab must not
    // bring the last query and its results back. A detail page opened from
    // the results keeps them — that is the same search, one page deeper.
    if (from == Screen.search &&
        screen != Screen.search &&
        screen != Screen.detail) {
      _resetSearch();
    }
    _safeNotify();
  }

  /// Returns to the page below, if any. The popped page's route animates
  /// out of the way; the page revealed under it is the target's.
  void goBack() {
    final from = _nav.screen;
    if (!_nav.goBack()) return;
    // Leaving the search page drops what was searched for; the next visit
    // starts on the field.
    if (from == Screen.search) _resetSearch();
    _safeNotify();
  }

  /// Drops the page the `Navigator` popped for us, after a system back
  /// gesture or the platform's back button. A page the app popped itself
  /// is already gone from the stack, so this is a no-op for it.
  void navPopped(int id) {
    final wasSearch = _nav.pages.any(
      (entry) => entry.id == id && entry.screen == Screen.search,
    );
    if (!_nav.popped(id)) return;
    if (wasSearch) _resetSearch();
    _safeNotify();
  }

  /// Enters the offline interface: the downloaded songs only, no network.
  void goOffline() {
    if (_offline) return;
    _offline = true;
    _safeNotify();
  }

  /// Leaves the offline interface and asks for everything the offline start
  /// could not reach: the profile read behind the greeting, the library and
  /// the home feed.
  ///
  /// Retrying the feed alone left the rest of the app behind: the profile
  /// call had answered nothing, so the greeting kept the placeholder name,
  /// and the library had never been read, so its lists stayed empty. A
  /// failure that shows the network is still gone puts the app straight
  /// back into offline (see the home load).
  void goOnline() {
    if (!_offline) return;
    _offline = false;
    _safeNotify();
    unawaited(_reloadAfterOffline());
  }

  /// Starts the online feeds once: the library and the home page.
  ///
  /// The first run holds them back while the setup covers the window, so
  /// nothing is fetched anonymously and thrown away the moment the user
  /// signs in there; the setup's end starts them against whatever session
  /// it left. A sign-in starts them itself (see [login]), and a setup run
  /// again from Settings finds them already started.
  void startFeeds() {
    if (_feedsStarted || needsOnboarding) return;
    _feedsStarted = true;
    unawaited(loadLibrary());
    unawaited(loadHome());
  }

  /// Opens an artist page, resolving unlinked credits first.
  Future<void> openArtist(ArtistRef artist, [Track? track]) async {
    final id = artist.browseId;
    if (id != null && id.startsWith('UC')) {
      go(
        Screen.detail,
        detail: BrowseItem(
          title: artist.name,
          subtitle: 'Artist',
          browseId: id,
          thumbnails: track?.thumbnails ?? const [],
        ),
      );

      return;
    }
    if (track != null) {
      try {
        final enriched = await _tube.enrichTrack(track);
        final linked = [
          for (final a in enriched.artists)
            if (a.browseId case final browseId? when browseId.startsWith('UC'))
              (artist: a, browseId: browseId),
        ];
        if (linked.isNotEmpty) {
          final match = linked.firstWhere(
            (l) => sameNavigationName(l.artist.name, artist.name),
            orElse: () => linked.first,
          );
          go(
            Screen.detail,
            detail: BrowseItem(
              title: match.artist.name,
              subtitle: 'Artist',
              browseId: match.browseId,
              thumbnails: enriched.thumbnails,
            ),
          );

          return;
        }
        final artistId = enriched.artistId;
        if (artistId != null && artistId.startsWith('UC')) {
          go(
            Screen.detail,
            detail: BrowseItem(
              title: enriched.artistNames(),
              subtitle: 'Artist',
              browseId: artistId,
              thumbnails: enriched.thumbnails,
            ),
          );

          return;
        }
      } on Object catch (_) {}
    }
    searchAndGo(artist.name);
  }

  /// Opens an album page, resolving unlinked refs first.
  Future<void> openAlbum(Track track, AlbumRef album) async {
    final id = album.browseId;
    if (id != null && id.startsWith('MPRE')) {
      go(
        Screen.detail,
        detail: BrowseItem(
          title: album.name,
          subtitle: 'Album',
          browseId: id,
          thumbnails: track.thumbnails,
        ),
      );

      return;
    }
    try {
      final enriched = await _tube.enrichTrack(track);
      final ref = enriched.album;
      final browseId = ref?.browseId;
      if (ref != null && browseId != null && browseId.startsWith('MPRE')) {
        go(
          Screen.detail,
          detail: BrowseItem(
            title: ref.name,
            subtitle: 'Album',
            browseId: browseId,
            thumbnails: enriched.thumbnails,
          ),
        );

        return;
      }
    } on Object catch (_) {}
    searchAndGo('${track.artistNames()} ${album.name}');
  }

  /// Opens a browsable card: a playlist on its own page, everything else on
  /// its detail page.
  void openBrowsable(BrowseItem item) {
    if (item.isPlaylist) {
      openPlaylistById(item.browseId, item: item);
    } else {
      go(Screen.detail, detail: item);
    }
  }

  /// Plays an album or playlist straight from its card.
  ///
  /// Returns false when the list cannot be loaded or has no tracks, so
  /// the caller can say so instead of silently doing nothing.
  Future<bool> playBrowsable(BrowseItem item) async {
    final tracks = await _loadBrowsableTracks(item);
    if (tracks == null || tracks.isEmpty) return false;
    playSongs(tracks, 0, sourceName: item.title);

    return true;
  }

  /// Shuffles an album or playlist straight from its card. Same loading
  /// and empty checks as [playBrowsable]; returns false when the list
  /// cannot be loaded or has no tracks.
  Future<bool> playBrowsableShuffled(BrowseItem item) async {
    final tracks = await _loadBrowsableTracks(item);
    if (tracks == null || tracks.isEmpty) return false;
    playShuffled(tracks, sourceName: item.title);

    return true;
  }

  /// Queues a whole album or playlist behind what is playing, loading it
  /// from the card the press came from.
  ///
  /// Returns null when the list cannot be loaded or carries no tracks, so
  /// the menu that asked can say so; otherwise the same `(added, started)`
  /// pair [enqueueTracks] answers with.
  Future<({int added, bool started})?> enqueueBrowsable(
    BrowseItem item,
  ) async {
    final tracks = await _loadBrowsableTracks(item);
    if (tracks == null || tracks.isEmpty) return null;

    return enqueueTracks(tracks, sourceName: item.title);
  }

  /// Loads the album detail for a card, so a context menu can show album
  /// info without navigating to the album page first. Null when the load
  /// fails (or the item isn't an album).
  ///
  /// The result is remembered: reopening the same album's info is
  /// instant instead of re-fetching the page every time.
  Future<AlbumDetail?> albumDetailFor(BrowseItem item) async {
    final id = item.browseId.trim();
    if (!id.startsWith('MPRE')) return null;
    final cached = _albumInfoCache[id];
    if (cached != null) return cached;
    try {
      final album = await _tube.album(id);
      if (album != null) {
        // Bounded like the other caches: one entry per album ever opened
        // is a slow leak in a long session.
        if (_albumInfoCache.length >= _albumInfoCap &&
            !_albumInfoCache.containsKey(id)) {
          _albumInfoCache.remove(_albumInfoCache.keys.first);
        }
        _albumInfoCache[id] = album;
      }

      return album;
    } on Object catch (_) {
      return null;
    }
  }

  /// The YouTube Music link for a browsable card.
  String browsableLink(BrowseItem item) {
    final id = item.browseId.trim();
    if (id.startsWith('UC')) {
      return 'https://music.youtube.com/channel/$id';
    }
    if (item.isPlaylist) {
      return 'https://music.youtube.com/playlist?list=$id';
    }

    return 'https://music.youtube.com/browse/$id';
  }

  /// Whether a load-more fetch for [title] is in flight, so the row's load
  // more button shows a spinner instead of being tapped again.
  bool isLoadingMoreShelf(String title) => _loadingMoreShelves.contains(title);

  /// Home shelves with user-overlapping rows first (history, liked
  /// songs, followed artists, personalized mixes outrank generic
  /// editorial rows). Memoized on identities: track enrichment
  /// replaces shelf objects with the same ids every few seconds
  /// after load, which must not re-rank rows out from under the
  /// user. Recomputes only when the shelf contents or the profile
  /// id sets change. Empty profile (signed out) keeps feed order.
  List<Shelf> rankedHomeShelves(List<Shelf> shelves) {
    // Same inputs, same ranking: the signature below is a string built from
    // every item on every shelf, and the home page rebuilds for reasons that
    // leave the feed alone (a track change, a tick, a rating elsewhere).
    final sameInputs =
        identical(shelves, _rankedShelvesInput) &&
        identical(_activity, _rankedActivity) &&
        identical(_liked, _rankedLiked) &&
        identical(_recentArtists, _rankedRecentArtists) &&
        identical(_artists, _rankedArtists);
    if (sameInputs) return _rankedShelvesCache ?? const [];
    _rankedShelvesInput = shelves;
    _rankedActivity = _activity;
    _rankedLiked = _liked;
    _rankedRecentArtists = _recentArtists;
    _rankedArtists = _artists;
    final trackIds = <String>{
      for (final t in _activity) t.videoId,
      for (final t in _liked) t.videoId,
    };
    final artistKeys = shelfArtistKeys(
      artists: [..._recentArtists, ..._artists],
      tracks: [..._activity, ..._liked],
    );
    String itemId(ShelfItem item) => item is SongItem
        ? 's:${item.track.videoId}'
        : 'b:${(item as BrowseItem).browseId}';
    final shelfSig = shelves
        .map((s) => '${s.title}|${s.items.map(itemId).join(',')}')
        .join('\n');
    final profileSig =
        '${(trackIds.toList()..sort()).join(',')}\n'
        '${(artistKeys.toList()..sort()).join(',')}';
    final key = '$shelfSig\n$profileSig';
    if (key != _rankedShelvesKey) {
      _rankedShelvesKey = key;
      _rankedShelvesCache = rankShelvesByProfile(
        shelves,
        trackIds: trackIds,
        artistKeys: artistKeys,
      );
    }

    return _rankedShelvesCache ?? const [];
  }

  /// The quick-picks pool, ranked once per set of inputs.
  ///
  /// [rankPickSongs] walks activity, liked songs and history and sorts three
  /// tiers — work proportional to the library, not to the grid — and the
  /// home page rebuilds far more often than those lists change. The caller
  /// passes them (rather than reading the getters here) so its own selects
  /// keep it rebuilding when they do change.
  List<ShelfItem> quickPickSongs({
    required List<Track> activity,
    required List<Track> liked,
    required List<Track> history,
    required Map<String, int> counts,
  }) {
    final same =
        identical(activity, _pickActivity) &&
        identical(liked, _pickLiked) &&
        identical(history, _pickHistory) &&
        identical(counts, _pickCounts) &&
        quickPicksNonce == _pickNonce;
    if (same) return _quickPickPool;
    _pickActivity = activity;
    _pickLiked = liked;
    _pickHistory = history;
    _pickCounts = counts;
    _pickNonce = quickPicksNonce;

    return _quickPickPool = rankPickSongs(
      activity: activity,
      liked: liked,
      history: history,
      counts: counts,
      nonce: quickPicksNonce,
    );
  }

  /// Whether [item] is a mix (a `VLRD…` playlist page or a mix seed
  /// card) that the "Albums made for you" section already shows. Leftover
  /// shelves must not re-render these, or the same mix appears twice —
  /// once under its feed shelf and once under "Albums made for you".
  static bool isMixItem(ShelfItem item) {
    if (item is BrowseItem) return item.browseId.startsWith('VLRD');
    if (item is SongItem) return isMixSeed(item.track);

    return false;
  }

  /// True when [track] is a personalized mix seed card rather than a
  /// plain song: its radio list (not the single video) is the mix.
  /// Song radios (`RDAMVM…`, carried by every song card) are excluded.
  static bool isMixSeed(Track track) {
    final pid = track.playlistId ?? '';

    return pid.startsWith('RDEM') || pid.startsWith('RDCLAK');
  }

  /// True when [item] is the "Liked Music" auto-playlist the feed
  /// offers as a suggested playlist.
  ///
  /// The home lists the liked songs in its own column, so the card
  /// would only repeat it. Matched on the browse id, not the title:
  /// the feed names the playlist differently per locale.
  static bool isLikedPlaylistCard(ShelfItem item) =>
      item is BrowseItem && item.browseId == 'VLLM';

  /// The feed's shelves without the "Liked Music" card.
  static List<Shelf> withoutLikedPlaylistCard(List<Shelf> shelves) => [
    for (final shelf in shelves)
      Shelf(
        shelf.title,
        shelf.items.where((item) => !isLikedPlaylistCard(item)).toList(),
        continuation: shelf.continuation,
      ),
  ];

  /// Loads the next page of [shelf] (its continuation token) and appends
  /// the new items to it, replacing the shelf in the home feed's
  /// `shelves`. Only one
  // load per shelf at a time; a shelf without a continuation is a no-op.
  Future<void> loadMoreShelf(Shelf shelf) async {
    final continuation = shelf.continuation;
    if (continuation == null || continuation.isEmpty) return;
    if (_loadingMoreShelves.contains(shelf.title)) return;
    _loadingMoreShelves.add(shelf.title);
    // Notify for the spinner: without this the flag is read (as a
    // plain method call in build) only on unrelated notifications, so
    // the in-flight indicator never shows while the fetch runs.
    _safeNotify();
    try {
      final more = await tube.loadMoreShelf(continuation);
      if (more.items.isEmpty) return;
      // The row must still be the one that asked: a pull-to-refresh while
      // this page was in flight replaced it, and appending to the old row
      // would drop the fresh one's items. The token is what identifies
      // that page, and it changes with every page fetched.
      bool isSameRow(Shelf s) =>
          s.title == shelf.title && s.continuation == shelf.continuation;
      // The row can come from either feed: Explore's pinned rails
      // ("New releases", "Trending") live in `explore`, and a page
      // fetched for them used to be dropped on the floor.
      final inShelves = home.shelves.any(isSameRow);
      final inExplore = home.explore.any(isSameRow);
      if (!inShelves && !inExplore) return;
      final updated = Shelf(
        shelf.title,
        [
          ...shelf.items,
          // The feed's suggested "Liked Music" card never shows.
          ...more.items.where((item) => !isLikedPlaylistCard(item)),
        ],
        continuation: more.continuation,
      );
      home = home.copyWith(
        shelves: inShelves
            ? [
                for (final s in home.shelves)
                  if (isSameRow(s)) updated else s,
              ]
            : null,
        explore: inExplore
            ? [
                for (final s in home.explore)
                  if (isSameRow(s)) updated else s,
              ]
            : null,
      );
      _safeNotify();
    } on Object catch (error) {
      // A load more that fails leaves the button up with nothing to show:
      // say so instead of swallowing it.
      showTransient("Couldn't load more: ${friendlyError(error)}");
    } finally {
      _loadingMoreShelves.remove(shelf.title);
      _safeNotify();
    }
  }

  /// Collects deduplicated mixes from [shelves] in feed order.
  static List<HomeMix> mixesOfShelves(List<Shelf> shelves) {
    final seen = <String>{};
    final out = <HomeMix>[];
    void add(HomeMix mix, String key) {
      if (seen.add(key)) out.add(mix);
    }

    for (final shelf in shelves) {
      for (final item in shelf.items) {
        if (item is BrowseItem) {
          if (!item.browseId.startsWith('VLRD')) continue;
          add(
            HomeMix(
              title: item.title,
              subtitle: item.subtitle,
              thumbnails: item.thumbnails,
              browseId: item.browseId,
            ),
            item.browseId,
          );
        } else if (item is SongItem) {
          final seed = item.track;
          final pid = seed.playlistId ?? '';
          if (!isMixSeed(seed)) continue;
          final artists = seed.artistNames().trim();
          add(
            HomeMix(
              title: seed.title,
              subtitle: artists.isEmpty ? 'Mix' : artists,
              thumbnails: seed.thumbnails,
              browseId: 'VL$pid',
              seed: seed,
            ),
            'VL$pid',
          );
        }
      }
    }

    return out;
  }

  /// Plays a home mix: seed cards resolve through their radio list,
  /// playlist pages open as a playlist.
  Future<void> playMix(HomeMix mix) async {
    if (mix.seed case final seed?) {
      await playMixSeed(seed, sourceName: mix.title);

      return;
    }
    final browseId = mix.browseId;
    if (browseId == null || browseId.isEmpty) return;
    PlaylistDetail? pl;
    try {
      pl = await _tube.playlist(browseId);
    } on Object catch (_) {
      return;
    }
    final tracks = pl?.tracks.where((t) => t.videoId.isNotEmpty).toList() ?? [];
    if (tracks.isEmpty) return;
    playSongs(tracks, 0, sourceName: mix.title);
  }

  /// Plays a personalized mix seed card: the seed first, then its
  /// radio mix behind it (same shape as single-track playback).
  Future<void> playMixSeed(Track seed, {String? sourceName}) async {
    final pid = seed.playlistId;
    if (pid == null || pid.isEmpty) return;
    List<Track> mix;
    try {
      mix = await _tube.upNext(seed.videoId, playlistId: pid);
    } on Object catch (_) {
      return;
    }
    final upcoming = mix.where((t) => t.videoId != seed.videoId).toList();
    playSongs([seed, ...upcoming], 0, sourceName: sourceName ?? 'Your mix');
  }

  /// Reloads the home shelves feed from InnerTube.
  ///
  /// Generation-fenced with an overall timeout: concurrent reloads
  /// can't clobber each other, and even a hung transport lands in
  /// the error state (with Retry) instead of a forever spinner.
  Future<void> loadHome() async {
    final gen = ++_homeGen;
    home = home.copyWith(
      loading: true,
      shelvesLoading: true,
      exploreLoading: true,
      chartsLoading: true,
      error: null,
    );
    _safeNotify();

    // The three feeds are independent, so each publishes the sections it
    // owns the moment it answers: the personalized rows and moods paint
    // while Explore and Charts are still in flight, instead of the whole
    // screen waiting for the slowest of the three. Explore and Charts are
    // supplementary, so a failure there still lets the rest through.
    Future<void> shelves() async {
      try {
        final feed = await _tube.home().timeout(const Duration(seconds: 60));
        if (gen != _homeGen) return;
        home = home.copyWith(
          shelves: _stampShelves(withoutLikedPlaylistCard(feed.shelves)),
          moods: feed.moods,
          shelvesLoading: false,
        );
        _safeNotify();
        unawaited(_healShelfArtists(gen));
      } on Object catch (e) {
        if (gen != _homeGen) return;
        if (isNetworkError(e)) goOffline();
        home = home.copyWith(
          shelvesLoading: false,
          error: e is TimeoutException
              ? 'Home timed out — check connection.'
              : friendlyError(e),
        );
        _safeNotify();
      }
    }

    Future<void> explore() async {
      try {
        final shelves = await _tube.explore().timeout(
          const Duration(seconds: 60),
        );
        if (gen != _homeGen) return;
        home = home.copyWith(
          explore: _stampShelves(withoutLikedPlaylistCard(shelves)),
          exploreLoading: false,
        );
      } on Object catch (_) {
        if (gen != _homeGen) return;
        home = home.copyWith(exploreLoading: false);
      }
      _safeNotify();
    }

    Future<void> charts() async {
      try {
        final charts = await _tube.charts().timeout(
          const Duration(seconds: 60),
        );
        if (gen != _homeGen) return;
        home = home.copyWith(
          country: charts.country,
          globalTrending: charts.tracks
              .take(_globalTrendingMax)
              .toList(growable: false),
          chartsLoading: false,
        );
      } on Object catch (_) {
        if (gen != _homeGen) return;
        home = home.copyWith(chartsLoading: false);
      }
      _safeNotify();
    }

    try {
      await Future.wait([shelves(), explore(), charts()]);
    } finally {
      // Stale loads leave the newer state alone; only the current one
      // closes the spinner.
      if (gen == _homeGen) {
        home = home.copyWith(loading: false);
        _safeNotify();
      }
    }
  }

  /// Reads the persisted search history into memory.
  void loadSearchHistory() => _searchState.loadSearchHistory();

  /// Clears the in-memory and the persisted search history.
  void clearSearchHistory() => _searchState.clearSearchHistory();

  /// Deletes the persisted search history file.
  Future<void> deletePersistedSearchHistory() =>
      _searchState.deletePersistedSearchHistory();

  /// Drops one query from the in-memory and the persisted history.
  void removeSearchHistory(String query) =>
      _searchState.removeSearchHistory(query);

  /// Runs a search and enriches the song rows, cancelling older queries.
  /// [filter] is a server-side category key (see `searchFilterParams`).
  Future<void> searchFor(String query, {String? filter}) =>
      _searchState.searchFor(query, filter: filter);

  /// Fetches autocomplete suggestions for [query].
  Future<void> fetchSearchSuggestions(String query) =>
      _searchState.fetchSuggestions(query);

  /// Clears the live suggestions.
  void clearSearchSuggestions() => _searchState.clearSuggestions();

  /// Clears the current search results and query.
  void clearSearch() => _searchState.clearSearch();

  /// Runs [searchFor] and navigates to the Search screen.
  void searchAndGo(String query) {
    unawaited(searchFor(query));
    go(Screen.search);
  }

  /// Plays [songs] starting at [index]. A lone track plays as its own
  /// radio station instead of a one-song queue (see [playSingle]).
  void playSongs(List<Track> songs, int index, {String? sourceName}) {
    if (songs.length == 1) {
      _setPlaybackSource(sourceName);
      unawaited(playSingle(songs.first, sourceName: sourceName));

      return;
    }
    _setPlaybackSource(sourceName);
    _player.playTracks(songs, index, sourceName);
  }

  /// Queues [songs] behind everything already playing rather than
  /// replacing the queue. With nothing playing at all this starts them
  /// instead: appending to a stopped player would leave the press with
  /// nothing to show for itself. Returns how many songs went in and
  /// whether playback began, so the caller can report it.
  ({int added, bool started}) enqueueTracks(
    List<Track> songs, {
    String? sourceName,
  }) {
    if (songs.isEmpty) return (added: 0, started: false);
    final current = _player.state;
    if (current.queue.isEmpty && current.current == null) {
      playSongs(songs, 0, sourceName: sourceName);

      return (added: songs.length, started: true);
    }

    return (added: _player.enqueueTracks(songs), started: false);
  }

  /// Plays [track] immediately, then appends its radio mix behind it.
  ///
  /// Used for single taps (search results, single-track releases):
  /// playback starts at once from the track alone, and the watch-next
  /// mix lands via [PlayerController.appendRadio] without restarting
  /// the track. Stale fetches (user moved on meanwhile) are dropped.
  Future<void> playSingle(Track track, {String? sourceName}) async {
    if (_playbackSourceName == 'Your queue') {
      _setPlaybackSource();
    }
    _player.playTracks([track], 0, sourceName);
    List<Track> upcoming;
    try {
      upcoming = await _tube.upNext(
        track.videoId,
        playlistId: _radioPlaylistId(track),
      );
    } on Object catch (_) {
      return;
    }
    if (_player.state.current?.videoId != track.videoId) return;
    upcoming = _withoutSeed(upcoming, track);
    _player.appendRadio(upcoming);
  }

  /// Plays the song [videoId] names and opens Now Playing, for a link the
  /// app was launched with.
  ///
  /// The watch-next response carries the seed and the queue behind it, so
  /// the track is resolved in one request; a link that cannot be resolved
  /// (wrong id, signed out, offline) leaves the current playback alone and
  /// says so.
  Future<void> playVideoId(String videoId) async {
    final tracks = await _tube.upNext(videoId);
    Track? seed;
    for (final track in tracks) {
      if (track.videoId == videoId) {
        seed = track;
        break;
      }
    }
    if (seed == null) {
      showTransient('Could not open that link.');

      return;
    }
    await playSingle(seed, sourceName: 'YouTube link');
    openNow();
  }

  /// Plays [songs] in shuffled order.
  void playShuffled(List<Track> songs, {String? sourceName}) {
    if (songs.isEmpty) return;
    final shuffled = List<Track>.of(songs)..shuffle(Random());
    _setPlaybackSource(sourceName);
    _player.playTracks(shuffled, 0, sourceName);
  }

  /// Plays an artist's full top-songs playlist from the tapped song onward.
  Future<void> playArtistTopSong(ArtistDetail artist, int index) async {
    final preview = artist.topSongs;
    if (index < 0 || index >= preview.length) return;
    final tapped = preview[index];
    // Start playback from the preview immediately so the tap is responsive;
    // the full playlist (when available) lands in the background and swaps
    // the queue in without restarting the song.
    playSongs(preview, index, sourceName: artist.name);
    final full = await _fullArtistSongs(artist);
    if (full == null) return;
    if (_player.state.current?.videoId != tapped.videoId) return;
    _player.replaceQueue(full);
  }

  /// Plays an artist's full top-songs playlist, optionally shuffled.
  Future<void> playArtistSongs(ArtistDetail artist, bool shuffled) async {
    final full = await _fullArtistSongs(artist);
    final tracks = full ?? artist.topSongs;
    if (tracks.isEmpty) return;
    if (shuffled) {
      playShuffled(tracks, sourceName: artist.name);
    } else {
      playSongs(tracks, 0, sourceName: artist.name);
    }
  }

  /// Starts a song radio station from [track] plus its watch-next mix.
  ///
  /// When [track] is already playing, the mix takes over Up next
  /// (everything behind the current position is replaced) while the
  /// song keeps playing from its live position instead of restarting.
  /// A different seed starts a fresh station from its first beat.
  ///
  /// Returns how many station tracks were queued (excluding the seed)
  /// and whether the mix loaded at all, so callers can tell a loaded
  /// station from a failed fetch instead of leaving a silent no-op.
  Future<({int queued, bool loaded})> startRadio(Track track) async {
    _setPlaybackSource(
      track.artistNames().isEmpty
          ? 'Song Radio'
          : '${track.artistNames()} Radio',
    );
    if (_player.state.current?.videoId == track.videoId) {
      List<Track> upcoming;
      try {
        upcoming = await _tube.upNext(
          track.videoId,
          playlistId: _radioPlaylistId(track),
        );
      } on Object catch (_) {
        return (queued: 0, loaded: false);
      }
      if (_player.state.current?.videoId != track.videoId) {
        return (queued: 0, loaded: false);
      }
      final fresh = _player.replaceUpcoming(_withoutSeed(upcoming, track));

      return (queued: fresh, loaded: true);
    }
    List<Track> upcoming;
    var loaded = true;
    try {
      upcoming = await _tube.upNext(
        track.videoId,
        playlistId: _radioPlaylistId(track),
      );
    } on Object catch (_) {
      upcoming = [];
      loaded = false;
    }
    upcoming = _withoutSeed(upcoming, track);
    final seen = {track.videoId};
    upcoming = upcoming.where((t) => seen.add(t.videoId)).toList();
    _player.playTracks(
      [track, ...upcoming],
      0,
      '${track.artistNames().isEmpty ? track.title : track.artistNames()} Radio',
    );

    return (queued: upcoming.length, loaded: loaded);
  }

  /// Starts an artist radio station from their first top song.
  /// Returns how many station tracks were queued (see [startRadio]).
  Future<({int queued, bool loaded})> startArtistRadio(
    ArtistDetail artist,
  ) async {
    if (artist.topSongs.isEmpty) return (queued: 0, loaded: false);

    return startRadio(artist.topSongs.first);
  }

  /// Starts an artist "Mix" station from the first top song, reporting
  /// whether the mix loaded and whether the user moved on (seed changed)
  /// mid-fetch so the caller can skip the failure snackbar silently.
  Future<({bool loaded, bool movedOn})> startArtistMix(
    ArtistDetail artist,
  ) async {
    if (artist.topSongs.isEmpty) return (loaded: false, movedOn: false);
    final seed = artist.topSongs.first;
    final res = await startArtistRadio(artist);
    final movedOn = _player.state.current?.videoId != seed.videoId;

    return (loaded: res.loaded, movedOn: movedOn);
  }

  /// Puts the first-run setup back, so it can be walked through again.
  void restartOnboarding() {
    _onboardingRequested = true;
    _safeNotify();
  }

  /// Marks the first-run setup as done, for good.
  /// Ends the first-run setup: the flag is written, and the feeds it was
  /// holding back start against whatever session it left (see [startFeeds]).
  void completeOnboarding() {
    _onboardingRequested = false;
    config.setBool('onboarding.done', true);
    _safeNotify();
    startFeeds();
  }

  /// Writes any queued cache updates out now: quitting runs `exit()`
  /// before a flush would otherwise happen.
  /// Loads locally persisted recents, track enrichment, play counts and artist
  /// avatars from SQLite once, merging non-destructively with any live state
  /// recorded before the read completed.
  Future<void> loadLocalCaches() => _localCachesLoad ??= _loadLocalCaches();

  /// Flushes any queued SQLite cache writes and waits for them to commit.
  Future<void> flushCaches() {
    _flushCacheSaves();

    return _dbWrites;
  }

  /// Heals thin liked/activity credits chunk by chunk, painting each
  /// chunk as it lands instead of parking the lists behind the whole
  /// fetch. Merges panel fields (never ratings), remembers what it
  /// learned, and refreshes the open liked view in passing. Aborts
  /// when the library reloads underneath it.
  Future<void> refreshTrackMeta() async {
    final beforeIds = _liked.map((t) => t.videoId).join(',');
    final targets = <Track>[];
    final seen = <String>{};
    for (final t in [..._liked, ..._activity]) {
      if (t.videoId.isNotEmpty && seen.add(t.videoId) && _metaSparse(t)) {
        targets.add(t);
      }
    }
    if (targets.isEmpty) return;
    const chunk = 12;
    for (var i = 0; i < targets.length; i += chunk) {
      if (_liked.map((t) => t.videoId).join(',') != beforeIds) return;
      final end = (i + chunk < targets.length) ? i + chunk : targets.length;
      List<Track> enriched;
      try {
        enriched = await _tube.enrichTracks(
          targets.sublist(i, end),
          concurrency: _trackEnrichConcurrency,
        );
      } on Object catch (_) {
        continue;
      }
      final byId = {for (final t in enriched) t.videoId: t};
      var rowsChanged = false;
      var cacheChanged = false;
      Track merge(Track t) {
        final e = byId[t.videoId];
        if (e == null) return t;
        // The enriched track carries the same thin-credit fill as the
        // cache: fuller artists, album over none, explicit OR-ed in.
        // Its title/thumbnails/duration are deliberately ignored — this
        // pass only heals the fields the cache stores.
        final out = mergeTrack(
          t,
          e,
          const TrackMerge(
            artists: ArtistMerge.thin,
            album: AlbumMerge.fillMissing,
            title: TitleMerge.keepCurrent,
            thumbnails: ThumbnailMerge.keep,
            duration: false,
          ),
        );
        if (out != t) {
          rowsChanged = true;
          // Refresh recency (reinsert at the end) so trimming drops
          // the least-recently-verified entries first.
          final entry = (
            artists: List.of(out.artists),
            album: out.album,
            explicit: out.explicit,
          );
          _trackMeta.remove(t.videoId);
          _trackMeta[t.videoId] = entry;
          _dirtyTrackMeta[t.videoId] = entry;
          cacheChanged = true;
        }

        return out;
      }

      _setLiked(_liked.map(merge).toList());
      _activity = _stampKnownRatings(_activity.map(merge).toList());
      if (!rowsChanged) continue;
      _refreshRecentArtists();
      _updateLikedPlaylistEntry();
      if (cacheChanged) _saveTrackMeta();
      _safeNotify();
    }
  }

  /// Merges the account's watch history counts into the play-count map the
  /// quick picks rank by. Best effort: a failed read leaves the map alone.
  Future<void> importHistoryCounts() async {
    ({Map<String, int> counts, List<Track> tracks})? snap;
    try {
      snap = await _tube.historySnapshot();
    } on Object catch (_) {
      return;
    }
    if (snap == null || snap.counts.isEmpty) return;
    final merged = Map<String, int>.of(_playCounts);
    var changed = false;
    snap.counts.forEach((id, n) {
      if (id.isEmpty || n <= 0) return;
      if (n > (merged[id] ?? 0)) {
        merged[id] = n;
        _dirtyPlayCounts[id] = n;
        changed = true;
      }
    });
    final byId = <String, Track>{};
    for (final t in snap.tracks) {
      if (t.videoId.isNotEmpty) byId.putIfAbsent(t.videoId, () => t);
    }
    final top = byId.values.toList()
      ..sort(
        (a, b) => (merged[b.videoId] ?? 0).compareTo(merged[a.videoId] ?? 0),
      );
    _historyTracks = top.take(_historyTrackCap).toList();
    if (changed) {
      _playCounts = merged;
      _savePlayCounts();
    }
    _safeNotify();
  }

  /// True when [item] (by video/browse id) is in the pinned list.
  bool isPinned(ShelfItem item) => _pins.contains(item);

  /// Pins or unpins a quick-pick tile.
  void togglePin(ShelfItem item) {
    _pins.toggle(item);
    _safeNotify();
  }

  /// Loads fresh song suggestions from recent/liked seeds via mix stations.
  /// Falls back to InnerTube home shelves when history is missing.
  Future<void> loadDiscover() async {
    final gen = ++_discoverGen;
    // Only a signed-in user gets the rail, so only they hold its slot.
    _discoverLoading = _account != null;
    _safeNotify();
    try {
      await _buildDiscover(gen);
    } finally {
      if (gen == _discoverGen) {
        _discoverLoading = false;
        _safeNotify();
      }
    }
  }

  /// Loads playlists, activity, subscriptions and liked songs concurrently,
  /// publishing each as it answers: the library paints in pieces instead of
  /// waiting for the slowest request.
  ///
  /// A failed slot keeps its last-known-good rows: only a successful fetch
  /// (even an empty one) replaces a list, so a transient blip can never
  /// wipe the library — liked songs included.
  Future<void> loadLibrary() async {
    await loadLocalCaches();
    final api = _api;
    final gen = ++_libraryGen;
    _libraryLoading = true;
    _quickPicksLoading = true;
    // Discover is built from this library, so its slot is held open from
    // the start: reserving it once the rail begins would insert a row
    // above sections the user is already reading.
    _discoverLoading = true;
    // The liked playlist's own cover does not depend on the liked songs,
    // so it is fetched now: by the time the card paints, its art is the
    // one it keeps.
    if (_likedCover == null) unawaited(_loadLikedCover());
    _safeNotify();
    // The grid reads liked songs and activity only, so it stops shimmering
    // when those two land, whatever playlists and artists are doing.
    var gridPending = 2;
    void gridSlotLanded() {
      if (--gridPending > 0) return;
      // A superseded load must not finish the newer one's grid or seed
      // Discover from its stale rows.
      if (gen != _libraryGen) return;
      _quickPicksLoading = false;
      _safeNotify();
      // Discover seeds from the liked songs and the activity that just
      // landed, so it no longer waits for the playlists and the artists.
      unawaited(loadDiscover());
    }

    Future<void> playlists() async {
      try {
        final rows = await api.playlists();
        if (gen != _libraryGen) return;
        // Null is a failed read: the rows on screen stay.
        if (rows != null) {
          _playlists = rows;
          // The liked entry is derived, not served: re-add it so whichever
          // slot answers second cannot drop it.
          _updateLikedPlaylistEntry();
          // Covers pop in per chunk without parking the library behind the
          // slowest artwork fetch.
          unawaited(_enrichPlaylistArtwork());
        }
      } on Object catch (_) {}
      _safeNotify();
    }

    Future<void> activity() async {
      try {
        final rows = await api.recentActivity();
        if (rows != null && gen == _libraryGen) {
          final stamped = _stampKnownRatings(_stampTrackMeta(rows));
          _activity = mergeLocalRecents(stamped, _localRecents);
          _refreshRecentArtists();
        }
      } on Object catch (_) {}
      // A read that answered nothing frees this slot all the same: the grid
      // waits on two of them, and Discover is built from what landed here.
      gridSlotLanded();
      _safeNotify();
    }

    Future<void> artists() async {
      try {
        final rows = await api.subscriptions();
        if (rows == null || gen != _libraryGen) return;
        _artists = rows.toList();
        // These are the channels the account follows: without seeding the
        // subscribed set from them, every artist page offered "Subscribe"
        // to an artist already followed, and tapping it could only ever
        // subscribe again — unfollowing took two taps. A failed read keeps
        // the set it had, rather than offering Subscribe to everyone.
        _subscribed
          ..clear()
          ..addAll(rows.map((a) => a.browseId));
        _refreshSubscribedSnapshot();
      } on Object catch (_) {}
      _safeNotify();
    }

    Future<void> liked() async {
      try {
        final fetched = await api.likedVideos(max: _likedHead);
        if (gen != _libraryGen) {
          gridSlotLanded();

          return;
        }
        // Null is a failed read, and an empty answer is also what a
        // throttled shelf renders: neither may wipe the list on screen.
        // The playlist's own count says whether the account really has
        // none.
        final lost =
            fetched == null ||
            (fetched.isEmpty && _liked.isNotEmpty && api.likedCount != 0);
        if (!lost) {
          _setLiked(_stampKnownRatings(_stampTrackMeta(fetched)));
          // The playlist's own count, which can exceed the rows the shelf
          // renders.
          _likedCount = api.likedCount;
        }
        _updateLikedPlaylistEntry();
      } on Object catch (_) {}
      gridSlotLanded();
      _safeNotify();
    }

    try {
      await Future.wait([playlists(), activity(), artists(), liked()]);
    } finally {
      // A superseded load must not clear the newer one's spinner.
      if (gen == _libraryGen) {
        _libraryLoading = false;
        _quickPicksLoading = false;
        _safeNotify();
      }
    }
    // Cached enrichment already painted above; the refresh heals
    // whatever the cache missed, chunk by chunk.
    unawaited(refreshTrackMeta());
    // Full liked list for library completeness, in the background.
    unawaited(() async {
      try {
        final full = await api.likedVideos();
        // Same fence as the four slots: this walk is the slowest call in
        // the method, so signing out while it pages through must not
        // republish the previous account's hearts and "Liked songs".
        if (gen != _libraryGen || full == null) return;
        if (full.length > _liked.length) {
          // The grid and the liked card read the head of this list, which
          // the first request already served: repaint only when it moved,
          // so a longer tail cannot rewrite rows already on screen.
          final head = _liked.take(_likedHead).map((t) => t.videoId).join();
          _setLiked(_stampKnownRatings(_stampTrackMeta(full)));
          _likedCount = api.likedCount;
          _updateLikedPlaylistEntry();
          if (_liked.take(_likedHead).map((t) => t.videoId).join() != head) {
            _safeNotify();
          }
          // The longer tail can carry fresh placeholder credits.
          unawaited(refreshTrackMeta());
        }
      } on Object catch (_) {}
    }());
  }

  /// Resolves distributor-placeholder credits ("Release") in [tracks]
  /// via InnerTube's watch-next panel, which names the real artist
  /// when the stored tags don't. Only placeholder tracks are
  /// fetched; everything else passes through untouched.
  Future<List<Track>> fixReleaseCredits(List<Track> tracks) async {
    // Placeholder credits and album-less rows alike resolve through
    // InnerTube's watch-next panel (which also carries the explicit
    // flag the library list never sends).
    final targets = tracks
        .where((t) => hasGenericReleaseArtist(t) || t.album == null)
        .toList();
    if (targets.isEmpty) return tracks;
    try {
      final fixed = await _tube.enrichTracks(targets);
      final byId = {for (final t in fixed) t.videoId: t};

      return _stampKnownRatings(
        tracks.map((t) => byId[t.videoId] ?? t).toList(),
      );
    } on Object catch (_) {
      return tracks;
    }
  }

  /// Opens a playlist as its own page, wherever it was tapped (a card, the
  /// library, a mix, a search result, an artist page).
  ///
  /// Albums and playlists share one detail route, so the page carries the
  /// same back button and its own ⋮ — nothing is hosted by the library tab.
  ///
  /// [browseId] may be a raw `PL…` id or a `VL…` browse id; [params]
  /// carries a browse filter (e.g. an artist's top-songs list) and
  /// [item] the title/artwork the caller already has while the page
  /// loads.
  void openPlaylistById(String browseId, {String? params, BrowseItem? item}) {
    final id = browseId.trim();
    if (id.isEmpty) return;
    go(
      Screen.detail,
      detail: BrowseItem(
        title: item?.title ?? 'Playlist',
        subtitle: item?.subtitle ?? '',
        browseId: id,
        browseParams: params ?? item?.browseParams,
        thumbnails: item?.thumbnails ?? const [],
      ),
    );
  }

  /// Creates a new playlist and refreshes the library.
  /// Returns the new playlist's id, or null on failure.
  Future<String?> createPlaylist(String title) async {
    final api = _api;
    final id = await api.createPlaylist(title);
    if (id != null && id.isNotEmpty) {
      // Show the new playlist immediately; the refresh reconciles the
      // rest (counts, artwork) in the background.
      _playlists = [
        AccountPlaylist(id: id, title: title, itemCount: 0),
        ..._playlists.where((p) => p.id != id),
      ];
      _safeNotify();
      await loadLibrary();
    }

    return id;
  }

  /// Renames a playlist and refreshes the library.
  Future<bool> renamePlaylist(String playlistId, String newTitle) async {
    final api = _api;
    final ok = await api.renamePlaylist(playlistId, newTitle);
    if (ok) await loadLibrary();

    return ok;
  }

  /// Deletes a playlist, closes it if open, and refreshes the library.
  Future<bool> deletePlaylist(String playlistId) async {
    final api = _api;
    final ok = await api.deletePlaylist(playlistId);
    if (ok) {
      await loadLibrary();
    }

    return ok;
  }

  /// Removes [track] from [playlistId], bumping the playlist revision so an
  /// open page refreshes.
  Future<bool> removeTrackFromPlaylist(String playlistId, Track track) async {
    final api = _api;
    final itemId = await api.playlistItemId(playlistId, track.videoId);
    if (itemId == null) return false;
    final ok = await api.removeFromPlaylist(playlistId, track.videoId, itemId);
    if (ok) {
      _playlistRevision++;
      _safeNotify();
    }

    return ok;
  }

  /// Opens one of the library's own lists as its own page.
  Future<void> openPlaylist(AccountPlaylist pl) async {
    openPlaylistById(
      pl.id,
      item: BrowseItem(
        title: pl.title,
        subtitle: pl.id == likedPlaylistId ? 'Automatic playlist' : 'Playlist',
        browseId: pl.id,
        thumbnails: [
          if (pl.art case final art?) Thumbnail(art),
        ],
      ),
    );
  }

  /// Opens the add-to-playlist dialog for [track].
  Future<void> openPlaylistDialog(Track track) async {
    _playlistDialogTrack = track;
    _playlistMembership = {};
    _playlistItemIds.clear();
    _playlistDialogError = null;
    _playlistDialogLoading = true;
    _safeNotify();
    final api = _api;
    try {
      final mine = _playlists.where((p) => p.id != '__liked').toList();
      var failed = 0;
      final results = await Future.wait(
        mine.map((pl) async {
          try {
            final itemId = await api.playlistItemId(pl.id, track.videoId);

            return MapEntry(pl.id, itemId);
          } on Object catch (_) {
            failed++;

            return MapEntry(pl.id, null);
          }
        }),
      );
      if (_playlistDialogTrack?.videoId != track.videoId) return;
      if (failed > 0) {
        _playlistDialogError =
            'Some playlists could not be checked; toggling them '
            'may add a duplicate.';
      }
      // Fresh map identities: the dialog selects the
      // membership map, and `select` only rebuilds on a
      // changed (==) value — mutating the old map in place
      // would leave the spinner up forever.
      final membership = <String, bool>{};
      final itemIds = <String, String>{};
      for (final e in results) {
        final value = e.value;
        membership[e.key] = value != null;
        if (value != null) itemIds[e.key] = value;
      }
      _playlistMembership = membership;
      _playlistItemIds
        ..clear()
        ..addAll(itemIds);
    } finally {
      if (_playlistDialogTrack?.videoId == track.videoId) {
        _playlistDialogLoading = false;
        _safeNotify();
      }
    }
  }

  /// Closes the playlist dialog.
  void closePlaylistDialog() {
    _playlistDialogTrack = null;
    _playlistMembership = {};
    _playlistItemIds.clear();
    _playlistDialogError = null;
    _safeNotify();
  }

  /// Adds/removes the dialog track to/from [playlistId], optimistically.
  Future<void> toggleTrackPlaylist(String playlistId, Track track) async {
    final api = _api;
    final member = _playlistMembership[playlistId] == true;
    try {
      if (member) {
        var itemId = _playlistItemIds[playlistId];
        itemId ??= await api.playlistItemId(playlistId, track.videoId);
        if (itemId == null) return;
        if (!await api.removeFromPlaylist(playlistId, track.videoId, itemId)) {
          _playlistDialogError = 'Could not remove from playlist.';
          _safeNotify();

          return;
        }
        // Copy-on-write (see openPlaylistDialog): the dialog
        // selects this map by identity.
        _playlistMembership = {..._playlistMembership, playlistId: false};
        _playlistItemIds.remove(playlistId);
      } else {
        if (!await api.addToPlaylist(playlistId, track.videoId)) {
          _playlistDialogError = 'Could not add to playlist.';
          _safeNotify();

          return;
        }
        _playlistMembership = {..._playlistMembership, playlistId: true};
      }
      _playlists = _playlists.map((pl) {
        if (pl.id != playlistId) return pl;

        return AccountPlaylist(
          id: pl.id,
          title: pl.title,
          itemCount: (pl.itemCount + (member ? -1 : 1)).clamp(0, _intCeiling),
          art: pl.art,
          arts: pl.arts,
          owner: pl.owner,
          ownerId: pl.ownerId,
        );
      }).toList();
      // A playlist page open behind the dialog needs the new membership.
      _playlistRevision++;
    } finally {
      _safeNotify();
    }
  }

  /// Rates a track with a SnackBar when both backends refuse, so a dead
  /// like button is diagnosable instead of silently stuck.
  Future<void> rateTrackFeedback(
    BuildContext context,
    String videoId,
    RatingStatus rating, {
    Track? track,
  }) async {
    final ok = await rateTrack(videoId, rating, track: track);
    if (!ok && context.mounted) {
      reportAppMessage(
        context,
        "Couldn't save rating — check connection and sign-in.",
        kind: AppMessageKind.failure,
      );
    }
  }

  /// Rates the current track with failure feedback (see
  /// [rateTrackFeedback]).
  Future<void> rateCurrentFeedback(
    BuildContext context,
    RatingStatus rating,
  ) async {
    final id = _player.state.current?.videoId;
    if (id == null) return;
    await rateTrackFeedback(context, id, rating, track: _player.state.current);
  }

  /// Rates a track via InnerTube, updating player, views and liked
  /// songs. The button flips optimistically and is reverted (with a
  /// failure result) if the backend rejects the change.
  Future<bool> rateTrack(
    String videoId,
    RatingStatus rating, {
    Track? track,
  }) async {
    if (rating == RatingStatus.unknown) return false;
    final previous = _rating.knownRating(videoId) ?? RatingStatus.unknown;
    final wasLiked = _rating.isLiked(videoId);

    // Optimistic UI: the tapped button responds immediately.
    _applyRating(videoId, rating);
    if (rating == RatingStatus.like) {
      _rating.addLikedId(videoId);
    } else {
      _rating.removeLikedId(videoId);
    }
    _safeNotify();

    var innerOk = false;
    try {
      innerOk = await _tube.rate(videoId, rating);
    } on Object catch (_) {}
    _log.i('[rate] $videoId -> $rating innerTube=$innerOk');
    if (!innerOk) {
      _log.w('[rate] $videoId FAILED');
      // Revert the optimistic change.
      _applyRating(videoId, previous);
      if (wasLiked) {
        _rating.addLikedId(videoId);
      } else {
        _rating.removeLikedId(videoId);
      }
      _safeNotify();

      return false;
    }
    // Backend accepted: maintain the liked list, the library card and
    // the open liked-songs view. This must happen even when the track is
    // not playing — likes come from rails, rows and search results too.
    final source = track ?? _playingOrQueued(videoId);
    if (rating == RatingStatus.like) {
      if (source != null) _likeTrack(source);
    } else {
      _unlikeTrack(videoId);
    }
    _updateLikedPlaylistEntry();

    return true;
  }

  /// Public like-state check used by row buttons so they reflect
  /// locally known likes even when the track object's rating is stale.
  bool isLiked(String videoId) => _rating.isLiked(videoId);

  /// Re-resolves the current track's rating when the account changes.
  Future<void> refreshCurrentRating() async {
    final current = _player.state.current;
    if (current == null || !ratingsAvailable) return;
    try {
      final rating = await _tube.rating(current.videoId);
      if (rating != RatingStatus.unknown &&
          _trustNetworkRating(current.videoId, rating)) {
        _player.updateTrackRating(current.videoId, rating);
        _rating.setCachedRating(current.videoId, rating);
      }
    } on Object catch (_) {}
  }

  /// Cached YTM play count for [videoId], or null when not fetched yet.
  int? ytmPlayCount(String videoId) => _ytmPlays[videoId];

  /// Cached public like count for [videoId], or null when not fetched yet.
  int? songInfoLikeCount(String videoId) => _songInfoLikes[videoId];

  /// Applies cached track enrichment (artists, album, year, explicit) to
  /// [track] without network.
  Track withCachedMeta(Track track) => _withCachedMeta(track);

  /// Fetches (and caches) YTM's canonical play count for a track.
  Future<int> fetchYtmPlayCount(String videoId) {
    if (videoId.trim().isEmpty) return Future.value(0);
    final cached = _ytmPlays[videoId];
    if (cached != null) return Future.value(cached);
    final inflight = _ytmPlayJobs[videoId];
    if (inflight != null) return inflight;
    final job = _fetchYtmPlayCount(videoId);
    _ytmPlayJobs[videoId] = job;

    return job;
  }

  /// Resolves the song-info fields a list row can lack: the album year
  /// (one watch-next read plus the album page) and the public like count.
  /// Both are best effort — a failure keeps the track and a null count,
  /// so the dialog still shows everything it already knew.
  Future<({Track track, int? likeCount})> resolveSongInfo(Track track) async {
    final stamped = _withCachedMeta(track);
    final needsYear = stamped.album?.year.trim().isEmpty ?? true;
    final enrichedF = needsYear
        ? _tube.enrichTrack(stamped).catchError((_) => stamped)
        : Future<Track>.value(stamped);
    var cachedLikes =
        _songInfoLikes[track.videoId] ??
        (stamped.likeCount >= 0 ? stamped.likeCount : null);
    if (cachedLikes == null && track.videoId.isNotEmpty) {
      try {
        final stored = await _localCache?.loadSongRemoteCounts(track.videoId);
        final dbLikes = stored?.likes;
        if (dbLikes != null && dbLikes >= 0) {
          _songInfoLikes[track.videoId] = dbLikes;
          cachedLikes = dbLikes;
        }
      } on Object catch (_) {}
    }
    Future<int?>? likesF;
    if (cachedLikes == null && track.videoId.isNotEmpty) {
      likesF = _api.videoLikeCount(track.videoId).catchError((_) => null);
    }
    final enriched = await enrichedF;
    if (needsYear &&
        enriched.videoId.isNotEmpty &&
        (enriched.album != null ||
            enriched.artists.isNotEmpty ||
            enriched.explicit)) {
      final entry = (
        artists: enriched.artists,
        album: enriched.album,
        explicit: enriched.explicit,
      );
      _trackMeta[enriched.videoId] = entry;
      _dirtyTrackMeta[enriched.videoId] = entry;
      _saveTrackMeta();
    }
    if (cachedLikes != null) {
      return (track: enriched, likeCount: cachedLikes);
    }
    final likes = likesF == null ? null : await likesF;
    if (likes != null && likes >= 0) {
      _songInfoLikes[track.videoId] = likes;
      _saveRemoteCounts(track.videoId, remoteLikeCount: likes);
    }

    return (track: enriched, likeCount: likes);
  }

  /// Rewrites the priority chain and reloads the current track, so a
  /// reorder or a switch shows its effect without skipping a track.
  void setLyricsProviders(List<LyricsSource> providers) {
    final value = providers.map((s) => s.name).join(',');
    if (_config.lyricsProviders == value) return;
    _config.lyricsProviders = value;
    // The cached answer was the previous chain's verdict.
    _lyricsCache.clear();
    final key = _player.state.current?.videoId;
    if (key == null || key.isEmpty) {
      _safeNotify();

      return;
    }
    _lyrics = [];
    _lyricsProvider = null;
    _resetLyricsChoices();
    _safeNotify();
    unawaited(_loadLyrics(key));
  }

  /// Clears the in-memory lyrics cache and reloads lyrics for the current
  /// track (if any). Debug-only: Settings → Debug → "Clear lyrics cache".
  void clearLyricsCache() {
    _lyricsCache.clear();
    final key = _player.state.current?.videoId;
    if (key == null || key.isEmpty) {
      _safeNotify();

      return;
    }
    _lyrics = [];
    _lyricsProvider = null;
    _resetLyricsChoices();
    _safeNotify();
    unawaited(_loadLyrics(key));
  }

  /// True while [collectLyricsOffers] is still waiting on [source].
  bool lyricsAsking(LyricsSource source) => _lyricsAsking.contains(source);

  /// Asks every enabled provider for the current track, publishing each
  /// answer as it arrives. Cheap to call twice: a provider already settled
  /// is not asked again.
  Future<void> collectLyricsOffers() async {
    final track = _player.state.current;
    if (track == null) return;
    final key = track.videoId;
    for (final source in lyricsProviders) {
      if (_lyricsOffers.containsKey(source) || _lyricsAsking.contains(source)) {
        continue;
      }
      final fetch = _lyricFetchers[source];
      if (fetch == null) continue;
      // No notification here: the row reads "Asking…" from the missing
      // offer anyway, and this runs from a widget's initState — notifying
      // then marks the state provider dirty during the build phase, which
      // the framework refuses and which leaves every dependent widget below
      // it stale.
      _lyricsAsking.add(source);
      List<LyricLine> lines;
      try {
        lines = await fetch(track).timeout(const Duration(seconds: 35));
      } on Object catch (_) {
        lines = const [];
      }
      _lyricsAsking.remove(source);
      if (_player.state.current?.videoId != key) return;
      _lyricsOffers[source] = LyricsOffer(
        lines: lines.isEmpty
            ? const []
            : inSongOrder(
                withSingerNames(
                  lines,
                  artists: [for (final artist in track.artists) artist.name],
                  title: track.title,
                ),
              ),
      );
      _safeNotify();
    }
  }

  /// Shows [source]'s answer for this song instead of the chain's.
  void useLyricsSource(LyricsSource source) {
    final offer = _lyricsOffers[source];
    final key = _player.state.current?.videoId;
    if (offer == null || key == null || offer.lines.isEmpty) return;
    _lyricsPinned = source;
    _publishLyrics(offer.lines, source);
    // Deliberately not cached: the pin is for this song, and writing it over
    // the chain's winner would make the next visit show the pin as if it
    // were automatic, leaving "Automatic" with nothing to restore.
  }

  /// Goes back to the chain's own choice for this song.
  void useAutomaticLyrics() {
    _lyricsPinned = null;
    final auto = _lyricsAutoSource;
    final offer = auto == null ? null : _lyricsOffers[auto];
    if (auto == null || offer == null || offer.lines.isEmpty) {
      _safeNotify();

      return;
    }
    _publishLyrics(offer.lines, auto);
  }

  /// Returns the cached palette for [url], or null if not yet computed.
  /// Call [ensurePalette] first to trigger computation.
  List<Color>? paletteFor(String? url) => _paletteCache[url];

  /// Clears the on-disk artwork cache (raw bytes + rendered crops),
  /// the failure skip-lists and banner memo, the in-memory cover
  /// palettes, and Flutter's decoded-image cache, then bumps the
  /// artwork-cache counter so visible tiles re-fetch, and re-computes the
  /// Now Playing backdrop palette.
  /// Debug-only: Settings → Debug → "Clear artwork cache".
  void clearArtworkCache() {
    _art.clearCache();
    _tube.clearSquareCovers();
    _paletteCache.clear();
    _coverPalette = [];
    _paletteTick++;
    _squareCoverTick++;
    // Same-path re-renders must not decode stale pixels from memory.
    PaintingBinding.instance.imageCache.clear();
    _artworkCacheTick++;
    _safeNotify();
    unawaited(_refreshPalette(_player.state.current?.displayArtwork));
  }

  /// The cached square cover URL for [videoId], or null (disk-backed).
  String? cachedSquareCover(String videoId) => _tube.cachedSquareCover(videoId);

  /// Resolves the square cover for [videoId] in the background (coalesced
  /// and disk-cached in `InnerTube`), bumping the square-cover counter when
  /// it lands so the artwork can swap the frame for the square cover.
  /// The album id rides along so video-only panels (16:9 frames, no
  /// square art) still resolve through the fetched album page; it is
  /// looked up across the player and the whole library, not just the
  /// queue. Returns when the resolution settles (null when missing)
  /// so tiles can give up to a placeholder instead of shimmering
  /// forever; fire-and-forget callers simply ignore the future.
  Future<void> ensureSquareCover(String videoId) async {
    if (videoId.isEmpty) return;
    if (_tube.cachedSquareCover(videoId) != null) return;
    final albumId = _albumIdFor(videoId);
    try {
      final url = await _tube.squareCoverOf(videoId, albumId: albumId);
      if (url == null || url.isEmpty) return;
      _squareCoverTick++;
      _safeNotify();
      // The current track's cover just resolved: repaint the backdrop
      // from the same bytes the tile now shows, so the wash matches
      // the displayed cover without a re-download.
      if (_player.state.current?.videoId == videoId) {
        unawaited(_refreshPalette(url));
      }
    } on Object catch (_) {}
  }

  /// Computes and caches the cover palette for [url] if not already
  /// present. Used by album/playlist views that need a backdrop wash
  /// independent of the Now Playing cover.
  ///
  /// [fromSource] samples the full-size artwork a page hero renders from
  /// (the artist banner) instead of the square cover crop, so a page accent
  /// taken from a banner costs no second download.
  Future<List<Color>?> ensurePalette(
    String? url, {
    bool fromSource = false,
  }) async {
    // Nothing to compute and nothing changed: notifying here marked the
    // provider dirty during a build (the album page asks from
    // didChangeDependencies), which the framework refuses.
    if (url == null || url.isEmpty) return null;
    final cached = _paletteCache[url];
    if (cached != null) return cached;
    try {
      final bands = fromSource
          ? await _art.sourceBandsOf(url)
          : await _art.coverBandsOf(url);
      if (bands == null) {
        _safeNotify();

        return null;
      }
      final colors = bands
          .map((b) => Color.fromRGBO(b.$1, b.$2, b.$3, 1))
          .toList();
      _paletteCache[url] = colors;
      _paletteTick++;
      _safeNotify();

      return colors;
    } on Object catch (_) {
      _safeNotify();

      return null;
    }
  }

  // ---------- Auth ----------

  /// Restores the persisted cookie session, if any.
  Future<void> loadAuth() async {
    loadSearchHistory();
    try {
      // The credentials live in the platform secret store; the legacy
      // plain-text file is migrated (and deleted) on the first run.
      await config.loadCredentials();
      final cookie = config.get('cookie');
      if (cookie.isEmpty) {
        _authLoaded = true;
        _safeNotify();

        return;
      }
      final session = AuthSession.fromCookie(cookie);
      if (session == null) {
        _authLoaded = true;
        _safeNotify();

        return;
      }
      final savedToken = config.get('sessionToken');
      final s = session;
      _tube.auth = AuthSession(
        cookie: s.cookie,
        sapisidHash: s.sapisidHash,
        accessToken: s.accessToken,
        sessionToken: savedToken.isNotEmpty ? savedToken : null,
      );
      _streamResolver.auth = _tube.auth;
      _authLoaded = true;
      _safeNotify();
      unawaited(_refreshAccountAfterAuth());
    } on Object catch (_) {
      _authLoaded = true;
      _safeNotify();
    }
  }

  /// Signs in with a pasted browser cookie. Returns true on success.
  Future<bool> login(String cookie) async {
    final problem = validateCookie(cookie);
    if (problem != null) {
      _loginDetail = problem;
      _safeNotify();

      return false;
    }
    _loginBusy = true;
    _loginDetail = null;
    _safeNotify();
    try {
      final session = AuthSession.fromCookie(cookie);
      if (session == null) {
        _loginDetail = 'Could not derive a session from that cookie.';

        return false;
      }
      final previous = _tube.auth;
      _tube.auth = session;
      final check = await _tube.verifyLogin();
      if (check == LoginCheck.unreachable) {
        // The cookie was never judged: keep it and say so, instead of
        // telling the user YouTube rejected a session it never saw.
        _tube.auth = previous;
        _loginDetail =
            'Could not check that cookie: YouTube answered nothing, or '
            'answered without a library. Try again in a moment.';

        return false;
      }
      if (check == LoginCheck.rejected) {
        _tube.auth = previous;
        _loginDetail = 'YouTube rejected that cookie. Copy a fresh Cookie header while logged in.';

        return false;
      }
      // Fresh cookie verified: mark the session valid so the UI
      // reflects it immediately and skips a redundant re-check.
      _playback.loginValid = true;
      _playback.loginCheckedAt = DateTime.now().millisecondsSinceEpoch;
      _account = await _tube.accountName() ?? 'YouTube Music account';
      try {
        final token = await _tube.fetchSessionToken();
        if (token != null) {
          final s = session;
          _tube.auth = AuthSession(
            cookie: s.cookie,
            sapisidHash: s.sapisidHash,
            accessToken: s.accessToken,
            sessionToken: token,
          );
        }
      } on Object catch (_) {}
      _streamResolver.auth = _tube.auth;
      await _saveAuth();
      unawaited(_refreshAvatar());
      // The feeds start here with the verified session, so the setup's end
      // does not start them again (see [startFeeds]).
      _feedsStarted = true;
      unawaited(loadLibrary());
      // The cookie unlocks the personalized home feed: refetch it so
      // the anonymous rows from startup are replaced, not kept.
      // History counts seed quick-picks ranking the same way.
      unawaited(loadHome());
      unawaited(importHistoryCounts());
      unawaited(refreshCurrentRating());

      return true;
    } finally {
      _loginBusy = false;
      _safeNotify();
    }
  }

  /// Signs out of the InnerTube browser-cookie session: it is the one
  /// session the app has, so the account display and the library rows
  /// are cleared with it.
  void logoutCookie() {
    _tube.auth = const AuthSession.anonymous();
    config.remove('cookie');
    config.remove('sapisidHash');
    _streamResolver.auth = const AuthSession.anonymous();
    config.remove('sessionToken');
    _rating.clearCachedRatings();
    final current = _player.state.current;
    if (current != null) {
      _player.updateTrackRating(current.videoId, RatingStatus.unknown);
    }
    if (!signedIn) {
      _account = null;
      _accountAvatar = null;
      _clearLibraryLists();
    } else {
      // Cookie gone: reset the validity verdict so the card shows
      // "Not connected" instead of a stale "Expired".
      _playback.loginValid = true;
      _playback.loginCheckedAt = 0;
    }
    // The removals queue behind the secret store's writes: a quit (or an
    // Activity finishing on a phone) right after signing out would
    // otherwise leave the cookie on the keyring.
    unawaited(config.flushCredentials());
    // The sign-in page reads the WebView jar, which still holds Google's
    // session for this account: clearing it is what makes the next "Sign
    // in with Google" start signed out instead of importing the account
    // the user just left.
    unawaited(clearSystemCookies());
    // And the feed itself, now signed out: the account's rails were just
    // dropped, so refill them from the anonymous one.
    unawaited(loadHome());
    _safeNotify();
  }

  /// Downloads [track] for good, with its lyrics beside it: the words are
  /// kept with the file, so a downloaded song has them offline. A track the
  /// cache already holds costs no transfer, only the lyrics lookup.
  Future<void> downloadTrack(Track track) async {
    final downloads = _downloads;
    if (downloads == null) return;
    await downloads.download(track);
    if (!downloads.isDownloaded(track.videoId)) return;
    final best = await _bestLyricsFor(track);
    if (best == null) return;
    await downloads.saveLyrics(track.videoId, {
      'source': best.source.name,
      'lines': [for (final line in best.lines) line.toJson()],
    });
  }

  /// Shows [message] in the shell's SnackBar on the next build.
  void showTransient(String message, {void Function()? action}) {
    transientMessage = message;
    transientAction = action;
    _safeNotify();
  }

  /// Called by the shell once it has shown [transientMessage].
  void clearTransientMessage() {
    if (transientMessage == null && transientAction == null) return;
    transientMessage = null;
    transientAction = null;
    _safeNotify();
  }

  /// Re-emits state after external config edits (e.g. settings toggles).
  void refreshConfig() {
    // Keep the haptics gate on the stored switch before widgets rebuild
    // with the new value.
    Haptics.enabled = _config.haptics;
    _safeNotify();
  }

  /// Opens the Now Playing overlay. Tabs stay out until the slide
  /// completes ([nowReady]) to keep the transition cheap.
  void openNow() {
    _nowOpen = true;
    _nowReady = false;
    _holdPaletteForTransition();
    _safeNotify();
  }

  /// Closes the overlay, also exiting full-screen lyrics so the next
  /// open lands on the standard view.
  void closeNow() {
    _nowOpen = false;
    _nowReady = false;
    _lyricsFull = false;
    // Closing the player also abandons any pending sheet reopen.
    _lyricsSheetPending = false;
    _holdPaletteForTransition();
    _safeNotify();
  }

  /// Marks that the phone's Now Playing sheet should reopen (on the
  /// Lyrics tab) when fullscreen lyrics is left.
  void markLyricsSheetPending() {
    _lyricsSheetPending = true;
  }

  /// Clears and returns the reopen flag (see [markLyricsSheetPending]).
  bool consumeLyricsSheetPending() {
    final pending = _lyricsSheetPending;
    _lyricsSheetPending = false;

    return pending;
  }

  /// Enters full-screen lyrics (no-op when already there).
  void expandLyrics() {
    if (_lyricsFull) return;
    _lyricsFull = true;
    _safeNotify();
  }

  /// Leaves full-screen lyrics (no-op when not in it).
  void collapseLyrics() {
    if (!_lyricsFull) return;
    _lyricsFull = false;
    _safeNotify();
  }

  /// Locally-known subscription state for [channelId]. The set fills
  /// from library loads; toggles update it optimistically.
  bool isSubscribed(String channelId) => _subscribed.contains(channelId);

  /// Resolves and toggles the subscription state for [channelId].
  Future<void> toggleSubscribe(String channelId) async {
    final api = _api;
    if (_subscribeBusy.contains(channelId)) return;
    _subscribeBusy.add(channelId);
    try {
      if (_subscribed.contains(channelId)) {
        if (await api.unsubscribe(channelId)) {
          _subscribed.remove(channelId);
          _refreshSubscribedSnapshot();
        }
      } else if (await api.subscribe(channelId)) {
        _subscribed.add(channelId);
        _refreshSubscribedSnapshot();
      }
    } finally {
      _subscribeBusy.remove(channelId);
      _safeNotify();
    }
  }

  /// Resolves a channel avatar URL, caching misses as empty. Used for
  /// creator rows where InnerTube only exposes wide banners.
  ///
  /// Prefers the channel thumbnail (true square avatar) and falls back
  /// to InnerTube artist imagery (square preferred, largest otherwise).
  Future<String?> artistAvatar(String channelId) async {
    if (channelId.isEmpty) return null;
    final cached = _artistAvatarCache[channelId];
    if (cached != null) return cached.isEmpty ? null : cached;
    final api = _api;
    String? url;
    try {
      url = (await api.channelAvatars([channelId]))[channelId];
    } on Object catch (_) {
      url = null;
    }
    if (url == null || url.isEmpty) {
      try {
        final thumbs = (await _tube.artist(channelId))?.thumbnails ?? [];
        final square = thumbs.where((t) => t.isSquare).toList();
        final pool = square.isNotEmpty ? square : thumbs;
        if (pool.isNotEmpty) {
          url = pool.reduce((a, b) => a.width >= b.width ? a : b).url;
        }
      } on Object catch (_) {}
    }
    _artistAvatarCache[channelId] = url ?? '';
    if (url != null && url.isNotEmpty) {
      _dirtyArtistAvatars[channelId] = url;
      _saveArtistAvatars();
    }

    return url;
  }

  /// Whether the InnerTube id is a real artist page (cached): a full
  /// artist response must resolve.
  Future<bool> isArtistPage(String browseId) async {
    if (browseId.isEmpty || !browseId.startsWith('UC')) return false;
    final cached = _artistPageCache[browseId];
    if (cached != null) return cached;
    var ok = false;
    try {
      ok = await _tube.artist(browseId) != null;
    } on Object catch (_) {
      ok = false;
    }
    _artistPageCache[browseId] = ok;

    return ok;
  }

  /// Whether an author row may link out: never yourself, otherwise only
  /// verified artist pages (plain user channels stay inert text).
  Future<bool> isAuthorClickable(String browseId) async {
    if (browseId.isEmpty || !browseId.startsWith('UC')) return false;
    if (!_ownChannelIdLoaded) {
      _ownChannelIdLoaded = true;
      try {
        _ownChannelId = await _api.ownChannelId();
      } on Object catch (_) {
        _ownChannelId = null;
      }
    }
    final ownChannelId = _ownChannelId;
    if (ownChannelId != null &&
        ownChannelId.isNotEmpty &&
        browseId == ownChannelId) {
      return false;
    }

    return isArtistPage(browseId);
  }

  /// Replaces the liked list and publishes the revision the liked page
  /// watches. The rating snapshot is seeded from the same list so an already
  /// liked track reads as liked on a page that did not like it.
  void _setLiked(List<Track> tracks) {
    _liked = tracks;
    _rating.setLikedIds(tracks.map((t) => t.videoId).toSet());
    _likedRevision++;
    _safeNotify();
  }

  /// Publishes a new snapshot while the state is attached and alive. Every
  /// call site that can run after an `await` or on a timer goes through
  /// this, so a late answer never touches a disposed notifier.
  void _safeNotify() {
    if (_disposed || !_attached) return;
    state = _snapshot();
  }

  /// Test hook re-publishing the current fields, for a test that edits a
  /// value the provider path would have published itself.
  @visibleForTesting
  void refreshSnapshot() => _safeNotify();

  void _setPlaybackSource([String? explicitName]) {
    final explicit = explicitName?.trim();
    if (explicit != null && explicit.isNotEmpty) {
      _playbackSourceName = explicit;
      _safeNotify();

      return;
    }
    final detailName = detailItem?.title.trim();
    if (detailName != null && detailName.isNotEmpty) {
      _playbackSourceName = detailName;

      return;
    }
    _playbackSourceName = 'Your queue';
  }

  /// Drops the search page's own state: the query, its results and the live
  /// suggestions. The query history is the user's, and survives.
  void _resetSearch() {
    _searchState.clearSearch();
    _searchState.clearSuggestions();
  }

  /// Loads the track list behind a browsable card, or null when the
  /// item is neither a playable album nor a playlist.
  Future<List<Track>?> _loadBrowsableTracks(BrowseItem item) async {
    final id = item.browseId.trim();
    try {
      if (id.startsWith('MPRE')) {
        final album = await _tube.album(id);

        return album?.tracks;
      }
      if (item.isPlaylist) {
        final playlist = await _tube.playlist(id, params: item.browseParams);

        return playlist?.tracks;
      }
    } on Object catch (_) {
      // A failed fetch is a failed load, not an unhandled error: the
      // callers already report "Couldn't load this list" on null.
    }

    return null;
  }

  /// The queue's video ids, memoised against the queue instance.
  String _queueKey(List<Track> queue) {
    if (identical(queue, _queueKeySource)) return _queueKeyValue;
    _queueKeySource = queue;

    return _queueKeyValue = queue.map((t) => t.videoId).join(',');
  }

  /// Heals distributor-placeholder credits ("Release") on home shelf
  /// rows in the background. Notifies only when a credit changed and
  /// this load is still current.
  Future<void> _healShelfArtists(int gen) async {
    final songTracks = [
      for (final shelf in home.shelves)
        for (final item in shelf.items)
          if (item is SongItem) item.track,
    ];
    if (songTracks.every((t) => !hasGenericReleaseArtist(t))) return;
    final before = songTracks
        .map((t) => '${t.videoId}=${t.artistNames()}')
        .join('\n');
    final fixed = await fixReleaseCredits(songTracks);
    if (gen != _homeGen) return;
    final byId = {for (final t in fixed) t.videoId: t};
    // Rebuilt with each shelf's continuation: a heal that dropped it would
    // remove every Load more button on the feed.
    final shelves = [
      for (final shelf in home.shelves)
        Shelf(
          shelf.title,
          [
            for (final item in shelf.items)
              if (item is SongItem)
                SongItem(byId[item.track.videoId] ?? item.track)
              else
                item,
          ],
          continuation: shelf.continuation,
        ),
    ];
    final after = shelves
        .expand((s) => s.items)
        .whereType<SongItem>()
        .map((i) => '${i.track.videoId}=${i.track.artistNames()}')
        .join('\n');
    if (after == before) return;
    home = home.copyWith(shelves: shelves);
    _safeNotify();
  }

  /// The watch-next radio playlist for [track]: its own when it carries
  /// one, else the song radio derived from the video id.
  static String _radioPlaylistId(Track track) {
    final own = track.radioPlaylistId;

    return (own != null && own.isNotEmpty) ? own : 'RDAMVM${track.videoId}';
  }

  /// Drops [seed] from [tracks] (the seed is already playing or queued
  /// separately).
  static List<Track> _withoutSeed(List<Track> tracks, Track seed) =>
      tracks.where((t) => t.videoId != seed.videoId).toList();

  /// The artist's full songs playlist, or null when it has none or the
  /// fetch fails.
  Future<List<Track>?> _fullArtistSongs(ArtistDetail artist) async {
    final pid = artist.songsPlaylistId;
    if (pid == null) return null;
    try {
      return (await _tube.playlist(
        pid,
        params: artist.songsPlaylistParams,
      ))?.tracks.takeIfNotEmpty();
    } on Object catch (_) {
      return null;
    }
  }

  Future<void> _loadLocalCaches() async {
    final db = _localCache;
    if (db == null) return;
    try {
      final storedRecents = await db.loadLocalRecents();
      final storedMeta = await db.loadTrackMeta();
      final storedCounts = await db.loadPlayCounts();
      final storedAvatars = await db.loadArtistAvatars();
      final storedRemote = await db.loadRemoteCounts();
      storedRemote.plays.forEach((videoId, count) {
        _ytmPlays.putIfAbsent(videoId, () => count);
      });
      storedRemote.likes.forEach((videoId, count) {
        _songInfoLikes.putIfAbsent(videoId, () => count);
      });

      // Preserve anything recorded live while the async startup read ran.
      final seenRecents = <String>{};
      _localRecents = [
        for (final t in [..._localRecents, ...storedRecents])
          if (t.videoId.isNotEmpty && seenRecents.add(t.videoId)) t,
      ].take(_localRecentCap).toList();

      storedMeta.forEach((videoId, entry) {
        _trackMeta.putIfAbsent(videoId, () => entry);
      });
      if (_trackMeta.length > _trackMetaCap) {
        final entries = _trackMeta.entries.toList();
        _trackMeta
          ..clear()
          ..addEntries(entries.sublist(entries.length - _trackMetaCap));
      }

      final mergedCounts = Map<String, int>.of(storedCounts);
      _playCounts.forEach((videoId, count) {
        if (count > (mergedCounts[videoId] ?? 0)) mergedCounts[videoId] = count;
      });
      if (mergedCounts.length > _playCountCap) {
        final entries = mergedCounts.entries.toList()
          ..sort((a, b) => b.value.compareTo(a.value));
        _playCounts = Map.fromEntries(entries.take(_playCountCap));
      } else {
        _playCounts = mergedCounts;
      }

      storedAvatars.forEach((channelId, url) {
        _artistAvatarCache.putIfAbsent(channelId, () => url);
      });
      if (_artistAvatarCache.length > _artistAvatarCap) {
        final entries = _artistAvatarCache.entries.toList();
        _artistAvatarCache
          ..clear()
          ..addEntries(entries.sublist(entries.length - _artistAvatarCap));
      }

      _safeNotify();
    } on Object catch (error) {
      _log.w('Failed loading local SQLite caches: $error');
    }
  }

  void _scheduleCacheSave() {
    if (_localCache == null) return;
    if (_cacheSaveScheduled) return;
    _cacheSaveScheduled = true;
    scheduleMicrotask(_flushCacheSaves);
  }

  void _flushCacheSaves() {
    _cacheSaveScheduled = false;
    final db = _localCache;
    if (db == null) {
      _dirtyTrackMeta.clear();
      _dirtyPlayCounts.clear();
      _dirtyArtistAvatars.clear();
      _localRecentsDirty = false;

      return;
    }

    final metaBatch = Map<String, TrackMetaEntry>.of(_dirtyTrackMeta);
    final countsBatch = Map<String, int>.of(_dirtyPlayCounts);
    final avatarsBatch = Map<String, String>.of(_dirtyArtistAvatars);
    final recentsBatch = _localRecentsDirty
        ? List<Track>.of(_localRecents)
        : null;

    _dirtyTrackMeta.clear();
    _dirtyPlayCounts.clear();
    _dirtyArtistAvatars.clear();
    _localRecentsDirty = false;

    if (metaBatch.isEmpty &&
        countsBatch.isEmpty &&
        avatarsBatch.isEmpty &&
        recentsBatch == null) {
      return;
    }

    _dbWrites = _dbWrites.then((_) async {
      try {
        if (recentsBatch != null) {
          await db.saveLocalRecents(recentsBatch);
        }
        if (metaBatch.isNotEmpty) {
          await db.saveTrackMeta(metaBatch);
        }
        if (countsBatch.isNotEmpty) {
          await db.savePlayCounts(countsBatch);
        }
        if (avatarsBatch.isNotEmpty) {
          await db.saveArtistAvatars(avatarsBatch);
        }
      } on Object catch (error) {
        _log.w('Failed flushing local SQLite caches: $error');
      }
    });
  }

  void _saveRemoteCounts(
    String videoId, {
    int? remotePlayCount,
    int? remoteLikeCount,
  }) {
    final db = _localCache;
    if (db == null || videoId.isEmpty) return;
    _dbWrites = _dbWrites.then((_) async {
      try {
        await db.saveRemoteCounts(
          videoId,
          remotePlayCount: remotePlayCount,
          remoteLikeCount: remoteLikeCount,
        );
      } on Object catch (_) {}
    });
  }

  void _saveTrackMeta() {
    if (_trackMeta.length > _trackMetaCap) {
      final entries = _trackMeta.entries.toList();
      _trackMeta
        ..clear()
        ..addEntries(entries.sublist(entries.length - _trackMetaCap));
    }
    _scheduleCacheSave();
  }

  /// Paints cached enrichment onto `t` without network: fuller
  /// artists over thin credits, album over none, explicit OR-ed in
  /// (a missing badge means unmarked, not clean — but the cache only
  /// ever stores positive verdicts). The cache carries no title,
  /// thumbnails or duration, so only those fields are eligible.
  Track _withCachedMeta(Track t) {
    final m = _trackMeta[t.videoId];
    if (m == null) return t;

    return mergeTrack(
      t,
      Track(
        videoId: t.videoId,
        title: '',
        artists: m.artists,
        album: m.album,
        explicit: m.explicit,
      ),
      const TrackMerge(
        artists: ArtistMerge.thin,
        album: AlbumMerge.fillMissing,
        title: TitleMerge.keepCurrent,
        thumbnails: ThumbnailMerge.keep,
        duration: false,
      ),
    );
  }

  List<Track> _stampTrackMeta(List<Track> tracks) =>
      tracks.map(_withCachedMeta).toList();

  /// True when [t] still needs a panel read: uncached plus thin
  /// credits (placeholder artist, no album, or a single unbrowsable
  /// credit that never saw feat. artists or an explicit verdict).
  /// Fully linked tracks are assumed panel-complete — explicit can
  /// never be proven absent, so it is not chased on its own.
  bool _metaSparse(Track t) {
    if (t.videoId.isEmpty || _trackMeta.containsKey(t.videoId)) return false;
    if (hasGenericReleaseArtist(t) || t.album == null) return true;

    return t.artists.length <= 1 &&
        (t.artists.isEmpty || (t.artists.single.browseId ?? '').isEmpty);
  }

  void _saveLocalRecents() {
    _localRecentsDirty = true;
    _scheduleCacheSave();
  }

  void _savePlayCounts() {
    if (_playCounts.length > _playCountCap) {
      final entries = _playCounts.entries.toList()
        ..sort((a, b) => b.value.compareTo(a.value));
      _playCounts = Map.fromEntries(entries.take(_playCountCap));
    }
    _scheduleCacheSave();
  }

  void _saveArtistAvatars() {
    if (_artistAvatarCache.length > _artistAvatarCap) {
      final entries = _artistAvatarCache.entries.toList();
      _artistAvatarCache
        ..clear()
        ..addEntries(entries.sublist(entries.length - _artistAvatarCap));
    }
    _scheduleCacheSave();
  }

  Future<void> _buildDiscover(int gen) async {
    List<Track> distinct(List<Track> tracks) {
      final seen = <String>{};

      return tracks.where((t) => seen.add(t.videoId)).toList();
    }

    var seeds = [
      ...distinct(_activity).take(3),
      ...(_liked.toList()..shuffle(Random())).take(2),
    ];
    seeds = distinct(seeds).take(_discoverSeedCount).toList();
    if (seeds.isEmpty) {
      try {
        final homeSeeds = <Track>[];
        final shelves = home.shelves.isNotEmpty
            ? home.shelves
            : (await _tube.home()).shelves;
        for (final shelf in shelves) {
          if (homeSeeds.length >= _discoverSeedCount) break;
          for (final item in shelf.items) {
            if (item is SongItem) {
              homeSeeds.add(item.track);
              if (homeSeeds.length >= _discoverSeedCount) break;
            }
          }
        }
        seeds = distinct(homeSeeds).take(_discoverSeedCount).toList();
      } on Object catch (_) {
        seeds = [];
      }
    }
    if (seeds.isEmpty) return;
    final known = {
      ...seeds.map((t) => t.videoId),
      ..._activity.map((t) => t.videoId),
      ..._liked.map((t) => t.videoId),
    };
    final mixed = <Track>[];
    final results = await Future.wait(
      seeds.map((seed) async {
        final radio = seed.radioPlaylistId;
        final radioId = (radio != null && radio.trim().isNotEmpty)
            ? radio
            : 'RDAMVM${seed.videoId}';
        try {
          return await _tube.upNext(seed.videoId, playlistId: radioId);
        } on Object catch (_) {
          return <Track>[];
        }
      }),
    );
    for (final list in results) {
      mixed.addAll(list);
    }
    if (gen != _discoverGen) return;
    final seen = <String>{};
    _discover = _stampKnownRatings(
      mixed
          .where(
            (t) =>
                t.videoId.isNotEmpty &&
                !known.contains(t.videoId) &&
                seen.add(t.videoId),
          )
          .take(_discoverPickLimit)
          .toList(),
    );
    if (_discover.isEmpty) return;
    _safeNotify();
  }

  /// Rebuilds the recent-artists list from activity credits.
  void _refreshRecentArtists() {
    final seen = <String, BrowseItem>{};
    for (final t in _activity) {
      for (final artist in t.artists) {
        final id = artist.browseId;
        final name = artist.name.trim();
        if (id == null || !id.startsWith('UC') || name.isEmpty) continue;
        seen.putIfAbsent(id, () {
          // Profile picture when remembered; the song cover only as a
          // last resort for ids never resolved (healed in background).
          final avatar = _artistAvatarCache[id];
          final thumbs = (avatar != null && avatar.isNotEmpty)
              ? [Thumbnail(avatar)]
              : t.thumbnails;

          return BrowseItem(
            title: name,
            subtitle: 'Artist',
            browseId: id,
            thumbnails: thumbs,
          );
        });
      }
    }
    _recentArtists = seen.values.take(_recentArtistLimit).toList();
    unawaited(_enrichRecentArtistArtwork());
  }

  /// Resolves real channel avatars for recent artists in batches of 50.
  /// Ids with a remembered avatar (hit or miss) are skipped; each
  /// batch persists so later launches paint profile pictures from
  /// the first frame instead of song covers.
  Future<void> _enrichRecentArtistArtwork() async {
    final api = _api;
    final ids = _recentArtists
        .map((e) => e.browseId)
        .toSet()
        .where((id) => !_artistAvatarCache.containsKey(id))
        .toList();
    if (ids.isEmpty) return;
    try {
      for (var i = 0; i < ids.length; i += _artistAvatarBatchSize) {
        final end = (i + _artistAvatarBatchSize < ids.length)
            ? i + _artistAvatarBatchSize
            : ids.length;
        final fetched = await api.channelAvatars(ids.sublist(i, end));
        for (final id in ids.sublist(i, end)) {
          final url = fetched[id] ?? '';
          // Known profile pictures are never overwritten with a miss.
          if (url.isNotEmpty || !_artistAvatarCache.containsKey(id)) {
            _artistAvatarCache[id] = url;
            if (url.isNotEmpty) _dirtyArtistAvatars[id] = url;
          }
        }
        _saveArtistAvatars();
        _recentArtists = _recentArtists.map((e) {
          final art = _artistAvatarCache[e.browseId];
          if (art == null || art.isEmpty) return e;

          return BrowseItem(
            title: e.title,
            subtitle: e.subtitle,
            browseId: e.browseId,
            thumbnails: [Thumbnail(art)],
            kind: e.kind,
            browseParams: e.browseParams,
          );
        }).toList();
        _safeNotify();
      }
    } on Object catch (_) {}
  }

  /// Fills missing playlist artwork in background chunks of 4: largest
  /// InnerTube header art first, then the first tracks'
  /// artwork as a fallback. Track covers also backfill [AccountPlaylist.arts]
  /// whenever empty so cards and the header collage have something to show
  /// even when the header art resolved but no collage sources exist yet.
  /// Each resolved chunk refreshes the visible lists immediately instead
  /// of parking behind the slowest fetch.
  Future<void> _enrichPlaylistArtwork() async {
    final gen = _libraryGen;
    final targets = _playlists.where((p) => p.id != '__liked').toList();
    if (targets.isEmpty) return;
    for (var i = 0; i < targets.length; i += _playlistArtworkBatchSize) {
      final end = (i + _playlistArtworkBatchSize < targets.length)
          ? i + _playlistArtworkBatchSize
          : targets.length;
      final resolved = await Future.wait(
        targets.sublist(i, end).map((pl) async {
          String? art = pl.art;
          List<String> arts = pl.arts;
          // Always try InnerTube header art first — it may be larger/fresher
          // than the stored thumbnail, which for some playlists is a track
          // cover auto-generated by YouTube.
          try {
            final thumbs = await _tube.playlistArtwork(pl.id);
            if (thumbs.isNotEmpty) {
              art = thumbs.reduce((a, b) => a.width >= b.width ? a : b).url;
            }
          } on Object catch (_) {}
          if (arts.isEmpty && art == null && pl.itemCount > 0) {
            try {
              final tracks = await _api.playlistTracks(
                pl.id,
                max: _playlistCollageCovers,
              );
              final covers = tracks
                  .map((t) => t.displayArtwork)
                  .whereType<String>()
                  .where((u) => u.isNotEmpty)
                  .toList();
              if (covers.isNotEmpty) {
                art = covers.first;
                arts = covers;
              }
            } on Object catch (_) {}
          }
          if (art == null || art.isEmpty) return pl;

          return AccountPlaylist(
            id: pl.id,
            title: pl.title,
            itemCount: pl.itemCount,
            art: art,
            arts: arts,
            owner: pl.owner,
            ownerId: pl.ownerId,
          );
        }),
      );
      final byId = {for (final p in resolved) p.id: p};
      // The library may have reloaded (or signed out) while the artwork was
      // on the wire: a stale run must not stamp it over the newer rows.
      if (gen != _libraryGen) return;
      var changed = false;
      _playlists = _playlists.map((p) {
        final r = byId[p.id];
        if (r != null && (r.art != p.art || r.arts.length != p.arts.length)) {
          changed = true;

          return r;
        }

        return p;
      }).toList();
      if (changed) _safeNotify();
    }
  }

  /// Prepends the synthetic YTM-style "Liked songs" entry, or removes it
  /// when the last like is gone so the card cannot linger with a stale
  /// count and cover.
  void _updateLikedPlaylistEntry() {
    final others = _playlists.where((p) => p.id != '__liked').toList();
    if (_liked.isEmpty) {
      _playlists = others;

      return;
    }
    final collage = _liked
        .take(_playlistCollageCovers)
        .map((t) => t.displayArtwork)
        .whereType<String>()
        .toList();
    _playlists = [
      AccountPlaylist(
        id: '__liked',
        title: 'Liked songs',
        // YouTube's own count for the playlist: it counts every
        // entry, while the shelf only renders the ones it can show.
        itemCount: _likedCount ?? _liked.length,
        // The playlist's own cover, once it is fetched; the first
        // song's art stands in until then.
        art: _likedCover ?? (collage.isEmpty ? null : collage.first),
        arts: collage,
      ),
      ...others,
    ];
  }

  /// Fetches YouTube's cover for the liked-music playlist.
  ///
  /// The library's "Liked songs" card shows the playlist's own art
  /// instead of a collage of the first songs.
  Future<void> _loadLikedCover() async {
    try {
      final thumbs = await _tube.playlistArtwork('VLLM');
      if (thumbs.isEmpty) return;
      // The card is small: take the smallest cover that still fills it
      // (the 1200px original is a needless download).
      final sorted = [...thumbs]..sort((a, b) => a.width.compareTo(b.width));
      var pick = sorted.first;
      for (final t in sorted) {
        pick = t;
        if (t.width >= _likedCoverMinWidthPx) break;
      }
      final url = pick.url;
      if (url.isEmpty || url == _likedCover) return;
      _likedCover = url;
      _updateLikedPlaylistEntry();
      _safeNotify();
    } on Object catch (_) {}
  }

  /// The liked songs as a page: the library's own list, shown like any other
  /// playlist.
  PlaylistDetail _likedDetail() {
    final note = likedLoadNote;
    final cover = _likedCover;

    return PlaylistDetail(
      title: 'Liked songs',
      subtitle: note == null
          ? 'Automatic playlist'
          : 'Automatic playlist · $note',
      thumbnails: [
        if (cover != null && cover.isNotEmpty) Thumbnail(cover),
      ],
      id: likedPlaylistId,
      tracks: _stampLikedIds(List.of(_liked)),
    );
  }

  /// The track [videoId] refers to when it is playing or queued, if any.
  Track? _playingOrQueued(String videoId) =>
      _player.state.current?.videoId == videoId
      ? _player.state.current
      : _player.state.queue.where((t) => t.videoId == videoId).firstOrNull;

  /// Adds [track] to the liked list, or refreshes it when it is already
  /// there. The liked revision refreshes an open liked-songs page.
  void _likeTrack(Track track) {
    final stamped = _withCachedMeta(track).copyWith(rating: RatingStatus.like);
    final videoId = stamped.videoId;
    if (_liked.any((t) => t.videoId == videoId)) {
      _setLiked(
        _liked.map((t) => t.videoId == videoId ? stamped : t).toList(),
      );
    } else {
      _setLiked([stamped, ..._liked]);
      final count = _likedCount;
      _likedCount = count == null ? null : count + 1;
    }
  }

  /// Removes [videoId] from the liked list; the liked revision refreshes an
  /// open liked-songs page.
  void _unlikeTrack(String videoId) {
    final before = _liked.length;
    _setLiked(_liked.where((t) => t.videoId != videoId).toList());
    // Only a like that was actually in the list comes off the count:
    // disliking a song that was never liked must not shrink it.
    if (_liked.length != before) {
      final count = _likedCount;
      _likedCount = count == null ? null : (count - 1).clamp(0, _intCeiling);
    }
  }

  /// Applies [rating] to the player's track, the rating cache, and every
  /// view (home rows, detail pages, playlist pages), notifying listeners.
  void _applyRating(String videoId, RatingStatus rating) {
    _player.updateTrackRating(videoId, rating);
    _rating.setCachedRating(videoId, rating);
    // Home rows keep their own track copies: restamp them from the cache
    // so the tapped like repaints everywhere, not just detail views.
    _activity = _stampKnownRatings(_activity);
    _discover = _stampKnownRatings(_discover);
    home = home.copyWith(shelves: _stampShelves(home.shelves));
  }

  /// Batch-resolves like states and track lengths for the Up Next queue
  /// and stamps them into the player state.
  ///
  /// The queue otherwise keeps whatever the row parse carried — unknown
  /// ratings, and no length at all for most sources (home shelves, album
  /// and artist pages never include one in their rows, unlike the queue
  /// panel), so liked songs never highlight and unplayed rows read
  /// without a duration until they play. Both fields come out of the
  /// *same* watch-next read per row the signed-in like-state pass already
  /// made, so lengths ride along for free.
  ///
  /// Local knowledge (rating cache, liked ids/list, learned lengths)
  /// applies instantly with zero network; only ids unknown locally go to
  /// InnerTube, and only ids still queued are applied (stale fetches land
  /// in the caches for later instead of touching a moved-on queue).
  void _stampQueueMetadata() {
    final queue = _player.state.queue;
    if (queue.isEmpty) return;
    final local = <String, RatingStatus>{};
    for (final t in queue) {
      final known = _rating.knownRating(t.videoId);
      if (known != null && known != t.rating) local[t.videoId] = known;
    }
    if (local.isNotEmpty) _player.updateTrackRatings(local);
    unawaited(_requestQueueMetadata(queue));
  }

  /// Fetches the queue rows unknown locally and stamps what still
  /// applies. The read below exists for like state, which needs a
  /// session; track lengths ride along on the same response, so this pass
  /// runs while signed in and signed-out sessions make no read at all
  /// (their rows fill from each track's stream resolve instead).
  Future<void> _requestQueueMetadata(List<Track> queue) async {
    if (!ratingsAvailable) return;
    final ids = <String>[];
    final seen = <String>{};
    for (final t in queue) {
      final id = t.videoId;
      if (id.isEmpty || !seen.add(id)) continue;
      final needsRating = _rating.knownRating(id) == null;
      final needsDuration =
          t.durationSec <= 0 &&
          !_knownDurations.containsKey(id) &&
          !_durationMisses.contains(id);
      if (needsRating || needsDuration) ids.add(id);
    }
    if (ids.isEmpty) return;
    final Map<String, ({RatingStatus rating, Map<String, int> durations})>
    reads;
    try {
      reads = await _tube.watchInfos(ids);
    } on Object catch (_) {
      return;
    }
    for (final e in reads.entries) {
      // The response lists the whole queue, so lengths for rows this pass
      // did not ask about are cached too (album/playlist plays hand over
      // their context in one read).
      _knownDurations.addAll(e.value.durations);
      if (!e.value.durations.containsKey(e.key)) _durationMisses.add(e.key);
      final rating = e.value.rating;
      if (rating != RatingStatus.unknown &&
          _trustNetworkRating(e.key, rating)) {
        _rating.setCachedRating(e.key, rating);
      }
    }
    final live = _player.state.queue.map((t) => t.videoId).toSet();
    final durations = <String, int>{};
    final ratings = <String, RatingStatus>{};
    for (final t in queue) {
      if (!live.contains(t.videoId)) continue;
      final secs = _knownDurations[t.videoId];
      if (secs != null && secs > 0 && t.durationSec <= 0) {
        durations[t.videoId] = secs;
      }
      final known = _rating.cachedRating(t.videoId);
      if (known != null && known != t.rating) ratings[t.videoId] = known;
    }
    if (durations.isNotEmpty) _player.updateTrackDurations(durations);
    if (ratings.isNotEmpty) _player.updateTrackRatings(ratings);
  }

  /// Whether [videoId] belongs to the signed-in liked tracks.
  bool _isLikedTrack(String videoId) => _liked.any((t) => t.videoId == videoId);

  /// Whether a network-fetched rating may be applied. Logged-out InnerTube
  /// reads confidently report INDIFFERENT for liked songs; those must
  /// never clobber locally known LIKE state (cache, liked ids/list).
  /// Explicit LIKE/DISLIKE always applies (it requires a real session).
  bool _trustNetworkRating(String videoId, RatingStatus fetched) =>
      _rating.trustNetworkRating(videoId, fetched);

  /// Applies locally known like-state (rating cache, then liked ids/list)
  /// onto [t]. Explicit cache entries always win, so unlikes/relikes
  /// repaint correctly even when the track object's rating is stale.
  Track _stampKnownRating(Track t) => _rating.stampKnownRating(t);

  /// Maps [_stampKnownRating] over a track list.
  List<Track> _stampKnownRatings(List<Track> tracks) =>
      _rating.stampKnownRatings(tracks);

  /// Maps [_stampKnownRating] over the song items of every home shelf.
  List<Shelf> _stampShelves(List<Shelf> shelves) =>
      _rating.stampShelves(shelves);

  List<Track> _stampLikedIds(List<Track> tracks) =>
      _rating.stampKnownRatings(tracks);

  Map<String, List<ShelfItem>> _stampSearchSections(
    Map<String, List<ShelfItem>> sections,
  ) => _rating.stampSearchSections(sections);

  /// Records the rating carried by a freshly resolved track, when the
  /// network rating may be trusted over the locally known state.
  void _recordEnrichedRating(Track track) {
    if (track.rating == RatingStatus.unknown) return;
    if (!_rating.trustNetworkRating(track.videoId, track.rating)) return;
    _rating.setCachedRating(track.videoId, track.rating);
  }

  Future<int> _fetchYtmPlayCount(String videoId) async {
    try {
      final stored = await _localCache?.loadSongRemoteCounts(videoId);
      final dbPlays = stored?.plays;
      if (dbPlays != null && dbPlays > 0) {
        _ytmPlays[videoId] = dbPlays;
        _safeNotify();

        return dbPlays;
      }
      final n = await _tube.viewCount(videoId);
      if (n > 0) {
        _ytmPlays[videoId] = n;
        _saveRemoteCounts(videoId, remotePlayCount: n);
        _safeNotify();
      }

      return n;
    } on Object catch (_) {
      return 0;
    } finally {
      // Fire-and-forget removal; the dropped future is marked handled so
      // it can't settle with an unwatched error.
      _ytmPlayJobs.remove(videoId)?.ignore();
    }
  }

  /// Stores a chain result under [key], evicting the oldest entry when the
  /// cap is reached.
  void _cacheLyrics(String key, List<LyricLine> lines, LyricsSource? source) {
    if (source == null) return;
    if (_lyricsCache.length >= lyricsCacheCap &&
        !_lyricsCache.containsKey(key)) {
      _lyricsCache.remove(_lyricsCache.keys.first);
    }
    _lyricsCache[key] = (source: source, lines: lines);
  }

  /// How good an answer is, best last: word timing with the voices told
  /// apart, then word timing, then timed lines, then plain text.
  ///
  /// The voices only count at the top. A provider that says who sings what
  /// is worth more than one that does not — but only when it can also stamp
  /// the words, because that is the only place the attribution shows: a
  /// line-synced duet cannot mark which of two voices is singing when.
  static int _lyricsRank(List<LyricLine> lines) {
    final timing = lyricTimingOf(lines).index;
    if (timing < LyricTiming.word.index) return timing;

    return timing * 2 + (lyricVoiceCount(lines) > 1 ? 1 : 0);
  }

  /// The lyrics kept beside [videoId]'s download, decoded, or null when the
  /// song is not downloaded or was kept before words were stored.
  ({LyricsSource source, List<LyricLine> lines})? _savedLyrics(String videoId) {
    final json = _downloads?.lyricsOf(videoId);
    if (json == null) return null;
    final name = json['source'];
    final source = name is String
        ? LyricsSource.values.where((s) => s.name == name).firstOrNull
        : null;
    final raw = json['lines'];
    final lines = <LyricLine>[
      if (raw is List<dynamic>)
        for (final line in raw)
          if (line is Map<String, dynamic>) LyricLine.fromJson(line),
    ];
    if (source == null || lines.isEmpty) return null;

    return (source: source, lines: List.unmodifiable(lines));
  }

  /// The chain's best answer for [track], asked without publishing it: what
  /// a download keeps so the song has its words offline.
  Future<({LyricsSource source, List<LyricLine> lines})?> _bestLyricsFor(
    Track track,
  ) async {
    ({LyricsSource source, List<LyricLine> lines})? best;
    var bestRank = -1;
    for (final source in lyricsProviders) {
      final fetch = _lyricFetchers[source];
      if (fetch == null) continue;
      var lines = const <LyricLine>[];
      try {
        lines = await fetch(track).timeout(const Duration(seconds: 35));
      } on Object catch (_) {
        continue;
      }
      if (lines.isEmpty) continue;
      lines = inSongOrder(
        withSingerNames(
          lines,
          artists: [for (final artist in track.artists) artist.name],
          title: track.title,
        ),
      );
      final rank = _lyricsRank(lines);
      if (rank <= bestRank) continue;
      best = (source: source, lines: lines);
      bestRank = rank;
      if (rank >= _lyricsTopRank) break;
    }

    return best;
  }

  /// A miss (or a failure) moves on to the next provider instead of ending
  /// the search, and so does a hit that could be bettered: word-by-word
  /// lyrics that tell two voices apart beat word-by-word lyrics that do
  /// not, which beat a timed line, which beats untimed text — with the list
  /// order deciding between two answers of the same rank. Each improvement
  /// is published as it arrives, so the tab shows a timed line while a lower
  /// provider is still being asked for the same song sung word by word.
  Future<void> _loadLyrics(String key) async {
    final gen = ++_lyricsGen;
    final cached = _lyricsCache[key];
    if (cached != null) {
      // The cache holds the chain's own winner: restoring it keeps
      // "Automatic" able to put the choice back after a pin.
      _lyricsProvidersDone = 0;
      _lyricsProvidersTotal = 0;
      _lyricsAutoSource = cached.source;
      _publishLyrics(cached.lines, cached.source);

      return;
    }
    // A downloaded song carries the chain's winner it was kept with, so its
    // words are there with no network and are not asked for again.
    final saved = _savedLyrics(key);
    if (saved != null) {
      _lyricsProvidersDone = 0;
      _lyricsProvidersTotal = 0;
      _lyricsAutoSource = saved.source;
      _publishLyrics(saved.lines, saved.source);

      return;
    }
    final activeProviders = [
      for (final source in lyricsProviders)
        if (_lyricFetchers.containsKey(source)) source,
    ];
    _lyricsLoading = true;
    _lyricsProvidersDone = 0;
    _lyricsProvidersTotal = activeProviders.length;
    _safeNotify();
    ({LyricsSource source, List<LyricLine> lines})? best;
    var bestRank = -1;
    for (final source in activeProviders) {
      final track = _player.state.current;
      if (gen != _lyricsGen || track == null || track.videoId != key) return;
      final fetch = _lyricFetchers[source];
      if (fetch == null) continue;
      var lines = const <LyricLine>[];
      var failed = false;
      try {
        // Above the 30 s each provider request allows, not below it: a slow
        // but working lookup must finish, or the tab shows the empty state
        // and repeats the whole lookup next time.
        lines = await fetch(track).timeout(const Duration(seconds: 35));
      } on Object catch (_) {
        // A provider that fails is a miss for this track; the chain goes on.
        failed = true;
      }
      if (gen != _lyricsGen) return;
      if (_player.state.current?.videoId != key) return;
      _lyricsProvidersDone++;
      if (failed || lines.isEmpty) {
        _safeNotify();
        continue;
      }
      // Providers that stamp a voice per line often leave it unnamed; the
      // track's credits can name it for the ordinary duet.
      lines = inSongOrder(
        withSingerNames(
          lines,
          artists: [for (final artist in track.artists) artist.name],
          title: track.title,
        ),
      );
      _lyricsOffers[source] = LyricsOffer(lines: lines);
      final rank = _lyricsRank(lines);
      if (rank <= bestRank) {
        _safeNotify();
        continue;
      }
      best = (source: source, lines: lines);
      bestRank = rank;
      _lyricsAutoSource = source;
      if (rank >= _lyricsTopRank) {
        _lyricsProvidersDone = 0;
        _lyricsProvidersTotal = 0;
      }
      // Show the improvement at once: a line-synced answer is already
      // useful while the providers below it are still being asked for a
      // word-synced cut of the same song.
      _publishLyrics(lines, source);
      if (rank >= _lyricsTopRank) break;
    }
    if (gen != _lyricsGen) return;
    if (_player.state.current?.videoId != key) return;
    final winner = best;
    _lyricsAsking.clear();
    _lyricsProvidersDone = 0;
    _lyricsProvidersTotal = 0;
    if (winner == null) {
      _lyrics = const [];
      _lyricsProvider = null;
      _lyricsLoading = false;
      _safeNotify();

      return;
    }
    _cacheLyrics(key, winner.lines, winner.source);
    _safeNotify();
  }

  /// Forgets the per-song choice and what was learned about it, so the next
  /// track is chosen automatically.
  void _resetLyricsChoices() {
    _lyricsOffers.clear();
    _lyricsAsking.clear();
    _lyricsAutoSource = null;
    _lyricsPinned = null;
    _lyricsProvidersDone = 0;
    _lyricsProvidersTotal = 0;
  }

  /// Publishes [lines] as the tab's lyrics, ending the loading phase.
  void _publishLyrics(List<LyricLine> lines, LyricsSource? source) {
    _lyrics = lines;
    _lyricsProvider = source;
    _lyricsLoading = false;
    _safeNotify();
  }

  /// Production lookups for the word-sync providers. Each one answers with
  /// lines or nothing; the chain treats a throw as a miss.
  Future<List<LyricLine>> _fetchBetterLyrics(Track track) => fetchBetterLyrics(
    track.artistNames(),
    track.title,
    track.album?.name ?? '',
    track.durationSec,
  );

  Future<List<LyricLine>> _fetchUnisonLyrics(Track track) => fetchUnisonLyrics(
    track.videoId,
    track.artistNames(),
    track.title,
    track.durationSec,
  );

  Future<List<LyricLine>> _fetchLyricsPlus(Track track) => fetchLyricsPlus(
    track.artistNames(),
    track.title,
    track.album?.name ?? '',
    track.durationSec,
  );

  Future<List<LyricLine>> _fetchKugou(Track track) =>
      fetchKugouLyrics(track.artistNames(), track.title, track.durationSec);

  /// The LRCLIB provider as the chain sees it: lines, plus the album name
  /// LRCLIB knows that YTM sometimes omits.
  Future<List<LyricLine>> _lrclibChainFetch(Track track) async {
    final result = await _lrclibLyrics(track);
    final album = result.album;
    if (album != null &&
        album.isNotEmpty &&
        _player.state.current?.videoId == track.videoId) {
      _player.updateTrackAlbum(track.videoId, album);
    }

    return result.lines;
  }

  /// The production LRCLIB lookup behind [_lrclibLyrics].
  Future<({List<LyricLine> lines, String? album})> _fetchLrclibLyrics(
    Track track,
  ) async {
    final result = await fetchLyricsAndAlbum(
      track.artistNames(),
      track.title,
      track.album?.name ?? '',
      track.durationSec,
    );
    // Nothing answered: report a failure so the tab is not left holding an
    // authoritative empty result for a track nobody asked about successfully.
    if (!result.ok) throw const LyricsUnavailable();

    return (lines: result.lines, album: result.album);
  }

  /// The production YouTube Music lookup behind [_ytmLyrics].
  Future<List<LyricLine>> _fetchYtmLyrics(Track track) =>
      fetchYtmLyrics(track.videoId);

  /// Records a played track at the head of recent activity so quick
  /// picks (and jump-back-in) update as you listen instead of only on
  /// library reloads. Local-only and capped; the next server history
  /// fetch replaces it wholesale. No notify here — callers notify.
  void _noteLocalHistory(Track track) {
    if (track.videoId.isEmpty) return;
    if (_activity.isNotEmpty && _activity.first.videoId == track.videoId) {
      return;
    }
    // Every new entry is a listen: quick picks ranks by this.
    final nextCount = (_playCounts[track.videoId] ?? 0) + 1;
    _playCounts = {..._playCounts, track.videoId: nextCount};
    _dirtyPlayCounts[track.videoId] = nextCount;
    _savePlayCounts();
    _activity = [
      _stampKnownRating(track),
      for (final t in _activity)
        if (t.videoId != track.videoId) t,
    ].take(_activityCap).toList();
    // Persisted too: the next library load merges these ahead of the
    // (lagging) server history instead of dropping just-played songs.
    _localRecents = [
      track,
      for (final t in _localRecents)
        if (t.videoId != track.videoId) t,
    ].take(_localRecentCap).toList();
    _saveLocalRecents();
  }

  void _onPlayerState(PlayerState s) {
    if (_config.reportPlayback) {
      // Fire-and-forget: beacons never touch UI state (see
      // _reportPlaybackProgress), so reporting can't jank playback.
      unawaited(_playback.report(s));
    }
    // New tracks entered Up Next (play, radio mix, autoplay advance):
    // stamp their like states and track lengths. Keyed on ids only so the
    // restamp's own emission doesn't retrigger; progress ticks share the
    // queue, so this is a cheap string join twice a second at most.
    final queueKey = _queueKey(s.queue);
    if (queueKey != _lastQueueKey) {
      _lastQueueKey = queueKey;
      _stampQueueMetadata();
    }
    final track = s.current;
    final key = track?.videoId;
    final prev = _lastNotified;
    _lastNotified = s;
    if (track != null && key != null && key != _lastLyricKey) {
      _lastLyricKey = key;
      _lyrics = [];
      _lyricsProvider = null;
      _resetLyricsChoices();
      _noteLocalHistory(track);
      _safeNotify();
      unawaited(_resolveCurrentMetadata(track));
      unawaited(ensureSquareCover(key));
      unawaited(_refreshPalette(_playerArtwork(track)));

      return;
    }
    if (track == null || key == null) {
      _safeNotify();

      return;
    }
    // Pure progress ticks (position polling) bump a lightweight notifier
    // that only sliders and time labels listen to, instead of rebuilding
    // the whole tree twice a second.
    if (prev != null && isProgressOnlyUpdate(prev, s)) {
      _progressTick++;
      _safeNotify();

      return;
    }
    // Volume-only changes (slider drags) get their own tick for the
    // same reason: the volume slider listens to it, nobody else pays.
    if (prev != null && isVolumeOnlyUpdate(prev, s)) {
      _volumeTick++;
      _safeNotify();

      return;
    }
    _safeNotify();
  }

  Future<void> _refreshPalette(String? url) async {
    // The newest request wins: a slow decode of the previous track's cover
    // used to land after the next one's palette and repaint the wash in
    // the wrong hue for the rest of the song.
    final gen = ++_paletteGen;
    if (url == null || url.isEmpty) {
      _coverPalette = [];
      _safeNotify();

      return;
    }
    final cached = _paletteCache[url];
    if (cached != null) {
      _coverPalette = cached;
      _paletteTick++;
      _safeNotify();

      return;
    }
    try {
      final bands = await _art.coverBandsOf(url);
      if (bands == null || _disposed || gen != _paletteGen) return;
      final colors = bands
          .map((b) => Color.fromRGBO(b.$1, b.$2, b.$3, 1))
          .toList();
      _paletteCache[url] = colors;
      _paletteTick++;
      final hold = _paletteHoldUntil;
      if (hold != null && DateTime.now().isBefore(hold)) {
        // Transition running: hold the result instead of rebuilding
        // (and starting the wash animation) mid-slide; the palette tick
        // still publishes so washes that read the cache repaint.
        _pendingPalette = colors;
        _safeNotify();

        return;
      }
      _coverPalette = colors;
      _safeNotify();
    } on Object catch (_) {}
  }

  /// Artwork URL the player UI shows for [track]: the resolved square
  /// cover when cached, else the raw frame. Tiles and palette use the
  /// same URL, so a tap reuses the bytes the list already downloaded
  /// instead of fetching the frame again.
  String? _playerArtwork(Track track) =>
      cachedSquareCover(track.videoId) ?? track.displayArtwork;

  /// Album browse id for [videoId] from the player or any library
  /// list, or null. Square-cover resolution rides it to the fetched
  /// album art when the track's own thumbs have no true square.
  String? _albumIdFor(String videoId) {
    String? linked(String? id) => (id == null || id.isEmpty) ? null : id;
    final current = _player.state.current;
    if (current?.videoId == videoId) {
      final id = linked(current?.album?.browseId);
      if (id != null) return id;
    }
    for (final list in [_player.state.queue, _liked, _activity, _discover]) {
      for (final t in list) {
        if (t.videoId == videoId) {
          final id = linked(t.album?.browseId);
          if (id != null) return id;
        }
      }
    }
    for (final shelf in home.shelves) {
      for (final item in shelf.items) {
        if (item is SongItem && item.track.videoId == videoId) {
          final id = linked(item.track.album?.browseId);
          if (id != null) return id;
        }
      }
    }

    return null;
  }

  Future<void> _resolveCurrentMetadata(Track track) async {
    final key = track.videoId;
    // Prefetch the tab's lyrics in parallel with the (slow) metadata
    // enrichment so the Lyrics tab is never waiting behind enrichTrack,
    // and the result is cached for instant re-serving on a later revisit.
    unawaited(_loadLyrics(key));
    // Paint locally known like-state first: queue copies from search,
    // radio or shelves often carry unknown ratings for liked songs, and
    // the network read below may fail while the answer is known locally.
    final known = _rating.knownRating(key);
    final playing = _player.state.current;
    if (known != null &&
        playing?.videoId == key &&
        playing?.rating == RatingStatus.unknown) {
      _player.updateTrackRating(key, known);
    }
    Track enriched = track;
    try {
      enriched = await _tube.enrichTrack(track);
    } on Object catch (_) {}
    if (_player.state.current?.videoId != key) return;
    _player.updateTrackMetadata(
      key,
      artists: enriched.artists,
      album: enriched.album,
      thumbnails: enriched.thumbnails,
      title: enriched.title,
      durationSec: enriched.durationSec,
      explicit: enriched.explicit,
    );
    final current = _player.state.current;
    if (current == null || current.videoId != key) return;
    _safeNotify();
    if (_lastRatingVideoId != key) {
      _lastRatingVideoId = key;
      if (ratingsAvailable) {
        try {
          final rating = await _tube.rating(key);
          _log.d('[rating] current $key -> $rating');
          if (rating != RatingStatus.unknown &&
              _trustNetworkRating(key, rating) &&
              _player.state.current?.videoId == key) {
            _player.updateTrackRating(key, rating);
            _rating.setCachedRating(key, rating);
          }
        } on Object catch (_) {}
      }
      // Public like count for the info panel (InnerTube stream responses
      // carry none; the watch-next response does).
      final api = _api;
      if (_player.state.current?.videoId == key) {
        try {
          final likes = await api.videoLikeCount(key);
          if (likes != null &&
              likes >= 0 &&
              _player.state.current?.videoId == key) {
            _songInfoLikes[key] = likes;
            _player.updateTrackStats(key, likes, -1);
          }
        } on Object catch (_) {}
      }
    }
  }

  /// What Go online asks for: everything a start with no network left
  /// behind. The feed shows the failure, but the profile read and the
  /// library were refused with it, and only a fresh read answers them.
  Future<void> _reloadAfterOffline() async {
    if (hasCookieSession) unawaited(_refreshAccountAfterAuth());
    unawaited(loadLibrary());
    await loadHome();
  }

  Future<void> _refreshAccountAfterAuth() async {
    try {
      final name = await _tube.accountName();
      _account = name ?? 'YouTube Music account';
    } on Object catch (_) {
      _account = 'YouTube Music account';
    }
    _safeNotify();
    try {
      final token = await _tube.fetchSessionToken();
      if (token != null) {
        final s = _tube.auth;
        _tube.auth = AuthSession(
          cookie: s.cookie,
          sapisidHash: s.sapisidHash,
          accessToken: s.accessToken,
          sessionToken: token,
        );
        await _saveAuth();
      }
    } on Object catch (_) {}
    unawaited(_refreshAvatar());
    // The feeds are started by the caller once the session is known (see
    // `main`): doing it here would hold them behind the account name and
    // the playback token, and the anonymous rows from a startup fetch
    // would be replaced by the account's a few seconds later.
    // History counts seed quick-picks ranking the same way.
    unawaited(importHistoryCounts());
    // Surface an expired saved session in the UI right away
    // instead of waiting for the first playback heartbeat.
    unawaited(_playback.refreshLoginValidity());
  }

  Future<void> _saveAuth() async {
    final s = _tube.auth;
    final cookie = s.cookie;
    if (cookie == null) return;
    await config.setCredential('cookie', cookie);
    final sapisidHash = s.sapisidHash;
    if (sapisidHash != null) {
      await config.setCredential('sapisidHash', sapisidHash);
    }
    final sessionToken = s.sessionToken;
    if (sessionToken != null) {
      await config.setCredential('sessionToken', sessionToken);
    }
  }

  Future<void> _refreshAvatar() async {
    final gen = ++_avatarGen;
    try {
      final avatar = await _api.accountAvatar();
      if (gen != _avatarGen) return;
      _accountAvatar = avatar;
      _safeNotify();
    } on Object catch (_) {}
  }

  /// Clears library rows and rating state. Shared by the sign-out
  /// paths so a partially-signed-out UI never shows the other
  /// session's leftovers as its own.
  void _clearLibraryLists() {
    ++_libraryGen;
    _setLiked([]);
    _rating.setLikedIds({});
    _rating.clearCachedRatings();
    _playlists = [];
    _activity = [];
    _discover = [];
    _recentArtists = [];
    _subscribed.clear();
    _refreshSubscribedSnapshot();
    _artists = [];
    // The liked list's own cover and count are account-shaped too: kept,
    // they would label the next account's card with this one's numbers.
    _likedCount = null;
    _likedCover = null;
    _albumInfoCache.clear();
    _artistPageCache.clear();
    _ownChannelIdLoaded = false;
    // The home feed is account-shaped too (listen again, mixes, quick
    // picks). It was left on screen for the rest of the session, and a
    // discover load still in flight could republish its rail.
    ++_discoverGen;
    home = HomeUiState();
    _libraryLoading = false;
    // No session left: reset the validity verdict so the UI
    // doesn't keep showing "expired" for a signed-out state.
    _playback.loginValid = true;
    _playback.loginCheckedAt = 0;
  }

  void _holdPaletteForTransition() {
    final transition = nowPlayingTransitionDuration;
    final until = DateTime.now().add(transition);
    _paletteHoldUntil = until;
    _paletteHoldTimer?.cancel();
    _paletteHoldTimer = Timer(
      transition + const Duration(milliseconds: 50),
      () {
        if (_paletteHoldUntil == until) _releasePaletteHold();
      },
    );
  }

  void _releasePaletteHold() {
    _paletteHoldUntil = null;
    var changed = false;
    if (_pendingPalette case final pending?) {
      _coverPalette = pending;
      _pendingPalette = null;
      _paletteTick++;
      changed = true;
    }
    if (!_nowReady) {
      _nowReady = true;
      changed = true;
    }
    if (changed) _safeNotify();
  }
}

extension _TakeIfNotEmpty on List<Track> {
  List<Track>? takeIfNotEmpty() => isEmpty ? null : this;
}

/// Statuses that mean the credentials no longer work: YouTube answers
/// both for a stale or revoked session.
const _httpUnauthorized = 401;
const _httpForbidden = 403;

/// First status of the 5xx range: YouTube Music's own trouble, which the
/// caller retries later instead of asking the user to sign in again.
const _httpServerError = 500;

/// Whether [error] means the machine has no network, as opposed to the
/// server refusing or failing: only the former is worth switching the app
/// into its offline interface for.
bool isNetworkError(Object error) {
  if (error is SocketException) return true;
  if (error is! DioException) return false;
  switch (error.type) {
    case DioExceptionType.connectionError:
    case DioExceptionType.connectionTimeout:
      return true;
    case DioExceptionType.unknown:
      return error.error is SocketException;
    default:
      return false;
  }
}

/// Maps an arbitrary failure into a short sentence suitable for the
/// home/detail/search error boxes: raw exception text ("Connection
/// reset by peer (errno 104)") is never shown verbatim to the user.
String friendlyError(Object error) {
  if (error is TimeoutException) {
    return 'Timed out — check your connection.';
  }
  if (error is DioException) {
    switch (error.type) {
      case DioExceptionType.connectionError:
      case DioExceptionType.connectionTimeout:
        return 'Could not reach the network.';
      case DioExceptionType.receiveTimeout:
      case DioExceptionType.sendTimeout:
        return 'The server took too long to respond.';
      case DioExceptionType.badResponse:
        final code = error.response?.statusCode;
        if (code == _httpUnauthorized || code == _httpForbidden) {
          return 'Sign in again to continue.';
        }
        if (code != null && code >= _httpServerError) {
          return 'YouTube Music is having trouble right now.';
        }
        return 'The request was rejected.';
      case DioExceptionType.cancel:
        return 'The request was cancelled.';
      case DioExceptionType.badCertificate:
        return 'The connection could not be secured.';
      case DioExceptionType.unknown:
        break;
      default:
        break;
    }
  }
  final text = '$error'.toLowerCase();
  if (text.contains('socketexception') || text.contains('connection refused')) {
    return 'Could not reach the network.';
  }
  if (text.contains('handshakeexception')) {
    return 'The connection could not be secured.';
  }

  return 'Something went wrong. Try again.';
}
