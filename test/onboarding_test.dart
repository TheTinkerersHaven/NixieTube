// The first-run setup: it shows on the first start, walks through
// welcome, sign-in and personalization, and is skipped for good once
// the user is through it.

import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:m3e_core/m3e_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/artwork/artwork_store.dart';
import 'package:nixietube/core/innertube/account_library.dart';
import 'package:nixietube/core/innertube/auth_session.dart';
import 'package:nixietube/core/innertube/inner_tube.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/core/player/player_controller.dart';
import 'package:nixietube/sys/discord.dart';
import 'package:nixietube/sys/lastfm.dart';
import 'package:nixietube/sys/mpris.dart';
import 'package:nixietube/sys/sys_config.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/screens/onboarding_screen.dart';
import 'package:nixietube/ui/screens/settings_screen.dart';
import 'package:nixietube/ui/state/app_state_provider.dart';
import 'package:nixietube/ui/state/service_providers.dart';

import 'fakes.dart';

/// A tube that answers the feeds at once, so a test that ends the setup does
/// not reach the network for the rows it starts.
class _QuietTube extends InnerTube {
  /// How many home feeds were started. [AppState.loadHome] is the only
  /// caller of [explore], so this counts loads without a Discover build
  /// (which asks for [home] again) inflating it.
  int feedLoads = 0;

  @override
  Future<({List<Shelf> shelves, List<String> moods})> home() async =>
      (shelves: <Shelf>[], moods: <String>[]);

  @override
  Future<List<Shelf>> explore() async {
    feedLoads++;

    return const [];
  }

  @override
  Future<({String? country, List<Track> tracks})> charts() async =>
      (country: null, tracks: <Track>[]);

  @override
  Future<List<Thumbnail>> playlistArtwork(
    String browseId, {
    String? params,
  }) async => const [];
}

/// A library double with nothing in it: the setup's end reads the library,
/// and no test may go to the network for it.
class _EmptyLibrary extends AccountLibrary {
  @override
  Future<List<AccountPlaylist>?> playlists() async => const [];

  @override
  Future<List<Track>?> recentActivity({int max = 30}) async => const [];

  @override
  Future<List<BrowseItem>?> subscriptions({int max = 50}) async => const [];

  @override
  Future<List<Track>?> likedVideos({int max = 2000}) async => const [];
}

Future<AppState> _boot() async {
  final dir = Directory.systemTemp.createTempSync('nt-onboarding');
  addTearDown(() => dir.deleteSync(recursive: true));
  final tube = _QuietTube();
  addTearDown(tube.close);
  final player = PlayerController(engine: FakeEngine(), tube: tube);
  addTearDown(player.dispose);
  final art = ArtworkStore(cacheDirPath: '${dir.path}/art');
  addTearDown(art.close);
  final state = AppState(
    tube: tube,
    player: player,
    art: art,
    config: SysConfig(configPath: '${dir.path}/config.properties'),
    openUrl: (_) async {},
  )..libraryOverride = _EmptyLibrary();
  addTearDown(state.dispose);
  // The session is read asynchronously at startup; the setup waits for
  // it before deciding.
  await state.loadAuth();

  return state;
}

Future<void> _pump(WidgetTester tester, AppState state) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [appStateProvider.overrideWith(() => state)],
      child: const MaterialApp(
        home: Scaffold(body: OnboardingScreen()),
      ),
    ),
  );
  await tester.pump();
}

/// Scrolling the setup button into view: at most this many wheel-sized
/// drags, stopping once its bottom clears the window by the margin.
const _maxScrollTries = 20;
const _foldMarginPx = 8;

