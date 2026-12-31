// Phone-width shell: bottom navigation replaces the desktop rail.

import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:m3e_core/m3e_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/artwork/artwork_store.dart';
import 'package:nixietube/core/innertube/inner_tube.dart';
import 'package:nixietube/core/innertube/stream_resolver.dart'
    show ResolvedStream;
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/core/player/player_controller.dart';
import 'package:nixietube/main.dart';
import 'package:nixietube/sys/discord.dart';
import 'package:nixietube/sys/lastfm.dart';
import 'package:nixietube/sys/mpris.dart';
import 'package:nixietube/sys/sys_config.dart';
import 'package:nixietube/ui/app_shell_desktop.dart';
import 'package:nixietube/ui/app_shell_mobile.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/screens/artist_playlist_detail_screen.dart';
import 'package:nixietube/ui/screens/now_playing_desktop.dart';
import 'package:nixietube/ui/screens/now_playing_mobile.dart';
import 'package:nixietube/ui/screens/now_playing_screen.dart';
import 'package:nixietube/ui/state/album_detail_providers.dart';
import 'package:nixietube/ui/state/app_state_provider.dart';
import 'package:nixietube/ui/state/artist_playlist_providers.dart';
import 'package:nixietube/ui/state/player_providers.dart'
    show playerControllerProvider;
import 'package:nixietube/ui/state/service_providers.dart'
    show artistLogoServiceProvider;
import 'package:nixietube/ui/theme.dart';
import 'package:nixietube/ui/widgets/album_panel.dart';
import 'package:nixietube/ui/widgets/album_panel_desktop.dart';
import 'package:nixietube/ui/widgets/album_panel_mobile.dart';
import 'package:nixietube/ui/widgets/player_bar_mobile.dart';

import 'fakes.dart';

/// Layout fixtures: the sort control is a compact 32dp pill on the right of
/// the header, the hero's cover is a 120dp square rounded to 12dp, and the
/// artist hero's back button clears a 24dp status bar.
const _sortChipHeight = 32;
const _rightEdgePx = 300;
const _heroArtSize = 120;
const _heroArtRadius = 12;
const _statusBarHeight = 24;

