// Instrumental passages in the lyrics list: a squiggle that fills where the
// timings leave a long stretch with nothing sung in it — and only where they
// actually say so.

import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:m3e_core/m3e_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'fakes.dart';

import 'package:nixietube/core/innertube/inner_tube.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/ui/theme.dart';
import 'package:nixietube/ui/widgets/lyrics_list.dart';
import 'package:nixietube/ui/widgets/player_bar.dart';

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
  final state = await bootAppState(
    tester,
    tube: InnerTube(),
    lyricFetchers: const {},
  );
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
  int durationMs() => 200000;

  @override
  bool isPlaying() => true;
}

const _track = Track(
  videoId: 'v1',
  title: 'A song',
  artists: [ArtistRef('A')],
  durationSec: 200,
);

void main() {
  testWidgets('a long break between lines gets a passing squiggle', (
    tester,
  ) async {
    await _pump(tester, [..._withThird(thirdAt: 27000)], positionMs: 20000);

    // One stretch wide enough to be sure of: 14 s between the end of
    // "second" and the start of "third". The 1 s ones are breaths.
    expect(_squiggle(tester), isNotNull);
    // 20 s is 7 s into a 14 s passage.
    expect(_progress(tester), closeTo(7000 / 14000, 1e-6));
  });

  testWidgets('the squiggle only fills while its passage is the one playing', (
    tester,
  ) async {
    final lines = _withThird();
    await _pump(tester, lines, positionMs: 20000);
    expect(_progress(tester), closeTo(0.5, 1e-6));

    // Inside the line after the passage, the squiggle waits empty again:
    // the row that is playing is a lyric, not the break.
    await _pump(tester, lines, positionMs: 29000);
    expect(_squiggle(tester), isNotNull);
    expect(_progress(tester), 0);
  });

  testWidgets('short gaps between lines get none', (tester) async {
    await _pump(tester, [
      _line(0, 'first', endMs: 4000),
      _line(8000, 'second', endMs: 12000),
      _line(16000, 'third'),
    ], positionMs: 2000);

    // 4 s is a breath and stays blank.
    expect(_squiggle(tester), isNull);
  });

  testWidgets('a passage is measured from where the words stop', (
    tester,
  ) async {
    // "first" starts at 0 but its last word rings to 10 s; "second" comes in
    // at 14 s, so what is left is a 4 s breath rather than a 14 s passage.
    await _pump(tester, [
      _line(
        0,
        'held',
        words: const [LyricWord(startMs: 0, endMs: 10000, text: 'held')],
      ),
      _line(14000, 'second'),
    ], positionMs: 2000);

    expect(_squiggle(tester), isNull);
  });

  testWidgets('a line that never says where it stops is left whole', (
    tester,
  ) async {
    // Line-synced files carry start times only. A 30 s stretch between two
    // of them is not evidence that nothing is sung: the first line may well
    // be a long one, so it keeps the page to itself.
    await _pump(tester, [
      _line(0, 'first'),
      _line(30000, 'second'),
    ], positionMs: 2000);

    expect(_squiggle(tester), isNull);
  });

  testWidgets('the intro before the first line fills as it plays', (
    tester,
  ) async {
    await _pump(tester, [
      _line(14000, 'first', endMs: 17000),
      _line(20000, 'second'),
    ], positionMs: 7000);

    // The first stamp is itself the proof that nothing is sung before it.
    expect(_squiggle(tester), isNotNull);
    expect(_progress(tester), closeTo(0.5, 1e-6));
  });

  testWidgets('a short intro gets nothing', (tester) async {
    await _pump(tester, [
      _line(4000, 'first', endMs: 8000),
      _line(12000, 'second'),
    ], positionMs: 1000);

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
    await _pump(tester, _withThird(), positionMs: 26999);

    expect(_progress(tester), closeTo(1, 1e-3));
  });

  testWidgets('the squiggle adds no animation of its own', (tester) async {
    await _pump(tester, _withThird(), positionMs: 20000);

    // The player is idle, so a page that scheduled frames on its own would
    // never settle. That endless work is what a passage used to put beside
    // the player bar on every frame.
    await tester.pumpAndSettle();
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('the squiggle is shorter than the bar it replaced', (
    tester,
  ) async {
    await _pump(tester, _withThird(), positionMs: 20000);

    final squiggle = find.byWidgetPredicate(
      (w) => w is CustomPaint && w.painter is LyricsSquigglePainter,
    );
    // Ten dp: a line of lyrics rather than a control, and shorter than the
    // twelve the progress bar it started as took.
    expect(tester.getSize(squiggle).height, 10);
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
      gapSize: 4,
    );
    final recorder = ui.PictureRecorder();
    painter.paint(ui.Canvas(recorder), size);
    final image = await recorder.endRecording().toImage(96, 10);
    final data = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
    var top = 10;
    var bottom = -1;
    for (var x = fromX; x < toX; x++) {
      for (var y = 0; y < 10; y++) {
        if (data.getUint8((y * 96 + x) * 4 + 3) == 0) continue;
        if (y < top) top = y;
        if (y > bottom) bottom = y;
      }
    }
    return bottom < 0 ? 0 : bottom - top + 1;
  }

  test('the wave rolls over a flat track and flattens at the end', () async {
    // Halfway: the played run is a wave, the part still to play is a flat
    // line, and the four pixels between them are blank.
    expect(await inkHeight(0.5, 0, 48), greaterThan(4));
    expect(await inkHeight(0.5, 52, 96), lessThanOrEqualTo(3));
    // The middle of the gap: the round caps of the two runs eat a pixel each
    // side, so the blank column is the one between them.
    expect(await inkHeight(0.5, 50, 51), 0);

    // Nearly done: the wave has settled back into the line, which is what
    // makes the next line's arrival feel like the music drawing breath.
    expect(await inkHeight(0.99, 0, 95), lessThanOrEqualTo(4));
  });

  testWidgets('the player bar keeps moving with a passage on screen', (
    tester,
  ) async {
    final engine = _MovingEngine();
    final state = await bootAppState(
      tester,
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
    engine.pos = 900;
    await tester.pump(const Duration(milliseconds: 600));

    engine.pos = 60000;
    await tester.pump(const Duration(milliseconds: 600));
    expect(barFraction(), closeTo(0.3, 0.01));

    engine.pos = 120000;
    await tester.pump(const Duration(milliseconds: 600));
    expect(barFraction(), closeTo(0.6, 0.01));

    state.player.pause();
    await tester.pump();
  });

  testWidgets('the lines around a passage keep their own rows', (tester) async {
    await _pump(tester, _withThird(), positionMs: 20000);

    // Every lyric is still there, one row each, with the passage between
    // two of them rather than replacing one.
    expect(find.text('first'), findsOneWidget);
    expect(find.text('second'), findsOneWidget);
    expect(find.text('third'), findsOneWidget);
  });
  testWidgets('rows that all share one stamp highlight nothing', (
    tester,
  ) async {
    await _pump(tester, [
      _line(0, 'one'),
      _line(0, 'two'),
      _line(0, 'three'),
    ], positionMs: 5000);

    Color colorOf(String text) => tester
        .widget<AnimatedDefaultTextStyle>(
          find
              .ancestor(
                of: find.text(text),
                matching: find.byType(AnimatedDefaultTextStyle),
              )
              .first,
        )
        .style
        .color!;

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
      for (var i = 0; i < 10; i++)
        _line(i * 2000, 'line $i', endMs: i * 2000 + 1500),
      for (var i = 0; i < 14; i++) _line(34000 + i * 2000, 'after $i'),
    ];
    final state = await bootAppState(
      tester,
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
    await tester.pumpWidget(build(19800));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    // The passage starts: the list follows it like it would a lyric.
    await tester.pumpWidget(build(26000));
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
    expect(top, greaterThan(height * 0.2));
    expect(top, lessThan(height * 0.6));
  });
}
