// The audio cache: downloads the queue ahead of the playhead, captures the
// track being streamed, and serves a complete file back through the
// loopback proxy without touching the network. Everything here runs on
// real sockets and a temp directory, like the rest of the file-cache
// tests.

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:nixietube/core/player/audio_cache.dart';
import 'package:nixietube/core/player/stream_proxy.dart';

/// Modulus of the payload's byte pattern: a prime just under 256, so every
/// byte stays distinct and inside a byte.
const _bytePatternModulus = 251;

/// Sizes of the bodies the fixtures serve, in kibibytes: 1.2 MB for the
/// download that arrives in half-megabyte chunks, and the 20 KiB and 8 KiB
/// bodies the proxy relays.
const _bigBodyKiB = 1200;
const _proxyBodyKiB = 20;
const _refusingBodyKiB = 8;

/// Size of the two files the trim tests put under the cap, in bytes.
const _trimFileBytes = 80;

/// The chunk a capture keeps, in bytes, and the byte it is filled with, so
/// a chunk that lands at the wrong offset shows up.
const _capturedChunkBytes = 400;
const _chunkFillByte = 7;

/// A total smaller than the prefix already captured: the cache must answer
/// nothing for it.
const _totalBelowCapture = 10;

/// The shorter chunk the second capture keeps, in bytes.
const _shortChunkBytes = 10;

/// What an earlier run left behind: a `.part` file of this many bytes, all
/// [_staleFillByte], against a total it claimed for itself.
const _staleLeftoverBytes = 64;
const _staleFillByte = 9;
const _staleClaimedBytes = 4096;

/// Total size of the capture file the two-writer test shares, in bytes.
const _sharedCaptureTotalBytes = 200;

/// Total size of the stream the complete-capture fixture feeds, in bytes:
/// two chunks of three.
const _completeStreamBytes = 6;

/// The first request is honored before the fixture starts ignoring ranges.
const _ignoreRangeAfterFirstRequest = 1;

/// Upper bound for requests in the bounded-restart regression.
const _maxRestartRequests = 5;

/// Total size the hole test declares, and an offset past it.
const _holeTotalBytes = 10;
const _offsetPastTotal = 4000;

/// The cached body the proxy serves, in bytes, and the exclusive end of the
/// range asked of it (the header it sets spells `bytes=100-199`).
const _cachedBodyBytes = 4096;
const _rangeEndExclusive = 200;

/// The stream of the seek-back test: 40 KiB declared, how much of it
/// playback had pulled down, and the offset it seeked back to.
const _seekbackTotalBytes = 40000;
const _seekbackCapturedBytes = 20000;
const _seekbackOffset = 5000;

/// How much of a body a capture holds before a forward seek, in bytes: the
/// first 4 KiB, which is where the relay picked it up again.
const _capturedHeadBytes = 4096;

/// Polls of 25 ms a wait gets for a promoted capture to land on disk.
const _captureLandingPolls = 40;

/// Payload of [length] bytes where every byte is `index % 251`, so a file
/// that was written out of order is detectable.
Uint8List _payload(int length) {
  final bytes = Uint8List(length);
  for (var i = 0; i < length; i++) {
    bytes[i] = i % _bytePatternModulus;
  }

  return bytes;
}

/// Segment sizes of the HLS fixture, in bytes: the init segment every
/// media segment decodes against, and the three slices after it. The
/// slices tile the fixture body exactly, so init + segments rebuild it.
const _hlsInitBytes = 100;
const _hlsSeg0End = 2100;
const _hlsSeg1End = 3600;
const _hlsBodyBytes = 5000;

/// An HLS edge: a master playlist naming one audio variant, whose media
/// playlist carries an init segment and three media segments tiling
/// [body]. [refuseSegment] makes that segment answer 403 every time.
class _HlsEdge {
  _HlsEdge(this.body);

  final Uint8List body;
  int? refuseSegment;
  int segmentRequests = 0;

  late final HttpServer server;

  String get manifestUrl => 'http://127.0.0.1:${server.port}/master.m3u8';

  Future<void> start() async {
    server = await HttpServer.bind('127.0.0.1', 0);
    server.listen(_handle);
  }

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    final path = request.uri.path;
    switch (path) {
      case '/master.m3u8':
        response.headers.contentType = ContentType(
          'application',
          'vnd.apple.mpegurl',
        );
        response.write(
          '#EXTM3U\n'
          '#EXT-X-MEDIA:URI="/pl/media.m3u8",TYPE=AUDIO,GROUP-ID="234",NAME="Default",DEFAULT=YES\n'
          '#EXT-X-STREAM-INF:BANDWIDTH=953010,CODECS="vp09.00.40.08,mp4a.40.2",RESOLUTION=1080x1080,AUDIO="234"\n'
          '/pl/decoy.m3u8\n'
          '#EXT-X-STREAM-INF:BANDWIDTH=160000,CODECS="mp4a.40.2"\n'
          '/pl/media.m3u8\n',
        );
      case '/pl/decoy.m3u8':
        // The video variant's playlist: three copies of the last segment.
        // Picking it (the vp09 misclassification) lands the wrong bytes.
        response.headers.contentType = ContentType(
          'application',
          'vnd.apple.mpegurl',
        );
        response.write(
          '#EXTM3U\n#EXT-X-TARGETDURATION:10\n'
          '#EXTINF:5,\nseg2.mp4\n#EXTINF:5,\nseg2.mp4\n'
          '#EXTINF:5,\nseg2.mp4\n#EXT-X-ENDLIST\n',
        );
      case '/pl/media.m3u8':
        response.headers.contentType = ContentType(
          'application',
          'vnd.apple.mpegurl',
        );
        response.write(
          '#EXTM3U\n#EXT-X-TARGETDURATION:10\n'
          '#EXT-X-MAP:URI="../init.mp4"\n'
          '#EXTINF:5,\nseg0.mp4\n#EXTINF:5,\nseg1.mp4\n'
          '#EXTINF:5,\nseg2.mp4\n#EXT-X-ENDLIST\n',
        );
      case '/init.mp4':
        response.add(body.sublist(0, _hlsInitBytes));
      default:
        final index = path == '/pl/seg0.mp4'
            ? 0
            : path == '/pl/seg1.mp4'
            ? 1
            : path == '/pl/seg2.mp4'
            ? 2
            : -1;
        if (index < 0) {
          response.statusCode = HttpStatus.notFound;
        } else {
          segmentRequests++;
          if (index == refuseSegment) {
            response.statusCode = HttpStatus.forbidden;
          } else {
            final starts = [_hlsInitBytes, _hlsSeg0End, _hlsSeg1End];
            final ends = [_hlsSeg0End, _hlsSeg1End, _hlsBodyBytes];
            response.add(body.sublist(starts[index], ends[index]));
          }
        }
    }
    await response.close();
  }
}

