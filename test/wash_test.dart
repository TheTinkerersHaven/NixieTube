// Tests for the Now Playing wash stops: bright palettes collapse toward
// the background (readable text), dark palettes keep their tint, and vivid
// covers are muted so they don't fight the accent.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/state/app_state_provider.dart';
import 'package:nixietube/ui/widgets/palette_backdrop.dart'
    show ArtworkBackdrop, PaletteBackdrop, tameWashTint, washStop;

import 'fakes.dart';

/// Relative luminance: the Rec. 709 weights, so an assertion about
/// readability measures what the eye sees rather than the channel average.
const _lumaRed = 0.2126;
const _lumaGreen = 0.7152;
const _lumaBlue = 0.0722;

/// What a tamed tint may keep: this much saturation and this much lightness,
/// or it would fight the accent it sits behind.
const _maxTamedSaturation = 0.4;
const _maxTamedLightness = 0.2;

/// How far the backdrop's own stops are washed toward the background.
const _washAmount = 0.22;

/// The luma a stop may reach: a white cover collapses to [_whiteTintLuma], a
/// bright yellow one to [_brightTintLuma], and a dark cover keeps its tint
/// below [_darkTintLuma]. A whole washed gradient stays under
/// [_washedStopLuma].
const _whiteTintLuma = 0.22;
const _brightTintLuma = 0.3;
const _darkTintLuma = 0.25;
const _washedStopLuma = 0.15;

/// The stops the backdrop's gradient is built from.
const _washStopCount = 5;

/// Wraps [child] in the root provider scope with the app's state
/// instance, which the backdrop widgets read the accessibility
/// settings from.
Widget withAppState(Widget child, AppState state) => ProviderScope(
  overrides: [appStateProvider.overrideWith(() => state)],
  child: child,
);

double lum(Color c) => _lumaRed * c.r + _lumaGreen * c.g + _lumaBlue * c.b;

