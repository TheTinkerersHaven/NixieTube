// Immutable snapshots of the app's UI state.
//
// [AppState] publishes one [AppSnapshot] on every change through Riverpod.
// Each domain snapshot below is a value the interface can select from that
// snapshot; collections keep their identity until they are replaced, so a
// change in one domain never wakes a watcher of another.

import 'dart:ui' show Color;

import 'package:flutter/foundation.dart' show listEquals, mapEquals, setEquals;
import 'package:nixietube/core/innertube/lyrics.dart'
    show LyricsOffer, LyricsSource;
import 'package:nixietube/core/models/audio_quality.dart' show AudioQuality;
import 'package:nixietube/core/models/models.dart'
    show AccountPlaylist, BrowseItem, LyricLine, Shelf, ShelfItem, Track;
import 'package:nixietube/core/player/downloads.dart' show Downloads;
import 'package:nixietube/core/player/loudness.dart' show NormalizationLevel;
import 'package:nixietube/sys/updater.dart' show UpdateInfo;
import 'package:nixietube/ui/state/navigation_state.dart' show NavEntry, Screen;
import 'package:nixietube/ui/state/search_state.dart' show SearchUiState;

/// Loaded state of the home feed.
///
/// Immutable: every update reassigns a new instance via [copyWith], so
/// `homeStateProvider.select((s) => s.home)` can detect changes by identity
/// and the home screen rebuilds only when the feed actually changes.
class HomeUiState {
  /// Creates the home state; nothing has been fetched yet.
  HomeUiState({
    this.loading = true,
    this.shelvesLoading = true,
    this.exploreLoading = true,
    this.chartsLoading = true,
    this.shelves = const [],
    this.explore = const [],
    this.country,
    this.globalTrending = const [],
    this.moods = const [],
    this.error,
  });

  /// Whether any of the three feeds is still on its way. Each one has its
  /// own flag below; this one stays true until the last lands.
  final bool loading;

  /// Whether the personalized feed (moods and the user's own rows) is
  /// still on its way.
  final bool shelvesLoading;

  /// Whether Explore's editorial shelves are still on their way.
  final bool exploreLoading;

  /// Whether the Charts preview (and the country label) is still on its
  /// way.
  final bool chartsLoading;

  /// The home's shelves, in the order they are shown.
  final List<Shelf> shelves;

  /// Stable editorial shelves from YouTube's Explore feed ("New albums
  /// & singles", "Trending", …), kept separate from the rotating
  /// personalized [shelves] so the home screen can pin fixed sections
  /// that would otherwise come and go.
  final List<Shelf> explore;

  /// Display name of the user's own country, as the Charts feed labels
  /// it; null when unknown, in which case the country trending row
  /// drops the name.
  final String? country;

  /// Preview of YouTube's worldwide music chart (the Charts feed's
  /// "Trending globally" row), empty while loading or when the feed is
  /// unavailable.
  final List<Track> globalTrending;

  /// Mood filter chips from the feed's chip cloud (feed order, no
  /// hardcoding). Empty while loading or when the feed has none, in
  /// which case the chips row hides.
  final List<String> moods;

  /// Why the last home refresh failed, when it did.
  final String? error;

  static const _unset = Object();

  /// Returns a copy with the given fields replaced.
  HomeUiState copyWith({
    bool? loading,
    bool? shelvesLoading,
    bool? exploreLoading,
    bool? chartsLoading,
    List<Shelf>? shelves,
    List<Shelf>? explore,
    String? country,
    List<Track>? globalTrending,
    List<String>? moods,
    Object? error = _unset,
  }) {
    return HomeUiState(
      loading: loading ?? this.loading,
      shelvesLoading: shelvesLoading ?? this.shelvesLoading,
      exploreLoading: exploreLoading ?? this.exploreLoading,
      chartsLoading: chartsLoading ?? this.chartsLoading,
      shelves: shelves ?? this.shelves,
      explore: explore ?? this.explore,
      country: country ?? this.country,
      globalTrending: globalTrending ?? this.globalTrending,
      moods: moods ?? this.moods,
      // `error` may be cleared explicitly (set to null).
      error: identical(error, _unset) ? this.error : error as String?,
    );
  }
}

