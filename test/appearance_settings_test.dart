// Widget tests for the Appearance page's artist-logo switch: it renders on,
// flips the setting, and the flip reaches the settings file.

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
import 'package:nixietube/ui/theme.dart';

import 'fakes.dart';

/// Distance one scroll step covers while looking for a settings row.
const double _scrollStepPx = 250.0;

/// The switch inside the toggle row titled [title].
Finder _switchOf(String title) => find.descendant(
  of: find.widgetWithText(Row, title),
  matching: find.byType(Switch),
);

/// Boots the real [AppState] over temp dirs and pumps the settings screen
/// under the providers the app root registers.
Future<({AppState state, String configPath})> _pumpSettings(
  WidgetTester tester,
) async {
  final dir = Directory.systemTemp.createTempSync('nt-appearance-settings');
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
  final configPath = '${dir.path}/config.properties';
  final state = AppState(
    tube: tube,
    player: player,
    art: art,
    config: SysConfig(configPath: configPath),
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
    MaterialApp(
      theme: buildTheme(),
      home: Scaffold(
        body: ProviderScope(
          overrides: [
            appStateProvider.overrideWith(() => state),
            mprisServiceProvider.overrideWithValue(mpris),
            discordServiceProvider.overrideWithValue(discord),
            lastfmServiceProvider.overrideWithValue(lastfm),
          ],
          child: const SettingsScreen(),
        ),
      ),
    ),
  );
  await tester.pump();

  return (state: state, configPath: configPath);
}

void main() {
  testWidgets('the Appearance page toggles artist wordmarks and remembers it', (
    tester,
  ) async {
    final (:state, :configPath) = await _pumpSettings(tester);
    await openSettingsCategory(tester, 'Appearance');
    await tester.scrollUntilVisible(
      find.text('Artist logos'),
      _scrollStepPx,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    // On by default, with the row explaining what it governs.
    expect(find.text('Artist logos'), findsOneWidget);
    expect(state.config.showArtistLogos, isTrue);

    await tester.tap(_switchOf('Artist logos'));
    await tester.pumpAndSettle();

    expect(state.config.showArtistLogos, isFalse);
    // Written to the settings file, not just held in memory.
    expect(SysConfig(configPath: configPath).showArtistLogos, isFalse);
  });
}
