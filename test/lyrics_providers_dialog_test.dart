// The lyrics sheet: what each provider has for the song on screen, a pick
// that applies to that song only, and a switch that still takes a provider
// out of the chain.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/innertube/lyrics.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/state/app_state_provider.dart';
import 'package:nixietube/ui/widgets/lyrics_providers_dialog.dart';

import 'fakes.dart';

const _track = Track(
  videoId: 'v1',
  title: 'One',
  artists: [ArtistRef('Uno')],
  durationSec: 200,
);

/// How long one demo word lasts: the first line's word runs from 0 to it,
/// and the second line's word ends 400 ms after its 1000 ms stamp.
const _wordDurationMs = 400;
const _secondLineWordEndMs = 1400;

/// How many 20 ms pumps [_settle] gives the app to finish.
const _settlePumps = 40;

/// How far [_scrollTo] scrolls the sheet at a time.
const _scrollStepPx = 80.0;

List<LyricLine> _duet(String text) => [
  LyricLine(
    timeMs: 0,
    text: text,
    words: [LyricWord(startMs: 0, endMs: _wordDurationMs, text: text)],
    singer: 'v1',
  ),
  LyricLine(
    timeMs: 1000,
    text: '$text again',
    words: [LyricWord(startMs: 1000, endMs: _secondLineWordEndMs, text: text)],
    singer: 'v2',
  ),
];

List<LyricLine> _words(String text) => [
  LyricLine(
    timeMs: 0,
    text: text,
    words: [LyricWord(startMs: 0, endMs: _wordDurationMs, text: text)],
  ),
];

List<LyricLine> _timed(String text) => [LyricLine(timeMs: 0, text: text)];

/// Boots a track whose providers each offer something different.
Future<AppState> _boot(WidgetTester tester) async {
  final state = await bootAppState(
    tube: FakeTube(),
    lrclibLyrics: (track) async => (lines: _timed('timed line'), album: null),
    ytmLyrics: (track) async => const <LyricLine>[],
    lyricFetchers: {
      LyricsSource.betterLyrics: (track) async => _duet('duet line'),
      LyricsSource.unison: (track) async => _words('word line'),
      LyricsSource.lyricsPlus: (track) async => const <LyricLine>[],
      LyricsSource.kugou: (track) async => _words('kugou line'),
    },
  );
  state.setLyricsProviders([
    LyricsSource.betterLyrics,
    LyricsSource.unison,
    LyricsSource.lrclib,
    LyricsSource.ytmusic,
  ]);
  state.player.playTracks([_track]);
  await _settle(tester);

  return state;
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  for (var i = 0; i < _settlePumps; i++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
}

Future<void> _open(WidgetTester tester, AppState state) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [appStateProvider.overrideWith(() => state)],
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showLyricsProvidersDialog(context, state: state),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await _settle(tester);
}

/// Brings [label]'s row into the sheet's viewport: the list is lazy, so a
/// row below the fold is not built at all.
Future<void> _scrollTo(WidgetTester tester, String label) async {
  await tester.scrollUntilVisible(
    find.text(label),
    _scrollStepPx,
    scrollable: find.byType(Scrollable).last,
  );
  await _settle(tester);
}

/// Stops playback inside the test body: its progress timer is still pending
/// when the widget tree goes away.
Future<void> _stop(WidgetTester tester, AppState state) async {
  state.player.dispose();
  await tester.pump();
}

void main() {
  testWidgets('the sheet says what every provider has for this song', (
    tester,
  ) async {
    final state = await _boot(tester);
    await _open(tester, state);

    expect(find.text('Lyrics for this song'), findsOneWidget);
    // Both kinds of answer are named, down to how many voices it tells
    // apart — which is what makes the choice possible.
    // The automatic row names the chain's pick, so the top answer is on
    // screen twice: once as the choice, once as its own row.
    expect(find.text('Word by word · 2 voices'), findsNWidgets(2));
    expect(find.text('Word by word'), findsOneWidget);
    expect(find.text('Automatic'), findsOneWidget);
    // The automatic row names the chain's own pick.
    expect(
      find.descendant(
        of: find.widgetWithText(ListTile, 'Automatic'),
        matching: find.text('Word by word · 2 voices'),
      ),
      findsOneWidget,
    );
    await _scrollTo(tester, 'LRCLIB');
    expect(find.text('Timed lines'), findsOneWidget);
    await _scrollTo(tester, 'LyricsPlus');
    expect(find.text('Nothing for this song'), findsOneWidget);
    expect(state.lyricsPinned, isNull);
    await _stop(tester, state);
  });

  testWidgets('picking a provider shows its answer for this song', (
    tester,
  ) async {
    final state = await _boot(tester);
    expect(state.lyricsProvider, LyricsSource.betterLyrics);
    await _open(tester, state);

    await _scrollTo(tester, 'LRCLIB');
    await tester.tap(find.text('LRCLIB'));
    await _settle(tester);

    expect(state.lyricsPinned, LyricsSource.lrclib);
    expect(state.lyricsProvider, LyricsSource.lrclib);
    expect(state.lyrics.single.text, 'timed line');
    await _stop(tester, state);
  });

  testWidgets('automatic puts the chain back on top', (tester) async {
    final state = await _boot(tester);
    await _open(tester, state);
    await tester.tap(find.text('Unison'));
    await _settle(tester);
    expect(state.lyricsProvider, LyricsSource.unison);

    await tester.tap(find.text('Automatic'));
    await _settle(tester);

    expect(state.lyricsPinned, isNull);
    expect(state.lyricsProvider, LyricsSource.betterLyrics);
    expect(state.lyrics.first.text, 'duet line');
    await _stop(tester, state);
  });

  testWidgets('the next song goes back to the automatic choice', (
    tester,
  ) async {
    final state = await _boot(tester);
    await _open(tester, state);
    await tester.tap(find.text('Unison'));
    await _settle(tester);
    expect(state.lyricsPinned, LyricsSource.unison);
    await tester.tap(find.text('Done'));
    await _settle(tester);

    // A new track is a new question: the pick was about the song before it.
    state.player.playTracks([
      const Track(
        videoId: 'v2',
        title: 'Two',
        artists: [ArtistRef('Uno')],
        durationSec: 200,
      ),
    ]);
    await _settle(tester);

    expect(state.lyricsPinned, isNull);
    await _stop(tester, state);
  });

  testWidgets('a switch still takes a provider out of the chain', (
    tester,
  ) async {
    final state = await _boot(tester);
    await _open(tester, state);

    final row = find.widgetWithText(ListTile, 'Unison');
    expect(row, findsOneWidget);
    await tester.tap(find.descendant(of: row, matching: find.byType(Switch)));
    await _settle(tester);

    expect(state.config.lyricsProviders, isNot(contains('unison')));
    expect(
      find.descendant(of: row, matching: find.text('Switched off')),
      findsOneWidget,
    );
    await _stop(tester, state);
  });
}
