// Tests for the artist wordmark: the name holds the hero until a logo
// lands, a cut-out logo takes its place, the Appearance toggle keeps the
// name, and a monochrome mark is shaded only when it would vanish.

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/artwork/artwork_store.dart';
import 'package:nixietube/core/innertube/inner_tube.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/state/app_state_provider.dart';
import 'package:nixietube/ui/theme.dart';
import 'package:nixietube/ui/widgets/artist_wordmark.dart';

import 'fakes.dart';

/// The fixture mark: an opaque bar on a transparent canvas.
const _markWidthPx = 60;
const _markHeightPx = 20;
const _markInsetPx = 4;
const _markRed = 230;
const _markGreen = 90;
const _markBlue = 30;
const _greyChannel = 128;
const _opaqueAlpha = 255;

/// Longer than the widget's own swap, so the transition is finished when a
/// test looks at the result.
const _settleMs = 600;

/// Lines of the artist title the wordmark is allowed to fill, down and
/// across.
const _wordmarkLines = 2.5;
const _wordmarkWidthLines = 7.5;

/// A window narrower than the wordmark's width ceiling, so the room the
/// hero has is what limits it.
const _narrowHostWidth = 240.0;

/// Slack allowed when a measured height is compared with the one the style
/// asks for: a text line is a multiple, never an exact pixel count.
const _boxTolerance = 0.01;

/// Luminance of a mark that is nearly white, and of one that is mid-grey.
const _whiteMark = 0.95;
const _midMark = 0.5;

/// The artist the fixtures are about.
const _artist = 'Porter Robinson';

/// A mark on a transparent canvas; [red] and friends say what it is drawn
/// in, so a test can hand the widget a grey one instead of a coloured one.
Uint8List _wordmarkPng({
  int red = _markRed,
  int green = _markGreen,
  int blue = _markBlue,
}) {
  final image = img.Image(
    width: _markWidthPx,
    height: _markHeightPx,
    numChannels: _rgbaChannels,
  );
  for (var y = _markInsetPx; y < _markHeightPx - _markInsetPx; y++) {
    for (var x = _markInsetPx; x < _markWidthPx - _markInsetPx; x++) {
      image.setPixelRgba(x, y, red, green, blue, _opaqueAlpha);
    }
  }

  return Uint8List.fromList(img.encodePng(image));
}

/// Channels in the RGBA fixture.
const _rgbaChannels = 4;

/// The cut-out the widget is handed when there is a wordmark to draw.
LogoCutout _cutout({
  bool monochrome = false,
  double luminance = _midMark,
}) => LogoCutout(
  png: _wordmarkPng(
    red: monochrome ? _greyChannel : _markRed,
    green: monochrome ? _greyChannel : _markGreen,
    blue: monochrome ? _greyChannel : _markBlue,
  ),
  monochrome: monochrome,
  luminance: luminance,
);

Future<Widget> _host(Widget wordmark, {AppState? state}) async {
  final resolved = state ?? await bootAppState(tube: FakeTube());

  return ProviderScope(
    overrides: [appStateProvider.overrideWith(() => resolved)],
    child: MaterialApp(
      home: Scaffold(body: Center(child: wordmark)),
    ),
  );
}

/// Pumps until the swap has finished.
Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: _settleMs));
}

