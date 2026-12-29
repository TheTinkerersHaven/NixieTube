// The keyboard against the back press and the player: a press while a
// field holds the keyboard only puts it away, and opening Now Playing
// takes it down first so it never draws over the player.

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/innertube/inner_tube.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/main.dart';
import 'package:nixietube/sys/discord.dart';
import 'package:nixietube/sys/lastfm.dart';
import 'package:nixietube/sys/mpris.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/screens/now_playing_screen.dart';
import 'package:nixietube/ui/screens/search_screen.dart';

import 'fakes.dart';
import 'mock_dio.dart';

const _track = Track(
  videoId: 'v1',
  title: 'Cities',
  artists: [ArtistRef('Throttle', browseId: 'UC1')],
  album: AlbumRef('Where U Are'),
  durationSec: 200,
);

/// The whole app at a phone size, where the keyboard and the back press
/// meet. No network: every request answers at once, so no screen leaves
/// a request timer pending at the end of the test.
Future<AppState> _bootShell(WidgetTester tester) async {
  tester.view.physicalSize = const Size(400, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);

  final state = await bootAppState(
    tube: InnerTube(dio: mockDio((_) async => (404, '{}'))),
  );
  // No session bus, no Discord socket: the shell only needs the
  // notifiers these providers publish.
  final mpris = MprisService(controller: state.player, supported: false);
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
  // Bounded pumps only: the loading home shimmers forever.
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));

  return state;
}

/// Finishes a page transition. The first frame builds the page coming
/// in, the second runs the platform's transition out, the third drops
/// the page it covered.
Future<void> _settlePage(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
  await tester.pump();
}

/// Opens the search page and taps its field, the way a user puts the
/// keyboard up.
Future<void> _openSearchFocused(WidgetTester tester, AppState state) async {
  state.go(Screen.search);
  await _settlePage(tester);
  await tester.tap(find.byType(TextField));
  await tester.pump();
}

/// What the platform sends for the back button, and what Android's
/// predictive-back gesture commits to.
Future<void> _platformBack(WidgetTester tester) async {
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    'flutter/navigation',
    const JSONMethodCodec().encodeMethodCall(const MethodCall('popRoute')),
    (_) {},
  );
}

TextField _field(WidgetTester tester) =>
    tester.widget<TextField>(find.byType(TextField));

void main() {
  testWidgets('opening the player takes the keyboard down with it', (
    tester,
  ) async {
    final state = await _bootShell(tester);
    await _openSearchFocused(tester, state);
    expect(tester.testTextInput.isVisible, isTrue);

    state.player.playTracks([_track]);
    await tester.pump();
    state.openNow();
    await tester.pump();
    // Past the overlay's slide.
    await tester.pump(const Duration(milliseconds: 300));

    expect(state.nowOpen, isTrue);
    expect(find.byType(NowPlayingScreen), findsOneWidget);
    // The covered page is only hidden, so its field keeps its IME
    // connection unless it is let go: the keyboard goes with it.
    expect(_field(tester).focusNode?.hasFocus, isFalse);
    expect(tester.testTextInput.isVisible, isFalse);

    state.closeNow();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    // And it does not come back on the way out.
    expect(_field(tester).focusNode?.hasFocus, isFalse);
    expect(tester.testTextInput.isVisible, isFalse);

    state.player.dispose();
    await tester.pump();
  });

  testWidgets('a back press over the keyboard only puts it away', (
    tester,
  ) async {
    final state = await _bootShell(tester);
    await _openSearchFocused(tester, state);
    expect(tester.testTextInput.isVisible, isTrue);
    expect(state.canGoBack, isTrue);

    await _platformBack(tester);
    await tester.pump();
    await tester.pump();

    // The keyboard went; the page it belonged to is still the one on
    // screen, on its own route.
    expect(tester.testTextInput.isVisible, isFalse);
    expect(_field(tester).focusNode?.hasFocus, isFalse);
    expect(state.screen, Screen.search);
    expect(find.byType(SearchScreen), findsOneWidget);
    expect(
      ModalRoute.of(tester.element(find.byType(SearchScreen)))?.isCurrent,
      isTrue,
    );

    // The press after it is the one the user meant: back a page.
    await _platformBack(tester);
    await _settlePage(tester);
    expect(state.screen, Screen.home);
    expect(find.byType(SearchScreen, skipOffstage: false), findsNothing);

    state.player.dispose();
    await tester.pump();
  });
}
