// A link that names a video plays it; the routing itself is covered by
// youtube_link_test / deep_link_listener_test. This pins the app-side
// resolution: the seed comes from the watch-next response and playback
// starts, with Now Playing opened.

import 'package:flutter_test/flutter_test.dart';
import 'package:nixietube/core/models/models.dart';

import 'fakes.dart';

class _UpNextTube extends FakeTube {
  _UpNextTube(this.tracks);

  final List<Track> tracks;

  @override
  Future<List<Track>> upNext(String videoId, {String? playlistId}) async =>
      tracks;
}

/// The fixture's track length and the wait for the async engine open.
const _durationSec = 200;
const _settleMs = 500;

void main() {
  test('a linked video plays and opens Now Playing', () async {
    const seed = Track(
      videoId: 'vid1',
      title: 'One',
      durationSec: _durationSec,
      artists: [ArtistRef('A')],
    );
    const next = Track(
      videoId: 'vid2',
      title: 'Two',
      durationSec: _durationSec,
      artists: [ArtistRef('A')],
    );
    final state = await bootAppState(tube: _UpNextTube([seed, next]));

    await state.playVideoId('vid1');
    // The engine open is async; let it land before asserting.
    await Future<void>.delayed(const Duration(milliseconds: _settleMs));

    expect(state.player.state.current?.videoId, 'vid1');
    expect(state.nowOpen, isTrue);
  });

  test('an unresolvable link leaves playback alone and says so', () async {
    final state = await bootAppState(tube: _UpNextTube([]));
    await state.playVideoId('missing');

    expect(state.player.state.current, isNull);
    expect(state.transientMessage, 'Could not open that link.');
  });
}
