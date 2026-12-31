// The album/playlist view's top-right ⋮ uses the same popup-menu component
// as the playlist header, and carries the actions the page's header no
// longer does: queue the record, read its info, copy its link.

import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/artwork/artwork_store.dart';
import 'package:nixietube/core/innertube/inner_tube.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/core/player/player_controller.dart';
import 'package:nixietube/sys/lastfm.dart';
import 'package:nixietube/sys/sys_config.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/screens/album_detail_screen.dart';
import 'package:nixietube/ui/state/album_detail_providers.dart';
import 'package:nixietube/ui/state/app_state_provider.dart';
import 'package:nixietube/ui/state/player_providers.dart'
    show playerControllerProvider;
import 'package:nixietube/ui/theme.dart';
import 'package:nixietube/ui/widgets/more_menu_button.dart';

import 'fakes.dart';

/// The album the fixtures open, and the one track it lists.
const _trackId = 't1';

/// The track already playing in the queue tests.
const _playingId = 'p1';

class _AlbumTube extends InnerTube {
  @override
  Future<AlbumDetail?> album(
    String browseId, {
    bool audioTracks = true,
  }) async => const AlbumDetail(
    title: 'Album',
    subtitle: 'Artist',
    description: 'A great album about things.',
    thumbnails: [],
    tracks: [Track(videoId: _trackId, title: 'One', durationSec: 100)],
    artist: ArtistRef('Artist', browseId: 'UCartist'),
  );
}

/// Boots the real state over a temp dir and opens the album page.
Future<AppState> _pumpAlbum(WidgetTester tester) async {
  final dir = Directory.systemTemp.createTempSync('nt-detail-menu-test');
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
  final lastfm = LastFmService(config: state.config);
  addTearDown(lastfm.dispose);
  state.go(
    Screen.detail,
    detail: const BrowseItem(
      title: 'Album',
      subtitle: 'Artist',
      browseId: 'MPREb_album',
      thumbnails: [],
    ),
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        appStateProvider.overrideWith(() => state),
        playerControllerProvider.overrideWithValue(state.player),
        albumDetailRepositoryProvider.overrideWithValue(
          AlbumDetailRepository(tube: tube),
        ),
        ratingsServiceProvider.overrideWithValue(state.rating),
      ],
      child: MaterialApp(
        theme: buildTheme(),
        home: const Scaffold(
          body: AlbumDetailScreen(),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();

  return state;
}

/// Opens the ⋮ and settles the popup.
Future<void> _openMenu(WidgetTester tester) async {
  await tester.tap(find.byTooltip('More actions'));
  await tester.pump();
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('album view menu offers the popup actions', (tester) async {
    await _pumpAlbum(tester);

    expect(find.byType(MoreMenuButton), findsOneWidget);
    // The ⋮ is the app's standard trigger: a flat icon button, not a
    // tonal or text-styled M3E button.
    final trigger = tester.widget<IconButton>(
      find.descendant(
        of: find.byType(MoreMenuButton),
        matching: find.byType(IconButton),
      ),
    );
    expect(trigger.tooltip, 'More actions');
    expect(trigger.style?.backgroundColor, isNull);
    await _openMenu(tester);

    expect(find.text('Add to queue'), findsOneWidget);
    expect(find.text('Album info'), findsOneWidget);
    expect(find.text('Copy link'), findsOneWidget);
    expect(find.text('Shuffle'), findsNothing);
    expect(find.text('Play all'), findsNothing);

    await tester.tap(find.text('Album info'));
    await tester.pump();
    await tester.pumpAndSettle();

    // The description shows both in the page header and the dialog; the
    // dialog's copy is the second one in the tree.
    expect(find.text('A great album about things.'), findsNWidgets(2));
    await tester.tap(find.byTooltip('Close'));
    await tester.pump();
    await tester.pumpAndSettle();
  });

  testWidgets('the menu queues the record behind the queue already loaded', (
    tester,
  ) async {
    final state = await _pumpAlbum(tester);
    state.player.replaceQueue(const [
      Track(videoId: _playingId, title: 'Playing', durationSec: 200),
    ]);
    await tester.pump();
    await _openMenu(tester);

    await tester.tap(find.text('Add to queue'));
    await tester.pumpAndSettle();

    expect(state.player.state.queue.map((t) => t.videoId).toList(), [
      _playingId,
      _trackId,
    ]);
    // The row that was playing keeps the desk.
    expect(state.player.state.index, 0);
    expect(find.text('Added 1 song to the queue'), findsOneWidget);
  });

  testWidgets('an empty player starts the record instead', (tester) async {
    final state = await _pumpAlbum(tester);
    await _openMenu(tester);

    await tester.tap(find.text('Add to queue'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    // Queueing into a stopped player would be a silent no-op, so the press
    // starts the record; playback is its own feedback.
    expect(state.playerState.current?.videoId, _trackId);
    expect(find.text('Added 1 song to the queue'), findsNothing);
  });
}
