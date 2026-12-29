// Artist and playlist detail ownership.
//
// The repositories own the catalogue responses and their page caches. The
// providers own the open page's loading and refresh state. Like state stays
// a separate snapshot that the screen combines at render time, so a rating
// never rewrites a cached catalogue page.

import 'dart:async' show unawaited;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:nixietube/core/innertube/account_library.dart';
import 'package:nixietube/core/innertube/inner_tube.dart';
import 'package:nixietube/core/innertube/metadata.dart'
    show hasGenericReleaseArtist;
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/ui/app_state.dart' show likedPlaylistId;
import 'package:nixietube/ui/state/app_state_provider.dart';
import 'package:nixietube/ui/state/rating_service.dart';
import 'package:nixietube/ui/state/service_providers.dart'
    show innerTubeProvider;

/// Loads an artist and backfills its top songs from the artist's songs
/// playlist when that playlist is available.
class ArtistDetailRepository {
  /// Creates a repository over [tube], or with a test [loader].
  ArtistDetailRepository({
    required InnerTube tube,
    Future<ArtistDetail?> Function(String id, String? params)? loader,
  }) : _loader = loader ?? ((id, params) => _load(tube, id, params));

  /// The maximum number of artist responses held in memory.
  static const int cap = 16;

  /// The maximum number of top songs merged from the songs playlist.
  static const int artistTopSongsCap = 15;

  final Future<ArtistDetail?> Function(String id, String? params) _loader;

  final Map<String, ArtistDetail> _cache = {};
  final Map<String, Future<ArtistDetail?>> _inFlight = {};

  /// The cached artist for [id], or null when it is not held.
  ArtistDetail? cached(String id, String? params) => _cache[_key(id, params)];

  /// Loads [id], returning the cache when it holds one unless [force] is
  /// set. Concurrent callers share one request.
  Future<ArtistDetail?> load(String id, String? params, {bool force = false}) {
    final key = _key(id, params);
    if (!force) {
      final cached = _cache[key];
      if (cached != null) return Future<ArtistDetail?>.value(cached);
    }

    final inFlight = _inFlight[key];
    if (inFlight != null) return inFlight;

    final future = _loader(id, params);
    _inFlight[key] = future;
    unawaited(
      future.then(
        (artist) {
          if (artist != null) _remember(key, artist);
          _finish(key, future);
        },
        onError: (Object error, StackTrace stackTrace) {
          _finish(key, future);
        },
      ),
    );

    return future;
  }

  String _key(String id, String? params) => '$id|$params';

  void _finish(String key, Future<ArtistDetail?> future) {
    final pending = _inFlight.remove(key);
    if (identical(pending, future)) unawaited(pending);
  }

  void _remember(String key, ArtistDetail artist) {
    _cache.remove(key);
    _cache[key] = artist;
    while (_cache.length > cap) {
      _cache.remove(_cache.keys.first);
    }
  }

  static Future<ArtistDetail?> _load(
    InnerTube tube,
    String id,
    String? params,
  ) async {
    final artist = await tube.artist(id);
    if (artist == null) return null;
    final songsPlaylistId = artist.songsPlaylistId;
    if (songsPlaylistId == null) return artist;

    try {
      final full = await tube.playlist(
        songsPlaylistId,
        params: artist.songsPlaylistParams,
      );
      if (full == null) return artist;
      final merged = _mergeTopSongs(artist.topSongs, full.tracks);

      return merged == artist.topSongs
          ? artist
          : artist.copyWith(topSongs: merged);
    } on Object catch (_) {
      return artist;
    }
  }

  static List<Track> _mergeTopSongs(List<Track> topSongs, List<Track> full) {
    final merged = List<Track>.of(topSongs);
    var changed = false;
    for (final track in full) {
      final index = merged.indexWhere(
        (e) => e.videoId == track.videoId,
      );
      if (index >= 0 && index < merged.length) {
        final existing = merged[index];
        if (existing.videoId == track.videoId ||
            existing.title == track.title) {
          final enriched = existing.copyWith(
            durationSec: existing.durationSec > 0
                ? existing.durationSec
                : track.durationSec,
            views: existing.views.trim().isNotEmpty
                ? existing.views
                : track.views,
          );
          if (enriched != existing) {
            merged[index] = enriched;
            changed = true;
          }
        }
      } else if (merged.length < artistTopSongsCap) {
        merged.add(track);
        changed = true;
      }

      if (merged.length >= artistTopSongsCap) break;
    }

    return changed ? merged : topSongs;
  }
}

