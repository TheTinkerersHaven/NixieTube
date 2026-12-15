// On-disk cache for playable audio.
//
// Two sources feed it, and both matter for a flaky connection:
//
// * a full download of the tracks queued after the current one, asked for
//   when playback starts, so `next` works with no network at all;
// * a capture of whatever the loopback proxy streams for the track being
//   played, so listening to a song once stores it without downloading it
//   a second time.
//
// A track is only ever served back once its file is complete: a partial
// file is a `.part` and stays invisible to playback. Files are evicted
// oldest-first past a size cap, which the captures and downloads refresh
// on use, so what survives is what the queue is about to play.

import 'dart:async';
import 'dart:convert' show jsonDecode, jsonEncode;
import 'dart:io';
import 'dart:math' show min;

import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:nixietube/sys/log.dart';
import 'package:nixietube/sys/paths.dart';

const _log = TaggedLog('cache');

/// One in-flight capture of a proxied playback stream.
class CacheCapture {
  CacheCapture._(this._cache, this._part, this._sink, this._total);

  final AudioCache _cache;
  final File _part;
  final IOSink _sink;
  final int? _total;
  bool _closed = false;

  /// Appends bytes as they are relayed to the engine.
  void add(List<int> chunk) {
    if (_closed) return;
    try {
      _sink.add(chunk);
    } on Object catch (_) {}
  }

  /// Promotes the file to a cache hit when the whole track went through.
  ///
  /// A partial one is kept: the bytes it holds are exactly what a seek
  /// back inside the track needs, and dropping them is what made every
  /// backward seek wait for the network again. It is dropped when the
  /// next track takes over (see [AudioCache.dropCapturesExcept]).
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    try {
      await _sink.flush();
      await _sink.close();
    } on Object catch (_) {}
    // Released only now, after the sink is shut: a download for the same
    // track starting in between would otherwise open the same `.part`
    // while this sink is still flushing into it.
    _cache._capturing.remove(_part.path);
    final total = _total;
    try {
      final length = await _part.length();
      if (total != null && total > 0 && length == total) {
        await _cache._promote(_part);
      }
    } on Object catch (error) {
      _log.d('capture close failed: $error');
    }
  }
}

/// Downloads and serves the audio of tracks that have already been played
/// or are about to be.
class AudioCache {
  /// Creates the cache around `resolveUrl`, with `isEnabled`, `dirPath`,
  /// `downloadsDirPath` and `maxBytes` overridable for tests and for a host
  /// that keeps its own files.
  AudioCache({
    required this.resolveUrl,
    this.isEnabled,
    this.dirPath,
    this.downloadsDirPath,
    this.maxBytes,
  });

  /// Resolves a raw (unproxied) media URL for `videoId`, under a fresh
  /// visitor so the download is not sharing the playback URL's budget.
  final Future<String?> Function(String videoId) resolveUrl;

  /// Size cap; the oldest files go first once it is exceeded. A
  /// callback rather than a number because the setting can move while
  /// the app runs. Null means [defaultMaxBytes].
  final int Function()? maxBytes;

  /// The ceiling the cache falls back on when `maxBytes` is not given: 2 GiB.
  static const defaultMaxBytes = _defaultMaxMebibytes * 1024 * 1024;

  /// Whether caching is on, consulted per call: the setting can flip at
  /// runtime from Settings.
  final bool Function()? isEnabled;

  /// Where the files live. Defaults to `audio` under the app cache dir.
  final String? dirPath;

  /// Where explicit downloads live: the persistent root, which no cache
  /// cleaner or size trim touches. Defaults to [dirPath], so a host with one
  /// directory (the tests) keeps behaving as before.
  final String? downloadsDirPath;

  /// Bumps whenever a download starts, advances, finishes or is dropped, so
  /// the interface can follow what is happening without polling the disk.
  final ValueNotifier<int> revision = ValueNotifier(0);

  /// Paths with a capture open. The capture file is a contiguous run
  /// from byte 0, so a second writer would interleave into it: a seek
  /// that lands on the same offset as an in-flight request gets no
  /// capture rather than two.
  final Set<String> _capturing = {};

