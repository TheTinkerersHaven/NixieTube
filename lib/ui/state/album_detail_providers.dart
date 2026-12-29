// Album page ownership: a small repository for the catalogue response and
// Riverpod providers for the open page and the rating snapshot it displays.
//
// The repository owns the 16-entry cache and the request coalescing. The
// page provider owns loading and refresh state for one open album. Neither
// knows about the other's lifecycle, so a page can be closed while the
// repository keeps the response for the next visit.

import 'dart:async' show unawaited;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:nixietube/core/innertube/inner_tube.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/ui/state/app_state_provider.dart';
import 'package:nixietube/ui/state/rating_service.dart';
import 'package:nixietube/ui/state/service_providers.dart'
    show innerTubeProvider;

/// Cached album responses, keyed by album browse id.
///
/// The repository is deliberately free of Flutter and Riverpod types: a
/// later storage backend can replace the map behind it without changing the
/// page provider or its callers.
class AlbumDetailRepository {
  /// Creates a repository that loads albums through [loader], or through
  /// [tube] when no loader is supplied.
  AlbumDetailRepository({
    required InnerTube tube,
    Future<AlbumDetail?> Function(String id)? loader,
  }) : _loader = loader ?? tube.album;

  /// The maximum number of album responses held in memory.
  static const int cap = 16;

  final Future<AlbumDetail?> Function(String id) _loader;

  /// Album responses still held in memory, oldest insertion first.
  final Map<String, AlbumDetail> _cache = {};

  /// In-flight loads, shared by every provider that asks for the same album
  /// so opening two pages at once cannot issue two requests.
  final Map<String, Future<AlbumDetail?>> _inFlight = {};

  /// The cached album for [id], or null when it is not held or is null.
  AlbumDetail? cached(String id) => _cache[id];

  /// Loads [id], returning the cache when it holds one unless [force] is
  /// set. Concurrent callers share one request.
  Future<AlbumDetail?> load(String id, {bool force = false}) {
    if (!force) {
      final cached = _cache[id];
      if (cached != null) return Future<AlbumDetail?>.value(cached);
    }

    final inFlight = _inFlight[id];
    if (inFlight != null) return inFlight;

    final future = _loader(id);
    _inFlight[id] = future;
    unawaited(
      future.then(
        (album) {
          if (album != null) _remember(id, album);
          _finish(id, future);
        },
        onError: (Object error, StackTrace stackTrace) {
          _finish(id, future);
        },
      ),
    );

    return future;
  }

  void _finish(String id, Future<AlbumDetail?> future) {
    final pending = _inFlight.remove(id);
    if (identical(pending, future)) unawaited(pending);
  }

  void _remember(String id, AlbumDetail album) {
    _cache.remove(id);
    _cache[id] = album;
    while (_cache.length > cap) {
      _cache.remove(_cache.keys.first);
    }
  }
}

/// The application's repository; tests override it with a scripted loader.
final albumDetailRepositoryProvider = Provider<AlbumDetailRepository>(
  (ref) => AlbumDetailRepository(tube: ref.watch(innerTubeProvider)),
);

/// The rating service the app owns, shared with the app state.
final ratingsServiceProvider = Provider<RatingService>(
  (ref) => ref.read(appStateProvider.notifier).rating,
);

/// An immutable rating snapshot, refreshed whenever [RatingService] changes.
class RatingsSnapshotNotifier extends Notifier<RatingsSnapshot> {
  @override
  RatingsSnapshot build() {
    final service = ref.watch(ratingsServiceProvider);
    final subscription = service.changes.listen((snapshot) => state = snapshot);
    ref.onDispose(subscription.cancel);

    return service.snapshot;
  }
}

/// The current like-state, rebuilt when the service changes.
final ratingsSnapshotProvider =
    NotifierProvider<RatingsSnapshotNotifier, RatingsSnapshot>(
      RatingsSnapshotNotifier.new,
    );

/// The open album page's load state, keyed by album browse id.
///
/// The provider is page-scoped: it leaves when the page goes, and the
/// repository keeps the response for the next visit.
final albumDetailProvider = AsyncNotifierProvider.autoDispose
    .family<AlbumDetailNotifier, AlbumDetail?, String>(
      AlbumDetailNotifier.new,
    );

/// Loads one album from the repository and exposes it as [AsyncValue].
class AlbumDetailNotifier extends AsyncNotifier<AlbumDetail?> {
  /// Creates a notifier for [id].
  AlbumDetailNotifier(this.id);

  /// The album browse id this page loads.
  final String id;

  int _refreshGen = 0;

  @override
  Future<AlbumDetail?> build() {
    final repository = ref.watch(albumDetailRepositoryProvider);
    final cached = repository.cached(id);
    if (cached != null) return Future<AlbumDetail?>.value(cached);

    return repository.load(id);
  }

  /// Reloads the album from the catalogue, bypassing the cache.
  Future<void> refresh() async {
    final gen = ++_refreshGen;
    state = const AsyncLoading<AlbumDetail?>();
    final next = await AsyncValue.guard(
      () => ref.read(albumDetailRepositoryProvider).load(id, force: true),
    );
    if (!ref.mounted || gen != _refreshGen) return;
    state = next;
  }
}

/// Applies a snapshot’s like-state to [tracks], preserving every other field.
List<Track> stampAlbumTracks(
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
