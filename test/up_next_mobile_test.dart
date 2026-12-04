// Phones: the Up next rows keep their drag handle but drop the ⋮ — the
// queue's menu opens on a long press instead, where the row-local menu is
// switched off (the sheet owns its actions).

import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/artwork/artwork_store.dart';
import 'package:nixietube/core/innertube/inner_tube.dart';
import 'package:nixietube/core/innertube/stream_resolver.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/core/player/player_controller.dart';
import 'package:nixietube/sys/platform_features.dart';
import 'package:nixietube/sys/sys_config.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/screens/now_playing_screen.dart';
import 'package:nixietube/ui/widgets/track_row.dart';
import 'package:provider/provider.dart';

import 'fakes.dart';

/// InnerTube stub: no network, no retry timers outliving the test.
class _QuietTube extends InnerTube {
  @override
  Future<Track> enrichTrack(Track track) async => track;

  @override
  Future<List<Track>> enrichTracks(
    List<Track> tracks, {
    int concurrency = 8,
  }) async => tracks;

  @override
  Future<RatingStatus> rating(String videoId) async => RatingStatus.unknown;

  @override
  Future<Map<String, RatingStatus>> ratings(
    List<String> videoIds, {
    int concurrency = 8,
  }) async => {};

  @override
  Future<List<Track>> upNext(String videoId, {String? playlistId}) async => [];
}

const _queue = [
  Track(
    videoId: 'v1',
    title: 'One',
    artists: [ArtistRef('Uno')],
    durationSec: 200,
  ),
  Track(
    videoId: 'v2',
    title: 'Two',
    artists: [ArtistRef('Dos')],
    durationSec: 200,
  ),
];

/// Pumps the Up next tab of the Now Playing tabs at phone size.
Future<AppState> _bootUpNext(
  WidgetTester tester, {
  Size size = const Size(400, 800),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  final dir = Directory.systemTemp.createTempSync('nt-upnext-mobile');
  addTearDown(() => dir.deleteSync(recursive: true));
  final tube = _QuietTube();
  addTearDown(tube.close);
  final player = PlayerController(
    engine: FakeEngine(),
    tube: tube,
    resolveStream: (id) async =>
        ResolvedStream(url: 'https://x/$id', bitrate: 1),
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
  player.playTracks(_queue);
  await tester.pumpWidget(
    ChangeNotifierProvider.value(
      value: state,
      child: const MaterialApp(home: Scaffold(body: TabsColumn(initialTab: 0))),
    ),
  );
  state.openNow();
  await tester.pump();
  // Bounded pumps: a playing row keeps scheduling frames, so settling here
  // would only wait out the ticker.
  await tester.pump(const Duration(milliseconds: 400));

  return state;
}

void main() {
  testWidgets('phone: the up-next rows drop the ⋮ for the long press', (
    tester,
  ) async {
    await _bootUpNext(tester);

    // The handle is what a phone cannot do without: the queue has to be
    // reorderable by touch.
    expect(find.byIcon(Icons.drag_handle_rounded), findsWidgets);
    // The ⋮ gave its slot up.
    expect(find.byTooltip('More actions'), findsNothing);

    // The menu it used to open is on the long press.
    await tester.longPress(find.byType(TrackRow).first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Remove from queue'), findsOneWidget);
  });

  testWidgets('wide: the up-next rows keep the ⋮ on hover', (tester) async {
    // Desktop window: the row hides its controls until the pointer arrives,
    // and then the ⋮ is there next to the handle.
    await _bootUpNext(tester, size: const Size(1200, 800));

    final row = find.byType(TrackRow).first;
    expect(find.byTooltip('More actions'), findsNothing);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(row));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      find.descendant(of: row, matching: find.byTooltip('More actions')),
      findsOneWidget,
    );
    expect(find.byIcon(Icons.drag_handle_rounded), findsWidgets);
  });

  testWidgets('sideways phone: the wide layout keeps the handle and the hold', (
    tester,
  ) async {
    // The wide layout on a host with no mouse: the handle is not hover-
    // revealed there, so it has to be on screen, and the row's menu has to
    // open from a hold — a right-click never comes.
    debugHostOverride = AppPlatform.android;
    addTearDown(() => debugHostOverride = null);
    await _bootUpNext(tester, size: const Size(1200, 800));

    expect(find.byIcon(Icons.drag_handle_rounded), findsWidgets);

    await tester.longPress(find.byType(TrackRow).first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Remove from queue'), findsOneWidget);
  });
}
