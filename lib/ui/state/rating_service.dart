// Rating state for the NixieTube app.
//
// Owns the local rating cache, the liked-id set and the stamping of
// known like-state onto tracks, shelves and search sections.

import 'dart:async';

import 'package:nixietube/core/models/models.dart';

/// The part of [RatingService] a UI reader needs: the status of each id it
/// knows, with the local like list and explicit ratings already resolved.
///
/// The map is immutable, so a listener can keep it as its own state without
/// copying on every read.
class RatingsSnapshot {
  /// Builds an immutable snapshot from [ratings].
  const RatingsSnapshot(this.ratings);

  /// Known rating per video id, including likes from [RatingService]'s liked
  /// list and explicit ratings from its cache.
  final Map<String, RatingStatus> ratings;
}

/// Reports whether [videoId] belongs to the signed-in liked tracks.
typedef LikesTrack = bool Function(String videoId);

/// Local rating state: the rating cache, the liked ids and the
/// stamping helpers that paint known like-state onto rows.
class RatingService {
  /// Creates a rating service. [likesTrack] reports whether a video is
  /// part of the signed-in liked tracks.
  RatingService({required this.likesTrack});

  /// Reports whether a video belongs to the signed-in liked tracks.
  final LikesTrack likesTrack;
  final Map<String, RatingStatus> _ratingCache = {};
  Set<String> _likedIds = {};

  /// Emits an immutable snapshot whenever the local rating state changes.
  ///
  /// The service is the single source for like-state, but views built before
  /// this pilot still read it directly. Riverpod consumers can watch
  /// [changes] instead of asking for the whole state after every write.
  final StreamController<RatingsSnapshot> _changes =
      StreamController<RatingsSnapshot>.broadcast();

  /// A snapshot of the local rating state, emitted on every change.
  Stream<RatingsSnapshot> get changes => _changes.stream;

  /// A snapshot of the current local rating state.
  RatingsSnapshot get snapshot => RatingsSnapshot(_currentRatingsMap());

  /// The known liked ids.
  Set<String> get likedIds => _likedIds;

  /// Closes the change stream when the owning state is disposed.
  void dispose() => _changes.close();

  /// The like-status of [videoId] from the liked ids and liked tracks,
  /// or null when the video is not known as liked.
  RatingStatus? likedStatus(String videoId) {
    if (_likedIds.contains(videoId) || likesTrack(videoId)) {
      return RatingStatus.like;
    }

    return null;
  }

  /// The known rating for [videoId]: the cache wins over the liked
  /// state, or null when nothing is known.
  RatingStatus? knownRating(String videoId) =>
      _ratingCache[videoId] ?? likedStatus(videoId);

  /// The cached rating for [videoId], or null when not cached.
  RatingStatus? cachedRating(String videoId) => _ratingCache[videoId];

  /// Records the rating for [videoId] in the cache.
  void setCachedRating(String videoId, RatingStatus rating) {
    _ratingCache[videoId] = rating;
    _emit();
  }

  /// Records a batch of ratings in the cache.
  void setCachedRatings(Map<String, RatingStatus> ratings) {
    _ratingCache.addAll(ratings);
    _emit();
  }

  /// Empties the rating cache.
  void clearCachedRatings() {
    _ratingCache.clear();
    _emit();
  }

  /// Replaces the known liked ids.
  void setLikedIds(Set<String> ids) {
    _likedIds = ids;
    _emit();
  }

  /// Adds [videoId] to the known liked ids.
  void addLikedId(String videoId) {
    _likedIds.add(videoId);
    _emit();
  }

  /// Removes [videoId] from the known liked ids.
  void removeLikedId(String videoId) {
    _likedIds.remove(videoId);
    _emit();
  }

  /// Whether [videoId] is known as liked.
  bool isLiked(String videoId) => likedStatus(videoId) == RatingStatus.like;

  /// Whether a network-fetched rating may be applied.
  ///
  /// Logged-out InnerTube reads confidently report INDIFFERENT for liked
  /// songs; those must never clobber locally known LIKE state. Explicit
  /// LIKE/DISLIKE always applies (it requires a real session).
  bool trustNetworkRating(String videoId, RatingStatus fetched) {
    if (fetched == RatingStatus.like || fetched == RatingStatus.dislike) {
      return true;
    }
    if (fetched != RatingStatus.indifferent) return false;

    return knownRating(videoId) != RatingStatus.like;
  }

  /// Applies locally known like-state onto [track].
  ///
  /// Explicit cache entries always win, so unlikes/relikes repaint
  /// correctly even when the track object predates them.
  Track stampKnownRating(Track track) {
    final known = knownRating(track.videoId);
    if (known == null || known == track.rating) return track;

    return track.copyWith(rating: known);
  }

  /// Maps [stampKnownRating] over a track list.
  List<Track> stampKnownRatings(List<Track> tracks) =>
      tracks.map(stampKnownRating).toList();

  /// Maps [stampKnownRating] over the song items of every shelf.
  List<Shelf> stampShelves(List<Shelf> shelves) => [
    for (final shelf in shelves)
      Shelf(
        shelf.title,
        [
          for (final item in shelf.items)
            if (item is SongItem)
              SongItem(stampKnownRating(item.track))
            else
              item,
        ],
        continuation: shelf.continuation,
      ),
  ];

  /// Maps [stampKnownRating] over the song items of search sections.
  Map<String, List<ShelfItem>> stampSearchSections(
    Map<String, List<ShelfItem>> sections,
  ) {
    return sections.map(
      (key, items) => MapEntry(
        key,
        items
            .map(
              (item) => item is SongItem
                  ? SongItem(stampKnownRating(item.track))
                  : item,
            )
            .toList(),
      ),
    );
  }

  Map<String, RatingStatus> _currentRatingsMap() {
    final ratings = Map<String, RatingStatus>.of(_ratingCache);
    for (final id in _likedIds) {
      ratings[id] = RatingStatus.like;
    }

    return ratings;
  }

  void _emit() {
    if (!_changes.isClosed) _changes.add(snapshot);
  }
}
