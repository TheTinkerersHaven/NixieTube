// Regression tests for the playlist page's load race: a page that answers
// slowly must not publish over the one opened after it, and a playlist
// opened from any surface lands on the one album/playlist view.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nixietube/core/innertube/account_library.dart';
import 'package:nixietube/core/innertube/inner_tube.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/ui/app_state.dart';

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

Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 50));

/// The page the state is showing, or null while it is still loading.
PlaylistDetail? _page(AppState state) =>
    state.detailOf(state.detailItem).playlist;

void main() {
  test('a slow playlist page cannot publish over the next one', () async {
    final env = await _boot();
    final state = env.state;
    final api = env.api;
    final gateA = api.gates['plA'] = Completer<List<Track>>();
    final gateB = api.gates['plB'] = Completer<List<Track>>();

    unawaited(state.openPlaylist(_plA));
    await _settle();
    expect(state.screen, Screen.detail);
    expect(_page(state), isNull);

    unawaited(state.openPlaylist(_plB));
    await _settle();
    expect(state.detailItem?.browseId, 'plB');
    expect(_page(state), isNull);

    // A lands late: dropped, and B keeps its spinner.
    gateA.complete([_track('a1')]);
    await _settle();
    expect(state.detailItem?.browseId, 'plB');
    expect(_page(state), isNull);

    gateB.complete([_track('b1')]);
    await _settle();
    expect(_page(state)?.id, 'plB');
    expect(_page(state)?.tracks.map((t) => t.videoId), ['b1']);
  });

  test('any surface opens the same playlist page', () async {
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
    await _settle();

    expect(state.screen, Screen.detail);
    expect(_page(state), isNull);

    gate.complete([_track('x1')]);
    await _settle();
    expect(_page(state)?.id, 'PLabc');
    expect(_page(state)?.title, 'Road trip');
    expect(_page(state)?.tracks.map((t) => t.videoId), ['x1']);
    expect(_page(state)?.subtitle, 'Playlist • 3 songs');
    expect(_page(state)?.author?.name, 'Creator');
    expect(_page(state)?.editable, isFalse);

    // Back leaves the page; it is a route of its own, not a library mode.
    state.goBack();
    expect(state.screen, Screen.home);
  });

  test('a library list opens a page of its own', () async {
    final env = await _boot();
    final state = env.state;
    env.api.gates['plA'] = Completer<List<Track>>();

    await state.openPlaylist(_plA);
    await _settle();

    expect(state.screen, Screen.detail);
    expect(state.detailItem?.browseId, 'plA');
    expect(state.detailItem?.title, 'A');
  });
}
