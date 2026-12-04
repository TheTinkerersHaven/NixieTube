// The Lyrics tab's provider chain: the enabled providers are asked in the
// saved priority order and the first one that has the track wins. A miss
// or a failure moves on to the next provider, a reorder takes effect on the
// track already playing, and switching every provider off leaves the tab
// empty instead of borrowing another provider's answer.

import 'package:flutter_test/flutter_test.dart';

import 'package:nixietube/core/innertube/lyrics.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/ui/app_state.dart';

import 'fakes.dart';

const _track = Track(
  videoId: 'v1',
  title: 'One',
  artists: [ArtistRef('Uno')],
  durationSec: 200,
);

/// How long each fixture word lasts, in milliseconds.
const _wordDurationMs = 400;

/// Where the duet's second line ends its word, in milliseconds.
const _secondWordEndMs = 1400;

/// A word-synced answer: the best a provider can send.
List<LyricLine> _lines(String text) => [
  LyricLine(
    timeMs: 0,
    text: text,
    words: [LyricWord(startMs: 0, endMs: _wordDurationMs, text: text)],
  ),
];

/// The top of the chain: word timing *and* the voices told apart.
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
    words: [LyricWord(startMs: 1000, endMs: _secondWordEndMs, text: text)],
    singer: 'v2',
  ),
];

/// A line-synced answer: timed, but not word by word.
List<LyricLine> _timedLines(String text) => [LyricLine(timeMs: 0, text: text)];

/// A line-synced duet: two voices, no word timing.
List<LyricLine> _duetTimedLines(String text) => [
  LyricLine(timeMs: 0, text: text, singer: 'v1'),
  LyricLine(timeMs: 1000, text: '$text again', singer: 'v2'),
];

/// An untimed answer.
List<LyricLine> _plainLines(String text) => [LyricLine(timeMs: -1, text: text)];

/// Pumps until the chain has walked every provider it is going to.
Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  for (var i = 0; i < 60; i++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
}

/// Stops playback inside the test body: its progress timer is still
/// pending when the widget tree goes away, and the pending-timer check
/// runs before `addTearDown`.
Future<void> _stop(WidgetTester tester, AppState state) async {
  state.player.dispose();
  await tester.pump();
}

