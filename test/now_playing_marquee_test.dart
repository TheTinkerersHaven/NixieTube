// The desktop stage's identity line: a title wider than its column fades at
// the edge, scrolls to its hidden end while the pointer rests on it, and
// glides back when the pointer leaves.

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/core/player/player_state.dart';
import 'package:nixietube/ui/screens/now_playing_desktop.dart';
import 'package:nixietube/ui/theme.dart';
import 'package:provider/provider.dart';

import 'fakes.dart';

/// Long enough to outrun the cover-wide column at any test window.
const _longTitle =
    'A Very Long Song Title That Keeps Going And Going Past Its Column';

const _track = Track(
  videoId: 'v1',
  title: _longTitle,
  artists: [ArtistRef('Artist')],
  durationSec: 200,
);

/// The window the stage is pumped in.
const _window = Size(900, 800);

void main() {
  testWidgets('hovering a clipped title scrolls it, leaving glides it back', (
    tester,
  ) async {
    tester.view.physicalSize = _window;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final state = await bootAppState(tube: FakeTube());

    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: MultiProvider(
          providers: [ChangeNotifierProvider.value(value: state)],
          child: const Scaffold(
            body: NowPlayingDesktop(
              track: _track,
              signedIn: false,
              libraryAvailable: false,
              hasQueue: false,
              sleepMode: SleepTimerMode.off,
              sleepEndsAt: null,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final title = find.text(_longTitle);
    expect(title, findsOneWidget);
    final position = Scrollable.of(tester.element(title)).position;
    expect(position.pixels, 0);

    // The text box is as wide as the line, most of it clipped: the pointer
    // goes to a point the column actually shows, not the middle of the glyphs.
    final shown = tester.getRect(title).topLeft;
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: const Offset(8, 8));
    await tester.pump();
    await gesture.moveTo(shown + const Offset(60, 13));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    // Under the pointer the line travels towards the part the column hides.
    expect(position.maxScrollExtent, greaterThan(0));
    expect(position.pixels, greaterThan(0));

    await gesture.moveTo(const Offset(8, 8));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    // Off it, the line returns to its start.
    expect(position.pixels, 0);
  });
}
