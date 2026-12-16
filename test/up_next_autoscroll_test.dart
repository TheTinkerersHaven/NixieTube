// The Up next list lands on the playing row when it opens: a queue runs to
// thousands of rows, and a reader opening the pane wants where they are, not
// the top of a list they started ages ago. It happens once, on opening, so a
// skip does not yank the list out from under someone reading it.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/artwork/artwork_store.dart';
import 'package:nixietube/core/innertube/inner_tube.dart';
import 'package:nixietube/core/innertube/stream_resolver.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/core/player/player_controller.dart';
import 'package:nixietube/core/player/player_state.dart';
import 'package:nixietube/sys/sys_config.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/screens/now_playing_desktop.dart';
import 'package:nixietube/ui/screens/now_playing_screen.dart';
import 'package:provider/provider.dart';

import 'fakes.dart';

/// Where the queue opens: far enough down that the top of the list is well
/// out of the viewport, and the queue long enough to have room below it.
const _playingIndex = 20;
const _queueLength = 40;

/// Slack on the landed row's edge: whole-pixel layout rounding.
const _edgeTolerancePx = 1.5;

/// Length the fixture tracks claim, so rows carry a duration like real ones.
const _trackDurationSec = 200;

/// Frames a bounded wait may pump before giving up.
const _settlePumps = 20;

/// InnerTube stub: no network, no retry timers outliving the test.
class _QuietTube extends InnerTube {
  @override
  Future<Track> enrichTrack(Track track) async => track;

  @override
  Future<List<Track>> enrichTracks(
    List<Track> tracks, {
    int concurrency = 8,
  }) async => tracks;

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

List<Track> _queue() => [
  for (var i = 0; i < _queueLength; i++)
    Track(
      videoId: 'v$i',
      title: 'Song $i',
      artists: const [ArtistRef('Artist')],
      durationSec: _trackDurationSec,
    ),
];

/// A state playing [_queue] from [_playingIndex], in a window of [size].
Future<AppState> _bootState(
  WidgetTester tester, {
  Size size = const Size(400, 800),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  final dir = Directory.systemTemp.createTempSync('nt-upnext-land');
  addTearDown(() => dir.deleteSync(recursive: true));
  final tube = _QuietTube();
  addTearDown(tube.close);
  final player = PlayerController(
    engine: FakeEngine(),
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
  player.playTracks(_queue(), _playingIndex);

  return state;
}

Widget _host(AppState state, Widget body) => ChangeNotifierProvider.value(
  value: state,
  child: MaterialApp(home: Scaffold(body: body)),
);

/// The queue list's scroll position.
ScrollPosition _listPosition(WidgetTester tester) {
  final scrollable = find
      .descendant(
        of: find.byType(ReorderableListView),
        matching: find.byType(Scrollable),
      )
      .first;

  return tester.state<ScrollableState>(scrollable).position;
}

/// Asserts the playing row sits at the top of the list's viewport.
Future<void> _expectOnTop(WidgetTester tester) async {
  // Bounded pumps until the Up next pane is up: the stage appears once the
  // player's opening transition has run, and its list lands a frame later.
  for (
    var i = 0;
    i < _settlePumps && find.byType(ReorderableListView).evaluate().isEmpty;
    i++
  ) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(
    find.byType(ReorderableListView),
    findsWidgets,
    reason: 'Up next pane',
  );
  final scrollable = find
      .descendant(
        of: find.byType(ReorderableListView),
        matching: find.byType(Scrollable),
      )
      .first;
  // Bounded pumps: the landing follows the list's own metrics, and the list
  // lays out at the offset it jumped to on the frame after that. The row is
  // looked for by its own key, not by the title text: the player dock shows
  // the same title, and it exists before the queue row does.
  const rowKey = ValueKey('v$_playingIndex#0');
  for (
    var i = 0;
    i < _settlePumps && find.byKey(rowKey).evaluate().isEmpty;
    i++
  ) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  final viewport = tester.getRect(scrollable);
  final rows = find
      .byType(Dismissible)
      .evaluate()
      .map((e) => (e.widget as Dismissible).key)
      .toList();
  final playingRows = find.ancestor(
    of: find.text('Song $_playingIndex'),
    matching: find.byType(Dismissible),
  );
  expect(
    playingRows,
    findsWidgets,
    reason:
        'pixels=${_listPosition(tester).pixels} '
        'max=${_listPosition(tester).maxScrollExtent} '
        'viewport=$viewport rows=$rows',
  );
  final playing = playingRows.first;

  expect(_listPosition(tester).pixels, greaterThan(0));
  expect(tester.getRect(playing).top, closeTo(viewport.top, _edgeTolerancePx));
}

void main() {
  testWidgets('the phone sheet opens on the playing row', (tester) async {
    final state = await _bootState(tester);
    await tester.pumpWidget(_host(state, const TabsColumn(initialTab: 0)));
    state.openNow();
    await tester.pump();
    // Bounded pumps: a playing row keeps scheduling frames, and the landing
    // needs the frame after its jump to lay out at the new offset.
    await tester.pump(const Duration(milliseconds: 400));

    await _expectOnTop(tester);

    // Once is the rule: a skip while the pane is open leaves the reader's
    // place alone.
    final landed = _listPosition(tester).pixels;
    state.player.next();
    await tester.pump(const Duration(milliseconds: 100));
    expect(_listPosition(tester).pixels, landed);
  });

  testWidgets('the desktop stage opens on the playing row', (tester) async {
    final state = await _bootState(tester, size: const Size(1200, 800));
    // The stage remembers the last pane (Lyrics by default); this test is
    // about Up next.
    state.nowPlayingTabIndex = 0;
    await tester.pumpWidget(
      _host(
        state,
        NowPlayingDesktop(
          track: _queue()[_playingIndex],
          signedIn: true,
          libraryAvailable: true,
          hasQueue: true,
          sleepMode: SleepTimerMode.off,
          sleepEndsAt: null,
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    // The stage only shows its panes once the player is open (nowReady &&
    // nowOpen), so open it the way the shell does.
    state.openNow();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    await _expectOnTop(tester);
  });
}
