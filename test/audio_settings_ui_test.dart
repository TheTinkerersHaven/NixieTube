// Playback settings widget tests: the stepped sliders exist, show their
// current value, write the choice to config, and appear only while the
// audio cache is on. The output trim is one of them, and it has to reach
// the player rather than only the config file.

import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:m3e_core/m3e_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/artwork/artwork_store.dart';
import 'package:nixietube/core/innertube/inner_tube.dart';
import 'package:nixietube/core/player/loudness.dart' show NormalizationLevel;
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

/// Pixels the playback page scrolls per step while revealing a row.
const double _scrollStepPx = 200;

/// How far inside the slider's right edge a tap lands, so it catches the
/// slider and not the page behind it.
const double _edgeInsetPx = 4;

/// What the player hands the engine at its default volume with no trim.
const _untrimmedEngineVolume = 80;

/// The same volume with the trim fully down: 24 dB is a sixteenth of the
/// amplitude, so 80/16.
const _fullyTrimmedEngineVolume = 5;

void main() {
  late Directory dir;
  late SysConfig config;

  Future<AppState> pumpCategory(WidgetTester tester, String category) async {
    final tube = InnerTube();
    addTearDown(tube.close);
    config = SysConfig(configPath: '${dir.path}/config.properties');
    final player = PlayerController(
      engine: FakeEngine(),
      tube: tube,
      configDirPath: dir.path,
      // Live reads, as `main.dart` wires them. The player reads them from
      // its constructor on, so the config has to exist first.
      attenuationDb: () => config.audioAttenuationDb.toDouble(),
      normalizeLoudness: () => config.loudnessNormalization,
      normalizationLevel: () => config.normalizationLevel,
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
          discordServiceProvider.overrideWithValue(discord),
          lastfmServiceProvider.overrideWithValue(lastfm),
        ],
        child: const MaterialApp(home: Scaffold(body: SettingsScreen())),
      ),
    );
    await openSettingsCategory(tester, category);

    return state;
  }

  Future<AppState> pumpPlayback(WidgetTester tester) =>
      pumpCategory(tester, 'Playback');

  /// The slider belonging to the row titled [title].
  Finder sliderOf(String title) => find.descendant(
    of: find
        .ancestor(of: find.text(title), matching: find.byType(Column))
        .first,
    matching: find.byType(M3ESlider),
  );

  /// The switch belonging to the toggle row titled [title].
  Finder switchOf(String title) => find.descendant(
    of: find.widgetWithText(Row, title),
    matching: find.byType(Switch),
  );

  /// Brings [title] into the viewport: the playback page is longer than a
  /// test window, and a tap on an off-screen row lands on the scroll view.
  Future<void> show(WidgetTester tester, String title) async {
    await tester.scrollUntilVisible(
      find.text(title),
      _scrollStepPx,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
  }

  setUp(() {
    dir = Directory.systemTemp.createTempSync('nt-audio-settings-');
    addTearDown(() => dir.deleteSync(recursive: true));
  });

  testWidgets('the sliders show the stored values', (tester) async {
    await pumpPlayback(tester);

    expect(find.text('Cache size'), findsOneWidget);
    expect(find.text('2 GB'), findsOneWidget);
    expect(find.text('Songs downloaded ahead'), findsOneWidget);
    expect(find.text('3 songs'), findsOneWidget);
    // Cache size, songs downloaded ahead, and the output trim.
    expect(find.byType(M3ESlider), findsNWidgets(3));
  });

  testWidgets('a slider writes the step it snaps to', (tester) async {
    final state = await pumpPlayback(tester);
    await show(tester, 'Cache size');
    final cacheSlider = sliderOf('Cache size');

    // The top of the cache slider is the largest step.
    final rect = tester.getRect(cacheSlider);
    await tester.tapAt(Offset(rect.right - _edgeInsetPx, rect.center.dy));
    await tester.pumpAndSettle();

    expect(state.config.audioCacheMb, audioCacheMbSteps.last);
    expect(find.text('16 GB'), findsOneWidget);
  });

  testWidgets('the output trim is off by default and reaches the player', (
    tester,
  ) async {
    final state = await pumpPlayback(tester);
    await show(tester, 'Output attenuation');

    expect(find.text('off'), findsOneWidget);
    expect(state.player.engineVolume, _untrimmedEngineVolume);

    final rect = tester.getRect(sliderOf('Output attenuation'));
    await tester.tapAt(Offset(rect.right - _edgeInsetPx, rect.center.dy));
    await tester.pumpAndSettle();

    // The bottom of the trim is the most it will take off, and the engine
    // hears it without waiting for a track boundary.
    expect(state.config.audioAttenuationDb, attenuationDbSteps.last);
    expect(find.text('-${attenuationDbSteps.last} dB'), findsOneWidget);
    // 24 dB is a sixteenth of the amplitude: 80/16 = 5.
    expect(state.player.engineVolume, _fullyTrimmedEngineVolume);
  });

  testWidgets(
    'normalization is a toggle with 3-way target that survives reload',
    (
      tester,
    ) async {
      final state = await pumpPlayback(tester);
      await show(tester, 'Volume normalization');

      expect(state.config.loudnessNormalization, isFalse);
      expect(find.textContaining('original loudness'), findsOneWidget);
      expect(find.text('Normalization level'), findsNothing);

      await tester.tap(switchOf('Volume normalization'));
      await tester.pumpAndSettle();

      expect(state.config.loudnessNormalization, isTrue);
      expect(state.config.normalizationLevel, NormalizationLevel.loud);
      expect(find.text('Normalization level'), findsOneWidget);
      expect(find.textContaining('−11 LUFS'), findsOneWidget);

      await show(tester, 'Normalization level');
      await tester.tapAt(tester.getCenter(find.text('Loud')));
      await tester.pumpAndSettle();
      await tester.tapAt(tester.getCenter(find.text('Normal')));
      await tester.pumpAndSettle();

      final reloaded = SysConfig(configPath: '${dir.path}/config.properties');
      expect(reloaded.loudnessNormalization, isTrue);
      expect(reloaded.normalizationLevel, NormalizationLevel.normal);
    },
  );

  testWidgets('the cache sliders go away with the cache', (tester) async {
    await pumpPlayback(tester);
    await show(tester, 'Keep audio on disk');

    await tester.tap(switchOf('Keep audio on disk'));
    await tester.pumpAndSettle();

    expect(find.text('Cache size'), findsNothing);
    expect(find.text('Songs downloaded ahead'), findsNothing);
    // The trim is not about the cache, so it stays.
    expect(find.text('Output attenuation'), findsOneWidget);
    expect(config.audioCacheEnabled, isFalse);
  });
}
