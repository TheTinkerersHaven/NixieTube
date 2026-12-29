// Tests for the artist/playlist page ownership: the repositories' cache
// and coalescing, the open-page providers' refresh and stale-result guards,
// and the page's response to the liked and playlist revisions.
//
// The repositories are deliberately free of Riverpod: these tests exercise
// them directly, while the provider tests drive the real notifiers.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/innertube/account_library.dart';
import 'package:nixietube/core/innertube/inner_tube.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/screens/artist_playlist_detail_screen.dart';
import 'package:nixietube/ui/screens/artist_screen.dart'
    show ArtistScreenSkeleton;
import 'package:nixietube/ui/state/artist_playlist_providers.dart';

import 'fakes.dart';

const _artistId = 'UCartist';

const _artist = ArtistDetail(
  name: 'Test Artist',
  description: 'A short biography.',
  thumbnails: [],
  topSongs: [
    Track(videoId: 's1', title: 'Top Song One', durationSec: 100),
  ],
  albums: [],
);

/// Fixture lengths, in seconds, for the artist top-songs merge test.
const _songOneDurationSec = 300;
const _songTwoDurationSec = 200;
const _songThreeDurationSec = 100;

const _playlistItem = BrowseItem(
  title: 'Test Playlist',
  subtitle: 'Playlist',
  browseId: 'VLPLtest',
  thumbnails: [],
);

const _artistItem = BrowseItem(
  title: 'Test Artist',
  subtitle: 'Artist',
  browseId: _artistId,
  thumbnails: [],
);

const _playlistWithParams = BrowseItem(
  title: 'Test Playlist',
  subtitle: 'Playlist',
  browseId: 'VLPLtest',
  browseParams: 'PARAMS',
  thumbnails: [],
);

const _playlist = PlaylistDetail(
  title: 'Test Playlist',
  subtitle: 'Playlist • 2 songs',
  thumbnails: [],
  id: 'PLtest',
  tracks: [
    Track(videoId: 'p1', title: 'First Track', durationSec: 100),
    Track(videoId: 'p2', title: 'Second Track', durationSec: 200),
  ],
);

/// A library double with the list reads and the playlist mutations the
/// detail pages exercise.
class _TestLibrary extends AccountLibrary {
  _TestLibrary({this.likedTracks = const [], List<Track>? playlistTracks})
    : playlistTracksResult = List<Track>.of(playlistTracks ?? const []);

  final List<Track> likedTracks;
  final List<Track> playlistTracksResult;
  int playlistTracksCalls = 0;
  String? lastPlaylistId;
  final List<String> added = <String>[];
  final List<String> removed = <String>[];
  bool failAdd = false;
  bool failRemove = false;

  /// Replaces the tracks the library returns for a playlist, keeping the
  /// list mutable for the removal stub.
  void setPlaylistTracks(Iterable<Track> tracks) {
    playlistTracksResult
      ..clear()
      ..addAll(tracks);
  }

  @override
  Future<List<Track>> likedVideos({int max = 2000}) async => likedTracks;

  @override
  Future<List<AccountPlaylist>> playlists() async => const [];

  @override
  Future<List<Track>> recentActivity({int max = 30}) async => const [];

  @override
  Future<List<BrowseItem>> subscriptions({int max = 50}) async => const [];

  @override
  Future<String?> accountAvatar() async => null;

  @override
  Future<List<Track>> playlistTracks(
    String playlistId, {
    int max = 5000,
  }) async {
    playlistTracksCalls++;
    lastPlaylistId = playlistId;

    return playlistTracksResult;
  }

  @override
  Future<String?> playlistItemId(
    String playlistId,
    String videoId,
  ) async {
    if (!playlistTracksResult.any((t) => t.videoId == videoId)) return null;

    return 'item-$videoId';
  }

  @override
  Future<bool> removeFromPlaylist(
    String playlistId,
    String videoId,
    String setVideoId,
  ) async {
    removed.add('$playlistId:$videoId:$setVideoId');
    if (failRemove) return false;

    playlistTracksResult.removeWhere((t) => t.videoId == videoId);

    return true;
  }

  @override
  Future<bool> addToPlaylist(String playlistId, String videoId) async {
    if (failAdd) return false;
    added.add('$playlistId:$videoId');

    return true;
  }
}

/// An InnerTube that serves playlist pages and enrichment on demand.
class _PlaylistTube extends InnerTube {
  PlaylistDetail? page;
  Object? pageError;
  Object? enrichError;
  String? lastBrowseId;
  String? lastParams;
  List<String> enriched = <String>[];

