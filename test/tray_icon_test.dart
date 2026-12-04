// Tests for the dynamic tray icon: the SVG path parser covers the
// command subset M3E shape data uses, and the renderer emits a valid
// PNG whose pixels actually differ with the theme colors.

import 'dart:typed_data' show Uint8List;
import 'dart:ui' show Color;

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:m3e_core/m3e_core.dart' show Shapes;
import 'package:nixietube/sys/tray_icon.dart';

/// The 6-sided cookie's own coordinate span: its viewBox runs well past
/// 200 units on each axis.
const _minCookieSpanUnits = 200;

/// How far apart the outline's width and height may be and still read as
/// squarish: a tenth of the width.
const _squareTolerance = 0.1;

/// The relative-command fixture (`M10 10l20 0l0 20z`): the cursor starts
/// at the origin and each arm is 20 units long.
const _pathOriginUnits = 10;
const _pathArmUnits = 20;

/// The rendered icon is a 64x64 PNG, so its centre sits at 32.
const _iconSizePx = 64;
const _centerPx = _iconSizePx ~/ 2;

/// Sample points inside the icon: the pentagon fill above the centre, and
/// the pause bars either side of the centre gap.
const _fillSampleY = 20;
const _leftBarX = 26;
const _rightBarX = 38;

/// Channel values that tell the light background from the dark glyph.
const _minBackgroundChannel = 200;
const _maxForegroundChannel = 120;

void main() {
  test('cookie path parses to a centered, squarish outline', () {
    final path = parseSvgPath(Shapes.c6SidedCookie.svg);
    final bounds = path.getBounds();
    expect(bounds.width, greaterThan(_minCookieSpanUnits));
    expect(bounds.height, greaterThan(_minCookieSpanUnits));
    // Roughly square viewBox, roughly centered on itself.
    expect(
      (bounds.width - bounds.height).abs(),
      lessThan(bounds.width * _squareTolerance),
    );
    expect(bounds.left, greaterThan(0));
    expect(bounds.top, greaterThan(0));
  });

  test('relative commands resolve against the cursor', () {
    final path = parseSvgPath('M10 10l20 0l0 20z');
    final bounds = path.getBounds();
    expect(bounds.left, _pathOriginUnits);
    expect(bounds.top, _pathOriginUnits);
    expect(bounds.width, _pathArmUnits);
    expect(bounds.height, _pathArmUnits);
  });

  testWidgets('rendered icon is a valid PNG in theme colors', (tester) async {
    final bytes = await tester.runAsync(
      () => renderTrayIcon(
        background: const Color(0xFFE7BDB7),
        foreground: const Color(0xFF4A2C28),
        playing: false,
      ),
    );
    if (bytes == null) fail('the icon did not render');
    final image = img.decodePng(Uint8List.fromList(bytes));
    if (image == null) fail('the rendered icon did not decode');
    expect(image.width, _iconSizePx);
    expect(image.height, _iconSizePx);
    // Pentagon fill present: sample well inside the shape.
    final fill = image.getPixel(_centerPx, _fillSampleY);
    expect(fill.r.toInt(), greaterThan(_minBackgroundChannel));
    // Play glyph present: center pixel is the dark foreground.
    final glyph = image.getPixel(_centerPx, _centerPx);
    expect(glyph.r.toInt(), lessThan(_maxForegroundChannel));
  });

  testWidgets('pause bars replace the triangle while playing', (tester) async {
    Future<Uint8List?> render(bool playing) => tester.runAsync(
      () => renderTrayIcon(
        background: const Color(0xFFE7BDB7),
        foreground: const Color(0xFF4A2C28),
        playing: playing,
      ),
    );
    final paused = await render(false);
    final playing = await render(true);
    expect(paused, isNot(equals(playing)));
    if (playing == null) fail('the playing icon did not render');
    final image = img.decodePng(Uint8List.fromList(playing));
    if (image == null) fail('the playing icon did not decode');
    // Bar gap at the center: background shows through.
    expect(
      image.getPixel(_centerPx, _centerPx).r.toInt(),
      greaterThan(_minBackgroundChannel),
    );
    // Bars themselves: dark foreground on both sides of the gap.
    expect(
      image.getPixel(_leftBarX, _centerPx).r.toInt(),
      lessThan(_maxForegroundChannel),
    );
    expect(
      image.getPixel(_rightBarX, _centerPx).r.toInt(),
      lessThan(_maxForegroundChannel),
    );
  });

  testWidgets('different themes render different icons', (tester) async {
    final a = await tester.runAsync(
      () => renderTrayIcon(
        background: const Color(0xFFFF0000),
        foreground: const Color(0xFFFFFFFF),
        playing: false,
      ),
    );
    final b = await tester.runAsync(
      () => renderTrayIcon(
        background: const Color(0xFF0000FF),
        foreground: const Color(0xFF000000),
        playing: false,
      ),
    );
    expect(a, isNot(equals(b)));
  });
}
