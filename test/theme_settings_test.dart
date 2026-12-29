// Appearance settings widget tests: the colour card's preview, the source
// switch and its seed drawer, the manual-override accordion folded behind
// its header, and the per-role editors (presets, hex entry, Auto reset).

import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:m3e_core/m3e_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/artwork/artwork_store.dart';
import 'package:nixietube/core/innertube/inner_tube.dart';
import 'package:nixietube/core/player/player_controller.dart';
import 'package:nixietube/main.dart';
import 'package:nixietube/sys/discord.dart';
import 'package:nixietube/sys/lastfm.dart';
import 'package:nixietube/sys/mpris.dart';
import 'package:nixietube/sys/platform_features.dart';
import 'package:nixietube/sys/sys_config.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/screens/settings_screen.dart';
import 'package:nixietube/ui/state/app_state_provider.dart';
import 'package:nixietube/ui/state/service_providers.dart';
import 'package:nixietube/ui/theme.dart';

import 'fakes.dart';

/// How far one scroll step moves the settings list: enough to bring the next
/// card into the test window.
const double _scrollDeltaPx = 250.0;
const double _bottomDragPx = 2000.0;

/// The blue swatch the tests pick, as the ARGB value the config stores. The
/// widget keys spell the same colour as `ff2196f3`.
const _blueSwatchArgb = 0xff2196f3;

/// A curated surface preset (Warm mauve), as the config stores it.
const _warmMauveArgb = 0xff161215;

/// The green seed dot the drawer test picks, and the violet tertiary dot.
const _greenSwatchArgb = 0xff4caf50;
const _violetSwatchArgb = 0xff7c4dff;

/// A saturated red: not offered as a surface preset, but still typable.
const _redArgb = 0xffff0000;

/// Boots the real [AppState] with temp dirs and a fake engine,
/// then pumps the settings screen with the same providers the
/// app root registers.
Future<({AppState state, String configPath})> _pumpSettings(
  WidgetTester tester, {
  bool fullApp = false,
}) async {
  final dir = Directory.systemTemp.createTempSync('nt-theme-settings');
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
  if (fullApp) {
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
    await tester.pump(const Duration(milliseconds: 300));
  } else {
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
  }
  await openSettingsCategory(tester, 'Appearance');

  return (state: state, configPath: '${dir.path}/config.properties');
}