  @override
  Future<PlaylistDetail?> playlist(String browseId, {String? params}) async {
    lastBrowseId = browseId;
    lastParams = params;
    final failure = pageError;
    if (failure != null) throw failure;

    return page;
  }

  @override
  Future<List<Track>> enrichTracks(
    List<Track> tracks, {
    int concurrency = 8,
  }) async {
    final failure = enrichError;
    if (failure != null) throw failure;
    enriched = [for (final track in tracks) track.videoId];

    return [
      for (final track in tracks)
        track.copyWith(artists: const [ArtistRef('Enriched')]),
    ];
  }
}

/// Serves one artist and its songs playlist for the repository's default
/// loader, recording the playlist request.
class _ArtistTube extends InnerTube {
  _ArtistTube({required this.artistDetail, required this.songsPlaylist});

  final ArtistDetail artistDetail;
  final PlaylistDetail songsPlaylist;
  String? lastPlaylistId;
  String? lastPlaylistParams;
  int artistCalls = 0;
  int playlistCalls = 0;

  @override
  Future<ArtistDetail?> artist(String browseId) async {
    artistCalls++;

    return artistDetail;
  }

  @override
  Future<PlaylistDetail?> playlist(String browseId, {String? params}) async {
    playlistCalls++;
    lastPlaylistId = browseId;
    lastPlaylistParams = params;

    return songsPlaylist;
  }
}

/// A scripted artist repository whose [load] answers from a list, letting a
/// test control the order of refresh results.
class _ScriptedArtistRepository extends ArtistDetailRepository {
  _ScriptedArtistRepository(InnerTube tube, this.responses) : super(tube: tube);

  final List<Future<ArtistDetail?>> responses;
  int calls = 0;

  @override
  Future<ArtistDetail?> load(
    String id,
    String? params, {
    bool force = false,
  }) {
    return responses[calls++];
  }
}

/// A scripted playlist repository whose [load] answers from a list.
class _ScriptedPlaylistRepository extends PlaylistDetailRepository {
  _ScriptedPlaylistRepository(InnerTube tube, this.responses)
    : super(
        tube: tube,
        library: AccountLibrary(),
        likedDetail: () async => _playlist,
        playlistRow: (_) => null,
      );

  final List<Future<PlaylistDetail?>> responses;
  int calls = 0;

  @override
  Future<PlaylistDetail?> load(BrowseItem item, {bool force = false}) {
    return responses[calls++];
  }
}

/// Builds a playlist repository around a test library and a custom loader,
/// so a widget test can drive page answers without InnerTube.
PlaylistDetailRepository _playlistRepository(
  AppState state,
  InnerTube tube, {
  required Future<PlaylistDetail?> Function(BrowseItem item) loader,
}) {
  return PlaylistDetailRepository(
    tube: tube,
    library: state.api,
    likedDetail: state.likedPlaylistDetail,
    playlistRow: state.playlistRow,
    loader: loader,
  );
}