  /// [defaultMaxBytes] in mebibytes, so the cap reads as the 2 GiB it is.
  static const _defaultMaxMebibytes = 2048;

  static const _extension = '.audio';

  /// Extension of an in-progress file; never served.
  static const _partial = '.part';

  /// Suffix of the track info saved beside a kept download, so the manager
  /// can name it after a restart.
  static const _infoSuffix = '.json';

  /// Suffix of the lyrics saved beside a kept download, so a downloaded song
  /// keeps its words with no network.
  static const _lyricsSuffix = '.lyrics.json';

  /// Bytes per upstream request, in kibibytes: about half a megabyte. The
  /// per-URL budget on the stricter media URLs is about a megabyte, so a
  /// half-megabyte chunk leaves room for the request that follows it.
  static const _chunkKib = 512;

  /// Bytes per upstream request: [_chunkKib] turned into a byte count.
  static const _chunkSize = _chunkKib * 1024;

  /// How many times one download may re-resolve its URL before giving up.
  static const _maxResolves = 6;

  /// Video ids with a download running, so a capture does not fight one
  /// for the same file.
  final Set<String> _downloading = {};

  /// Longest gap between two bytes of a download before the socket is
  /// treated as dead, so one stalled connection cannot pin a chunk loop
  /// (and its `.part` file) open for the rest of the session.
  static const _readIdleTimeout = Duration(seconds: 20);

  /// Partials this run wrote bytes into, so a seek is only ever answered
  /// from what this session already pulled down — never from a leftover
  /// of an earlier one, which a different bitrate could have produced.
  final Set<String> _written = {};

  /// Active downloads and whether each is one the user asked for, so asking
  /// twice for the same track is free and a keep request can wait for an
  /// automatic download already on the wire.
  final Map<String, ({Future<void> done, bool keep})> _active = {};

  /// Tracks whose running download is a kept one. An automatic download is
  /// the cache filling itself, and the interface is not told about it.
  final Set<String> _keptDownloading = {};

  /// Bytes on disk per track with a download running, and the size it is
  /// heading for. The interface reads this through [progressOf].
  final Map<String, ({int received, int total})> _progress = {};

  /// The client every download goes through, opened on the first one.
  ///
  /// One client rather than one per track: `next` is prefetched while the
  /// current track plays, so a fresh client per download meant a fresh TCP
  /// and TLS handshake per track — a queue of songs off the same edge should
  /// never pay that twice. Idle sockets close themselves
  /// (`HttpClient.idleTimeout`), so a paused app holds none.
  HttpClient? _client;

  /// Whether caching is on. Consulted per call: the setting can flip at
  /// runtime from Settings.
  bool get enabled => isEnabled?.call() ?? true;

  /// How far the download running for [videoId] has got: bytes received and
  /// the size it is heading for (0 while the size is still unknown). Null
  /// when nothing is downloading for it.
  ({int received, int total})? progressOf(String videoId) => _progress[videoId];

  /// Whether a download is running for [videoId], automatic or asked for.
  bool isDownloading(String videoId) => _downloading.contains(videoId);

  /// Whether a download the user asked for is running for [videoId]. An
  /// automatic one is not reported: it is the cache filling itself, and a
  /// row that showed it would claim a download nobody made.
  bool isKeeping(String videoId) => _keptDownloading.contains(videoId);

  /// Whether [videoId] is kept: a download the user asked for, rather than
  /// a copy the playback cache happens to hold. The interface offers a
  /// download on anything else, and a remove only on this.
  bool isDownloaded(String videoId) {
    if (!enabled || videoId.isEmpty) return false;
    try {
      return File(_downloadPathOf(videoId)).existsSync();
    } on Object catch (_) {
      return false;
    }
  }

  /// Whether the whole track is on disk, without touching it the way
  /// [completeFile] does — a query from the interface must not order the
  /// cache.
  bool isCached(String videoId) {
    if (!enabled || videoId.isEmpty) return false;
    try {
      return File(_downloadPathOf(videoId)).existsSync() ||
          File(_pathOf(videoId)).existsSync();
    } on Object catch (_) {
      return false;
    }
  }

