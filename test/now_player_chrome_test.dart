// The desktop player bar: one component at the bottom of the window with two
// layouts — compact while browsing, fullscreen while the player is open —
// and the fullscreen page that sits above it.
//
// The two groups run at a wide and a narrow (still desktop) window, so an
// overflowing row fails here instead of on screen.

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:m3e_core/m3e_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'fakes.dart';

import 'package:nixietube/core/artwork/artwork_store.dart';
import 'package:nixietube/core/innertube/inner_tube.dart';
import 'package:nixietube/core/innertube/stream_resolver.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/core/player/player_controller.dart';
import 'package:nixietube/sys/sys_config.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/screens/now_playing_screen.dart';
import 'package:nixietube/ui/theme.dart';
import 'package:nixietube/ui/widgets/player_bar.dart';
import 'package:nixietube/ui/widgets/player_bar_mobile.dart';
import 'package:nixietube/ui/widgets/palette_backdrop.dart';
import 'package:nixietube/ui/widgets/player_dock.dart';
import 'package:nixietube/ui/widgets/song_info.dart';
import 'package:nixietube/ui/widgets/volume_slider.dart';

/// InnerTube stub: no network, no retry timers outliving the test.
class _QuietTube extends InnerTube {
  @override
  Future<Track> enrichTrack(Track track) async => track;

  @override
  Future<List<Track>> enrichTracks(
    List<Track> tracks, {
    int concurrency = 8,
  }) async => tracks;

  @override
  Future<RatingStatus> rating(String videoId) async => RatingStatus.unknown;

  @override
  Future<Map<String, RatingStatus>> ratings(
    List<String> videoIds, {
    int concurrency = 8,
  }) async => {};

  @override
  Future<List<Track>> upNext(String videoId, {String? playlistId}) async => [];
}

const _track = Track(
  videoId: 'v1',
  title: 'Cities',
  artists: [ArtistRef('Throttle', browseId: 'UC1')],
  album: AlbumRef('Where U Are'),
  durationSec: 200,
);

/// The same track with cover art, so a palette exists for the accent.
const _trackWithArt = Track(
  videoId: 'v1',
  title: 'Cities',
  artists: [ArtistRef('Throttle', browseId: 'UC1')],
  album: AlbumRef('Where U Are'),
  durationSec: 200,
  thumbnails: [Thumbnail('https://x/cover=w544-h544', width: 544, height: 544)],
);

/// One banner-blue palette cell, repeated over the 5x5 grid.
const _coverCell = (26, 92, 200);

/// Artwork store that answers the cover palette without decoding or
/// downloading anything.
class _PaletteStore extends ArtworkStore {
  _PaletteStore({required super.cacheDirPath});

  @override
  Future<List<(int, int, int)>?> coverBandsOf(String url) async =>
      List<(int, int, int)>.filled(25, _coverCell);

  @override
  Future<File?> file(String url) async => null;

  @override
  Future<Uint8List> bannerPng(String url, {int width = 1280}) async =>
      Uint8List(0);
}

/// The desktop window: the fullscreen page with the one bar over its bottom.
Widget _window() => const Stack(
  children: [
    Positioned.fill(child: NowPlayingScreen()),
    Positioned(left: 0, right: 0, bottom: 0, child: PlayerBar()),
  ],
);

class _Env {
  _Env(this.state, this.player);
  final AppState state;
  final PlayerController player;
}

/// Boots an AppState with one playing track and pumps [child] at [size].
Future<_Env> _pump(
  WidgetTester tester,
  Widget child, {
  Size size = const Size(1200, 800),
  bool openNow = false,
  bool signedIn = true,
  bool palette = false,
  Track track = _track,
  int bitrate = 1,
  String codec = '',
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  final dir = Directory.systemTemp.createTempSync('nt-chrome');
  addTearDown(() => dir.deleteSync(recursive: true));
  final tube = _QuietTube();
  addTearDown(tube.close);
  final player = PlayerController(
    engine: FakeEngine(),
    tube: tube,
    resolveStream: (id) async => ResolvedStream(
      url: 'https://x/$id',
      bitrate: bitrate,
      codec: codec.isEmpty ? null : codec,
    ),
    configDirPath: dir.path,
  );
  addTearDown(player.dispose);
  final state = AppState(
    tube: tube,
    player: player,
    art: palette
        ? _PaletteStore(cacheDirPath: '${dir.path}/art')
        : ArtworkStore(cacheDirPath: '${dir.path}/art'),
    config: SysConfig(configPath: '${dir.path}/config.properties'),
    openUrl: (_) async {},
  );
  addTearDown(state.dispose);
  if (signedIn) state.testAccount = 'Tester';
  await tester.pumpWidget(
    MaterialApp(
      theme: buildTheme(),
      home: Scaffold(
        body: ChangeNotifierProvider.value(value: state, child: child),
      ),
    ),
  );
  player.playTracks([track]);
  await tester.pump();
  if (openNow) {
    state.openNow();
    await tester.pump();
    // Past the overlay's slide + hold, where the pane stages in.
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 100));
  } else {
    await tester.pump(const Duration(milliseconds: 100));
  }
  return _Env(state, player);
}

