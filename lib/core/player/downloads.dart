// What the interface shows about downloaded audio, and the little it can ask
// the cache to do.
//
// The cache itself is a player concern and knows nothing about widgets; this
// is the seam between them. It republishes the cache's revision counter as
// `notifyListeners`, so a row can watch one track's download and repaint as
// its bytes land, and it answers the three questions a row asks: is this
// track downloaded, is the user's download arriving, and how far has it got.
//
// A copy the playback cache holds without being asked is not a download: the
// queue fills itself ahead of the music, and a row claiming that as saved
// would hide the Download entry on a song nobody chose to keep.

import 'package:flutter/foundation.dart' show ChangeNotifier;
import 'package:nixietube/core/models/models.dart' show Track;
import 'package:nixietube/core/player/audio_cache.dart';

/// One durable download, as the cache lists it: the id, the bytes on disk and
/// the track info saved beside it (null for a file stored before that was
/// recorded).
typedef StoredDownload = ({
  String videoId,
  int bytes,
  Map<String, dynamic>? track,
});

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

  /// Whether the track is kept: a download the user asked for, not a copy
  /// the playback cache holds for the queue. Only a kept one is offered for
  /// removal, and only it counts as saved offline.
  bool isDownloaded(String videoId) => _cache.isDownloaded(videoId);

  /// Whether a download the user asked for is running for the track. The
  /// automatic one the queue starts is not reported.
  bool isDownloading(String videoId) => _cache.isKeeping(videoId);

  /// Bytes received and the size being headed for (0 while unknown), or null
  /// when nothing is downloading.
  ({int received, int total})? progressOf(String videoId) =>
      _cache.progressOf(videoId);

  /// How much of the running download has arrived, from 0 to 1. HLS uses
  /// completed playlist parts when the manifest names no overall byte size.
  double? fractionOf(String videoId) => _cache.fractionOf(videoId);

  /// What the cache holds: whole tracks and the bytes they take.
  ({int count, int bytes}) usage() => _cache.usage();

  /// Downloads [track] for good, keeping the info the manager lists it by.
  Future<void> download(Track track) =>
      _cache.download(track.videoId, keep: true, info: track.toJson());

  /// Fetches [videoId] again, replacing its stored file. [info] is saved
  /// beside it again, so a re-download keeps the name the manager shows.
  Future<void> redownload(String videoId, {Map<String, dynamic>? info}) {
    _cache.removeDownload(videoId);

    return _cache.download(videoId, keep: true, info: info);
  }

  /// The durable downloads, newest first: id, bytes and saved track info.
  List<StoredDownload> downloaded() => _cache.downloadedTracks();

  /// Saves [lyrics] beside [videoId]'s kept download, so the words are there
  /// with no network.
  Future<void> saveLyrics(String videoId, Map<String, Object?> lyrics) =>
      _cache.saveLyrics(videoId, lyrics);

  /// The lyrics stored with [videoId]'s download, or null.
  Map<String, dynamic>? lyricsOf(String videoId) => _cache.readLyrics(videoId);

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
