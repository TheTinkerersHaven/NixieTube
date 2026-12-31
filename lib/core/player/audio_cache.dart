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
import 'dart:convert' show jsonDecode, jsonEncode, utf8;
import 'dart:io';
import 'dart:math' show min;
import 'dart:typed_data' show BytesBuilder, Uint8List;

import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:nixietube/sys/log.dart';
import 'package:nixietube/sys/paths.dart';

const _log = TaggedLog('cache');

/// Bytes in an ID3v2 tag header.
const _id3HeaderBytes = 10;
const _id3Magic = <int>[0x49, 0x44, 0x33];
const _id3MajorVersionMin = 2;
const _id3MajorVersionMax = 4;
const _id3RevisionIndex = 4;
const _id3InvalidVersionFlag = 0xFF;
const _id3SizeIndex = 6;
const _id3SizeCount = 4;
const _id3SizeMask = 0x80;
const _id3FooterIndex = 5;
const _id3FooterFlagMask = 0x10;
const _id3SyncByteShift = 7;
const _adtsFrameByteIndex5 = 5;
const _adtsSyncByteCount = 2;
const _adtsFirstByte = 0xFF;
const _adtsSecondByteMask = 0xF6;
const _adtsSecondByteValue = 0xF0;
const _adtsFrameHeaderMinBytes = 7;
const _adtsFrameHeaderMaxBytes = 9;
const _adtsFrameLengthBitsMask = 0x03;
const _adtsFrameLengthLowMask = 0xE0;
const _adtsFrameFirstShift = 11;
const _adtsFrameMiddleShift = 3;
const _adtsFrameLowShift = 5;

/// Whether [bytes] starts with a well-formed ID3v2 header at [offset],
/// ignoring whether the tag's body fits in the buffer.
bool _hasId3Header(Uint8List bytes, int offset, int length) {
  if (offset < 0 || offset + _id3HeaderBytes > length) return false;
  if (bytes[offset] != _id3Magic[0] ||
      bytes[offset + 1] != _id3Magic[1] ||
      bytes[offset + 2] != _id3Magic[2]) {
    return false;
  }
  final major = bytes[offset + 3];
  if (major < _id3MajorVersionMin ||
      major > _id3MajorVersionMax ||
      bytes[offset + _id3RevisionIndex] == _id3InvalidVersionFlag) {
    return false;
  }
  for (var i = _id3SizeIndex; i < _id3SizeIndex + _id3SizeCount; i++) {
    if ((bytes[offset + i] & _id3SizeMask) != 0) return false;
  }

  return true;
}

/// Total bytes of the ID3v2 tag at [offset], or 0 when none fits there.
int _id3TagSize(Uint8List bytes, int offset, int length) {
  if (!_hasId3Header(bytes, offset, length)) return 0;
  var size = 0;
  for (var i = _id3SizeIndex; i < _id3SizeIndex + _id3SizeCount; i++) {
    size = (size << _id3SyncByteShift) | bytes[offset + i];
  }
  // ID3v2.4 can carry a footer of the same size as the header.
  final footer =
      bytes[offset + 3] == _id3MajorVersionMax &&
          (bytes[offset + _id3FooterIndex] & _id3FooterFlagMask) != 0
      ? _id3HeaderBytes
      : 0;
  final total = _id3HeaderBytes + size + footer;

  return offset + total <= length ? total : 0;
}

/// Whether [bytes] carries an ADTS frame sync word at [offset]: 0xFFF
/// followed by a zero layer field. The MPEG version and CRC bits are not
/// part of the check.
bool _hasAdtsSync(Uint8List bytes, int offset, int length) =>
    offset + _adtsSyncByteCount <= length &&
    bytes[offset] == _adtsFirstByte &&
    (bytes[offset + 1] & _adtsSecondByteMask) == _adtsSecondByteValue;