  /// Drops the stored copy of [videoId], downloaded or cached.
  void removeDownload(String videoId) {
    if (videoId.isEmpty) return;
    for (final path in [_downloadPathOf(videoId), _pathOf(videoId)]) {
      try {
        final file = File(path);
        if (file.existsSync()) file.deleteSync();
        final part = File('$path$_partial');
        if (part.existsSync()) part.deleteSync();
        final info = File('$path$_infoSuffix');
        if (info.existsSync()) info.deleteSync();
        final lyrics = File('$path$_lyricsSuffix');
        if (lyrics.existsSync()) lyrics.deleteSync();
        _written.remove(part.path);
      } on Object catch (error) {
        _log.d('remove $videoId failed: $error');
      }
    }
    revision.value++;
  }

  /// The durable downloads, newest first, as the downloads manager lists
  /// them: the id, the bytes the file takes, and the track info saved with
  /// it (null for a file stored before that was recorded).
  List<({String videoId, int bytes, Map<String, dynamic>? track})>
  downloadedTracks() {
    final dir = Directory(_downloadsDirPath());
    if (!dir.existsSync()) return const [];
    final out = <({String videoId, int bytes, Map<String, dynamic>? track})>[];
    final seen = <String>{};
    final modified = <String, DateTime>{};
    try {
      for (final entity in dir.listSync(followLinks: false)) {
        if (entity is! File) continue;
        final name = entity.uri.pathSegments.last;
        if (!name.endsWith(_extension)) continue;
        final videoId = name.substring(0, name.length - _extension.length);
        if (!seen.add(videoId)) continue;
        final stat = entity.statSync();
        if (stat.size <= 0) continue;
        modified[videoId] = stat.modified;
        out.add((
          videoId: videoId,
          bytes: stat.size,
          track: _readTrackInfo(videoId),
        ));
      }
    } on Object catch (error) {
      _log.d('listing downloads failed: $error');
    }
    // Newest download first: the manager reads like a shelf, not a dump.
    out.sort((a, b) {
      final at = modified[a.videoId] ?? DateTime(0);
      final bt = modified[b.videoId] ?? DateTime(0);

      return bt.compareTo(at);
    });

    return out;
  }

  /// Saves [lyrics] beside the kept download of [videoId]: the words travel
  /// with the audio, so a downloaded song has them with no network.
  ///
  /// A track that is not kept is not written for: auto-cached rows come and
  /// go with the queue, and their words would outlive the file.
  Future<void> saveLyrics(
    String videoId,
    Map<String, Object?> lyrics,
  ) async {
    if (!enabled || videoId.isEmpty || !isDownloaded(videoId)) return;
    try {
      await File(
        '${_downloadPathOf(videoId)}$_lyricsSuffix',
      ).writeAsString(jsonEncode(lyrics));
      revision.value++;
    } on Object catch (error) {
      _log.d('saving lyrics for $videoId failed: $error');
    }
  }

  /// The lyrics stored beside the kept download of [videoId], or null when
  /// the song is not downloaded or was kept before words were stored.
  Map<String, dynamic>? readLyrics(String videoId) {
    if (!enabled || videoId.isEmpty) return null;
    try {
      final file = File('${_downloadPathOf(videoId)}$_lyricsSuffix');
      if (!file.existsSync()) return null;
      final decoded = jsonDecode(file.readAsStringSync());

      return decoded is Map<String, dynamic> ? decoded : null;
    } on Object catch (_) {
      return null;
    }
  }

  /// What the cache holds: whole tracks and the bytes they take on disk,
  /// downloaded ones included.
  ({int count, int bytes}) usage() {
    var count = 0;
    var bytes = 0;
    final seen = <String>{};
    for (final path in [_dirPath(), _downloadsDirPath()]) {
      if (!seen.add(path)) continue;
      final dir = Directory(path);
      if (!dir.existsSync()) continue;
      try {
        for (final entity in dir.listSync(followLinks: false)) {
          if (entity is! File) continue;
          final name = entity.uri.pathSegments.last;
          if (!name.endsWith(_extension)) continue;
          final stat = entity.statSync();
          if (stat.size <= 0) continue;
          count++;
          bytes += stat.size;
        }
      } on Object catch (error) {
        _log.d('usage failed: $error');
      }
    }

    return (count: count, bytes: bytes);
  }

