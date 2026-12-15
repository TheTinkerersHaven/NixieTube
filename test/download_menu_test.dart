// The track menu's download entry follows what the user asked for: a copy
// the playback cache holds on its own still offers Download, and only a kept
// download offers its removal.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/artwork/artwork_store.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/core/player/audio_cache.dart';
import 'package:nixietube/core/player/downloads.dart';
import 'package:nixietube/core/player/player_controller.dart';
import 'package:nixietube/sys/sys_config.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/widgets/track_row.dart';

import 'fakes.dart';

const _track = Track(videoId: 'v1', title: 'Song', durationSec: 60);

/// The stored file's bytes, arbitrary but distinctive.
const _body = [1, 2, 3, 4];

void main() {
  /// A state whose cache holds one complete file for the track, written
  /// under [holding] — the cache directory for an automatic copy, the
  /// downloads directory for a kept one.
  Future<AppState> boot(
    Directory holding,
    Directory cacheDir,
    Directory downloadsDir,
  ) async {
    File('${holding.path}/v1.audio').writeAsBytesSync(_body);
    final cache = AudioCache(
      resolveUrl: (_) async => null,
      dirPath: cacheDir.path,
      downloadsDirPath: downloadsDir.path,
    );
    addTearDown(cache.close);
    final downloads = Downloads(cache);
    addTearDown(downloads.dispose);
    final dir = Directory.systemTemp.createTempSync('nt-menu-state');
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
    final state = AppState(
      tube: tube,
      player: player,
      art: art,
      config: SysConfig(configPath: '${dir.path}/config.properties'),
      openUrl: (_) async {},
      downloads: downloads,
    );
    addTearDown(state.dispose);

    return state;
  }

  Future<void> pumpMenu(WidgetTester tester, AppState state) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(children: downloadMenuItems(state, _track)),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('a copy the cache holds still offers a voluntary download', (
    tester,
  ) async {
    final cacheDir = Directory.systemTemp.createTempSync('nt-menu-cache');
    addTearDown(() => cacheDir.deleteSync(recursive: true));
    final downloadsDir = Directory.systemTemp.createTempSync('nt-menu-dl');
    addTearDown(() => downloadsDir.deleteSync(recursive: true));
    // The queue downloaded it on its own: on disk, not kept.
    final state = await boot(cacheDir, cacheDir, downloadsDir);

    await pumpMenu(tester, state);

    expect(find.text('Download'), findsOneWidget);
    expect(find.text('Remove download'), findsNothing);
  });

  testWidgets('a kept download is offered for removal', (tester) async {
    final cacheDir = Directory.systemTemp.createTempSync('nt-menu-cache');
    addTearDown(() => cacheDir.deleteSync(recursive: true));
    final downloadsDir = Directory.systemTemp.createTempSync('nt-menu-dl');
    addTearDown(() => downloadsDir.deleteSync(recursive: true));
    final state = await boot(downloadsDir, cacheDir, downloadsDir);

    await pumpMenu(tester, state);

    expect(find.text('Remove download'), findsOneWidget);
    expect(find.text('Download'), findsNothing);
  });
}