void main() {
  test('playlistIdFrom strips only a leading VL', () {
    expect(playlistIdFrom('VLPLabc'), 'PLabc');
    expect(playlistIdFrom('PLabc'), 'PLabc');
    expect(playlistIdFrom('  VLPLabc  '), 'PLabc');
  });

  test(
    'artist repository coalesces loads, caches responses, and bounds its cache',
    () async {
      final tube = FakeTube();
      addTearDown(tube.close);
      final calls = <int>[0];
      final gate = Completer<ArtistDetail?>();
      final repository = ArtistDetailRepository(
        tube: tube,
        loader: (id, params) {
          calls[0]++;

          return gate.future;
        },
      );

      final first = repository.load('UCa', 'p');
      final second = repository.load('UCa', 'p');
      expect(calls.single, 1);

      gate.complete(_artist);
      expect(await first, same(_artist));
      expect(await second, same(_artist));
      expect(repository.cached('UCa', 'p'), same(_artist));
      expect(repository.cached('UCa', 'other'), isNull);

      // A cached response answers without touching the loader, and the
      // browse params are part of the key.
      expect(await repository.load('UCa', 'p'), same(_artist));
      expect(calls.single, 1);
      expect(await repository.load('UCa', 'other'), same(_artist));
      expect(calls.single, 2);

      for (var i = 0; i < ArtistDetailRepository.cap; i++) {
        await repository.load('UC$i', null);
      }
      expect(repository.cached('UCa', 'p'), isNull);
      expect(
        repository.cached('UC${ArtistDetailRepository.cap - 1}', null),
        same(_artist),
      );
    },
  );

  test(
    'artist repository does not cache a miss or a failure, and retries them',
    () async {
      final tube = FakeTube();
      addTearDown(tube.close);
      final calls = <int>[0];
      final failure = Completer<ArtistDetail?>();
      final repository = ArtistDetailRepository(
        tube: tube,
        loader: (id, params) {
          calls[0]++;

          return switch (calls[0]) {
            1 => failure.future,
            2 => Future<ArtistDetail?>.value(),
            _ => Future<ArtistDetail?>.value(_artist),
          };
        },
      );

      final failed = repository.load('UCx', null);
      failure.completeError(StateError('offline'));
      await expectLater(failed, throwsA(isA<StateError>()));
      // The in-flight entry is cleared, so the retry is a real request.
      await Future<void>.delayed(Duration.zero);

      expect(repository.cached('UCx', null), isNull);
      expect(await repository.load('UCx', null), isNull);
      expect(repository.cached('UCx', null), isNull);
      expect(await repository.load('UCx', null), same(_artist));
      expect(await repository.load('UCx', null), same(_artist));
      expect(calls.single, 3);
    },
  );

  test(
    'artist repository default loader merges the songs playlist into top songs',
    () async {
      final tube = _ArtistTube(
        artistDetail: const ArtistDetail(
          name: 'Test Artist',
          description: '',
          thumbnails: [],
          songsPlaylistId: 'VLPLsongs',
          songsPlaylistParams: 'PARAMS',
          topSongs: [
            Track(videoId: 's1', title: 'Song one'),
            Track(
              videoId: 's2',
              title: 'Song two',
              durationSec: _songTwoDurationSec,
            ),
          ],
          albums: [],
        ),
        songsPlaylist: const PlaylistDetail(
          title: 'Top songs',
          subtitle: '',
          thumbnails: [],
          id: 'PLsongs',
          tracks: [
            Track(
              videoId: 's1',
              title: 'Song one',
              durationSec: _songOneDurationSec,
              views: '100',
            ),
            Track(
              videoId: 's3',
              title: 'Song three',
              durationSec: _songThreeDurationSec,
            ),
          ],
        ),
      );
      addTearDown(tube.close);
      final repository = ArtistDetailRepository(tube: tube);

      final result = await repository.load('UCartist', null);

      expect(tube.artistCalls, 1);
      expect(tube.playlistCalls, 1);
      expect(tube.lastPlaylistId, 'VLPLsongs');
      expect(tube.lastPlaylistParams, 'PARAMS');
      expect(result, isNotNull);
      if (result == null) fail('expected an artist');
      final merged = result.topSongs;
      expect(merged.map((t) => t.videoId).toList(), ['s1', 's2', 's3']);
      expect(merged.first.durationSec, _songOneDurationSec);
      expect(merged.first.views, '100');
      expect(merged[1].durationSec, _songTwoDurationSec);
    },
  );

  test(
    'playlist repository coalesces loads, caches pages, and bounds its cache',
    () async {
      final tube = FakeTube();
      addTearDown(tube.close);
      final calls = <int>[0];
      final gate = Completer<PlaylistDetail?>();
      final repository = PlaylistDetailRepository(
        tube: tube,
        library: _TestLibrary(),
        likedDetail: () async => _playlist,
        playlistRow: (_) => null,
        loader: (item) {
          calls[0]++;

          return gate.future;
        },
      );

      final first = repository.load(_playlistItem);
      final second = repository.load(_playlistItem);
      expect(calls.single, 1);

      gate.complete(_playlist);
      expect(await first, same(_playlist));
      expect(await second, same(_playlist));
      expect(repository.cached(_playlistItem), same(_playlist));

      expect(await repository.load(_playlistItem), same(_playlist));
      expect(calls.single, 1);

      expect(await repository.load(_playlistWithParams), same(_playlist));
      expect(calls.single, 2);

      for (var i = 0; i < PlaylistDetailRepository.cap; i++) {
        await repository.load(
          BrowseItem(
            title: 'Playlist $i',
            subtitle: '',
            browseId: 'VLPL$i',
            thumbnails: [],
          ),
        );
      }
      expect(repository.cached(_playlistItem), isNull);
      expect(repository.cached(_playlistWithParams), isNull);
    },
  );

  test(
    'playlist repository always reloads the liked page and skips its cache',
    () async {
      final tube = _PlaylistTube();
      addTearDown(tube.close);
      var likedCalls = 0;
      final repository = PlaylistDetailRepository(
        tube: tube,
        library: _TestLibrary(),
        likedDetail: () async {
          likedCalls++;

          return _playlist;
        },
        playlistRow: (_) => null,
      );
      const liked = BrowseItem(
        title: 'Liked songs',
        subtitle: 'Automatic playlist',
        browseId: 'VL__liked',
        thumbnails: [],
      );

      expect(await repository.load(liked), same(_playlist));
      expect(await repository.load(liked), same(_playlist));
      expect(likedCalls, 2);
      expect(repository.cached(liked), isNull);
      expect(tube.lastBrowseId, isNull);
    },
  );

  test(
    'playlist repository normalizes raw PL ids and enriches sparse tracks',
    () async {
      final tube = _PlaylistTube();
      addTearDown(tube.close);
      final library = _TestLibrary();
      tube.page = const PlaylistDetail(
        title: 'Catalogue title',
        subtitle: 'Playlist • 1 song',
        thumbnails: [],
        id: 'PLraw',
        editable: true,
        tracks: [Track(videoId: 't1', title: 'Sparse')],
        author: ArtistRef('Catalogue owner'),
      );
      final repository = PlaylistDetailRepository(
        tube: tube,
        library: library,
        likedDetail: () async => _playlist,
        playlistRow: (_) => null,
      );

      final detail = await repository.load(
        const BrowseItem(
          title: 'Card title',
          subtitle: 'Card subtitle',
          browseId: 'PLraw',
          browseParams: 'PARAMS',
          thumbnails: [],
        ),
      );

      expect(tube.lastBrowseId, 'VLPLraw');
      expect(tube.lastParams, 'PARAMS');
      expect(library.playlistTracksCalls, 0);
      expect(tube.enriched, ['t1']);
      expect(detail, isNotNull);
      final page = _pageOrFail(detail);
      expect(page.title, 'Catalogue title');
      expect(page.subtitle, 'Playlist • 1 song');
      expect(page.id, 'PLraw');
      expect(page.editable, isTrue);
      expect(page.author, const ArtistRef('Catalogue owner'));
      expect(page.tracks.single.artists, const [ArtistRef('Enriched')]);
    },
  );

  test(
    'playlist repository falls back to library tracks and row metadata',
    () async {
      final tube = _PlaylistTube();
      addTearDown(tube.close);
      final library = _TestLibrary(
        playlistTracks: const [
          Track(videoId: 'lib1', title: 'Library track'),
        ],
      );
      tube.page = null;
      final repository = PlaylistDetailRepository(
        tube: tube,
        library: library,
        likedDetail: () async => _playlist,
        playlistRow: (id) => id == 'PLlib'
            ? const AccountPlaylist(
                id: 'PLlib',
                title: 'Row',
                itemCount: 1,
                owner: 'Row owner',
                ownerId: 'UCOwner',
              )
            : null,
      );

      const item = BrowseItem(
        title: 'Card title',
        subtitle: 'Card subtitle',
        browseId: 'VLPLlib',
        thumbnails: [],
      );
      final detail = await repository.load(item);

      expect(tube.lastBrowseId, 'VLPLlib');
      expect(library.playlistTracksCalls, 1);
      expect(library.lastPlaylistId, 'PLlib');
      expect(tube.enriched, ['lib1']);
      expect(detail, isNotNull);
      final page = _pageOrFail(detail);
      expect(page.id, 'PLlib');
      expect(page.title, 'Card title');
      expect(page.subtitle, 'Card subtitle');
      expect(page.thumbnails, same(item.thumbnails));
      expect(page.editable, isTrue);
      expect(page.author, const ArtistRef('Row owner', browseId: 'UCOwner'));
      expect(page.tracks.single.artists, const [ArtistRef('Enriched')]);
    },
  );

  test(
    'playlist repository rethrows only when page and tracks both fail',
    () async {
      final tube = _PlaylistTube();
      addTearDown(tube.close);
      final library = _TestLibrary();
      tube.pageError = StateError('catalogue down');
      final repository = PlaylistDetailRepository(
        tube: tube,
        library: library,
        likedDetail: () async => _playlist,
        playlistRow: (_) => null,
      );
      const item = BrowseItem(
        title: 'Failed playlist',
        subtitle: '',
        browseId: 'PLfail',
        thumbnails: [],
      );

      await expectLater(
        repository.load(item),
        throwsA(isA<StateError>()),
      );
      expect(repository.cached(item), isNull);

      // The catalogue failed but the library answered with tracks: the page
      // still builds, from the fallback and the card's own text.
      library.setPlaylistTracks(const [
        Track(
          videoId: 'fallback',
          title: 'Fallback',
          artists: [ArtistRef('Fallback act')],
        ),
      ]);
      final detail = await repository.load(item);
      final page = _pageOrFail(detail);
      expect(page.tracks.single.videoId, 'fallback');
      expect(page.title, 'Failed playlist');
      expect(page.editable, isFalse);
      expect(page.author, isNull);
    },
  );

  test('the liked library seeds the rating snapshot the page reads', () async {
    final tube = FakeTube();
    addTearDown(tube.close);
    final state = await bootAppState(tube: tube);
    state.libraryOverride = _TestLibrary(
      likedTracks: const [Track(videoId: 'liked1', title: 'Already liked')],
    );
    state.testAccount = 'Tester';
    await state.loadLibrary();

    expect(
      state.rating.snapshot.ratings['liked1'],
      RatingStatus.like,
    );
  });

  test(
    'artist refresh drops a result that lands after a newer refresh',
    () async {
      final tube = FakeTube();
      addTearDown(tube.close);
      final stale = Completer<ArtistDetail?>();
      final fresh = Completer<ArtistDetail?>();
      final repository = _ScriptedArtistRepository(tube, [
        Future<ArtistDetail?>.value(_artist),
        stale.future,
        fresh.future,
      ]);
      final container = ProviderContainer(
        retry: (retryCount, error) => null,
        overrides: [
          artistDetailRepositoryProvider.overrideWithValue(repository),
        ],
      );
      addTearDown(container.dispose);
      final key = _artistKey();
      final subscription = container.listen(
        artistDetailProvider(key),
        (previous, next) {},
      );
      addTearDown(subscription.close);
      expect(
        await container.read(artistDetailProvider(key).future),
        same(_artist),
      );

      final notifier = container.read(artistDetailProvider(key).notifier);
      final firstRefresh = notifier.refresh();
      final secondRefresh = notifier.refresh();
      const newer = ArtistDetail(
        name: 'Newer Artist',
        description: '',
        thumbnails: [],
        topSongs: [],
        albums: [],
      );
      const older = ArtistDetail(
        name: 'Older Artist',
        description: '',
        thumbnails: [],
        topSongs: [],
        albums: [],
      );

      fresh.complete(newer);
      await secondRefresh;
      expect(
        container.read(artistDetailProvider(key)).value?.name,
        'Newer Artist',
      );

      stale.complete(older);
      await firstRefresh;
      expect(
        container.read(artistDetailProvider(key)).value?.name,
        'Newer Artist',
      );
    },
  );

  test(
    'playlist refresh drops a result that lands after a newer refresh',
    () async {
      final tube = FakeTube();
      addTearDown(tube.close);
      final stale = Completer<PlaylistDetail?>();
      final fresh = Completer<PlaylistDetail?>();
      final repository = _ScriptedPlaylistRepository(tube, [
        Future<PlaylistDetail?>.value(_playlist),
        stale.future,
        fresh.future,
      ]);
      final container = ProviderContainer(
        retry: (retryCount, error) => null,
        overrides: [
          playlistDetailRepositoryProvider.overrideWithValue(repository),
        ],
      );
      addTearDown(container.dispose);
      final subscription = container.listen(
        playlistDetailProvider(_playlistItem),
        (previous, next) {},
      );
      addTearDown(subscription.close);
      expect(
        await container.read(playlistDetailProvider(_playlistItem).future),
        same(_playlist),
      );

      final notifier = container.read(
        playlistDetailProvider(_playlistItem).notifier,
      );
      final firstRefresh = notifier.refresh();
      final secondRefresh = notifier.refresh();
      const newer = PlaylistDetail(
        title: 'Newer Playlist',
        subtitle: 'Playlist • 1 song',
        thumbnails: [],
        id: 'PLtest',
        tracks: [Track(videoId: 'p2', title: 'Second Track')],
      );
      const older = PlaylistDetail(
        title: 'Older Playlist',
        subtitle: 'Playlist • 2 songs',
        thumbnails: [],
        id: 'PLtest',
        tracks: [
          Track(videoId: 'p1', title: 'First Track'),
          Track(videoId: 'p2', title: 'Second Track'),
        ],
      );

      fresh.complete(newer);
      await secondRefresh;
      expect(
        container.read(playlistDetailProvider(_playlistItem)).value?.title,
        'Newer Playlist',
      );

      stale.complete(older);
      await firstRefresh;
      expect(
        container.read(playlistDetailProvider(_playlistItem)).value?.title,
        'Newer Playlist',
      );
    },
  );

  test(
    'a refresh landing after disposal leaves no stale state behind',
    () async {
      final tube = FakeTube();
      addTearDown(tube.close);
      final gate = Completer<ArtistDetail?>();
      final repository = _ScriptedArtistRepository(tube, [
        Future<ArtistDetail?>.value(_artist),
        gate.future,
      ]);
      final container = ProviderContainer(
        retry: (retryCount, error) => null,
        overrides: [
          artistDetailRepositoryProvider.overrideWithValue(repository),
        ],
      );
      final key = _artistKey();
      final subscription = container.listen(
        artistDetailProvider(key),
        (previous, next) {},
      );
      expect(
        await container.read(artistDetailProvider(key).future),
        same(_artist),
      );

      final pending = container
          .read(artistDetailProvider(key).notifier)
          .refresh();
      subscription.close();
      container.dispose();
      gate.complete(_artist);

      await expectLater(pending, completes);
    },
  );

  testWidgets(
    'artist page loads once, renders its songs, and reuses the copy',
    (tester) async {
      final tube = FakeTube();
      final state = await bootAppState(tube: tube);
      var calls = 0;
      final repository = ArtistDetailRepository(
        tube: tube,
        loader: (id, params) async {
          calls++;

          return _artist;
        },
      );

      Future<void> show(Widget child) async {
        await tester.pumpWidget(
          detailPageHost(
            state: state,
            tube: tube,
            artistRepository: repository,
            child: child,
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 20));
      }

      await show(
        const ArtistPlaylistDetailScreen(item: _artistItem),
      );
      expect(find.text('Top songs'), findsOneWidget);
      expect(find.text('Top Song One'), findsOneWidget);
      expect(calls, 1);

      // Close and reopen: the repository keeps the response.
      await show(const SizedBox.shrink());
      await show(
        const ArtistPlaylistDetailScreen(item: _artistItem),
      );
      expect(calls, 1);
      expect(find.text('Top Song One'), findsOneWidget);
    },
  );

  testWidgets(
    'playlist page loads once, renders its tracks, and reuses the copy',
    (tester) async {
      final tube = FakeTube();
      final state = await bootAppState(tube: tube);
      var calls = 0;
      final repository = _playlistRepository(
        state,
        tube,
        loader: (item) async {
          calls++;

          return _playlist;
        },
      );

      Future<void> show(Widget child) async {
        await tester.pumpWidget(
          detailPageHost(
            state: state,
            tube: tube,
            playlistRepository: repository,
            child: child,
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 20));
      }

      await show(const ArtistPlaylistDetailScreen(item: _playlistItem));
      expect(find.text('Test Playlist'), findsWidgets);
      expect(find.text('First Track'), findsOneWidget);
      expect(find.text('Second Track'), findsOneWidget);
      expect(calls, 1);

      await show(const SizedBox.shrink());
      await show(const ArtistPlaylistDetailScreen(item: _playlistItem));
      expect(calls, 1);
      expect(find.text('First Track'), findsOneWidget);
    },
  );

  testWidgets(
    'artist page shows the skeleton, then an error and a retry that reloads',
    (tester) async {
      final tube = FakeTube();
      final state = await bootAppState(tube: tube);
      final calls = <int>[0];
      final first = Completer<ArtistDetail?>();
      final repository = ArtistDetailRepository(
        tube: tube,
        loader: (id, params) {
          calls[0]++;

          return calls[0] == 1
              ? first.future
              : Future<ArtistDetail?>.value(_artist);
        },
      );

      await tester.pumpWidget(
        detailPageHost(
          state: state,
          tube: tube,
          artistRepository: repository,
          child: const ArtistPlaylistDetailScreen(
            item: _artistItem,
          ),
        ),
      );
      await tester.pump();
      expect(find.byType(ArtistScreenSkeleton), findsOneWidget);

      first.completeError(TimeoutException('slow'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      expect(find.text('Timed out — check your connection.'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);

      await tester.tapAt(tester.getCenter(find.text('Retry')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      expect(find.text('Top Song One'), findsOneWidget);
      expect(calls.single, 2);
    },
  );

  testWidgets(
    'playlist page shows the skeleton, then an error and a retry that reloads',
    (tester) async {
      final tube = FakeTube();
      final state = await bootAppState(tube: tube);
      final calls = <int>[0];
      final first = Completer<PlaylistDetail?>();
      final repository = _playlistRepository(
        state,
        tube,
        loader: (item) {
          calls[0]++;

          return calls[0] == 1
              ? first.future
              : Future<PlaylistDetail?>.value(_playlist);
        },
      );

      await tester.pumpWidget(
        detailPageHost(
          state: state,
          tube: tube,
          playlistRepository: repository,
          child: const ArtistPlaylistDetailScreen(item: _playlistItem),
        ),
      );
      await tester.pump();
      expect(find.text('Loading songs'), findsOneWidget);

      first.completeError(TimeoutException('slow'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      expect(find.text('Timed out — check your connection.'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);

      await tester.tapAt(tester.getCenter(find.text('Retry')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      expect(find.text('First Track'), findsOneWidget);
      expect(calls.single, 2);
    },
  );

  testWidgets('liked revision refreshes the open liked page', (tester) async {
    final tube = FakeTube();
    final state = await bootAppState(tube: tube);
    final calls = <int>[0];
    const second = PlaylistDetail(
      title: 'Liked songs',
      subtitle: 'Automatic playlist',
      thumbnails: [],
      id: '__liked',
      tracks: [Track(videoId: 'l2', title: 'Liked Two')],
    );
    final repository = _playlistRepository(
      state,
      tube,
      loader: (item) async {
        calls[0]++;

        return calls[0] == 1
            ? _playlist.copyWith(
                id: '__liked',
                tracks: const [Track(videoId: 'l1', title: 'Liked One')],
              )
            : second;
      },
    );

    await tester.pumpWidget(
      detailPageHost(
        state: state,
        tube: tube,
        playlistRepository: repository,
        child: const ArtistPlaylistDetailScreen(
          item: BrowseItem(
            title: 'Liked songs',
            subtitle: 'Automatic playlist',
            browseId: 'VL__liked',
            thumbnails: [],
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(find.text('Liked One'), findsOneWidget);
    expect(calls.single, 1);

    state.bumpLikedRevision();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));

    expect(find.text('Liked One'), findsNothing);
    expect(find.text('Liked Two'), findsOneWidget);
    expect(calls.single, 2);
  });

  testWidgets(
    'playlist revision refreshes an open playlist but not an artist',
    (tester) async {
      final tube = FakeTube();
      final state = await bootAppState(tube: tube);
      final artistCalls = <int>[0];
      final artistRepository = ArtistDetailRepository(
        tube: tube,
        loader: (id, params) async {
          artistCalls[0]++;

          return _artist;
        },
      );
      final playlistCalls = <int>[0];
      const second = PlaylistDetail(
        title: 'Test Playlist',
        subtitle: 'Playlist • 1 song',
        thumbnails: [],
        id: 'PLtest',
        tracks: [Track(videoId: 'p2', title: 'Second Track')],
      );
      final playlistRepository = _playlistRepository(
        state,
        tube,
        loader: (item) async {
          playlistCalls[0]++;

          return playlistCalls[0] == 1 ? _playlist : second;
        },
      );

      await tester.pumpWidget(
        detailPageHost(
          state: state,
          tube: tube,
          artistRepository: artistRepository,
          playlistRepository: playlistRepository,
          child: const ArtistPlaylistDetailScreen(
            item: BrowseItem(
              title: 'Test Artist',
              subtitle: 'Artist',
              browseId: _artistId,
              thumbnails: [],
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      expect(find.text('Top Song One'), findsOneWidget);
      expect(artistCalls.single, 1);

      state.bumpPlaylistRevision();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      expect(artistCalls.single, 1);

      await tester.pumpWidget(
        detailPageHost(
          state: state,
          tube: tube,
          artistRepository: artistRepository,
          playlistRepository: playlistRepository,
          child: const ArtistPlaylistDetailScreen(item: _playlistItem),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      expect(find.text('First Track'), findsOneWidget);
      expect(playlistCalls.single, 1);

      state.bumpPlaylistRevision();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      expect(find.text('First Track'), findsNothing);
      expect(find.text('Second Track'), findsOneWidget);
      expect(playlistCalls.single, 2);
    },
  );

  testWidgets(
    'removing a track bumps the playlist revision and refreshes the page',
    (tester) async {
      final tube = FakeTube();
      final state = await bootAppState(tube: tube);
      final library = _TestLibrary(
        playlistTracks: const [
          Track(
            videoId: 'p1',
            title: 'First Track',
            artists: [ArtistRef('Act')],
          ),
          Track(
            videoId: 'p2',
            title: 'Second Track',
            artists: [ArtistRef('Act')],
          ),
        ],
      );
      state.libraryOverride = library;
      final calls = <int>[0];
      final repository = _playlistRepository(
        state,
        tube,
        loader: (item) async {
          calls[0]++;

          return PlaylistDetail(
            title: 'Editable playlist',
            subtitle: 'Playlist',
            thumbnails: [],
            id: 'PLedit',
            editable: true,
            tracks: List<Track>.of(library.playlistTracksResult),
          );
        },
      );

      await tester.pumpWidget(
        detailPageHost(
          state: state,
          tube: tube,
          playlistRepository: repository,
          child: const ArtistPlaylistDetailScreen(item: _playlistItem),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      expect(find.text('First Track'), findsOneWidget);
      expect(find.text('Second Track'), findsOneWidget);
      expect(calls.single, 1);

      final before = state.playlistRevisionCount;
      expect(
        await state.removeTrackFromPlaylist(
          'PLedit',
          library.playlistTracksResult.first,
        ),
        isTrue,
      );
      expect(state.playlistRevisionCount, before + 1);

      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      expect(find.text('First Track'), findsNothing);
      expect(find.text('Second Track'), findsOneWidget);
      expect(calls.single, 2);
    },
  );

  testWidgets(
    'a failed removal leaves the playlist and its revision alone',
    (tester) async {
      final tube = FakeTube();
      final state = await bootAppState(tube: tube);
      final library = _TestLibrary(
        playlistTracks: const [
          Track(
            videoId: 'p1',
            title: 'First Track',
            artists: [ArtistRef('Act')],
          ),
        ],
      );
      state.libraryOverride = library;
      final calls = <int>[0];
      final repository = _playlistRepository(
        state,
        tube,
        loader: (item) async {
          calls[0]++;

          return PlaylistDetail(
            title: 'Editable playlist',
            subtitle: 'Playlist',
            thumbnails: [],
            id: 'PLedit',
            editable: true,
            tracks: List<Track>.of(library.playlistTracksResult),
          );
        },
      );
      await tester.pumpWidget(
        detailPageHost(
          state: state,
          tube: tube,
          playlistRepository: repository,
          child: const ArtistPlaylistDetailScreen(item: _playlistItem),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      final before = state.playlistRevisionCount;
      final beforeCalls = calls.single;

      expect(
        await state.removeTrackFromPlaylist(
          'PLedit',
          const Track(videoId: 'missing', title: 'Missing'),
        ),
        isFalse,
      );
      expect(state.playlistRevisionCount, before);
      expect(calls.single, beforeCalls);
      expect(find.text('First Track'), findsOneWidget);
    },
  );

  testWidgets(
    'toggleTrackPlaylist bumps the revision after a successful add and remove',
    (tester) async {
      final tube = FakeTube();
      final state = await bootAppState(tube: tube);
      final library = _TestLibrary(
        playlistTracks: const [
          Track(videoId: 't1', title: 'Track one'),
        ],
      );
      state.libraryOverride = library;
      const track = Track(videoId: 't1', title: 'Track one');
      final before = state.playlistRevisionCount;

      await state.toggleTrackPlaylist('PLtoggle', track);
      expect(state.playlistRevisionCount, before + 1);
      expect(library.added, ['PLtoggle:t1']);

      await state.toggleTrackPlaylist('PLtoggle', track);
      expect(state.playlistRevisionCount, before + 2);
      expect(library.removed, ['PLtoggle:t1:item-t1']);
    },
  );

  testWidgets(
    'a failed toggle records the error without a revision bump',
    (tester) async {
      final tube = FakeTube();
      final state = await bootAppState(tube: tube);
      final library = _TestLibrary();
      state.libraryOverride = library;
      library.failAdd = true;
      const track = Track(videoId: 't2', title: 'Track two');
      final before = state.playlistRevisionCount;

      await state.toggleTrackPlaylist('PLfail', track);

      expect(state.playlistRevisionCount, before);
      expect(state.playlistDialogError, 'Could not add to playlist.');
      expect(library.added, isEmpty);
    },
  );
}

/// The artist browse item used by the widget tests, built once so every page
/// opens the same id.
/// Turns a null detail into a test failure; the surrounding expectation
/// already says a page was expected.
PlaylistDetail _pageOrFail(PlaylistDetail? detail) {
  if (detail == null) fail('expected a playlist detail');

  return detail;
}

/// The typed family key for the artist page used by the provider tests.
ArtistDetailKey _artistKey() => (id: _artistId, params: null);