  /// Drops every stored track, downloaded or cached.
  Future<void> clear() async {
    final seen = <String>{};
    for (final path in [_dirPath(), _downloadsDirPath()]) {
      if (!seen.add(path)) continue;
      await _clearDir(Directory(path));
    }
    _written.clear();
    revision.value++;
  }

  /// Drops the download client; an in-flight download is cut off with it.
  ///
  /// Downloads re-open the next one on demand, so this only ever costs a
  /// handshake — which is why quitting is the place it belongs.
  void close() {
    _client?.close(force: true);
    _client = null;
  }

  /// Deletes the oldest cached files until the cache fits the cap.
  Future<void> trim() async {
    final cap = maxBytes?.call() ?? defaultMaxBytes;
    final dir = Directory(_dirPath());
    if (!dir.existsSync()) return;
    try {
      final entries = <({File file, DateTime at, int size})>[];
      var total = 0;
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File) continue;
        // A partial capture counts too: it is on the same disk budget
        // and is only worth keeping while its track is the one playing.
        if (_capturing.contains(entity.path)) continue;
        // A download that is still writing must not have its file pulled
        // out from under it: the byte count would never match, the entry
        // would be dropped, and the whole track re-fetched.
        final name = entity.uri.pathSegments.last;
        if (name.endsWith(_partial) &&
            _downloading.contains(_trackOfPartial(name))) {
          continue;
        }
        final stat = await entity.stat();
        total += stat.size;
        entries.add((file: entity, at: stat.modified, size: stat.size));
      }
      if (total <= cap) return;
      entries.sort((a, b) => a.at.compareTo(b.at));
      for (final entry in entries) {
        if (total <= cap) break;
        try {
          await entry.file.delete();
          total -= entry.size;
        } on Object catch (_) {}
      }
    } on Object catch (error) {
      _log.d('trim failed: $error');
    }
  }

  /// Starts capturing a proxied playback stream at [startOffset].
  ///
  /// Returns null when there is nothing worth capturing: caching off, the
  /// track already complete, a download already running for it, or a
  /// request that does not continue where the captured file ends (a seek,
  /// which would leave a hole in the file).
  CacheCapture? beginCapture(String videoId, int startOffset, {int? total}) {
    if (!enabled || videoId.isEmpty) return null;
    if (_downloading.contains(videoId)) return null;
    if (File(_pathOf(videoId)).existsSync() ||
        File(_downloadPathOf(videoId)).existsSync()) {
      return null;
    }
    try {
      final dir = _directory();
      final part = File('${dir.path}/$videoId$_extension$_partial');
      // Already being written by another request: touch nothing.
      if (_capturing.contains(part.path)) return null;
      final captured = part.existsSync() ? part.lengthSync() : 0;
      if (startOffset == 0) {
        if (captured > 0) part.deleteSync();
      } else if (startOffset != captured) {
        return null;
      }
      if (!_capturing.add(part.path)) return null;
      _written.add(part.path);
      try {
        return CacheCapture._(
          this,
          part,
          part.openWrite(mode: FileMode.append),
          total,
        );
      } catch (_) {
        _capturing.remove(part.path);
        rethrow;
      }
    } on Object catch (error) {
      _log.d('capture $videoId unavailable: $error');

      return null;
    }
  }

  /// Downloads [videoId]. Never throws; one download per track at a time,
  /// and a track already stored is not fetched again.
  ///
  /// [keep] stores it in the durable downloads directory instead of the
  /// ordinary cache: the size trim never touches it, which is what a
  /// download the user asked for means. [info] is saved beside a kept
  /// download so the downloads manager can name it after a restart.
  Future<void> download(
    String videoId, {
    bool keep = false,
    Map<String, Object?>? info,
  }) {
    if (!enabled || videoId.isEmpty) return Future.value();
    if (keep ? isDownloaded(videoId) : completeFile(videoId) != null) {
      return Future.value();
    }
    final running = _active[videoId];
    if (running != null) {
      if (running.keep || !keep) return running.done;

      // An automatic download is already bringing this track down: keep what
      // it lands rather than paying for the bytes twice. The entry is
      // replaced, and carries the keep flag, so a second request joins this
      // one instead of starting another.
      final waiting = running.done.then((_) => _keep(videoId, info));
      _active[videoId] = (done: waiting, keep: true);

      return waiting.whenComplete(() => _forgetActive(videoId, waiting));
    }
    final done = keep ? _keep(videoId, info) : _download(videoId, keep: false);
    _active[videoId] = (done: done, keep: keep);

    return done.whenComplete(() => _forgetActive(videoId, done));
  }

  /// The complete stored file for [videoId], or null when there is none:
  /// the durable download first, then the cache entry (touched so a replay
  /// keeps it out of the eviction order).
  File? completeFile(String videoId) {
    if (!enabled || videoId.isEmpty) return null;
    try {
      final downloaded = File(_downloadPathOf(videoId));
      // Never evicted, so it needs no touch.
      if (downloaded.existsSync()) return downloaded;
      final file = File(_pathOf(videoId));
      if (!file.existsSync()) return null;
      file.setLastModifiedSync(DateTime.now());

      return file;
    } on Object catch (_) {
      return null;
    }
  }

  /// The bytes already captured for [videoId], for the proxy to answer a
  /// seek from disk: the in-progress `.part` file and where it ends.
  ///
  /// A capture only ever appends where the previous one stopped, so the
  /// file is a contiguous run from byte 0 and any offset below its
  /// length is already on disk.
  ({File file, int length})? capturedPrefix(String videoId, {int? total}) {
    if (!enabled || videoId.isEmpty) return null;
    if (_downloading.contains(videoId)) return null;
    final file = File('${_dirPath()}/$videoId$_extension$_partial');
    if (!_written.contains(file.path)) return null;
    try {
      if (!file.existsSync()) return null;
      final length = file.lengthSync();
      if (length <= 0) return null;
      // Longer than the stream it would be spliced into: leftovers of a
      // different one, not a prefix of this track.
      if (total != null && total > 0 && length > total) return null;

      return (file: file, length: length);
    } on Object catch (_) {
      return null;
    }
  }

  /// Drops the partial captures of every track but [keepVideoId].
  ///
  /// A partial file is only useful while its track is the one playing,
  /// so the bytes a seek can reuse are the current track's alone. A
  /// capture or a download still writing its file is left alone; its own
  /// close decides what becomes of it.
  void dropCapturesExcept(String keepVideoId) {
    final dir = Directory(_dirPath());
    if (!dir.existsSync()) return;
    final keep = '$keepVideoId$_extension$_partial';
    try {
      for (final entity in dir.listSync(followLinks: false)) {
        if (entity is! File) continue;
        final name = entity.uri.pathSegments.last;
        if (!name.endsWith(_partial) || name == keep) continue;
        if (_capturing.contains(entity.path)) continue;
        if (_downloading.contains(_trackOfPartial(name))) continue;
        try {
          entity.deleteSync();
        } on Object catch (_) {}
      }
    } on Object catch (error) {
      _log.d('capture sweep failed: $error');
    }
  }

  /// The video id a partial file name belongs to.
  static String _trackOfPartial(String name) {
    final base = name.substring(0, name.length - _partial.length);

    return base.endsWith(_extension)
        ? base.substring(0, base.length - _extension.length)
        : base;
  }

  Future<void> _clearDir(Directory dir) async {
    if (!dir.existsSync()) return;
    try {
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File) continue;
        // The same in-flight rule as [trim]: a capture or a download still
        // writing must not have its file deleted from under it.
        if (_capturing.contains(entity.path)) continue;
        final name = entity.uri.pathSegments.last;
        if (name.endsWith(_partial) &&
            _downloading.contains(_trackOfPartial(name))) {
          continue;
        }
        try {
          await entity.delete();
        } on Object catch (_) {}
      }
    } on Object catch (error) {
      _log.d('clear failed: $error');
    }
  }

  String _pathOf(String videoId) => '${_dirPath()}/$videoId$_extension';

  /// Where an explicit download lives: outside the cache, so neither the
  /// size trim nor a cache cleaner can take it.
  String _downloadPathOf(String videoId) =>
      '${_downloadsDirPath()}/$videoId$_extension';

  String _downloadsDirPath() => downloadsDirPath ?? _dirPath();

  /// The track info saved beside a kept download, or null when none was.
  Map<String, dynamic>? _readTrackInfo(String videoId) {
    try {
      final file = File('${_downloadPathOf(videoId)}$_infoSuffix');
      if (!file.existsSync()) return null;
      final decoded = jsonDecode(file.readAsStringSync());

      return decoded is Map<String, dynamic> ? decoded : null;
    } on Object catch (_) {
      return null;
    }
  }

  /// Saves [info] beside a kept download, so the manager can name the track
  /// after a restart. Best effort: the audio is the thing that matters.
  Future<void> _writeTrackInfo(
    String videoId,
    Map<String, Object?> info,
  ) async {
    try {
      await File(
        '${_downloadPathOf(videoId)}$_infoSuffix',
      ).writeAsString(jsonEncode(info));
    } on Object catch (error) {
      _log.d('saving track info for $videoId failed: $error');
    }
  }

  /// Drops [videoId]'s entry only while it still holds [done]: a request
  /// that replaced it must not be forgotten by the one it replaced.
  void _forgetActive(String videoId, Future<void> done) {
    final entry = _active[videoId];
    if (entry != null && identical(entry.done, done)) _active.remove(videoId);
  }

  /// A download the user asked for: a complete copy the playback cache
  /// already holds is moved into the downloads directory rather than
  /// fetched a second time.
  Future<void> _keep(String videoId, Map<String, Object?>? info) async {
    final cached = File(_pathOf(videoId));
    // A capture still flushing this file would be renamed under its sink.
    final capturing = _capturing.contains('${cached.path}$_partial');
    if (cached.existsSync() && !capturing) {
      try {
        _downloadsDirectory();
        await cached.rename(_downloadPathOf(videoId));
        if (info != null) await _writeTrackInfo(videoId, info);
        revision.value++;

        return;
      } on Object catch (error) {
        _log.d('keeping cached $videoId failed: $error');
      }
    }
    await _download(videoId, keep: true, info: info);
  }

  Future<void> _download(
    String videoId, {
    required bool keep,
    Map<String, Object?>? info,
  }) async {
    if (_downloading.contains(videoId)) return;
    _downloading.add(videoId);
    if (keep) _keptDownloading.add(videoId);
    final target = File(keep ? _downloadPathOf(videoId) : _pathOf(videoId));
    final part = File('${target.path}$_partial');
    _progress[videoId] = (received: 0, total: 0);
    revision.value++;
    IOSink? sink;
    try {
      if (keep) {
        _downloadsDirectory();
      } else {
        _directory();
      }
      sink = part.openWrite();
      final client = _downloadClient();
      final String? source = await resolveUrl(videoId);
      if (source == null) {
        await sink.close();
        sink = null;
        try {
          await part.delete();
        } on Object catch (_) {}

        return;
      }
      var total = _lengthOf(source);
      var written = 0;
      var resolves = 1;
      var current = source;
      while (total == null || written < total) {
        final int? end = total == null
            ? null
            : min(written + _chunkSize, total) - 1;
        final response = await _get(client, current, written, end);
        final status = response.statusCode;
        if (status == HttpStatus.forbidden ||
            status == HttpStatus.unauthorized ||
            status == HttpStatus.notFound) {
          await _drain(response);
          if (resolves++ >= _maxResolves) break;
          final fresh = await resolveUrl(videoId);
          if (fresh == null) break;
          current = fresh;
          total ??= _lengthOf(fresh);
          continue;
        }
        if (status != HttpStatus.ok && status != HttpStatus.partialContent) {
          await _drain(response);
          break;
        }
        final type = (response.headers.contentType?.mimeType ?? '').trim();
        if (type == 'application/x-mpegurl' ||
            type == 'application/vnd.apple.mpegurl') {
          await _drain(response);
          break;
        }
        total ??= _totalOf(response);
        var got = 0;
        var first = true;
        await for (final chunk in response.timeout(_readIdleTimeout)) {
          // An HLS stream resolves to a playlist, not to audio: caching
          // one would store a few lines of text as a whole track. The
          // content type is not always set (a proxy, a CDN default of
          // text/plain), so the playlist's own first line decides.
          if (first && _looksLikeManifest(chunk)) break;
          first = false;
          sink.add(chunk);
          got += chunk.length;
        }
        written += got;
        // Reported once per request rather than per socket chunk: a chunk
        // arrives every few kilobytes, and the interface reads the number a
        // few times a second at most.
        _progress[videoId] = (received: written, total: total ?? 0);
        revision.value++;
        // A short read that reports no length is all there is.
        if (got == 0) break;
        if (total == null && status == HttpStatus.ok) break;
      }
      await sink.flush();
      await sink.close();
      sink = null;
      if (total != null && await part.length() == total) {
        await _promote(part);
        // After the file is whole: the manager reads the pair, and an info
        // with no audio beside it would name nothing.
        if (keep && info != null && target.existsSync()) {
          await _writeTrackInfo(videoId, info);
        }
      } else {
        await part.delete();
      }
    } on Object catch (error) {
      _log.d('download $videoId failed: $error');
      try {
        await sink?.close();
      } on Object catch (_) {}
      try {
        await part.delete();
      } on Object catch (_) {}
    } finally {
      _downloading.remove(videoId);
      _keptDownloading.remove(videoId);
      _progress.remove(videoId);
      revision.value++;
    }
  }

  /// Whether [chunk] begins with the HLS playlist tag, `#EXTM3U`.
  static bool _looksLikeManifest(List<int> chunk) {
    const tag = '#EXTM3U';
    if (chunk.length < tag.length) return false;
    for (var i = 0; i < tag.length; i++) {
      if (chunk[i] != tag.codeUnitAt(i)) return false;
    }

    return true;
  }

  String _dirPath() => dirPath ?? '${cacheDirPath()}/audio';

  /// Makes [part] the cache entry for its track and trims the cache.
  Future<void> _promote(File part) async {
    final target = File(
      part.path.substring(0, part.path.length - _partial.length),
    );
    try {
      if (await target.exists()) await target.delete();
      await part.rename(target.path);
    } on Object catch (error) {
      _log.d('promote failed: $error');

      return;
    }
    await trim();
    revision.value++;
  }

  /// The directory, created on demand so a run that never caches leaves
  /// nothing behind.
  Directory _directory() => Directory(_dirPath())..createSync(recursive: true);

  /// The durable downloads directory, created on demand.
  Directory _downloadsDirectory() =>
      Directory(_downloadsDirPath())..createSync(recursive: true);

  HttpClient _downloadClient() {
    final existing = _client;
    if (existing != null) return existing;

    return _client = HttpClient()
      ..autoUncompress = false
      ..connectionTimeout = const Duration(seconds: 20);
  }

  Future<HttpClientResponse> _get(
    HttpClient client,
    String source,
    int start,
    int? end,
  ) async {
    final request = await client.getUrl(Uri.parse(source));
    request.headers.set(
      HttpHeaders.userAgentHeader,
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64)',
    );
    request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
    request.headers.set(
      HttpHeaders.rangeHeader,
      end == null ? 'bytes=$start-' : 'bytes=$start-$end',
    );

    return request.close();
  }

  /// The media URL's own `clen` parameter, which every googlevideo URL
  /// carries; null when the URL does not say.
  static int? _lengthOf(String url) {
    final value = int.tryParse(
      Uri.tryParse(url)?.queryParameters['clen'] ?? '',
    );
    if (value == null || value <= 0) return null;

    return value;
  }

  /// Total length from a `206` response: `content-range: bytes 0-1/1234`,
  /// or the plain length of a full body.
  static int? _totalOf(HttpClientResponse response) {
    final range = response.headers.value(HttpHeaders.contentRangeHeader);
    if (range != null) {
      final total = int.tryParse(range.split('/').last.trim());
      if (total != null && total > 0) return total;
    }
    final length = response.contentLength;

    return length > 0 ? length : null;
  }

  static Future<void> _drain(HttpClientResponse response) async {
    try {
      await response.drain<void>();
    } on Object catch (_) {}
  }
}
