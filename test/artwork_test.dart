// Artwork pipeline tests: whole-frame decodes (no client crop), border
// stripping, palette bands, URL upgrades, and the end-to-end disk-cache
// path with seeded bytes.

import 'dart:async' show unawaited;
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:nixietube/core/artwork/artwork_store.dart';
import 'package:nixietube/sys/http_client.dart';

// Fixture measurements, each named for what it measures and grouped by the
// group that uses it.

/// The 200x100 white frame the whole-image decode tests seed and read back.
const _wideFrameWidthPx = 200;
const _whiteChannel = 255;

/// The 100x100 square tile: a red face with dim green and blue.
const _squareRedChannel = 200;
const _squareDimChannel = 30;
const _squareCentrePx = 50;

/// The 90x90 band-sampling fixture: a 5x5 grid behind a 12 px frame.
const _bandImagePx = 90;
const _bandHalfPx = 45;
const _bandThirdPx = 30;
const _bandCount = 25;
const _bandBrightChannel = 200;
const _bandDimChannel = 20;
const _brightThreshold = 150;
const _frameInsetPx = 12;
const _frameInnerEdgePx = 78;
const _frameBorderChannel = 250;
const _coreRedChannel = 140;

/// The width the URL upgrades are asked to reach.
const _largeArtWidthPx = 1920;

/// The 64x64 PNG the fake servers serve.
const _pngTilePx = 64;
const _pngTileRed = 10;
const _pngTileGreen = 200;
const _pngTileBlue = 30;

/// The 120x120 framed cover and its 10 px black border.
const _framedSidePx = 120;
const _framedRedChannel = 200;
const _framedDimChannel = 30;
const _framedLastPx = 119;
const _framedBorderFarPx = 9;
const _framedBorderNearPx = 110;
const _framedBlackRedMax = 20;
const _framedRedMin = 180;

/// The decode-pool burst: six jobs, each a distinct solid colour.
const _poolJobCount = 6;
const _poolBasePx = 64;
const _poolRedStep = 30;
const _poolGreenChannel = 20;
const _poolBlueChannel = 10;

/// The seeded raw bytes the clearCache test removes.
const _clearedRawWidthPx = 80;
const _clearedRawHeightPx = 40;

/// The retry ladder: five benched failures, three attempts each.
const _failuresBeforeBenching = 5;
const _requestsBeforeBenching = 15;

/// The 160x90 banner PNG and its eight-slot memo.
const _bannerWidthPx = 160;
const _bannerHeightPx = 90;
const _bannerMemoSlots = 8;

/// The 120x80 JPEG stored under its format's own name.
const _storedJpegWidthPx = 120;
const _storedJpegHeightPx = 80;
const _storedJpegRedChannel = 200;
const _storedJpegDimChannel = 30;

/// The 60x60 JPEG whose legacy `.img4` name is replaced.
const _legacyRedChannel = 10;
const _legacyGreenChannel = 20;
const _legacyBlueChannel = 200;

/// The 8x8 files the prune tests age out.
const _pruneFilePx = 8;

/// The shift that makes the 1 GiB ceiling the prune tests run under.
const _oneGibibyteShift = 30;

img.Image _solid(int w, int h, int r, int g, int b) {
  final image = img.Image(width: w, height: h);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      image.setPixelRgb(x, y, r, g, b);
    }
  }

  return image;
}

/// The decoded cover for [url]: the store serves bytes, and these tests
/// read pixels, so the decode happens here instead of in the store.
Future<img.Image?> decodeCover(ArtworkStore store, String url) async {
  final bytes = await store.coverBytes(url);

  return bytes == null ? null : img.decodeImage(bytes);
}

/// The decoded banner for [url], same split as [decodeCover].
Future<img.Image?> decodeSource(ArtworkStore store, String url) async {
  final bytes = await store.sourceBytes(url);

  return bytes == null ? null : img.decodeImage(bytes);
}