Future<void> _scrollTo(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(
    finder,
    _scrollDeltaPx,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
}

/// Taps a keyed control through its centre: M3E buttons answer their own
/// hit test, which a finder-relative tap can miss.
Future<void> _tapKey(WidgetTester tester, String key) async {
  final target = find.byKey(ValueKey(key));
  await _scrollTo(tester, target);
  await tester.tapAt(tester.getCenter(target));
  await tester.pumpAndSettle();
}

/// Unfolds the manual-override accordion.
Future<void> _openOverrides(WidgetTester tester) async {
  await _tapKey(tester, 'theme-overrides-toggle');
}

/// Unfolds one role's editor.
Future<void> _openRole(WidgetTester tester, String role) async {
  await _tapKey(tester, 'theme-$role-row');
}

void main() {
  testWidgets('the card opens on a live preview and the source switch', (
    tester,
  ) async {
    await _pumpSettings(tester);

    expect(find.byKey(const ValueKey('theme-preview')), findsOneWidget);
    expect(find.text('Live palette preview'), findsOneWidget);
    expect(find.textContaining('Text on surface'), findsOneWidget);
    // One spelling throughout the section.
    expect(find.text('Colour source'), findsOneWidget);
    expect(find.text('Color source'), findsNothing);
  });

  testWidgets('the custom source reveals the seed drawer and persists a pick', (
    tester,
  ) async {
    final (:state, :configPath) = await _pumpSettings(tester);

    // Default: custom source with the YTM-red seed picked.
    expect(state.config.themeSource, 'custom');
    final seedBlue = find.byKey(const ValueKey('theme-seed-ff2196f3'));
    expect(seedBlue, findsOneWidget);

    // The seed's own code opens the hex editor; what is typed is persisted.
    await _tapKey(tester, 'theme-seed-hex');
    await tester.enterText(
      find.byKey(const ValueKey('theme-hex-field')),
      '#2196F3',
    );
    await tester.pump();
    await tester.tapAt(tester.getCenter(find.text('Apply')));
    await tester.pumpAndSettle();
    expect(state.config.themeSeedColor, _blueSwatchArgb);
    expect(SysConfig(configPath: configPath).themeSeedColor, _blueSwatchArgb);

    // System source folds the drawer away (labels mount twice — label +
    // checkedLabel — so toggle by button position).
    await _scrollTo(tester, find.byType(M3EToggleButton).first);
    await tester.tap(find.byType(M3EToggleButton).at(0));
    await tester.pumpAndSettle();
    expect(state.config.themeSource, 'system');
    expect(find.byKey(const ValueKey('theme-seed-ff2196f3')), findsNothing);

    // Back to custom: the drawer returns, and picking a dot persists it.
    await tester.tap(find.byType(M3EToggleButton).at(1));
    await tester.pumpAndSettle();
    expect(state.config.themeSource, 'custom');
    await _tapKey(tester, 'theme-seed-ff4caf50');
    expect(state.config.themeSeedColor, _greenSwatchArgb);
    expect(
      SysConfig(configPath: configPath).themeSeedColor,
      _greenSwatchArgb,
    );
  });

  testWidgets('overrides stay folded until the header is opened', (
    tester,
  ) async {
    final (:state, :configPath) = await _pumpSettings(tester);

    await _scrollTo(tester, find.text('Manual overrides'));
    expect(find.text('All Auto'), findsOneWidget);
    expect(find.byKey(const ValueKey('theme-primary-row')), findsNothing);

    await _openOverrides(tester);
    expect(find.text('All Auto'), findsOneWidget);
    for (final role in ['primary', 'secondary', 'tertiary', 'surface']) {
      expect(find.byKey(ValueKey('theme-$role-row')), findsOneWidget);
    }

    await _openRole(tester, 'primary');
    await _tapKey(tester, 'theme-primary-ff2196f3');
    expect(state.config.themePrimaryOverride, _blueSwatchArgb);
    expect(find.text('1 customised'), findsOneWidget);

    // Back to Auto from inside the editor.
    await _tapKey(tester, 'theme-primary-auto');
    expect(state.config.themePrimaryOverride, isNull);
    expect(SysConfig(configPath: configPath).themePrimaryOverride, isNull);
    expect(find.text('All Auto'), findsOneWidget);
  });

  testWidgets('Reset clears every override in one press', (tester) async {
    final (:state, :configPath) = await _pumpSettings(tester);
    await _openOverrides(tester);

    await _openRole(tester, 'primary');
    await _tapKey(tester, 'theme-primary-ff2196f3');
    await _openRole(tester, 'primary');
    await _openRole(tester, 'tertiary');
    await _tapKey(tester, 'theme-tertiary-ff7c4dff');
    expect(state.config.themeTertiaryOverride, _violetSwatchArgb);
    expect(find.text('2 customised'), findsOneWidget);

    await _tapKey(tester, 'theme-overrides-reset');
    expect(state.config.themePrimaryOverride, isNull);
    expect(state.config.themeTertiaryOverride, isNull);
    expect(find.text('All Auto'), findsOneWidget);
    final saved = SysConfig(configPath: configPath);
    expect(saved.themePrimaryOverride, isNull);
    expect(saved.themeTertiaryOverride, isNull);
  });

  testWidgets('a phone-width card holds every editor without overflow', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final (:state, :configPath) = await _pumpSettings(tester);
    await _openOverrides(tester);
    // Each editor unfolds in place; an overflow would fail the test here.
    for (final role in ['primary', 'secondary', 'tertiary', 'surface']) {
      await _openRole(tester, role);
    }
    await _tapKey(tester, 'theme-surface-ff161215');

    expect(state.config.themeSurfaceOverride, _warmMauveArgb);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'opening manual overrides leaves the Android page scrollable to the bottom',
    (tester) async {
      tester.view.physicalSize = const Size(360, 740);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      debugHostOverride = AppPlatform.android;
      addTearDown(() => debugHostOverride = null);

      await _pumpSettings(tester, fullApp: true);
      final toggle = find.byKey(const ValueKey('theme-overrides-toggle'));
      await _scrollTo(tester, toggle);
      await tester.tapAt(tester.getCenter(toggle));
      await tester.pump(const Duration(milliseconds: 16));
      expect(find.byKey(const ValueKey('theme-primary-row')), findsOneWidget);

      final scrollable = find
          .ancestor(of: toggle, matching: find.byType(Scrollable))
          .first;
      final scrollState = tester.state<ScrollableState>(scrollable);
      final before = scrollState.position.pixels;
      expect(scrollState.position.maxScrollExtent, greaterThan(before));

      await tester.drag(scrollable, const Offset(0, -_bottomDragPx));
      await tester.pumpAndSettle();
      await tester.drag(scrollable, const Offset(0, -_bottomDragPx));
      await tester.pumpAndSettle();

      expect(
        scrollState.position.pixels,
        scrollState.position.maxScrollExtent,
      );
      final lastRow = find.text('Artist logos');
      final rect = tester.getRect(lastRow);
      final navRect = tester.getRect(find.byType(NavigationBar));
      final height =
          tester.view.physicalSize.height / tester.view.devicePixelRatio;
      expect(rect.top, greaterThanOrEqualTo(0));
      expect(rect.bottom, lessThanOrEqualTo(height));
      expect(rect.bottom, lessThanOrEqualTo(navRect.top));
    },
  );

  testWidgets('the surface editor offers darks and flags a bright pick', (
    tester,
  ) async {
    final (:state, :configPath) = await _pumpSettings(tester);
    await _openOverrides(tester);
    await _openRole(tester, 'surface');

    // The accent strip is not offered as a page colour.
    expect(
      find.byKey(const ValueKey('theme-surface-ff161215')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('theme-surface-ff0000')), findsNothing);

    await _tapKey(tester, 'theme-surface-ff161215');
    expect(state.config.themeSurfaceOverride, _warmMauveArgb);
    // A neutral dark stays readable, so nothing warns.
    expect(find.byKey(const ValueKey('theme-surface-contrast')), findsNothing);

    await _tapKey(tester, 'theme-surface-hex');
    await tester.enterText(
      find.byKey(const ValueKey('theme-hex-field')),
      '#FF0000',
    );
    await tester.pump();
    await tester.tapAt(tester.getCenter(find.text('Apply')));
    await tester.pumpAndSettle();

    expect(state.config.themeSurfaceOverride, _redArgb);
    expect(SysConfig(configPath: configPath).themeSurfaceOverride, _redArgb);
    expect(
      find.byKey(const ValueKey('theme-surface-contrast')),
      findsOneWidget,
    );
    expect(find.textContaining('below the 4.5:1'), findsOneWidget);
  });
}
