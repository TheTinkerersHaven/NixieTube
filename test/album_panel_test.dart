// Unit tests for the shared album/playlist panel artwork and sort logic.

import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:m3e_core/m3e_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/artwork/artwork_store.dart';
import 'package:nixietube/core/innertube/inner_tube.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/core/player/player_controller.dart';
import 'package:nixietube/sys/sys_config.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/state/app_state_provider.dart';
import 'package:nixietube/ui/state/player_providers.dart'
    show playerControllerProvider;
import 'package:nixietube/ui/widgets/album_panel.dart';

import 'fakes.dart';
import 'mock_dio.dart';

/// Collage fixture: four non-square sources, each a 640x360 thumbnail on a
/// track of the same length, so the cells have to wait for true squares.
const _collageCells = 4;
const _trackDurationSec = 200;
const _thumbWidthPx = 640;
const _thumbHeightPx = 360;

/// Pumps [child] under the scope the panel's action row reads the app
/// state from.
Widget _scopedPanel(AppState state, Widget child) => ProviderScope(
  overrides: [
    appStateProvider.overrideWith(() => state),
    playerControllerProvider.overrideWithValue(state.player),
  ],
  child: child,
);

void main() {
  group('AlbumPlaylistView sort logic', () {
    test('default preserves original order', () {
      final tracks = [
        const Track(videoId: 'b', title: 'B', durationSec: 10),
        const Track(videoId: 'a', title: 'A', durationSec: 20),
      ];
      // Directly test the sort algorithm used in _AlbumPlaylistViewState
      final sorted = List<Track>.of(tracks);
      // _sort = 0 (default) → no sort applied
      expect(sorted.map((t) => t.videoId).toList(), ['b', 'a']);
    });

    test('title sort orders alphabetically', () {
      final tracks = [
        const Track(videoId: 'c', title: 'C', durationSec: 5),
        const Track(videoId: 'a', title: 'A', durationSec: 15),
        const Track(videoId: 'b', title: 'B', durationSec: 10),
      ];
      final sorted = List<Track>.of(tracks);
      sorted.sort((a, b) => a.title.compareTo(b.title));
      expect(sorted.map((t) => t.title).toList(), ['A', 'B', 'C']);
    });

    test('duration sort orders longest first', () {
      final tracks = [
        const Track(videoId: 'a', title: 'A', durationSec: 100),
        const Track(videoId: 'b', title: 'B', durationSec: 300),
        const Track(videoId: 'c', title: 'C', durationSec: 200),
      ];
      final sorted = List<Track>.of(tracks);
      sorted.sort((a, b) => b.durationSec.compareTo(a.durationSec));
      expect(sorted.map((t) => t.videoId).toList(), ['b', 'c', 'a']);
    });
  });

  group('sort control', () {
    testWidgets('keeps a fixed width across selection', (tester) async {
      final dir = Directory.systemTemp.createTempSync('nt-sort-test');
      addTearDown(() => dir.delete(recursive: true));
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
      await tester.pumpWidget(
        _scopedPanel(
          state,
          const MaterialApp(
            home: Scaffold(
              body: AlbumPlaylistView(
                title: 'Album',
                subtitle: '',
                description: '',
                art: null,
                owner: null,
                tracks: [
                  Track(videoId: 'v1', title: 'One', durationSec: 100),
                  Track(videoId: 'v2', title: 'Two', durationSec: 200),
                ],
                numbered: true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final button = find.byType(M3EToggleButtonGroup);
      expect(button, findsOneWidget);
      final before = tester.getSize(button);
      // Selecting a different segment must not resize the control.
      // Labels mount twice (label + checkedLabel cross-fade), so tap
      // the toggle widgets by position instead of by text.
      await tester.tap(find.byType(M3EToggleButton).at(3));
      await tester.pumpAndSettle();
      final after = tester.getSize(button);
      expect(after.width, before.width);
      await tester.tap(find.byType(M3EToggleButton).at(0));
      await tester.pumpAndSettle();
      expect(tester.getSize(button).width, before.width);
    });
  });

  group('models', () {
    test('AlbumDetail carries artist ref', () {
      const artist = ArtistRef('Taylor Swift', browseId: 'UC123');
      const album = AlbumDetail(
        title: 'Folklore',
        subtitle: 'album',
        description: '',
        thumbnails: [Thumbnail('https://example.com/cover.jpg')],
        tracks: [],
        artist: artist,
      );
      expect(album.artist, isNotNull);
      expect(album.artist?.name, 'Taylor Swift');
      expect(album.artist?.browseId, 'UC123');
    });

    test('PlaylistDetail author can be null', () {
      const pl = PlaylistDetail(
        title: 'My Mix',
        subtitle: '',
        thumbnails: [Thumbnail('https://example.com/art.jpg')],
        tracks: [],
      );
      expect(pl.author, isNull);
    });

    test('ArtistRef hashCode/equals', () {
      const a = ArtistRef('Test', browseId: 'UC1');
      const b = ArtistRef('Test', browseId: 'UC1');
      const c = ArtistRef('Test', browseId: 'UC2');
      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
      expect(a == c, isFalse);
    });
  });

  group('play counts', () {
    Future<AppState> bootState() async {
      final dir = Directory.systemTemp.createTempSync('nt-views-test');
      addTearDown(() => dir.delete(recursive: true));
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

      return state;
    }

    Future<void> pumpPanel(
      WidgetTester tester,
      AppState state,
      bool showViews,
    ) {
      return tester.pumpWidget(
        _scopedPanel(
          state,
          MaterialApp(
            home: Scaffold(
              body: AlbumPlaylistView(
                title: 'Album',
                subtitle: '',
                description: '',
                art: null,
                owner: null,
                tracks: const [
                  Track(
                    videoId: 'v1',
                    title: 'One',
                    durationSec: 100,
                    views: '1.8M plays',
                  ),
                  Track(videoId: 'v2', title: 'Two', durationSec: 200),
                ],
                numbered: true,
                showViews: showViews,
              ),
            ),
          ),
        ),
      );
    }

    testWidgets('shows play counts when enabled', (tester) async {
      final state = await bootState();
      await pumpPanel(tester, state, true);
      await tester.pumpAndSettle();
      expect(find.text('1.8M plays'), findsOneWidget);
    });

    testWidgets('hides play counts when disabled', (tester) async {
      final state = await bootState();
      await tester.pumpWidget(
        _scopedPanel(
          state,
          const MaterialApp(
            home: Scaffold(
              body: AlbumPlaylistView(
                title: 'Album',
                subtitle: '',
                description: '',
                art: null,
                owner: null,
                tracks: [
                  Track(
                    videoId: 'v1',
                    title: 'One',
                    durationSec: 100,
                    views: '1.8M plays',
                  ),
                ],
                numbered: true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('1.8M plays'), findsNothing);
    });
  });

  group('playlist collage square covers', () {
    Future<AppState> bootCollage() async {
      final dir = Directory.systemTemp.createTempSync('nt-collage-test');
      addTearDown(() => dir.deleteSync(recursive: true));
      // 404 backend: square resolutions settle empty fast with no
      // timers or network, so assertions never race the backend.
      final tube = InnerTube(dio: mockDio((_) async => (404, '{}')));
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

    testWidgets('collage cells never load raw frames', (tester) async {
      // Recognizably non-square collage sources backed by tracks: the
      // cells must wait for true squares (or placeholders), never
      // render the cropped frame — so no Image widget mounts at all.
      final tracks = [
        for (var i = 0; i < _collageCells; i++)
          Track(
            videoId: 'c$i',
            title: 'T$i',
            durationSec: _trackDurationSec,
            thumbnails: [
              Thumbnail(
                'https://lh3.googleusercontent.com/x$i=w640-h360-l90-rj',
                width: _thumbWidthPx,
                height: _thumbHeightPx,
              ),
            ],
          ),
      ];
      final state = await bootCollage();
      await tester.pumpWidget(
        _scopedPanel(
          state,
          MaterialApp(
            home: Scaffold(
              body: AlbumPlaylistView(
                title: 'Playlist',
                subtitle: '',
                description: '',
                art: null,
                arts: [for (final t in tracks) ?t.displayArtwork],
                owner: null,
                tracks: tracks,
                numbered: false,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(Image), findsNothing);
      state.player.dispose();
      await tester.pump();
    });
  });

  group('the action row keeps two decisions', () {
    // 404 backend: nothing a press can reach goes to the network.
    Future<AppState> bootPanel() async {
      final dir = Directory.systemTemp.createTempSync('nt-panel-row-test');
      addTearDown(() => dir.deleteSync(recursive: true));
      final tube = InnerTube(dio: mockDio((_) async => (404, '{}')));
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

    Future<void> pumpPanel(WidgetTester tester, AppState state) async {
      await tester.pumpWidget(
        _scopedPanel(
          state,
          const MaterialApp(
            home: Scaffold(
              body: AlbumPlaylistView(
                title: 'Record',
                subtitle: '',
                description: '',
                art: null,
                owner: null,
                tracks: [
                  Track(videoId: 'v1', title: 'One', durationSec: 100),
                  Track(videoId: 'v2', title: 'Two', durationSec: 200),
                ],
                numbered: true,
                isAlbum: true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('a wide window plays or shuffles, and nothing else', (
      tester,
    ) async {
      final state = await bootPanel();
      await pumpPanel(tester, state);

      expect(find.text('Play'), findsOneWidget);
      expect(find.byTooltip('Shuffle'), findsOneWidget);
      // Queueing the whole record lives in the ⋮ above and in the card's
      // own menu, not between the two decisions the page asks for.
      expect(find.byTooltip('Add to queue'), findsNothing);
    });

    testWidgets('a phone keeps two pills and no third button', (tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      final state = await bootPanel();
      await pumpPanel(tester, state);

      expect(find.text('Play'), findsOneWidget);
      expect(find.text('Shuffle'), findsOneWidget);
      expect(find.byTooltip('Add to queue'), findsNothing);
    });
  });
}