void main() {
  testWidgets(
    'phone layout swaps the rail for a bottom bar and uses mobile shell',
    (tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(() => tester.view.resetPhysicalSize);

      final dir = Directory.systemTemp.createTempSync('nt-mobile-test');
      addTearDown(() => dir.deleteSync(recursive: true));
      final tube = InnerTube();
      addTearDown(tube.close);
      final player = PlayerController(
        engine: FakeEngine(),
        tube: tube,
        configDirPath: dir.path,
      );
      addTearDown(player.dispose);
      final art = ArtworkStore(cacheDirPath: '${dir.path}/art');
      addTearDown(art.close);
      final state = AppState(
        tube: tube,
        player: player,
        art: art,
        config: SysConfig(configPath: '${dir.path}/config.properties'),
        openUrl: (_) async {},
      );
      addTearDown(state.dispose);
      final mpris = MprisService(controller: player);
      addTearDown(mpris.dispose);
      final DiscordPresenceBase discord = DiscordPresence();
      addTearDown(discord.dispose);
      final lastfm = LastFmService(config: state.config);
      addTearDown(lastfm.dispose);

      await tester.pumpWidget(
        playerScope(
          state,
          NixieTubeApp(
            mpris: mpris,
            discord: discord,
            lastfm: lastfm,
          ),
        ),
      );
      await tester.pump();
      final semantics = tester.ensureSemantics();
      await tester.pump();

      expect(find.byType(AppShellMobile), findsOneWidget);
      expect(find.byType(AppShellDesktop), findsNothing);
      expect(find.byType(NavigationBar), findsOneWidget);
      final navClip = tester.widget<ClipRRect>(
        find
            .ancestor(
              of: find.byType(NavigationBar),
              matching: find.byType(ClipRRect),
            )
            .first,
      );
      expect(
        navClip.borderRadius,
        const BorderRadius.vertical(
          top: Radius.circular(ExpressiveCorners.largeIncreased),
        ),
      );
      expect(find.byType(NavigationRail), findsNothing);
      expect(find.byType(PlayerBarMobile), findsOneWidget);
      expect(find.byTooltip('Settings'), findsNothing);

      state.go(Screen.settings);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.drag(
        find.byType(SingleChildScrollView),
        const Offset(0, -600),
      );
      await tester.pump();
      semantics.dispose();
    },
  );

  testWidgets('phone layout swaps album panel to mobile stacked view', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(() => tester.view.resetPhysicalSize);

    final dir = Directory.systemTemp.createTempSync('nt-mobile-panel-test');
    addTearDown(() => dir.deleteSync(recursive: true));
    final tube = InnerTube();
    addTearDown(tube.close);
    final player = PlayerController(
      engine: FakeEngine(),
      tube: tube,
      configDirPath: dir.path,
    );
    addTearDown(player.dispose);
    final art = ArtworkStore(cacheDirPath: '${dir.path}/art');
    addTearDown(art.close);
    final state = AppState(
      tube: tube,
      player: player,
      art: art,
      config: SysConfig(configPath: '${dir.path}/config.properties'),
      openUrl: (_) async {},
    );
    addTearDown(state.dispose);

    await tester.pumpWidget(
      playerScope(
        state,
        const MaterialApp(
          home: Scaffold(
            body: AlbumPlaylistView(
              title: 'Test Album',
              subtitle: '2026',
              description: 'A test album description.',
              art: null,
              owner: null,
              tracks: [
                Track(videoId: 'v1', title: 'Song 1', durationSec: 180),
                Track(videoId: 'v2', title: 'Song 2', durationSec: 200),
              ],
              numbered: true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(AlbumPlaylistViewMobile), findsOneWidget);
    expect(find.byType(AlbumPlaylistViewDesktop), findsNothing);
    expect(find.text('Test Album'), findsOneWidget);
    expect(find.text('Song 1'), findsOneWidget);
    // The sort control is one compact pill chip on the right of the
    // tracklist header row; picking an option from its menu updates
    // the label.
    final trigger = tester.getRect(
      find.byWidgetPredicate((w) => w is M3EPopupMenuButton<int>),
    );
    expect(trigger.height, closeTo(_sortChipHeight, 1));
    expect(trigger.right, greaterThan(_rightEdgePx));
    await tester.tap(find.text('Sort: Default'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Title'));
    await tester.pumpAndSettle();
    expect(find.text('Sort: Title'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'opening an album or playlist on a phone shows a horizontal header card',
    (tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(() => tester.view.resetPhysicalSize);

      final dir = Directory.systemTemp.createTempSync('nt-mobile-plcard-test');
      addTearDown(() => dir.deleteSync(recursive: true));
      final tube = InnerTube();
      addTearDown(tube.close);
      final player = PlayerController(
        engine: FakeEngine(),
        tube: tube,
        configDirPath: dir.path,
      );
      addTearDown(player.dispose);
      final art = ArtworkStore(cacheDirPath: '${dir.path}/art');
      addTearDown(art.close);
      final state = AppState(
        tube: tube,
        player: player,
        art: art,
        config: SysConfig(configPath: '${dir.path}/config.properties'),
        openUrl: (_) async {},
      );
      addTearDown(state.dispose);

      Widget panel() => playerScope(
        state,
        const MaterialApp(
          home: Scaffold(
            body: AlbumPlaylistView(
              title: 'My Playlist',
              subtitle: '',
              description: '',
              art: null,
              owner: ArtistRef('Some Artist'),
              tracks: [
                Track(videoId: 'a', title: 'Song A', durationSec: 60),
                Track(videoId: 'b', title: 'Song B', durationSec: 120),
              ],
              numbered: false,
            ),
          ),
        ),
      );

      // Albums and playlists alike open with one glass hero card: a 20dp
      // radius translucent card with a hairline border, a 120dp cover
      // rounded to 12dp padded in on the left, and name/artist/meta to
      // its right (the glass fill + border of the Now Playing bar).
      await tester.pumpWidget(panel());
      await tester.pumpAndSettle();
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is PlaylistArt &&
              w.size == _heroArtSize &&
              w.radius == _heroArtRadius,
        ),
        findsOneWidget,
      );
      expect(
        find.byWidgetPredicate((w) {
          if (w is! Container) return false;
          final decoration = w.decoration;

          return decoration is BoxDecoration &&
              decoration.borderRadius ==
                  const BorderRadius.all(Radius.circular(20)) &&
              decoration.border != null;
        }),
        findsOneWidget,
      );
      expect(find.text('My Playlist'), findsOneWidget);
      expect(find.text('Some Artist'), findsOneWidget);
      expect(find.text('Playlist • 2 songs • 3:00'), findsOneWidget);
      expect(find.text('2 songs'), findsOneWidget); // tracklist header count
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('phone layout swaps Now Playing to mobile view', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(() => tester.view.resetPhysicalSize);

    final dir = Directory.systemTemp.createTempSync('nt-mobile-now-test');
    addTearDown(() => dir.deleteSync(recursive: true));
    final tube = FakeTube();
    final player = PlayerController(
      engine: FakeEngine(),
      tube: tube,
      resolveStream: (id) async =>
          ResolvedStream(url: 'https://x/$id', bitrate: 1),
      configDirPath: dir.path,
    );
    final art = ArtworkStore(cacheDirPath: '${dir.path}/art');
    addTearDown(art.close);
    final state = AppState(
      tube: tube,
      player: player,
      art: art,
      config: SysConfig(configPath: '${dir.path}/config.properties'),
      openUrl: (_) async {},
    );
    addTearDown(state.dispose);

    player.playTracks([
      const Track(
        videoId: 'np1',
        title: 'Now Playing Song',
        artists: [ArtistRef('Test Artist')],
        durationSec: 210,
      ),
    ]);

    await tester.pumpWidget(
      playerScope(
        state,
        const MaterialApp(
          home: Scaffold(
            body: NowPlayingScreen(),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.byType(NowPlayingMobile), findsOneWidget);
    expect(find.byType(NowPlayingDesktop), findsNothing);
    expect(find.text('PLAYING FROM'), findsOneWidget);
    expect(find.text('Up next'), findsOneWidget);
    expect(find.text('Lyrics'), findsOneWidget);
    expect(find.byTooltip('Info'), findsOneWidget);
    expect(find.text('Now Playing Song'), findsOneWidget);
    expect(find.text('Test Artist'), findsOneWidget);

    player.dispose();
    await tester.pump();
  });

  testWidgets('widening past the phone breakpoint closes the sheet', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(() => tester.view.resetPhysicalSize);

    final dir = Directory.systemTemp.createTempSync('nt-mobile-sheet-test');
    addTearDown(() => dir.deleteSync(recursive: true));
    final tube = FakeTube();
    final player = PlayerController(
      engine: FakeEngine(),
      tube: tube,
      resolveStream: (id) async =>
          ResolvedStream(url: 'https://x/$id', bitrate: 1),
      configDirPath: dir.path,
    );
    final art = ArtworkStore(cacheDirPath: '${dir.path}/art');
    addTearDown(art.close);
    final state = AppState(
      tube: tube,
      player: player,
      art: art,
      config: SysConfig(configPath: '${dir.path}/config.properties'),
      openUrl: (_) async {},
    );
    addTearDown(state.dispose);

    player.playTracks([
      const Track(
        videoId: 'np1',
        title: 'Now Playing Song',
        artists: [ArtistRef('Test Artist')],
        durationSec: 210,
      ),
    ]);
    state.openNow();

    // The player scope wraps the app, as it does in main: a sheet is a
    // route of the root navigator, outside the home subtree that hosts it,
    // and the mobile page's seek bar reads the player providers.
    await tester.pumpWidget(
      playerScope(
        state,
        const MaterialApp(home: Scaffold(body: NowPlayingScreen())),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(NowPlayingMobile), findsOneWidget);

    // The sheet the phone view opens for its tabs.
    await tester.tap(find.text('Up next'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(TabBar), findsOneWidget);

    // Widening the window swaps in the desktop view, which has no sheet:
    // the phone's must not stay up over it.
    tester.view.physicalSize = const Size(1400, 900);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(NowPlayingDesktop), findsOneWidget);
    expect(find.byType(TabBar), findsNothing);

    player.dispose();
    await tester.pump();
  });

  testWidgets(
    'phone settings opens with a back button and hides desktop rows',
    (tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(() => tester.view.resetPhysicalSize);

      final dir = Directory.systemTemp.createTempSync(
        'nt-mobile-settings-test',
      );
      addTearDown(() => dir.deleteSync(recursive: true));
      final tube = InnerTube();
      addTearDown(tube.close);
      final player = PlayerController(
        engine: FakeEngine(),
        tube: tube,
        configDirPath: dir.path,
      );
      addTearDown(player.dispose);
      final art = ArtworkStore(cacheDirPath: '${dir.path}/art');
      addTearDown(art.close);
      final state = AppState(
        tube: tube,
        player: player,
        art: art,
        config: SysConfig(configPath: '${dir.path}/config.properties'),
        openUrl: (_) async {},
      );
      addTearDown(state.dispose);
      final mpris = MprisService(controller: player, supported: false);
      addTearDown(mpris.dispose);
      final DiscordPresenceBase discord = DiscordPresence();
      addTearDown(discord.dispose);
      final lastfm = LastFmService(config: state.config);
      addTearDown(lastfm.dispose);

      await tester.pumpWidget(
        playerScope(
          state,
          NixieTubeApp(
            mpris: mpris,
            discord: discord,
            lastfm: lastfm,
          ),
        ),
      );
      await tester.pump();

      state.go(Screen.library);
      await tester.pump();
      state.go(Screen.settings);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // The first screen is the category index: one row per category.
      expect(find.text('Settings'), findsOneWidget);
      expect(find.byTooltip('Back'), findsOneWidget);
      expect(tester.takeException(), isNull);
      expect(find.text('Accounts'), findsOneWidget);
      expect(find.text('Connections'), findsOneWidget);
      // Controls live behind their category, not on the index.
      expect(find.text('Scrobble to Last.fm'), findsNothing);

      // One page for every connection. A phone has no session bus, so
      // the MPRIS row is gone.
      await openSettingsCategory(tester, 'Connections');
      expect(find.text('MPRIS (media keys, playerctl)'), findsNothing);
      expect(find.text('Discord Rich Presence'), findsOneWidget);

      // The back gesture leaves the page for the index, not Settings.
      await tester.binding.handlePopRoute();
      // The back press resolves through the navigator (the settings page
      // refuses the pop and closes its category instead), so it lands a
      // frame later; then the page dissolves over its cross-fade.
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(find.text('Settings'), findsOneWidget);
      expect(find.text('Accounts'), findsOneWidget);

      // The scrobblers sit on that same page, each a single named row
      // with no separate service heading.
      await openSettingsCategory(tester, 'Connections');
      expect(find.text('Scrobble to Last.fm'), findsOneWidget);
      expect(find.text('Scrobble to ListenBrainz'), findsOneWidget);
      expect(find.text('Last.fm'), findsNothing);
      expect(find.text('ListenBrainz'), findsNothing);

      // The page's own back button returns to the index too.
      await tester.tap(find.byTooltip('Back'));
      await tester.pump();
      expect(find.text('Accounts'), findsOneWidget);

      // Settings belongs to the library tab it was opened from.
      final nav = tester.widget<NavigationBar>(find.byType(NavigationBar));
      expect(nav.selectedIndex, 2);

      // The Android back gesture pops the in-app stack instead of
      // leaving the app from Settings.
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(state.screen, Screen.library);

      // The title bar's back button does the same.
      state.go(Screen.settings);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byTooltip('Back'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(state.screen, Screen.library);
    },
  );

  testWidgets('desktop settings keeps its title and integration rows', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(() => tester.view.resetPhysicalSize);

    final dir = Directory.systemTemp.createTempSync('nt-desktop-settings-test');
    addTearDown(() => dir.deleteSync(recursive: true));
    final tube = InnerTube();
    addTearDown(tube.close);
    final player = PlayerController(
      engine: FakeEngine(),
      tube: tube,
      configDirPath: dir.path,
    );
    addTearDown(player.dispose);
    final art = ArtworkStore(cacheDirPath: '${dir.path}/art');
    addTearDown(art.close);
    final state = AppState(
      tube: tube,
      player: player,
      art: art,
      config: SysConfig(configPath: '${dir.path}/config.properties'),
      openUrl: (_) async {},
    );
    addTearDown(state.dispose);
    final mpris = MprisService(controller: player);
    addTearDown(mpris.dispose);
    final DiscordPresenceBase discord = DiscordPresence();
    addTearDown(discord.dispose);
    final lastfm = LastFmService(config: state.config);
    addTearDown(lastfm.dispose);

    await tester.pumpWidget(
      playerScope(
        state,
        NixieTubeApp(
          mpris: mpris,
          discord: discord,
          lastfm: lastfm,
        ),
      ),
    );
    await tester.pump();

    state.go(Screen.settings);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Settings'), findsOneWidget);
    expect(find.byTooltip('Back'), findsNothing);
    // Desktop keeps the MPRIS row, at the top of the connections page.
    await openSettingsCategory(tester, 'Connections');
    expect(find.text('MPRIS (media keys, playerctl)'), findsOneWidget);
  });

  testWidgets('phone artist page keeps its back button below the status bar', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(() => tester.view.resetPhysicalSize);

    final dir = Directory.systemTemp.createTempSync('nt-mobile-artist-test');
    addTearDown(() => dir.deleteSync(recursive: true));
    final tube = InnerTube();
    addTearDown(tube.close);
    final player = PlayerController(
      engine: FakeEngine(),
      tube: tube,
      configDirPath: dir.path,
    );
    addTearDown(player.dispose);
    final art = ArtworkStore(cacheDirPath: '${dir.path}/art');
    addTearDown(art.close);
    final state = AppState(
      tube: tube,
      player: player,
      art: art,
      config: SysConfig(configPath: '${dir.path}/config.properties'),
      openUrl: (_) async {},
    );
    addTearDown(state.dispose);
    const item = BrowseItem(
      title: 'Test Artist',
      subtitle: 'Artist',
      browseId: 'UCtest',
      thumbnails: [],
    );
    const artist = ArtistDetail(
      name: 'Test Artist',
      description: '',
      thumbnails: [],
      topSongs: [],
      albums: [],
    );
    final artistRepository = ArtistDetailRepository(
      tube: tube,
      loader: (_, _) async => artist,
    );
    final playlistRepository = PlaylistDetailRepository(
      tube: tube,
      library: state.api,
      likedDetail: state.likedPlaylistDetail,
      playlistRow: state.playlistRow,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appStateProvider.overrideWith(() => state),
          playerControllerProvider.overrideWithValue(state.player),
          artistDetailRepositoryProvider.overrideWithValue(
            artistRepository,
          ),
          playlistDetailRepositoryProvider.overrideWithValue(
            playlistRepository,
          ),
          artistLogoServiceProvider.overrideWithValue(
            SilentArtistLogoService(),
          ),
          ratingsServiceProvider.overrideWithValue(state.rating),
        ],
        child: MaterialApp(
          theme: buildTheme(),
          home: const MediaQuery(
            data: MediaQueryData(
              size: Size(400, 800),
              padding: EdgeInsets.only(top: 24),
              viewPadding: EdgeInsets.only(top: 24),
            ),
            child: Scaffold(
              body: ArtistPlaylistDetailScreen(item: item),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    // The artist hero spans the status bar, so its back button has to be
    // pushed below it explicitly.
    final back = tester.getRect(find.byTooltip('Back'));
    expect(back.top, greaterThanOrEqualTo(_statusBarHeight));
  });
}
