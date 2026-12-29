// The song card: the row menu's Song info opens a modal with the cover,
// title and artists beside the art and the rest of the info under. A
// compact layout gets a bottom sheet; a wide one gets a centered dialog.

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/ui/theme.dart';
import 'package:nixietube/ui/widgets/artwork_image.dart';
import 'package:nixietube/ui/widgets/song_card.dart';
import 'package:nixietube/ui/widgets/track_row.dart';

import 'fakes.dart';

const _track = Track(
  videoId: 'v1',
  title: 'Card Song',
  artists: [ArtistRef('Artist One'), ArtistRef('Artist Two')],
  album: AlbumRef('Album One', year: '2024'),
  durationSec: 210,
);

// The two layouts and the geometry the presentation tests assert.
const _phoneSize = Size(400, 800);
const _desktopSize = Size(1200, 800);
const _minSheetWidth = 350;
const _sheetEdge = 30;
const _lowerHalf = 600;
const _cardMaxWidth = 560;
const _centerX = 600;
const _centerY = 400;
const _centerTolerance = 80;
const _dxTolerance = 2;

/// Pumps a host with one button that opens the card for [_track] and
/// taps it, leaving the card open.
Future<void> _openCard(WidgetTester tester) async {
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
}

void main() {
  testWidgets('song card is a bottom sheet on a phone', (tester) async {
    tester.view.physicalSize = _phoneSize;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await _openCard(tester);

    expect(find.byKey(const ValueKey('song-card')), findsOneWidget);
    // The header carries the cover slot, title and artists.
    expect(find.text('Card Song'), findsOneWidget);
    expect(find.text('Artist One'), findsOneWidget);
    expect(find.text('Artist Two'), findsOneWidget);
    expect(find.byType(ArtworkImage), findsOneWidget);
    // The header carries the album line; the stats strip holds the three
    // metadata columns, without repeating the identity as labelled rows.
    expect(find.text('Album One'), findsOneWidget);
    expect(find.text('YEAR'), findsOneWidget);
    expect(find.text('LIKES'), findsOneWidget);
    expect(find.text('LISTENS'), findsOneWidget);
    expect(find.text('Duration'), findsOneWidget);
    expect(find.text('Released'), findsNothing);
    expect(find.text('Title'), findsNothing);
    expect(find.text('Artists'), findsNothing);
    // A sheet spans the window and is anchored low, not a centered dialog.
    expect(find.byType(Dialog), findsNothing);
    final card = tester.getRect(find.byKey(const ValueKey('song-card')));
    expect(card.width, greaterThan(_minSheetWidth));
    expect(card.left, lessThan(_sheetEdge));
    expect(card.bottom, greaterThan(_lowerHalf));
  });

  testWidgets('song card is a centered dialog on a wide screen', (
    tester,
  ) async {
    tester.view.physicalSize = _desktopSize;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await _openCard(tester);

    expect(find.byKey(const ValueKey('song-card')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('song-card')),
        matching: find.text('Card Song'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('song-card')),
        matching: find.text('Artist One'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('song-card')),
        matching: find.text('Artist Two'),
      ),
      findsOneWidget,
    );
    expect(find.text('Duration'), findsOneWidget);
    expect(find.byType(Dialog), findsOneWidget);

    final card = tester.getRect(find.byKey(const ValueKey('song-card')));
    expect(card.width, lessThanOrEqualTo(_cardMaxWidth));
    // Centred on the screen, not pinned to an edge.
    expect(card.center.dx, closeTo(_centerX, _dxTolerance));
    expect(card.center.dy, closeTo(_centerY, _centerTolerance));
  });

  testWidgets('the row menu Song info opens the card', (tester) async {
    tester.view.physicalSize = _desktopSize;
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
              child: TrackRow(
                track: _track,
                onPlay: () {},
                showPlaylists: true,
              ),
            ),
          ),
        ),
      ),
    );

    // The ⋮ reveals on hover on a wide layout.
    final hover = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(hover.removePointer);
    await hover.moveTo(tester.getCenter(find.byType(TrackRow)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.tap(find.byTooltip('More actions'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Song info'));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('song-card')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('song-card')),
        matching: find.text('Card Song'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('song-card')),
        matching: find.text('Artist One'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('song-card')),
        matching: find.text('Artist Two'),
      ),
      findsOneWidget,
    );

    state.player.dispose();
    await tester.pump();
  });

  testWidgets('song card opens on the root navigator above the shell bars', (
    tester,
  ) async {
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
            body: Stack(
              children: [
                // A page inside a nested navigator, as the shell's screens
                // are, with a bar painted above it like the mobile shell.
                Navigator(
                  onGenerateRoute: (_) => MaterialPageRoute<void>(
                    builder: (context) => Center(
                      child: ElevatedButton(
                        onPressed: () => showSongCard(context, _track),
                        child: const Text('Open nested'),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: Container(
                    key: const ValueKey('shell-bar'),
                    height: 100,
                    color: Colors.black,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open nested'));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('song-card')), findsOneWidget);
    final cardNavigator = Navigator.of(
      tester.element(find.byKey(const ValueKey('song-card'))),
    );
    final rootNavigator = tester.state<NavigatorState>(
      find.byType(Navigator).first,
    );
    expect(identical(cardNavigator, rootNavigator), isTrue);

    state.player.dispose();
    await tester.pump();
  });
}
