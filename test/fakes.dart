// Shared test fakes: a no-op [PlayerEngine] and a reusable AppState boot
// scaffold. Test files import this instead of re-declaring the same
// `_FakeEngine` (28 copies) and `_boot(...)` scaffolding (8 copies).
//
// Usage:
//   import 'fakes.dart';
//   final tube = FakeTube();
//   final state = await bootAppState(tube: tube);
//   ...
//   addTearDowns are registered inside [bootAppState].

import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/artwork/artwork_store.dart';
import 'package:nixietube/core/innertube/inner_tube.dart';
import 'package:nixietube/core/innertube/lyrics.dart';
import 'package:nixietube/core/innertube/stream_resolver.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/core/player/loudness.dart' show OutputGain;
import 'package:nixietube/core/player/player_controller.dart';
import 'package:nixietube/core/player/player_engine.dart';
import 'package:nixietube/sys/artist_logo.dart';
import 'package:nixietube/sys/sys_config.dart';
import 'package:nixietube/sys/updater.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/state/album_detail_providers.dart';
import 'package:nixietube/ui/state/app_state_provider.dart';
import 'package:nixietube/ui/state/artist_playlist_providers.dart';
import 'package:nixietube/ui/state/player_providers.dart';
import 'package:nixietube/ui/state/service_providers.dart'
    show artistLogoServiceProvider;
import 'package:nixietube/ui/theme.dart';

/// What the fake engine reports for the length of whatever is playing.
const _fakeDurationMs = 200000;

/// A no-op [PlayerEngine] suitable for widget tests that drive the
/// player through [PlayerController.playTracks] rather than real audio.
class FakeEngine implements PlayerEngine {
  @override
  Future<String?> play(String url, {String? nextUrl}) async => null;
  @override
  Future<void> setNext(String? url) async {}
  @override
  Future<void> promoteNext() async {}
  @override
  Future<void> pause() async {}
  @override
  Future<void> resume() async {}
  @override
  Future<void> stop() async {}
  @override
  Future<void> seekTo(int ms) async {}
  @override
  Future<void> setOutputGain(OutputGain gain) async {}
  @override
  int positionMs() => 0;
  @override
  int durationMs() => _fakeDurationMs;
  @override
  bool isPlaying() => false;
  @override
  Future<void> release() async {}
  @override
  void addListener(PlayerEngineListener listener) {}

  @override
  void removeListener(PlayerEngineListener listener) {}
}

/// A minimal [InnerTube] that never hits the network. Override the
/// methods a test cares about.
class FakeTube extends InnerTube {
  bool rateResult = true;
  String? lastRatedVideoId;
  RatingStatus? lastRatedRating;

  /// Play count handed to callers of [viewCount]; a null value makes
  /// the call throw, simulating a network failure.
  int? nextViewCount;
  int viewCountCalls = 0;

  @override
  Future<int> viewCount(String videoId) async {
    viewCountCalls++;
    final n = nextViewCount;
    if (n == null) throw Exception('viewCount failed');

    return n;
  }

  @override
  Future<bool> rate(String videoId, RatingStatus rating) async {
    lastRatedVideoId = videoId;
    lastRatedRating = rating;

    return rateResult;
  }

  @override
  Future<RatingStatus> rating(String videoId) async => RatingStatus.indifferent;

  @override
  Future<Track> enrichTrack(Track track) async => track;
}

/// The word-sync providers as a test sees them by default: instant misses.
final Map<LyricsSource, LyricsFetch> _silentProviders = {
  // LRCLIB and YT Music keep their own seams (`lrclibLyrics`,
  // `ytmLyrics`), which are overridden below when a test passes them.
  for (final source in LyricsSource.values)
    if (source != LyricsSource.lrclib && source != LyricsSource.ytmusic)
      source: (_) async => const <LyricLine>[],
};

