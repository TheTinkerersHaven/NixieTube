// The artist page takes its accent from the hero banner's palette, the way
// an album page takes its accent from the cover: its pills, See all and the
// playing row read the scheme's primary.

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/artwork/artwork_store.dart';
import 'package:nixietube/core/innertube/inner_tube.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/core/player/player_controller.dart';
import 'package:nixietube/sys/sys_config.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/screens/detail_screen.dart';
import 'package:nixietube/ui/theme.dart';
import 'package:nixietube/ui/widgets/palette_backdrop.dart';
import 'package:provider/provider.dart';

import 'fakes.dart';

class _ArtistTube extends InnerTube {
  @override
  Future<ArtistDetail?> artist(String browseId) async => _artist;
}

const _bannerUrl = 'https://x/banner=w1920-h1080';

const _artist = ArtistDetail(
  name: 'Test Artist',
  description: 'A short biography.',
  thumbnails: [Thumbnail(_bannerUrl, width: 1920, height: 1080)],
  topSongs: [Track(videoId: 'v1', title: 'Song', durationSec: 120)],
  albums: [],
  subscribers: '1.24M subscribers',
  subscriberCount: '1.24M',
);

/// Artwork store that answers the banner's palette without touching the
/// network or the image pipeline.
class _BannerStore extends ArtworkStore {
  _BannerStore({required super.cacheDirPath, required this.bands});

  /// Bands handed back for any banner, or null for "no palette".
  final List<(int, int, int)>? bands;

  /// Banners whose palette was asked for, in order.
  final List<String> bandRequests = [];

  @override
  Future<Uint8List> bannerPng(String url, {int width = 1280}) async =>
      Uint8List(0);

  @override
  Future<List<(int, int, int)>?> sourceBandsOf(String url) async {
    bandRequests.add(url);

    return bands;
  }

  /// The square-cover path must not be used for a banner: it would download
  /// the artwork a second time.
  @override
  Future<List<(int, int, int)>?> coverBandsOf(String url) async {
    throw StateError('a banner palette must come from the banner bytes');
  }
}

/// Cells the banner store hands back for one cover: the page's 5x5 band
/// grid, every cell the same colour.
const _bandCellsPerCover = 25;

/// Fixture banner palettes: a warm tone, a flat neutral grey (the
/// monochrome hero) and a red one.
const _warmRed = 26;
const _warmGreen = 92;
const _warmBlue = 200;
const _neutralGrey = 24;
const _crimsonRed = 200;
const _crimsonGreen = 40;
const _crimsonBlue = 60;

List<(int, int, int)> _cells(int r, int g, int b) =>
    List<(int, int, int)>.filled(_bandCellsPerCover, (r, g, b));

Future<AppState> _bootArtist(
  WidgetTester tester,
  _BannerStore Function(String cacheDir) store, {
  Size size = const Size(1200, 800),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  final dir = Directory.systemTemp.createTempSync('nt-artist-accent');
  addTearDown(() => dir.deleteSync(recursive: true));
  final art = store('${dir.path}/art');
  addTearDown(art.close);
  final tube = _ArtistTube();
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
    art: art,
    config: SysConfig(configPath: '${dir.path}/config.properties'),
    openUrl: (_) async {},
  );
  addTearDown(state.dispose);
  state.go(
    Screen.detail,
    detail: const BrowseItem(
      title: 'Test Artist',
      subtitle: 'Artist',
      browseId: 'UCtest',
      thumbnails: [],
    ),
  );
  await tester.pumpWidget(
    MaterialApp(
      theme: buildTheme(),
      home: Scaffold(
        body: ChangeNotifierProvider.value(
          value: state,
          child: const DetailScreen(),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));

  return state;
}

/// The accent the artist page is wearing: read at a control that sits under
/// the page's own [CoverAccent] scope.
ColorScheme _pageScheme(WidgetTester tester) =>
    Theme.of(tester.element(find.text('Top songs'))).colorScheme;

void main() {
  testWidgets('the page accent is the hero banner palette', (tester) async {
    late _BannerStore art;
    await _bootArtist(tester, (dir) {
      return art = _BannerStore(
        cacheDirPath: dir,
        bands: _cells(_warmRed, _warmGreen, _warmBlue),
      );
    });

    // The banner's palette was computed from the banner bytes, once.
    expect(art.bandRequests, [_bannerUrl]);

    final expected = coverAccent([
      for (final b in _cells(_warmRed, _warmGreen, _warmBlue))
        Color.fromRGBO(b.$1, b.$2, b.$3, 1),
    ]);
    expect(expected, isNotNull);
    expect(_pageScheme(tester).primary, expected);
    // ...and it is the banner's colour, not the theme's.
    expect(
      _pageScheme(tester).primary,
      isNot(buildTheme().colorScheme.primary),
    );
  });

  testWidgets('a banner with no colour worth taking keeps the theme accent', (
    tester,
  ) async {
    // A monochrome hero: every cell the same neutral grey.
    late _BannerStore art;
    await _bootArtist(tester, (dir) {
      return art = _BannerStore(
        cacheDirPath: dir,
        bands: _cells(_neutralGrey, _neutralGrey, _neutralGrey),
      );
    });

    expect(art.bandRequests, [_bannerUrl]);
    expect(_pageScheme(tester).primary, buildTheme().colorScheme.primary);
  });

  testWidgets('the accent scope covers the page, not the app chrome', (
    tester,
  ) async {
    await _bootArtist(tester, (dir) {
      return _BannerStore(
        cacheDirPath: dir,
        bands: _cells(_crimsonRed, _crimsonGreen, _crimsonBlue),
      );
    });

    // The page's own accent...
    final pageAccent = _pageScheme(tester).primary;
    expect(pageAccent, isNot(buildTheme().colorScheme.primary));
    // ...and the theme the app itself is drawn with is untouched.
    final appTheme = tester.widget<MaterialApp>(find.byType(MaterialApp)).theme;
    if (appTheme == null) fail('the app was built without a theme');
    expect(appTheme.colorScheme.primary, buildTheme().colorScheme.primary);
  });
}
