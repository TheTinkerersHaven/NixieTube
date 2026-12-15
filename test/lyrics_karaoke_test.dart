// The karaoke row: the line being sung lights its words up one by one, and
// it does so on its own clock. The player reports its position twice a
// second, which would land words up to half a second late, so the row ticks
// between reports and re-anchors on each one.

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/ui/widgets/lyrics_list.dart';
import 'package:provider/provider.dart';

import 'fakes.dart';

/// Each fixture word covers this many characters of the line, and the
/// progress clock moves 30 ms per character, so a position is derivable
/// from the text's length.
const _wordChunkChars = 4;
const _msPerCharacter = 30;

/// A position past the end of the last word: every word is sung.
const _pastEndMs = 999999;

/// Alpha the voices that are not singing wait at.
const _restingAlpha = 0.55;

/// Slack allowed for a measured edge: a glyph box carries its font's side
/// bearings, and an idle line is painted shrunk toward its anchor, so an
/// anchored edge lands a few dp inside the column's — but a column placed
/// at the pane's edges instead would be out by the pane's padding.
const _edgeTolerance = 12.0;

/// The duet column's edges in the test surface: the painted column
/// (×1.2 of swell over the 640dp measure) exactly fills the 768dp the pane
/// offers after its padding, so a left line's layout starts at the content
/// edge and a right line's layout ends at the far one — the edges the
/// painted lines anchor to, active or idle.
const _layoutLeft = 16.0;
const _layoutRight = 784.0;

const _track = Track(
  videoId: 'v1',
  title: 'One',
  artists: [ArtistRef('Uno')],
  durationSec: 200,
);

/// One sung line whose words are a quarter of a second apart.
const _sung = LyricLine(
  timeMs: 0,
  endMs: 2000,
  text: 'one two three',
  words: [
    LyricWord(startMs: 0, endMs: 400, text: 'one '),
    LyricWord(startMs: 400, endMs: 900, text: 'two '),
    LyricWord(startMs: 900, endMs: 1400, text: 'three'),
  ],
);

/// Every rendered run whose text is [text]. A karaoke row draws two — the
/// fill and the outline over the words already sung.
List<RichText> _richTexts(WidgetTester tester, String text) => tester
    .widgetList<RichText>(find.byType(RichText))
    .where((w) => w.text.toPlainText() == text)
    .toList();

/// The leaf spans of one rendered run: one per word for a karaoke row, a
/// single one for a plain row (`Text.rich` nests the span it is handed, so
/// the leaves are what a caller can count).
List<TextSpan> _leafSpans(RichText rich) {
  final leaves = <TextSpan>[];
  void walk(InlineSpan span) {
    if (span is! TextSpan) return;
    final children = span.children;
    if (children == null || children.isEmpty) {
      leaves.add(span);

      return;
    }
    for (final child in children) {
      walk(child);
    }
  }

  walk(rich.text);

  return leaves;
}

/// The leaves of the first rendered run whose text is [text].
List<TextSpan> _leaves(WidgetTester tester, String text) =>
    _leafSpans(_richTexts(tester, text).first);

/// The colours of the karaoke row's words, left to right.
List<Color?> _wordColors(WidgetTester tester, String text) => [
  for (final leaf in _leaves(tester, text)) leaf.style?.color,
];

/// An engine that keeps reporting playback, so the karaoke clock keeps
/// ticking: [FakeEngine] reports stopped on the first poll, which would
/// park the highlight at the reported position.
class _PlayingEngine extends FakeEngine {
  @override
  bool isPlaying() => true;
}

/// Lets the metadata lookups a play kicks off finish, so the test ends
/// without their timers pending.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 60; i++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
}