/// Builds an [AppState] wired to a temp directory, registering the
/// usual teardowns, and returns it. The caller is responsible for
/// pumping whatever widget tree it needs.
Future<AppState> bootAppState({
  required InnerTube tube,
  PlayerEngine? engine,
  String? configDirPath,
  String? artDirPath,
  // Test seam: the settings file itself, for a test that boots twice
  // against one config dir (a persisted file must survive the reboot).
  String? configPath,
  Future<ResolvedStream?> Function(String id)? resolveStream,
  Future<void> Function(String url)? openUrl,
  Updater? updater,
  LrclibLyrics? lrclibLyrics,
  YtmLyrics? ytmLyrics,
  Map<LyricsSource, LyricsFetch>? lyricFetchers,
}) async {
  final dir = Directory.systemTemp.createTempSync('nt-test');
  addTearDown(() => dir.deleteSync(recursive: true));
  addTearDown(tube.close);
  final player = PlayerController(
    engine: engine ?? FakeEngine(),
    tube: tube,
    resolveStream:
        resolveStream ??
        ((id) async => ResolvedStream(url: 'https://x/$id', bitrate: 1)),
    configDirPath: configDirPath ?? dir.path,
  );
  addTearDown(player.dispose);
  final art = ArtworkStore(cacheDirPath: artDirPath ?? '${dir.path}/art');
  addTearDown(art.close);
  final navigation = NavigationController();
  final state = AppState(
    tube: tube,
    player: player,
    art: art,
    config: SysConfig(
      configPath: configPath ?? '${dir.path}/config.properties',
    ),
    openUrl: openUrl ?? ((_) async {}),
    updater: updater,
    lrclibLyrics: lrclibLyrics,
    ytmLyrics: ytmLyrics,
    // The word-sync providers answer nothing unless a test says otherwise:
    // no test may reach the network.
    lyricFetchers: {..._silentProviders, ...?lyricFetchers},
    navigation: navigation,
  );
  addTearDown(state.dispose);

  return state;
}

/// Wraps [child] in the root provider scope with the app's player
/// controller, for tests that mount the player surfaces directly: the
/// now-playing page and the bar read them, and the app's root scope
/// overrides the same provider.
Widget playerScope(AppState state, Widget child) => ProviderScope(
  overrides: [
    appStateProvider.overrideWith(() => state),
    playerControllerProvider.overrideWithValue(state.player),
  ],
  child: child,
);

/// An [ArtistLogoService] that answers empty immediately without touching the
/// network or starting rate-limit timers: widget tests never fetch wordmarks
/// unless they override it explicitly.
class SilentArtistLogoService extends ArtistLogoService {
  @override
  Future<List<ArtistLogoCandidate>> candidates(String artist) async => const [];
}

/// Hosts an artist or playlist detail page with the Riverpod overrides the
/// screen expects: the catalogue repositories, the rating service and the
/// liked-list revision all come from the app state under test.
Widget detailPageHost({
  required AppState state,
  required InnerTube tube,
  required Widget child,
  ArtistDetailRepository? artistRepository,
  PlaylistDetailRepository? playlistRepository,
  ArtistLogoService? artistLogos,
}) {
  return ProviderScope(
    // Tests expect a failed load to stay on the page for the Retry button,
    // as production does (main's root scope disables automatic retries).
    retry: (retryCount, error) => null,
    overrides: [
      artistDetailRepositoryProvider.overrideWithValue(
        artistRepository ?? ArtistDetailRepository(tube: tube),
      ),
      playlistDetailRepositoryProvider.overrideWithValue(
        playlistRepository ??
            PlaylistDetailRepository(
              tube: tube,
              library: state.api,
              likedDetail: state.likedPlaylistDetail,
              playlistRow: state.playlistRow,
            ),
      ),
      artistLogoServiceProvider.overrideWithValue(
        artistLogos ?? SilentArtistLogoService(),
      ),
      playerControllerProvider.overrideWithValue(state.player),
      appStateProvider.overrideWith(() => state),
      ratingsServiceProvider.overrideWithValue(state.rating),
    ],
    child: MaterialApp(
      theme: buildTheme(),
      home: Scaffold(
        body: child,
      ),
    ),
  );
}

/// Opens a category from the Settings index by tapping its row, so a test
/// lands on the page whose controls it is about.
Future<void> openSettingsCategory(WidgetTester tester, String title) async {
  final row = find.text(title);
  expect(row, findsOneWidget, reason: 'settings category "$title"');
  await tester.tap(row);
  await tester.pumpAndSettle();
}