/// Payload bytes of the synthetic ID3 timestamp tags the packed-audio
/// fixtures put at segment starts.
const _id3TagPayloadBytes = 16;

/// An ID3v2.3 tag of [_id3TagPayloadBytes] bytes after its ten-byte header.
Uint8List _id3Tag() {
  final bytes = Uint8List(10 + _id3TagPayloadBytes);
  bytes[0] = 0x49; // I
  bytes[1] = 0x44; // D
  bytes[2] = 0x33; // 3
  bytes[3] = 3;
  bytes[9] = _id3TagPayloadBytes;
  bytes.fillRange(10, bytes.length, 0x54);

  return bytes;
}

/// A valid ADTS frame of [length] bytes, filled with [fill] after the
/// seven-byte header.
Uint8List _adtsFrame(int length, int fill) {
  final bytes = Uint8List(length)..fillRange(7, length, fill);
  bytes[0] = 0xFF;
  bytes[1] = 0xF1;
  bytes[2] = 0x50;
  bytes[3] = (length >> 11) & 0x03;
  bytes[4] = (length >> 3) & 0xFF;
  bytes[5] = ((length & 0x07) << 5) | 0x1F;
  bytes[6] = 0xFC;

  return bytes;
}

/// Concatenates [parts] into one buffer.
Uint8List _concat(List<List<int>> parts) {
  final out = <int>[];
  for (final part in parts) {
    out.addAll(part);
  }

  return Uint8List.fromList(out);
}

/// An HLS edge serving packed audio: a media playlist whose segments are
/// exactly the byte lists given.
class _AdtsHlsEdge {
  _AdtsHlsEdge(this.segments);

  final List<Uint8List> segments;

  late final HttpServer server;

  String get manifestUrl => 'http://127.0.0.1:${server.port}/master.m3u8';

  Future<void> start() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen(_handle);
  }

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    final path = request.uri.path;
    final match = RegExp(r'^/seg(\d+)\.aac$').firstMatch(path);
    if (path == '/master.m3u8') {
      response.headers.contentType = ContentType(
        'application',
        'vnd.apple.mpegurl',
      );
      final playlist = StringBuffer('#EXTM3U\n#EXT-X-TARGETDURATION:10\n');
      for (var i = 0; i < segments.length; i++) {
        playlist.write('#EXTINF:5,\nseg$i.aac\n');
      }
      playlist.write('#EXT-X-ENDLIST\n');
      response.write(playlist);
    } else if (match != null) {
      final index = int.tryParse(match.group(1) ?? '');
      if (index == null || index >= segments.length) {
        response.statusCode = HttpStatus.notFound;
      } else {
        response.add(segments[index]);
      }
    } else {
      response.statusCode = HttpStatus.notFound;
    }
    await response.close();
  }
}

/// A media edge that serves [body] the way the signed URLs do: `clen` in
/// the query, and ranges honored one request at a time.
class _Edge {
  _Edge(this.body);

  final Uint8List body;
  int requests = 0;

  /// Paths that answer 403, standing in for a URL whose budget ran out.
  final Set<String> refuse = {'/deny'};

  /// Answer every request with the whole representation, ignoring Range.
  bool ignoreRanges = false;

  /// Answer with the whole representation after this many requests.
  int? ignoreRangeAfter;

  late final HttpServer server;

  String url(String id) =>
      'http://127.0.0.1:${server.port}/$id?clen=${body.length}';

  Future<void> start() async {
    server = await HttpServer.bind('127.0.0.1', 0);
    server.listen(_handle);
  }

  Future<void> _handle(HttpRequest request) async {
    requests++;
    final response = request.response;
    if (refuse.contains(request.uri.path)) {
      response.statusCode = HttpStatus.forbidden;
      await response.close();

      return;
    }
    final ignoreAfter = ignoreRangeAfter;
    if (ignoreRanges || (ignoreAfter != null && requests > ignoreAfter)) {
      response.headers.contentLength = body.length;
      response.add(body);
      await response.close();

      return;
    }
    final range = request.headers.value(HttpHeaders.rangeHeader);
    final match = range == null
        ? null
        : RegExp(r'bytes=(\d+)-(\d*)').firstMatch(range);
    if (match == null) {
      response.headers.contentLength = body.length;
      response.add(body);
      await response.close();

      return;
    }
    final start = int.parse(match.group(1) ?? '');
    final end = int.tryParse(match.group(2) ?? '') ?? body.length - 1;
    final slice = body.sublist(start, end + 1);
    response.statusCode = HttpStatus.partialContent;
    response.headers.set(
      HttpHeaders.contentRangeHeader,
      'bytes $start-$end/${body.length}',
    );
    response.headers.contentLength = slice.length;
    response.add(slice);
    await response.close();
  }
}

