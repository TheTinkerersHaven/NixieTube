// Tests for healing distributor-placeholder ("Release") credits.
//
// `fixup` falls back to "Release" when a "Release - Topic"
// upload carries no artist in its tags; only InnerTube's watch-next
// panel names the real credit. The liked list (and opened playlists,
// home shelves) heal in the background via fixReleaseCredits.
//
// Lyrics enrichment fires real LRCLIB requests in the background, so
// playback tests drain before teardown; assertions never depend on it.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nixietube/core/artwork/artwork_store.dart';
import 'package:nixietube/core/innertube/account_library.dart';
import 'package:nixietube/core/innertube/inner_tube.dart';
import 'package:nixietube/core/innertube/stream_resolver.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/core/player/player_controller.dart';
import 'package:nixietube/core/player/player_engine.dart';
import 'package:nixietube/database/local_cache.dart';
import 'package:nixietube/sys/sys_config.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/screens/artist_playlist_detail_screen.dart';
import 'package:nixietube/ui/widgets/track_row.dart';

import 'fakes.dart';

/// Length of the fixture tracks, in seconds.
const _trackDurationSec = 200;

/// Bitrate the fake resolver reports for an ordinary stream.
const _streamBitrateBps = 128000;

class _FakeEngine extends FakeEngine {
  final List<PlayerEngineListener> listeners = [];
  final List<String> playedUrls = [];

  @override
  Future<String?> play(String url, {String? nextUrl}) async {
    playedUrls.add(url);

    return null;
  }

  @override
  Future<void> stop() async {}

  @override
  int positionMs() => 0;

  @override
  int durationMs() => 0;

  @override
  bool isPlaying() => playedUrls.isNotEmpty;

  @override
  void addListener(PlayerEngineListener listener) {
    listeners.add(listener);
  }
}

/// InnerTube double: scripted panel credits per video id, like-rate
/// always accepted, everything else inert.
class _FakeCreditTube extends InnerTube {
  Map<String, List<ArtistRef>> credits = {};
  Map<String, AlbumRef> albums = {};
  Set<String> throwOnEnrich = {};

  @override
  Future<List<Track>> upNext(String videoId, {String? playlistId}) async => [];

  @override
  Future<Map<String, ({RatingStatus rating, Map<String, int> durations})>>
  watchInfos(List<String> videoIds, {int concurrency = 8}) async => {};

  @override
  Future<Track> enrichTrack(Track track) async {
    if (throwOnEnrich.contains(track.videoId)) {
      throw Exception('panel unavailable');
    }
    var out = track;
    final fixed = credits[track.videoId];
    if (fixed != null) out = out.copyWith(artists: List.of(fixed));
    final album = albums[track.videoId];
    if (album != null) out = out.copyWith(album: album);

    return out;
  }

  @override
  Future<RatingStatus> rating(String videoId) async => RatingStatus.unknown;

  @override
  Future<bool> rate(String videoId, RatingStatus rating) async => true;
}

Track _releaseTrack(String id, String title) => Track(
  videoId: id,
  title: title,
  artists: [const ArtistRef('Release')],
  durationSec: _trackDurationSec,
  radioPlaylistId: 'RDAMVM$id',
);

Track _goodTrack(String id) => Track(
  videoId: id,
  title: 'Title $id',
  artists: [ArtistRef('Some Artist', browseId: 'UC$id')],
  album: AlbumRef('Album $id'),
  durationSec: _trackDurationSec,
  radioPlaylistId: 'RDAMVM$id',
);

({AppState state, _FakeEngine engine, _FakeCreditTube tube, Directory dir})
_app({Directory? dir, LocalCache? localCache}) {
  final owned = dir == null;
  final d = dir ?? Directory.systemTemp.createTempSync('nt-credit-test');
  final tube = _FakeCreditTube();
  final engine = _FakeEngine();
  final player = PlayerController(
    engine: engine,
    tube: tube,
    resolveStream: (id) async =>
        ResolvedStream(url: 'https://x/$id', bitrate: _streamBitrateBps),
    configDirPath: d.path,
  );
  final state = AppState(
    tube: tube,
    player: player,
    art: ArtworkStore(cacheDirPath: '${d.path}/art'),
    config: SysConfig(configPath: '${d.path}/config.properties'),
    openUrl: (_) async {},
    localCache: localCache,
  );
  addTearDown(() async {
    player.dispose();
    state.dispose();
    tube.close();
    try {
      if (owned) d.deleteSync(recursive: true);
    } on Object catch (_) {}
  });

  return (state: state, engine: engine, tube: tube, dir: d);
}

