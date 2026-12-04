// The phone's lyrics flow: Now Playing → Lyrics sheet → providers dialog →
// close it all → keep playing. The page has to keep following the queue.

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/innertube/inner_tube.dart';
import 'package:nixietube/core/innertube/lyrics.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/screens/now_playing_screen.dart';
import 'package:provider/provider.dart';

import 'fakes.dart';

/// Pump turns the provider answers are watched for while the sheet is open.
const _answerTurns = 6;

const _queue = [
  Track(
    videoId: 'v1',
    title: 'One',
    artists: [ArtistRef('Uno')],
    durationSec: 200,
  ),
  Track(
    videoId: 'v2',
    title: 'Two',
    artists: [ArtistRef('Dos')],
    durationSec: 200,
  ),
];

class _QuietTube extends InnerTube {
  @override
  Future<Track> enrichTrack(Track track) async => track;

  @override
  Future<RatingStatus> rating(String videoId) async => RatingStatus.unknown;

  @override
  Future<Map<String, RatingStatus>> ratings(
    List<String> videoIds, {
    int concurrency = 8,
  }) async => {};

  @override
  Future<List<Track>> upNext(String videoId, {String? playlistId}) async => [];
}

Future<AppState> _boot(WidgetTester tester) async {
  tester.view.physicalSize = const Size(400, 880);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  // No service has this song, and they answer slowly — which is the live
  // case: the dialog opens while the report is still being collected, and
  // the answers land while it is on screen.
  Future<List<LyricLine>> slowMiss(Track track) async {
    await Future<void>.delayed(const Duration(milliseconds: 120));

    return const <LyricLine>[];
  }

  final state = await bootAppState(
    tube: _QuietTube(),
    lrclibLyrics: (track) async {
      await Future<void>.delayed(const Duration(milliseconds: 120));

      return (lines: const <LyricLine>[], album: null);
    },
    ytmLyrics: slowMiss,
    lyricFetchers: {
      LyricsSource.betterLyrics: slowMiss,
      LyricsSource.unison: slowMiss,
      LyricsSource.lyricsPlus: slowMiss,
      LyricsSource.kugou: slowMiss,
    },
  );
  state.player.playTracks(_queue);
  await tester.pumpWidget(
    ChangeNotifierProvider.value(
      value: state,
      child: const MaterialApp(home: Scaffold(body: NowPlayingScreen())),
    ),
  );
  state.openNow();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));

  return state;
}

void main() {
  testWidgets('the page keeps up after the lyrics sheet and dialog close', (
    tester,
  ) async {
    final state = await _boot(tester);

    // Lyrics deck → sheet on the Lyrics tab.
    await tester.tap(find.text('Lyrics'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('No lyrics available'), findsOneWidget);

    // The providers dialog, from the sheet's header.
    await tester.tap(find.byTooltip('Lyrics providers'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Lyrics for this song'), findsOneWidget);
    expect(tester.takeException(), isNull);
    // The answers land while the sheet is on screen.
    for (var i = 0; i < _answerTurns; i++) {
      await tester.pump(const Duration(milliseconds: 120));
      expect(tester.takeException(), isNull);
    }

    await tester.tap(find.text('Done'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(tester.takeException(), isNull);

    // Skip: the page must follow, whatever was open before.
    state.player.next();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 800));

    expect(find.text('Two'), findsWidgets);
    expect(tester.takeException(), isNull);
    state.player.dispose();
    await tester.pump();
  });
}