void main() {
  testWidgets('walks through the steps and finishes', (tester) async {
    final state = await _boot();
    // A fresh install has to go through the setup.
    expect(state.needsOnboarding, isTrue);

    await _pump(tester, state);
    expect(find.text('Welcome to NixieTube'), findsOneWidget);

    await tester.tapAt(tester.getCenter(find.text('Next')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Sign in to your account'), findsOneWidget);

    await tester.tapAt(tester.getCenter(find.text('Next')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Make it yours'), findsOneWidget);

    await tester.tapAt(tester.getCenter(find.text('Start listening')));
    await tester.pump();
    expect(state.needsOnboarding, isFalse);
  });

  testWidgets('skipping ends the setup too', (tester) async {
    final state = await _boot();
    await _pump(tester, state);

    await tester.tapAt(tester.getCenter(find.text('Skip setup')));
    await tester.pump();
    expect(state.needsOnboarding, isFalse);
  });

  test('a signed-in account has nothing to set up', () async {
    final state = await _boot();
    // An account that is already signed in never sees the setup.
    state.tube.auth = const AuthSession(cookie: 'SAPISID=abc');
    expect(state.hasCookieSession, isTrue);
    expect(state.needsOnboarding, isFalse);
  });

  test('the setup can be run again on request', () async {
    final state = await _boot();
    // A signed-in account is done with the setup...
    state.tube.auth = const AuthSession(cookie: 'SAPISID=abc');
    state.completeOnboarding();
    expect(state.needsOnboarding, isFalse);

    // ...but it can be put back for a walkthrough.
    state.restartOnboarding();
    expect(state.needsOnboarding, isTrue);
    state.completeOnboarding();
    expect(state.needsOnboarding, isFalse);
  });

  test('the feeds wait for the setup, then start once', () async {
    final state = await _boot();
    final tube = state.tube as _QuietTube;
    expect(state.needsOnboarding, isTrue);

    // Nothing is fetched while the setup covers the window...
    state.startFeeds();
    await pumpEventQueue();
    expect(tube.feedLoads, 0);

    // ...and finishing it starts the feeds against the session it left.
    state.completeOnboarding();
    await pumpEventQueue();
    expect(tube.feedLoads, 1);

    // Once: a second setup run (or a manual start) fetches nothing new.
    state.startFeeds();
    await pumpEventQueue();
    expect(tube.feedLoads, 1);
  });

  testWidgets('the settings offer the setup again', (tester) async {
    // A tall window: the settings list is long and the section sits at
    // the bottom.
    tester.view.physicalSize = const Size(1000, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    final dir = Directory.systemTemp.createTempSync('nt-onb-settings');
    addTearDown(() => dir.deleteSync(recursive: true));
    final tube = InnerTube();
    addTearDown(tube.close);
    final player = PlayerController(engine: FakeEngine(), tube: tube);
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
      ProviderScope(
        overrides: [
          appStateProvider.overrideWith(() => state),
          mprisServiceProvider.overrideWithValue(mpris),
          discordServiceProvider.overrideWithValue(discord),
          lastfmServiceProvider.overrideWithValue(lastfm),
        ],
        child: const MaterialApp(home: Scaffold(body: SettingsScreen())),
      ),
    );
    await tester.pump();
    await openSettingsCategory(tester, 'Setup');

    // The settings list is built eagerly but can still sit below the
    // fold: scroll the button into view before tapping it.
    final button = find.text('Run the setup again');
    for (var i = 0; i < _maxScrollTries; i++) {
      if (button.evaluate().isNotEmpty) {
        final rect = tester.getRect(button);
        if (rect.bottom < tester.view.physicalSize.height - _foldMarginPx) {
          break;
        }
      }
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -400));
      await tester.pump();
    }
    expect(find.text('First-run setup'), findsOneWidget);
    await tester.tapAt(tester.getCenter(button));
    await tester.pump();
    // The setup takes over the window.
    expect(state.needsOnboarding, isTrue);
  });

  testWidgets('the choices are written to the settings', (tester) async {
    final state = await _boot();
    await _pump(tester, state);
    await tester.tapAt(tester.getCenter(find.text('Next')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tapAt(tester.getCenter(find.text('Next')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    // Switch the personalization step on.
    await tester.tapAt(tester.getCenter(find.text('High contrast')));
    await tester.pump();
    expect(state.config.highContrast, isTrue);
    expect(state.config.getBool('onboarding.done'), isFalse);
  });

  testWidgets('the steps still change with reduced motion on', (tester) async {
    final state = await _boot();
    state.config.reducedMotion = true;
    await _pump(tester, state);

    // A zero-length scroll animation is not allowed: the step must jump
    // instead, or the buttons stop working.
    await tester.tapAt(tester.getCenter(find.text('Next')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Sign in to your account'), findsOneWidget);

    await tester.tapAt(tester.getCenter(find.text('Next')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Make it yours'), findsOneWidget);

    await tester.tapAt(tester.getCenter(find.text('Back')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Sign in to your account'), findsOneWidget);
  });

  testWidgets('the toggles show the value they set', (tester) async {
    final state = await _boot();
    await _pump(tester, state);
    await tester.tapAt(tester.getCenter(find.text('Next')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tapAt(tester.getCenter(find.text('Next')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    Switch switchFor(String title) {
      final row = find.ancestor(
        of: find.text(title),
        matching: find.byType(Row),
      );

      return tester.widget<Switch>(
        find.descendant(of: row, matching: find.byType(Switch)),
      );
    }

    // The switches follow the settings they write.
    expect(switchFor('Reduce motion').value, isFalse);
    expect(switchFor('High contrast').value, isFalse);
    expect(switchFor('Underline links').value, isFalse);
    expect(switchFor('Artist logos').value, isTrue);

    await tester.drag(find.byType(Scrollable).last, const Offset(0, -300));
    await tester.pump();

    await tester.tapAt(tester.getCenter(find.text('Reduce motion')));
    await tester.pump();
    expect(switchFor('Reduce motion').value, isTrue);
    expect(state.config.reducedMotion, isTrue);

    await tester.tapAt(tester.getCenter(find.text('High contrast')));
    await tester.pump();
    expect(switchFor('High contrast').value, isTrue);
    expect(state.config.highContrast, isTrue);
  });

  testWidgets('theme source uses M3E toggle button group', (tester) async {
    final state = await _boot();
    await _pump(tester, state);
    await tester.tapAt(tester.getCenter(find.text('Next')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tapAt(tester.getCenter(find.text('Next')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(SegmentedButton<bool>), findsNothing);
    expect(find.byType(M3EToggleButtonGroup), findsOneWidget);

    await tester.tapAt(tester.getCenter(find.text('System accent').first));
    await tester.pump();
    expect(state.config.themeSource, 'system');

    await tester.tapAt(tester.getCenter(find.text('Custom color').first));
    await tester.pump();
    expect(state.config.themeSource, 'custom');
  });

  testWidgets('mobile layout walks through all steps without overflow', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final state = await _boot();
    await _pump(tester, state);
    expect(find.text('Welcome to NixieTube'), findsOneWidget);
    expect(find.text('Skip setup'), findsOneWidget);

    await tester.tapAt(tester.getCenter(find.text('Next')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Sign in to your account'), findsOneWidget);

    await tester.tapAt(tester.getCenter(find.text('Next')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Make it yours'), findsOneWidget);

    await tester.tapAt(tester.getCenter(find.text('Start listening')));
    await tester.pump();
    expect(state.needsOnboarding, isFalse);
  });

  testWidgets('the setup offers the last.fm sign-in too', (tester) async {
    final state = await _boot();
    await _pump(tester, state);
    await tester.tapAt(tester.getCenter(find.text('Next')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tapAt(tester.getCenter(find.text('Next')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    await tester.drag(find.byType(Scrollable).last, const Offset(0, -500));
    await tester.pump();

    // The Last.fm row carries the toggle and the sign-in.
    expect(find.text('Last.fm scrobbling'), findsOneWidget);
    expect(find.text('Connect with last.fm'), findsOneWidget);
    expect(find.text('ListenBrainz scrobbling'), findsOneWidget);
    expect(find.text('Report listening history'), findsOneWidget);
  });
}
