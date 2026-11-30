// Behavior tests for the shared seek slider: tapping a
// point glides the thumb to it, dragging snaps to the
// finger instantly, and a song ending sweeps the thumb
// from the end back to the start instead of teleporting.

import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:m3e_core/m3e_core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

import 'package:provider/provider.dart';

import 'package:nixietube/core/artwork/artwork_store.dart';
import 'package:nixietube/core/innertube/inner_tube.dart';
import 'package:nixietube/core/innertube/stream_resolver.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/core/player/player_controller.dart';
import 'package:nixietube/sys/sys_config.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/widgets/seek_slider.dart';

class _FakeEngine extends FakeEngine {
  int position = 0;
  bool playing = false;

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
  Future<void> seekTo(int ms) async {
    position = ms;
  }

  @override
  int positionMs() => position;

  @override
  int durationMs() => 200000;

  @override
  bool isPlaying() => playing;
}

/// InnerTube stub: the real client schedules network
/// retries whose timers outlive the test.
class _QuietTube extends InnerTube {
  @override
  Future<Track> enrichTrack(Track track) async => track;

  @override
  Future<RatingStatus> rating(String videoId) async => RatingStatus.unknown;
}

const _t1 = Track(videoId: 'v1', title: 'One', durationSec: 200);
const _t2 = Track(videoId: 'v2', title: 'Two', durationSec: 200);