/// The settings snapshot: every field of the mutable configuration that the
/// interface reads.
typedef ConfigSnapshot = ({
  AudioQuality audioQuality,
  bool audioCacheEnabled,
  int audioCacheMb,
  int audioDownloadAhead,
  bool seamlessPlayback,
  int trackGapMs,
  int audioAttenuationDb,
  bool loudnessNormalization,
  NormalizationLevel normalizationLevel,
  bool showArtistLogos,
  bool spotifyCanvasEnabled,
  bool spotifyConnected,
  String spotifyCanvasHash,
  String spotifyRemoteConfigUrl,
  bool haptics,
  bool highContrast,
  bool reducedMotion,
  bool underlineLinks,
  String lyricsProviders,
  String themeSource,
  int themeSeedColor,
  int? themePrimaryOverride,
  int? themeSecondaryOverride,
  int? themeTertiaryOverride,
  int? themeSurfaceOverride,
  int? themeSystemPrimary,
  bool reportPlayback,
  String shareTemplate,
  bool lastfmEnabled,
  String lastfmApiKey,
  String lastfmSecret,
  String lastfmSessionKey,
  String lastfmUsername,
  bool listenbrainzEnabled,
  String listenbrainzToken,
  bool mprisEnabled,
  bool discordEnabled,
  String discordAppId,
  String discordStatusText,
  int discordPauseHideMinutes,
});

/// The session and account snapshot the shell and settings read.
typedef AccountSnapshot = ({
  String? account,
  String? accountAvatar,
  bool hasCookieSession,
  bool loginValid,
  bool loginBusy,
  String? loginDetail,
  bool authLoaded,
  bool libraryAvailable,
  bool signedIn,
});

/// The account library lists and their loading flags.
typedef LibrarySnapshot = ({
  List<AccountPlaylist> playlists,
  List<Track> liked,
  List<BrowseItem> artists,
  List<BrowseItem> recentArtists,
  bool libraryLoading,
  String? likedLoadNote,
});

/// The home feed and the personalization inputs that rank it.
typedef HomeSnapshot = ({
  HomeUiState home,
  List<Track> activity,
  Map<String, int> playCounts,
  List<Track> historyTracks,
  List<Track> discover,
  bool discoverLoading,
  bool quickPicksLoading,
  List<ShelfItem> pinnedPicks,
  List<Track> localRecents,
});

/// The update check and banner state.
typedef UpdatesSnapshot = ({
  UpdateInfo? info,
  bool checking,
  bool checked,
  bool applying,
  bool applied,
  bool failed,
  bool bannerDismissed,
  bool focusAppUpdates,
});

/// Shell-wide flags and the one-shot message slot.
typedef AppShellSnapshot = ({
  bool needsOnboarding,
  bool offline,
  bool audioBackendUnavailable,
  bool sessionBannerDismissed,
  String? transientMessage,
  Downloads? downloads,
});

/// The Now Playing overlay's flags, palette and remembered tab.
typedef NowPlayingUiSnapshot = ({
  bool nowOpen,
  bool nowReady,
  bool lyricsFull,
  bool lyricsSheetPending,
  int nowPlayingTabIndex,
  Duration nowPlayingTransitionDuration,
  List<Color> coverPalette,
});

/// The current track's lyrics, loading state and pinned source.
typedef LyricsSnapshot = ({
  List<LyricLine> lyrics,
  bool lyricsLoading,
  LyricsSource? lyricsProvider,
  int lyricsProvidersDone,
  int lyricsProvidersTotal,
});

/// The playlist picker dialog's track and per-playlist membership state.
typedef PlaylistDialogSnapshot = ({
  Track? track,
  Map<String, bool> membership,
  bool loading,
  String? error,
});

/// The artwork cache and square-cover generation counters.
typedef ArtworkTicks = ({int cache, int squareCover});

/// The navigation stack, as one immutable value.
class NavigationSnapshot {
  /// Creates a snapshot of the current stack.
  const NavigationSnapshot({
    required this.screen,
    required this.detailItem,
    required this.parentScreen,
    required this.canGoBack,
    required this.pages,
  });

  /// The current screen.
  final Screen screen;

