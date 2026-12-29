// Regression tests for the playlist page: a page that answers slowly must
// not publish over the one opened after it, and a playlist opened from any
// surface lands on the same detail page.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nixietube/core/innertube/account_library.dart';
import 'package:nixietube/core/innertube/inner_tube.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/screens/artist_playlist_detail_screen.dart';
import 'package:nixietube/ui/state/artist_playlist_providers.dart';

import 'fakes.dart';

class _QuietTube extends InnerTube {
  PlaylistDetail? playlistDetail;

  @override
  Future<List<Track>> enrichTracks(
    List<Track> tracks, {
    int concurrency = 8,
  }) async => tracks;
  @override
  Future<Map<String, RatingStatus>> ratings(
    List<String> videoIds, {
    int concurrency = 8,
  }) async => {};
  @override
  Future<Map<String, ({RatingStatus rating, Map<String, int> durations})>>
  watchInfos(List<String> videoIds, {int concurrency = 8}) async => {};
  @override
  Future<Track> enrichTrack(Track track) async => track;
  @override
  Future<RatingStatus> rating(String videoId) async => RatingStatus.unknown;
  @override
  Future<PlaylistDetail?> playlist(String browseId, {String? params}) async =>
      playlistDetail;
}

/// Library double with gated per-playlist track fetches.
class _GatedLibrary extends AccountLibrary {
  _GatedLibrary();

  final gates = <String, Completer<List<Track>>>{};

  @override
  Future<List<AccountPlaylist>> playlists() async => [];
  @override
  Future<List<Track>> recentActivity({int max = 30}) async => [];
  @override
  Future<List<BrowseItem>> subscriptions({int max = 50}) async => [];
  @override
  Future<List<Track>> likedVideos({int max = 2000}) async => [];
  @override
  Future<List<Track>> playlistTracks(String playlistId, {int max = 5000}) =>
      (gates[playlistId] ??= Completer<List<Track>>()).future;
  @override
  Future<String?> accountAvatar() async => null;
}

/// Length every fixture track reports.
const _trackDurationSec = 200;

Track _track(String id) => Track(
  videoId: id,
  title: 'Title $id',
  artists: [ArtistRef('Artist $id', browseId: 'UC$id')],
  durationSec: _trackDurationSec,
);

const _plA = AccountPlaylist(id: 'plA', title: 'A', itemCount: 1);
const _plB = AccountPlaylist(id: 'plB', title: 'B', itemCount: 1);

Future<({AppState state, _GatedLibrary api, _QuietTube tube})> _boot() async {
  final tube = _QuietTube();
  addTearDown(tube.close);
  final state = await bootAppState(tube: tube);
  final api = _GatedLibrary();
  state.libraryOverride = api;
  state.testAccount = 'Tester';

  return (state: state, api: api, tube: tube);
}

/// The playlist page the mounted screen is showing, or null while loading.
PlaylistDetail? _shownPage(WidgetTester tester, AppState state) {
  final container = ProviderScope.containerOf(
    tester.element(find.byType(ArtistPlaylistDetailScreen)),
  );
  final item = state.detailItem;
  if (item == null) return null;

  return container.read(playlistDetailProvider(item)).value;
}

void main() {
  testWidgets('a slow playlist page cannot publish over the next one', (
    tester,
  ) async {
    final env = await _boot();
    final state = env.state;
    final api = env.api;
    final gateA = api.gates['plA'] = Completer<List<Track>>();
    final gateB = api.gates['plB'] = Completer<List<Track>>();

    unawaited(state.openPlaylist(_plA));
    await tester.pumpWidget(
      detailPageHost(
        state: state,
        tube: env.tube,
        child: const ArtistPlaylistDetailScreen(),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(state.screen, Screen.detail);
    expect(_shownPage(tester, state), isNull);

    unawaited(state.openPlaylist(_plB));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(state.detailItem?.browseId, 'plB');
    expect(_shownPage(tester, state), isNull);

    // A lands late: dropped, and B keeps its spinner.
    gateA.complete([_track('a1')]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(state.detailItem?.browseId, 'plB');
    expect(_shownPage(tester, state), isNull);

    gateB.complete([_track('b1')]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(_shownPage(tester, state)?.id, 'plB');
    expect(_shownPage(tester, state)?.tracks.map((t) => t.videoId), ['b1']);
  });

  testWidgets('any surface opens the same playlist page', (tester) async {
    final env = await _boot();
    final state = env.state;
    final api = env.api;
    env.tube.playlistDetail = const PlaylistDetail(
      title: 'Road trip',
      subtitle: 'Playlist • 3 songs',
      thumbnails: [Thumbnail('https://x/art.jpg', width: 640, height: 640)],
      tracks: [],
      author: ArtistRef('Creator', browseId: 'UCC'),
      id: 'PLabc',
    );
    final gate = api.gates['PLabc'] = Completer<List<Track>>();

    // A `VL…` browse id from home is the page the library row would open.
    state.openPlaylistById(
      'VLPLabc',
      item: const BrowseItem(
        title: 'Road trip',
        subtitle: 'Playlist',
        browseId: 'VLPLabc',
        thumbnails: [],
      ),
    );
    await tester.pumpWidget(
      detailPageHost(
        state: state,
        tube: env.tube,
        child: const ArtistPlaylistDetailScreen(),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));

    expect(state.screen, Screen.detail);
    expect(_shownPage(tester, state), isNull);

    gate.complete([_track('x1')]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    final page = _shownPage(tester, state);
    expect(page?.id, 'PLabc');
    expect(page?.title, 'Road trip');
    expect(page?.tracks.map((t) => t.videoId), ['x1']);
    expect(page?.subtitle, 'Playlist • 3 songs');
    expect(page?.author?.name, 'Creator');
    expect(page?.editable, isFalse);
    expect(find.text('Road trip'), findsWidgets);

    // Back leaves the page; it is a route of its own, not a library mode.
    state.goBack();
    await tester.pump();
    expect(state.screen, Screen.home);
  });

  test('a library list opens a page of its own', () async {
    final env = await _boot();
    final state = env.state;

    await state.openPlaylist(_plA);

    expect(state.screen, Screen.detail);
    expect(state.detailItem?.browseId, 'plA');
    expect(state.detailItem?.title, 'A');
  });
}