/// Removes the ID3v2 timestamp tags HLS packed-audio segments begin with.
///
/// A segment is metadata followed by ADTS frames; concatenating the whole
/// segment left a tag every few seconds inside the stored file, which is
/// where ExoPlayer's ADTS extractor stopped when it scanned frame sizes to
/// build a seek map — making the file look unseekable. Only leading tags
/// are removed, and only when ADTS frames follow, so encoded frames and
/// non-ADTS segments are never touched.
Uint8List _withoutLeadingId3(Uint8List bytes) {
  var offset = 0;
  while (offset < bytes.length) {
    final tag = _id3TagSize(bytes, offset, bytes.length);
    if (tag == 0) break;
    offset += tag;
  }
  if (offset == 0 || !_hasAdtsSync(bytes, offset, bytes.length)) return bytes;

  return Uint8List.sublistView(bytes, offset);
}

/// The size of the complete ADTS frame at [offset], or 0 when there is no
/// valid frame there.
int _adtsFrameSize(Uint8List bytes, int offset, int length) {
  if (offset + _adtsFrameHeaderMinBytes > length ||
      !_hasAdtsSync(bytes, offset, length)) {
    return 0;
  }
  final header = (bytes[offset + 1] & 1) == 1
      ? _adtsFrameHeaderMinBytes
      : _adtsFrameHeaderMaxBytes;
  final frame =
      ((bytes[offset + 3] & _adtsFrameLengthBitsMask) << _adtsFrameFirstShift) |
      (bytes[offset + 4] << _adtsFrameMiddleShift) |
      ((bytes[offset + _adtsFrameByteIndex5] & _adtsFrameLengthLowMask) >>
          _adtsFrameLowShift);
  if (frame < header || offset + frame > length) return 0;

  return frame;
}