void main() {
  group('tameWashTint', () {
    test('a vivid red becomes a muted dark maroon', () {
      final tamed = tameWashTint(const Color(0xFFFF0000));
      final hsl = HSLColor.fromColor(tamed);
      expect(hsl.saturation, lessThan(_maxTamedSaturation));
      expect(hsl.lightness, lessThanOrEqualTo(_maxTamedLightness));
      expect(tamed.r, greaterThan(tamed.b));
    });

    test('a vivid yellow becomes a dark olive', () {
      final tamed = tameWashTint(const Color(0xFFFFFF00));
      final hsl = HSLColor.fromColor(tamed);
      expect(hsl.saturation, lessThan(_maxTamedSaturation));
      expect(hsl.lightness, lessThanOrEqualTo(_maxTamedLightness));
      expect(tamed.r, greaterThan(tamed.b));
      expect(tamed.g, greaterThan(tamed.b));
    });

    test('neutral and dark covers keep their color', () {
      const gray = Color(0xFF808080);
      const deep = Color(0xFF2A2A2A);
      expect(tameWashTint(gray), gray);
      expect(tameWashTint(deep), deep);
    });
  });

  group('washStop', () {
    const bg = Color(0xFF131314);

    test('white palette collapses near background', () {
      final stop = washStop(const Color(0xFFFFFFFF), _washAmount, bg);
      expect(lum(stop), lessThan(_whiteTintLuma));
    });

    test('bright yellow stays readable', () {
      final stop = washStop(const Color(0xFFFFFF00), _washAmount, bg);
      expect(lum(stop), lessThan(_brightTintLuma));
    });

    test('dark palette keeps its tint', () {
      const deep = Color(0xFF5C0E0E);
      final stop = washStop(deep, _washAmount, bg);
      // Still redder than the neutral background mix.
      expect(stop.r, greaterThan(stop.b));
      expect(lum(stop), lessThan(_darkTintLuma));
    });
  });

  group('PaletteBackdrop', () {
    testWidgets('renders a static gradient, never an animated one', (
      tester,
    ) async {
      // The wash must snap: animating a fullscreen backdrop
      // repaints the whole layer every frame, which is pure
      // raster load.
      final state = await bootAppState(tube: FakeTube());
      await tester.pumpWidget(
        withAppState(
          MaterialApp(
            home: Scaffold(
              body: PaletteBackdrop(
                palette: List.filled(25, const Color(0xFF5C0E0E)),
              ),
            ),
          ),
          state,
        ),
      );
      expect(
        find.descendant(
          of: find.byType(PaletteBackdrop),
          matching: find.byType(DecoratedBox),
        ),
        findsOneWidget,
      );
      expect(find.byType(AnimatedContainer), findsNothing);
    });

    testWidgets('a white cover collapses to the background', (tester) async {
      final state = await bootAppState(tube: FakeTube());
      await tester.pumpWidget(
        withAppState(
          MaterialApp(
            theme: ThemeData.dark(),
            home: Scaffold(
              body: PaletteBackdrop(
                palette: List.filled(25, const Color(0xFFFFFFFF)),
              ),
            ),
          ),
          state,
        ),
      );
      final stops = _embeddedGradient(tester).colors;
      expect(stops.length, _washStopCount);
      // Every stop washed out: no band stays bright
      // enough to wash out text.
      for (final stop in stops) {
        expect(lum(stop), lessThan(_washedStopLuma));
      }
    });

    testWidgets('a dark cover keeps its tint', (tester) async {
      final state = await bootAppState(tube: FakeTube());
      await tester.pumpWidget(
        withAppState(
          MaterialApp(
            theme: ThemeData.dark(),
            home: Scaffold(
              body: PaletteBackdrop(
                palette: List.filled(25, const Color(0xFF5C0E0E)),
              ),
            ),
          ),
          state,
        ),
      );
      final top = _embeddedGradient(tester).colors.first;
      // Washed toward the background, but still redder
      // than it (the cover's tint survives the blur).
      expect(top.r, greaterThan(top.b));
      expect(lum(top), lessThan(_darkTintLuma));
    });

    testWidgets('a vivid cover tames the tinted stop', (tester) async {
      final state = await bootAppState(tube: FakeTube());
      await tester.pumpWidget(
        withAppState(
          MaterialApp(
            theme: ThemeData.dark(),
            home: Scaffold(
              body: PaletteBackdrop(
                palette: List.filled(25, const Color(0xFFFF0000)),
              ),
            ),
          ),
          state,
        ),
      );
      final top = _embeddedGradient(tester).colors.first;
      final hsl = HSLColor.fromColor(top);
      // Still red, but muted and dark enough to sit behind the accent.
      expect(top.r, greaterThan(top.b));
      expect(hsl.saturation, lessThan(_maxTamedSaturation));
      expect(hsl.lightness, lessThanOrEqualTo(_maxTamedLightness));
    });

    testWidgets('the wash ramps toward the bottom', (tester) async {
      final state = await bootAppState(tube: FakeTube());
      await tester.pumpWidget(
        withAppState(
          MaterialApp(
            theme: ThemeData.dark(),
            home: Scaffold(
              body: PaletteBackdrop(
                palette: List.filled(25, const Color(0xFF5C0E0E)),
              ),
            ),
          ),
          state,
        ),
      );
      final stops = _embeddedGradient(tester).colors;
      const backdrop = Color(0xFF121212);
      double dist(Color c) =>
          (c.r - backdrop.r).abs() + (c.b - backdrop.b).abs();
      // The bottom stop is washed hardest, so it sits
      // closest to the background.
      expect(dist(stops.last), lessThan(dist(stops.first)));
    });

    testWidgets('crossfades between palettes on a song change', (tester) async {
      const red = Color(0xFF5C0E0E);
      const green = Color(0xFF0E5C2A);
      final state = await bootAppState(tube: FakeTube());
      await tester.pumpWidget(
        withAppState(
          MaterialApp(
            theme: ThemeData.dark(),
            home: Scaffold(
              body: PaletteBackdrop(palette: List.filled(25, red)),
            ),
          ),
          state,
        ),
      );
      final start = _embeddedGradient(tester).colors.first;
      // The song changes: the palette becomes a green cover.
      await tester.pumpWidget(
        withAppState(
          MaterialApp(
            theme: ThemeData.dark(),
            home: Scaffold(
              body: PaletteBackdrop(palette: List.filled(25, green)),
            ),
          ),
          state,
        ),
      );
      // Halfway through the 600ms wash the top stop is a
      // blend: red fading out, green fading in.
      await tester.pump(PaletteBackdrop.paletteWash ~/ 2);
      final mid = _embeddedGradient(tester).colors.first;
      expect(mid.r, lessThan(start.r)); // red fading out
      expect(mid.g, greaterThan(start.g)); // green fading in
      // And the wash settles on the new cover, not a blend.
      await tester.pumpAndSettle();
      final end = _embeddedGradient(tester).colors.first;
      expect(end.g, greaterThan(end.r)); // the green cover won
      expect(end.g, greaterThan(mid.g)); // settled past the halfway blend
    });

    testWidgets('short palettes fall back to a plain surface', (tester) async {
      final state = await bootAppState(tube: FakeTube());
      await tester.pumpWidget(
        withAppState(
          const MaterialApp(
            home: Scaffold(body: PaletteBackdrop(palette: [])),
          ),
          state,
        ),
      );
      // No gradient is painted…
      expect(
        find.descendant(
          of: find.byType(PaletteBackdrop),
          matching: find.byType(DecoratedBox),
        ),
        findsNothing,
      );
      // …only the opaque surface fallback.
      expect(
        find.descendant(
          of: find.byType(PaletteBackdrop),
          matching: find.byWidgetPredicate(
            (w) => w is ColoredBox && w.color.a == 1.0,
          ),
        ),
        findsOneWidget,
      );
    });
  });

  group('ArtworkBackdrop', () {
    testWidgets(
      'requests its palette on mount and follows the URL when it changes after load',
      (tester) async {
        final cache = <String, List<Color>>{};
        final requested = <String?>[];
        final tick = ValueNotifier(0);
        var url = 'https://a/cover.jpg';
        final state = await bootAppState(tube: FakeTube());

        Widget backdrop() => ValueListenableBuilder<int>(
          valueListenable: tick,
          builder: (context, value, _) => MaterialApp(
            theme: ThemeData.dark(),
            home: Scaffold(
              body: ArtworkBackdrop(
                artUrl: url,
                paletteFor: (u) => cache[u],
                ensurePalette: (u) async {
                  requested.add(u);
                  if (u != null && !cache.containsKey(u)) {
                    cache[u] = List<Color>.filled(25, const Color(0xFF5C0E0E));
                    // Defer the tick: the palette is computed during the
                    // first build, and rebuilding the backdrop from inside
                    // that build would mark it dirty mid-frame.
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      tick.value++;
                    });
                  }

                  return cache[u];
                },
                tick: value,
              ),
            ),
          ),
        );

        await tester.pumpWidget(withAppState(backdrop(), state));
        await tester.pump();
        // Missing palette requested for the mount-time URL.
        expect(requested, ['https://a/cover.jpg']);
        // ...and once computed, the gradient is painted.
        expect(
          find.descendant(
            of: find.byType(PaletteBackdrop),
            matching: find.byWidgetPredicate(
              (w) =>
                  w is DecoratedBox &&
                  w.decoration is BoxDecoration &&
                  (w.decoration as BoxDecoration).gradient != null,
            ),
          ),
          findsOneWidget,
        );

        // Loading finishes and the art URL changes (track covers
        // arrive): the backdrop must request the NEW URL instead of
        // going solid black.
        url = 'https://b/cover.jpg';
        await tester.pumpWidget(withAppState(backdrop(), state));
        await tester.pump();
        expect(requested, ['https://a/cover.jpg', 'https://b/cover.jpg']);
        expect(
          find.descendant(
            of: find.byType(PaletteBackdrop),
            matching: find.byWidgetPredicate(
              (w) =>
                  w is DecoratedBox &&
                  w.decoration is BoxDecoration &&
                  (w.decoration as BoxDecoration).gradient != null,
            ),
          ),
          findsOneWidget,
        );

        // A cached palette is not re-requested on rebuild.
        await tester.pumpWidget(withAppState(backdrop(), state));
        await tester.pump();
        expect(requested, ['https://a/cover.jpg', 'https://b/cover.jpg']);
      },
    );
  });
}

/// The gradient the embedded backdrop was built from.
LinearGradient _embeddedGradient(WidgetTester tester) {
  final box =
      find
              .descendant(
                of: find.byType(PaletteBackdrop),
                matching: find.byType(DecoratedBox),
              )
              .evaluate()
              .single
              .widget
          as DecoratedBox;

  final gradient = (box.decoration as BoxDecoration).gradient;
  if (gradient is! LinearGradient) {
    fail('the backdrop was not painted with a linear gradient');
  }

  return gradient;
}