void main() {
  testWidgets('the first provider with the track wins', (tester) async {
    var unisonCalls = 0;
    var lrclibCalls = 0;
    var ytmCalls = 0;
    final state = await bootAppState(
      tube: FakeTube(),
      lrclibLyrics: (track) async {
        lrclibCalls++;

        return (lines: _lines('lrc line'), album: null);
      },
      ytmLyrics: (track) async {
        ytmCalls++;

        return _lines('ytm line');
      },
      lyricFetchers: {
        LyricsSource.unison: (track) async {
          unisonCalls++;

          return const <LyricLine>[];
        },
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

    // Better Lyrics and Unison missed, LRCLIB had it.
    expect(unisonCalls, 1);
    expect(lrclibCalls, 1);
    expect(state.lyricsProvider, LyricsSource.lrclib);
    expect(state.lyrics.single.text, 'lrc line');
    expect(state.lyricsLoading, isFalse);
    // The first hit is shown, and the walk still asks what is below it:
    // only a word-synced answer that tells two voices apart ends the chain.
    expect(ytmCalls, 1);
    await _stop(tester, state);
  });

  testWidgets('word-by-word wins over a timed line above it', (tester) async {
    var ytmCalls = 0;
    final state = await bootAppState(
      tube: FakeTube(),
      // LRCLIB comes first in the list but only has lines; Better Lyrics
      // sits below it and can be sung.
      lrclibLyrics: (track) async =>
          (lines: _timedLines('timed line'), album: null),
      ytmLyrics: (track) async {
        ytmCalls++;

        return _plainLines('ytm text');
      },
      lyricFetchers: {
        LyricsSource.betterLyrics: (track) async => _lines('sung word'),
      },
    );
    state.setLyricsProviders([
      LyricsSource.lrclib,
      LyricsSource.betterLyrics,
      LyricsSource.ytmusic,
    ]);

    state.player.playTracks([_track]);
    await _settle(tester);

    // The timed answer was shown first and then replaced, which is the
    // point: a word-synced cut beats a line-synced one whatever the order.
    expect(state.lyricsProvider, LyricsSource.betterLyrics);
    expect(state.lyrics.single.text, 'sung word');
    expect(state.lyrics.single.wordTimed, isTrue);
    // Nothing beats words *except* words that name their singers, so the
    // walk asks YT Music too; its plain text cannot displace them.
    expect(ytmCalls, 1);
    expect(state.lyrics.single.text, 'sung word');
    await _stop(tester, state);
  });

  testWidgets('a timed line wins over untimed text, wherever it sits', (
    tester,
  ) async {
    final state = await bootAppState(
      tube: FakeTube(),
      lrclibLyrics: (track) async =>
          (lines: _plainLines('plain text'), album: null),
      ytmLyrics: (track) async => _timedLines('timed line'),
    );
    state.setLyricsProviders([LyricsSource.lrclib, LyricsSource.ytmusic]);

    state.player.playTracks([_track]);
    await _settle(tester);

    expect(state.lyricsProvider, LyricsSource.ytmusic);
    expect(state.lyrics.single.text, 'timed line');
    await _stop(tester, state);
  });

  testWidgets('a word-synced duet ends the walk', (tester) async {
    var betterCalls = 0;
    var lrclibCalls = 0;
    final state = await bootAppState(
      tube: FakeTube(),
      lrclibLyrics: (track) async {
        lrclibCalls++;

        return (lines: _duet('lower words'), album: null);
      },
      lyricFetchers: {
        LyricsSource.betterLyrics: (track) async {
          betterCalls++;

          return _duet('upper words');
        },
      },
    );
    state.setLyricsProviders([LyricsSource.betterLyrics, LyricsSource.lrclib]);

    state.player.playTracks([_track]);
    await _settle(tester);

    expect(state.lyricsProvider, LyricsSource.betterLyrics);
    expect(state.lyrics.first.text, 'upper words');
    expect(betterCalls, 1);
    // Nothing can beat words that name their singers: the list order
    // decides between two answers of the same rank, and the ones below are
    // never asked.
    expect(lrclibCalls, 0);
    await _stop(tester, state);
  });

  testWidgets('a duet beats plain word timing, wherever it sits', (
    tester,
  ) async {
    var lrclibCalls = 0;
    final state = await bootAppState(
      tube: FakeTube(),
      lrclibLyrics: (track) async {
        lrclibCalls++;

        return (lines: _duet('two voices'), album: null);
      },
      lyricFetchers: {
        LyricsSource.betterLyrics: (track) async => _lines('one voice'),
      },
    );
    state.setLyricsProviders([LyricsSource.betterLyrics, LyricsSource.lrclib]);

    state.player.playTracks([_track]);
    await _settle(tester);

    // The single-voice answer was shown first and then replaced: the words
    // are equally timed, so the one that says who sings wins.
    expect(lrclibCalls, 1);
    expect(state.lyricsProvider, LyricsSource.lrclib);
    expect(state.lyrics.first.text, 'two voices');
    expect(state.lyrics.map((l) => l.singer), ['v1', 'v2']);
    await _stop(tester, state);
  });

  testWidgets('voices do not outrank the words themselves', (tester) async {
    final state = await bootAppState(
      tube: FakeTube(),
      lrclibLyrics: (track) async =>
          (lines: _duetTimedLines('two voices, no words'), album: null),
      lyricFetchers: {
        LyricsSource.betterLyrics: (track) async => _lines('one voice'),
      },
    );
    state.setLyricsProviders([LyricsSource.betterLyrics, LyricsSource.lrclib]);

    state.player.playTracks([_track]);
    await _settle(tester);

    // A line-synced duet cannot mark which voice sings when: the word-synced
    // single voice stays.
    expect(state.lyricsProvider, LyricsSource.betterLyrics);
    expect(state.lyrics.single.text, 'one voice');
    await _stop(tester, state);
  });

  testWidgets('an untimed answer loses to a timed one below it', (
    tester,
  ) async {
    final state = await bootAppState(
      tube: FakeTube(),
      lrclibLyrics: (track) async =>
          (lines: _timedLines('timed line'), album: null),
      lyricFetchers: {
        // LyricsPlus' untimed records answer with every row at 0: no timing,
        // whatever the list order says.
        LyricsSource.lyricsPlus: (track) async => _plainLines('untimed text'),
      },
    );
    state.setLyricsProviders([LyricsSource.lyricsPlus, LyricsSource.lrclib]);

    state.player.playTracks([_track]);
    await _settle(tester);

    expect(state.lyricsProvider, LyricsSource.lrclib);
    expect(state.lyrics.single.text, 'timed line');
    await _stop(tester, state);
  });

  testWidgets('a provider that fails is skipped, not fatal', (tester) async {
    final state = await bootAppState(
      tube: FakeTube(),
      lrclibLyrics: (track) async => (lines: _lines('lrc line'), album: null),
      lyricFetchers: {
        LyricsSource.betterLyrics: (track) async => throw StateError('down'),
      },
    );
    state.setLyricsProviders([LyricsSource.betterLyrics, LyricsSource.lrclib]);

    state.player.playTracks([_track]);
    await _settle(tester);

    expect(state.lyricsProvider, LyricsSource.lrclib);
    expect(state.lyrics.single.text, 'lrc line');
    await _stop(tester, state);
  });

  testWidgets('a reorder shows on the track already playing', (tester) async {
    var betterCalls = 0;
    final state = await bootAppState(
      tube: FakeTube(),
      lrclibLyrics: (track) async => (lines: _lines('lrc line'), album: null),
      lyricFetchers: {
        LyricsSource.betterLyrics: (track) async {
          betterCalls++;

          return _lines('better line');
        },
      },
    );
    state.setLyricsProviders([LyricsSource.lrclib, LyricsSource.betterLyrics]);

    state.player.playTracks([_track]);
    await _settle(tester);
    expect(state.lyricsProvider, LyricsSource.lrclib);

    // LRCLIB drops below Better Lyrics: the tab reloads on the spot.
    state.setLyricsProviders([LyricsSource.betterLyrics, LyricsSource.lrclib]);
    await _settle(tester);
    expect(state.lyricsProvider, LyricsSource.betterLyrics);
    expect(state.lyrics.single.text, 'better line');
    expect(betterCalls, greaterThanOrEqualTo(1));
    // The saved priority is what the next track starts from.
    expect(state.config.lyricsProviders, 'betterLyrics,lrclib');
    await _stop(tester, state);
  });

  testWidgets('switching every provider off empties the tab', (tester) async {
    final state = await bootAppState(
      tube: FakeTube(),
      lrclibLyrics: (track) async => (lines: _lines('lrc line'), album: null),
      ytmLyrics: (track) async => _lines('ytm line'),
    );

    state.player.playTracks([_track]);
    await _settle(tester);
    expect(state.lyrics, isNotEmpty);

    state.setLyricsProviders(const []);
    await _settle(tester);
    expect(state.lyricsProviders, isEmpty);
    expect(state.lyrics, isEmpty);
    expect(state.lyricsProvider, isNull);
    expect(state.lyricsLoading, isFalse);
    await _stop(tester, state);
  });

  testWidgets('every provider missing leaves an empty, settled tab', (
    tester,
  ) async {
    final state = await bootAppState(
      tube: FakeTube(),
      lrclibLyrics: (track) async => (lines: const <LyricLine>[], album: null),
      ytmLyrics: (track) async => const <LyricLine>[],
    );

    state.player.playTracks([_track]);
    await _settle(tester);

    expect(state.lyrics, isEmpty);
    expect(state.lyricsProvider, isNull);
    expect(state.lyricsLoading, isFalse);
    await _stop(tester, state);
  });

  testWidgets('a chain result is cached until the priority changes', (
    tester,
  ) async {
    var lrclibCalls = 0;
    final state = await bootAppState(
      tube: FakeTube(),
      lrclibLyrics: (track) async {
        lrclibCalls++;

        return (lines: _lines('lrc line'), album: null);
      },
    );
    state.setLyricsProviders([LyricsSource.lrclib]);

    state.player.playTracks([_track]);
    await _settle(tester);
    expect(lrclibCalls, 1);

    // Same list: nothing to redo.
    state.setLyricsProviders([LyricsSource.lrclib]);
    await _settle(tester);
    expect(lrclibCalls, 1);

    // A different list asks again, because the previous answer was the
    // previous chain's verdict.
    state.setLyricsProviders([LyricsSource.lrclib, LyricsSource.ytmusic]);
    await _settle(tester);
    expect(lrclibCalls, 2);
    await _stop(tester, state);
  });

  test('the saved order round-trips through its keys', () {
    expect(LyricsSource.tryFromKey('lyricsPlus'), LyricsSource.lyricsPlus);
    expect(LyricsSource.tryFromKey('nope'), isNull);
    expect(LyricsSource.fromKey('nope'), LyricsSource.lrclib);
    expect(LyricsSource.values.map((s) => s.label), [
      'Better Lyrics',
      'Unison',
      'LyricsPlus',
      'KuGou',
      'LRCLIB',
      'YouTube Music',
    ]);
  });
}
