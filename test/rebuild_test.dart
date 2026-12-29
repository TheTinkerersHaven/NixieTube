// Regression test for the rebuild split: position-only player ticks must
// bump progressTick without notifying (and rebuilding) screen watchers,
// while real changes (pause, track switch) still rebuild.

import 'dart:async';
import 'dart:io';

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
import 'package:nixietube/ui/screens/now_playing_screen.dart';
import 'package:nixietube/ui/state/app_state_provider.dart';
import 'package:nixietube/ui/state/player_providers.dart';
import 'package:nixietube/ui/state/player_state_compare.dart'
    show isProgressOnlyUpdate, isVolumeOnlyUpdate;
import 'package:nixietube/ui/widgets/artwork_image.dart';
import 'package:nixietube/ui/widgets/player_bar.dart';
import 'package:nixietube/ui/widgets/seek_slider.dart';
import 'package:nixietube/ui/widgets/track_row.dart';

import 'fakes.dart';

/// What the fake engine reports for the length of whatever is playing.
const _fakeDurationMs = 200000;

/// Length of the tracks this suite builds, in seconds.
const _trackDurationSec = 200;

/// Ticker windows pumped at a still position, and the ticks they carry.
const _positionTickWindows = 5;

/// Height of the loading squiggle, and of the slot it is centred in.
const _progressIndicatorHeight = 12;
const _progressSlotHeight = 24;

/// A position that moved: progress, not volume.
const _movedPositionMs = 2000;

/// The volume the drag is driven to — half, as the controller's int and as
/// the slider's own double.
/// The volume the drag is driven to — half, as the controller's int and as
/// the slider's own double.
const _volumePercent = 50;

/// The position the position-split test advances the fake engine to.
const _splitPositionMs = 5000;

/// How long to let a track change land before counting it.
const _trackChangeSettle = Duration(milliseconds: 300);

/// The volume the volume-split test sets.
const _splitVolumePercent = 42;
const _volumeSliderValue = 50.0;

class _FakeEngine extends FakeEngine {
  bool playing = false;
  int position = 0;

  @override
  Future<String?> play(String url, {String? nextUrl}) async {
    playing = true;

    return null;
  }

  @override
  Future<void> pause() async {
    playing = false;
  }

  @override
  Future<void> resume() async {
    playing = true;
  }

  @override
  Future<void> stop() async {
    playing = false;
  }

  @override
  int positionMs() => position;
  @override
  int durationMs() => _fakeDurationMs;
  @override
  bool isPlaying() => playing;
}

class _SemanticCounter extends ConsumerWidget {
  const _SemanticCounter(this.onBuild);

  final void Function() onBuild;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(playerStateProvider);
    onBuild();

    return const SizedBox.shrink();
  }
}

class _PositionCounter extends ConsumerWidget {
  const _PositionCounter(this.onBuild);

  final void Function() onBuild;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(playerPositionProvider);
    onBuild();

    return const SizedBox.shrink();
  }
}

class _VolumeCounter extends ConsumerWidget {
  const _VolumeCounter(this.onBuild);

  final void Function() onBuild;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(playerVolumeProvider);
    onBuild();

    return const SizedBox.shrink();
  }
}

/// A real queue row fed from the semantic snapshot, with a build counter, so
/// a test can tell whether a position tick reaches the row the Up next pane
/// shows.
class _QueueRowCounter extends ConsumerWidget {
  const _QueueRowCounter(this.onBuild);

  final void Function() onBuild;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final semantic = ref.watch(playerStateProvider);
    onBuild();
    final track = semantic.current;
    if (track == null) return const SizedBox.shrink();

    return TrackRow(
      track: track,
      playing: true,
      onPlay: () {},
      rateable: true,
      showPlaylists: true,
    );
  }
}

const _t1 = Track(videoId: 'v1', title: 'One', durationSec: 200);

