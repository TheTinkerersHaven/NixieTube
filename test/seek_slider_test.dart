// Behavior tests for the shared seek slider: tapping a
// point glides the thumb to it, dragging snaps to the
// finger instantly, and a song ending sweeps the thumb
// from the end back to the start instead of teleporting.

import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter_test/flutter_test.dart';
import 'package:m3e_core/m3e_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/artwork/artwork_store.dart';
import 'package:nixietube/core/innertube/inner_tube.dart';
import 'package:nixietube/core/innertube/stream_resolver.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/core/player/audio_cache.dart';
import 'package:nixietube/core/player/downloads.dart';
import 'package:nixietube/core/player/player_controller.dart';
import 'package:nixietube/sys/sys_config.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/widgets/seek_slider.dart';
import 'package:provider/provider.dart';

import 'fakes.dart';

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
  int durationMs() => _trackDurationMs;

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

class _FakeCache extends AudioCache {
  _FakeCache() : super(resolveUrl: (_) async => null);

  bool enabledValue = true;
  bool downloaded = false;
  double? fraction;

  @override
  bool get enabled => enabledValue;

  @override
  bool isDownloaded(String videoId) => enabledValue && downloaded;

  @override
  double? fractionOf(String videoId) => fraction;
}

const _t1 = Track(videoId: 'v1', title: 'One', durationSec: 200);
const _t2 = Track(videoId: 'v2', title: 'Two', durationSec: 200);

// Fixture measurements: the track is 200 s long, and these are points along
// it — the first poll after a start, and near the end where a finished song
// hands over.
const _trackDurationMs = 200000;
const _startedMs = 500;
const _nearEndMs = 198000;
const _newStreamStartMs = 800;
const _manualSkipStartMs = 40000;
const _progressResumeMs = 2000;
const _midFlightAboveMs = 20000;
const _midFlightBelowMs = 135000;
const _draggedPastMs = 160000;
const _sweepAboveMs = 50000;
const _sweepBelowMs = 150000;

// How far a measured position may sit from the value it is compared with.
const _landingToleranceMs = 0.5;
const _positionToleranceMs = 500;
const _manualSkipToleranceMs = 2000;

// Fractions of the bar: where the tap lands, the band a travel is sampled
// through, and how near the start counts as arrived.
const _tapPastCenterFraction = 0.2;
const _travelFractionFloor = 0.1;
const _travelFractionCeiling = 0.9;
const _minStepFraction = 0.0001;
const _manualSkipStartFraction = 0.15;
const _droppedBelowFraction = 0.5;
const _roseAgainAboveFraction = 0.75;
const _startFraction = 0.01;
const _startTolerance = 0.02;
const _quarterDownloaded = 0.25;
const _halfDownloaded = 0.5;
const _geometryTolerance = 0.0001;
const _hoveredThumbHalfWidth = M3ESliderDefaults.thumbWidth / 2 / 2;

// Frames and samples a test pumps through.
const _travelSamples = 30;
const _minTravelSamples = 4;
const _loadingWindowFrames = 6;
const _postGateFrames = 24;
const _progressResumeFrame = 20;