void main() {
  group('fixReleaseCredits', () {
    test('heals placeholders, leaves the rest alone', () async {
      final env = _app();
      env.tube.credits['v1'] = [
        const ArtistRef('Boom Kitty', browseId: 'UCBK'),
      ];

      final out = await env.state.fixReleaseCredits([
        _releaseTrack('v1', 'Obelisk'),
        _goodTrack('v2'),
      ]);
      expect(out.map((t) => t.artistNames()), ['Boom Kitty', 'Some Artist']);
      expect(out.first.artists.single.browseId, 'UCBK');
      expect(out[1].artistNames(), 'Some Artist');
    });

    test('panel failures keep the placeholder', () async {
      final env = _app();
      env.tube.throwOnEnrich.add('v9');

      final out = await env.state.fixReleaseCredits([
        _releaseTrack('v9', 'Unknown'),
      ]);
      expect(out.single.artistNames(), 'Release');
    });

    test('clean lists skip the panel entirely', () async {
      final env = _app();
      env.tube.credits['v2'] = [const ArtistRef('Nobody')];
      // No placeholder in the input, so the panel credit above must
      // never be consulted: the artist stays as it was.
      final out = await env.state.fixReleaseCredits([_goodTrack('v2')]);
      expect(out.single.artistNames(), 'Some Artist');
    });

    test('album-less tracks heal, album’d tracks stay', () async {
      final env = _app();
      env.tube.albums['v3'] = const AlbumRef('Panel Album');
      const sparse = Track(
        videoId: 'v3',
        title: 'Title v3',
        artists: [ArtistRef('Some Artist', browseId: 'UCv3')],
        durationSec: 200,
        radioPlaylistId: 'RDAMVMv3',
      );
      final out = await env.state.fixReleaseCredits([sparse, _goodTrack('v2')]);
      expect(out[0].album?.name, 'Panel Album');
      expect(out[1].album?.name, 'Album v2');
    });
  });

  group('refreshTrackMeta', () {
    testWidgets(
      '"Obelisk" by "Release" becomes "Obelisk" by "Boom Kitty"',
      (tester) async {
        final env = _app();
        // Like the placeholder track so it lands in the liked list,
        // the way a real library load would have put it there. The
        // panel credit arrives only afterwards.
        final placeholder = _releaseTrack('v1', 'Obelisk');
        expect(
          await env.state.rateTrack(
            'v1',
            RatingStatus.like,
            track: placeholder,
          ),
          isTrue,
        );
        expect(env.state.liked.single.artistNames(), 'Release');

        // The liked page snapshots the stale credit…
        await env.state.openPlaylist(
          const AccountPlaylist(
            id: '__liked',
            title: 'Liked songs',
            itemCount: 1,
          ),
        );
        await tester.pumpWidget(
          detailPageHost(
            state: env.state,
            tube: env.tube,
            child: const ArtistPlaylistDetailScreen(),
          ),
        );
        await tester.pump();
        await tester.pump();
        Track shownTrack() =>
            tester.widget<TrackRow>(find.byType(TrackRow).first).track;
        expect(shownTrack().artistNames(), 'Release');

        env.tube.credits['v1'] = [
          const ArtistRef('Boom Kitty', browseId: 'UCBK'),
        ];
        await env.state.refreshTrackMeta();
        expect(env.state.liked.single.artistNames(), 'Boom Kitty');
        await tester.pump();
        await tester.pump();
        // …and the page follows.
        expect(shownTrack().artistNames(), 'Boom Kitty');
      },
    );

    test(
      'cached enrichment paints instantly, refresh heals the rest',
      () async {
        final dir = Directory.systemTemp.createTempSync('nt-credit-cache');
        addTearDown(() => dir.deleteSync(recursive: true));
        Track thin(String id) => Track(
          videoId: id,
          title: 'Title $id',
          artists: [const ArtistRef('Some Channel')],
          durationSec: _trackDurationSec,
          radioPlaylistId: 'RDAMVM$id',
        );
        final dbPath = '${dir.path}/nixietube.db';
        // Session 1: thin liked list straight from the library.
        final cache1 = await LocalCache.open(path: dbPath);
        var env = _app(dir: dir, localCache: cache1);
        env.state.testAccount = 'me';
        env.state.libraryOverride = _CachedLibraryApi([thin('v1'), thin('v2')]);
        await env.state.loadLibrary();
        expect(env.state.liked.first.album, isNull);
        // The panel heals both rows; the resolutions persist.
        env.tube.albums['v1'] = const AlbumRef('Panel Album 1');
        env.tube.credits['v1'] = [const ArtistRef('A1', browseId: 'UC1')];
        env.tube.albums['v2'] = const AlbumRef('Panel Album 2');
        await env.state.refreshTrackMeta();
        expect(env.state.liked.first.album?.name, 'Panel Album 1');
        expect(env.state.liked.first.artistNames(), 'A1');
        expect(env.state.liked[1].album?.name, 'Panel Album 2');
        // Cache saves are coalesced into a microtask; wait for the SQLite
        // write to land before closing the first session.
        await env.state.flushCaches();
        await cache1.close();
        // Session 2 (restart): a fresh tube with no panel data at all —
        // rows still paint full from the persisted cache, no reads needed.
        final cache2 = await LocalCache.open(path: dbPath);
        addTearDown(cache2.close);
        env = _app(dir: dir, localCache: cache2);
        env.state.testAccount = 'me';
        env.state.libraryOverride = _CachedLibraryApi([thin('v1'), thin('v2')]);
        await env.state.loadLibrary();
        expect(env.state.liked.first.album?.name, 'Panel Album 1');
        expect(env.state.liked.first.artistNames(), 'A1');
        expect(env.state.liked[1].album?.name, 'Panel Album 2');
      },
    );
  });
}

/// Library double serving a scripted liked list, everything else empty.
class _CachedLibraryApi extends AccountLibrary {
  _CachedLibraryApi(this.likedTracks);

  final List<Track> likedTracks;

  @override
  Future<List<AccountPlaylist>> playlists() async => const [];

  @override
  Future<List<Track>> recentActivity({int max = 30}) async => const [];

  @override
  Future<List<BrowseItem>> subscriptions({int max = 50}) async => const [];

  @override
  Future<List<Track>> likedVideos({int max = 2000}) async => likedTracks;

  @override
  Future<Map<String, String>> channelAvatars(List<String> ids) async => {};

  @override
  Future<String?> accountAvatar() async => null;
}
