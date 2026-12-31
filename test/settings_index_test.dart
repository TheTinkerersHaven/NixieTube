// Settings index widget tests: each category is one tappable segment,
// with no chevron, and the tap works across the segment's whole surface
// rather than only over its text.

import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:m3e_core/m3e_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/artwork/artwork_store.dart';
import 'package:nixietube/core/innertube/inner_tube.dart';
import 'package:nixietube/core/player/player_controller.dart';
import 'package:nixietube/sys/discord.dart';
import 'package:nixietube/sys/lastfm.dart';
import 'package:nixietube/sys/mpris.dart';
import 'package:nixietube/sys/sys_config.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/screens/settings_screen.dart';
import 'package:nixietube/ui/state/app_state_provider.dart';
import 'package:nixietube/ui/state/service_providers.dart';

import 'fakes.dart';

/// A tap this far inside the segment's right edge, on a window at least
/// [_wideLayoutMinWidth] logical pixels wide (the wide layout).
const _hitInsetPx = 6;
const _wideLayoutMinWidth = 600;

void main() {
  late Directory dir;

  Future<void> pumpIndex(WidgetTester tester) async {
    final tube = InnerTube();
    addTearDown(tube.close);
    final player = PlayerController(
      engine: FakeEngine(),
      tube: tube,
      configDirPath: dir.path,
    );
    addTearDown(player.dispose);
    final state = AppState(
      tube: tube,
      player: player,
      art: ArtworkStore(cacheDirPath: '${dir.path}/art'),
      config: SysConfig(configPath: '${dir.path}/config.properties'),
      openUrl: (_) async {},
    );
    addTearDown(state.dispose);
    final mpris = MprisService(controller: player);
    addTearDown(mpris.dispose);
    final discord = DiscordPresence();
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
  }

  setUp(() {
    dir = Directory.systemTemp.createTempSync('nt-settings-index-');
    addTearDown(() => dir.deleteSync(recursive: true));
  });

  testWidgets('the index draws no chevrons', (tester) async {
    await pumpIndex(tester);

    expect(find.text('Playback'), findsOneWidget);
    expect(find.byIcon(Icons.chevron_right_rounded), findsNothing);
  });

  testWidgets('a tap on the segment surface opens the category', (
    tester,
  ) async {
    await pumpIndex(tester);

    // The row's own padding used to be outside the hit area: aim there,
    // a few pixels inside the segment's right edge.
    final segment = find
        .ancestor(of: find.text('Playback'), matching: find.byType(InkWell))
        .first;
    final rect = tester.getRect(segment);
    await tester.tapAt(Offset(rect.right - _hitInsetPx, rect.center.dy));
    await tester.pumpAndSettle();

    expect(find.text('Seamless playback'), findsOneWidget);
  });

  testWidgets('the index groups categories into M3E segmented clusters', (
    tester,
  ) async {
    await pumpIndex(tester);

    final lists = tester
        .widgetList<M3ESegmentedList>(find.byType(M3ESegmentedList))
        .toList();
    expect(lists.length, 2);
    for (final list in lists) {
      expect(list.onTap, isNotNull);
    }
    expect(find.text('Accounts'), findsOneWidget);
    expect(find.text('Offline'), findsOneWidget);
    expect(find.text('Downloads'), findsNothing);
    // Accessibility sits after Connections in the secondary cluster.
    expect(
      tester.getTopLeft(find.text('Accessibility')).dy,
      greaterThan(tester.getTopLeft(find.text('Connections')).dy),
    );
  });

  testWidgets('a category carries its own way back on a wide window', (
    tester,
  ) async {
    // 800x600 is the wide layout: no top bar of its own, so the arrow
    // has to live on the title's line or a category strands the user.
    await pumpIndex(tester);
    expect(
      tester.view.physicalSize.width / tester.view.devicePixelRatio,
      greaterThanOrEqualTo(_wideLayoutMinWidth),
      reason: 'the phone layout already had its arrow',
    );
    expect(find.byIcon(Icons.arrow_back_rounded), findsNothing);

    await tester.tap(find.text('Playback'));
    await tester.pumpAndSettle();
    expect(find.text('Seamless playback'), findsOneWidget);
    expect(find.byIcon(Icons.arrow_back_rounded), findsOneWidget);

    await tester.tap(find.byIcon(Icons.arrow_back_rounded));
    await tester.pumpAndSettle();

    // Back on the index: the category's controls are gone and the
    // list is whole again.
    expect(find.text('Seamless playback'), findsNothing);
    expect(find.text('Connections'), findsOneWidget);
  });
}