void main() {
  testWidgets('words light up as the clock reaches them', (tester) async {
    final state = await bootAppState(
      tube: FakeTube(),
      engine: _PlayingEngine(),
    );
    state.player.playTracks([_track]);
    await _settle(tester);
    expect(state.player.state.playing, isTrue, reason: 'the ticker only runs');

    final ctrl = ScrollController();
    addTearDown(ctrl.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: state,
        child: MaterialApp(
          home: Scaffold(
            body: LyricsList(
              ctrl: ctrl,
              lyrics: const [_sung],
              positionMs: 0,
              state: state,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final scheme = Theme.of(tester.element(find.byType(LyricsList)))
        .colorScheme;
    final colors = _wordColors(tester, 'one two three');
    expect(colors.length, 3);
    // Nothing past the first word has been sung yet.
    expect(colors[0], scheme.primary);
    expect(colors[1], isNot(scheme.primary));
    expect(colors[2], isNot(scheme.primary));

    // No fresh position report arrives here: the row's own clock is what
    // carries the highlight into the second word.
    // Two passes: the filled words, then the outline that makes the sung
    // ones read heavier. Only the second carries a stroke.
    final layers = _richTexts(tester, 'one two three');
    expect(layers.length, 2, reason: 'fill and outline passes');
    final fill = _leaves(tester, 'one two three');
    final outline = _leafSpans(layers[1]);
    expect(fill.length, 3);
    expect(outline.length, 3);
    expect(fill.first.style?.foreground, isNull);
    expect(outline.first.style?.foreground, isNotNull);
    // The word not sung yet is not painted by the outline pass.
    expect(outline.last.style?.color, const Color(0x00000000));
    // A stroke is paint, not metrics: both passes lay out the same box.
    expect(
      tester.getSize(find.byWidget(layers[0])),
      tester.getSize(find.byWidget(layers[1])),
    );

    await tester.pump(const Duration(milliseconds: 600));
    final later = _wordColors(tester, 'one two three');
    expect(later[0], scheme.primary);
    expect(later[1], scheme.primary);
    expect(later[2], isNot(scheme.primary));

    await tester.pump(const Duration(milliseconds: 600));
    final last = _wordColors(tester, 'one two three');
    expect(last.every((c) => c == scheme.primary), isTrue);

    state.player.dispose();
    await tester.pump();
  });

  testWidgets('a tick inside a word rebuilds nothing', (tester) async {
    // The row paints a pure function of which words are sung, so a position
    // that lands inside the same word changes nothing on screen — and the
    // row must not rebuild, or the paragraph is re-shaped every frame.
    final state = await bootAppState(
      tube: FakeTube(),
      engine: _PlayingEngine(),
    );
    state.player.playTracks([_track]);
    await _settle(tester);

    final ctrl = ScrollController();
    addTearDown(ctrl.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: state,
        child: MaterialApp(
          home: Scaffold(
            body: LyricsList(
              ctrl: ctrl,
              lyrics: const [_sung],
              positionMs: 0,
              state: state,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final before = _richTexts(tester, 'one two three');
    expect(before.length, 2, reason: 'fill and outline passes');

    // 150 ms in: still inside the first word (it ends at 400).
    await tester.pump(const Duration(milliseconds: 150));
    final after = _richTexts(tester, 'one two three');
    expect(identical(before[0], after[0]), isTrue);
    expect(identical(before[1], after[1]), isTrue);

    // Crossing into the next word does rebuild the row.
    await tester.pump(const Duration(milliseconds: 400));
    final crossed = _richTexts(tester, 'one two three');
    expect(identical(after[0], crossed[0]), isFalse);

    state.player.dispose();
    await tester.pump();
  });

  testWidgets('the line changes on the clock, not on the next report', (
    tester,
  ) async {
    // Two lines a second apart. The player keeps reporting the first
    // position: without a clock of its own the list would sit on line one
    // until the next report, half a second after line two started.
    final state = await bootAppState(
      tube: FakeTube(),
      engine: _PlayingEngine(),
    );
    state.player.playTracks([_track]);
    await _settle(tester);

    final ctrl = ScrollController();
    addTearDown(ctrl.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: state,
        child: MaterialApp(
          home: Scaffold(
            body: LyricsList(
              ctrl: ctrl,
              lyrics: const [
                LyricLine(timeMs: 0, text: 'first line'),
                LyricLine(timeMs: 1200, text: 'second line'),
              ],
              positionMs: 0,
              state: state,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    Color? rowColor(String text) => tester
        .widget<AnimatedDefaultTextStyle>(
          find
              .ancestor(
                of: find.text(text),
                matching: find.byType(AnimatedDefaultTextStyle),
              )
              .first,
        )
        .style
        .color;
    final scheme = Theme.of(tester.element(find.byType(LyricsList)))
        .colorScheme;
    expect(rowColor('first line'), scheme.primary);

    // 1.5 s of song, no fresh report.
    await tester.pump(const Duration(milliseconds: 1500));
    expect(rowColor('second line'), scheme.primary);
    expect(rowColor('first line'), isNot(scheme.primary));

    state.player.dispose();
    await _settle(tester);
  });

  testWidgets('filling in never re-wraps a long line', (tester) async {
    // A line long enough to wrap at the list's measure: the sung words are
    // drawn a touch heavier, and were that a font weight the line would
    // need an extra row the moment its words began filling in.
    const text =
        'I keep on runnin through the city with the lights down low and I '
        'never stop to think about the way it was before we met tonight';
    final words = <LyricWord>[];
    for (var i = 0; i < text.length; i += _wordChunkChars) {
      final end = (i + _wordChunkChars).clamp(0, text.length);
      words.add(
        LyricWord(
          startMs: i * 100,
          endMs: end * 100,
          text: text.substring(i, end),
        ),
      );
    }
    final line = LyricLine(timeMs: 0, text: text, words: words);

    final state = await bootAppState(tube: FakeTube());
    final ctrl = ScrollController();
    addTearDown(ctrl.dispose);
    Future<Size> sizeAt(int positionMs) async {
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: state,
          child: MaterialApp(
            home: Scaffold(
              body: LyricsList(
                ctrl: ctrl,
                lyrics: [line],
                positionMs: positionMs,
                state: state,
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      return tester.getSize(find.byWidget(_richTexts(tester, text).first));
    }

    final idle = await sizeAt(0);
    final half = await sizeAt(text.length * _msPerCharacter);
    final sung = await sizeAt(_pastEndMs);
    expect(half.height, idle.height);
    expect(sung.height, idle.height);
    expect(sung.width, idle.width);

    state.player.dispose();
    await _settle(tester);
  });

  testWidgets('a sung line stays centred in its measure', (tester) async {
    // The karaoke row is drawn as two stacked paragraphs, and a Stack left
    // to itself aligns them to the start: the line used to jump left the
    // moment it became the active one.
    final state = await bootAppState(tube: FakeTube());
    final ctrl = ScrollController();
    addTearDown(ctrl.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: state,
        child: MaterialApp(
          home: Scaffold(
            body: LyricsList(
              ctrl: ctrl,
              lyrics: const [_sung],
              positionMs: 0,
              state: state,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final rich = tester.getRect(
      find.byWidget(_richTexts(tester, 'one two three').first),
    );
    final row = tester.getRect(find.byType(LyricsList));
    expect(
      (rich.left + rich.right) / 2,
      moreOrLessEquals(row.center.dx, epsilon: 1),
      reason: 'a centred line keeps equal gaps on both sides',
    );

    state.player.dispose();
    await _settle(tester);
  });

  testWidgets('a duet names each singer once, above their first line', (
    tester,
  ) async {
    final state = await bootAppState(tube: FakeTube());
    final ctrl = ScrollController();
    addTearDown(ctrl.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: state,
        child: MaterialApp(
          home: Scaffold(
            body: LyricsList(
              ctrl: ctrl,
              lyrics: const [
                LyricLine(timeMs: 0, text: 'verse a', singerName: 'Eminem'),
                LyricLine(timeMs: 1000, text: 'verse b', singerName: 'Eminem'),
                LyricLine(
                  timeMs: 2000,
                  text: 'hook a',
                  singerName: 'Juice WRLD',
                ),
                LyricLine(
                  timeMs: 3000,
                  text: 'hook b',
                  singerName: 'Juice WRLD',
                ),
              ],
              positionMs: 0,
              state: state,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    // One label per part, not one per line.
    expect(find.text('Eminem'), findsOneWidget);
    expect(find.text('Juice WRLD'), findsOneWidget);

    state.player.dispose();
    await _settle(tester);
  });

  testWidgets('a duet alternates sides the highlight never moves', (
    tester,
  ) async {
    final state = await bootAppState(tube: FakeTube());
    final ctrl = ScrollController();
    addTearDown(ctrl.dispose);
    const lyrics = [
      LyricLine(timeMs: 0, text: 'verse a', singerName: 'Eminem'),
      LyricLine(timeMs: 1000, text: 'hook a', singerName: 'Juice WRLD'),
      LyricLine(timeMs: 2000, text: 'verse b', singerName: 'Eminem'),
      LyricLine(timeMs: 3000, text: 'hook b', singerName: 'Juice WRLD'),
    ];
    // A position inside the second voice's first line.
    const secondVoiceAtMs = 1500;
    TextAlign? alignOf(String text) => tester
        .widgetList<AnimatedDefaultTextStyle>(
          find.ancestor(
            of: find.text(text).first,
            matching: find.byType(AnimatedDefaultTextStyle),
          ),
        )
        .first
        .textAlign;

    Widget host(int positionMs) => ChangeNotifierProvider.value(
      value: state,
      child: MaterialApp(
        home: Scaffold(
          body: LyricsList(
            ctrl: ctrl,
            lyrics: lyrics,
            positionMs: positionMs,
            state: state,
          ),
        ),
      ),
    );

    // First voice active: it sits left, the other voice right.
    await tester.pumpWidget(host(0));
    await tester.pump();
    expect(alignOf('verse a'), TextAlign.start);
    expect(alignOf('hook a'), TextAlign.end);
    expect(alignOf('verse b'), TextAlign.start);
    // One column for the whole list: anchored layout edges at the content
    // edges the painted column grows from, in both highlight phases.
    final firstVerse = tester.getRect(find.text('verse a'));
    final firstHook = tester.getRect(find.text('hook a'));
    expect(firstVerse.left, closeTo(_layoutLeft, _edgeTolerance));
    expect(firstHook.right, closeTo(_layoutRight, _edgeTolerance));

    // The second voice takes the highlight: nobody changes side.
    await tester.pumpWidget(host(secondVoiceAtMs));
    await tester.pump();
    expect(alignOf('verse a'), TextAlign.start);
    expect(alignOf('hook a'), TextAlign.end);
    expect(alignOf('hook b'), TextAlign.end);
    final secondVerse = tester.getRect(find.text('verse a'));
    final secondHook = tester.getRect(find.text('hook a'));
    expect(secondVerse.left, closeTo(_layoutLeft, _edgeTolerance));
    expect(secondHook.right, closeTo(_layoutRight, _edgeTolerance));

    state.player.dispose();
    await _settle(tester);
  });

  testWidgets('a duet gives the left to the voice that sings the most', (
    tester,
  ) async {
    final state = await bootAppState(tube: FakeTube());
    final ctrl = ScrollController();
    addTearDown(ctrl.dispose);
    // The guest opens the song and takes one more line; the lead sings the
    // rest of it. Sides and hues follow the weight of a part, not whoever
    // happened to sing first: a guest's three lines must not own the left
    // column while the lead sings the whole song on the right.
    const lyrics = [
      LyricLine(timeMs: 0, text: 'guest one', singerName: 'Ash'),
      LyricLine(timeMs: 1000, text: 'lead one', singerName: 'Robin'),
      LyricLine(timeMs: 2000, text: 'lead two', singerName: 'Robin'),
      LyricLine(timeMs: 3000, text: 'lead three', singerName: 'Robin'),
      LyricLine(timeMs: 4000, text: 'guest two', singerName: 'Ash'),
      LyricLine(timeMs: 5000, text: 'lead four', singerName: 'Robin'),
    ];
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: state,
        child: MaterialApp(
          home: Scaffold(
            body: LyricsList(
              ctrl: ctrl,
              lyrics: lyrics,
              positionMs: 0,
              state: state,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    TextAlign? alignOf(String text) => tester
        .widgetList<AnimatedDefaultTextStyle>(
          find.ancestor(
            of: find.text(text).first,
            matching: find.byType(AnimatedDefaultTextStyle),
          ),
        )
        .first
        .textAlign;
    Color? rowColor(String text) => tester
        .widget<AnimatedDefaultTextStyle>(
          find
              .ancestor(
                of: find.text(text),
                matching: find.byType(AnimatedDefaultTextStyle),
              )
              .first,
        )
        .style
        .color;
    final scheme = Theme.of(tester.element(find.byType(LyricsList)))
        .colorScheme;
    // The lead, four lines to the guest's two, holds the left and the lead
    // accent; the guest sings from the right in the second hue.
    expect(alignOf('lead one'), TextAlign.start);
    expect(alignOf('guest one'), TextAlign.end);
    expect(alignOf('guest two'), TextAlign.end);
    expect(
      rowColor('lead three'),
      scheme.primary.withValues(alpha: _restingAlpha),
    );
    expect(
      rowColor('guest two'),
      scheme.secondary.withValues(alpha: _restingAlpha),
    );

    state.player.dispose();
    await _settle(tester);
  });

  testWidgets('a duet alternates sides on a phone too', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    final state = await bootAppState(tube: FakeTube());
    final ctrl = ScrollController();
    addTearDown(ctrl.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: state,
        child: MaterialApp(
          home: Scaffold(
            body: LyricsList(
              ctrl: ctrl,
              lyrics: const [
                LyricLine(timeMs: 0, text: 'verse a', singerName: 'Eminem'),
                LyricLine(
                  timeMs: 1000,
                  text: 'hook a',
                  singerName: 'Juice WRLD',
                ),
              ],
              positionMs: 0,
              state: state,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    TextAlign? alignOf(String text) => tester
        .widgetList<AnimatedDefaultTextStyle>(
          find.ancestor(
            of: find.text(text).first,
            matching: find.byType(AnimatedDefaultTextStyle),
          ),
        )
        .first
        .textAlign;
    expect(alignOf('verse a'), TextAlign.start);
    expect(alignOf('hook a'), TextAlign.end);

    state.player.dispose();
    await _settle(tester);
  });

  testWidgets('each voice is drawn in its own theme colour', (tester) async {
    final state = await bootAppState(tube: FakeTube());
    final ctrl = ScrollController();
    addTearDown(ctrl.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: state,
        child: MaterialApp(
          home: Scaffold(
            body: LyricsList(
              ctrl: ctrl,
              lyrics: const [
                LyricLine(timeMs: 0, text: 'verse a', singerName: 'Eminem'),
                LyricLine(
                  timeMs: 1000,
                  text: 'hook a',
                  singerName: 'Juice WRLD',
                ),
                LyricLine(timeMs: 2000, text: 'verse b', singerName: 'Eminem'),
              ],
              positionMs: 0,
              state: state,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    Color? rowColor(String text) => tester
        .widget<AnimatedDefaultTextStyle>(
          find
              .ancestor(
                of: find.text(text),
                matching: find.byType(AnimatedDefaultTextStyle),
              )
              .first,
        )
        .style
        .color;
    final scheme = Theme.of(tester.element(find.byType(LyricsList)))
        .colorScheme;
    // Each voice keeps its hue whether or not it is singing; the line being
    // sung wears it at full strength and the rest wait at 55%.
    expect(rowColor('verse a'), scheme.primary);
    expect(
      rowColor('verse b'),
      scheme.primary.withValues(alpha: _restingAlpha),
    );
    expect(
      rowColor('hook a'),
      scheme.secondary.withValues(alpha: _restingAlpha),
    );

    // The second voice takes over: its hue is now the full-strength one.
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: state,
        child: MaterialApp(
          home: Scaffold(
            body: LyricsList(
              ctrl: ctrl,
              lyrics: const [
                LyricLine(timeMs: 0, text: 'verse a', singerName: 'Eminem'),
                LyricLine(
                  timeMs: 1000,
                  text: 'hook a',
                  singerName: 'Juice WRLD',
                ),
                LyricLine(timeMs: 2000, text: 'verse b', singerName: 'Eminem'),
              ],
              positionMs: 1000,
              state: state,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(rowColor('hook a'), scheme.secondary);
    expect(
      rowColor('verse a'),
      scheme.primary.withValues(alpha: _restingAlpha),
    );

    state.player.dispose();
    await _settle(tester);
  });

  testWidgets('unnamed voices still get their own hue', (tester) async {
    // Apple's records name their agents only sometimes: the ids alone have
    // to be enough for the view to tell two singers apart.
    final state = await bootAppState(tube: FakeTube());
    final ctrl = ScrollController();
    addTearDown(ctrl.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: state,
        child: MaterialApp(
          home: Scaffold(
            body: LyricsList(
              ctrl: ctrl,
              lyrics: const [
                LyricLine(timeMs: 0, text: 'verse a', singer: 'v1'),
                LyricLine(timeMs: 1000, text: 'hook a', singer: 'v2'),
              ],
              positionMs: 0,
              state: state,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    Color? rowColor(String text) => tester
        .widget<AnimatedDefaultTextStyle>(
          find
              .ancestor(
                of: find.text(text),
                matching: find.byType(AnimatedDefaultTextStyle),
              )
              .first,
        )
        .style
        .color;
    final scheme = Theme.of(tester.element(find.byType(LyricsList)))
        .colorScheme;
    expect(rowColor('verse a'), scheme.primary);
    expect(
      rowColor('hook a'),
      scheme.secondary.withValues(alpha: _restingAlpha),
    );
    // No names, so no labels: the provider never said who they are.
    expect(find.text('v1'), findsNothing);
    expect(find.text('v2'), findsNothing);

    state.player.dispose();
    await _settle(tester);
  });

  testWidgets('a single named voice stays unlabelled', (tester) async {
    final state = await bootAppState(tube: FakeTube());
    final ctrl = ScrollController();
    addTearDown(ctrl.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: state,
        child: MaterialApp(
          home: Scaffold(
            body: LyricsList(
              ctrl: ctrl,
              lyrics: const [
                LyricLine(timeMs: 0, text: 'one', singerName: 'Eminem'),
                LyricLine(timeMs: 1000, text: 'two', singerName: 'Eminem'),
              ],
              positionMs: 0,
              state: state,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    // The artist does not need naming on every line of their own song.
    expect(find.text('Eminem'), findsNothing);

    state.player.dispose();
    await _settle(tester);
  });

  testWidgets('the karaoke row is read once by a screen reader', (
    tester,
  ) async {
    // Disposed in the body, not through addTearDown: the semantics check
    // runs before teardowns do.
    final handle = tester.ensureSemantics();
    final state = await bootAppState(tube: FakeTube());
    final ctrl = ScrollController();
    addTearDown(ctrl.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: state,
        child: MaterialApp(
          home: Scaffold(
            body: LyricsList(
              ctrl: ctrl,
              lyrics: const [_sung],
              positionMs: 0,
              state: state,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    // The outline pass repeats the same words for the eye: without
    // `ExcludeSemantics` the line would be announced twice.
    expect(find.bySemanticsLabel('one two three'), findsOneWidget);

    handle.dispose();
    state.player.dispose();
    await _settle(tester);
  });

  testWidgets('a line that is not being sung stays one plain run', (
    tester,
  ) async {
    final state = await bootAppState(
      tube: FakeTube(),
      engine: _PlayingEngine(),
    );
    state.player.playTracks([_track]);
    await _settle(tester);

    final ctrl = ScrollController();
    addTearDown(ctrl.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: state,
        child: MaterialApp(
          home: Scaffold(
            body: LyricsList(
              ctrl: ctrl,
              lyrics: const [
                LyricLine(timeMs: 0, text: 'not yet'),
                // Word-timed, but not the line being sung yet.
                LyricLine(
                  timeMs: 5000,
                  text: 'one two three',
                  words: [
                    LyricWord(startMs: 5000, endMs: 5400, text: 'one '),
                    LyricWord(startMs: 5400, endMs: 5900, text: 'two '),
                    LyricWord(startMs: 5900, endMs: 6400, text: 'three'),
                  ],
                ),
              ],
              positionMs: 0,
              state: state,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    // The active row is the first one, which carries no word timing.
    expect(find.text('not yet'), findsOneWidget);
    final leaves = _leaves(tester, 'one two three');
    expect(leaves.length, 1, reason: 'an idle line is one plain run');
    expect(leaves.single.text, 'one two three');

    state.player.dispose();
    await _settle(tester);
  });
}