void main() {
  group('decode keeps frames whole', () {
    test('non-square frames are never center-cropped', () async {
      // Square tiles resolve YouTube's own square art (or fetched
      // album art) instead: the pipeline keeps the source geometry
      // and the UI cover-fit handles tile boxes.
      final dir = await Directory.systemTemp.createTemp('nt-artwork-test');
      addTearDown(() => dir.delete(recursive: true));
      final store = ArtworkStore(cacheDirPath: dir.path);
      addTearDown(store.close);
      const url = 'https://artwork.invalid/cover.jpg';
      final hex = _shaForTest(url);
      await File('${dir.path}/$hex.img4').writeAsBytes(
        img.encodeJpg(
          _solid(
            _wideFrameWidthPx,
            100,
            _whiteChannel,
            _whiteChannel,
            _whiteChannel,
          ),
        ),
      );
      final image = await decodeCover(store, url);
      if (image == null) fail('store.image returned null');
      expect(image.width, _wideFrameWidthPx);
      expect(image.height, 100);
    });

    test('square thumbnails pass through untouched', () async {
      final dir = await Directory.systemTemp.createTemp('nt-artwork-test');
      addTearDown(() => dir.delete(recursive: true));
      final store = ArtworkStore(cacheDirPath: dir.path);
      addTearDown(store.close);
      const url = 'https://artwork.invalid/square.jpg';
      final hex = _shaForTest(url);
      await File('${dir.path}/$hex.img4').writeAsBytes(
        img.encodeJpg(
          _solid(
            100,
            100,
            _squareRedChannel,
            _squareDimChannel,
            _squareDimChannel,
          ),
        ),
      );
      final image = await decodeCover(store, url);
      if (image == null) fail('store.image returned null');
      expect(image.width, 100);
      expect(image.height, 100);
      expect(
        image.getPixel(_squareCentrePx, _squareCentrePx).r,
        _squareRedChannel,
      );
    });
  });

  group('coverBands', () {
    test('averages a 5x5 grid row-major', () {
      // Left column red, center green, right blue; rows split top/bottom
      // brightness so every cell is distinguishable.
      final raw = img.Image(width: _bandImagePx, height: _bandImagePx);
      for (var y = 0; y < _bandImagePx; y++) {
        for (var x = 0; x < _bandImagePx; x++) {
          final bright = y < _bandHalfPx ? _bandBrightChannel : 60;
          if (x < _bandThirdPx) {
            raw.setPixelRgb(x, y, bright, _bandDimChannel, _bandDimChannel);
          } else if (x < 60) {
            raw.setPixelRgb(x, y, _bandDimChannel, bright, _bandDimChannel);
          } else {
            raw.setPixelRgb(x, y, _bandDimChannel, _bandDimChannel, bright);
          }
        }
      }
      final bands = coverBands(raw);
      if (bands == null) fail('coverBands returned null');
      expect(bands.length, _bandCount);
      // Top-left red, top-center green, top-right blue.
      expect(bands[0].$1, greaterThan(_brightThreshold));
      expect(bands[2].$2, greaterThan(_brightThreshold));
      expect(bands[4].$3, greaterThan(_brightThreshold));
      // Bottom row is the dim variant of the same columns.
      expect(bands[20].$1, lessThan(100));
      expect(bands[22].$2, lessThan(100));
      expect(bands[24].$3, lessThan(100));
      // Center cell is mid bright green.
      expect(bands[12].$2, greaterThan(100));
    });

    test('ignores edge pixels when sampling the grid', () {
      // Solid mid-red core with a bright white frame: the bands must
      // read the artwork, not the border.
      final raw = img.Image(width: _bandImagePx, height: _bandImagePx);
      for (var y = 0; y < _bandImagePx; y++) {
        for (var x = 0; x < _bandImagePx; x++) {
          final border =
              x < _frameInsetPx ||
              y < _frameInsetPx ||
              x >= _frameInnerEdgePx ||
              y >= _frameInnerEdgePx;
          if (border) {
            raw.setPixelRgb(
              x,
              y,
              _frameBorderChannel,
              _frameBorderChannel,
              _frameBorderChannel,
            );
          } else {
            raw.setPixelRgb(
              x,
              y,
              _coreRedChannel,
              _bandDimChannel,
              _bandDimChannel,
            );
          }
        }
      }
      final bands = coverBands(raw);
      if (bands == null) fail('coverBands returned null');
      expect(bands.length, _bandCount);
      for (final band in bands) {
        // Red core dominates; the white frame stays inside
        // the sampling inset and never leaks in.
        expect(band.$1, greaterThan(100));
        expect(band.$2, lessThan(100));
        expect(band.$3, lessThan(100));
      }
    });
  });

  group('upgradeArt', () {
    test('rewrites size params preserving the source ratio', () {
      // Square source stays square (kept as-is downstream).
      expect(
        upgradeArt('https://x/y=w120-h120-p-l90-rj'),
        'https://x/y=w1080-h1080-p-l90-rj',
      );
      // Non-square source keeps its ratio: the server must not
      // pre-crop it to a square, square tiles resolve YouTube's own
      // square art (or fetched album art) instead.
      expect(
        upgradeArt('https://x/y=w976-h549-l90-rj'),
        'https://x/y=w1080-h608-l90-rj',
      );
      expect(upgradeArt('https://x/y=w600-h300'), 'https://x/y=w1080-h540');
      expect(upgradeArt('https://x/plain.jpg'), 'https://x/plain.jpg');
      expect(
        upscaleArtworkUrl('https://x/y=w60', _largeArtWidthPx),
        'https://x/y=w1920',
      );
      expect(
        upscaleArtworkUrl('https://x/y=w2000', _largeArtWidthPx),
        'https://x/y=w2000',
      );
    });
  });

  group('maxResGuess', () {
    test('rewrites ytimg stills to maxres', () {
      expect(
        maxResGuess('https://i.ytimg.com/vi/ABC123/hqdefault.jpg'),
        'https://i.ytimg.com/vi/ABC123/maxresdefault.jpg',
      );
      expect(
        maxResGuess('https://i.ytimg.com/vi/ABC123/sddefault.jpg'),
        'https://i.ytimg.com/vi/ABC123/maxresdefault.jpg',
      );
    });

    test('leaves maxres and non-ytimg urls alone', () {
      expect(
        maxResGuess('https://i.ytimg.com/vi/ABC123/maxresdefault.jpg'),
        isNull,
      );
      expect(
        maxResGuess('https://lh3.googleusercontent.com/x=w60-h60-l90-rj'),
        isNull,
      );
      expect(maxResGuess('https://x/plain.jpg'), isNull);
      expect(maxResGuess(''), isNull);
    });
  });

  group('error-page rejection', () {
    test('text error bodies never pass as art', () async {
      final dir = await Directory.systemTemp.createTemp('nt-art-ctype');
      addTearDown(() => dir.deleteSync(recursive: true));
      final good = img.encodePng(
        _solid(
          _pngTilePx,
          _pngTilePx,
          _pngTileRed,
          _pngTileGreen,
          _pngTileBlue,
        ),
      );
      final server = await HttpServer.bind('127.0.0.1', 0);
      server.listen((request) {
        if (request.uri.path.endsWith('/missing.jpg')) {
          request.response
            ..statusCode = HttpStatus.notFound
            ..headers.contentType = ContentType.html
            ..write('<html><body>Not found</body></html>');
          unawaited(request.response.close());
        } else {
          request.response
            ..headers.contentType = ContentType('image', 'png')
            ..add(good);
          unawaited(request.response.close());
        }
      });
      addTearDown(() => server.close(force: true));
      final store = ArtworkStore(cacheDirPath: dir.path);
      addTearDown(store.close);
      // The HTML error page is rejected even though it is long enough
      // to pass the completeness check (non-JPEG always passes it).
      expect(
        await decodeCover(store, 'http://127.0.0.1:${server.port}/missing.jpg'),
        isNull,
      );
      // Real images (even non-JPEG content types) still decode.
      final image = await decodeCover(
        store,
        'http://127.0.0.1:${server.port}/good.png',
      );
      expect(image, isNotNull);
      expect(image?.width, _pngTilePx);
    });
  });

  group('store disk path', () {
    test('seeded raw bytes decode whole with a stable tile render', () async {
      final dir = await Directory.systemTemp.createTemp('nt-artwork-test');
      addTearDown(() => dir.delete(recursive: true));
      final raw = _solid(
        _wideFrameWidthPx,
        100,
        _whiteChannel,
        _whiteChannel,
        _whiteChannel,
      );
      final jpeg = img.encodeJpg(raw);
      // Seed under the URL hash like a previous download would.
      final store = ArtworkStore(cacheDirPath: dir.path);
      addTearDown(store.close);
      const url = 'https://artwork.invalid/cover.jpg';
      final hex = _shaForTest(url);
      await File('${dir.path}/$hex.img4').writeAsBytes(jpeg);
      final image = await decodeCover(store, url);
      if (image == null) fail('store.image returned null');
      expect(image.width, _wideFrameWidthPx);
      expect(image.height, 100);
      // Second call is served from memory.
      final again = await decodeCover(store, url);
      expect(again?.width, _wideFrameWidthPx);
      // Stable tile render on demand (full frame, new generation).
      final file = await store.file(url);
      if (file == null) fail('store.file returned null');
      expect(file.existsSync(), isTrue);
      expect(file.path.endsWith('.img4'), isTrue);
      // cachedFile resolves the same on-disk render.
      final cached = await store.cachedFile(url);
      expect(cached, isNotNull);
      expect(cached?.path, file.path);
    });

    test('a cover with its own black border is kept whole', () async {
      // Square art printed with a black frame: the frame IS the artwork,
      // not letterboxing. The client must not trim it away.
      final dir = await Directory.systemTemp.createTemp('nt-art-border');
      addTearDown(() => dir.delete(recursive: true));
      final store = ArtworkStore(cacheDirPath: dir.path);
      addTearDown(store.close);
      final framed = _solid(
        _framedSidePx,
        _framedSidePx,
        _framedRedChannel,
        _framedDimChannel,
        _framedDimChannel,
      );
      void black(int x1, int y1, int x2, int y2) => img.fillRect(
        framed,
        x1: x1,
        y1: y1,
        x2: x2,
        y2: y2,
        color: img.ColorRgb8(0, 0, 0),
      );
      black(0, 0, _framedLastPx, _framedBorderFarPx);
      black(0, _framedBorderNearPx, _framedLastPx, _framedLastPx);
      black(0, 0, _framedBorderFarPx, _framedLastPx);
      black(_framedBorderNearPx, 0, _framedLastPx, _framedLastPx);
      const url = 'https://artwork.invalid/framed.jpg';
      final hex = _shaForTest(url);
      await File('${dir.path}/$hex.img4').writeAsBytes(img.encodePng(framed));
      final image = await decodeCover(store, url);
      if (image == null) fail('store.image returned null');
      expect(image.width, _framedSidePx);
      expect(image.height, _framedSidePx);
      // The rendered tile keeps the whole frame: border included.
      final file = await store.file(url);
      if (file == null) fail('store.file returned no rendered tile');
      final rendered = img.decodePng(file.readAsBytesSync());
      if (rendered == null) fail('rendered tile did not decode');
      expect(rendered.width, _framedSidePx);
      expect(rendered.height, _framedSidePx);
      expect(rendered.getPixel(0, 0).r.toInt(), lessThan(_framedBlackRedMax));
      expect(rendered.getPixel(60, 60).r.toInt(), greaterThan(_framedRedMin));
    });

    test('worker pool serves more decodes than its size', () async {
      // The pool keeps 2 warm isolates; a burst of more concurrent decodes
      // must all succeed (a stall here means a worker never reported idle),
      // and each must return ITS OWN image (no cross-job routing).
      final dir = await Directory.systemTemp.createTemp('nt-art-pool');
      addTearDown(() => dir.delete(recursive: true));
      final store = ArtworkStore(cacheDirPath: dir.path);
      addTearDown(store.close);
      final urls = [
        for (var i = 0; i < _poolJobCount; i++) 'https://pool.invalid/$i.jpg',
      ];
      for (var i = 0; i < urls.length; i++) {
        // Distinct solid color per URL; PNG keeps it lossless.
        final raw = _solid(
          _poolBasePx + i,
          _poolBasePx + i,
          _poolRedStep * (i + 1),
          _poolGreenChannel,
          _poolBlueChannel,
        );
        final hex = _shaForTest(urls[i]);
        await File('${dir.path}/$hex.img4').writeAsBytes(img.encodePng(raw));
      }
      final squares = await Future.wait([
        for (final u in urls) decodeCover(store, u),
      ]);
      for (var i = 0; i < squares.length; i++) {
        expect(squares[i], isNotNull, reason: 'square decode $i');
        expect(squares[i]?.width, _poolBasePx + i);
        // The returned cover belongs to THIS url.
        expect(
          squares[i]?.getPixel(0, 0).r.toInt(),
          inInclusiveRange(
            _poolRedStep * (i + 1) - 3,
            _poolRedStep * (i + 1) + 3,
          ),
          reason: 'decode $i content',
        );
      }
      final files = await Future.wait([for (final u in urls) store.file(u)]);
      for (var i = 0; i < files.length; i++) {
        expect(files[i], isNotNull, reason: 'tile render $i');
      }
    });

    test('clearCache deletes seeded raw and rendered files', () async {
      final dir = await Directory.systemTemp.createTemp('nt-art-clear');
      addTearDown(() => dir.delete(recursive: true));
      final store = ArtworkStore(cacheDirPath: dir.path);
      addTearDown(store.close);
      const url = 'https://artwork.invalid/clear.jpg';
      final hex = _shaForTest(url);
      await File('${dir.path}/$hex.img4').writeAsBytes(
        img.encodePng(
          _solid(
            _clearedRawWidthPx,
            _clearedRawHeightPx,
            _pngTileRed,
            _pngTileGreen,
            _pngTileBlue,
          ),
        ),
      );
      // Renders the on-disk tile file from the seeded raw bytes.
      final file = await store.file(url);
      expect(file, isNotNull);
      expect(File('${dir.path}/$hex.img4').existsSync(), isTrue);
      // Clearing removes every cached artwork file.
      store.clearCache();
      expect(File('${dir.path}/$hex.img4').existsSync(), isFalse);
      expect(File('${dir.path}/$hex.img4').existsSync(), isFalse);
    });

    test('transient failures retry, and clearCache resets the skips', () async {
      final dir = await Directory.systemTemp.createTemp('nt-art-fails');
      addTearDown(() => dir.delete(recursive: true));
      var requests = 0;
      var serveGood = false;
      final good = img.encodePng(
        _solid(
          _pngTilePx,
          _pngTilePx,
          _pngTileRed,
          _pngTileGreen,
          _pngTileBlue,
        ),
      );
      final server = await HttpServer.bind('127.0.0.1', 0);
      server.listen((request) {
        requests++;
        if (serveGood) {
          request.response
            ..headers.contentType = ContentType.binary
            ..add(good);
          unawaited(request.response.close());
        } else {
          request.response.statusCode = HttpStatus.serviceUnavailable;
          unawaited(request.response.close());
        }
      });
      addTearDown(() => server.close(force: true));
      // The real retrying client, with waits shrunk to nothing so the
      // test exercises the retry ladder instead of waiting it out.
      final store = ArtworkStore(
        cacheDirPath: dir.path,
        dio: newResilientClient(
          policy: const RetryPolicy(
            maxAttempts: 3,
            baseDelay: Duration(milliseconds: 1),
            maxDelay: Duration(milliseconds: 2),
          ),
        ),
      );
      addTearDown(store.close);
      final url = 'http://127.0.0.1:${server.port}/flaky.jpg';
      // One call spends its whole retry budget on the 503s before
      // counting as a failure, and a url is benched only after five
      // such failures: a flaky backend is given every chance.
      for (var i = 0; i < _failuresBeforeBenching; i++) {
        expect(await decodeCover(store, url), isNull);
      }
      final afterSkips = requests;
      expect(afterSkips, _requestsBeforeBenching);
      // Still skipped: no further requests.
      expect(await decodeCover(store, url), isNull);
      expect(requests, afterSkips);
      // Clearing resets the skips, so the (now healthy) url retries.
      serveGood = true;
      store.clearCache();
      final image = await decodeCover(store, url);
      expect(image, isNotNull);
      expect(requests, greaterThan(afterSkips));
    });

    test('clearCache drops the banner memo so banners re-render', () async {
      final dir = await Directory.systemTemp.createTemp('nt-art-banner');
      addTearDown(() => dir.delete(recursive: true));
      var requests = 0;
      final good = img.encodePng(
        _solid(
          _pngTilePx,
          _pngTilePx,
          _pngTileRed,
          _pngTileGreen,
          _pngTileBlue,
        ),
      );
      final server = await HttpServer.bind('127.0.0.1', 0);
      server.listen((request) {
        requests++;
        request.response
          ..headers.contentType = ContentType.binary
          ..add(good);
        unawaited(request.response.close());
      });
      addTearDown(() => server.close(force: true));
      final store = ArtworkStore(cacheDirPath: dir.path);
      addTearDown(store.close);
      final url = 'http://127.0.0.1:${server.port}/banner.jpg';
      expect((await store.bannerPng(url)).isNotEmpty, isTrue);
      expect(requests, 1);
      // Memoized: no new request.
      expect((await store.bannerPng(url)).isNotEmpty, isTrue);
      expect(requests, 1);
      // Clearing drops the memo: the next call re-fetches.
      store.clearCache();
      expect((await store.bannerPng(url)).isNotEmpty, isTrue);
      expect(requests, 2);
    });
  });

  group('bannerPng memo', () {
    Future<HttpServer> servePng(List<int> bytes) async {
      final server = await HttpServer.bind('127.0.0.1', 0);
      server.listen((request) {
        request.response
          ..headers.contentType = ContentType.binary
          ..add(bytes);
        unawaited(request.response.close());
      });
      addTearDown(() => server.close(force: true));

      return server;
    }

    test('empty urls resolve empty without fetching', () async {
      final dir = await Directory.systemTemp.createTemp('nt-art-banner');
      addTearDown(() => dir.delete(recursive: true));
      final store = ArtworkStore(cacheDirPath: dir.path);
      addTearDown(store.close);
      final first = store.bannerPng('');
      final second = store.bannerPng('');
      expect(identical(first, second), isTrue);
      expect(await first, isEmpty);
    });

    test('remounts reuse the finished bytes', () async {
      final png = img.encodePng(
        _solid(
          _bannerWidthPx,
          _bannerHeightPx,
          _pngTileRed,
          _pngTileGreen,
          _pngTileBlue,
        ),
      );
      final server = await servePng(png);
      final dir = await Directory.systemTemp.createTemp('nt-art-banner');
      addTearDown(() => dir.delete(recursive: true));
      final store = ArtworkStore(cacheDirPath: dir.path);
      addTearDown(store.close);
      final url = 'http://127.0.0.1:${server.port}/banner.png';
      final first = await store.bannerPng(url);
      expect(first, isNotEmpty);
      // Second call: identical future, no second download.
      final second = store.bannerPng(url);
      expect(await second, first);
    });

    test('the memo holds the newest entries', () async {
      final png = img.encodePng(
        _solid(
          _bannerWidthPx,
          _bannerHeightPx,
          _pngTileRed,
          _pngTileGreen,
          _pngTileBlue,
        ),
      );
      final server = await servePng(png);
      final dir = await Directory.systemTemp.createTemp('nt-art-banner');
      addTearDown(() => dir.delete(recursive: true));
      final store = ArtworkStore(cacheDirPath: dir.path);
      addTearDown(store.close);
      final first = store.bannerPng('http://127.0.0.1:${server.port}/0.png');
      for (var i = 1; i <= _bannerMemoSlots; i++) {
        await store.bannerPng('http://127.0.0.1:${server.port}/$i.png');
      }
      // Nine entries in an eight-slot memo: the first was evicted.
      expect(
        identical(
          store.bannerPng('http://127.0.0.1:${server.port}/0.png'),
          first,
        ),
        isFalse,
      );
    });
  });

  group('stored files report their format', () {
    Future<HttpServer> serve(List<int> bytes) async {
      final server = await HttpServer.bind('127.0.0.1', 0);
      server.listen((request) {
        request.response
          ..headers.contentType = ContentType.binary
          ..add(bytes);
        unawaited(request.response.close());
      });
      addTearDown(() => server.close(force: true));

      return server;
    }

    test('a downloaded JPEG is stored as .jpg', () async {
      final dir = await Directory.systemTemp.createTemp('nt-art-naming');
      addTearDown(() => dir.delete(recursive: true));
      final bytes = img.encodeJpg(
        _solid(
          _storedJpegWidthPx,
          _storedJpegHeightPx,
          _storedJpegRedChannel,
          _storedJpegDimChannel,
          _storedJpegDimChannel,
        ),
      );
      final server = await serve(bytes);
      final store = ArtworkStore(cacheDirPath: dir.path);
      addTearDown(store.close);
      final url = 'http://127.0.0.1:${server.port}/a.jpg';
      final hex = _shaForTest(url);
      expect(await decodeCover(store, url), isNotNull);
      expect(File('${dir.path}/$hex.jpg').existsSync(), isTrue);
      expect(File('${dir.path}/$hex.img4').existsSync(), isFalse);
      // The stable tile path resolves the format suffix now, too
      // (what MPRIS hands other desktop clients as file:// artwork).
      expect(store.tileFilePath(url), '${dir.path}/$hex.jpg');
    });

    test('a downloaded PNG is stored as .png', () async {
      final dir = await Directory.systemTemp.createTemp('nt-art-naming');
      addTearDown(() => dir.delete(recursive: true));
      final bytes = img.encodePng(
        _solid(
          _pngTilePx,
          _pngTilePx,
          _pngTileRed,
          _pngTileGreen,
          _pngTileBlue,
        ),
      );
      final server = await serve(bytes);
      final store = ArtworkStore(cacheDirPath: dir.path);
      addTearDown(store.close);
      final url = 'http://127.0.0.1:${server.port}/a.png';
      final hex = _shaForTest(url);
      expect(await decodeCover(store, url), isNotNull);
      expect(File('${dir.path}/$hex.png').existsSync(), isTrue);
      expect(File('${dir.path}/$hex.img4').existsSync(), isFalse);
      // Re-reading works through the new name.
      expect((await decodeCover(store, url))?.width, _pngTilePx);
    });

    test('a stored source file reports its format too', () async {
      final dir = await Directory.systemTemp.createTemp('nt-art-naming');
      addTearDown(() => dir.delete(recursive: true));
      final bytes = img.encodeJpg(
        _solid(
          _storedJpegWidthPx,
          _storedJpegHeightPx,
          _storedJpegRedChannel,
          _storedJpegDimChannel,
          _storedJpegDimChannel,
        ),
      );
      final server = await serve(bytes);
      final store = ArtworkStore(cacheDirPath: dir.path);
      addTearDown(store.close);
      final url = 'http://127.0.0.1:${server.port}/s.jpg';
      final hex = _shaForTest(url);
      expect(await decodeSource(store, url), isNotNull);
      expect(File('${dir.path}/$hex.source.jpg').existsSync(), isTrue);
      expect(File('${dir.path}/$hex.source4.img').existsSync(), isFalse);
    });

    test(
      'an incomplete legacy file is replaced by a correctly named one',
      () async {
        final dir = await Directory.systemTemp.createTemp('nt-art-legacy');
        addTearDown(() => dir.delete(recursive: true));
        final jpeg = img.encodeJpg(
          _solid(
            60,
            60,
            _legacyRedChannel,
            _legacyGreenChannel,
            _legacyBlueChannel,
          ),
        );
        final server = await serve(jpeg);
        final store = ArtworkStore(cacheDirPath: dir.path);
        addTearDown(store.close);
        final url = 'http://127.0.0.1:${server.port}/a.jpg';
        final hex = _shaForTest(url);
        // Seed an integrity failure: a JPEG signature without its EOI
        // marker, as a previous-generation cache hit that never finished.
        await File('${dir.path}/$hex.img4').writeAsBytes([0xFF, 0xD8, 0xFF]);
        expect(await decodeCover(store, url), isNotNull);
        // The fresh bytes land under the format's own name, and the
        // unreadable legacy file is gone: one URL, one file.
        expect(File('${dir.path}/$hex.jpg').existsSync(), isTrue);
        expect(File('${dir.path}/$hex.img4').existsSync(), isFalse);
        expect(store.tileFilePath(url), '${dir.path}/$hex.jpg');
      },
    );
  });

  group('prune', () {
    test('files older than maxAge are deleted, others kept', () async {
      final dir = await Directory.systemTemp.createTemp('nt-art-prune');
      addTearDown(() => dir.delete(recursive: true));
      final store = ArtworkStore(
        cacheDirPath: dir.path,
        maxBytes: 1 << _oneGibibyteShift,
      );
      addTearDown(store.close);
      final old = File('${dir.path}/old.jpg')
        ..writeAsBytesSync(
          img.encodeJpg(_solid(_pruneFilePx, _pruneFilePx, 1, 2, 3)),
        )
        ..setLastModifiedSync(
          DateTime.now().subtract(const Duration(days: 45)),
        );
      final fresh = File('${dir.path}/fresh.jpg')
        ..writeAsBytesSync(
          img.encodeJpg(_solid(_pruneFilePx, _pruneFilePx, 3, 2, 1)),
        )
        ..setLastModifiedSync(DateTime.now());
      await store.prune();
      expect(old.existsSync(), isFalse);
      expect(fresh.existsSync(), isTrue);
    });

    test('a cache over maxBytes is trimmed oldest-first', () async {
      final dir = await Directory.systemTemp.createTemp('nt-art-prune');
      addTearDown(() => dir.delete(recursive: true));
      final old = File('${dir.path}/old.jpg')
        ..writeAsBytesSync(
          img.encodeJpg(_solid(_pruneFilePx, _pruneFilePx, 1, 2, 3)),
        )
        ..setLastModifiedSync(DateTime.now().subtract(const Duration(days: 9)));
      final fresh = File('${dir.path}/fresh.jpg')
        ..writeAsBytesSync(
          img.encodeJpg(_solid(_pruneFilePx, _pruneFilePx, 3, 2, 1)),
        )
        ..setLastModifiedSync(DateTime.now().subtract(const Duration(days: 1)));
      // Ceiling sits tighter than both files together, but roomy enough
      // for the newer one: pruning the oldest first keeps exactly that.
      final store = ArtworkStore(
        cacheDirPath: dir.path,
        maxBytes: await old.length() + await fresh.length() - 1,
      );
      addTearDown(store.close);
      await store.prune();
      expect(old.existsSync(), isFalse);
      expect(fresh.existsSync(), isTrue);
    });

    test(
      'a cache under maxBytes is untouched, tmp files age out too',
      () async {
        final dir = await Directory.systemTemp.createTemp('nt-art-prune');
        addTearDown(() => dir.delete(recursive: true));
        final store = ArtworkStore(
          cacheDirPath: dir.path,
          maxAge: const Duration(days: 1),
          maxBytes: 1 << _oneGibibyteShift,
        );
        addTearDown(store.close);
        final keep = File('${dir.path}/k.jpg')
          ..writeAsBytesSync(
            img.encodeJpg(_solid(_pruneFilePx, _pruneFilePx, 1, 2, 3)),
          )
          ..setLastModifiedSync(DateTime.now());
        final tmp = File('${dir.path}/k.jpg.tmp.12.34')
          ..writeAsBytesSync(
            img.encodeJpg(_solid(_pruneFilePx, _pruneFilePx, 1, 2, 3)),
          )
          ..setLastModifiedSync(
            DateTime.now().subtract(const Duration(hours: 30)),
          );
        await store.prune();
        expect(keep.existsSync(), isTrue);
        // The abandoned temp file (30 h old) is older than maxAge, so
        // the same age cutoff takes it out without special-casing.
        expect(tmp.existsSync(), isFalse);
      },
    );
  });
}

String _shaForTest(String url) => sha1.convert(utf8.encode(url)).toString();
