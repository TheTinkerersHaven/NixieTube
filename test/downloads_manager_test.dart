// The Settings download manager: it lists the durable downloads with their
// saved names, and deletes one from the disk and the list.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/artwork/artwork_store.dart';
import 'package:nixietube/core/innertube/inner_tube.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/core/player/audio_cache.dart';
import 'package:nixietube/core/player/downloads.dart';
import 'package:nixietube/core/player/player_controller.dart';
import 'package:nixietube/sys/sys_config.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/screens/settings_screen.dart';
import 'package:nixietube/ui/state/app_state_provider.dart';
import 'package:nixietube/ui/widgets/downloads_manager.dart';

import 'fakes.dart';

/// The stored file's bytes, arbitrary but distinctive.
const _body = [1, 2, 3, 4];

const double _scrollStepPx = 200;

const _saved = Track(
  videoId: 'v1',
  title: 'Saved Song',
  artists: [ArtistRef('Saved Artist')],
  durationSec: 180,
);

void main() {
  testWidgets('lists a saved download and deletes it', (tester) async {
    final cacheDir = Directory.systemTemp.createTempSync('nt-manager-cache');
    addTearDown(() => cacheDir.deleteSync(recursive: true));
    final downloadsDir = Directory.systemTemp.createTempSync('nt-manager-dl');
    addTearDown(() => downloadsDir.deleteSync(recursive: true));
    // What a completed kept download leaves: the audio and its info.
    File('${downloadsDir.path}/v1.audio').writeAsBytesSync(_body);
    File(
      '${downloadsDir.path}/v1.audio.json',
    ).writeAsStringSync(jsonEncode(_saved.toJson()));

    final cache = AudioCache(
      resolveUrl: (_) async => null,
      dirPath: cacheDir.path,
      downloadsDirPath: downloadsDir.path,
    );
    addTearDown(cache.close);
    final downloads = Downloads(cache);
    addTearDown(downloads.dispose);
    // The row's cover tile reads the app's artwork store from above it.
    final state = await bootAppState(tube: InnerTube());

    await tester.pumpWidget(
      ProviderScope(
        overrides: [appStateProvider.overrideWith(() => state)],
        child: MaterialApp(
          home: Scaffold(body: DownloadsManager(downloads: downloads)),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Saved Song'), findsOneWidget);
    expect(find.textContaining('Saved Artist'), findsOneWidget);
    expect(find.textContaining('1 song'), findsOneWidget);

    await tester.tap(find.byTooltip('Delete download'));
    await tester.pump();

    // Gone from disk and from the list, which falls back to its empty note.
    expect(File('${downloadsDir.path}/v1.audio').existsSync(), isFalse);
    expect(find.text('Saved Song'), findsNothing);
    expect(find.textContaining('Nothing saved'), findsOneWidget);
  });

  testWidgets('the settings index opens the offline page', (tester) async {
    final dir = Directory.systemTemp.createTempSync('nt-manager-settings');
    addTearDown(() => dir.deleteSync(recursive: true));
    final tube = FakeTube();
    addTearDown(tube.close);
    final player = PlayerController(
      engine: FakeEngine(),
      tube: tube,
      configDirPath: dir.path,
    );
    addTearDown(player.dispose);
    final art = ArtworkStore(cacheDirPath: '${dir.path}/art');
    addTearDown(art.close);
    final cache = AudioCache(
      resolveUrl: (_) async => null,
      dirPath: '${dir.path}/cache',
      downloadsDirPath: '${dir.path}/downloads',
    );
    addTearDown(cache.close);
    final downloads = Downloads(cache);
    addTearDown(downloads.dispose);
    final state = AppState(
      tube: tube,
      player: player,
      art: art,
      config: SysConfig(configPath: '${dir.path}/config.properties'),
      openUrl: (_) async {},
      downloads: downloads,
    );
    addTearDown(state.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [appStateProvider.overrideWith(() => state)],
        child: const MaterialApp(
          home: Scaffold(body: SettingsScreen()),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('Offline'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    await tester.scrollUntilVisible(
      find.text('Saved songs'),
      _scrollStepPx,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Saved songs'), findsOneWidget);
    expect(find.textContaining('Nothing saved'), findsOneWidget);
  });
}
