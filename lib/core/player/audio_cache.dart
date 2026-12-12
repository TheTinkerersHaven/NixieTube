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

  /// Active downloads, so asking twice for the same track is free.
  final Map<String, Future<void>> _active = {};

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

  /// Whether a download is running for [videoId].
  bool isDownloading(String videoId) => _downloading.contains(videoId);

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
        _written.remove(part.path);
      } on Object catch (error) {
        _log.d('remove $videoId failed: $error');
      }
    }
    revision.value++;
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

  /// Downloads [videoId] into the cache. Never throws; one download per
  /// track at a time, and a track already cached is not fetched again.
  Future<void> download(String videoId) {
    if (!enabled || videoId.isEmpty) return Future.value();
    if (completeFile(videoId) != null) return Future.value();
    final running = _active[videoId];
    if (running != null) return running;
    final done = _download(videoId);
    _active[videoId] = done;

    return done.whenComplete(() => _active.remove(videoId));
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

  Future<void> _download(String videoId) async {
    if (_downloading.contains(videoId)) return;
    _downloading.add(videoId);
    final target = File(_downloadPathOf(videoId));
    final part = File('${target.path}$_partial');
    _progress[videoId] = (received: 0, total: 0);
    revision.value++;
    IOSink? sink;
    try {
      _downloadsDirectory();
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
