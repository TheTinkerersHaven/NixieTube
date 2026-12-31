// Regression test for the lyric highlight animation: moving the
// active line must update rows in place so the swell plays. Keying
// only the active row remounts two rows per line change and the
// animation never runs — caught here via element identity.

import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/artwork/artwork_store.dart';
import 'package:nixietube/core/innertube/inner_tube.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/core/player/loudness.dart' show OutputGain;
import 'package:nixietube/core/player/player_controller.dart';
import 'package:nixietube/core/player/player_engine.dart';
import 'package:nixietube/sys/sys_config.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/state/app_state_provider.dart';
import 'package:nixietube/ui/theme.dart';
import 'package:nixietube/ui/widgets/lyrics_list.dart';

import 'fakes.dart';

/// Positions the highlight is driven to: inside the first line, and a
/// second into the second.
const _firstLineMs = 5000;
const _secondLineMs = 61000;

/// The follow-scroll fixture: [_fixtureLines] lines, one a minute.
const _fixtureLines = 30;
const _msPerLine = 60000;

/// The line the tab test advances to, and the one it reaches after
/// switching to the lyrics tab.
const _deepLine = 20;
const _deeperLine = 25;

/// Pumps after an advance, so the follow-scroll can settle.
const _settlePumps = 5;

/// Pumps the row style animation gets to settle a line change.
const Duration _swellSettle = Duration(milliseconds: 400);

/// The position where the duet fixture's two spans overlap, and the one
/// after the answer has ended.
const int _overlapMs = 3000;
const int _afterAnswerMs = 9000;

/// A position where the duet fixture's first voice sings alone.
const int _firstVoiceMs = 1000;

/// Slack on a settled scale: the swell spring is nearly, not exactly, at
/// rest after [_swellSettle].
const double _scaleTolerance = 0.01;

/// The colour the row showing [text] is painted in: the sung accent on a
/// line that is being sung, the muted ink on one that is not.
Color? _rowColor(WidgetTester tester, String text) => tester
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

/// What the arrival fade is still under on its first frame.
const double _fadeInStartOpacity = 0.2;

/// Slack allowed on a row's height while the highlight animates.
const double _rowHeightTolerancePx = 0.5;

/// Vertical drag distance used to detach the lyrics list from auto-follow.
const double _manualScrollDragPx = 300.0;

/// Line index used when testing detached scrolling and follow recovery.
const int _midSongLine = 15;
const int _laterLine = 22;

/// Tolerance for scroll-offset assertions after follow/refinement settles.
const double _scrollSlackPx = 2.0;

class _IdleEngine implements PlayerEngine {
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
  Future<void> setOutputGain(OutputGain gain) async {}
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

  @override
  void removeListener(PlayerEngineListener listener) {}
}

/// Pumps [child] under the scope the lyrics list reads the app state from.
Widget _scopedLyrics(AppState state, Widget child) => ProviderScope(
  overrides: [appStateProvider.overrideWith(() => state)],
  child: child,
);

