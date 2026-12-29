// The Now Playing overflow menu carries the download entry: the same one the
// track rows show, for the song on screen. A copy the queue's own download
// left in the cache still offers Download, and a kept file offers its
// removal.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/artwork/artwork_store.dart';
import 'package:nixietube/core/innertube/stream_resolver.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/core/player/audio_cache.dart';
import 'package:nixietube/core/player/downloads.dart';
import 'package:nixietube/core/player/player_controller.dart';
import 'package:nixietube/core/player/player_state.dart';
import 'package:nixietube/sys/platform_features.dart';
import 'package:nixietube/sys/sys_config.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/screens/now_playing_desktop.dart';
import 'package:nixietube/ui/screens/now_playing_mobile.dart';
import 'package:nixietube/ui/theme.dart';
import 'package:nixietube/ui/widgets/more_menu_button.dart';

import 'fakes.dart';

const _track = Track(
  videoId: 'v1',
  title: 'Song',
  artists: [ArtistRef('Artist')],
  durationSec: 200,
);

/// The stored file's bytes, arbitrary but distinctive.
const _body = [1, 2, 3, 4];

/// The two window shapes the stage has: a phone's page and a desktop one.
const _phoneSize = Size(400, 800);
const _desktopSize = Size(1200, 800);

void main() {
  /// Boots a state over temp dirs and shows [body]. [seed] writes a file
  /// into the cache or downloads directory before the first frame, to stand
  /// for what a download left behind.
  Future<void> boot(
    WidgetTester tester, {
    required Widget body,
    required Size size,
    void Function(Directory cacheDir, Directory downloadsDir)? seed,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final dir = Directory.systemTemp.createTempSync('nt-now-menu');
    addTearDown(() => dir.deleteSync(recursive: true));
    final cacheDir = Directory('${dir.path}/cache')..createSync();
    final downloadsDir = Directory('${dir.path}/downloads')..createSync();
    seed?.call(cacheDir, downloadsDir);

    final cache = AudioCache(
      resolveUrl: (_) async => null,
      dirPath: cacheDir.path,
      downloadsDirPath: downloadsDir.path,
    );
    addTearDown(cache.close);
    final downloads = Downloads(cache);
    addTearDown(downloads.dispose);
    final tube = FakeTube();
    addTearDown(tube.close);
    final player = PlayerController(
      engine: FakeEngine(),
      tube: tube,
      resolveStream: (id) async =>
          ResolvedStream(url: 'https://x/$id', bitrate: 1),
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

    await tester.pumpWidget(
      playerScope(
        state,
        MaterialApp(
          theme: buildTheme(),
          home: Scaffold(body: body),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> openMenu(WidgetTester tester) async {
    await tester.tapAt(tester.getCenter(find.byTooltip('More actions')));
    await tester.pumpAndSettle();
  }

  testWidgets('the phone menu offers the download the track lacks', (
    tester,
  ) async {
    await boot(
      tester,
      size: _phoneSize,
      body: const NowPlayingMobile(
        track: _track,
        signedIn: true,
        libraryAvailable: true,
        hasQueue: true,
        sleepMode: SleepTimerMode.off,
        sleepEndsAt: null,
      ),
    );
    await openMenu(tester);

    // The phone's ⋮ is the same shared component as the album/playlist
    // page's, not a bespoke menu button.
    expect(find.byType(MoreMenuButton), findsOneWidget);
    expect(find.text('Download'), findsOneWidget);
    expect(find.text('Remove download'), findsNothing);
  });

  testWidgets('the desktop menu removes a kept download', (tester) async {
    await boot(
      tester,
      size: _desktopSize,
      seed: (cacheDir, downloadsDir) =>
          File('${downloadsDir.path}/v1.audio').writeAsBytesSync(_body),
      body: const NowPlayingDesktop(
        track: _track,
        signedIn: true,
        libraryAvailable: true,
        hasQueue: true,
        sleepMode: SleepTimerMode.off,
        sleepEndsAt: null,
      ),
    );
    await openMenu(tester);

    expect(find.text('Remove download'), findsOneWidget);
    expect(find.text('Download'), findsNothing);
  });

  testWidgets('the phone menu shares, and copies, on a phone', (tester) async {
    debugHostOverride = AppPlatform.android;
    addTearDown(() => debugHostOverride = null);
    await boot(
      tester,
      size: _phoneSize,
      body: const NowPlayingMobile(
        track: _track,
        signedIn: true,
        libraryAvailable: true,
        hasQueue: true,
        sleepMode: SleepTimerMode.off,
        sleepEndsAt: null,
      ),
    );
    await openMenu(tester);

    // The panel is the Android chooser; the copy entry beside it is what the
    // old "Share link" always did, now named for it.
    expect(find.text('Share'), findsOneWidget);
    expect(find.text('Copy link'), findsOneWidget);
    expect(find.text('Share link'), findsNothing);
  });

  testWidgets("the desktop menu ignores a copy the queue cached by itself", (
    tester,
  ) async {
    await boot(
      tester,
      size: _desktopSize,
      seed: (cacheDir, downloadsDir) =>
          File('${cacheDir.path}/v1.audio').writeAsBytesSync(_body),
      body: const NowPlayingDesktop(
        track: _track,
        signedIn: true,
        libraryAvailable: true,
        hasQueue: true,
        sleepMode: SleepTimerMode.off,
        sleepEndsAt: null,
      ),
    );
    await openMenu(tester);

    expect(find.text('Download'), findsOneWidget);
    expect(find.text('Remove download'), findsNothing);
  });
}
