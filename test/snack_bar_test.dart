// The shell's message bar: a spring carries it up from behind the player bar
// on a wide window (and from under the screen on a phone), it rests clear of
// the bar, and it leaves on its own timer instead of waiting on its action.

import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/artwork/artwork_store.dart';
import 'package:nixietube/core/innertube/inner_tube.dart';
import 'package:nixietube/core/player/player_controller.dart';
import 'package:nixietube/main.dart';
import 'package:nixietube/sys/discord.dart';
import 'package:nixietube/sys/lastfm.dart';
import 'package:nixietube/sys/mpris.dart';
import 'package:nixietube/sys/sys_config.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/state/app_messages.dart';
import 'package:nixietube/ui/widgets/app_message_host.dart';
import 'package:nixietube/ui/widgets/player_dock.dart';

import 'fakes.dart';
import 'mock_dio.dart';

/// Seconds the dismissal check waits: the bar's own 4 s plus the spring's
/// way out, with room for a message queued behind it.
const _dismissalSeconds = 7;

/// The window these tests draw in, wide enough for the desktop shell.
const _window = Size(900, 700);

Future<AppState> _bootShell(WidgetTester tester) async {
  tester.view.physicalSize = _window;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final dir = Directory.systemTemp.createTempSync('nt-snack-test');
  addTearDown(() => dir.deleteSync(recursive: true));
  // No network: the loading feed answers instead of leaving request timers
  // pending at the end of the test.
  final tube = InnerTube(dio: mockDio((_) async => (404, '{}')));
  addTearDown(tube.close);
  final player = PlayerController(
    engine: FakeEngine(),
    tube: tube,
    configDirPath: dir.path,
  );
  final art = ArtworkStore(cacheDirPath: '${dir.path}/art');
  addTearDown(art.close);
  final config = SysConfig(configPath: '${dir.path}/config.properties');
  final state = AppState(
    tube: tube,
    player: player,
    art: art,
    config: config,
    openUrl: (_) async {},
  );
  addTearDown(state.dispose);
  final mpris = MprisService(controller: player, artworkStore: art);
  addTearDown(mpris.dispose);
  final DiscordPresenceBase discord = DiscordPresence();
  addTearDown(discord.dispose);
  final lastfm = LastFmService(config: config);

  final messages = AppMessages();
  await tester.pumpWidget(
    playerScope(
      state,
      ProviderScope(
        overrides: [appMessagesProvider.overrideWith(() => messages)],
        child: NixieTubeApp(
          mpris: mpris,
          discord: discord,
          lastfm: lastfm,
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));

  return state;
}

/// The message bar's own opacity, which the spring drives.
double _barOpacity(WidgetTester tester) => tester
    .widget<Opacity>(
      find
          .descendant(
            of: find.byType(AppMessageHost),
            matching: find.byType(Opacity),
          )
          .first,
    )
    .opacity;

void main() {
  testWidgets('a message springs in above the bar and leaves on its own', (
    tester,
  ) async {
    final state = await _bootShell(tester);
    state.showTransient("Couldn't load more", action: () {});
    // The shell shows it from a post-frame callback, so the next frame is
    // where the host mounts and the spring starts.
    await tester.pump();
    await tester.pump();
    // Rising, not spawned: a freshly mounted spring used to start at its
    // target, so the bar appeared at rest with no way in to animate.
    await tester.pump(const Duration(milliseconds: 50));
    final early = _barOpacity(tester);
    await tester.pump(const Duration(milliseconds: 100));
    expect(early, lessThan(1.0));
    expect(_barOpacity(tester), greaterThan(early));
    await tester.pump(const Duration(milliseconds: 600));
    expect(_barOpacity(tester), 1.0);

    final message = find.text("Couldn't load more");
    expect(message, findsOneWidget);
    expect(find.byType(AppMessageHost), findsOneWidget);
    // Resting clear of the player bar the shell pins to the bottom.
    expect(
      tester.getRect(message).bottom,
      lessThan(_window.height - playerBarHeight),
    );

    // Nothing tapped: the timer takes it, action and all. Another message
    // from the failed feed may sit behind it, so the check is for this one's
    // text rather than for a message of any kind.
    for (
      var second = 0;
      second < _dismissalSeconds && message.evaluate().isNotEmpty;
      second++
    ) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(message, findsNothing);
  });
}