Finder _inBar(Finder matching) =>
    find.descendant(of: find.byType(PlayerBar), matching: matching);

/// The scheme the dock's own controls resolve, i.e. the one this bar wears.
ColorScheme _barScheme(WidgetTester tester) =>
    Theme.of(tester.element(find.byType(PlayerTransport))).colorScheme;

/// The play button's tooltip follows playback, so both spellings count.
Finder _playButton() => find.byWidgetPredicate(
  (w) => w is IconButton && (w.tooltip == 'Play' || w.tooltip == 'Pause'),
);

void main() {
  group('the bar is one component', () {
    testWidgets('opening the player only switches its layout', (tester) async {
      final env = await _pump(tester, _window());

      final before = tester.element(find.byType(PlayerBar));
      final beforeRect = tester.getRect(find.byType(PlayerBar));
      // Compact: the cover and the song, no pane buttons, the way up.
      expect(_inBar(find.text('Cities')), findsOneWidget);
      expect(_inBar(find.byTooltip('Open player')), findsOneWidget);
      expect(_inBar(find.byTooltip('Sleep timer')), findsNothing);

      final state = env.state;
      state.openNow();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));

      // Same widget, same place: not remounted, not moved, not resized.
      expect(tester.element(find.byType(PlayerBar)), same(before));
      expect(tester.getRect(find.byType(PlayerBar)), beforeRect);
      // Only the contents changed: the identity gives way to the session
      // utilities, and the way up is gone because the player is already open.
      expect(_inBar(find.text('Cities')), findsNothing);
      expect(_inBar(find.byTooltip('Sleep timer')), findsOneWidget);
      expect(_inBar(find.byTooltip('Open player')), findsNothing);

      state.closeNow();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(tester.element(find.byType(PlayerBar)), same(before));
      expect(_inBar(find.text('Cities')), findsOneWidget);
    });

    testWidgets('both layouts are the same height', (tester) async {
      final env = await _pump(tester, _window());
      final closed = tester.getSize(find.byType(PlayerBar));

      env.state.openNow();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));

      expect(tester.getSize(find.byType(PlayerBar)), closed);
      expect(closed.height, playerBarHeight);
    });
  });

  group('fullscreen player page', () {
    testWidgets('header, stage and the bar carrying the controls', (
      tester,
    ) async {
      await _pump(tester, _window(), openNow: true);

      // Header: close, where it plays from, the pane strip, the lyrics
      // providers and the way into fullscreen lyrics.
      expect(find.byTooltip('Close'), findsOneWidget);
      expect(find.textContaining('PLAYING FROM'), findsOneWidget);
      expect(find.byKey(const ValueKey('now-pane-strip')), findsOneWidget);
      expect(find.byTooltip('Lyrics providers'), findsOneWidget);
      expect(find.byTooltip('Fullscreen lyrics'), findsOneWidget);

      // "PLAYING FROM · source" is one line, and the provider switch sits
      // against the fullscreen button rather than over the strip.
      final source = tester.getRect(find.textContaining('PLAYING FROM'));
      expect(source.height, lessThan(30));
      final strip = tester.getRect(
        find.byKey(const ValueKey('now-pane-strip')),
      );
      final group = tester.getRect(find.byTooltip('Lyrics providers'));
      final fullscreen = tester.getRect(find.byTooltip('Fullscreen lyrics'));
      expect(group.left, greaterThan(strip.right));
      expect(group.right, lessThanOrEqualTo(fullscreen.left));

      // Stage: the cover's identity on the left, the lyrics on the right.
      expect(find.text('Cities'), findsOneWidget);
      expect(find.text('Throttle'), findsOneWidget);
      expect(find.text('Where U Are'), findsOneWidget);
      expect(find.text('No lyrics available'), findsOneWidget);

      // The bar: both ends of the song, the transport, rating and volume.
      expect(_inBar(find.text('0:00')), findsOneWidget);
      expect(_inBar(find.text('3:20')), findsOneWidget);
      for (final tip in [
        'Shuffle',
        'Previous',
        'Next',
        'Repeat',
        'Like',
        'Dislike',
        'Volume',
        'Sleep timer',
      ]) {
        expect(
          _inBar(find.byTooltip(tip)),
          findsOneWidget,
          reason: 'the bar is missing the $tip control',
        );
      }
      expect(_inBar(_playButton()), findsOneWidget);

      // The two thumbs share one capsule, the way the phone shows them.
      final pill = _inBar(find.byType(PlayerThumbPair));
      expect(pill, findsOneWidget);
      expect(tester.getSize(pill).height, thumbPillHeight);
      expect(
        find.descendant(of: pill, matching: find.byTooltip('Like')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: pill, matching: find.byTooltip('Dislike')),
        findsOneWidget,
      );
    });

    testWidgets('the header names the stream the player got', (tester) async {
      await _pump(
        tester,
        _window(),
        openNow: true,
        bitrate: 160000,
        codec: 'opus',
      );

      // Beside the actions, on the header's right end: the pill names what
      // the resolver picked, not the ceiling the setting asked for.
      final pill = find.text('Opus · 160 kbps');
      expect(pill, findsOneWidget);
      final menu = find.byTooltip('More actions');
      expect(menu, findsOneWidget);
      final pillRect = tester.getRect(pill);
      final menuRect = tester.getRect(menu);
      expect(pillRect.right, lessThanOrEqualTo(menuRect.left));
      // Same row, so the pill reads as sitting beside the menu rather than
      // floating somewhere else on the page.
      expect(pillRect.center.dy, closeTo(menuRect.center.dy, 1));
    });

    testWidgets('the page clears the bar', (tester) async {
      await _pump(tester, _window(), openNow: true);

      final bar = tester.getRect(find.byType(PlayerBar));
      final stage = tester.getRect(find.byType(NowStage));
      // The stage stops where the bar starts instead of running under it.
      expect(stage.bottom, lessThanOrEqualTo(bar.top));
      expect(bar.height, playerBarHeight);
    });

    testWidgets('the lyrics tools appear only with the lyrics', (tester) async {
      final env = await _pump(tester, _window(), openNow: true);
      expect(find.byTooltip('Lyrics providers'), findsOneWidget);
      expect(find.byTooltip('Fullscreen lyrics'), findsOneWidget);

      // Up next: both go, since neither means anything without lyrics.
      env.state.nowPlayingTabIndex = 0;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byTooltip('Lyrics providers'), findsNothing);
      expect(find.byTooltip('Fullscreen lyrics'), findsNothing);

      // Back to the lyrics: they return.
      env.state.nowPlayingTabIndex = 1;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byTooltip('Lyrics providers'), findsOneWidget);
      expect(find.byTooltip('Fullscreen lyrics'), findsOneWidget);
    });

    testWidgets('a header too narrow for it keeps only the fullscreen '
        'button', (tester) async {
      // The strip is centred, so at this width the provider switch would
      // sit over it.
      await _pump(tester, _window(), size: const Size(960, 760), openNow: true);

      expect(find.byTooltip('Fullscreen lyrics'), findsOneWidget);
      expect(find.byTooltip('Lyrics providers'), findsNothing);
      final strip = tester.getRect(
        find.byKey(const ValueKey('now-pane-strip')),
      );
      final fullscreen = tester.getRect(find.byTooltip('Fullscreen lyrics'));
      expect(fullscreen.left, greaterThan(strip.right));
    });

    testWidgets('the pane strip runs Up next, Lyrics, Info', (tester) async {
      await _pump(tester, _window(), openNow: true);

      final strip = tester.widget<M3EToggleButtonGroup>(
        find.byKey(const ValueKey('now-pane-strip')),
      );
      // The strip runs in the phone sheet's order; the stage still opens
      // on the lyrics, which is the middle segment.
      expect(strip.actions.map((a) => (a.label! as Text).data).toList(), [
        'Up next',
        'Lyrics',
        'Info',
      ]);
      expect(strip.selectedIndex, 1);

      // And the order is what the header actually shows, left to right.
      final upNext = tester.getRect(
        find
            .descendant(
              of: find.byKey(const ValueKey('now-pane-strip')),
              matching: find.text('Up next'),
            )
            .first,
      );
      final lyrics = tester.getRect(
        find
            .descendant(
              of: find.byKey(const ValueKey('now-pane-strip')),
              matching: find.text('Lyrics'),
            )
            .first,
      );
      expect(upNext.left, lessThan(lyrics.left));
    });

    testWidgets('the strip switches the stage to another pane', (tester) async {
      await _pump(tester, _window(), openNow: true);
      expect(find.byType(SongInfoView), findsNothing);

      // M3E renders each label twice; the button that owns it is the tap
      // target.
      final info = find
          .ancestor(
            of: find.text('Info').first,
            matching: find.byType(M3EToggleButton),
          )
          .first;
      await tester.tap(info);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.byType(SongInfoView), findsOneWidget);
    });

    testWidgets('a narrow desktop window keeps the bar on one row', (
      tester,
    ) async {
      // Just above the phone breakpoint: the widest rows have the least
      // room here, and an overflow would fail the test.
      await _pump(tester, _window(), size: const Size(700, 700), openNow: true);

      expect(_inBar(_playButton()), findsOneWidget);
      expect(_inBar(find.byTooltip('Like')), findsOneWidget);
      // The volume slider is the control that gives way at this width.
      expect(_inBar(find.byTooltip('Volume')), findsNothing);
    });

    testWidgets('a mid-width window shortens the volume slider', (
      tester,
    ) async {
      await _pump(tester, _window(), size: const Size(900, 760), openNow: true);

      // Present, but on the shorter track rather than dropped.
      expect(_inBar(find.byTooltip('Volume')), findsOneWidget);
      expect(tester.getSize(_inBar(find.byType(VolumeSlider))).width, 74);
    });
  });

  group('compact bar', () {
    testWidgets('carries the whole transport, rating and volume', (
      tester,
    ) async {
      await _pump(tester, const PlayerBar());

      expect(find.byType(PlayerBarMobile), findsNothing);
      // The song's bounds, not the time remaining.
      expect(find.text('0:00'), findsOneWidget);
      expect(find.text('3:20'), findsOneWidget);
      // Identity: title and artist · album.
      expect(find.text('Cities'), findsOneWidget);
      expect(find.text('Throttle · Where U Are'), findsOneWidget);
      for (final tip in [
        'Shuffle',
        'Previous',
        'Next',
        'Repeat',
        'Like',
        'Dislike',
        'Volume',
        'Open player',
      ]) {
        expect(
          find.byTooltip(tip),
          findsOneWidget,
          reason: 'the bar is missing the $tip control',
        );
      }
      expect(_playButton(), findsOneWidget);
    });

    testWidgets('it is attached to the bottom and both sides', (tester) async {
      await _pump(tester, const PlayerBar());

      // The bar's surface is the window: no floating card margins.
      final surface = find
          .descendant(
            of: find.byType(PlayerBar),
            matching: find.byType(Material),
          )
          .first;
      final rect = tester.getRect(surface);
      expect(rect.left, 0);
      expect(rect.right, 1200);
      expect(rect.top, tester.getRect(find.byType(PlayerBar)).top);
      // ...and the two thumbs are one capsule, as in the fullscreen layout.
      expect(
        tester.getSize(find.byType(PlayerThumbPair)).height,
        thumbPillHeight,
      );
    });

    testWidgets('tapping anywhere on the bar opens the player', (tester) async {
      final env = await _pump(tester, const PlayerBar());

      // The elapsed clock is not a control: it is part of the surface, so a
      // tap on it must open the player like the chevron does.
      await tester.tap(find.text('0:00'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(env.state.nowOpen, isTrue);
    });

    testWidgets('the dock wears the cover accent while the player is open', (
      tester,
    ) async {
      final env = await _pump(
        tester,
        const PlayerBar(),
        palette: true,
        track: _trackWithArt,
      );
      final base = buildTheme().colorScheme.primary;
      expect(env.state.coverPalette, isNotEmpty);
      // Browsing: the theme's own accent.
      expect(_barScheme(tester).primary, base);

      // Opening lerps the scheme: halfway it is at neither end.
      env.state.openNow();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      final mid = _barScheme(tester).primary;
      expect(mid, isNot(base));
      expect(mid, isNot(coverAccent(env.state.coverPalette)));

      // Settled: the cover's accent, the one the page above wears too.
      await tester.pump(const Duration(milliseconds: 300));
      final accent = coverAccent(env.state.coverPalette);
      expect(accent, isNotNull);
      expect(_barScheme(tester).primary, accent);

      // Closing lerps back to the theme's accent.
      env.state.closeNow();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(_barScheme(tester).primary, base);

      // A track with art also asks for its square cover, which parks one
      // delayed retry: land it before the tree goes away.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('the chevron opens the fullscreen player', (tester) async {
      final env = await _pump(tester, const PlayerBar());
      expect(env.state.nowOpen, isFalse);

      await tester.tap(find.byTooltip('Open player'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(env.state.nowOpen, isTrue);
    });

    testWidgets('a narrow desktop window keeps the bar on one row', (
      tester,
    ) async {
      await _pump(tester, const PlayerBar(), size: const Size(640, 700));

      expect(find.byTooltip('Open player'), findsOneWidget);
      expect(_playButton(), findsOneWidget);
      expect(find.text('Throttle · Where U Are'), findsOneWidget);
    });

    testWidgets('a signed-out bar still shows the transport', (tester) async {
      await _pump(tester, const PlayerBar(), signedIn: false);

      // The rating pair needs an account; the transport never does.
      expect(find.byTooltip('Like'), findsNothing);
      expect(_playButton(), findsOneWidget);
      expect(find.byTooltip('Open player'), findsOneWidget);
    });
  });
}
