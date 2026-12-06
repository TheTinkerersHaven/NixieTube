// Tests for the wordmark cut-out in the artwork store: an image only
// qualifies when it is transparent, and what comes back is trimmed to the
// mark itself.

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:nixietube/core/artwork/artwork_store.dart';

import 'mock_dio.dart';

/// The fixture frame: a wide transparent canvas with one opaque bar in it.
const _canvasWidthPx = 100;
const _canvasHeightPx = 40;

/// Channels in the RGBA fixture: the fourth is the one the cut-out reads.
const _rgbaChannels = 4;

/// The bar inside it, and the values it is painted in.
const _barLeftPx = 10;
const _barTopPx = 12;
const _barWidthPx = 30;
const _barHeightPx = 8;
const _barRed = 240;
const _barGreen = 120;
const _barBlue = 40;
const _opaqueAlpha = 255;

/// A grey mark, for the monochrome report: equal channels, mid luminance.
const _greyChannel = 128;

/// What that grey averages to in perceived luminance, and the slack the
/// comparison allows.
const _greyLuminance = 0.502;
const _luminanceTolerance = 0.01;

/// What the coloured bar averages to.
const _barLuminance = 0.548;

/// The addresses the fixtures are served on.
const _logoUrl = 'https://artwork.invalid/logo.png';
const _opaqueLogoUrl = 'https://artwork.invalid/logo.jpg';
const _panelUrl = 'https://artwork.invalid/panel.png';
const _emptyUrl = 'https://artwork.invalid/empty.png';
const _missingUrl = 'https://artwork.invalid/missing.png';

/// The tiny hole punched in an otherwise opaque frame: too small a share of
/// the image to count as a cut-out.
const _holePx = 5;

/// A transparent canvas with a bar painted opaque in it — or, with
/// [opaquePanel], an almost fully drawn frame with a small clear hole.
img.Image _canvas({
  bool bar = true,
  bool opaquePanel = false,
  int red = _barRed,
  int green = _barGreen,
  int blue = _barBlue,
}) {
  final image = img.Image(
    width: _canvasWidthPx,
    height: _canvasHeightPx,
    numChannels: _rgbaChannels,
  );
  if (!bar) return image;
  if (opaquePanel) {
    for (var y = 0; y < _canvasHeightPx; y++) {
      for (var x = 0; x < _canvasWidthPx; x++) {
        final inHole = x < _holePx && y < _holePx;
        image.setPixelRgba(
          x,
          y,
          red,
          green,
          blue,
          inHole ? 0 : _opaqueAlpha,
        );
      }
    }

    return image;
  }
  for (var y = _barTopPx; y < _barTopPx + _barHeightPx; y++) {
    for (var x = _barLeftPx; x < _barLeftPx + _barWidthPx; x++) {
      image.setPixelRgba(x, y, red, green, blue, _opaqueAlpha);
    }
  }

  return image;
}

/// A store over a fresh temp cache, answering every request through
/// [body]; the returned counter says how many downloads it took.
({ArtworkStore store, int Function() downloads}) _store(
  Uint8List? Function(String url) body,
) {
  final dir = Directory.systemTemp.createTempSync('nixie_logo');
  addTearDown(() => dir.deleteSync(recursive: true));
  var downloads = 0;
  final store = ArtworkStore(
    cacheDirPath: dir.path,
    dio: mockDio((options) async {
      downloads++;
      final bytes = body('${options.uri}');
      if (bytes == null) return (404, '');

      return (200, bytes);
    }),
  );
  addTearDown(store.close);

  return (store: store, downloads: () => downloads);
}

void main() {
  test('a transparent logo is cut out of its padding', () async {
    final png = Uint8List.fromList(img.encodePng(_canvas()));
    final (:store, :downloads) = _store((_) => png);

    final cutout = await store.logoPng(_logoUrl);
    expect(cutout.isAvailable, isTrue);
    final cropped = img.decodeImage(cutout.png);
    if (cropped == null) fail('the cut-out should be a PNG');
    // The bar, and the 2 % of its height the trim keeps as margin — none
    // at this size — with the empty canvas gone. The bar is one colour with
    // spread across the channels, so the mark reads as coloured.
    expect(cropped.width, _barWidthPx);
    expect(cropped.height, _barHeightPx);
    expect(cropped.getPixel(0, 0).r, _barRed);
    expect(cutout.monochrome, isFalse);
    expect(cutout.luminance, closeTo(_barLuminance, _luminanceTolerance));
    // A second ask is served from the memo instead of the network.
    await store.logoPng(_logoUrl);
    expect(downloads(), 1);
  });

  test('a one-shade mark is reported as monochrome', () async {
    final png = Uint8List.fromList(
      img.encodePng(
        _canvas(red: _greyChannel, green: _greyChannel, blue: _greyChannel),
      ),
    );
    final (:store, downloads: _) = _store((_) => png);

    final cutout = await store.logoPng('https://artwork.invalid/grey.png');
    expect(cutout.isAvailable, isTrue);
    expect(cutout.monochrome, isTrue);
    expect(cutout.luminance, closeTo(_greyLuminance, _luminanceTolerance));
  });

  test('an opaque image is refused', () async {
    final jpeg = Uint8List.fromList(img.encodeJpg(_canvas()));
    final (:store, downloads: _) = _store((_) => jpeg);

    expect((await store.logoPng(_opaqueLogoUrl)).isAvailable, isFalse);
  });

  test('an almost-filled image is not a cut-out', () async {
    // Barely any transparency: a wordmark that ships on its own panel.
    final png = Uint8List.fromList(img.encodePng(_canvas(opaquePanel: true)));
    final (:store, downloads: _) = _store((_) => png);

    expect((await store.logoPng(_panelUrl)).isAvailable, isFalse);
  });

  test('an empty canvas has nothing to draw', () async {
    final png = Uint8List.fromList(img.encodePng(_canvas(bar: false)));
    final (:store, downloads: _) = _store((_) => png);

    expect((await store.logoPng(_emptyUrl)).isAvailable, isFalse);
  });

  test('a failed download is no wordmark', () async {
    final (:store, downloads: _) = _store((_) => null);

    expect((await store.logoPng(_missingUrl)).isAvailable, isFalse);
  });

  test('a blank address asks for nothing', () async {
    final (:store, :downloads) = _store((_) => Uint8List(0));

    expect((await store.logoPng('')).isAvailable, isFalse);
    expect(downloads(), 0);
  });
}