/// Loads playlist pages, including the liked-songs page supplied by the
/// app's library. It does not decide editability: the page and the account
/// library do that.
class PlaylistDetailRepository {
  /// Creates a repository over [tube] and [library], with [likedDetail]
  /// supplying the liked page and [playlistRow] resolving account playlist
  /// metadata. A test may pass [loader] instead.
  PlaylistDetailRepository({
    required InnerTube tube,
    required AccountLibrary library,
    required Future<PlaylistDetail> Function() likedDetail,
    required AccountPlaylist? Function(String id) playlistRow,
    Future<PlaylistDetail?> Function(BrowseItem item)? loader,
  }) : _loader = loader ?? _loaderFor(tube, library, likedDetail, playlistRow);

  /// The maximum number of playlist responses held in memory.
  static const int cap = 16;

  final Future<PlaylistDetail?> Function(BrowseItem item) _loader;

  final Map<String, PlaylistDetail> _cache = {};
  final Map<String, Future<PlaylistDetail?>> _inFlight = {};

  /// The cached playlist for [item], or null when it is not held.
  PlaylistDetail? cached(BrowseItem item) => _cache[_key(item)];

  /// Loads [item], returning the cache when it holds one unless [force] is
  /// set. Concurrent callers share one request.
  ///
  /// The liked list is a view of the library's in-memory list rather than a
  /// catalogue response, so it is always read fresh: a like made while its
  /// page was closed must not be answered by an old cached snapshot.
  Future<PlaylistDetail?> load(BrowseItem item, {bool force = false}) {
    final key = _key(item);
    final isLiked = playlistIdFrom(item.browseId) == likedPlaylistId;
    if (!force && !isLiked) {
      final cached = _cache[key];
      if (cached != null) return Future<PlaylistDetail?>.value(cached);
    }

    final inFlight = _inFlight[key];
    if (inFlight != null) return inFlight;

    final future = _loader(item);
    _inFlight[key] = future;
    unawaited(
      future.then(
        (detail) {
          if (detail != null && !isLiked) _remember(key, detail);
          _finish(key, future);
        },
        onError: (Object error, StackTrace stackTrace) {
          _finish(key, future);
        },
      ),
    );

    return future;
  }

  String _key(BrowseItem item) => '${item.browseId}|${item.browseParams ?? ''}';

  void _finish(String key, Future<PlaylistDetail?> future) {
    final pending = _inFlight.remove(key);
    if (identical(pending, future)) unawaited(pending);
  }

  void _remember(String key, PlaylistDetail detail) {
    _cache.remove(key);
    _cache[key] = detail;
    while (_cache.length > cap) {
      _cache.remove(_cache.keys.first);
    }
  }

  static Future<PlaylistDetail?> Function(BrowseItem) _loaderFor(
    InnerTube tube,
    AccountLibrary library,
    Future<PlaylistDetail> Function() likedDetail,
    AccountPlaylist? Function(String id) playlistRow,
  ) {
    return (item) =>
        _defaultLoader(tube, library, likedDetail, playlistRow, item);
  }

  static Future<PlaylistDetail?> _defaultLoader(
    InnerTube tube,
    AccountLibrary library,
    Future<PlaylistDetail> Function() likedDetail,
    AccountPlaylist? Function(String id) playlistRow,
    BrowseItem item,
  ) async {
    final id = playlistIdFrom(item.browseId);
    if (id == likedPlaylistId) return likedDetail();

    PlaylistDetail? page;
    Object? failure;
    try {
      page = await tube.playlist(
        id.startsWith('PL') ? 'VL$id' : id,
        params: item.browseParams,
      );
    } on Object catch (error) {
      failure = error;
    }

    var tracks = page?.tracks ?? const <Track>[];
    if (tracks.isEmpty) {
      try {
        tracks = await library.playlistTracks(id);
      } on Object catch (_) {}
    }
    if (tracks.isNotEmpty) tracks = await _enrich(tube, tracks);

    if (page == null && tracks.isEmpty && failure != null) throw failure;

    final row = playlistRow(id);
    final pageDetail = page;
    final title = pageDetail?.title.trim() ?? '';
    final subtitle = pageDetail?.subtitle.trim() ?? '';

    return PlaylistDetail(
      title: title.isNotEmpty ? title : item.title,
      subtitle: subtitle.isNotEmpty ? subtitle : item.subtitle,
      thumbnails: pageDetail?.thumbnails ?? item.thumbnails,
      id: id,
      editable: pageDetail?.editable ?? row != null,
      tracks: tracks,
      author:
          pageDetail?.author ??
          (row == null || row.owner.isEmpty
              ? null
              : ArtistRef(
                  row.owner,
                  browseId: row.ownerId.isEmpty ? null : row.ownerId,
                )),
    );
  }