  /// The detail item being displayed, null outside detail screens.
  final BrowseItem? detailItem;

  /// The most recent top-level destination below the current pushed
  /// screen, or null at a root destination.
  final Screen? parentScreen;

  /// Whether the user can navigate back.
  final bool canGoBack;

  /// The stack, oldest first, as an immutable snapshot.
  final List<NavEntry> pages;

  @override
  bool operator ==(Object other) =>
      other is NavigationSnapshot &&
      other.screen == screen &&
      identical(other.detailItem, detailItem) &&
      other.parentScreen == parentScreen &&
      other.canGoBack == canGoBack &&
      identical(other.pages, pages);

  @override
  int get hashCode => Object.hash(
    screen,
    detailItem,
    parentScreen,
    canGoBack,
    pages,
  );
}

/// The search screen's query, results, suggestions and history.
class SearchSnapshot {
  /// Creates a snapshot of the search state.
  const SearchSnapshot({
    required this.search,
    required this.searchSuggestions,
    required this.searchHistory,
  });

  /// The current search state.
  final SearchUiState search;

  /// Live autocomplete suggestions for the query being typed.
  final List<String> searchSuggestions;

  /// The recorded search queries, newest first.
  final List<String> searchHistory;

  @override
  bool operator ==(Object other) =>
      other is SearchSnapshot &&
      identical(other.search, search) &&
      identical(other.searchSuggestions, searchSuggestions) &&
      identical(other.searchHistory, searchHistory);

  @override
  int get hashCode => Object.hash(search, searchSuggestions, searchHistory);
}

/// What the lyrics-providers sheet reads: every offer, the set still being
/// asked, the enabled order and the pinned/auto choices.
///
/// It is a value object compared by content, so rebuilding it on a progress
/// tick (the app snapshot carries one) leaves the dialog un-built: only a
/// real change in these fields notifies its listeners.
class LyricsUiState {
  /// Creates the sheet's view of the chain.
  const LyricsUiState({
    required this.offers,
    required this.asking,
    required this.providers,
    required this.pinned,
    required this.autoSource,
  });

  /// What each provider has for the current track, keyed by source.
  final Map<LyricsSource, LyricsOffer> offers;

  /// The sources still being asked.
  final Set<LyricsSource> asking;

  /// The enabled chain, in priority order.
  final List<LyricsSource> providers;

  /// The user's pin for this song, or null while automatic.
  final LyricsSource? pinned;

  /// What the chain itself chose for this song.
  final LyricsSource? autoSource;

  @override
  bool operator ==(Object other) =>
      other is LyricsUiState &&
      mapEquals(offers, other.offers) &&
      setEquals(asking, other.asking) &&
      listEquals(providers, other.providers) &&
      pinned == other.pinned &&
      autoSource == other.autoSource;

  @override
  int get hashCode {
    final entries = offers.keys.toList()
      ..sort((a, b) => a.index.compareTo(b.index));
    final sources = asking.toList()..sort((a, b) => a.index.compareTo(b.index));
    final hash = <int>[
      offers.length,
      asking.length,
      providers.length,
      pinned?.index ?? -1,
      autoSource?.index ?? -1,
    ];
    for (final source in entries) {
      hash.add(source.index);
      hash.add(offers[source]?.lines.length ?? 0);
    }
    for (final source in sources) {
      hash.add(source.index);
    }
    for (final source in providers) {
      hash.add(source.index);
    }

    return Object.hashAll(hash);
  }
}

/// Everything the interface reads from the app state in one published value.
typedef AppSnapshot = ({
  ConfigSnapshot config,
  AccountSnapshot account,
  LibrarySnapshot library,
  HomeSnapshot home,
  UpdatesSnapshot updates,
  AppShellSnapshot shell,
  NowPlayingUiSnapshot nowPlaying,
  LyricsSnapshot lyrics,
  LyricsUiState lyricsUi,
  PlaylistDialogSnapshot playlistDialog,
  NavigationSnapshot navigation,
  SearchSnapshot search,
  Set<String> subscribedChannels,
  ArtworkTicks artworkTicks,
  int paletteTick,
  int progressTick,
  int volumeTick,
  int likedRevision,
  int playlistRevision,
});
