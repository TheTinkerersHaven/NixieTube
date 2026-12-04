// Artwork tile tests: the loading tile shimmers as one full bone
// (never a flat box with a lone icon), settled artless tiles keep the
// album icon, and playing a track reuses the list's square cover
// (palette included) instead of re-downloading the frame.

import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/artwork/artwork_store.dart';
import 'package:nixietube/core/innertube/inner_tube.dart';
import 'package:nixietube/core/innertube/stream_resolver.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/core/player/player_controller.dart';
import 'package:nixietube/core/player/player_engine.dart';
import 'package:nixietube/sys/sys_config.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/theme.dart';
import 'package:nixietube/ui/widgets/artwork_image.dart';
import 'package:nixietube/ui/widgets/cards.dart';
import 'package:provider/provider.dart';
import 'package:skeletonizer/skeletonizer.dart';

import 'mock_dio.dart';

// Fixture measurements and colours. Every frame is painted the same flat
// green, so a decoded frame is never mistaken for the palette test's red
// cover or blue still.
const _greenR = 10;
const _greenG = 200;
const _greenB = 30;

/// The 16:9 still the fallback test serves when the square cover 404s.
const _stillFrameW = 160;
const _stillFrameH = 90;

/// The 1280x720 frame the decode bound is measured against.
const _wideFrameW = 1280;
const _wideFrameH = 720;

/// Its portrait counterpart.
const _tallFrameW = 720;
const _tallFrameH = 1280;

/// A square source, larger than any cell it is drawn in.
const _squareFramePx = 800;

/// A source smaller than the box: it must never be upscaled to it.
const _tinyFramePx = 30;

/// A deliberately odd JPEG, so the header parse is not just a 4:3 guess.
const _jpegFrameW = 420;
const _jpegFrameH = 31;

/// The plain fill of the PNG the dimensions test writes (no colour meaning).
const _plainFillR = 10;
const _plainFillG = 20;
const _plainFillB = 30;

/// The palette fixtures: a red square cover and a blue 16:9 frame of the
/// same size, so a red palette proves which one was decoded.
const _paletteCellPx = 100;
const _coverR = 200;
const _coverG = 20;
const _coverB = 20;
const _stillR = 20;
const _stillG = 20;
const _stillB = 200;

/// The decode the 48 dp box asks for: 72 dp of short side (48 x 1.5
/// headroom), which a 16:9 frame fills at 128 wide.
const _shortSideDecodePx = 72;
const _wideDecodePx = 128;

/// The same headroom over the expand grid's 300 dp and 150 dp cells.
const _expandCellDecodePx = 450;
const _smallCellDecodePx = 225;

// Pump turns a settling loop waits for, at the pump interval of its test.
const _fallbackSettleTurns = 20;
const _tileSettleTurns = 15;
const _paletteSettleTurns = 20;
const _decodeSettleTurns = 10;

class _FakeEngine implements PlayerEngine {
  @override
  Future<String?> play(String url, {String? nextUrl}) async => null;
  @override
  Future<void> setNext(String? url) async {}
  @override
  Future<void> promoteNext() async {}
  @override
  Future<void> pause() async {}
  @override
  Future<void> resume() async {}
  @override
  Future<void> stop() async {}
  @override
  Future<void> seekTo(int ms) async {}
  @override
  Future<void> setVolume(int volume) async {}
  @override
  int positionMs() => 0;
  @override
  int durationMs() => 0;
  @override
  bool isPlaying() => false;
  @override
  Future<void> release() async {}
  @override
  void addListener(PlayerEngineListener listener) {}
}

/// ArtworkStore double recording every crop-file resolution and
/// serving prebuilt files with no disk IO (real IO futures never
/// complete under FakeAsync without a real event turn).
class _RecordingStore extends ArtworkStore {
  _RecordingStore({required super.cacheDirPath, required this.files});

  final Map<String, File> files;
  final requested = <String>[];

  @override
  Future<File?> file(String url) {
    requested.add(url);

    return Future.value(files[url]);
  }

  @override
  Future<(int, int)?> tileSize(String url) => Future.value(const (100, 100));
}