  static Future<List<Track>> _enrich(
    InnerTube tube,
    List<Track> tracks,
  ) async {
    final sparse = tracks
        .where((t) => t.artists.isEmpty || hasGenericReleaseArtist(t))
        .toList();
    if (sparse.isEmpty) return tracks;

    try {
      final enriched = await tube.enrichTracks(sparse);
      final byId = {for (final track in enriched) track.videoId: track};

      return tracks.map((t) => byId[t.videoId] ?? t).toList();
    } on Object catch (_) {
      return tracks;
    }
  }
}

/// The artist repository the page provider reads; tests override it with a
/// scripted loader.
final artistDetailRepositoryProvider = Provider<ArtistDetailRepository>(
  (ref) => ArtistDetailRepository(tube: ref.watch(innerTubeProvider)),
);

/// The playlist repository the page provider reads; tests override it with a
/// scripted loader.
final playlistDetailRepositoryProvider = Provider<PlaylistDetailRepository>(
  (ref) {
    final state = ref.read(appStateProvider.notifier);

    return PlaylistDetailRepository(
      tube: ref.watch(innerTubeProvider),
      library: state.api,
      likedDetail: state.likedPlaylistDetail,
      playlistRow: state.playlistRow,
    );
  },
);

/// The open artist page, keyed by the browse target.
final artistDetailProvider = AsyncNotifierProvider.autoDispose
    .family<ArtistDetailNotifier, ArtistDetail?, ArtistDetailKey>(
      ArtistDetailNotifier.new,
    );

/// The key for an artist page: its id and any browse params.
typedef ArtistDetailKey = ({String id, String? params});

/// Loads one artist from the repository and exposes it as [AsyncValue].
class ArtistDetailNotifier extends AsyncNotifier<ArtistDetail?> {
  /// Creates a notifier for [key].
  ArtistDetailNotifier(this.key);

  /// The browse target this page loads.
  final ArtistDetailKey key;

  int _refreshGen = 0;

  @override
  Future<ArtistDetail?> build() {
    final repository = ref.watch(artistDetailRepositoryProvider);

    return repository.load(key.id, key.params);
  }

  /// Reloads the artist, bypassing the cache.
  Future<void> refresh() async {
    final gen = ++_refreshGen;
    state = const AsyncLoading<ArtistDetail?>();
    final next = await AsyncValue.guard(
      () => ref
          .read(artistDetailRepositoryProvider)
          .load(key.id, key.params, force: true),
    );
    if (!ref.mounted || gen != _refreshGen) return;
    state = next;
  }
}

/// The open playlist page, keyed by the browse item.
final playlistDetailProvider = AsyncNotifierProvider.autoDispose
    .family<PlaylistDetailNotifier, PlaylistDetail?, BrowseItem>(
      PlaylistDetailNotifier.new,
    );

/// Loads one playlist from the repository and exposes it as [AsyncValue].
class PlaylistDetailNotifier extends AsyncNotifier<PlaylistDetail?> {
  /// Creates a notifier for [item].
  PlaylistDetailNotifier(this.item);

  /// The browse item this page loads.
  final BrowseItem item;

  int _refreshGen = 0;

  @override
  Future<PlaylistDetail?> build() {
    final repository = ref.watch(playlistDetailRepositoryProvider);

    return repository.load(item);
  }

  /// Reloads the playlist, bypassing the cache.
  Future<void> refresh() async {
    final gen = ++_refreshGen;
    state = const AsyncLoading<PlaylistDetail?>();
    final next = await AsyncValue.guard(
      () => ref.read(playlistDetailRepositoryProvider).load(item, force: true),
    );
    if (!ref.mounted || gen != _refreshGen) return;
    state = next;
  }
}

/// The raw `PL…` id behind a playlist browse id (`VLPL…`).
String playlistIdFrom(String browseId) {
  final id = browseId.trim();

  return id.length > 2 && id.startsWith('VL') ? id.substring(2) : id;
}

/// Applies a rating snapshot to every track in [tracks].
List<Track> stampTracks(
  List<Track> tracks,
  RatingsSnapshot? snapshot,
) {
  if (snapshot == null) return tracks;

  return [
    for (final track in tracks)
      switch (snapshot.ratings[track.videoId]) {
        null || RatingStatus.unknown => track,
        final rating => track.copyWith(rating: rating),
      },
  ];
}
