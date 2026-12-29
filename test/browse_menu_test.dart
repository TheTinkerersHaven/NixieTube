// Tests for the browsable card's menus: the right-click/hold menu carries
// the record actions, and queueing a whole album loads it and puts it
// behind what is playing.

import 'dart:io';

import 'package:flutter/gestures.dart' show kSecondaryMouseButton;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/artwork/artwork_store.dart';
import 'package:nixietube/core/innertube/inner_tube.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/core/player/player_controller.dart';
import 'package:nixietube/sys/sys_config.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/state/app_state_provider.dart';
import 'package:nixietube/ui/widgets/browse_menu.dart';
import 'package:nixietube/ui/widgets/track_menu_scope.dart';

import 'fakes.dart';
import 'mock_dio.dart';

/// The album the card stands for, and the songs it holds.
const _albumId = 'MPREb_album';
const _songIds = ['a1', 'a2'];

/// The song already playing when the queue action is pressed.
const _playingId = 'p1';

/// A card the tests press.
const _cardSize = 160.0;

class _AlbumTube extends InnerTube {
  _AlbumTube() : super(dio: mockDio((_) async => (404, '{}')));

  @override
  Future<AlbumDetail?> album(
    String browseId, {
    bool audioTracks = true,
  }) async => const AlbumDetail(
    title: 'Record',
    subtitle: 'Act',
    description: '',
    thumbnails: [],
    tracks: [
      Track(videoId: 'a1', title: 'One', durationSec: 100),
      Track(videoId: 'a2', title: 'Two', durationSec: 200),
    ],
  );
}

/// Boots the real state over a temp dir.
Future<AppState> _boot() async {
  final dir = Directory.systemTemp.createTempSync('nt-browse-menu-test');
  addTearDown(() => dir.deleteSync(recursive: true));
  final tube = _AlbumTube();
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

  return state;
}

const _albumItem = BrowseItem(
  title: 'Record',
  subtitle: 'Act',
  browseId: _albumId,
  thumbnails: [],
);

Future<void> _pumpCard(WidgetTester tester, AppState state) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [appStateProvider.overrideWith(() => state)],
      child: MaterialApp(
        home: Scaffold(
          body: TrackMenuScope(
            coordinator: TrackMenuCoordinator(),
            child: const Center(
              child: BrowseMenuTarget(
                item: _albumItem,
                // A painted box: a bare SizedBox hit-tests nothing, so the
                // press would never reach the menu behind it.
                child: ColoredBox(
                  color: Color(0xFF808080),
                  child: SizedBox(width: _cardSize, height: _cardSize),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

Future<void> _rightClick(WidgetTester tester) async {
  final gesture = await tester.startGesture(
    tester.getCenter(find.byType(BrowseMenuTarget)),
    buttons: kSecondaryMouseButton,
  );
  await gesture.up();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 200));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a card menu offers the record actions', (tester) async {
    final state = await _boot();
    await _pumpCard(tester, state);
    await _rightClick(tester);

    expect(find.text('Play'), findsOneWidget);
    expect(find.text('Shuffle'), findsOneWidget);
    expect(find.text('Add to queue'), findsOneWidget);
    expect(find.text('Open'), findsOneWidget);
  });

  testWidgets('Add to queue loads the album and puts it behind the queue', (
    tester,
  ) async {
    final state = await _boot();
    // Something already playing: the press has a queue to land behind.
    state.player.replaceQueue(const [
      Track(videoId: _playingId, title: 'Playing', durationSec: 200),
    ]);
    await _pumpCard(tester, state);
    await _rightClick(tester);

    await tester.tap(find.text('Add to queue'));
    await tester.pumpAndSettle();

    expect(state.player.state.queue.map((t) => t.videoId).toList(), [
      _playingId,
      ..._songIds,
    ]);
    expect(state.player.state.index, 0);
    expect(find.text('Added 2 songs to the queue'), findsOneWidget);
  });
}