/// ArtworkStore double recording every palette decode and serving
/// prebuilt images with no disk IO or isolates.
class _PaletteStore extends ArtworkStore {
  _PaletteStore({required super.cacheDirPath, required this.images});

  final Map<String, img.Image> images;
  final requested = <String>[];

  @override
  Future<img.Image?> image(String url) {
    requested.add(url);

    return Future.value(images[url]);
  }

  /// The palette path now asks the store for bands rather than for a
  /// decoded frame, so the double answers that too.
  @override
  Future<List<(int, int, int)>?> coverBandsOf(String url) async {
    requested.add(url);
    final image = images[url];
    if (image == null) return null;

    return coverBands(image);
  }
}

/// ArtworkStore double serving prebuilt files and pixel sizes with no
/// disk IO: testWidgets bodies run under FakeAsync, where real IO
/// futures never complete.
class _SizedFileStore extends ArtworkStore {
  _SizedFileStore({
    required super.cacheDirPath,
    required this.f,
    required this.dims,
  });

  final File f;
  final (int, int)? dims;

  @override
  Future<File?> file(String url) => Future.value(f);

  @override
  Future<(int, int)?> tileSize(String url) => Future.value(dims);
}

img.Image _solid(int w, int h, int r, int g, int b) {
  final image = img.Image(width: w, height: h);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      image.setPixelRgb(x, y, r, g, b);
    }
  }

  return image;
}

/// Minimal AppState harness for tile pumps: temp dirs, a fake engine,
/// and the real artwork store (or [art] when given).
({AppState state, InnerTube tube}) _harness({ArtworkStore? art, Dio? dio}) {
  final dir = Directory.systemTemp.createTempSync('nt-tile-test');
  addTearDown(() => dir.deleteSync(recursive: true));
  final tube = InnerTube(
    dio: dio,
    squareCoversPath: '${dir.path}/square-covers.json',
  );
  addTearDown(tube.close);
  final player = PlayerController(
    engine: _FakeEngine(),
    tube: tube,
    configDirPath: dir.path,
  );
  addTearDown(player.dispose);
  final store = art ?? ArtworkStore(cacheDirPath: '${dir.path}/art');
  addTearDown(store.close);
  final state = AppState(
    tube: tube,
    player: player,
    art: store,
    config: SysConfig(configPath: '${dir.path}/config.properties'),
    openUrl: (_) async {},
  );
  addTearDown(state.dispose);

  return (state: state, tube: tube);
}

Future<void> _pumpTile(WidgetTester tester, AppState state, Widget tile) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: buildTheme(),
      home: Scaffold(
        body: MultiProvider(
          providers: [ChangeNotifierProvider.value(value: state)],
          child: tile,
        ),
      ),
    ),
  );
}

Finder _bones() => find.byWidgetPredicate((w) => w is Bone);