/// Pumps a 400px-wide SeekSlider over a fresh AppState with
/// one loaded track (200s), returning the state and the
/// controllable engine.
Future<({AppState state, _FakeEngine engine, PlayerController player})>
_setupSlider(
  WidgetTester tester, {
  Future<void>? gate,
  Downloads? downloads,
}) async {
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
    downloads: downloads,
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

DownloadedTrackPainter? _downloadedPainter(WidgetTester tester) {
  for (final paint in tester.widgetList<CustomPaint>(
    find.byType(CustomPaint),
  )) {
    final painter = paint.painter;
    if (painter is DownloadedTrackPainter) return painter;
  }

  return null;
}

double? _downloadedFraction(WidgetTester tester) =>
    _downloadedPainter(tester)?.downloadedFraction;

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
  testWidgets('download progress fills the secondary track live', (
    tester,
  ) async {
    final cache = _FakeCache();
    final downloads = Downloads(cache);
    addTearDown(downloads.dispose);
    cache.fraction = 0;
    final r = await _setupSlider(tester, downloads: downloads);

    expect(_downloadedFraction(tester), 0);
    final slider = tester.widget<M3ESlider>(find.byType(M3ESlider));
    final colors = slider.decoration?.colors;
    expect(colors, isNotNull);
    expect(colors?.thumbColor, isNot(Colors.transparent));
    expect(colors?.activeTrackColor, isNot(Colors.transparent));
    expect(colors?.inactiveTrackColor, isNot(Colors.transparent));
    expect(find.byType(M3ESeekbar), findsNothing);

    cache.fraction = _quarterDownloaded;
    cache.revision.value++;
    await tester.pump();
    expect(_downloadedFraction(tester), _quarterDownloaded);

    cache.fraction = _halfDownloaded;
    cache.revision.value++;
    await tester.pump();
    expect(_downloadedFraction(tester), _halfDownloaded);

    cache.fraction = null;
    cache.downloaded = true;
    cache.revision.value++;
    await tester.pump();
    expect(_downloadedFraction(tester), 1.0);
    r.player.dispose();
    await tester.pump();
  });

  testWidgets('downloaded segment keeps the thumb gap through hover', (
    tester,
  ) async {
    final cache = _FakeCache()..fraction = _quarterDownloaded;
    final downloads = Downloads(cache);
    addTearDown(downloads.dispose);
    final r = await _setupSlider(tester, downloads: downloads);
    final size = tester.getSize(find.byType(M3ESlider));
    final painter = _downloadedPainter(tester);
    final rect = painter?.downloadedRect(size);
    expect(painter, isNotNull);
    expect(rect, isNotNull);
    if (painter == null || rect == null) return;

    const margin = M3ESliderDefaults.thumbRadius;
    final trackLength = size.width - 2 * margin;
    final thumbX = margin + trackLength * painter.valueFraction;
    final restLeft =
        thumbX +
        M3ESliderDefaults.thumbWidth / 2 +
        M3ESliderDefaults.thumbTrackGapSize;
    expect(rect.left, closeTo(restLeft, _geometryTolerance));
    expect(
      rect.right,
      closeTo(
        margin + trackLength * _quarterDownloaded,
        _geometryTolerance,
      ),
    );
    expect(rect.left, greaterThan(thumbX));

    final gesture = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
    );
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);
    await gesture.moveTo(tester.getCenter(find.byType(M3ESlider)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    final hovered = _downloadedPainter(tester);
    final hoveredRect = hovered?.downloadedRect(size);
    expect(hovered?.interactionProgress, 1.0);
    expect(hoveredRect, isNotNull);
    if (hovered == null || hoveredRect == null) return;
    final hoverThumbX = margin + trackLength * hovered.valueFraction;
    final hoverLeft =
        hoverThumbX +
        _hoveredThumbHalfWidth +
        M3ESliderDefaults.thumbTrackGapSize;
    expect(hoveredRect.left, closeTo(hoverLeft, _geometryTolerance));

    await gesture.moveTo(Offset.zero);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(_downloadedPainter(tester)?.interactionProgress, 0.0);
    r.player.dispose();
    await tester.pump();
  });

  testWidgets('an unknown or disabled download leaves no secondary track', (
    tester,
  ) async {
    final cache = _FakeCache();
    final downloads = Downloads(cache);
    addTearDown(downloads.dispose);
    final r = await _setupSlider(tester, downloads: downloads);

    expect(_downloadedFraction(tester), isNull);

    cache.fraction = _halfDownloaded;
    cache.downloaded = true;
    cache.enabledValue = false;
    cache.revision.value++;
    await tester.pump();
    expect(_downloadedFraction(tester), isNull);
    r.player.dispose();
    await tester.pump();
  });

  testWidgets('tapping a point glides the thumb to it', (tester) async {
    final r = await _setupSlider(tester);
    final rect = tester.getRect(find.byType(M3ESlider));
    // Tap ~70% across: 140s of the 200s track.
    await tester.tapAt(
      rect.center + Offset(rect.width * _tapPastCenterFraction, 0),
    );
    // The thumb passes through the middle of the track on
    // its way to the tapped point (a teleport would not).
    expect(
      await _pumpUntil(
        tester,
        (v) => v > _midFlightAboveMs && v < _midFlightBelowMs,
      ),
      isTrue,
    );
    await tester.pumpAndSettle();
    // The tap lands 20% past center; the M3E slider
    // insets the track by the thumb radius on each
    // side, so map the offset through the same math.
    const margin = M3ESliderDefaults.thumbRadius;
    final fraction =
        ((rect.center.dx +
                    rect.width * _tapPastCenterFraction -
                    rect.left -
                    margin) /
                (rect.width - 2 * margin))
            .clamp(0.0, 1.0);
    final expected = fraction * _trackDurationMs;
    expect(_sliderValue(tester), closeTo(expected, _landingToleranceMs));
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
    expect(value, greaterThan(_draggedPastMs));
    expect(value, lessThan(_trackDurationMs));
    await tester.pump(const Duration(milliseconds: 100));
    expect(_sliderValue(tester), closeTo(value, 1));
    expect(r.state.player.state.positionMs, closeTo(value, 1));
    r.player.dispose();
    await tester.pump();
  });

  testWidgets('a new track travels the bar back to the start', (tester) async {
    final r = await _setupSlider(tester);
    r.engine.position = _startedMs;
    await tester.pump(const Duration(milliseconds: 600));
    r.engine.position = _nearEndMs;
    await tester.pump(const Duration(milliseconds: 600));
    expect(_sliderValue(tester), closeTo(_nearEndMs, 1000));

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
    for (var i = 0; i < _travelSamples; i++) {
      await tester.pump(const Duration(milliseconds: 30));
      seen.add(_fraction(tester));
    }
    expect(
      seen.first,
      greaterThan(_travelFractionCeiling),
      reason: 'still on the old song',
    );
    expect(
      seen.any(
        (f) => f > _travelFractionFloor && f < _travelFractionCeiling,
      ),
      isTrue,
      reason: 'the bar travelled back instead of jumping to the start',
    );
    expect(
      seen.last,
      lessThan(_startTolerance),
      reason: 'it arrives at the start',
    );

    // And it follows a bezier, not a straight line: the distance covered per
    // sample is small at first, largest mid-flight, then small again as it
    // settles on the start. A linear ramp peaks on the first sample, and a
    // plain ease-out peaks there too.
    final steps = [
      for (var i = 1; i < seen.length; i++)
        if (seen[i - 1] - seen[i] > _minStepFraction) seen[i - 1] - seen[i],
    ];
    expect(
      steps.length,
      greaterThan(_minTravelSamples),
      reason: 'the travel was sampled',
    );
    final peak = steps.indexOf(steps.reduce((a, b) => a > b ? a : b));
    expect(peak, greaterThan(0), reason: 'it starts slowly');
    expect(peak, lessThan(steps.length - 1), reason: 'it lands softly');

    // The previous track's position is still what the engine reports
    // for a poll or two: the bar stays put rather than following it.
    r.engine.position = _nearEndMs;
    await tester.pump(const Duration(milliseconds: 600));
    expect(_sliderValue(tester), lessThan(1));

    // The new stream starts: progress flows again.
    r.engine.position = _newStreamStartMs;
    await tester.pump(const Duration(milliseconds: 600));
    expect(
      _sliderValue(tester),
      closeTo(_newStreamStartMs, _positionToleranceMs),
    );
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
    r.engine.position = _startedMs;
    await tester.pump(const Duration(milliseconds: 600));
    r.engine.position = _nearEndMs;
    await tester.pump(const Duration(milliseconds: 600));
    expect(_sliderValue(tester), closeTo(_nearEndMs, 1000));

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
      if (value < _droppedBelowFraction) dropped = true;
      if (dropped && value > _roseAgainAboveFraction) roseAgain = true;
      if (i == _progressResumeFrame) r.engine.position = _progressResumeMs;
    }
    expect(
      roseAgain,
      isFalse,
      reason: 'the travel must not restart from the old end position',
    );
    expect(_fraction(tester), closeTo(_startFraction, _startTolerance));
  });

  testWidgets('a manual skip travels the bar back the same way', (
    tester,
  ) async {
    final gate = Completer<void>();
    final r = await _setupSlider(tester, gate: gate.future);
    r.state.playSongs(const [_t1, _t2], 0);
    r.engine.position = _startedMs;
    await tester.pump(const Duration(milliseconds: 600));
    r.engine.position = _manualSkipStartMs;
    await tester.pump(const Duration(milliseconds: 600));
    expect(
      _sliderValue(tester),
      closeTo(_manualSkipStartMs, _manualSkipToleranceMs),
    );

    // The listener skips, rather than waiting for the song to end. The next
    // stream stays gated for a few frames, so the bar is on screen while the
    // player reports loading — the window that used to unmount it.
    r.engine.position = 0;
    r.state.player.next();
    await tester.pump();
    final seen = <double>[];
    for (var i = 0; i < _loadingWindowFrames; i++) {
      await tester.pump(const Duration(milliseconds: 30));
      expect(
        find.byType(M3ESlider),
        findsOneWidget,
        reason: 'the bar stays on screen while the next stream opens',
      );
      seen.add(_fraction(tester));
    }
    gate.complete();
    for (var i = 0; i < _postGateFrames; i++) {
      await tester.pump(const Duration(milliseconds: 30));
      seen.add(_fraction(tester));
    }
    expect(
      seen.first,
      greaterThan(_manualSkipStartFraction),
      reason: 'it starts at the old spot',
    );
    expect(
      seen.any(
        (f) => f > _startTolerance && f < _manualSkipStartFraction,
      ),
      isTrue,
      reason: 'the bar travelled back instead of jumping to the start',
    );
    expect(
      seen.last,
      lessThan(_startTolerance),
      reason: 'it arrives at the start',
    );
  });

  testWidgets('a finished song sweeps the thumb back to the start', (
    tester,
  ) async {
    final r = await _setupSlider(tester);
    // The fresh-start hold releases once the engine restarts near 0.
    r.engine.position = _startedMs;
    await tester.pump(const Duration(milliseconds: 600));
    // Near the end of the track…
    r.engine.position = _nearEndMs;
    await tester.pump(const Duration(milliseconds: 600));
    expect(_sliderValue(tester), closeTo(_nearEndMs, 1000));
    // …then the position resets (track ended / repeat).
    r.engine.position = 0;
    await tester.pump(const Duration(milliseconds: 500));
    // The thumb glides back through the middle of the
    // track instead of teleporting to 0.
    expect(
      await _pumpUntil(
        tester,
        (v) => v > _sweepAboveMs && v < _sweepBelowMs,
      ),
      isTrue,
    );
    await tester.pumpAndSettle();
    expect(_sliderValue(tester), lessThan(1));
    r.player.dispose();
    await tester.pump();
  });
}
