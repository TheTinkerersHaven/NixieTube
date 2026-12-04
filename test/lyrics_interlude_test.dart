// Instrumental passages in the lyrics list: a squiggle that fills where the
// timings leave a long stretch with nothing sung in it — and only where they
// actually say so.

import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:m3e_core/m3e_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/innertube/inner_tube.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/ui/theme.dart';
import 'package:nixietube/ui/widgets/lyrics_list.dart';
import 'package:nixietube/ui/widgets/player_bar.dart';
import 'package:provider/provider.dart';

import 'fakes.dart';

LyricLine _line(
  int ms,
  String text, {
  int endMs = -1,
  List<LyricWord>? words,
}) => LyricLine(timeMs: ms, text: text, endMs: endMs, words: words ?? const []);

/// Lines with one 14 s passage between 13 s and 27 s, and a leading 3 s
/// nothing: the fixture most of these tests share.
const _passageLines = [
  LyricLine(timeMs: 0, text: 'first', endMs: 2000),
  LyricLine(timeMs: 3000, text: 'second', endMs: 13000),
];

List<LyricLine> _withThird({int thirdAt = 27000}) => [
  ..._passageLines,
  LyricLine(timeMs: thirdAt, text: 'third'),
];

/// Pumps [lines] at [positionMs] and lets the list settle into place.
Future<void> _pump(
  WidgetTester tester,
  List<LyricLine> lines, {
  int positionMs = 0,
}) async {
  final state = await bootAppState(tube: InnerTube(), lyricFetchers: const {});
  await tester.pumpWidget(
    MaterialApp(
      theme: buildTheme(),
      home: ChangeNotifierProvider.value(
        value: state,
        child: Scaffold(
          body: SizedBox(
            height: 600,
            child: LyricsList(
              ctrl: ScrollController(),
              lyrics: lines,
              positionMs: positionMs,
              state: state,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 20));
}

/// The squiggle the list painted, or null when it drew none.
LyricsSquigglePainter? _squiggle(WidgetTester tester) {
  for (final paint in tester.widgetList<CustomPaint>(
    find.byType(CustomPaint),
  )) {
    final painter = paint.painter;
    if (painter is LyricsSquigglePainter) return painter;
  }

  return null;
}

/// The squiggle's progress, as the list handed it to the painter.
double? _progress(WidgetTester tester) => _squiggle(tester)?.progress;

/// An engine whose position the test moves by hand.
class _MovingEngine extends FakeEngine {
  int pos = 0;

  @override
  int positionMs() => pos;

  @override
  int durationMs() => _trackDurationMs;

  @override
  bool isPlaying() => true;
}

const _track = Track(
  videoId: 'v1',
  title: 'A song',
  artists: [ArtistRef('A')],
  durationSec: 200,
);

/// The engine's track length, which the player bar's slider is read
/// against.
const _trackDurationMs = 200000;

// The `_withThird` fixture: nothing sung from 13 s to 27 s, the 14 s
// passage most of these tests work in.
const _passageLengthMs = 14000;
const _intoPassageMs = 20000; // 7 s into it: halfway
const _afterPassageMs = 29000; // inside the line that follows it
const _justBeforeNextLineMs = 26999; // one millisecond before it lands

/// Half of a stretch, in the milliseconds a playhead is set in and as the
/// fraction the painter is given.
const _halfwayMs = 7000;
const _halfwayProgress = 0.5;

/// How far a fraction of the passage may land from what is expected.
const _exactTolerance = 1e-6;
const _looseTolerance = 1e-3;

/// A playhead early in the song, before anything these tests assert about.
const _earlyPositionMs = 2000;

// A line, a 4 s breath, a line: every gap too short to be a passage.
const _breathFirstEndMs = 4000;
const _breathSecondStartMs = 8000;
const _breathSecondEndMs = 12000;
const _breathThirdStartMs = 16000;

/// The line after a word that rings out at 10 s: it comes in 4 s later, so
/// what is left is a breath and not a passage.
const _nextLineAfterWordsMs = 14000;

/// Two stamps 30 s apart with nothing saying where the first line stops: not
/// evidence that nothing is sung between them.
const _lineSyncedGapMs = 30000;

/// The intro fixture: 14 s of nothing before the first line, which ends at
/// 17 s, and the line after it at 20 s.
const _introLengthMs = 14000;
const _introLineEndMs = 17000;
const _introSecondLineMs = 20000;

/// The short-intro fixture: 4 s of nothing, its line ending at 8 s, and the
/// next one at 12 s.
const _shortIntroMs = 4000;
const _shortIntroLineEndMs = 8000;
const _shortIntroNextLineMs = 12000;

/// A playhead past the stamp every row shares.
const _pastEveryStampMs = 5000;

// The squiggle's own geometry: a line of lyrics tall, with a gap between the
// played run and the part still to play, in whole pixels.
const _squiggleHeightPx = 10;
const _runGapPx = 4;

// The canvas its ink is measured on, and the pixel the alpha channel sits at
// in an RGBA byte.
const _canvasWidthPx = 96;
const _bytesPerPixel = 4;

/// Where the played run stops (half the canvas), where the unplayed one
/// resumes past the gap, and the single blank column the two runs' round
/// caps leave between them.
const _playedRunEndX = 48;
const _unplayedRunStartX = 52;
const _gapColumnX = 50;
const _gapColumnEndX = 51;

/// How tall the ink may stand. The wave has to beat the flat line, while a
/// wave that has settled back into it stays within [_maxSettledInkPx].
const _minWaveInkPx = 4;
const _maxSettledInkPx = 4;

/// Nearly all the way through the passage, and the last column of the
/// canvas.
const _nearlyDoneProgress = 0.99;
const _lastColumnX = 95;

// The player bar's slider: the first read, which only releases the
// fresh-start hold, then a third and two thirds of the 200 s track.
const _freshStartPosMs = 900;
const _oneThirdMs = 60000;
const _twoThirdsMs = 120000;
const _oneThirdFraction = 0.3;
const _twoThirdsFraction = 0.6;
const _barFractionTolerance = 0.01;

// A long fixture: 10 lines of 1.5 s every 2 s, then a 14.5 s passage, then
// 14 more rows from 34 s on.
const _linesBeforePassage = 10;
const _linesAfterPassage = 14;
const _lineSpacingMs = 2000;
const _lineLengthMs = 1500;
const _afterPassageBlockMs = 34000;

/// The playhead on the last line before that passage, and one 6.5 s into it.
const _justAfterLastLineMs = 19800;
const _insideLongPassageMs = 26000;

/// Where the passage may land in the viewport: a lyric row sits at 0.35 of
/// its height, so the passage has to arrive between these two fractions.
const _viewportMinFraction = 0.2;
const _viewportMaxFraction = 0.6;

void main() {
  testWidgets('a long break between lines gets a passing squiggle', (
    tester,
  ) async {
    await _pump(tester, [..._withThird()], positionMs: _intoPassageMs);

    // One stretch wide enough to be sure of: 14 s between the end of
    // "second" and the start of "third". The 1 s ones are breaths.
    expect(_squiggle(tester), isNotNull);
    // 20 s is 7 s into a 14 s passage.
    expect(
      _progress(tester),
      closeTo(_halfwayMs / _passageLengthMs, _exactTolerance),
    );
  });

  testWidgets('the squiggle only fills while its passage is the one playing', (
    tester,
  ) async {
    final lines = _withThird();
    await _pump(tester, lines, positionMs: _intoPassageMs);
    expect(_progress(tester), closeTo(_halfwayProgress, _exactTolerance));

    // Inside the line after the passage, the squiggle waits empty again:
    // the row that is playing is a lyric, not the break.
    await _pump(tester, lines, positionMs: _afterPassageMs);
    expect(_squiggle(tester), isNotNull);
    expect(_progress(tester), 0);
  });

  testWidgets('short gaps between lines get none', (tester) async {
    await _pump(
      tester,
      [
        _line(0, 'first', endMs: _breathFirstEndMs),
        _line(_breathSecondStartMs, 'second', endMs: _breathSecondEndMs),
        _line(_breathThirdStartMs, 'third'),
      ],
      positionMs: _earlyPositionMs,
    );

    // 4 s is a breath and stays blank.
    expect(_squiggle(tester), isNull);
  });

  testWidgets('a passage is measured from where the words stop', (
    tester,
  ) async {
    // "first" starts at 0 but its last word rings to 10 s; "second" comes in
    // at 14 s, so what is left is a 4 s breath rather than a 14 s passage.
    await _pump(
      tester,
      [
        _line(
          0,
          'held',
          words: const [LyricWord(startMs: 0, endMs: 10000, text: 'held')],
        ),
        _line(_nextLineAfterWordsMs, 'second'),
      ],
      positionMs: _earlyPositionMs,
    );

    expect(_squiggle(tester), isNull);
  });

  testWidgets('a line that never says where it stops is left whole', (
    tester,
  ) async {
    // Line-synced files carry start times only. A 30 s stretch between two
    // of them is not evidence that nothing is sung: the first line may well
    // be a long one, so it keeps the page to itself.
    await _pump(
      tester,
      [
        _line(0, 'first'),
        _line(_lineSyncedGapMs, 'second'),
      ],
      positionMs: _earlyPositionMs,
    );

    expect(_squiggle(tester), isNull);
  });

  testWidgets('the intro before the first line fills as it plays', (
    tester,
  ) async {
    await _pump(
      tester,
      [
        _line(_introLengthMs, 'first', endMs: _introLineEndMs),
        _line(_introSecondLineMs, 'second'),
      ],
      positionMs: _halfwayMs,
    );

    // The first stamp is itself the proof that nothing is sung before it.
    expect(_squiggle(tester), isNotNull);
    expect(_progress(tester), closeTo(_halfwayProgress, _exactTolerance));
  });

  testWidgets('a short intro gets nothing', (tester) async {
    await _pump(
      tester,
      [
        _line(_shortIntroMs, 'first', endMs: _shortIntroLineEndMs),
        _line(_shortIntroNextLineMs, 'second'),
      ],
      positionMs: 1000,
    );

    expect(_squiggle(tester), isNull);
  });

  testWidgets('untimed lyrics get no passages at all', (tester) async {
    await _pump(tester, [_line(-1, 'one'), _line(-1, 'two')]);

    expect(_squiggle(tester), isNull);
    expect(find.text('one'), findsOneWidget);
    expect(find.text('two'), findsOneWidget);
  });

  testWidgets('the fill is exact, so it lands when the next line comes in', (
    tester,
  ) async {
    // A 14 s passage from 13 s to 27 s. One millisecond before the next line
    // is due, the squiggle is all but full: there is nothing left to catch
    // up on, which is what an eased indicator could never promise.
    await _pump(tester, _withThird(), positionMs: _justBeforeNextLineMs);

    expect(_progress(tester), closeTo(1, _looseTolerance));
  });

  testWidgets('the squiggle adds no animation of its own', (tester) async {
    await _pump(tester, _withThird(), positionMs: _intoPassageMs);

    // The player is idle, so a page that scheduled frames on its own would
    // never settle. That endless work is what a passage used to put beside
    // the player bar on every frame.
    await tester.pumpAndSettle();
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('the squiggle is shorter than the bar it replaced', (
    tester,
  ) async {
    await _pump(tester, _withThird(), positionMs: _intoPassageMs);

    final squiggle = find.byWidgetPredicate(
      (w) => w is CustomPaint && w.painter is LyricsSquigglePainter,
    );
    // Ten dp: a line of lyrics rather than a control, and shorter than the
    // twelve the progress bar it started as took.
    expect(tester.getSize(squiggle).height, _squiggleHeightPx);
  });

  /// How tall the ink stands in columns [fromX]..[toX) of a passage painted
  /// at [progress]: 0 when nothing was painted there at all.
  Future<int> inkHeight(double progress, int fromX, int toX) async {
    const size = Size(96, 10);
    final painter = LyricsSquigglePainter(
      progress: progress,
      phase: 3,
      accent: const Color(0xFFFFFFFF),
      track: const Color(0xFF808080),
      strokeWidth: 2,
      gapSize: _runGapPx.toDouble(),
    );
    final recorder = ui.PictureRecorder();
    painter.paint(ui.Canvas(recorder), size);
    final image = await recorder.endRecording().toImage(
      _canvasWidthPx,
      _squiggleHeightPx,
    );
    final data = (await image.toByteData()) ?? fail('the squiggle paints');
    var top = 10;
    var bottom = -1;
    for (var x = fromX; x < toX; x++) {
      for (var y = 0; y < _squiggleHeightPx; y++) {
        if (data.getUint8((y * _canvasWidthPx + x) * _bytesPerPixel + 3) == 0) {
          continue;
        }
        if (y < top) top = y;
        if (y > bottom) bottom = y;
      }
    }

    return bottom < 0 ? 0 : bottom - top + 1;
  }

  test('the wave rolls over a flat track and flattens at the end', () async {
    // Halfway: the played run is a wave, the part still to play is a flat
    // line, and the four pixels between them are blank.
    expect(
      await inkHeight(_halfwayProgress, 0, _playedRunEndX),
      greaterThan(_minWaveInkPx),
    );
    expect(
      await inkHeight(_halfwayProgress, _unplayedRunStartX, _canvasWidthPx),
      lessThanOrEqualTo(3),
    );
    // The middle of the gap: the round caps of the two runs eat a pixel each
    // side, so the blank column is the one between them.
    expect(await inkHeight(_halfwayProgress, _gapColumnX, _gapColumnEndX), 0);

    // Nearly done: the wave has settled back into the line, which is what
    // makes the next line's arrival feel like the music drawing breath.
    expect(
      await inkHeight(_nearlyDoneProgress, 0, _lastColumnX),
      lessThanOrEqualTo(_maxSettledInkPx),
    );
  });

  testWidgets('the player bar keeps moving with a passage on screen', (
    tester,
  ) async {
    final engine = _MovingEngine();
    final state = await bootAppState(
      tube: InnerTube(),
      engine: engine,
      lyricFetchers: const {},
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: ChangeNotifierProvider.value(
          value: state,
          child: Scaffold(
            body: Column(
              children: [
                Expanded(
                  child: LyricsList(
                    ctrl: ScrollController(),
                    lyrics: _withThird(),
                    positionMs: 0,
                    state: state,
                  ),
                ),
                const PlayerBar(),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(_squiggle(tester), isNotNull);

    state.player.playTracks([_track]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));

    // The bar's slider runs in milliseconds, so the share of the song is
    // what the test compares.
    double barFraction() {
      final slider = tester.widget<M3ESlider>(
        find.descendant(
          of: find.byType(PlayerBar),
          matching: find.byType(M3ESlider),
        ),
      );

      return slider.max <= 0 ? 0 : slider.value / slider.max;
    }

    // The player's own ticker reads the backend twice a second; the bar has
    // to follow it while the passage paints on the same frames. The first
    // read sits near zero because that is what releases the fresh-start
    // hold a new track is opened under.
    engine.pos = _freshStartPosMs;
    await tester.pump(const Duration(milliseconds: 600));

    engine.pos = _oneThirdMs;
    await tester.pump(const Duration(milliseconds: 600));
    expect(barFraction(), closeTo(_oneThirdFraction, _barFractionTolerance));

    engine.pos = _twoThirdsMs;
    await tester.pump(const Duration(milliseconds: 600));
    expect(barFraction(), closeTo(_twoThirdsFraction, _barFractionTolerance));

    state.player.pause();
    await tester.pump();
  });

  testWidgets('the lines around a passage keep their own rows', (tester) async {
    await _pump(tester, _withThird(), positionMs: _intoPassageMs);

    // Every lyric is still there, one row each, with the passage between
    // two of them rather than replacing one.
    expect(find.text('first'), findsOneWidget);
    expect(find.text('second'), findsOneWidget);
    expect(find.text('third'), findsOneWidget);
  });
  testWidgets('rows that all share one stamp highlight nothing', (
    tester,
  ) async {
    await _pump(
      tester,
      [
        _line(0, 'one'),
        _line(0, 'two'),
        _line(0, 'three'),
      ],
      positionMs: _pastEveryStampMs,
    );

    Color colorOf(String text) =>
        tester
            .widget<AnimatedDefaultTextStyle>(
              find
                  .ancestor(
                    of: find.text(text),
                    matching: find.byType(AnimatedDefaultTextStyle),
                  )
                  .first,
            )
            .style
            .color ??
        fail('the line should be coloured');

    // With one stamp for the lot there is no "being sung": the page must not
    // sit on the last line, which is what a literal reading of those stamps
    // does — every row is at or before the playhead, so the last one wins.
    expect(colorOf('one'), colorOf('three'));
    expect(colorOf('two'), colorOf('three'));
  });
  testWidgets('a passage arrives where a lyric line would', (tester) async {
    // Lines above and below a 14.5 s stretch with nothing in it, so the list
    // can bring the passage to the same place a lyric gets — near the top it
    // would simply run out of content to scroll.
    final lines = [
      for (var i = 0; i < _linesBeforePassage; i++)
        _line(
          i * _lineSpacingMs,
          'line $i',
          endMs: i * _lineSpacingMs + _lineLengthMs,
        ),
      for (var i = 0; i < _linesAfterPassage; i++)
        _line(_afterPassageBlockMs + i * _lineSpacingMs, 'after $i'),
    ];
    final state = await bootAppState(
      tube: InnerTube(),
      lyricFetchers: const {},
    );
    final ctrl = ScrollController();
    addTearDown(ctrl.dispose);
    Widget build(int positionMs) => MaterialApp(
      theme: buildTheme(),
      home: ChangeNotifierProvider.value(
        value: state,
        child: Scaffold(
          body: SizedBox(
            height: 600,
            child: LyricsList(
              ctrl: ctrl,
              lyrics: lines,
              positionMs: positionMs,
              state: state,
            ),
          ),
        ),
      ),
    );

    // On the line before the passage, so its row is on screen and built.
    await tester.pumpWidget(build(_justAfterLastLineMs));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    // The passage starts: the list follows it like it would a lyric.
    await tester.pumpWidget(build(_insideLongPassageMs));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    final squiggle = find.byWidgetPredicate(
      (w) => w is CustomPaint && w.painter is LyricsSquigglePainter,
    );
    expect(squiggle, findsOneWidget);
    final top = tester.getRect(squiggle).top;
    final height = tester.getSize(find.byType(LyricsList)).height;

    // A lyric row is aligned at 0.35 of the viewport. The passage takes the
    // same place; before it had a key the list could not scroll to it and
    // parked it at the top instead.
    expect(top, greaterThan(height * _viewportMinFraction));
    expect(top, lessThan(height * _viewportMaxFraction));
  });
}
