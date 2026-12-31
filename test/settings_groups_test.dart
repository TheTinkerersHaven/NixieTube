// Settings, grouped: the categories are blocks with headings rather than one
// wall of rows, and the listening-history toggle lives with the other things
// the app tells the outside world.

import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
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

/// How far one scroll step moves the settings list: enough to clear the
/// fold in the test window without overshooting past the row it looks for.
const double _scrollDeltaPx = 200.0;

void main() {
  late Directory dir;
  late SysConfig config;

  Future<AppState> pumpSettings(WidgetTester tester) async {
    final tube = InnerTube();
    addTearDown(tube.close);
    config = SysConfig(configPath: '${dir.path}/config.properties');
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
      config: config,
      openUrl: (_) async {},
    );
    addTearDown(state.dispose);
    final mpris = MprisService(controller: player);
    addTearDown(mpris.dispose);
    final discord = DiscordPresence();
    addTearDown(discord.dispose);
    final lastfm = LastFmService(config: config);
    addTearDown(lastfm.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appStateProvider.overrideWith(() => state),
          mprisServiceProvider.overrideWithValue(mpris),
          // The row reads it by its interface, as the app provides it.
          discordServiceProvider.overrideWithValue(discord),
          lastfmServiceProvider.overrideWithValue(lastfm),
        ],
        child: const MaterialApp(home: Scaffold(body: SettingsScreen())),
      ),
    );

    return state;
  }

  setUp(() {
    dir = Directory.systemTemp.createTempSync('nt-settings-groups-');
    addTearDown(() => dir.deleteSync(recursive: true));
  });

  testWidgets('playback is split into labelled blocks', (tester) async {
    await pumpSettings(tester);
    await openSettingsCategory(tester, 'Playback');

    for (final heading in ['Transitions', 'Audio output', 'Audio cache']) {
      expect(find.text(heading), findsOneWidget, reason: heading);
    }
    // The history row moved out of here.
    expect(find.text('Report listening history'), findsNothing);
  });

  testWidgets('accounts holds all service logins', (tester) async {
    await pumpSettings(tester);
    await openSettingsCategory(tester, 'Accounts');

    expect(find.text('YouTube Music'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Connect Spotify'),
      _scrollDeltaPx,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Connect Spotify'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('ListenBrainz'),
      _scrollDeltaPx,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Last.fm'), findsOneWidget);
    expect(find.text('ListenBrainz'), findsOneWidget);
  });

  testWidgets('debug exposes diagnostics, logging and cache resets', (
    tester,
  ) async {
    await pumpSettings(tester);
    await openSettingsCategory(tester, 'Debug');

    expect(find.text('Diagnostics'), findsOneWidget);
    expect(find.text('View logs'), findsOneWidget);
    expect(find.text('Copy diagnostics'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Verbose console logs'),
      _scrollDeltaPx,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Verbose console logs'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Lyrics cache'),
      _scrollDeltaPx,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Artwork cache'), findsOneWidget);
    expect(find.text('Audio cache'), findsNWidgets(2));
    expect(find.text('Lyrics cache'), findsOneWidget);
  });

  testWidgets('the history toggle sits with the connections', (tester) async {
    final state = await pumpSettings(tester);
    await openSettingsCategory(tester, 'Connections');

    for (final heading in ['Listening history', 'Scrobbling', 'Integrations']) {
      expect(find.text(heading), findsOneWidget, reason: heading);
    }
    expect(find.text('Report listening history'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('Report listening history'),
      _scrollDeltaPx,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    final toggle = find.descendant(
      of: find.widgetWithText(Row, 'Report listening history'),
      matching: find.byType(Switch),
    );
    expect(state.config.reportPlayback, isFalse);
    await tester.tap(toggle);
    await tester.pumpAndSettle();

    expect(state.config.reportPlayback, isTrue);
    expect(
      SysConfig(configPath: '${dir.path}/config.properties').reportPlayback,
      isTrue,
    );
  });

  testWidgets('accessibility splits display from links', (tester) async {
    await pumpSettings(tester);
    await openSettingsCategory(tester, 'Accessibility');

    expect(find.text('Display'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Links'),
      _scrollDeltaPx,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Links'), findsOneWidget);
    expect(find.text('Underline links'), findsOneWidget);
  });
}
