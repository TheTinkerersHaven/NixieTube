// Resizing the window must not throw.
//
// The shell swaps its phone and desktop layouts at the compact breakpoint
// (600 dp wide), every page relayouts, and the player keeps ticking — so a
// width change is the one moment where two whole layout families hand over
// in the same frame. This walks the sizes across that edge with Settings
// open on each category, and with the player page showing.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/artwork/artwork_store.dart';
import 'package:nixietube/core/innertube/inner_tube.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/core/player/player_controller.dart';
import 'package:nixietube/main.dart';
import 'package:nixietube/sys/discord.dart';
import 'package:nixietube/sys/lastfm.dart';
import 'package:nixietube/sys/mpris.dart';
import 'package:nixietube/sys/sys_config.dart';
import 'package:nixietube/ui/app_state.dart';

import 'fakes.dart';
import 'mock_dio.dart';

Future<AppState> _boot(WidgetTester tester) async {
  final dir = Directory.systemTemp.createTempSync('nt-resize-test');
  addTearDown(() => dir.deleteSync(recursive: true));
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
  addTearDown(lastfm.dispose);

  tester.view.physicalSize = const Size(1400, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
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
  await tester.pump(const Duration(milliseconds: 100));

  return state;
}

/// Sizes either side of the compact breakpoint, and one at it.
const _sizes = [
  Size(1400, 900),
  Size(900, 800),
  Size(700, 800),
  Size(599, 800),
  Size(400, 800),
  Size(320, 700),
  Size(900, 700),
  Size(1400, 900),
];

/// Resizes and lets the frame land, failing on any exception the layout
/// threw on the way.
Future<void> _resize(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 320));
  expect(tester.takeException(), isNull, reason: 'at $size');
}

void main() {
  testWidgets('every settings category survives a resize', (tester) async {
    final state = await _boot(tester);
    state.go(Screen.settings);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    for (final category in [
      'Account',
      'Playback',
      'Appearance',
      'Accessibility',
      'Connections',
      'App updates',
      'Debug',
    ]) {
      final row = find.text(category);
      if (row.evaluate().isEmpty) continue;
      await tester.tap(row.first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      for (final size in _sizes) {
        await _resize(tester, size);
      }
      // Back to the index for the next one; on a phone the page owns a back
      // button, on desktop the rail does.
      if (find.byTooltip('Back').evaluate().isNotEmpty) {
        await tester.tap(find.byTooltip('Back'));
      } else {
        state.go(Screen.settings);
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
    }
  });

  testWidgets('the player page survives a resize while playing', (
    tester,
  ) async {
    final state = await _boot(tester);
    state.player.playTracks([
      const Track(
        videoId: 'v1',
        title: 'One',
        artists: [ArtistRef('Uno')],
        durationSec: 200,
      ),
    ]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    state.openNow();
    state.nowPlayingTabIndex = 1;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    for (final size in _sizes) {
      await _resize(tester, size);
    }
    state.closeNow();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    state.player.dispose();
    await tester.pump();
    // Let a message the error watcher showed leave on its own timer so
    // the test does not end with one pending.
    await tester.pump(const Duration(seconds: 5));
  });
}