void main() {
  group('tile skeleton bones', () {
    testWidgets('url-less tile under a loading scope bones the full tile', (
      tester,
    ) async {
      final env = _harness();
      final state = env.state;
      await _pumpTile(
        tester,
        state,
        const Skeletonizer(child: ArtworkImage(null, size: 48)),
      );
      await tester.pump();
      // One bone for the whole tile — never the flat box with a
      // lone shimmering album glyph.
      expect(_bones(), findsOneWidget);
      expect(find.byIcon(Icons.album_rounded), findsNothing);
    });

    testWidgets('settled artless tile keeps the album icon', (tester) async {
      final state = _harness().state;
      await _pumpTile(tester, state, const ArtworkImage(null, size: 48));
      await tester.pump();
      expect(find.byIcon(Icons.album_rounded), findsOneWidget);
      expect(_bones(), findsNothing);
    });

    testWidgets('tile waiting for its bytes bones the full tile', (
      tester,
    ) async {
      final state = _harness().state;
      await _pumpTile(
        tester,
        state,
        const ArtworkImage('https://artwork.invalid/pending.jpg', size: 48),
      );
      // The download cannot have completed on the first frame, so the
      // tile is still waiting: full bone, no icon.
      expect(_bones(), findsOneWidget);
      expect(find.byIcon(Icons.album_rounded), findsNothing);
    });

    testWidgets('keyed non-square frame falls back to the frame on a miss', (
      tester,
    ) async {
      // 404 backend: the square resolution settles empty on microtasks
      // (no timers, no network), so the fallback is deterministic.
      const frameUrl = 'https://lh3.googleusercontent.com/x=w640-h360-l90-rj';
      final missing = mockDio((_) async => (404, '{}'));
      final dir = Directory.systemTemp.createTempSync('nt-tile-miss');
      addTearDown(() => dir.deleteSync(recursive: true));
      final frame = File('${dir.path}/frame.png')
        ..writeAsBytesSync(
          img.encodePng(
            _solid(_stillFrameW, _stillFrameH, _greenR, _greenG, _greenB),
          ),
        );
      final store = _RecordingStore(
        cacheDirPath: '${dir.path}/art',
        files: {frameUrl: frame},
      );
      final env = _harness(art: store, dio: missing);
      addTearDown(store.close);
      await _pumpTile(
        tester,
        env.state,
        const ArtworkImage(frameUrl, size: 48, squareCoverKey: 'v-miss'),
      );
      await tester.pump();
      // The 404 resolution settles over several microtask turns; drain
      // until the frame fallback lands (bounded).
      for (
        var i = 0;
        i < _fallbackSettleTurns && find.byType(Image).evaluate().isEmpty;
        i++
      ) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      // No square art exists for this video, so the tile shows the 16:9
      // frame (the square box cover-fits it) instead of a blank icon —
      // and it never blanked out waiting for art that does not exist.
      expect(store.requested, [frameUrl]);
      expect(find.byType(Image), findsOneWidget);
      expect(find.byIcon(Icons.album_rounded), findsNothing);
    });
  });

  group('square cover reuse on play', () {
    testWidgets('quick-pick tile shows the square cover, not the 16:9 still', (
      tester,
    ) async {
      // The quick-picks grid art was the activity still (16:9). The card
      // must resolve the track's square cover and render that instead —
      // never the cropped frame.
      const stillUrl = 'https://i.ytimg.com/vi/v-pick/maxresdefault.jpg';
      const squareUrl = 'https://sq.invalid/pick.jpg';
      final dir = Directory.systemTemp.createTempSync('nt-tile-pick');
      addTearDown(() => dir.deleteSync(recursive: true));
      final store = _RecordingStore(
        cacheDirPath: '${dir.path}/art',
        files: {squareUrl: File('${dir.path}/crop4.png')},
      );
      final env = _harness(art: store);
      env.tube.noteSquareCover('v-pick', squareUrl);
      await _pumpTile(
        tester,
        env.state,
        QuickPickCard(
          title: 'Pick',
          subtitle: 'Artist',
          art: stillUrl,
          squareCoverKey: 'v-pick',
          onTap: () {},
        ),
      );
      for (
        var i = 0;
        i < _tileSettleTurns && find.byType(Image).evaluate().isEmpty;
        i++
      ) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(store.requested, contains(squareUrl));
      expect(store.requested, isNot(contains(stillUrl)));
      expect(find.byType(Image), findsOneWidget);
      // Drain the square-cover save timer before the body ends.
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('player tile resolves the cached square cover, not the frame', (
      tester,
    ) async {
      const vid = 'v-sq';
      const rawUrl = 'https://art.invalid/frame.jpg';
      const squareUrl = 'https://sq.invalid/cover.jpg';
      // The square cover's rendered crop, like a list tile would have
      // produced. The raw frame has nothing: requesting it resolves
      // to null and the tile would fall back to an icon.
      final dir = Directory.systemTemp.createTempSync('nt-tile-sq');
      addTearDown(() => dir.deleteSync(recursive: true));
      final store = _RecordingStore(
        cacheDirPath: '${dir.path}/art',
        files: {squareUrl: File('${dir.path}/crop4.png')},
      );
      final env = _harness(art: store);
      final state = env.state;
      final tube = env.tube;
      addTearDown(store.close);
      tube.noteSquareCover(vid, squareUrl);
      await _pumpTile(
        tester,
        state,
        const ArtworkImage(rawUrl, size: 48, squareCoverKey: vid),
      );
      for (
        var i = 0;
        i < _tileSettleTurns && find.byType(Image).evaluate().isEmpty;
        i++
      ) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      // The tile asked for the square cover — never the raw frame —
      // and rendered it. (Image.file wraps its provider in a
      // ResizeImage for the display-size decode, so match by type.)
      expect(store.requested, contains(squareUrl));
      expect(store.requested, isNot(contains(rawUrl)));
      expect(find.byType(Image), findsOneWidget);
      // Let the square-cover save timer fire before the body ends: the
      // pending-timer check runs before addTearDown callbacks, and
      // tube.close() there would be too late.
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('enrichment frame swap keeps the shown square cover', (
      tester,
    ) async {
      const vid = 'v-sq2';
      const rawA = 'https://art.invalid/frame-a.jpg';
      const rawB = 'https://art.invalid/frame-b.jpg';
      const squareUrl = 'https://sq.invalid/cover2.jpg';
      final dir = Directory.systemTemp.createTempSync('nt-tile-enrich');
      addTearDown(() => dir.deleteSync(recursive: true));
      final store = _RecordingStore(
        cacheDirPath: '${dir.path}/art',
        files: {squareUrl: File('${dir.path}/crop4.png')},
      );
      final env = _harness(art: store);
      final state = env.state;
      final tube = env.tube;
      addTearDown(store.close);
      tube.noteSquareCover(vid, squareUrl);
      await _pumpTile(
        tester,
        state,
        const ArtworkImage(rawA, size: 48, squareCoverKey: vid),
      );
      for (
        var i = 0;
        i < _tileSettleTurns && find.byType(Image).evaluate().isEmpty;
        i++
      ) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.byType(Image), findsOneWidget);
      expect(store.requested, [squareUrl]);
      // Enrichment swaps the raw frame while the resolved square cover
      // stays put: the tile must keep showing it — no blank shimmer,
      // no refetch, no new resolution.
      await _pumpTile(
        tester,
        state,
        const ArtworkImage(rawB, size: 48, squareCoverKey: vid),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(Image), findsOneWidget);
      expect(find.byIcon(Icons.album_rounded), findsNothing);
      expect(store.requested, [squareUrl]);
      // Drain the square-cover save timer before the body ends.
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('tap palette comes from the square cover with no refetch', (
      tester,
    ) async {
      const vid = 'v-red';
      const rawUrl = 'https://art.invalid/frame.jpg';
      const squareUrl = 'https://sq.invalid/cover.jpg';
      final dir = Directory.systemTemp.createTempSync('nt-tile-pal');
      addTearDown(() => dir.deleteSync(recursive: true));
      // Distinct bytes per URL: red square, blue frame. A red palette
      // proves the square cover fed it; any artwork HTTP proves a
      // re-download. Images are prebuilt in memory: real disk and
      // isolate IO never complete under FakeAsync.
      final art = _PaletteStore(
        cacheDirPath: '${dir.path}/art',
        images: {
          squareUrl: _solid(
            _paletteCellPx,
            _paletteCellPx,
            _coverR,
            _coverG,
            _coverB,
          ),
          rawUrl: _solid(
            _paletteCellPx,
            _paletteCellPx,
            _stillR,
            _stillG,
            _stillB,
          ),
        },
      );
      final httpCalls = <String>[];
      final tube = InnerTube(
        dio: mockDio((options) async {
          httpCalls.add(options.uri.toString());

          return (404, '');
        }),
        squareCoversPath: '${dir.path}/square-covers.json',
      );
      addTearDown(tube.close);
      final player = PlayerController(
        engine: _FakeEngine(),
        tube: tube,
        resolveStream: (id) async =>
            ResolvedStream(url: 'https://x/$id', bitrate: 1),
        configDirPath: dir.path,
      );
      addTearDown(player.dispose);
      final state = AppState(
        tube: tube,
        player: player,
        art: art,
        config: SysConfig(configPath: '${dir.path}/config.properties'),
        openUrl: (_) async {},
      );
      addTearDown(state.dispose);
      addTearDown(art.close);
      tube.noteSquareCover(vid, squareUrl);
      await tester.pumpWidget(const SizedBox.shrink());
      const track = Track(
        videoId: vid,
        title: 'Red',
        artists: [ArtistRef('A')],
        thumbnails: [Thumbnail(rawUrl, width: 480, height: 360)],
        durationSec: 200,
      );
      const filler = Track(videoId: 'v2', title: 'Other', durationSec: 200);
      state.playSongs([track, filler], 0);
      for (
        var i = 0;
        i < _paletteSettleTurns && state.coverPalette.isEmpty;
        i++
      ) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(state.coverPalette, isNotEmpty);
      // The square cover (not the blue frame) was decoded for it.
      expect(art.requested, contains(squareUrl));
      expect(art.requested, isNot(contains(rawUrl)));
      // Red dominates: the square cover fed the palette.
      final top = state.coverPalette.first;
      expect(top.r, greaterThan(top.b));
      // And no artwork URL was ever fetched over HTTP.
      expect(
        httpCalls.where(
          (u) => u.contains('art.invalid') || u.contains('sq.invalid'),
        ),
        isEmpty,
      );
      // Drain one-shot timers (square-cover save, lyrics backoff)
      // before the body ends: the pending-timer check runs before
      // addTearDown callbacks. The player dispose is idempotent, so
      // the teardown backstop stays safe.
      await tester.pump(const Duration(seconds: 3));
      player.dispose();
    });
  });

  test('tileSize reads image dimensions', () async {
    final dir = Directory.systemTemp.createTempSync('nt-tilesize');
    addTearDown(() => dir.deleteSync(recursive: true));
    final store = ArtworkStore(cacheDirPath: dir.path);
    addTearDown(store.close);
    const url = 'https://x/v.png';
    final path = store.tileFilePath(url);
    final image = _solid(
      _wideFrameW,
      _wideFrameH,
      _plainFillR,
      _plainFillG,
      _plainFillB,
    );
    await File(path).writeAsBytes(img.encodePng(image));
    expect(await store.tileSize(url), (1280, 720));
    expect(await store.tileSize('https://x/missing.png'), isNull);
  });

  test('tileSize reads JPEG dimensions too', () async {
    final dir = Directory.systemTemp.createTempSync('nt-tilesize');
    addTearDown(() => dir.deleteSync(recursive: true));
    final store = ArtworkStore(cacheDirPath: dir.path);
    addTearDown(store.close);
    const url = 'https://x/v.jpg';
    final path = store.tileFilePath(url);
    await File(path).writeAsBytes(
      img.encodeJpg(_solid(_jpegFrameW, _jpegFrameH, 1, 2, 3)),
    );
    expect(await store.tileSize(url), (420, 31));
    // An unknown container yields no guess: the caller decodes it
    // unbounded instead of risking a wrong aspect.
    await File(store.tileFilePath('https://x/z.webp'))
        .writeAsBytes([1, 2, 3, 4]);
    expect(await store.tileSize('https://x/z.webp'), isNull);
  });

  group(
    'bounded decodes',
    () {
      ImageProvider? providerOf(WidgetTester tester) {
        if (find.byType(Image).evaluate().isEmpty) return null;

        return tester.widget<Image>(find.byType(Image)).image;
      }

      ResizeImage resizedProviderOf(WidgetTester tester) {
        final provider = providerOf(tester);
        if (provider is! ResizeImage) fail('no resized provider on the tile');

        return provider;
      }

      Future<void> settleDecode(WidgetTester tester) async {
        for (
          var i = 0;
          i < _decodeSettleTurns && find.byType(Image).evaluate().isEmpty;
          i++
        ) {
          await tester.pump(const Duration(milliseconds: 50));
        }
      }

      testWidgets(
        'a landscape frame decodes its width so the height reaches the '
        'box',
        (tester) async {
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetDevicePixelRatio);
          final dir = Directory.systemTemp.createTempSync('nt-tile-bound');
          addTearDown(() => dir.deleteSync(recursive: true));
          final f = File('${dir.path}/wide.png')
            ..writeAsBytesSync(
              img.encodePng(
                _solid(_wideFrameW, _wideFrameH, _greenR, _greenG, _greenB),
              ),
            );
          final store = _SizedFileStore(
            cacheDirPath: '${dir.path}/art',
            f: f,
            dims: (1280, 720),
          );
          addTearDown(store.close);
          final env = _harness(art: store);
          await _pumpTile(
            tester,
            env.state,
            const ArtworkImage('https://bound.invalid/wide.jpg', size: 48),
          );
          await settleDecode(tester);
          expect(find.byType(Image), findsOneWidget);
          final provider = resizedProviderOf(tester);
          expect(provider, isA<ResizeImage>());
          // Box short side 48px: the 16:9 frame must decode 48*16/9 wide so
          // its height covers the box without upscaling.
          expect(provider.width, _wideDecodePx);
          expect(provider.allowUpscaling, isFalse);
        },
      );

      testWidgets('a portrait frame decodes the box short side wide', (
        tester,
      ) async {
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetDevicePixelRatio);
        final dir = Directory.systemTemp.createTempSync('nt-tile-bound');
        addTearDown(() => dir.deleteSync(recursive: true));
        final f = File('${dir.path}/tall.png')
          ..writeAsBytesSync(
            img.encodePng(
              _solid(_tallFrameW, _tallFrameH, _greenR, _greenG, _greenB),
            ),
          );
        final store = _SizedFileStore(
          cacheDirPath: '${dir.path}/art',
          f: f,
          dims: (720, 1280),
        );
        addTearDown(store.close);
        final env = _harness(art: store);
        await _pumpTile(
          tester,
          env.state,
          const ArtworkImage('https://bound.invalid/tall.jpg', size: 48),
        );
        await settleDecode(tester);
        expect(find.byType(Image), findsOneWidget);
        // Portrait: the short side is the width, decoded at the box's
        // device pixels exactly; the height follows by aspect.
        final provider = resizedProviderOf(tester);
        expect(provider.width, _shortSideDecodePx);
        expect(provider.allowUpscaling, isFalse);
      });

      testWidgets('a HiDPI tile decodes at the device-pixel box', (
        tester,
      ) async {
        tester.view.devicePixelRatio = 2.0;
        addTearDown(tester.view.resetDevicePixelRatio);
        final dir = Directory.systemTemp.createTempSync('nt-tile-bound');
        addTearDown(() => dir.deleteSync(recursive: true));
        final f = File('${dir.path}/square.png')
          ..writeAsBytesSync(
            img.encodePng(
              _solid(_squareFramePx, _squareFramePx, _greenR, _greenG, _greenB),
            ),
          );
        final store = _SizedFileStore(
          cacheDirPath: '${dir.path}/art',
          f: f,
          dims: (800, 800),
        );
        addTearDown(store.close);
        final env = _harness(art: store);
        await _pumpTile(
          tester,
          env.state,
          const ArtworkImage('https://bound.invalid/square.jpg', size: 48),
        );
        await settleDecode(tester);
        expect(find.byType(Image), findsOneWidget);
        // The target is logical (48px box × 1.5 headroom); ResizeImage
        // multiplies it by the 2x device pixel ratio at resolve, so the
        // decode lands at 144 device pixels on the short side.
        final provider = resizedProviderOf(tester);
        expect(provider.width, _shortSideDecodePx);
        expect(provider.useLogicalSize, isTrue);
      });

      testWidgets('a tiny source never upscales to the box', (tester) async {
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetDevicePixelRatio);
        final dir = Directory.systemTemp.createTempSync('nt-tile-bound');
        addTearDown(() => dir.deleteSync(recursive: true));
        final f = File('${dir.path}/tiny.png')
          ..writeAsBytesSync(
            img.encodePng(
              _solid(_tinyFramePx, _tinyFramePx, _greenR, _greenG, _greenB),
            ),
          );
        final store = _SizedFileStore(
          cacheDirPath: '${dir.path}/art',
          f: f,
          dims: (30, 30),
        );
        addTearDown(store.close);
        final env = _harness(art: store);
        await _pumpTile(
          tester,
          env.state,
          const ArtworkImage('https://bound.invalid/tiny.jpg', size: 48),
        );
        await settleDecode(tester);
        expect(find.byType(Image), findsOneWidget);
        // The 30px source is smaller than the 48px box (72 logical target):
        // `allowUpscaling: false` makes ResizeImage clamp the decode to the
        // file's own width, so it upscales only during the fit and never
        // invents pixels.
        final provider = resizedProviderOf(tester);
        expect(provider.width, _shortSideDecodePx);
        expect(provider.useLogicalSize, isTrue);
        expect(provider.allowUpscaling, isFalse);
      });

      testWidgets(
        'an expand tile decodes its painted cell, not the size prop',
        (
          tester,
        ) async {
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetDevicePixelRatio);
          final dir = Directory.systemTemp.createTempSync('nt-tile-bound');
          addTearDown(() => dir.deleteSync(recursive: true));
          final f = File('${dir.path}/sq.png')
            ..writeAsBytesSync(
              img.encodePng(
                _solid(
                  _squareFramePx,
                  _squareFramePx,
                  _greenR,
                  _greenG,
                  _greenB,
                ),
              ),
            );
          final store = _SizedFileStore(
            cacheDirPath: '${dir.path}/art',
            f: f,
            dims: (800, 800),
          );
          addTearDown(store.close);
          final env = _harness(art: store);
          // The grid puts expand tiles in cells of their own size; the
          // decode must match the cell (300), not the fallback prop (48).
          await _pumpTile(
            tester,
            env.state,
            const SizedBox(
              width: 300,
              height: 300,
              child: ArtworkImage(
                'https://bound.invalid/cell.jpg',
                size: 48,
                expand: true,
              ),
            ),
          );
          await settleDecode(tester);
          expect(find.byType(Image), findsOneWidget);
          expect(resizedProviderOf(tester).width, _expandCellDecodePx);
        },
      );

      testWidgets('a small expand cell decodes small, not the prop size', (
        tester,
      ) async {
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetDevicePixelRatio);
        final dir = Directory.systemTemp.createTempSync('nt-tile-bound');
        addTearDown(() => dir.deleteSync(recursive: true));
        final f = File('${dir.path}/sq.png')
          ..writeAsBytesSync(
            img.encodePng(
              _solid(_squareFramePx, _squareFramePx, _greenR, _greenG, _greenB),
            ),
          );
        final store = _SizedFileStore(
          cacheDirPath: '${dir.path}/art',
          f: f,
          dims: (800, 800),
        );
        addTearDown(store.close);
        final env = _harness(art: store);
        await _pumpTile(
          tester,
          env.state,
          const SizedBox(
            width: 150,
            height: 150,
            child: ArtworkImage(
              'https://bound.invalid/cell.jpg',
              size: 200,
              expand: true,
            ),
          ),
        );
        await settleDecode(tester);
        expect(find.byType(Image), findsOneWidget);
        // The size prop overshoots the painted cell here: decoding 200
        // device pixels for a 150px box would waste memory — and the old
        // bug in reverse, decode below the box, reads soft.
        expect(resizedProviderOf(tester).width, _smallCellDecodePx);
      });

      testWidgets('an unreadable header decodes unbounded, never guesses', (
        tester,
      ) async {
        final dir = Directory.systemTemp.createTempSync('nt-tile-bound');
        addTearDown(() => dir.deleteSync(recursive: true));
        final f = File('${dir.path}/opaque.bin')
          ..writeAsBytesSync([1, 2, 3, 4, 5]);
        final store = _SizedFileStore(
          cacheDirPath: '${dir.path}/art',
          f: f,
          dims: null,
        );
        addTearDown(store.close);
        final env = _harness(art: store);
        await _pumpTile(
          tester,
          env.state,
          const ArtworkImage('https://bound.invalid/opaque.jpg', size: 48),
        );
        await settleDecode(tester);
        expect(find.byType(Image), findsOneWidget);
        // No known aspect: fall back to the plain file image rather than
        // risk a wrong target that lands the short side below the box.
        expect(providerOf(tester), isA<FileImage>());
      });
    },
  );
}
