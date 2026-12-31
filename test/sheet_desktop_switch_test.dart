// Bottom sheets dismiss when switching to the desktop layout, and popup /
// right-click menus dismiss when the window is resized.

import 'package:flutter_test/flutter_test.dart';
import 'package:m3e_core/m3e_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/sys/platform_features.dart';
import 'package:nixietube/ui/theme.dart';
import 'package:nixietube/ui/widgets/more_menu_button.dart';
import 'package:nixietube/ui/widgets/song_card.dart';
import 'package:nixietube/ui/widgets/track_menu_scope.dart';

import 'fakes.dart';

const _phoneSize = Size(400, 800);
const _desktopSize = Size(1200, 800);
const _resizedDesktopSize = Size(1050, 760);

const _track = Track(
  videoId: 'v1',
  title: 'Card Song',
  artists: [ArtistRef('Artist One')],
  album: AlbumRef('Album One', year: '2024'),
  durationSec: 210,
);

void _asDesktopHost() {
  debugHostOverride = AppPlatform.linux;
  addTearDown(() => debugHostOverride = null);
}

void main() {
  testWidgets(
    'MoreMenuButton dismisses its mobile action sheet on desktop layout',
    (tester) async {
      _asDesktopHost();
      tester.view.physicalSize = _phoneSize;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final coordinator = TrackMenuCoordinator();
      addTearDown(coordinator.dispose);
      var closedCount = 0;

      await tester.pumpWidget(
        TrackMenuScope(
          coordinator: coordinator,
          child: MaterialApp(
            theme: buildTheme(),
            home: Scaffold(
              body: Stack(
                children: [
                  Center(
                    child: MoreMenuButton(
                      sheetTitle: 'Track',
                      onClose: () => closedCount++,
                      menuChildren: [
                        M3EMenuItemButton(
                          leadingIcon: const Icon(Icons.queue_music_rounded),
                          onPressed: () {},
                          child: const Text('Play next'),
                        ),
                      ],
                    ),
                  ),
                  const TrackMenuRootAnchor(),
                ],
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.byTooltip('More actions'));
      await tester.pumpAndSettle();

      expect(find.byType(BottomSheet), findsOneWidget);
      expect(find.text('Play next'), findsOneWidget);

      tester.view.physicalSize = _desktopSize;
      await tester.pumpAndSettle();

      expect(find.byType(BottomSheet), findsNothing);
      expect(find.byType(M3EMenuItemButton), findsNothing);
      expect(find.text('Play next'), findsNothing);
      expect(closedCount, 1);
    },
  );

  testWidgets(
    'desktop popup menu dismisses when the window resizes',
    (tester) async {
      _asDesktopHost();
      tester.view.physicalSize = _desktopSize;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final coordinator = TrackMenuCoordinator();
      addTearDown(coordinator.dispose);
      var closedCount = 0;

      await tester.pumpWidget(
        TrackMenuScope(
          coordinator: coordinator,
          child: MaterialApp(
            theme: buildTheme(),
            home: Scaffold(
              body: Stack(
                children: [
                  Center(
                    child: MoreMenuButton(
                      onClose: () => closedCount++,
                      menuChildren: [
                        M3EMenuItemButton(
                          onPressed: () {},
                          child: const Text('Start radio'),
                        ),
                      ],
                    ),
                  ),
                  const TrackMenuRootAnchor(),
                ],
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.byTooltip('More actions'));
      await tester.pumpAndSettle();
      expect(find.byType(M3EMenuItemButton), findsOneWidget);
      expect(find.text('Start radio'), findsOneWidget);

      tester.view.physicalSize = _resizedDesktopSize;
      await tester.pumpAndSettle();

      expect(find.byType(M3EMenuItemButton), findsNothing);
      expect(find.text('Start radio'), findsNothing);
      expect(closedCount, 1);
    },
  );

  testWidgets(
    'showSongCard dismisses its mobile bottom sheet on desktop layout',
    (tester) async {
      _asDesktopHost();
      tester.view.physicalSize = _phoneSize;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final state = await bootAppState(tube: FakeTube());
      await tester.pumpWidget(
        playerScope(
          state,
          MaterialApp(
            theme: buildTheme(),
            home: Scaffold(
              body: Center(
                child: Builder(
                  builder: (context) => ElevatedButton(
                    onPressed: () => showSongCard(context, _track),
                    child: const Text('Open card'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open card'));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsOneWidget);
      expect(find.byType(Dialog), findsNothing);

      tester.view.physicalSize = _desktopSize;
      await tester.pumpAndSettle();

      expect(find.byType(BottomSheet), findsNothing);
      expect(find.byType(Dialog), findsNothing);
    },
  );
}
