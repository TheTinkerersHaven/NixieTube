// What the interface shows about downloaded audio, and the little it can ask
// the cache to do.
//
// The cache itself is a player concern and knows nothing about widgets; this
// is the seam between them. It republishes the cache's revision counter as
// `notifyListeners`, so a row can watch one track's download and repaint as
// its bytes land, and it answers the three questions a row asks: is this
// track here, is it arriving, and how far has it got.

import 'package:flutter/foundation.dart' show ChangeNotifier;
import 'package:nixietube/core/player/audio_cache.dart';

/// Download state for the interface, over the app's [AudioCache].
class Downloads extends ChangeNotifier {
  /// Watches the cache so every change to a download repaints the
  /// listeners.
  Downloads(this._cache) {
    _cache.revision.addListener(_onRevision);
  }

  final AudioCache _cache;

  /// Whether the cache is on. Off means nothing is downloaded, nothing is
  /// offered, and the stored files are left alone until it is turned on.
  bool get enabled => _cache.enabled;

  /// Whether the whole track is on disk, without touching it.
  bool isCached(String videoId) => _cache.isCached(videoId);

  /// Whether a download is running for the track.
  bool isDownloading(String videoId) => _cache.isDownloading(videoId);

  /// Bytes received and the size being headed for (0 while unknown), or null
  /// when nothing is downloading.
  ({int received, int total})? progressOf(String videoId) =>
      _cache.progressOf(videoId);

  /// What the cache holds: whole tracks and the bytes they take.
  ({int count, int bytes}) usage() => _cache.usage();

  /// Downloads [videoId] for good, beyond the rows kept ahead of the queue.
  Future<void> download(String videoId) => _cache.download(videoId);

  /// Drops the stored copy of [videoId].
  void remove(String videoId) => _cache.removeDownload(videoId);

  /// Drops every stored track.
  Future<void> clear() => _cache.clear();

  @override
  void dispose() {
    _cache.revision.removeListener(_onRevision);
    super.dispose();
  }

  void _onRevision() => notifyListeners();
}