void main() {
  group('AudioCache downloads', () {
    test('a track is fetched in chunks and served afterwards', () async {
      final dir = await Directory.systemTemp.createTemp('nt-cache-download');
      addTearDown(() => dir.delete(recursive: true));
      final edge = _Edge(_payload(_bigBodyKiB * 1024));
      await edge.start();
      addTearDown(() => edge.server.close(force: true));
      var resolves = 0;
      final cache = AudioCache(
        dirPath: dir.path,
        resolveUrl: (videoId) async {
          resolves++;

          return edge.url(videoId);
        },
      );

      await cache.download('track1');

      final file = cache.completeFile('track1');
      if (file == null) fail('track1 never reached disk');
      expect(await file.length(), edge.body.length);
      expect(await file.readAsBytes(), edge.body);
      // 1.2 MB in half-megabyte requests, one resolve for the whole file.
      expect(edge.requests, 3);
      expect(resolves, 1);

      // A second ask is free: the file is already there.
      await cache.download('track1');
      expect(edge.requests, 3);
      expect(resolves, 1);
    });

    test(
      'a range-ignoring response restarts without duplicating bytes',
      () async {
        final dir = await Directory.systemTemp.createTemp('nt-cache-restart');
        addTearDown(() => dir.delete(recursive: true));
        final edge = _Edge(_payload(_bigBodyKiB * 1024))
          ..ignoreRangeAfter = _ignoreRangeAfterFirstRequest;
        await edge.start();
        addTearDown(() => edge.server.close(force: true));
        final cache = AudioCache(
          dirPath: dir.path,
          resolveUrl: (videoId) async => edge.url(videoId),
        );
        addTearDown(cache.close);

        await cache.download('track1');

        final file = cache.completeFile('track1');
        if (file == null) fail('the restarted download never completed');
        expect(await file.readAsBytes(), edge.body);
        expect(
          edge.requests,
          lessThan(_maxRestartRequests),
          reason: 'the restart must be bounded',
        );
      },
    );

    test('a refused URL is re-resolved and the download continues', () async {
      final dir = await Directory.systemTemp.createTemp('nt-cache-deny');
      addTearDown(() => dir.delete(recursive: true));
      final edge = _Edge(_payload(60 * 1024));
      await edge.start();
      addTearDown(() => edge.server.close(force: true));
      final urls = <String>[
        'http://127.0.0.1:${edge.server.port}/deny?clen=61440',
        edge.url('track2'),
      ];
      var calls = 0;
      final cache = AudioCache(
        dirPath: dir.path,
        resolveUrl: (videoId) async {
          final index = calls < urls.length ? calls : urls.length - 1;
          calls++;

          return urls[index];
        },
      );

      await cache.download('track2');

      expect(calls, 2);
      final file = cache.completeFile('track2');
      if (file == null) fail('track2 never reached disk');
      expect(await file.readAsBytes(), edge.body);
    });

    test('a download over HLS lands init plus segments, no resolve', () async {
      final dir = await Directory.systemTemp.createTemp('nt-cache-hls');
      addTearDown(() => dir.delete(recursive: true));
      final edge = _HlsEdge(_payload(_hlsBodyBytes));
      await edge.start();
      addTearDown(() => edge.server.close(force: true));
      var resolves = 0;
      final cache = AudioCache(
        dirPath: dir.path,
        resolveUrl: (videoId) async {
          resolves++;

          return 'http://127.0.0.1:${edge.server.port}/track?clen=$_hlsBodyBytes';
        },
        resolveHlsUrl: (videoId) async => edge.manifestUrl,
      );
      final fractions = <double>[];
      void recordFraction() {
        final fraction = cache.fractionOf('track1');
        if (fraction != null &&
            (fractions.isEmpty || fractions.last != fraction)) {
          fractions.add(fraction);
        }
      }

      cache.revision.addListener(recordFraction);
      addTearDown(() => cache.revision.removeListener(recordFraction));

      await cache.download('track1');

      final file = cache.completeFile('track1');
      if (file == null) fail('track1 never reached disk');
      expect(await file.readAsBytes(), edge.body);
      expect(edge.segmentRequests, 3);
      expect(resolves, 0, reason: 'the progressive path never ran');
      expect(
        fractions,
        [0.25, 0.5, 0.75, 1.0],
        reason: 'init plus three segments report their completed parts',
      );
      expect(cache.fractionOf('track1'), isNull);
    });

    test('an HLS packed-audio download drops segment timestamp tags', () async {
      final dir = await Directory.systemTemp.createTemp('nt-cache-hls-adts');
      addTearDown(() => dir.delete(recursive: true));
      final frameA = _adtsFrame(120, 1);
      final frameB = _adtsFrame(130, 2);
      final frameC = _adtsFrame(110, 3);
      final edge = _AdtsHlsEdge([
        _concat([_id3Tag(), frameA, frameB]),
        _concat([_id3Tag(), frameC]),
      ]);
      await edge.start();
      addTearDown(() => edge.server.close(force: true));
      final cache = AudioCache(
        dirPath: dir.path,
        resolveUrl: (_) async => null,
        resolveHlsUrl: (_) async => edge.manifestUrl,
      );

      await cache.download('aac1');

      final file = cache.completeFile('aac1');
      if (file == null) fail('aac1 never reached disk');
      expect(
        await file.readAsBytes(),
        _concat([frameA, frameB, frameC]),
        reason: 'tags at segment starts never enter the stored stream',
      );
    });

    test('no manifest falls back to the progressive download', () async {
      final dir = await Directory.systemTemp.createTemp('nt-cache-hls-miss');
      addTearDown(() => dir.delete(recursive: true));
      final edge = _Edge(_payload(_hlsBodyBytes));
      await edge.start();
      addTearDown(() => edge.server.close(force: true));
      var resolves = 0;
      final cache = AudioCache(
        dirPath: dir.path,
        resolveUrl: (videoId) async {
          resolves++;

          return edge.url(videoId);
        },
        resolveHlsUrl: (videoId) async => null,
      );

      await cache.download('track1');

      final file = cache.completeFile('track1');
      if (file == null) fail('track1 never reached disk');
      expect(await file.readAsBytes(), edge.body);
      expect(resolves, 1);
    });

    test('a refused segment drops the partial instead of splicing', () async {
      final dir = await Directory.systemTemp.createTemp('nt-cache-hls-deny');
      addTearDown(() => dir.delete(recursive: true));
      final edge = _HlsEdge(_payload(_hlsBodyBytes))..refuseSegment = 1;
      await edge.start();
      addTearDown(() => edge.server.close(force: true));
      var resolves = 0;
      final cache = AudioCache(
        dirPath: dir.path,
        resolveUrl: (videoId) async {
          resolves++;

          return 'http://127.0.0.1:${edge.server.port}/track';
        },
        resolveHlsUrl: (videoId) async => edge.manifestUrl,
      );

      await cache.download('track1');

      expect(cache.completeFile('track1'), isNull);
      expect(File('${dir.path}/track1.audio.part').existsSync(), isFalse);
      expect(resolves, 0, reason: 'nothing was spliced onto the prefix');
    });

    test('a cache that is switched off never touches the network', () async {
      final dir = await Directory.systemTemp.createTemp('nt-cache-off');
      addTearDown(() => dir.delete(recursive: true));
      final edge = _Edge(_payload(1024));
      await edge.start();
      addTearDown(() => edge.server.close(force: true));
      final cache = AudioCache(
        dirPath: dir.path,
        isEnabled: () => false,
        resolveUrl: (videoId) async => edge.url(videoId),
      );

      await cache.download('track3');

      expect(edge.requests, 0);
      expect(cache.completeFile('track3'), isNull);
    });

    test('the oldest files are evicted past the size cap', () async {
      final dir = await Directory.systemTemp.createTemp('nt-cache-trim');
      addTearDown(() => dir.delete(recursive: true));
      final cache = AudioCache(
        dirPath: dir.path,
        maxBytes: () => 100,
        resolveUrl: (videoId) async => null,
      );
      final old = File('${dir.path}/old.audio')
        ..writeAsBytesSync(List.filled(_trimFileBytes, 1));
      old.setLastModifiedSync(DateTime.now().subtract(const Duration(days: 2)));
      File(
        '${dir.path}/new.audio',
      ).writeAsBytesSync(List.filled(_trimFileBytes, 2));

      await cache.trim();

      expect(old.existsSync(), isFalse);
      expect(File('${dir.path}/new.audio').existsSync(), isTrue);
    });

    test(
      'the cap is read per trim, so a new size applies at runtime',
      () async {
        final dir = await Directory.systemTemp.createTemp('nt-cache-cap');
        addTearDown(() => dir.delete(recursive: true));
        var cap = 1000;
        final cache = AudioCache(
          dirPath: dir.path,
          maxBytes: () => cap,
          resolveUrl: (videoId) async => null,
        );
        final first = File('${dir.path}/first.audio')
          ..writeAsBytesSync(List.filled(_trimFileBytes, 1));
        first.setLastModifiedSync(
          DateTime.now().subtract(const Duration(days: 2)),
        );
        File(
          '${dir.path}/second.audio',
        ).writeAsBytesSync(List.filled(_trimFileBytes, 2));

        await cache.trim();
        expect(first.existsSync(), isTrue);

        // Dropping the setting under the current usage evicts oldest-first
        // on the next pass, without a restart.
        cap = 100;
        await cache.trim();

        expect(first.existsSync(), isFalse);
        expect(File('${dir.path}/second.audio').existsSync(), isTrue);
      },
    );

    test('a download lives outside the trimmed cache', () async {
      final cacheDir = await Directory.systemTemp.createTemp('nt-cache-audio');
      addTearDown(() => cacheDir.delete(recursive: true));
      final downloadsDir = await Directory.systemTemp.createTemp('nt-cache-dl');
      addTearDown(() => downloadsDir.delete(recursive: true));
      // A cap smaller than one track, so the cache entry has to go.
      const tinyCapBytes = 10;
      final cache = AudioCache(
        dirPath: cacheDir.path,
        downloadsDirPath: downloadsDir.path,
        maxBytes: () => tinyCapBytes,
        resolveUrl: (videoId) async => null,
      );
      final downloaded = File('${downloadsDir.path}/kept.audio')
        ..writeAsBytesSync(List.filled(_trimFileBytes, 1));
      File(
        '${cacheDir.path}/cached.audio',
      ).writeAsBytesSync(List.filled(_trimFileBytes, 1));

      // The cap is tiny, so the cache entry goes...
      await cache.trim();
      expect(File('${cacheDir.path}/cached.audio').existsSync(), isFalse);
      // ...and the download is never a candidate for eviction.
      expect(downloaded.existsSync(), isTrue);
      expect(cache.isCached('kept'), isTrue);
      expect(cache.completeFile('kept')?.path, downloaded.path);
      expect(cache.usage().count, 1);

      // Only the user's own removal takes it.
      cache.removeDownload('kept');
      expect(downloaded.existsSync(), isFalse);
    });
  });

  group('AudioCache captured prefix', () {
    test(
      'a partial capture survives, and is dropped on a track change',
      () async {
        final dir = await Directory.systemTemp.createTemp('nt-cache-prefix');
        addTearDown(() => dir.delete(recursive: true));
        final cache = AudioCache(
          dirPath: dir.path,
          resolveUrl: (_) async => null,
        );

        final capture = cache.beginCapture('keep1', 0, total: 1000);
        if (capture == null) fail('the playing track got no capture');
        capture.add(List.filled(_capturedChunkBytes, _chunkFillByte));
        await capture.close();

        // The bytes stay: they are what a seek back inside the track will
        // be answered from.
        expect(
          cache.capturedPrefix('keep1', total: 1000)?.length,
          _capturedChunkBytes,
        );
        expect(
          cache.capturedPrefix('keep1', total: _totalBelowCapture),
          isNull,
        );

        // Only the playing track's capture is worth the disk.
        cache.dropCapturesExcept('other');
        expect(cache.capturedPrefix('keep1'), isNull);

        final second = cache.beginCapture('keep2', 0, total: 1000);
        if (second == null) fail('the second track got no capture');
        second.add(List.filled(_shortChunkBytes, _chunkFillByte));
        await second.close();
        cache.dropCapturesExcept('keep2');
        expect(cache.capturedPrefix('keep2')?.length, _shortChunkBytes);
      },
    );

    test('a leftover of an earlier run is not served', () async {
      final dir = await Directory.systemTemp.createTemp('nt-cache-leftover');
      addTearDown(() => dir.delete(recursive: true));
      final cache = AudioCache(
        dirPath: dir.path,
        resolveUrl: (_) async => null,
      );
      // What a previous run left behind: no capture of ours wrote it, so
      // a different bitrate could have.
      File(
        '${dir.path}/stale.audio.part',
      ).writeAsBytesSync(List.filled(_staleLeftoverBytes, _staleFillByte));

      expect(cache.capturedPrefix('stale', total: _staleClaimedBytes), isNull);
    });

    test('one writer at a time on the same capture file', () async {
      final dir = await Directory.systemTemp.createTemp('nt-cache-writers');
      addTearDown(() => dir.delete(recursive: true));
      final cache = AudioCache(
        dirPath: dir.path,
        resolveUrl: (_) async => null,
      );

      final first = cache.beginCapture(
        'both',
        0,
        total: _sharedCaptureTotalBytes,
      );
      if (first == null) fail('the first request got no capture');
      // A second request that would land on the same offset gets no
      // capture: two sinks on one file would interleave into it.
      expect(
        cache.beginCapture('both', 0, total: _sharedCaptureTotalBytes),
        isNull,
      );
      first.add(List.filled(100, 1));
      await first.close();
      // Once the first is done the next one continues where it stopped.
      final next = cache.beginCapture(
        'both',
        100,
        total: _sharedCaptureTotalBytes,
      );
      if (next == null) fail('the continuation got no capture');
      await next.close();
    });

    test('a download waits for an open capture before resolving', () async {
      final dir = await Directory.systemTemp.createTemp(
        'nt-cache-capture-download',
      );
      addTearDown(() => dir.delete(recursive: true));
      final edge = _Edge(_payload(_completeStreamBytes));
      await edge.start();
      addTearDown(() => edge.server.close(force: true));
      var resolves = 0;
      final cache = AudioCache(
        dirPath: dir.path,
        resolveUrl: (videoId) async {
          resolves++;

          return edge.url(videoId);
        },
      );
      addTearDown(cache.close);
      final capture = cache.beginCapture('shared', 0, total: 100);
      if (capture == null) fail('the capture did not start');
      capture.add([9, 9]);

      final download = cache.download('shared');
      try {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(resolves, 0, reason: 'the capture still owns the part file');
      } finally {
        await capture.close();
        await download;
      }

      expect(resolves, 1);
      final file = cache.completeFile('shared');
      if (file == null) fail('the download never completed');
      expect(await file.readAsBytes(), edge.body);
    });
  });

  group('AudioCache captures', () {
    test('a complete stream becomes a cache hit', () async {
      final dir = await Directory.systemTemp.createTemp('nt-cache-capture');
      addTearDown(() => dir.delete(recursive: true));
      final cache = AudioCache(
        dirPath: dir.path,
        resolveUrl: (_) async => null,
      );

      final capture = cache.beginCapture(
        'track4',
        0,
        total: _completeStreamBytes,
      );
      if (capture == null) fail('the stream got no capture');
      capture.add([1, 2, 3]);
      capture.add([4, 5, 6]);
      await capture.close();

      final file = cache.completeFile('track4');
      if (file == null) fail('the capture never landed on disk');
      expect(await file.readAsBytes(), [1, 2, 3, 4, 5, 6]);
    });

    test(
      'a short stream is kept for a seek but never served as the track',
      () async {
        final dir = await Directory.systemTemp.createTemp('nt-cache-short');
        addTearDown(() => dir.delete(recursive: true));
        final cache = AudioCache(
          dirPath: dir.path,
          resolveUrl: (_) async => null,
        );

        final capture = cache.beginCapture('track5', 0, total: 100);
        if (capture == null) fail('the short stream got no capture');
        capture.add([1, 2, 3]);
        await capture.close();

        // The track is not complete, so playback never gets it from disk…
        expect(cache.completeFile('track5'), isNull);
        // …but its bytes stay for a seek back, until the next track.
        expect(cache.capturedPrefix('track5')?.length, 3);
        cache.dropCapturesExcept('other');
        expect(dir.listSync(), isEmpty);
      },
    );

    test('a seek that leaves a hole is not captured', () async {
      final dir = await Directory.systemTemp.createTemp('nt-cache-seek');
      addTearDown(() => dir.delete(recursive: true));
      final cache = AudioCache(
        dirPath: dir.path,
        resolveUrl: (_) async => null,
      );
      final first = cache.beginCapture('track6', 0, total: _holeTotalBytes);

      expect(
        cache.beginCapture('track6', _offsetPastTotal, total: _holeTotalBytes),
        isNull,
      );
      if (first == null) fail('the first request got no capture');
      await first.close();
    });
  });

  group('stream proxy cache', () {
    tearDown(StreamProxy.instance.close);

    test('serves a complete file, honoring the range', () async {
      final dir = await Directory.systemTemp.createTemp('nt-cache-proxy');
      addTearDown(() => dir.delete(recursive: true));
      final body = _payload(_cachedBodyBytes);
      File('${dir.path}/cached1.audio').writeAsBytesSync(body);
      final cache = AudioCache(
        dirPath: dir.path,
        resolveUrl: (_) async => null,
      );
      StreamProxy.instance.cache = cache;
      expect(StreamProxy.instance.servesCache, isTrue);

      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final url = await StreamProxy.instance.wrap(
        'http://127.0.0.1:1/never?clen=4096',
        videoId: 'cached1',
      );
      final request = await client.getUrl(Uri.parse(url));
      request.headers.set(HttpHeaders.rangeHeader, 'bytes=100-199');
      final response = await request.close();
      expect(response.statusCode, HttpStatus.partialContent);
      expect(
        response.headers.value(HttpHeaders.contentRangeHeader),
        'bytes 100-199/4096',
      );
      final received = await response.fold<List<int>>(
        <int>[],
        (all, chunk) => all..addAll(chunk),
      );
      expect(received, body.sublist(100, _rangeEndExclusive));
    });

    test(
      'a legacy HLS stream is stripped before the proxy serves it',
      () async {
        final dir = await Directory.systemTemp.createTemp('nt-cache-legacy');
        addTearDown(() => dir.delete(recursive: true));
        final frameA = _adtsFrame(120, 1);
        final frameB = _adtsFrame(130, 2);
        final expected = _concat([frameA, frameB]);
        final file = File('${dir.path}/legacy1.audio')
          ..writeAsBytesSync(_concat([_id3Tag(), frameA, _id3Tag(), frameB]));
        final cache = AudioCache(
          dirPath: dir.path,
          resolveUrl: (_) async => null,
        );
        StreamProxy.instance.cache = cache;
        final client = HttpClient();
        addTearDown(() => client.close(force: true));
        final url = await StreamProxy.instance.cachedUrl('legacy1');

        final response = await (await client.getUrl(Uri.parse(url))).close();
        final body = await response.fold<List<int>>(
          <int>[],
          (all, chunk) => all..addAll(chunk),
        );
        expect(body, expected);
        expect(await file.readAsBytes(), expected);

        final request = await client.getUrl(Uri.parse(url));
        request.headers.set(HttpHeaders.rangeHeader, 'bytes=0-9');
        final ranged = await request.close();
        expect(
          ranged.headers.value(HttpHeaders.contentRangeHeader),
          'bytes 0-9/${expected.length}',
        );
        final slice = await ranged.fold<List<int>>(
          <int>[],
          (all, chunk) => all..addAll(chunk),
        );
        expect(slice, expected.sublist(0, 10));
      },
    );

    test('a tagged file that is not ADTS is left alone', () async {
      final dir = await Directory.systemTemp.createTemp('nt-cache-not-adts');
      addTearDown(() => dir.delete(recursive: true));
      final body = _concat([
        _id3Tag(),
        List<int>.filled(32, 0x42),
      ]);
      final file = File('${dir.path}/other1.audio')..writeAsBytesSync(body);
      final cache = AudioCache(
        dirPath: dir.path,
        resolveUrl: (_) async => null,
      );
      StreamProxy.instance.cache = cache;
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final url = await StreamProxy.instance.cachedUrl('other1');

      final response = await (await client.getUrl(Uri.parse(url))).close();
      final served = await response.fold<List<int>>(
        <int>[],
        (all, chunk) => all..addAll(chunk),
      );
      expect(served, body);
      expect(await file.readAsBytes(), body);
    });

    test('HEAD reports the cached file length, not the source URL', () async {
      final dir = await Directory.systemTemp.createTemp('nt-cache-head');
      addTearDown(() => dir.delete(recursive: true));
      final body = _payload(_cachedBodyBytes);
      File('${dir.path}/cached-head.audio').writeAsBytesSync(body);
      final cache = AudioCache(
        dirPath: dir.path,
        resolveUrl: (_) async => null,
      );
      StreamProxy.instance.cache = cache;
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final url = await StreamProxy.instance.wrap(
        'http://127.0.0.1:1/never?clen=999999',
        videoId: 'cached-head',
      );

      final request = await client.openUrl('HEAD', Uri.parse(url));
      final response = await request.close();
      await response.drain<void>();

      expect(response.statusCode, HttpStatus.ok);
      expect(response.headers.value(HttpHeaders.contentLengthHeader), '4096');
    });

    test('a seek back inside the capture never reaches the edge', () async {
      final dir = await Directory.systemTemp.createTemp('nt-cache-seekback');
      addTearDown(() => dir.delete(recursive: true));
      final cache = AudioCache(
        dirPath: dir.path,
        resolveUrl: (_) async => null,
      );
      StreamProxy.instance.cache = cache;

      // What playback pulled down before the listener seeked away.
      final capture = cache.beginCapture(
        'seek1',
        0,
        total: _seekbackTotalBytes,
      );
      if (capture == null) fail('the seekback track got no capture');
      capture.add(_payload(_seekbackCapturedBytes));
      await capture.close();

      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      // A dead upstream: anything that goes to the network here fails,
      // so a served body can only have come from the capture.
      final url = await StreamProxy.instance.wrap(
        'http://127.0.0.1:1/dead?clen=40000',
        videoId: 'seek1',
      );
      final request = await client.getUrl(Uri.parse(url));
      request.headers.set(HttpHeaders.rangeHeader, 'bytes=5000-');
      final response = await request.close();
      expect(response.statusCode, HttpStatus.partialContent);
      expect(
        response.headers.value(HttpHeaders.contentRangeHeader),
        'bytes 5000-19999/40000',
      );
      final received = await response.fold<List<int>>(
        <int>[],
        (all, chunk) => all..addAll(chunk),
      );
      expect(
        received,
        _payload(_seekbackCapturedBytes).sublist(_seekbackOffset),
      );
    });

    test('a seek past the capture goes to the edge and continues it', () async {
      final dir = await Directory.systemTemp.createTemp('nt-cache-seekfwd');
      addTearDown(() => dir.delete(recursive: true));
      final edge = _Edge(_payload(_proxyBodyKiB * 1024));
      await edge.start();
      addTearDown(() => edge.server.close(force: true));
      final cache = AudioCache(
        dirPath: dir.path,
        resolveUrl: (_) async => null,
      );
      StreamProxy.instance.cache = cache;

      final capture = cache.beginCapture('seek2', 0, total: edge.body.length);
      if (capture == null) fail('the seeked track got no capture');
      capture.add(edge.body.sublist(0, _capturedHeadBytes));
      await capture.close();

      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final url = await StreamProxy.instance.wrap(
        edge.url('seek2'),
        videoId: 'seek2',
      );
      final request = await client.getUrl(Uri.parse(url));
      request.headers.set(HttpHeaders.rangeHeader, 'bytes=4096-');
      final response = await request.close();
      final received = await response.fold<List<int>>(
        <int>[],
        (all, chunk) => all..addAll(chunk),
      );
      expect(received, edge.body.sublist(_capturedHeadBytes));
      expect(edge.requests, 1);

      // The relay continued the capture instead of starting a new one,
      // so the whole track is on disk for the next play.
      var file = cache.completeFile('seek2');
      for (var i = 0; i < _captureLandingPolls && file == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
        file = cache.completeFile('seek2');
      }
      if (file == null) fail('the continued capture never completed');
      expect(await file.readAsBytes(), edge.body);
    });

    test('a range-ignoring edge restarts a capture at byte zero', () async {
      final dir = await Directory.systemTemp.createTemp(
        'nt-cache-ignore-range',
      );
      addTearDown(() => dir.delete(recursive: true));
      final edge = _Edge(_payload(_proxyBodyKiB * 1024))..ignoreRanges = true;
      await edge.start();
      addTearDown(() => edge.server.close(force: true));
      final cache = AudioCache(
        dirPath: dir.path,
        resolveUrl: (_) async => null,
      );
      StreamProxy.instance.cache = cache;
      final capture = cache.beginCapture(
        'ignore-range',
        0,
        total: edge.body.length,
      );
      if (capture == null) fail('the initial capture did not start');
      capture.add(edge.body.sublist(0, _capturedHeadBytes));
      await capture.close();

      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final url = await StreamProxy.instance.wrap(
        edge.url('ignore-range'),
        videoId: 'ignore-range',
      );
      final request = await client.getUrl(Uri.parse(url));
      request.headers.set(
        HttpHeaders.rangeHeader,
        'bytes=$_capturedHeadBytes-',
      );
      final response = await request.close();
      final received = await response.fold<List<int>>(
        <int>[],
        (all, chunk) => all..addAll(chunk),
      );
      expect(received, edge.body);

      var file = cache.completeFile('ignore-range');
      for (var i = 0; i < _captureLandingPolls && file == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
        file = cache.completeFile('ignore-range');
      }
      if (file == null) fail('the restarted capture never completed');
      expect(await file.readAsBytes(), edge.body);
    });

    test(
      'a URL that refused a range is asked for a bounded one next time',
      () async {
        final dir = await Directory.systemTemp.createTemp('nt-cache-strict');
        addTearDown(() => dir.delete(recursive: true));
        final edge = _Edge(_payload(_refusingBodyKiB * 1024));
        await edge.start();
        addTearDown(() => edge.server.close(force: true));
        final cache = AudioCache(
          dirPath: dir.path,
          resolveUrl: (_) async => null,
        );
        StreamProxy.instance.cache = cache;

        final client = HttpClient();
        addTearDown(() => client.close(force: true));
        final url = await StreamProxy.instance.wrap(
          'http://127.0.0.1:${edge.server.port}/deny?clen=${edge.body.length}',
          videoId: 'strict1',
        );
        // The first request discovers the refusal (one wasted round trip)…
        final first = await (await client.getUrl(Uri.parse(url))).close();
        await first.drain<void>();
        expect(edge.requests, 2);
        // …and the next one starts from a bounded range: a seek after the
        // first refusal is one round trip, not two.
        final second = await (await client.getUrl(Uri.parse(url))).close();
        await second.drain<void>();
        expect(edge.requests, 3);
      },
    );

    test('captures what it relays and replays it from disk', () async {
      final dir = await Directory.systemTemp.createTemp('nt-cache-relay');
      addTearDown(() => dir.delete(recursive: true));
      final edge = _Edge(_payload(_proxyBodyKiB * 1024));
      await edge.start();
      addTearDown(() => edge.server.close(force: true));
      final cache = AudioCache(
        dirPath: dir.path,
        resolveUrl: (_) async => null,
      );
      StreamProxy.instance.cache = cache;

      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final url = await StreamProxy.instance.wrap(
        edge.url('relay1'),
        videoId: 'relay1',
      );
      final response = await (await client.getUrl(Uri.parse(url))).close();
      final received = await response.fold<List<int>>(
        <int>[],
        (all, chunk) => all..addAll(chunk),
      );
      expect(received, edge.body);
      // The relay finished, so the capture is promoted; give the sink a
      // moment to land before checking.
      var file = cache.completeFile('relay1');
      for (var i = 0; i < _captureLandingPolls && file == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
        file = cache.completeFile('relay1');
      }
      if (file == null) fail('the relayed capture never completed');
      expect(await file.readAsBytes(), edge.body);

      // Played back from disk: the edge is not asked again.
      final requests = edge.requests;
      final replay = await StreamProxy.instance.wrap(
        'http://127.0.0.1:1/dead?clen=${edge.body.length}',
        videoId: 'relay1',
      );
      final again = await (await client.getUrl(Uri.parse(replay))).close();
      final bytes = await again.fold<List<int>>(
        <int>[],
        (all, chunk) => all..addAll(chunk),
      );
      expect(bytes, edge.body);
      expect(edge.requests, requests);
    });
  });

  group('AudioCache as the interface sees it', () {
    test('a download reports progress and is counted on disk', () async {
      final dir = await Directory.systemTemp.createTemp('nt-cache-progress');
      addTearDown(() => dir.deleteSync(recursive: true));
      final edge = _Edge(_payload(_bigBodyKiB * 1024));
      await edge.start();
      addTearDown(() => edge.server.close(force: true));
      final cache = AudioCache(
        resolveUrl: (id) async => edge.url(id),
        dirPath: dir.path,
      );
      addTearDown(cache.close);

      // Every revision the cache publishes, so the interface can follow the
      // bytes rather than only the finished file.
      var revisions = 0;
      final fractions = <double>[];
      void count() {
        revisions++;
        final fraction = cache.fractionOf('a1');
        if (fraction != null) fractions.add(fraction);
      }

      cache.revision.addListener(count);
      addTearDown(() => cache.revision.removeListener(count));

      final download = cache.download('a1');
      expect(cache.isDownloading('a1'), isTrue);
      await download;

      expect(cache.isCached('a1'), isTrue);
      expect(cache.isDownloading('a1'), isFalse);
      expect(cache.progressOf('a1'), isNull);
      expect(cache.fractionOf('a1'), isNull);
      expect(revisions, greaterThan(1));
      expect(fractions, isNotEmpty);
      expect(fractions.last, 1.0);

      final usage = cache.usage();
      expect(usage.count, 1);
      expect(usage.bytes, _bigBodyKiB * 1024);

      cache.removeDownload('a1');
      expect(cache.isCached('a1'), isFalse);
      expect(cache.usage().count, 0);
    });

    test('a kept download is listed with its info and removed whole', () async {
      final cacheDir = await Directory.systemTemp.createTemp('nt-cache-keep');
      addTearDown(() => cacheDir.deleteSync(recursive: true));
      final downloadsDir = await Directory.systemTemp.createTemp('nt-dl-keep');
      addTearDown(() => downloadsDir.deleteSync(recursive: true));
      final edge = _Edge(_payload(_bigBodyKiB * 1024));
      await edge.start();
      addTearDown(() => edge.server.close(force: true));
      final cache = AudioCache(
        resolveUrl: (id) async => edge.url(id),
        dirPath: cacheDir.path,
        downloadsDirPath: downloadsDir.path,
      );
      addTearDown(cache.close);

      await cache.download(
        'kept1',
        keep: true,
        info: const {'videoId': 'kept1', 'title': 'Kept Song'},
      );

      // Kept outside the cache, with what the manager needs to name it.
      final file = File('${downloadsDir.path}/kept1.audio');
      expect(file.existsSync(), isTrue);
      expect(File('${cacheDir.path}/kept1.audio').existsSync(), isFalse);
      final listed = cache.downloadedTracks();
      expect(listed, hasLength(1));
      expect(listed.single.videoId, 'kept1');
      expect(listed.single.bytes, _bigBodyKiB * 1024);
      expect(listed.single.track?['title'], 'Kept Song');

      cache.removeDownload('kept1');
      expect(file.existsSync(), isFalse);
      expect(
        File('${downloadsDir.path}/kept1.audio.json').existsSync(),
        isFalse,
      );
      expect(cache.downloadedTracks(), isEmpty);
    });

    test('a downloaded track plays from its own URL, off the edge', () async {
      final dir = await Directory.systemTemp.createTemp('nt-cache-url');
      addTearDown(() => dir.deleteSync(recursive: true));
      final edge = _Edge(_payload(_cachedBodyBytes));
      await edge.start();
      addTearDown(() => edge.server.close(force: true));
      final cache = AudioCache(
        resolveUrl: (id) async => edge.url(id),
        dirPath: dir.path,
      );
      addTearDown(cache.close);
      await cache.download('hit1');
      final asked = edge.requests;

      StreamProxy.instance.cache = cache;
      addTearDown(() => StreamProxy.instance.cache = null);
      final url = await StreamProxy.instance.cachedUrl('hit1');
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final response = await (await client.getUrl(Uri.parse(url))).close();
      final body = await response.fold<List<int>>(
        <int>[],
        (all, chunk) => all..addAll(chunk),
      );

      expect(response.statusCode, HttpStatus.ok);
      expect(body, _payload(_cachedBodyBytes));
      // The whole point: no edge request, no resolved URL, no network.
      expect(edge.requests, asked);
    });

    test(
      'a track that is not downloaded answers 404, never the edge',
      () async {
        final dir = await Directory.systemTemp.createTemp('nt-cache-miss');
        addTearDown(() => dir.deleteSync(recursive: true));
        final cache = AudioCache(
          resolveUrl: (id) async => null,
          dirPath: dir.path,
        );
        addTearDown(cache.close);
        StreamProxy.instance.cache = cache;
        addTearDown(() => StreamProxy.instance.cache = null);
        final url = await StreamProxy.instance.cachedUrl('absent');
        final client = HttpClient();
        addTearDown(() => client.close(force: true));
        final response = await (await client.getUrl(Uri.parse(url))).close();
        await response.drain<void>();

        expect(response.statusCode, HttpStatus.notFound);
      },
    );
  });

  group('AudioCache kept downloads', () {
    test('a cache copy is on disk but not a download', () async {
      final cacheDir = await Directory.systemTemp.createTemp('nt-cache-copy');
      addTearDown(() => cacheDir.deleteSync(recursive: true));
      final downloadsDir = await Directory.systemTemp.createTemp('nt-copy-dl');
      addTearDown(() => downloadsDir.deleteSync(recursive: true));
      final cache = AudioCache(
        resolveUrl: (_) async => null,
        dirPath: cacheDir.path,
        downloadsDirPath: downloadsDir.path,
      );
      addTearDown(cache.close);
      File(
        '${cacheDir.path}/a1.audio',
      ).writeAsBytesSync(_payload(_trimFileBytes));

      // Available for playback, and not something the user asked for: the
      // menu still offers Download on it.
      expect(cache.isCached('a1'), isTrue);
      expect(cache.isDownloaded('a1'), isFalse);
    });

    test(
      'keeping a cached copy moves it instead of fetching it again',
      () async {
        final cacheDir = await Directory.systemTemp.createTemp('nt-cache-move');
        addTearDown(() => cacheDir.deleteSync(recursive: true));
        final downloadsDir = await Directory.systemTemp.createTemp(
          'nt-move-dl',
        );
        addTearDown(() => downloadsDir.deleteSync(recursive: true));
        var resolves = 0;
        final cache = AudioCache(
          resolveUrl: (_) async {
            resolves++;

            return null;
          },
          dirPath: cacheDir.path,
          downloadsDirPath: downloadsDir.path,
        );
        addTearDown(cache.close);
        File(
          '${cacheDir.path}/a1.audio',
        ).writeAsBytesSync(_payload(_trimFileBytes));

        await cache.download('a1', keep: true, info: const {'title': 'Moved'});

        // The bytes were already here: no resolve, no transfer.
        expect(resolves, 0);
        expect(File('${cacheDir.path}/a1.audio').existsSync(), isFalse);
        expect(File('${downloadsDir.path}/a1.audio').existsSync(), isTrue);
        expect(cache.isDownloaded('a1'), isTrue);
        expect(cache.downloadedTracks().single.track?['title'], 'Moved');
      },
    );

    test("an automatic download is not reported as the user's", () async {
      final cacheDir = await Directory.systemTemp.createTemp('nt-cache-quiet');
      addTearDown(() => cacheDir.deleteSync(recursive: true));
      final downloadsDir = await Directory.systemTemp.createTemp('nt-quiet-dl');
      addTearDown(() => downloadsDir.deleteSync(recursive: true));
      final gate = Completer<String?>();
      final cache = AudioCache(
        resolveUrl: (_) => gate.future,
        dirPath: cacheDir.path,
        downloadsDirPath: downloadsDir.path,
      );
      addTearDown(cache.close);

      final automatic = cache.download('a1');
      final kept = cache.download('a2', keep: true);

      expect(cache.isDownloading('a1'), isTrue);
      expect(cache.isKeeping('a1'), isFalse);
      expect(cache.isKeeping('a2'), isTrue);

      gate.complete(null);
      await Future.wait([automatic, kept]);
      expect(cache.isKeeping('a2'), isFalse);
    });

    test('a keep request waits for the download already on the wire', () async {
      final cacheDir = await Directory.systemTemp.createTemp('nt-cache-join');
      addTearDown(() => cacheDir.deleteSync(recursive: true));
      final downloadsDir = await Directory.systemTemp.createTemp('nt-join-dl');
      addTearDown(() => downloadsDir.deleteSync(recursive: true));
      final edge = _Edge(_payload(_bigBodyKiB * 1024));
      await edge.start();
      addTearDown(() => edge.server.close(force: true));
      var resolves = 0;
      final cache = AudioCache(
        resolveUrl: (id) async {
          resolves++;

          return edge.url(id);
        },
        dirPath: cacheDir.path,
        downloadsDirPath: downloadsDir.path,
      );
      addTearDown(cache.close);

      final automatic = cache.download('a1');
      final kept = cache.download('a1', keep: true);
      await Future.wait([automatic, kept]);

      // One transfer: the kept request took what the automatic one landed.
      expect(resolves, 1);
      expect(cache.isDownloaded('a1'), isTrue);
      expect(File('${downloadsDir.path}/a1.audio').existsSync(), isTrue);
      expect(File('${cacheDir.path}/a1.audio').existsSync(), isFalse);
    });
  });
}