void main() {
  testWidgets('the name holds the hero until a logo lands', (tester) async {
    final pending = Completer<LogoCutout>();
    await tester.pumpWidget(
      await _host(
        ArtistWordmark(
          name: _artist,
          compact: false,
          loadWordmark: (_) => pending.future,
        ),
      ),
    );
    await tester.pump();
    expect(find.text(_artist), findsOneWidget);
    expect(find.byType(Image), findsNothing);

    // A logo with nothing transparent in it is no logo: the name stays.
    pending.complete(LogoCutout.none);
    await _settle(tester);
    expect(find.text(_artist), findsOneWidget);
    expect(find.byType(Image), findsNothing);
  });

  testWidgets("a wordmark takes the name's place", (tester) async {
    await tester.pumpWidget(
      await _host(
        ArtistWordmark(
          name: _artist,
          compact: false,
          loadWordmark: (_) => Future.value(_cutout()),
        ),
      ),
    );
    await _settle(tester);

    expect(find.text(_artist), findsNothing);
    expect(find.byType(Image), findsOneWidget);
    // The image still names the artist, so a screen reader is not left with
    // an unlabelled picture.
    final image = tester.widget<Image>(find.byType(Image));
    expect(image.semanticLabel, _artist);
    expect(image.fit, BoxFit.contain);
  });

  testWidgets(
    'the wordmark gets two and a half lines down, seven and a half across',
    (tester) async {
      await tester.pumpWidget(
        await _host(
          ArtistWordmark(
            name: _artist,
            compact: false,
            loadWordmark: (_) => Future.value(_cutout()),
          ),
        ),
      );
      await _settle(tester);

      final box = tester.getSize(
        find
            .ancestor(of: find.byType(Image), matching: find.byType(SizedBox))
            .first,
      );
      final titleLine = artistTitleHeight(
        tester.element(find.byType(ArtistWordmark)),
      );
      expect(box.height, closeTo(titleLine * _wordmarkLines, _boxTolerance));
      expect(
        box.width,
        closeTo(titleLine * _wordmarkWidthLines, _boxTolerance),
      );
      // The ratio itself is kept by the fit, whatever the image's shape.
      expect(tester.widget<Image>(find.byType(Image)).fit, BoxFit.contain);
    },
  );

  testWidgets('a window narrower than the ceiling sets the width', (
    tester,
  ) async {
    await tester.pumpWidget(
      await _host(
        SizedBox(
          width: _narrowHostWidth,
          child: ArtistWordmark(
            name: _artist,
            compact: true,
            loadWordmark: (_) => Future.value(_cutout()),
          ),
        ),
      ),
    );
    await _settle(tester);

    final box = tester.getSize(
      find
          .ancestor(of: find.byType(Image), matching: find.byType(SizedBox))
          .first,
    );
    expect(box.width, closeTo(_narrowHostWidth, _boxTolerance));
  });

  testWidgets('a phone layout keeps the wordmark centred', (tester) async {
    await tester.pumpWidget(
      await _host(
        ArtistWordmark(
          name: _artist,
          compact: true,
          loadWordmark: (_) => Future.value(_cutout()),
        ),
      ),
    );
    await _settle(tester);

    final image = tester.widget<Image>(find.byType(Image));
    // The hero row sits at the bottom of the banner, so the mark rests on
    // the baseline the name would, centred across a phone's width; a wide
    // layout puts it on the left gutter instead.
    expect(image.alignment, Alignment.bottomCenter);
  });

  testWidgets('a monochrome mark is shaded only when it would vanish', (
    tester,
  ) async {
    final state = await bootAppState(tube: FakeTube());
    Future<void> show(
      LogoCutout cutout, {
      required bool dark,
      required String name,
    }) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [appStateProvider.overrideWith(() => state)],
          child: MaterialApp(
            theme: ThemeData(
              brightness: dark ? Brightness.dark : Brightness.light,
            ),
            home: Scaffold(
              body: Center(
                // A fresh widget each case, so the previous mark's state is not
                // reused and each case resolves its own.
                child: ArtistWordmark(
                  key: ValueKey(name),
                  name: _artist,
                  compact: false,
                  loadWordmark: (_) => Future.value(cutout),
                ),
              ),
            ),
          ),
        ),
      );
      await _settle(tester);
    }

    // A white mark on a light page: recoloured to the page's own ink.
    await show(
      _cutout(monochrome: true, luminance: _whiteMark),
      dark: false,
      name: 'light-white',
    );
    expect(find.byType(ColorFiltered), findsOneWidget);

    // The same mark on a dark page is already legible.
    await show(
      _cutout(monochrome: true, luminance: _whiteMark),
      dark: true,
      name: 'dark-white',
    );
    expect(find.byType(ColorFiltered), findsNothing);

    // A coloured mark keeps its colour whatever the page is.
    await show(
      _cutout(luminance: _whiteMark),
      dark: false,
      name: 'light-coloured',
    );
    expect(find.byType(ColorFiltered), findsNothing);
  });

  testWidgets('without a service or a loader the name stays', (tester) async {
    await tester.pumpWidget(
      await _host(const ArtistWordmark(name: _artist, compact: false)),
    );
    await _settle(tester);

    expect(find.text(_artist), findsOneWidget);
    expect(find.byType(Image), findsNothing);
  });

  testWidgets('the Appearance toggle keeps the name and asks nothing', (
    tester,
  ) async {
    final tube = InnerTube();
    addTearDown(tube.close);
    final state = await bootAppState(tube: tube);
    state.config.showArtistLogos = false;
    var loads = 0;
    await tester.pumpWidget(
      await _host(
        ArtistWordmark(
          name: _artist,
          compact: false,
          loadWordmark: (_) {
            loads++;

            return Future.value(_cutout());
          },
        ),
        state: state,
      ),
    );
    await _settle(tester);

    expect(find.text(_artist), findsOneWidget);
    expect(find.byType(Image), findsNothing);
    expect(loads, 0);
  });
}