void main() {
  testWidgets('position ticks skip screen rebuilds', (tester) async {
    final dir = Directory.systemTemp.createTempSync('nt-rebuild-test');
    addTearDown(() => dir.deleteSync(recursive: true));
    final tube = InnerTube();
    addTearDown(tube.close);
    final player = PlayerController(
      engine: _FakeEngine(),
      tube: tube,
      resolveStream: (id) async =>
          ResolvedStream(url: 'https://x/$id', bitrate: 1),
      configDirPath: dir.path,
    );
    addTearDown(player.dispose);
    final art = ArtworkStore(cacheDirPath: '${dir.path}/art');
    addTearDown(art.close);
    final state = AppState(
      tube: tube,
      player: player,
      art: art,
      config: SysConfig(configPath: '${dir.path}/config.properties'),
      openUrl: (_) async {},
    );
    addTearDown(state.dispose);

    var builds = 0;
    var ticks = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appStateProvider.overrideWith(() => state),
          playerControllerProvider.overrideWithValue(player),
        ],
        child: Consumer(
          builder: (context, ref, child) {
            ref.listen(progressTickProvider, (_, _) => ticks++);
            ref.watch(playerStateProvider);
            builds++;

            return const SizedBox.shrink();
          },
        ),
      ),
    );
    expect(builds, 1);
    state.playSongs([_t1], 0);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final afterPlay = builds;
    expect(afterPlay, greaterThan(1));

    // Five ticker windows of pure position updates.
    for (var i = 0; i < _positionTickWindows; i++) {
      await tester.pump(const Duration(milliseconds: 600));
    }
    expect(ticks, greaterThanOrEqualTo(_positionTickWindows));
    expect(
      builds,
      afterPlay,
      reason: 'position ticks must not rebuild watchers',
    );

    // A real change (pause) rebuilds exactly.
    state.player.togglePlayPause();
    await tester.pump();
    expect(builds, afterPlay + 1);
    player.dispose();
    await tester.pump();
  });

  group('selective rebuilds', () {
    ({AppState state, PlayerController player, _QuietTube tube}) buildApp({
      ArtworkStore? art,
      Future<ResolvedStream> Function(String)? resolveStream,
    }) {
      final dir = Directory.systemTemp.createTempSync('nt-select-test');
      addTearDown(() => dir.deleteSync(recursive: true));
      final tube = _QuietTube();
      addTearDown(tube.close);
      final player = PlayerController(
        engine: _FakeEngine(),
        tube: tube,
        resolveStream:
            resolveStream ??
            (id) async => ResolvedStream(url: 'https://x/$id', bitrate: 1),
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

      return (state: state, player: player, tube: tube);
    }

    testWidgets('player bar shows the explicit badge before the artist', (
      tester,
    ) async {
      final env = buildApp();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appStateProvider.overrideWith(() => env.state),
            playerControllerProvider.overrideWithValue(env.player),
          ],
          child: const MaterialApp(home: Scaffold(body: PlayerBar())),
        ),
      );
      Track song(String id, bool explicit) => Track(
        videoId: id,
        title: 'Title $id',
        artists: [const ArtistRef('Uno')],
        durationSec: _trackDurationSec,
        explicit: explicit,
      );
      env.player.playTracks([song('v1', true)]);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Title v1'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(PlayerBar),
          matching: find.byIcon(Icons.explicit),
        ),
        findsOneWidget,
      );
      // Clean tracks show no badge.
      env.player.playTracks([song('v2', false)]);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Title v2'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(PlayerBar),
          matching: find.byIcon(Icons.explicit),
        ),
        findsNothing,
      );
      env.player.dispose();
      await tester.pump();
    });

    testWidgets('player bar surface tap opens Now Playing', (tester) async {
      final env = buildApp();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appStateProvider.overrideWith(() => env.state),
            playerControllerProvider.overrideWithValue(env.player),
          ],
          child: const MaterialApp(home: Scaffold(body: PlayerBar())),
        ),
      );
      env.player.playTracks([
        const Track(
          videoId: 'v1',
          title: 'One',
          artists: [ArtistRef('Uno')],
          durationSec: 200,
        ),
      ]);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(env.state.nowOpen, isFalse);
      // The surface tap (title text, away from the buttons).
      await tester.tap(find.text('One'));
      await tester.pump();
      expect(env.state.nowOpen, isTrue);
      // Let the transition hold timer fire so no timer pends.
      await tester.pump(const Duration(milliseconds: 500));
      env.player.dispose();
      await tester.pump();
    });

    testWidgets('player bar keeps its height swapping loader and slider', (
      tester,
    ) async {
      // Hold the stream resolve so the track sits in the
      // loading state with the wavy indicator in the seek slot.
      final gate = Completer<ResolvedStream>();
      final env = buildApp(resolveStream: (_) => gate.future);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appStateProvider.overrideWith(() => env.state),
            playerControllerProvider.overrideWithValue(env.player),
          ],
          child: const MaterialApp(home: Scaffold(body: PlayerBar())),
        ),
      );
      env.player.playTracks([
        const Track(
          videoId: 'v1',
          title: 'One',
          artists: [ArtistRef('Uno')],
          durationSec: 200,
        ),
      ]);
      await tester.pump();
      expect(find.byType(M3ELinearWavyProgressIndicator), findsOneWidget);
      // The slider stays mounted even while the stream opens: it owns the
      // travel back to the start, so unmounting it mid-load is what made a
      // skip teleport while a track ending animated.
      expect(find.byType(SeekSlider), findsOneWidget);
      final loadingSize = tester.getSize(find.byType(PlayerBar));
      // The squiggle sits centered in the progress slot, exactly where the
      // slider track will be — not crushed flat against the bottom of the
      // box.
      final indRect = tester.getRect(
        find.byType(M3ELinearWavyProgressIndicator),
      );
      expect(indRect.height, _progressIndicatorHeight);
      tester
          .element(find.byType(M3ELinearWavyProgressIndicator))
          .visitAncestorElements((e) {
            final w = e.widget;
            if (w is SizedBox && w.height == _progressSlotHeight) {
              expect(
                indRect.center.dy,
                tester.getRect(find.byWidget(w)).center.dy,
              );

              return false;
            }

            return true;
          });

      // Resolved: the seek slider takes the same fixed slot,
      // so the bar must not move.
      gate.complete(const ResolvedStream(url: 'https://x/v1', bitrate: 1));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(SeekSlider), findsOneWidget);
      expect(find.byType(M3ELinearWavyProgressIndicator), findsNothing);
      expect(tester.getSize(find.byType(PlayerBar)), loadingSize);
      // The slider takes the squiggle's slot and keeps the two clocks
      // either side of it.
      expect(
        tester.getRect(find.byType(SeekSlider)).center.dy,
        indRect.center.dy,
      );
      expect(find.text('0:00'), findsOneWidget);
      expect(find.text('3:20'), findsOneWidget);

      env.player.dispose();
      await tester.pump();
    });

    testWidgets('non-tappable bar ignores surface taps, keeps controls', (
      tester,
    ) async {
      final env = buildApp();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appStateProvider.overrideWith(() => env.state),
            playerControllerProvider.overrideWithValue(env.player),
          ],
          child: const MaterialApp(
            home: Scaffold(body: PlayerBar(tappable: false)),
          ),
        ),
      );
      env.player.playTracks([
        const Track(
          videoId: 'v1',
          title: 'One',
          artists: [ArtistRef('Uno')],
          durationSec: 200,
        ),
      ]);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(find.text('One'));
      await tester.pump();
      expect(env.state.nowOpen, isFalse);
      // Inner transport controls stay live.
      await tester.tap(find.byIcon(Icons.pause_rounded));
      await tester.pump();
      expect(env.player.state.playing, isFalse);
      env.player.dispose();
      await tester.pump();
    });

    testWidgets('player bar follows track, merges and transport state', (
      tester,
    ) async {
      final env = buildApp();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appStateProvider.overrideWith(() => env.state),
            playerControllerProvider.overrideWithValue(env.player),
          ],
          child: const MaterialApp(home: Scaffold(body: PlayerBar())),
        ),
      );
      expect(find.text('Search for music to start playing'), findsOneWidget);

      // Hold the background metadata merge back so the assertions
      // below run against a deterministic queue state.
      final enrichGate = Completer<Track>();
      env.tube.enrichGate = enrichGate;
      env.player.playTracks([
        const Track(
          videoId: 'v1',
          title: 'One',
          artists: [ArtistRef('Uno')],
          durationSec: 200,
        ),
      ]);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('One'), findsOneWidget);
      expect(find.text('Uno'), findsOneWidget);
      expect(find.byIcon(Icons.pause_rounded), findsOneWidget);

      // Release the enrichment with a fixed credit: the merge replaces
      // the track object, and the bar's track select must fire for it.
      enrichGate.complete(
        const Track(
          videoId: 'v1',
          title: 'One',
          artists: [ArtistRef('Boom Kitty', browseId: 'UCBK')],
          durationSec: 200,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Boom Kitty'), findsOneWidget);
      expect(find.text('Uno'), findsNothing);

      env.player.togglePlayPause();
      await tester.pump();
      expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);
      env.player.dispose();
      await tester.pump();
    });

    testWidgets('artwork resolves once per url across parent rebuilds', (
      tester,
    ) async {
      final dir = Directory.systemTemp.createTempSync('nt-art-test');
      addTearDown(() => dir.deleteSync(recursive: true));
      // Minimal valid PNG so Image.file takes the loaded path.
      const png = [
        137,
        80,
        78,
        71,
        13,
        10,
        26,
        10,
        0,
        0,
        0,
        13,
        73,
        72,
        68,
        82,
        0,
        0,
        0,
        1,
        0,
        0,
        0,
        1,
        8,
        6,
        0,
        0,
        0,
        31,
        21,
        196,
        137,
        0,
        0,
        0,
        13,
        73,
        68,
        65,
        84,
        120,
        156,
        99,
        96,
        24,
        5,
        163,
        96,
        20,
        140,
        2,
        0,
        0,
        118,
        0,
        1,
        147,
        243,
        233,
        240,
        0,
        0,
        0,
        0,
        73,
        69,
        78,
        68,
        174,
        66,
        96,
        130,
      ];
      final file = File('${dir.path}/a.png')..writeAsBytesSync(png);
      final store = _CountingStore(
        cacheDirPath: '${dir.path}/art',
        result: file,
      );
      final env = buildApp(art: store);
      // Swap the real store for the counting one.
      String? url = 'https://x/a.png';
      late StateSetter setOuter;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [appStateProvider.overrideWith(() => env.state)],
          child: MaterialApp(
            home: StatefulBuilder(
              builder: (context, setState) {
                setOuter = setState;

                return Scaffold(body: ArtworkImage(url, size: 48));
              },
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(store.calls, 1);
      expect(find.byType(Image), findsOneWidget);
      // No per-frame builder in the tree: parent rebuilds below must
      // not re-run a future builder for the resolved file.
      expect(find.byType(FutureBuilder), findsNothing);

      // Same-url parent rebuilds must not refetch.
      setOuter(() {});
      await tester.pump();
      setOuter(() {});
      await tester.pump();
      expect(store.calls, 1);

      // A new url refetches exactly once.
      url = 'https://x/b.png';
      setOuter(() {});
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(store.calls, 2);
      env.player.dispose();
      await tester.pump();
    });

    testWidgets('missing artwork shows a placeholder without refetching', (
      tester,
    ) async {
      final dir = Directory.systemTemp.createTempSync('nt-art-null');
      addTearDown(() => dir.deleteSync(recursive: true));
      final store = _CountingStore(
        cacheDirPath: '${dir.path}/art',
      );
      final env = buildApp(art: store);
      String? url = 'https://x/missing.png';
      late StateSetter setOuter;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [appStateProvider.overrideWith(() => env.state)],
          child: MaterialApp(
            home: StatefulBuilder(
              builder: (context, setState) {
                setOuter = setState;

                return Scaffold(body: ArtworkImage(url, size: 48));
              },
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(store.calls, 1);
      expect(find.byIcon(Icons.album_rounded), findsOneWidget);
      expect(find.byType(Image), findsNothing);

      setOuter(() {});
      await tester.pump();
      expect(store.calls, 1);
      // Unmount to cancel the delayed retry before the test ends.
      url = null;
      setOuter(() {});
      await tester.pumpWidget(const SizedBox.shrink());
      env.player.dispose();
      await tester.pump();
    });
  });

  group('overlay staging', () {
    testWidgets('tabs wait for the slide while transport shows at once', (
      tester,
    ) async {
      final dir = Directory.systemTemp.createTempSync('nt-stage-test');
      addTearDown(() => dir.deleteSync(recursive: true));
      final tube = _QuietTube();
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
        art: ArtworkStore(cacheDirPath: '${dir.path}/art'),
        config: SysConfig(configPath: '${dir.path}/config.properties'),
        openUrl: (_) async {},
      );
      addTearDown(state.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appStateProvider.overrideWith(() => state),
            playerControllerProvider.overrideWithValue(player),
          ],
          child: const MaterialApp(home: Scaffold(body: NowPlayingScreen())),
        ),
      );
      player.playTracks([
        const Track(
          videoId: 'v1',
          title: 'One',
          artists: [ArtistRef('Uno')],
          durationSec: 200,
        ),
      ]);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      // The page's header and stage are up immediately; the pane stages in.
      expect(find.text('One'), findsOneWidget);
      // The queue source reads inline: "PLAYING FROM · …".
      expect(find.textContaining('PLAYING FROM'), findsOneWidget);
      expect(find.text('No lyrics available'), findsNothing);

      state.openNow();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('No lyrics available'), findsNothing);

      // Past the 250ms slide + hold: the pane stages in.
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('No lyrics available'), findsOneWidget);
      player.dispose();
      await tester.pump();
    });

    testWidgets('up next reveals the drag handle with the row menu on hover', (
      tester,
    ) async {
      final dir = Directory.systemTemp.createTempSync('nt-queue-hover');
      addTearDown(() => dir.deleteSync(recursive: true));
      final tube = _QuietTube();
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
        art: ArtworkStore(cacheDirPath: '${dir.path}/art'),
        config: SysConfig(configPath: '${dir.path}/config.properties'),
        openUrl: (_) async {},
      );
      addTearDown(state.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appStateProvider.overrideWith(() => state),
            playerControllerProvider.overrideWithValue(player),
          ],
          child: const MaterialApp(home: Scaffold(body: NowPlayingScreen())),
        ),
      );
      player.playTracks([
        const Track(
          videoId: 'v1',
          title: 'One',
          artists: [ArtistRef('Uno')],
          durationSec: 200,
        ),
        const Track(
          videoId: 'v2',
          title: 'Two',
          artists: [ArtistRef('Dos')],
          durationSec: 200,
        ),
      ]);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      state.openNow();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 700));
      // The stage opens on the lyrics; the queue pane brings the rows up.
      state.nowPlayingTabIndex = 0;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      final row = find.byType(TrackRow).first;
      final handle = find.byIcon(Icons.drag_handle_rounded);
      final rowMenu = find.descendant(
        of: row,
        matching: find.byTooltip('More actions'),
      );
      // Both controls stay hidden until the pointer enters the row.
      expect(handle, findsNothing);
      expect(rowMenu, findsNothing);

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(row));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      // The handle and the ⋮ spring in as one.
      expect(handle, findsOneWidget);
      expect(rowMenu, findsOneWidget);

      await mouse.moveTo(const Offset(1, 1));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(handle, findsNothing);
      expect(rowMenu, findsNothing);

      await mouse.removePointer();
      player.dispose();
      await tester.pump();
    });
  });

  group('volume isolation', () {
    test('volume-only detection', () {
      const track = Track(videoId: 'v', title: 'T');
      const base = PlayerState(
        current: track,
        playing: true,
        positionMs: 1000,
      );
      final quieter = base.copyWith(volume: 60);
      expect(isVolumeOnlyUpdate(base, quieter), isTrue);
      expect(isProgressOnlyUpdate(base, quieter), isFalse);
      // Position movement is progress, not volume.
      final moved = base.copyWith(positionMs: _movedPositionMs);
      expect(isVolumeOnlyUpdate(base, moved), isFalse);
      expect(isProgressOnlyUpdate(base, moved), isTrue);
      // Combined changes still take the full notify path.
      final both = quieter.copyWith(playing: false);
      expect(isVolumeOnlyUpdate(base, both), isFalse);
      expect(isProgressOnlyUpdate(base, both), isFalse);
    });

    testWidgets('volume drags tick instead of rebuilding watchers', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      final dir = Directory.systemTemp.createTempSync('nt-volume-test');
      addTearDown(() => dir.deleteSync(recursive: true));
      final tube = _QuietTube();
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
        art: ArtworkStore(cacheDirPath: '${dir.path}/art'),
        config: SysConfig(configPath: '${dir.path}/config.properties'),
        openUrl: (_) async {},
      );
      addTearDown(state.dispose);
      var builds = 0;
      var volumeTicks = 0;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appStateProvider.overrideWith(() => state),
            playerControllerProvider.overrideWithValue(player),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  Consumer(
                    builder: (context, ref, child) {
                      ref.listen(volumeTickProvider, (_, _) => volumeTicks++);
                      ref.watch(playerStateProvider);
                      builds++;

                      return const SizedBox.shrink();
                    },
                  ),
                  const Expanded(child: NowPlayingScreen()),
                  // The volume slider is part of the window's player bar.
                  const PlayerBar(),
                ],
              ),
            ),
          ),
        ),
      );
      player.playTracks([
        const Track(
          videoId: 'v1',
          title: 'One',
          artists: [ArtistRef('Uno')],
          durationSec: 200,
        ),
      ]);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final afterPlay = builds;
      expect(afterPlay, greaterThan(1));

      player.setVolume(_volumePercent);
      await tester.pump();
      expect(volumeTicks, greaterThan(0));
      expect(
        builds,
        afterPlay,
        reason: 'volume drags must not rebuild watchers',
      );
      // The slider itself follows via volumeTick: one of the two
      // sliders (seek + volume) now reads 50.
      final values = tester
          .widgetList<M3ESlider>(find.byType(M3ESlider))
          .map((s) => s.value)
          .toList();
      expect(values, contains(_volumeSliderValue));
      player.dispose();
      await tester.pump();
    });
  });

  group('provider split', () {
    testWidgets('a position tick rebuilds the position reader only', (
      tester,
    ) async {
      final dir = Directory.systemTemp.createTempSync('nt-split-test');
      addTearDown(() => dir.deleteSync(recursive: true));
      final tube = _QuietTube();
      addTearDown(tube.close);
      final engine = _FakeEngine();
      final player = PlayerController(
        engine: engine,
        tube: tube,
        resolveStream: (id) async =>
            ResolvedStream(url: 'https://x/$id', bitrate: 1),
        configDirPath: dir.path,
      );
      addTearDown(player.dispose);
      final state = AppState(
        tube: tube,
        player: player,
        art: ArtworkStore(cacheDirPath: '${dir.path}/art'),
        config: SysConfig(configPath: '${dir.path}/config.properties'),
        openUrl: (_) async {},
      );
      addTearDown(state.dispose);

      var semantic = 0;
      var position = 0;
      var volume = 0;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appStateProvider.overrideWith(() => state),
            playerControllerProvider.overrideWithValue(player),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  _SemanticCounter(() => semantic++),
                  _PositionCounter(() => position++),
                  _VolumeCounter(() => volume++),
                ],
              ),
            ),
          ),
        ),
      );
      player.playTracks([_t1]);
      await tester.pump();
      // Let the fresh-start hold clear before advancing the engine: while
      // it is held, the controller publishes 0 and the position provider
      // would not move.
      await tester.pump(const Duration(milliseconds: 600));
      final semantic0 = semantic;
      final position0 = position;
      final volume0 = volume;

      engine.position = _splitPositionMs;
      await tester.pump(const Duration(milliseconds: 600));

      expect(position, greaterThan(position0));
      expect(
        semantic,
        semantic0,
        reason: 'position must not rebuild semantic watchers',
      );
      expect(
        volume,
        volume0,
        reason: 'position must not rebuild volume watchers',
      );
    });

    testWidgets('a queue row fed from the semantic provider skips ticks', (
      tester,
    ) async {
      final dir = Directory.systemTemp.createTempSync('nt-row-tick-test');
      addTearDown(() => dir.deleteSync(recursive: true));
      final tube = _QuietTube();
      addTearDown(tube.close);
      final engine = _FakeEngine();
      final player = PlayerController(
        engine: engine,
        tube: tube,
        resolveStream: (id) async =>
            ResolvedStream(url: 'https://x/$id', bitrate: 1),
        configDirPath: dir.path,
      );
      addTearDown(player.dispose);
      final state = AppState(
        tube: tube,
        player: player,
        art: ArtworkStore(cacheDirPath: '${dir.path}/art'),
        config: SysConfig(configPath: '${dir.path}/config.properties'),
        openUrl: (_) async {},
      );
      addTearDown(state.dispose);

      const next = Track(videoId: 'v2', title: 'Two', durationSec: 200);
      var builds = 0;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appStateProvider.overrideWith(() => state),
            playerControllerProvider.overrideWithValue(player),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: _QueueRowCounter(() => builds++),
            ),
          ),
        ),
      );

      player.playTracks([_t1, next]);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      final afterPlay = builds;
      expect(afterPlay, greaterThan(1));

      // Position ticks move the position reader only; the row's data source
      // and the row itself must not rebuild.
      engine.position = _splitPositionMs;
      for (var i = 0; i < _positionTickWindows; i++) {
        await tester.pump(const Duration(milliseconds: 600));
      }
      expect(
        builds,
        afterPlay,
        reason: 'position ticks must not rebuild a queue row',
      );

      // A real track change is a semantic change and does rebuild.
      player.playAt(1);
      await tester.pump();
      await tester.pump(_trackChangeSettle);
      expect(builds, greaterThan(afterPlay));
    });

    testWidgets('a volume change rebuilds the volume reader only', (
      tester,
    ) async {
      final dir = Directory.systemTemp.createTempSync('nt-split-vol');
      addTearDown(() => dir.deleteSync(recursive: true));
      final tube = _QuietTube();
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
        art: ArtworkStore(cacheDirPath: '${dir.path}/art'),
        config: SysConfig(configPath: '${dir.path}/config.properties'),
        openUrl: (_) async {},
      );
      addTearDown(state.dispose);

      var semantic = 0;
      var position = 0;
      var volume = 0;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appStateProvider.overrideWith(() => state),
            playerControllerProvider.overrideWithValue(player),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  _SemanticCounter(() => semantic++),
                  _PositionCounter(() => position++),
                  _VolumeCounter(() => volume++),
                ],
              ),
            ),
          ),
        ),
      );
      player.playTracks([_t1]);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final semantic0 = semantic;
      final position0 = position;
      final volume0 = volume;

      player.setVolume(_splitVolumePercent);
      await tester.pump();

      expect(volume, greaterThan(volume0));
      expect(
        semantic,
        semantic0,
        reason: 'volume must not rebuild semantic watchers',
      );
      expect(
        position,
        position0,
        reason: 'volume must not rebuild position watchers',
      );
    });

    testWidgets('a track change rebuilds the semantic reader', (tester) async {
      final dir = Directory.systemTemp.createTempSync('nt-split-track');
      addTearDown(() => dir.deleteSync(recursive: true));
      final tube = _QuietTube();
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
        art: ArtworkStore(cacheDirPath: '${dir.path}/art'),
        config: SysConfig(configPath: '${dir.path}/config.properties'),
        openUrl: (_) async {},
      );
      addTearDown(state.dispose);

      var semantic = 0;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appStateProvider.overrideWith(() => state),
            playerControllerProvider.overrideWithValue(player),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: _SemanticCounter(() => semantic++),
            ),
          ),
        ),
      );
      player.playTracks([_t1]);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final before = semantic;

      player.playTracks([
        const Track(
          videoId: 'v2',
          title: 'Two',
          artists: [ArtistRef('Dos')],
          durationSec: 200,
        ),
      ]);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(semantic, greaterThan(before));
    });
  });

  group('fullscreen lyrics', () {
    testWidgets('expand shows bar + lyrics, collapse and close restore', (
      tester,
    ) async {
      final dir = Directory.systemTemp.createTempSync('nt-full-lyrics');
      addTearDown(() => dir.deleteSync(recursive: true));
      final tube = _QuietTube();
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
        art: ArtworkStore(cacheDirPath: '${dir.path}/art'),
        config: SysConfig(configPath: '${dir.path}/config.properties'),
        openUrl: (_) async {},
      );
      addTearDown(state.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appStateProvider.overrideWith(() => state),
            playerControllerProvider.overrideWithValue(player),
          ],
          child: const MaterialApp(home: Scaffold(body: NowPlayingScreen())),
        ),
      );
      player.playTracks([
        const Track(
          videoId: 'v1',
          title: 'One',
          artists: [ArtistRef('Uno')],
          durationSec: 200,
        ),
      ]);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      // Standard two-column view: no mini bar, no collapse control.
      expect(find.text('One'), findsWidgets);
      expect(find.byType(PlayerBar), findsNothing);
      expect(find.byIcon(Icons.fullscreen_exit_rounded), findsNothing);

      // The expand control lives in the header, beside the lyrics source.
      state.openNow();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.byIcon(Icons.fullscreen_rounded));
      await tester.pump();
      expect(state.lyricsFull, isTrue);
      expect(find.byType(PlayerBar), findsOneWidget);
      expect(find.byIcon(Icons.fullscreen_exit_rounded), findsOneWidget);
      expect(find.text('No lyrics available'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.fullscreen_exit_rounded));
      await tester.pump();
      expect(state.lyricsFull, isFalse);
      expect(find.byType(PlayerBar), findsNothing);

      // Closing from fullscreen always lands back on standard view.
      state.expandLyrics();
      await tester.pump();
      expect(find.byType(PlayerBar), findsOneWidget);
      state.closeNow();
      await tester.pump(const Duration(milliseconds: 500));
      expect(state.lyricsFull, isFalse);
      expect(state.nowOpen, isFalse);
      expect(find.byType(PlayerBar), findsNothing);
      player.dispose();
      await tester.pump();
    });
  });
}

/// InnerTube double with inert metadata so widget tests stay offline.
class _QuietTube extends InnerTube {
  /// Held enrichment: tests release the background metadata merge
  /// deterministically instead of racing it.
  Completer<Track>? enrichGate;

  @override
  Future<Track> enrichTrack(Track track) async {
    final gate = enrichGate;
    if (gate != null) return gate.future;

    return track;
  }

  @override
  Future<RatingStatus> rating(String videoId) async => RatingStatus.unknown;
}

/// ArtworkStore double counting file resolutions.
class _CountingStore extends ArtworkStore {
  _CountingStore({required super.cacheDirPath, this.result});

  File? result;
  int calls = 0;

  @override
  Future<File?> file(String url) {
    calls++;

    return Future.value(result);
  }

  @override
  Future<(int, int)?> tileSize(String url) => Future.value(const (100, 100));
}
