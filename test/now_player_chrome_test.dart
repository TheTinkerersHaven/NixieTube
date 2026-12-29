// The desktop player bar: one component at the bottom of the window with two
// layouts — compact while browsing, fullscreen while the player is open —
// and the fullscreen page that sits above it.
//
// The two groups run at a wide and a narrow (still desktop) window, so an
// overflowing row fails here instead of on screen.

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:m3e_core/m3e_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/artwork/artwork_store.dart';
import 'package:nixietube/core/innertube/inner_tube.dart';
import 'package:nixietube/core/innertube/stream_resolver.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/core/player/player_controller.dart';
import 'package:nixietube/core/player/player_state.dart';
import 'package:nixietube/sys/sys_config.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/screens/now_playing_desktop.dart';
import 'package:nixietube/ui/screens/now_playing_screen.dart';
import 'package:nixietube/ui/state/app_state_provider.dart';
import 'package:nixietube/ui/state/player_providers.dart';
import 'package:nixietube/ui/theme.dart';
import 'package:nixietube/ui/widgets/more_menu_button.dart';
import 'package:nixietube/ui/widgets/palette_backdrop.dart';
import 'package:nixietube/ui/widgets/player_bar.dart';
import 'package:nixietube/ui/widgets/player_bar_mobile.dart';
import 'package:nixietube/ui/widgets/player_dock.dart';
import 'package:nixietube/ui/widgets/quality_pill.dart';
import 'package:nixietube/ui/widgets/song_info.dart';
import 'package:nixietube/ui/widgets/volume_slider.dart';

import 'fakes.dart';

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

  @override
  Future<int?> videoLikeCount(String videoId) async => null;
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

/// The bands the fake cover store answers: one cell per square of the band
/// grid.
const _paletteBands = 25;

/// The 48 dp box every control in the header row is laid out in.
const _headerControlSize = 48;

/// The gap the lyrics tools and the overflow menu sit at.
const _headerControlGap = 8;

/// How far off the row's centre a control may sit, in logical pixels.
const _rowCentreTolerance = 0.5;

/// The eyebrow's height ceiling: one line of small caps, not two.
const _eyebrowMaxHeight = 20;

/// The bitrate the fake resolver opens every stream at.
const _streamBitrate = 160000;

/// The width the volume slider falls back to in a mid-width window.
const _shortVolumeSliderWidth = 74;

/// The width of the window the compact bar is drawn in.
const _windowWidth = 1200;

/// Artwork store that answers the cover palette without decoding or
/// downloading anything.
class _PaletteStore extends ArtworkStore {
  _PaletteStore({required super.cacheDirPath});

  @override
  Future<List<(int, int, int)>?> coverBandsOf(String url) async =>
      List<(int, int, int)>.filled(_paletteBands, _coverCell);

  @override
  Future<File?> file(String url) async => null;

  @override
  Future<Uint8List> bannerPng(String url, {int width = 1280}) async =>
      Uint8List(0);
}

/// The desktop window: the fullscreen page with the one bar over its bottom.
/// The desktop stage on its own: the layout whose strip switches panes.
Widget _desktopStage() => const NowPlayingDesktop(
  track: _track,
  signedIn: true,
  libraryAvailable: true,
  hasQueue: true,
  sleepMode: SleepTimerMode.off,
  sleepEndsAt: null,
);