/// Strips every ID3v2 tag from a legacy stored HLS stream, or returns null
/// when the file is not a complete sequence of tags and ADTS frames.
Uint8List? _withoutAdtsId3Tags(Uint8List bytes) {
  if (!_hasId3Header(bytes, 0, bytes.length)) return null;
  var offset = 0;
  var tagBytes = 0;
  var tags = 0;
  var frames = 0;
  while (offset < bytes.length) {
    final tag = _id3TagSize(bytes, offset, bytes.length);
    if (tag > 0) {
      offset += tag;
      tagBytes += tag;
      tags++;
      continue;
    }
    final frame = _adtsFrameSize(bytes, offset, bytes.length);
    if (frame == 0) return null;
    offset += frame;
    frames++;
  }
  if (tags == 0 || frames == 0) return null;

  final out = Uint8List(bytes.length - tagBytes);
  var read = 0;
  var write = 0;
  while (read < bytes.length) {
    final tag = _id3TagSize(bytes, read, bytes.length);
    if (tag > 0) {
      read += tag;
      continue;
    }
    final frame = _adtsFrameSize(bytes, read, bytes.length);
    out.setRange(write, write + frame, bytes, read);
    read += frame;
    write += frame;
  }

  return out;
}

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
      try {
        await _sink.flush();
        await _sink.close();
      } on Object catch (_) {}
      final total = _total;
      try {
        final length = await _part.length();
        if (total != null && total > 0 && length == total) {
          await _cache._promote(_part);
        }
      } on Object catch (error) {
        _log.d('capture close failed: $error');
      }
    } finally {
      // Wake a download only after the sink is shut and any promotion has
      // finished: it must never open the same part underneath this capture.
      _cache._capturing.remove(_part.path);
      _cache._captureDone.remove(_part.path)?.complete();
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
    this.resolveHlsUrl,
    this.isEnabled,
    this.dirPath,
    this.downloadsDirPath,
    this.maxBytes,
    this.readIdleTimeout = const Duration(seconds: 20),
  });

  /// Resolves a raw (unproxied) media URL for `videoId`, under a fresh
  /// visitor so the download is not sharing the playback URL's budget.
  final Future<String?> Function(String videoId) resolveUrl;

  /// Resolves the HLS manifest URL for `videoId` for downloads, or null
  /// when no manifest is offered. Downloads prefer it when wired: each
  /// segment is its own request, so the half-megabyte chunking (and the
  /// per-URL budget that ran out under it) never comes up. Playback and
  /// the proxy's re-resolve keep the progressive path.
  final Future<String?> Function(String videoId)? resolveHlsUrl;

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

  /// Longest wait for response headers or gap between two bytes of a
  /// download before the socket is treated as dead, so one stalled
  /// connection cannot pin a chunk loop (and its `.part` file) open for the
  /// rest of the session. Injectable for tests; production uses twenty
  /// seconds.
  final Duration readIdleTimeout;

  /// Bumps whenever a download starts, advances, finishes or is dropped, so
  /// the interface can follow what is happening without polling the disk.
  final ValueNotifier<int> revision = ValueNotifier(0);

  /// Paths with a capture open. The capture file is a contiguous run
  /// from byte 0, so a second writer would interleave into it: a seek
  /// that lands on the same offset as an in-flight request gets no
  /// capture rather than two.
  final Set<String> _capturing = {};

  /// Close notifications for open captures, keyed by part path. A download
  /// for the same track chains behind this instead of truncating the file.
  final Map<String, Completer<void>> _captureDone = {};

  /// [defaultMaxBytes] in mebibytes, so the cap reads as the 2 GiB it is.
  static const _defaultMaxMebibytes = 2048;

  static const _extension = '.audio';

  /// Extension of an in-progress file; never served.
  static const _partial = '.part';

  /// Extension of the temporary file an in-place sanitize writes before
  /// replacing the stored file.
  static const _clean = '.clean';

  /// Suffix of the track info saved beside a kept download, so the manager
  /// can name it after a restart.
  static const _infoSuffix = '.json';

  /// Suffix of the lyrics saved beside a kept download, so a downloaded song
  /// keeps its words with no network.
  static const _lyricsSuffix = '.lyrics.json';

  /// Suffix of the loudness measurement (`loudnessDb`) saved beside a cached
  /// or downloaded audio file so offline playback normalizes cleanly.
  static const _loudnessSuffix = '.loudness';

  /// Bytes per upstream request, in kibibytes: about half a megabyte. The
  /// per-URL budget on the stricter media URLs is about a megabyte, so a
  /// half-megabyte chunk leaves room for the request that follows it.
  static const _chunkKib = 512;

  /// Bytes per upstream request: [_chunkKib] turned into a byte count.
  static const _chunkSize = _chunkKib * 1024;

  /// How many times one download may re-resolve its URL before giving up.
  static const _maxResolves = 6;

  /// How many times one HLS segment may be re-fetched before the
  /// download gives up on it.
  static const _maxSegmentAttempts = 3;

  /// Bits in a byte, for turning a rendition's `clen` over its `dur`
  /// into a bitrate estimate.
  static const _bitsPerByte = 8;

  /// Video ids with a download running, so a capture does not fight one
  /// for the same file.
  final Set<String> _downloading = {};

  /// In-memory cache of resolved YouTube `loudnessDb` values keyed by videoId.
  final Map<String, double> _loudness = {};

  /// Partials this run wrote bytes into, so a seek is only ever answered
  /// from what this session already pulled down — never from a leftover
  /// of an earlier one, which a different bitrate could have produced.
  final Set<String> _written = {};

  /// Stored files being sanitized, keyed by path, so concurrent range
  /// requests for one legacy file share one rewrite.
  final Map<String, Future<void>> _sanitizing = {};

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

  /// Completed and total playlist parts for an HLS download. A media
  /// playlist carries no overall byte count, so these parts are what
  /// [fractionOf] uses while [progressOf] still reports the real bytes.
  final Map<String, ({int completed, int total})> _segmentProgress = {};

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

  /// The running download's fraction, from 0 to 1. Progressive downloads
  /// use their byte count; HLS downloads use completed playlist parts,
  /// because their manifests name no overall byte size. Null when no
  /// download is running or its progress cannot be expressed as a fraction.
  double? fractionOf(String videoId) {
    final progress = _progress[videoId];
    if (progress == null) return null;
    if (progress.total > 0) {
      return (progress.received / progress.total).clamp(0.0, 1.0);
    }
    final segments = _segmentProgress[videoId];
    if (segments == null || segments.total <= 0) return null;

    return (segments.completed / segments.total).clamp(0.0, 1.0);
  }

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
        final loudness = File('$path$_loudnessSuffix');
        if (loudness.existsSync()) loudness.deleteSync();
        _written.remove(part.path);
      } on Object catch (error) {
        _log.d('remove $videoId failed: $error');
      }
    }
    _loudness.remove(videoId);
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

  /// Remembers [loudnessDb] for [videoId] in memory and beside any stored
  /// cache/download copy so offline playback normalizes identically to
  /// streamed playback.
  void saveLoudness(String videoId, double loudnessDb) {
    if (videoId.isEmpty || !loudnessDb.isFinite) return;
    _loudness[videoId] = loudnessDb;
    if (!enabled) return;
    try {
      final path = isDownloaded(videoId)
          ? _downloadPathOf(videoId)
          : _pathOf(videoId);
      final file = File('$path$_loudnessSuffix');
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(loudnessDb.toString());
    } on Object catch (error) {
      _log.d('saving loudness for $videoId failed: $error');
    }
  }

  /// Returns the saved `loudnessDb` for [videoId], checking memory first and
  /// then the download and cache directories, or `null` when unknown.
  double? readLoudness(String videoId) {
    if (videoId.isEmpty) return null;
    final cached = _loudness[videoId];
    if (cached != null) return cached;
    if (!enabled) return null;
    for (final path in [_downloadPathOf(videoId), _pathOf(videoId)]) {
      try {
        final file = File('$path$_loudnessSuffix');
        if (!file.existsSync()) continue;
        final parsed = double.tryParse(file.readAsStringSync().trim());
        if (parsed != null && parsed.isFinite) {
          _loudness[videoId] = parsed;

          return parsed;
        }
      } on Object catch (_) {}
    }

    return null;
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
    _loudness.clear();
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
      _captureDone[part.path] = Completer<void>();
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
        _captureDone.remove(part.path)?.complete();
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
    final captureDone =
        _captureDone['${_dirPath()}/$videoId$_extension$_partial'];
    if (captureDone != null) {
      // The capture owns this part until its sink and promotion are done.
      // Re-enter afterwards so a complete capture is reused, and a kept
      // request still moves it into the downloads directory.
      return captureDone.future.then(
        (_) => download(videoId, keep: keep, info: info),
      );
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

  /// Rewrites a stored HLS stream saved by an older build without the ID3
  /// timestamp tags its segments began with, once per file.
  ///
  /// Those tags sat between ADTS frames, which made ExoPlayer's ADTS
  /// extractor report no seek map (the file looked unseekable and every
  /// seek restarted at the beginning). Only files that start with a tag
  /// and validate as a complete sequence of tags and ADTS frames are
  /// touched; every other stored format is left alone.
  Future<void> sanitizeStoredFile(File file) {
    final path = file.path;
    final running = _sanitizing[path];
    if (running != null) return running;
    final done = _sanitizeStoredFile(file).whenComplete(() {
      unawaited(_sanitizing.remove(path));
    });
    _sanitizing[path] = done;

    return done;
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

  Future<void> _sanitizeStoredFile(File file) async {
    File? temp;
    try {
      final raf = await file.open();
      Uint8List head;
      try {
        head = await raf.read(_id3HeaderBytes);
      } finally {
        await raf.close();
      }
      if (!_hasId3Header(head, 0, head.length)) return;
      final clean = _withoutAdtsId3Tags(await file.readAsBytes());
      if (clean == null) return;
      temp = File('${file.path}$_clean');
      await temp.writeAsBytes(clean, flush: true);
      await temp.rename(file.path);
      temp = null;
      _log.d('stripped HLS ID3 tags from ${file.path}');
    } on Object catch (error) {
      _log.d('sanitizing ${file.path} failed: $error');
      try {
        await temp?.delete();
      } on Object catch (_) {}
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
      var output = part.openWrite();
      sink = output;
      final client = _downloadClient();
      final hlsResolver = resolveHlsUrl;
      if (hlsResolver != null) {
        final result = await _downloadHls(videoId, client, output, hlsResolver);
        if (result.ok) {
          await output.flush();
          await output.close();
          sink = null;
          if (await part.length() > 0) {
            await _promote(part);
            // After the file is whole: the manager reads the pair, and an
            // info with no audio beside it would name nothing.
            if (keep && info != null && target.existsSync()) {
              await _writeTrackInfo(videoId, info);
            }
          } else {
            await part.delete();
          }

          return;
        }
        if (result.wrote) {
          // A half-written track is no track: its bytes are a prefix of
          // one rendition, and splicing a progressive continuation onto
          // them would corrupt both. Drop it and let the next ask retry.
          await output.close();
          sink = null;
          try {
            await part.delete();
          } on Object catch (_) {}

          return;
        }
        // Nothing written: no usable manifest. Fall through to the
        // progressive download below, sink still at byte zero.
        _segmentProgress.remove(videoId);
      }
      final String? source = await resolveUrl(videoId);
      if (source == null) {
        await output.close();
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
      var restarted = false;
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
        if (status == HttpStatus.ok && written > 0) {
          // The peer ignored a non-zero Range and sent the whole
          // representation from byte zero. Appending it would duplicate the
          // prefix. Restart once from a truncated file; a peer that keeps
          // ignoring ranges gets a clean failure instead of a corrupt file.
          await _drain(response);
          if (restarted) break;
          restarted = true;
          written = 0;
          await output.flush();
          await output.close();
          output = part.openWrite();
          sink = output;
          _progress[videoId] = (received: 0, total: total ?? 0);
          revision.value++;
          continue;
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
        await for (final chunk in response.timeout(readIdleTimeout)) {
          // An HLS stream resolves to a playlist, not to audio: caching
          // one would store a few lines of text as a whole track. The
          // content type is not always set (a proxy, a CDN default of
          // text/plain), so the playlist's own first line decides.
          if (first && _looksLikeManifest(chunk)) break;
          first = false;
          output.add(chunk);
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
      await output.flush();
      await output.close();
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
      _segmentProgress.remove(videoId);
      revision.value++;
    }
  }

  /// Downloads [videoId] segment by segment from its HLS manifest into
  /// [sink]: the init segment first, then the media segments in order, so
  /// the file is the rendition's own bytes in playback order — the same
  /// concatenation an HLS player makes, and one the engines demux as a
  /// streamed MP4/TS file.
  ///
  /// Each segment is its own request with its own delivery budget, which
  /// is the point: the progressive loop above spends a re-resolve every
  /// time the edge's per-URL budget runs out mid-file, and some URLs
  /// refuse every later byte outright (measured: exactly 1 MiB, fresh
  /// URLs included). A refused segment is retried a few times on its own
  /// signed URL; the manifest is short-lived, so failure after the first
  /// bytes gives up rather than re-deriving the rest.
  ///
  /// `wrote` reports whether any bytes reached the sink, so the caller
  /// can tell "no manifest — fall back" from "half a track — drop it".
  Future<({bool ok, bool wrote})> _downloadHls(
    String videoId,
    HttpClient client,
    IOSink sink,
    Future<String?> Function(String videoId) resolveManifest,
  ) async {
    final manifestUrl = await resolveManifest(videoId);
    if (manifestUrl == null || manifestUrl.isEmpty) {
      return (ok: false, wrote: false);
    }
    final master = await _fetchText(client, manifestUrl);
    if (master == null) return (ok: false, wrote: false);
    final mediaUrl = _mediaPlaylistUrl(master, manifestUrl);
    if (mediaUrl == null) return (ok: false, wrote: false);
    final media = mediaUrl == manifestUrl
        ? master
        : await _fetchText(client, mediaUrl);
    if (media == null) return (ok: false, wrote: false);

    final segments = <({String url, int? start, int? end})>[];
    String? initUrl;
    String? pendingRange;
    var nextRangeStart = 0;
    for (final raw in media.split('\n')) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      if (line.startsWith('#EXT-X-MAP:')) {
        initUrl ??= _quotedUri(line);
        continue;
      }
      if (line.startsWith('#EXT-X-BYTERANGE:')) {
        pendingRange = line.substring('#EXT-X-BYTERANGE:'.length).trim();
        continue;
      }
      if (line.startsWith('#')) continue;
      int? start;
      int? end;
      if (pendingRange != null) {
        final parts = pendingRange.split('@');
        final length = int.tryParse(parts.first.trim());
        final offset = parts.length > 1 ? int.tryParse(parts[1].trim()) : null;
        pendingRange = null;
        if (length == null || length <= 0) continue;
        start = offset ?? nextRangeStart;
        end = start + length - 1;
        nextRangeStart = end + 1;
      }
      segments.add((
        url: Uri.parse(mediaUrl).resolve(line).toString(),
        start: start,
        end: end,
      ));
    }
    if (segments.isEmpty) return (ok: false, wrote: false);

    final totalParts = segments.length + (initUrl != null ? 1 : 0);
    var completedParts = 0;
    _segmentProgress[videoId] = (completed: 0, total: totalParts);
    var written = 0;
    Future<bool> fetchInto(String url, int? start, int? end) async {
      for (var attempt = 0; attempt < _maxSegmentAttempts; attempt++) {
        // A failed attempt owns its bytes until the whole body arrives.
        // Appending directly to the destination would duplicate the prefix
        // when the next attempt fetches the segment from its first byte.
        final buffered = BytesBuilder(copy: false);
        var got = 0;
        try {
          final response = start == null
              ? await _getFull(client, url)
              : await _get(client, url, start, end);
          final status = response.statusCode;
          if (status != HttpStatus.ok && status != HttpStatus.partialContent) {
            await _drain(response);
            continue;
          }
          var first = true;
          await for (final chunk in response.timeout(readIdleTimeout)) {
            // A segment URL that now answers a playlist is a stale
            // manifest's URL, not audio: retrying fetches the same text.
            if (first && _looksLikeManifest(chunk)) {
              await _drain(response);

              return false;
            }
            first = false;
            buffered.add(chunk);
            got += chunk.length;
          }
          final expected = response.contentLength;
          if (expected >= 0 && got != expected) continue;
        } on Object catch (_) {
          // A socket that died mid-segment is the retry's whole point. The
          // buffered prefix is discarded with this attempt.
          continue;
        }
        if (got == 0) continue;
        final payload = _withoutLeadingId3(buffered.toBytes());
        sink.add(payload);
        written += payload.length;
        completedParts++;
        _segmentProgress[videoId] = (
          completed: completedParts,
          total: totalParts,
        );
        _progress[videoId] = (received: written, total: 0);
        revision.value++;

        return true;
      }

      return false;
    }

    if (initUrl != null) {
      final init = Uri.parse(mediaUrl).resolve(initUrl).toString();
      if (!await fetchInto(init, null, null)) {
        return (ok: false, wrote: written > 0);
      }
    }
    for (final segment in segments) {
      if (!await fetchInto(segment.url, segment.start, segment.end)) {
        return (ok: false, wrote: written > 0);
      }
    }

    return (ok: true, wrote: written > 0);
  }

  /// Fetches [url] as text (a playlist), or null when it does not answer
  /// 200. Playlists are small; the idle timeout bounds a stalled body.
  Future<String?> _fetchText(HttpClient client, String url) async {
    try {
      final request = await client.getUrl(Uri.parse(url));
      request.headers.set(
        HttpHeaders.userAgentHeader,
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64)',
      );
      request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
      final response = await _closeRequest(request);
      if (response.statusCode != HttpStatus.ok) {
        await _drain(response);

        return null;
      }

      return await response
          .transform(utf8.decoder)
          .timeout(readIdleTimeout)
          .join();
    } on Object catch (_) {
      return null;
    }
  }

  /// The media playlist [master] points at, resolved against
  /// [manifestUrl]: an audio rendition (`EXT-X-MEDIA` `TYPE=AUDIO`)
  /// when the master names any — estimated from the `clen`/`dur` its
  /// URI carries, highest first — else the highest-bandwidth variant
  /// with no video codec. A master with no variants is its own media
  /// playlist, returned unchanged.
  static String? _mediaPlaylistUrl(String master, String manifestUrl) {
    final lines = master.split('\n');
    String? audioBest;
    var audioBestBandwidth = -1;
    String? audioDefault;
    String? best;
    var bestBandwidth = -1;
    var bestAudioOnly = false;
    var found = false;
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      if (line.startsWith('#EXT-X-MEDIA:')) {
        if (!line.contains('TYPE=AUDIO')) continue;
        final uri = _quotedUri(line);
        if (uri == null) continue;
        found = true;
        final resolved = Uri.parse(manifestUrl).resolve(uri).toString();
        if (line.contains('DEFAULT=YES')) audioDefault ??= resolved;
        final estimated = _estimateBandwidth(uri);
        if (estimated > audioBestBandwidth) {
          audioBestBandwidth = estimated;
          audioBest = resolved;
        }
        continue;
      }
      if (!line.startsWith('#EXT-X-STREAM-INF')) continue;
      found = true;
      String? uri;
      for (var j = i + 1; j < lines.length; j++) {
        final candidate = lines[j].trim();
        if (candidate.isEmpty || candidate.startsWith('#')) continue;
        uri = candidate;
        break;
      }
      if (uri == null) continue;
      final bandwidth =
          int.tryParse(
            RegExp(r'BANDWIDTH=(\d+)').firstMatch(line)?.group(1) ?? '',
          ) ??
          0;
      final codecs =
          RegExp('CODECS="([^"]*)"').firstMatch(line)?.group(1) ?? '';
      final audioOnly =
          !line.contains('RESOLUTION=') && !_hasVideoCodec(codecs);
      if (best == null ||
          (audioOnly && !bestAudioOnly) ||
          (audioOnly == bestAudioOnly && bandwidth > bestBandwidth)) {
        best = Uri.parse(manifestUrl).resolve(uri).toString();
        bestBandwidth = bandwidth;
        bestAudioOnly = audioOnly;
      }
    }
    if (audioBest != null) return audioBest;
    if (audioDefault != null) return audioDefault;

    return found ? best : manifestUrl;
  }

  /// Whether a `CODECS` list names a video codec. Token-based, because
  /// the substrings lie: `vp09` does not contain `vp9`, and `mp4a` must
  /// not match a video prefix hunt.
  static bool _hasVideoCodec(String codecs) {
    const videoPrefixes = [
      'avc',
      'hev',
      'hvc',
      'vp8',
      'vp9',
      'vp09',
      'av01',
      'mp4v',
    ];

    return codecs
        .split(',')
        .map((t) => t.trim())
        .any(
          (token) => videoPrefixes.any((prefix) => token.startsWith(prefix)),
        );
  }

  /// Bitrate estimated from the `clen`/`dur` path parameters a
  /// googlevideo rendition URI carries, in bps; 0 when it names neither.
  static int _estimateBandwidth(String uri) {
    final clen = _uriParam(uri, 'clen');
    final dur = _uriParam(uri, 'dur');
    if (clen == null || dur == null || dur <= 0) return 0;

    return clen * _bitsPerByte ~/ dur;
  }

  /// The integer a googlevideo URI path parameter carries, written
  /// either plainly (`clen=123`) or percent-encoded (`clen%3D123%3B`).
  static int? _uriParam(String uri, String name) {
    final at = uri.indexOf(name);
    if (at < 0) return null;
    final match = RegExp(
      r'^(?:%3D|=)(\d+)',
    ).firstMatch(uri.substring(at + name.length));
    final digits = match?.group(1);

    return digits == null ? null : int.tryParse(digits);
  }

  /// The `URI="..."` of an `#EXT-X-MAP` line, or null when it names none.
  static String? _quotedUri(String line) =>
      RegExp('URI="([^"]+)"').firstMatch(line)?.group(1);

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

  /// Closes [request] and bounds the wait for its response headers. A peer
  /// that accepts the connection but never answers must not pin a download;
  /// aborting also releases the socket instead of leaving a late response
  /// behind after the timeout.
  Future<HttpClientResponse> _closeRequest(HttpClientRequest request) async {
    try {
      return await request.close().timeout(readIdleTimeout);
    } on TimeoutException {
      request.abort();
      rethrow;
    }
  }

  /// A whole-resource GET (an HLS segment): no Range header, so the edge
  /// answers the segment it issued rather than a slice of anything else.
  Future<HttpClientResponse> _getFull(HttpClient client, String source) async {
    final request = await client.getUrl(Uri.parse(source));
    request.headers.set(
      HttpHeaders.userAgentHeader,
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64)',
    );
    request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');

    return _closeRequest(request);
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

    return _closeRequest(request);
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