/// Pumps a 400px-wide SeekSlider over a fresh AppState with
/// one loaded track (200s), returning the state and the
/// controllable engine.
Future<({AppState state, _FakeEngine engine, PlayerController player})>
_setupSlider(WidgetTester tester, {Future<void>? gate}) async {
  final dir = Directory.systemTemp.createTempSync('nt-seek-test');
  addTearDown(() => dir.deleteSync(recursive: true));
  final tube = _QuietTube();
  addTearDown(tube.close);
  final engine = _FakeEngine();
  final player = PlayerController(
    engine: engine,
    tube: tube,
    // `gate` holds the *next* stream's open, so a test can watch the bar
    // while the player reports loading — the window a manual skip creates.
    resolveStream: (id) async {
      if (gate != null && id != 'v1') await gate;
      return ResolvedStream(url: 'https://x/$id', bitrate: 1);
    },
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

  await tester.pumpWidget(
    ChangeNotifierProvider.value(
      value: state,
      child: MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 400,
              height: 100,
              // Rebuilt with the state, like the player bar it stands in
              // for: the loading flag changes while the slider stays mounted.
              child: ListenableBuilder(
                listenable: state,
                builder: (context, _) => SeekSlider(
                  state: state,
                  loading: state.player.state.loading,
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  state.playSongs([_t1], 0);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
  return (state: state, engine: engine, player: player);
}

double _sliderValue(WidgetTester tester) =>
    tester.widget<M3ESlider>(find.byType(M3ESlider)).value;

/// Where the thumb sits within the track, 0..1, whatever the slider's own
/// range happens to be while a new track's duration is still unknown.
double _fraction(WidgetTester tester) {
  final slider = tester.widget<M3ESlider>(find.byType(M3ESlider));
  return slider.max <= 1 ? 0 : slider.value / slider.max;
}

/// Pumps in 10ms steps until [check] passes or the budget
/// runs out, returning whether it ever did. Animation
/// controllers lag a pump behind the clock in widget tests,
//  so mid-flight values are sampled rather than assumed.
Future<bool> _pumpUntil(
  WidgetTester tester,
  bool Function(double value) check, {
  int steps = 60,
}) async {
  for (var i = 0; i < steps; i++) {
    await tester.pump(const Duration(milliseconds: 10));
    if (check(_sliderValue(tester))) return true;
  }
  return false;
}

void main() {
  testWidgets('tapping a point glides the thumb to it', (tester) async {
    final r = await _setupSlider(tester);
    final rect = tester.getRect(find.byType(M3ESlider));
    // Tap ~70% across: 140s of the 200s track.
    await tester.tapAt(rect.center + Offset(rect.width * 0.2, 0));
    // The thumb passes through the middle of the track on
    // its way to the tapped point (a teleport would not).
    expect(await _pumpUntil(tester, (v) => v > 20000 && v < 135000), isTrue);
    await tester.pumpAndSettle();
    // The tap lands 20% past center; the M3E slider
    // insets the track by the thumb radius on each
    // side, so map the offset through the same math.
    const margin = M3ESliderDefaults.thumbRadius;
    final fraction =
        ((rect.center.dx + rect.width * 0.2 - rect.left - margin) /
                (rect.width - 2 * margin))
            .clamp(0.0, 1.0);
    final expected = fraction * 200000;
    expect(_sliderValue(tester), closeTo(expected, 0.5));
    expect(r.state.player.state.positionMs, expected.round());
    r.player.dispose();
    await tester.pump();
  });

  testWidgets('dragging snaps to the finger instantly', (tester) async {
    final r = await _setupSlider(tester);
    final rect = tester.getRect(find.byType(M3ESlider));
    final center = rect.center;
    final gesture = await tester.startGesture(center);
    addTearDown(gesture.removePointer);
    // A real drag streams updates every frame: the first
    // one may begin a glide, the rest snap to the finger
    // and cancel it.
    await gesture.moveTo(center + const Offset(30, 0));
    await gesture.moveTo(center + const Offset(60, 0));
    await gesture.moveTo(center + const Offset(120, 0));
    await gesture.moveTo(center + const Offset(160, 0));
    await gesture.up();
    await tester.pump();
    // ~92% across: the finger's final position, no glide.
    final value = _sliderValue(tester);
    expect(value, greaterThan(160000));
    expect(value, lessThan(200000));
    await tester.pump(const Duration(milliseconds: 100));
    expect(_sliderValue(tester), closeTo(value, 1));
    expect(r.state.player.state.positionMs, closeTo(value, 1));
    r.player.dispose();
    await tester.pump();
  });

  testWidgets('a new track travels the bar back to the start', (tester) async {
    final r = await _setupSlider(tester);
    r.engine.position = 500;
    await tester.pump(const Duration(milliseconds: 600));
    r.engine.position = 198000;
    await tester.pump(const Duration(milliseconds: 600));
    expect(_sliderValue(tester), closeTo(198000, 1000));

    // Another song takes over: the bar belongs to it, so it is back at
    // the start at once instead of gliding across from the old song.
    // A real backend opens the new source at 0. The bar travels there from
    // where it was, on its own clock, instead of teleporting. Measured as a
    // fraction: while the duration is unknown the slider's scale collapses,
    // so a raw millisecond value cannot tell "near the start" from "near the
    // end".
    r.engine.position = 0;
    r.state.playSongs(const [_t1, _t2], 1);
    await tester.pump();
    final seen = <double>[];
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 30));
      seen.add(_fraction(tester));
    }
    expect(seen.first, greaterThan(0.9), reason: 'still on the old song');
    expect(
      seen.any((f) => f > 0.1 && f < 0.9),
      isTrue,
      reason: 'the bar travelled back instead of jumping to the start',
    );
    expect(seen.last, lessThan(0.02), reason: 'it arrives at the start');

    // And it follows a bezier, not a straight line: the distance covered per
    // sample is small at first, largest mid-flight, then small again as it
    // settles on the start. A linear ramp peaks on the first sample, and a
    // plain ease-out peaks there too.
    final steps = [
      for (var i = 1; i < seen.length; i++)
        if (seen[i - 1] - seen[i] > 0.0001) seen[i - 1] - seen[i],
    ];
    expect(steps.length, greaterThan(4), reason: 'the travel was sampled');
    final peak = steps.indexOf(steps.reduce((a, b) => a > b ? a : b));
    expect(peak, greaterThan(0), reason: 'it starts slowly');
    expect(peak, lessThan(steps.length - 1), reason: 'it lands softly');

    // The previous track's position is still what the engine reports
    // for a poll or two: the bar stays put rather than following it.
    r.engine.position = 198000;
    await tester.pump(const Duration(milliseconds: 600));
    expect(_sliderValue(tester), lessThan(1));

    // The new stream starts: progress flows again.
    r.engine.position = 800;
    await tester.pump(const Duration(milliseconds: 600));
    expect(_sliderValue(tester), closeTo(800, 500));
    r.player.dispose();
    await tester.pump();
  });

  testWidgets('a stop between tracks travels the bar home only once', (
    tester,
  ) async {
    // The gap between two songs has no current track in it. Measuring the
    // fraction (not the raw ms, whose range collapses while the duration is
    // unknown) shows whether the travel restarts from the old end.
    final r = await _setupSlider(tester);
    r.engine.position = 500;
    await tester.pump(const Duration(milliseconds: 600));
    r.engine.position = 198000;
    await tester.pump(const Duration(milliseconds: 600));
    expect(_sliderValue(tester), closeTo(198000, 1000));

    r.state.player.stop();
    await tester.pump();
    r.engine.position = 0;
    r.state.playSongs(const [_t1, _t2], 1);
    await tester.pump();

    var dropped = false;
    var roseAgain = false;
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      final value = _fraction(tester);
      if (value < 0.5) dropped = true;
      if (dropped && value > 0.75) roseAgain = true;
      if (i == 20) r.engine.position = 2000;
    }
    expect(
      roseAgain,
      isFalse,
      reason: 'the travel must not restart from the old end position',
    );
    expect(_fraction(tester), closeTo(0.01, 0.02));
  });

  testWidgets('a manual skip travels the bar back the same way', (
    tester,
  ) async {
    final gate = Completer<void>();
    final r = await _setupSlider(tester, gate: gate.future);
    r.state.playSongs(const [_t1, _t2], 0);
    r.engine.position = 500;
    await tester.pump(const Duration(milliseconds: 600));
    r.engine.position = 40000;
    await tester.pump(const Duration(milliseconds: 600));
    expect(_sliderValue(tester), closeTo(40000, 2000));

    // The listener skips, rather than waiting for the song to end. The next
    // stream stays gated for a few frames, so the bar is on screen while the
    // player reports loading — the window that used to unmount it.
    r.engine.position = 0;
    r.state.player.next();
    await tester.pump();
    final seen = <double>[];
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 30));
      expect(
        find.byType(M3ESlider),
        findsOneWidget,
        reason: 'the bar stays on screen while the next stream opens',
      );
      seen.add(_fraction(tester));
    }
    gate.complete();
    for (var i = 0; i < 24; i++) {
      await tester.pump(const Duration(milliseconds: 30));
      seen.add(_fraction(tester));
    }
    expect(seen.first, greaterThan(0.15), reason: 'it starts at the old spot');
    expect(
      seen.any((f) => f > 0.02 && f < 0.15),
      isTrue,
      reason: 'the bar travelled back instead of jumping to the start',
    );
    expect(seen.last, lessThan(0.02), reason: 'it arrives at the start');
  });

  testWidgets('a finished song sweeps the thumb back to the start', (
    tester,
  ) async {
    final r = await _setupSlider(tester);
    // The fresh-start hold releases once the engine restarts near 0.
    r.engine.position = 500;
    await tester.pump(const Duration(milliseconds: 600));
    // Near the end of the track…
    r.engine.position = 198000;
    await tester.pump(const Duration(milliseconds: 600));
    expect(_sliderValue(tester), closeTo(198000, 1000));
    // …then the position resets (track ended / repeat).
    r.engine.position = 0;
    await tester.pump(const Duration(milliseconds: 500));
    // The thumb glides back through the middle of the
    // track instead of teleporting to 0.
    expect(await _pumpUntil(tester, (v) => v > 50000 && v < 150000), isTrue);
    await tester.pumpAndSettle();
    expect(_sliderValue(tester), lessThan(1));
    r.player.dispose();
    await tester.pump();
  });
}