void main() {
  testWidgets('active line changes update rows in place', (tester) async {
    final dir = Directory.systemTemp.createTempSync('nt-lyrics-test');
    addTearDown(() => dir.deleteSync(recursive: true));
    final tube = InnerTube();
    addTearDown(tube.close);
    final player = PlayerController(
      engine: _IdleEngine(),
      tube: tube,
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
    const lines = [
      LyricLine(timeMs: 0, text: 'first line'),
      LyricLine(timeMs: 60000, text: 'second line'),
      LyricLine(timeMs: 120000, text: 'third line'),
    ];
    final ctrl = ScrollController();
    addTearDown(ctrl.dispose);
    Widget buildAt(int positionMs) => _scopedLyrics(
      state,
      MaterialApp(
        home: Scaffold(
          body: LyricsList(
            ctrl: ctrl,
            lyrics: lines,
            positionMs: positionMs,
            state: state,
          ),
        ),
      ),
    );

    await tester.pumpWidget(buildAt(0));
    final second = tester.element(find.text('second line'));

    // Advance past line two: its row must update in place (same
    // Element), not remount, or the swell animation never plays.
    await tester.pumpWidget(buildAt(_secondLineMs));
    final secondAfter = tester.element(find.text('second line'));
    expect(identical(second, secondAfter), isTrue);

    // The highlight itself moved to the second line (nearest
    // AnimatedDefaultTextStyle ancestor carries the row style).
    AnimatedDefaultTextStyle styleOf(String text) => tester.widget(
      find
          .ancestor(
            of: find.text(text),
            matching: find.byType(AnimatedDefaultTextStyle),
          )
          .first,
    );
    expect(
      styleOf('second line').style.color,
      isNot(styleOf('third line').style.color),
    );
    // Settle the follow-scroll animation before teardown.
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('nothing highlights before the first line is sung', (
    tester,
  ) async {
    final dir = Directory.systemTemp.createTempSync('nt-lyrics-test');
    addTearDown(() => dir.deleteSync(recursive: true));
    final tube = InnerTube();
    addTearDown(tube.close);
    final player = PlayerController(
      engine: _IdleEngine(),
      tube: tube,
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
    const lines = [
      LyricLine(timeMs: 5000, text: 'first line'),
      LyricLine(timeMs: 60000, text: 'second line'),
    ];
    final ctrl = ScrollController();
    addTearDown(ctrl.dispose);
    Widget buildAt(int positionMs) => _scopedLyrics(
      state,
      MaterialApp(
        home: Scaffold(
          body: LyricsList(
            ctrl: ctrl,
            lyrics: lines,
            positionMs: positionMs,
            state: state,
          ),
        ),
      ),
    );
    AnimatedDefaultTextStyle styleOf(String text) => tester.widget(
      find
          .ancestor(
            of: find.text(text),
            matching: find.byType(AnimatedDefaultTextStyle),
          )
          .first,
    );

    // Intro: both rows share the inactive style.
    await tester.pumpWidget(buildAt(0));
    expect(
      styleOf('first line').style.fontSize,
      styleOf('second line').style.fontSize,
    );
    expect(
      styleOf('first line').style.color,
      styleOf('second line').style.color,
    );

    // First line's turn: only it highlights. The metrics stay put —
    // only the colour and the scale move — so the two rows keep one
    // size and the sung line cannot re-wrap.
    await tester.pumpWidget(buildAt(_firstLineMs));
    expect(
      styleOf('first line').style.color,
      isNot(styleOf('second line').style.color),
    );
    expect(
      styleOf('first line').style.fontSize,
      styleOf('second line').style.fontSize,
    );
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('off-tab advances never page back to lyrics', (tester) async {
    final dir = Directory.systemTemp.createTempSync('nt-lyrics-tab');
    addTearDown(() => dir.deleteSync(recursive: true));
    final tube = InnerTube();
    addTearDown(tube.close);
    final player = PlayerController(
      engine: _IdleEngine(),
      tube: tube,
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
    // Tall enough to scroll: the follow-scroll has somewhere to go.
    final lines = [
      for (var i = 0; i < _fixtureLines; i++)
        LyricLine(timeMs: i * _msPerLine, text: 'line $i'),
    ];
    final ctrl = ScrollController();
    addTearDown(ctrl.dispose);
    late TabController tabs;
    Widget buildAt(int positionMs) => _scopedLyrics(
      state,
      MaterialApp(
        home: DefaultTabController(
          length: 3,
          child: Builder(
            builder: (context) {
              tabs = DefaultTabController.of(context);

              return Scaffold(
                body: LyricsList(
                  ctrl: ctrl,
                  lyrics: lines,
                  positionMs: positionMs,
                  state: state,
                  visibleTabIndex: 1,
                ),
              );
            },
          ),
        ),
      ),
    );

    await tester.pumpWidget(buildAt(0));
    expect(tabs.index, 0);
    // Advance deep into the list: rows highlight, but the tab strip
    // must not page back to the lyrics tab.
    await tester.pumpWidget(buildAt(_deepLine * _msPerLine));
    for (var i = 0; i < _settlePumps; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(tabs.index, 0);
    // Same advance while ON the lyrics tab still follows.
    tabs.animateTo(1);
    await tester.pumpAndSettle();
    expect(tabs.index, 1);
    await tester.pumpWidget(buildAt(_deeperLine * _msPerLine));
    for (var i = 0; i < _settlePumps; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(ctrl.offset, greaterThan(0));
  });

  testWidgets('opening the lyrics centres the line being sung', (tester) async {
    final dir = Directory.systemTemp.createTempSync('nt-lyrics-tabs');
    addTearDown(() => dir.deleteSync(recursive: true));
    final tube = InnerTube();
    addTearDown(tube.close);
    final player = PlayerController(
      engine: _IdleEngine(),
      tube: tube,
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
    final lines = [
      for (var i = 0; i < _fixtureLines; i++)
        LyricLine(timeMs: i * _msPerLine, text: 'line $i'),
    ];
    final ctrl = ScrollController();
    addTearDown(ctrl.dispose);
    late TabController tabs;
    await tester.pumpWidget(
      _scopedLyrics(
        state,
        MaterialApp(
          home: DefaultTabController(
            length: 3,
            initialIndex: 1,
            child: Builder(
              builder: (context) {
                tabs = DefaultTabController.of(context);

                return Scaffold(
                  body: TabBarView(
                    children: [
                      const SizedBox.shrink(),
                      LyricsList(
                        ctrl: ctrl,
                        lyrics: lines,
                        // Midway through the song: the line being sung is
                        // nowhere near the top of the list.
                        positionMs: 15 * 60000,
                        state: state,
                        visibleTabIndex: 1,
                      ),
                      const SizedBox.shrink(),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    // The list opens on the line being sung, not at the top of the song.
    final opened = ctrl.offset;

    // Scroll somewhere else by hand…
    ctrl.jumpTo(0);
    await tester.pump();

    // …and coming back to the tab puts the active line on screen again
    // rather than leaving the list where it was left.
    tabs.animateTo(0);
    await tester.pumpAndSettle();
    tabs.animateTo(1);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 400));

    expect(ctrl.offset, greaterThan(0));
    expect(ctrl.offset, closeTo(opened, 1));
  });

  testWidgets('the lyrics arrive instead of appearing', (tester) async {
    final dir = Directory.systemTemp.createTempSync('nt-lyrics-arrival');
    addTearDown(() => dir.deleteSync(recursive: true));
    final tube = InnerTube();
    addTearDown(tube.close);
    final player = PlayerController(
      engine: _IdleEngine(),
      tube: tube,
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
    const first = [
      LyricLine(timeMs: 0, text: 'first line'),
      LyricLine(timeMs: 60000, text: 'second line'),
    ];
    const second = [LyricLine(timeMs: 0, text: 'another song')];
    final ctrl = ScrollController();
    addTearDown(ctrl.dispose);
    Widget build(List<LyricLine> lyrics) => _scopedLyrics(
      state,
      MaterialApp(
        home: Scaffold(
          body: LyricsList(
            ctrl: ctrl,
            lyrics: lyrics,
            positionMs: 0,
            state: state,
          ),
        ),
      ),
    );
    double arrival() => tester
        .widget<Opacity>(find.byKey(const ValueKey('lyrics-arrival')))
        .opacity;

    await tester.pumpWidget(build(first));
    // The page fades and rises in rather than cutting in: at the first
    // frame it is still invisible, and it is still on its way in a moment
    // later.
    expect(arrival(), lessThan(_fadeInStartOpacity));
    await tester.pump(const Duration(milliseconds: 170));
    expect(arrival(), inExclusiveRange(_fadeInStartOpacity, 1.0));
    await tester.pump(const Duration(milliseconds: 300));
    expect(arrival(), 1.0);

    // Another song's words are an arrival too, not a silent swap.
    await tester.pumpWidget(build(second));
    expect(arrival(), lessThan(_fadeInStartOpacity));
    await tester.pump(const Duration(milliseconds: 400));
    expect(arrival(), 1.0);
    // Settle the follow-scroll before teardown.
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('motion off puts the lyrics straight there', (tester) async {
    final dir = Directory.systemTemp.createTempSync('nt-lyrics-arrival-off');
    addTearDown(() => dir.deleteSync(recursive: true));
    final tube = InnerTube();
    addTearDown(tube.close);
    final player = PlayerController(
      engine: _IdleEngine(),
      tube: tube,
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
    state.config.reducedMotion = true;
    final ctrl = ScrollController();
    addTearDown(ctrl.dispose);
    await tester.pumpWidget(
      _scopedLyrics(
        state,
        MaterialApp(
          home: Scaffold(
            body: LyricsList(
              ctrl: ctrl,
              lyrics: const [LyricLine(timeMs: 0, text: 'first line')],
              positionMs: 0,
              state: state,
            ),
          ),
        ),
      ),
    );

    // Reduced motion asks for a cut, not a fade.
    expect(
      tester
          .widget<Opacity>(find.byKey(const ValueKey('lyrics-arrival')))
          .opacity,
      1.0,
    );
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('a row keeps its height when it becomes the active line', (
    tester,
  ) async {
    final dir = Directory.systemTemp.createTempSync('nt-lyrics-size');
    addTearDown(() => dir.deleteSync(recursive: true));
    final tube = InnerTube();
    addTearDown(tube.close);
    final player = PlayerController(
      engine: _IdleEngine(),
      tube: tube,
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
    // Long enough to wrap once it is laid out in the active style: the
    // interesting case is a line that needs a second row only when sung.
    const long =
        'and the words that were one line in the quiet part of the song '
        'now need somewhere else to go';
    const lines = [
      LyricLine(timeMs: 0, text: 'first line'),
      LyricLine(timeMs: 60000, text: long),
    ];
    final ctrl = ScrollController();
    addTearDown(ctrl.dispose);
    Widget buildAt(int positionMs) => _scopedLyrics(
      state,
      MaterialApp(
        home: Scaffold(
          body: LyricsList(
            ctrl: ctrl,
            lyrics: lines,
            positionMs: positionMs,
            state: state,
          ),
        ),
      ),
    );

    double rowHeight(String text) => tester
        .getSize(
          find
              .ancestor(of: find.text(text), matching: find.byType(InkWell))
              .first,
        )
        .height;

    // The line's own layout: where its words break and how tall the
    // paragraph is. This is the form that must not change.
    Size textSize(String text) => tester.getSize(find.text(text));

    // Line one is sung, the long line is not.
    await tester.pumpWidget(buildAt(0));
    final idleRow = rowHeight(long);
    final idleText = textSize(long);

    // The long line becomes the active one. Let the style animation
    // finish: the highlight is colour and scale, so neither the row nor
    // the paragraph may have taken a different shape — an extra wrapped
    // row here would shove every line below it down on each change.
    await tester.pumpWidget(buildAt(_secondLineMs));
    await tester.pump(const Duration(milliseconds: 400));
    expect(rowHeight(long), closeTo(idleRow, _rowHeightTolerancePx));
    expect(textSize(long), idleText);

    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('overlapping voices are sung together', (tester) async {
    final state = await bootAppState(
      tube: InnerTube(),
      lyricFetchers: const {},
    );
    const lines = [
      LyricLine(timeMs: 0, text: 'lead', endMs: 10000),
      LyricLine(timeMs: 2000, text: 'answer', endMs: 8000),
      LyricLine(timeMs: 12000, text: 'after', endMs: 14000),
    ];
    final ctrl = ScrollController();
    addTearDown(ctrl.dispose);
    Widget buildAt(int positionMs) => _scopedLyrics(
      state,
      MaterialApp(
        theme: buildTheme(),
        home: Scaffold(
          body: LyricsList(
            ctrl: ctrl,
            lyrics: lines,
            positionMs: positionMs,
            state: state,
          ),
        ),
      ),
    );
    Color? colorOf(String text) => _rowColor(tester, text);

    // Both spans cover 3 s: the lead and the answer are sung at once, and
    // the line that has not started yet is muted.
    await tester.pumpWidget(buildAt(_overlapMs));
    expect(colorOf('lead'), isNot(colorOf('after')));
    expect(colorOf('answer'), isNot(colorOf('after')));

    // The answer ends at 8 s: only the lead is left holding the line.
    await tester.pumpWidget(buildAt(_afterAnswerMs));
    await tester.pump(_swellSettle);
    expect(colorOf('answer'), colorOf('after'));
    expect(colorOf('lead'), isNot(colorOf('after')));

    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('overlapping lines swell together', (
    tester,
  ) async {
    final state = await bootAppState(
      tube: InnerTube(),
      lyricFetchers: const {},
    );
    const lines = [
      LyricLine(timeMs: 0, text: 'lead', endMs: 10000),
      LyricLine(timeMs: 2000, text: 'answer', endMs: 8000),
      LyricLine(timeMs: 12000, text: 'after', endMs: 14000),
    ];
    final ctrl = ScrollController();
    addTearDown(ctrl.dispose);
    Widget buildAt(int positionMs) => _scopedLyrics(
      state,
      MaterialApp(
        theme: buildTheme(),
        home: Scaffold(
          body: LyricsList(
            ctrl: ctrl,
            lyrics: lines,
            positionMs: positionMs,
            state: state,
          ),
        ),
      ),
    );

    // The row's own scale: the swell is the Transform nearest the text.
    double scaleOf(String text) => tester
        .widget<Transform>(
          find
              .ancestor(of: find.text(text), matching: find.byType(Transform))
              .first,
        )
        .transform
        .getMaxScaleOnAxis();

    // The first voice alone swells past an idle line.
    await tester.pumpWidget(buildAt(_firstVoiceMs));
    await tester.pump(_swellSettle);
    expect(scaleOf('lead'), greaterThan(scaleOf('after')));

    // The answer joins: both are singing, and both swell together.
    await tester.pumpWidget(buildAt(_overlapMs));
    await tester.pump(_swellSettle);
    expect(scaleOf('lead'), greaterThan(scaleOf('after')));
    expect(scaleOf('answer'), greaterThan(scaleOf('after')));
    expect(scaleOf('answer'), closeTo(scaleOf('lead'), _scaleTolerance));

    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('more overlaps than voices keep the newest three', (
    tester,
  ) async {
    final state = await bootAppState(
      tube: InnerTube(),
      lyricFetchers: const {},
    );
    // Five ends that all run to the same minute: a provider whose ends are
    // too generous, not five singers.
    const lines = [
      LyricLine(timeMs: 0, text: 'one', endMs: 60000),
      LyricLine(timeMs: 1000, text: 'two', endMs: 60000),
      LyricLine(timeMs: 2000, text: 'three', endMs: 60000),
      LyricLine(timeMs: 3000, text: 'four', endMs: 60000),
      LyricLine(timeMs: 4000, text: 'five', endMs: 60000),
    ];
    final ctrl = ScrollController();
    addTearDown(ctrl.dispose);
    await tester.pumpWidget(
      _scopedLyrics(
        state,
        MaterialApp(
          theme: buildTheme(),
          home: Scaffold(
            body: LyricsList(
              ctrl: ctrl,
              lyrics: lines,
              positionMs: 5000,
              state: state,
            ),
          ),
        ),
      ),
    );
    Color? colorOf(String text) => _rowColor(tester, text);

    final idle = colorOf('one');
    expect(colorOf('two'), idle);
    expect(colorOf('three'), isNot(idle));
    expect(colorOf('four'), isNot(idle));
    expect(colorOf('five'), isNot(idle));

    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets(
    'manual scroll detaches auto-follow, shows Follow button, and tapping it re-syncs',
    (tester) async {
      final state = await bootAppState(
        tube: InnerTube(),
        lyricFetchers: const {},
      );
      final lines = [
        for (var i = 0; i < _fixtureLines; i++)
          LyricLine(timeMs: i * _msPerLine, text: 'line $i'),
      ];
      final ctrl = ScrollController();
      addTearDown(ctrl.dispose);
      Widget buildAt(int positionMs) => _scopedLyrics(
        state,
        MaterialApp(
          theme: buildTheme(),
          home: Scaffold(
            body: LyricsList(
              ctrl: ctrl,
              lyrics: lines,
              positionMs: positionMs,
              state: state,
            ),
          ),
        ),
      );

      final followButton = find.byKey(const ValueKey('lyrics-follow-button'));

      // Opens centred on the active mid-song line with no Follow button.
      await tester.pumpWidget(buildAt(_midSongLine * _msPerLine));
      await tester.pumpAndSettle();
      expect(followButton, findsNothing);
      final activeOffset = ctrl.offset;
      expect(activeOffset, greaterThan(0));

      // User scrolls upward manually: detaches and shows the Follow button.
      await tester.drag(
        find.byType(ListView),
        const Offset(0, _manualScrollDragPx),
      );
      await tester.pumpAndSettle();
      final detachedOffset = ctrl.offset;
      expect(detachedOffset, lessThan(activeOffset));
      expect(followButton, findsOneWidget);

      // Song advances to a later line: must NOT pull the user back.
      await tester.pumpWidget(buildAt(_laterLine * _msPerLine));
      await tester.pumpAndSettle();
      expect(ctrl.offset, closeTo(detachedOffset, _scrollSlackPx));
      expect(followButton, findsOneWidget);

      // Tapping Follow scrolls smoothly back to the active line and hides the
      // button.
      await tester.tap(followButton);
      await tester.pumpAndSettle();
      expect(followButton, findsNothing);
      expect(ctrl.offset, greaterThan(activeOffset));
    },
  );

  testWidgets(
    'leaving and returning to lyrics tab re-attaches to active line',
    (
      tester,
    ) async {
      final state = await bootAppState(
        tube: InnerTube(),
        lyricFetchers: const {},
      );
      final lines = [
        for (var i = 0; i < _fixtureLines; i++)
          LyricLine(timeMs: i * _msPerLine, text: 'line $i'),
      ];
      final ctrl = ScrollController();
      addTearDown(ctrl.dispose);
      late TabController tabs;
      await tester.pumpWidget(
        _scopedLyrics(
          state,
          MaterialApp(
            theme: buildTheme(),
            home: DefaultTabController(
              length: 3,
              initialIndex: 1,
              child: Builder(
                builder: (context) {
                  tabs = DefaultTabController.of(context);

                  return Scaffold(
                    body: TabBarView(
                      children: [
                        const SizedBox.shrink(),
                        LyricsList(
                          ctrl: ctrl,
                          lyrics: lines,
                          positionMs: _midSongLine * _msPerLine,
                          state: state,
                          visibleTabIndex: 1,
                        ),
                        const SizedBox.shrink(),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final openedOffset = ctrl.offset;
      final followButton = find.byKey(const ValueKey('lyrics-follow-button'));
      expect(followButton, findsNothing);

      // Drag away so the list enters free-scroll mode.
      await tester.drag(
        find.byType(ListView),
        const Offset(0, _manualScrollDragPx),
      );
      await tester.pumpAndSettle();
      expect(followButton, findsOneWidget);
      expect(ctrl.offset, lessThan(openedOffset));

      // Switch to another tab and come back: snaps straight back to the active
      // line and hides the Follow button.
      tabs.animateTo(0);
      await tester.pumpAndSettle();
      tabs.animateTo(1);
      await tester.pumpAndSettle();

      expect(followButton, findsNothing);
      expect(ctrl.offset, closeTo(openedOffset, _scrollSlackPx));
    },
  );

  testWidgets('untimed lyrics never show the Follow button when scrolled', (
    tester,
  ) async {
    final state = await bootAppState(
      tube: InnerTube(),
      lyricFetchers: const {},
    );
    final lines = [
      for (var i = 0; i < _fixtureLines; i++)
        LyricLine(timeMs: -1, text: 'plain line $i'),
    ];
    final ctrl = ScrollController();
    addTearDown(ctrl.dispose);
    await tester.pumpWidget(
      _scopedLyrics(
        state,
        MaterialApp(
          theme: buildTheme(),
          home: Scaffold(
            body: LyricsList(
              ctrl: ctrl,
              lyrics: lines,
              positionMs: _midSongLine * _msPerLine,
              state: state,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.drag(
      find.byType(ListView),
      const Offset(0, -_manualScrollDragPx),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('lyrics-follow-button')), findsNothing);
  });
}