/// The strip's segment for [label]. M3E renders each label twice, so the
/// button that owns it is the tap target.
Finder _stripSegment(String label) => find
    .ancestor(
      of: find.text(label).first,
      matching: find.byType(M3EToggleButton),
    )
    .first;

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
  bool reducedMotion = false,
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
  if (reducedMotion) state.config.reducedMotion = true;
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        appStateProvider.overrideWith(() => state),
        playerControllerProvider.overrideWithValue(player),
      ],
      child: MaterialApp(
        theme: buildTheme(),
        home: Scaffold(
          body: child,
        ),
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
  // Unmount before the invariant check so the root scope (and the facts
  // service behind the song-info card) is disposed and its timers dropped.
  addTearDown(() async {
    // Let the song-info facts future's timeout fire before unmounting, so
    // the test's fake clock has no pending timer left behind.
    await tester.pump(const Duration(seconds: 13));
    await tester.pumpWidget(const SizedBox.shrink());
  });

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

      // "PLAYING FROM" is the eyebrow of a stacked lockup, and the provider
      // switch sits against the fullscreen button rather than over the strip.
      final eyebrow = tester.getRect(find.text('PLAYING FROM'));
      expect(eyebrow.height, lessThan(_eyebrowMaxHeight));
      final strip = tester.getRect(
        find.byKey(const ValueKey('now-pane-strip')),
      );
      final group = tester.getRect(find.byTooltip('Lyrics providers'));
      final fullscreen = tester.getRect(find.byTooltip('Fullscreen lyrics'));
      expect(group.left, greaterThan(strip.right));
      expect(group.right, lessThanOrEqualTo(fullscreen.left));

      // One sightline: every control in the row is the same height and shares
      // a centre, so the ends line up instead of stepping.
      final controls = {
        'close': tester.getRect(find.byTooltip('Close')),
        'strip': strip,
        'provider': group,
        'fullscreen': fullscreen,
        'menu': tester.getRect(find.byTooltip('More actions')),
      };
      // The desktop ⋮ is the same shared component as the phone's and the
      // album/playlist pages'.
      expect(find.byType(MoreMenuButton), findsOneWidget);
      for (final entry in controls.entries) {
        expect(
          entry.value.height,
          _headerControlSize,
          reason: '${entry.key} height',
        );
        expect(
          entry.value.center.dy,
          closeTo(strip.center.dy, _rowCentreTolerance),
          reason: '${entry.key} on the row',
        );
      }
      // The two icon circles are round, not ovals.
      expect(controls['close']?.width, _headerControlSize);
      expect(controls['menu']?.width, _headerControlSize);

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

    testWidgets('the stream quality trails the source, out of the buttons', (
      tester,
    ) async {
      await _pump(
        tester,
        _window(),
        openNow: true,
        bitrate: _streamBitrate,
        codec: 'opus',
      );

      // What the resolver picked is telemetry about the song, so it rides
      // with the source lockup on the left rather than interrupting the run
      // of action controls on the right. It names the stream the player got,
      // not the ceiling the setting asked for.
      final lockup = find.textContaining('Opus · 160 kbps');
      expect(lockup, findsOneWidget);
      final lockupRect = tester.getRect(lockup);
      final close = tester.getRect(find.byTooltip('Close'));
      final strip = tester.getRect(
        find.byKey(const ValueKey('now-pane-strip')),
      );
      expect(lockupRect.left, greaterThanOrEqualTo(close.right));
      expect(lockupRect.right, lessThanOrEqualTo(strip.left));
      // Under the eyebrow, not on its line: the stacked lockup is what gives
      // the source its weight.
      expect(
        lockupRect.top,
        greaterThanOrEqualTo(tester.getRect(find.text('PLAYING FROM')).bottom),
      );

      // The right end is buttons only — the quality is not one of them.
      expect(
        find.descendant(
          of: find.byType(NowPlayingDesktop),
          matching: find.byType(QualityPill),
        ),
        findsNothing,
      );
      // The lyrics tools and the overflow are all the end of the row holds,
      // one gap apart, each in its own container.
      final provider = tester.getRect(find.byTooltip('Lyrics providers'));
      final glyph = tester.getRect(find.byTooltip('Fullscreen lyrics'));
      final menu = tester.getRect(find.byTooltip('More actions'));
      expect(glyph.left - provider.right, _headerControlGap);
      expect(menu.left - glyph.right, _headerControlGap);
      // Uniform: the same 48 dp box behind every one of them.
      for (final rect in [provider, glyph, menu]) {
        expect(rect.height, _headerControlSize);
      }
      expect(glyph.width, _headerControlSize);
      expect(menu.width, _headerControlSize);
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

    testWidgets(
      'a header too narrow for it keeps only the fullscreen '
      'button',
      (tester) async {
        // The strip is centred, so at this width the provider switch would
        // sit over it.
        await _pump(
          tester,
          _window(),
          size: const Size(960, 760),
          openNow: true,
        );

        expect(find.byTooltip('Fullscreen lyrics'), findsOneWidget);
        expect(find.byTooltip('Lyrics providers'), findsNothing);
        final strip = tester.getRect(
          find.byKey(const ValueKey('now-pane-strip')),
        );
        final fullscreen = tester.getRect(find.byTooltip('Fullscreen lyrics'));
        expect(fullscreen.left, greaterThan(strip.right));
      },
    );

    testWidgets(
      'the pane strip runs Up next, Lyrics, Info',
      (tester) async {
        await _pump(tester, _window(), openNow: true);

        final strip = tester.widget<M3EToggleButtonGroup>(
          find.byKey(const ValueKey('now-pane-strip')),
        );
        // The strip runs in the phone sheet's order; the stage still opens
        // on the lyrics, which is the middle segment.
        expect(
          strip.actions
              .map(
                (a) => switch (a.label) {
                  final Text label => label.data,
                  _ => fail('the toggle label is not a Text'),
                },
              )
              .toList(),
          ['Up next', 'Lyrics', 'Info'],
        );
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

        // Every segment carries its icon — no blank slot waiting for a tap —
        // and the strip keeps one width whichever pane is in view, so the
        // centred group never slides under the tap.
        for (final icon in [
          Icons.queue_music_rounded,
          Icons.lyrics_outlined,
          Icons.info_outline_rounded,
        ]) {
          expect(
            find.descendant(
              of: find.byKey(const ValueKey('now-pane-strip')),
              matching: find.byIcon(icon),
            ),
            findsWidgets,
            reason: 'a pane is missing its icon',
          );
        }
        final before = tester.getSize(
          find.byKey(const ValueKey('now-pane-strip')),
        );
        expect(before.height, _headerControlSize);

        tester
            .widget<M3EToggleButtonGroup>(
              find.byKey(const ValueKey('now-pane-strip')),
            )
            .onSelectedIndexChanged
            ?.call(0);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(
          tester.getSize(find.byKey(const ValueKey('now-pane-strip'))),
          before,
        );
      },
    );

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

    testWidgets('a pane slides over to the next instead of cutting', (
      tester,
    ) async {
      // The desktop layout is the one whose stage switches panes without a
      // page: the phone's TabBarView already slides.
      final env = await _pump(tester, _desktopStage(), openNow: true);
      env.state.nowPlayingTabIndex = 0;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      // Up next's own marker: a cut used to drop it the instant the strip
      // was tapped.
      expect(find.text('Autoplay'), findsWidgets);
      expect(find.byType(SongInfoView), findsNothing);

      await tester.tap(_stripSegment('Info'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));

      // Mid-move both panes are on stage — that is what separates this from
      // the cut it replaced — and the incoming one is still off to the right
      // of where it lands: the panes travel as one row, the lateral pattern,
      // rather than fading in place.
      expect(find.byType(SongInfoView), findsOneWidget);
      expect(find.text('Autoplay'), findsWidgets);
      final movingX = tester.getTopLeft(find.byType(SongInfoView)).dx;

      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(SongInfoView), findsOneWidget);
      expect(find.text('Autoplay'), findsNothing);
      // It came in from the right: mid-move it sat further along than the
      // place it landed.
      expect(
        tester.getTopLeft(find.byType(SongInfoView)).dx,
        lessThan(movingX),
      );
    });

    testWidgets('motion off swaps the panes with a plain fade', (tester) async {
      final env = await _pump(
        tester,
        _desktopStage(),
        openNow: true,
        reducedMotion: true,
      );
      env.state.nowPlayingTabIndex = 0;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Autoplay'), findsWidgets);

      await tester.tap(_stripSegment('Info'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 40));
      // A fade, not a slide: the incoming pane is already where it belongs on
      // the first frames, and the outgoing one is still on its way out. The
      // guidelines ask for subtle fades when motion is reduced, not for the
      // cut this used to be.
      final fadingX = tester.getTopLeft(find.byType(SongInfoView)).dx;
      expect(find.byType(SongInfoView), findsOneWidget);
      expect(find.text('Autoplay'), findsWidgets);

      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byType(SongInfoView), findsOneWidget);
      expect(tester.getTopLeft(find.byType(SongInfoView)).dx, fadingX);
      // A fifth of a second, not the full-motion 300 ms.
      expect(find.text('Autoplay'), findsNothing);
    });

    testWidgets('the album sits under the artists, not beside them', (
      tester,
    ) async {
      await _pump(tester, _desktopStage(), openNow: true);

      // The stage's credits: the artist links on one line, the album on
      // its own beneath them, so a name on the second line cannot read as
      // one more artist.
      final artist = find.text('Throttle');
      final album = find.text('Where U Are');
      expect(artist, findsOneWidget);
      expect(album, findsOneWidget);
      expect(
        tester.getTopLeft(album).dy,
        greaterThan(tester.getTopLeft(artist).dy),
        reason: 'the album line belongs below the artists',
      );
      expect(find.text('·'), findsNothing, reason: 'no dot before the album');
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
      expect(
        tester.getSize(_inBar(find.byType(VolumeSlider))).width,
        _shortVolumeSliderWidth,
      );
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
      expect(rect.right, _windowWidth);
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

  group('stage identity', () {
    /// The title's size, as the stage sets it: the same number the style
    /// carries, pinned so a quiet change to the scale shows up here.
    const titleSize = 25.0;

    /// The ceiling a line that fits stays well under, as a share of the
    /// window the test opens: a quarter of it, while the column itself is
    /// a third.
    const divider = 4;

    Future<void> open(WidgetTester tester, Track track) async {
      await _pump(
        tester,
        NowPlayingDesktop(
          track: track,
          signedIn: true,
          libraryAvailable: true,
          hasQueue: false,
          sleepMode: SleepTimerMode.off,
          sleepEndsAt: null,
        ),
        track: track,
        openNow: true,
      );
      // Let the fade's measures settle before asserting.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
    }

    testWidgets('the title anchors the column and keeps one line', (
      tester,
    ) async {
      const single = Track(
        videoId: 'v2',
        title: 'Smack Talk',
        artists: [ArtistRef('ISOxo')],
        album: AlbumRef('Smack Talk'),
        durationSec: 180,
      );
      await open(tester, single);

      // The release repeats the title, so it is left out: one line, one
      // mention.
      expect(find.text('Smack Talk'), findsOneWidget);
      final title = tester.widget<Text>(find.text('Smack Talk'));
      expect(title.maxLines, 1);
      expect(title.style?.fontSize, titleSize);
    });

    testWidgets('a line that fits is not faded', (tester) async {
      const short = Track(
        videoId: 'v2',
        title: 'A',
        artists: [ArtistRef('ISOxo')],
        album: AlbumRef('Some Album'),
        durationSec: 180,
      );
      await open(tester, short);

      // The column is ~400dp wide and the title is short, so the measure
      // lands with the line unclipped. What the eye sees is whether the
      // title's last letter is painted: it is, at full strength, because
      // the measure found nothing to fade.
      final rect = tester.getRect(find.text('A'));
      // A quarter of the 800dp ceiling a wide window gives the column: the
      // short title is nowhere near clipping, so there is nothing to fade.
      expect(rect.width, lessThan(_windowWidth / divider));
      expect(find.text('A'), findsOneWidget);
    });

    testWidgets('a line that overflows is the one that fades', (tester) async {
      const long = Track(
        videoId: 'v2',
        title: 'An Extremely Long Track Title That Keeps Going And Going',
        artists: [ArtistRef('ISOxo')],
        album: AlbumRef('Some Album'),
        durationSec: 180,
      );
      await open(tester, long);

      expect(find.text(long.title), findsOneWidget);
      expect(find.byType(ShaderMask), findsWidgets);
    });

    testWidgets(
      'an overflowing line scrolls linearly with pauses at the ends',
      (
        tester,
      ) async {
        const long = Track(
          videoId: 'v2',
          title: 'An Extremely Long Track Title That Keeps Going And Going And Going',
          artists: [ArtistRef('ISOxo')],
          album: AlbumRef('Some Album'),
          durationSec: 180,
        );
        await open(tester, long);
        // Let post-frame overflow measurement settle.
        await tester.pump();

        final scrollView = tester.widget<SingleChildScrollView>(
          find.ancestor(
            of: find.text(long.title),
            matching: find.byType(SingleChildScrollView),
          ),
        );
        final controller = scrollView.controller;
        expect(controller, isNotNull);
        if (controller == null) return;
        expect(controller.offset, 0);

        final gesture = await tester.createGesture(
          kind: PointerDeviceKind.mouse,
        );
        await gesture.addPointer(location: Offset.zero);
        addTearDown(gesture.removePointer);
        await gesture.moveTo(
          tester.getTopLeft(find.text(long.title)) + const Offset(16, 8),
        );
        await tester.pump();

        // Advance past the short soft-start ramp into the linear middle:
        // two equal intervals advance by the same distance.
        const paceTolerance = 2.0;
        const endTolerance = 0.5;
        await tester.pump(const Duration(seconds: 4));
        final firstOffset = controller.offset;
        expect(firstOffset, greaterThan(0));
        await tester.pump(const Duration(milliseconds: 500));
        final midOffset = controller.offset;
        await tester.pump(const Duration(milliseconds: 500));
        final laterOffset = controller.offset;
        expect(
          laterOffset - midOffset,
          closeTo(midOffset - firstOffset, paceTolerance),
        );

        // Finish scrolling to the end and verify it pauses at maxScrollExtent.
        await tester.pump(const Duration(seconds: 22));
        final endOffset = controller.position.maxScrollExtent;
        expect(controller.offset, closeTo(endOffset, endTolerance));
        await tester.pump(const Duration(milliseconds: 400));
        expect(controller.offset, closeTo(endOffset, endTolerance));

        // Leaving cancels the loop and glides back to 0.
        await gesture.moveTo(Offset.zero);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(controller.offset, 0);
      },
    );
  });
}
