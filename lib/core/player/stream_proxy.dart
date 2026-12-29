// Loopback stream proxy for the media engines.
//
// The client's range is passed through unchanged: the direct URLs
// (TVHTML5, yt-dlp's WEB_EMBEDDED_PLAYER) answer one open-ended range
// with the whole rest of the file, so a track plays to the end on a
// single request.
//
// Cipher-solved `svpuc` URLs are stricter: they refuse open ranges and
// serve about 1 MB per URL before the edge 403s. For those the proxy
// falls back to bounded 256 KB chunks and, when the edge refuses one,
// asks the resolver for a fresh URL for the same video and retries.
// The client keeps using the same loopback URL either way.
//
// The proxy listens on 127.0.0.1 only and keeps a random token in the
// path, so other local processes cannot use it as an open relay.

import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:nixietube/core/player/audio_cache.dart';
import 'package:nixietube/sys/log.dart';

const _log = TaggedLog('proxy');

/// Desktop-only loopback proxy that makes open-range clients work with
/// signed YouTube media URLs.
class StreamProxy {
  StreamProxy._();

  /// The one proxy the app streams through, started on first use and shared by
  /// the player and the cache.
  static final StreamProxy instance = StreamProxy._();

  /// Resolves a fresh raw URL for `videoId`. Wired by the app to the
  /// stream resolver; the proxy uses it when the edge refuses a chunk.
  Future<String?> Function(String videoId)? resolveFresh;

  /// Called when the edge refuses the bytes past a mid-stream offset even
  /// after a fresh URL was minted: the track and the byte offset reached.
  ///
  /// The player answers by reopening the track over its HLS manifest,
  /// whose segments are separate requests. The refused request is held
  /// open while it does: closing it would let the backend slide into the
  /// next playlist entry and drop the rest of the song.
  Future<void> Function(String videoId, int offset)? onStreamStalled;

  /// How long a stalled continuation is held open for that switch.
  /// Injectable so a test does not wait it out.
  Duration stallHold = const Duration(seconds: 20);

  /// Track cache. When set, a complete cached file is served without
  /// touching the network, and the streams that are not cached yet are
  /// captured as they are relayed.
  AudioCache? cache;

  Future<HttpServer>? _starting;
  HttpServer? _server;
  HttpClient? _client;
  static const _tokenAlphabet = 'abcdefghijklmnopqrstuvwxyz0123456789';

  /// Characters in the per-session token: enough that a loopback URL is not
  /// guessable from another one.
  static const _tokenLength = 16;
  final String _token = List.generate(
    _tokenLength,
    (_) => _tokenAlphabet[Random.secure().nextInt(_tokenAlphabet.length)],
  ).join();

  /// Original URL → fresh URL, so the client's next request (same `s`
  /// parameter) uses the new URL without a re-resolve.
  final Map<String, String> _freshByOriginal = {};
  static const _maxFresh = 32;

  /// Media URLs that answered a range request with 403, so every later
  /// request for them is bounded from the start instead of spending a
  /// round trip on a range the edge will refuse again.
  final Set<String> _strictUrls = {};
  static const _maxStrict = 32;

  /// Connecting to the edge is bounded, and so is waiting for its headers:
  /// a URL the edge has quietly stopped answering would otherwise leave the
  /// engine waiting on a request that never resolves.
  static const _connectTimeout = Duration(seconds: 10);
  static const _headerTimeout = Duration(seconds: 20);
  static const _idleTimeout = Duration(seconds: 20);
  static const _bodyIdleTimeout = Duration(seconds: 30);

  /// The track whose bytes the capture holds, so a track change can drop
  /// what the previous one left behind.
  String? _lastTrack;

  /// The chunk size in kibibytes: the quarter of a megabyte those URLs
  /// hand out.
  static const _chunkSizeKiB = 256;

  /// Rewrites a range to a bounded chunk, for the URLs that refuse an
  /// open-ended one.
  ///
  /// Those URLs serve fixed-size chunks only: a range covering the whole
  /// file is refused too. The client asks for `bytes=<n>-`, so cap the
  /// end one chunk ahead; it then asks for the next chunk when it needs
  /// more.
  static const _chunkSize = _chunkSizeKiB * 1024;

  /// Whether resolved audio should be routed through the proxy even when
  /// its URL serves ranges directly: only then can the cache see it.
  bool get servesCache => cache?.enabled ?? false;

  /// Returns a loopback URL that proxies [url]. [videoId] lets the
  /// proxy re-resolve when the URL's 1 MB budget runs out.
  Future<String> wrap(String url, {String? videoId}) async {
    final server = await _serverOrStart();
    final query = {
      's': url,
      if (videoId != null && videoId.isNotEmpty) 'v': videoId,
    };

    return 'http://127.0.0.1:${server.port}/$_token'
        '?${Uri(queryParameters: query).query}';
  }

  /// A loopback URL that serves [videoId]'s cached file with no upstream at
  /// all.
  ///
  /// The point of a downloaded track is playing it with the network down, and
  /// a signed media URL would have to be resolved first — the resolve is the
  /// step that fails. This URL carries the track, not a source: the proxy
  /// answers from the file or not at all.
  Future<String> cachedUrl(String videoId) async {
    final server = await _serverOrStart();
    final query = Uri(queryParameters: {'c': videoId}).query;

    return 'http://127.0.0.1:${server.port}/$_token?$query';
  }

  /// Stops the proxy and closes its client.
  Future<void> close() async {
    final started = _starting;
    _starting = null;
    final server = _server;
    _server = null;
    await server?.close(force: true);
    // A start still in flight has no server yet: wait for it so the
    // socket it is binding is closed rather than leaked, and never handed
    // to the next caller.
    if (started != null) {
      try {
        await (await started).close(force: true);
      } on Object catch (_) {}
    }
    _client?.close(force: true);
    _client = null;
    _freshByOriginal.clear();
    _strictUrls.clear();
    _lastTrack = null;
    resolveFresh = null;
    onStreamStalled = null;
    cache = null;
  }

  /// The bound server, starting it once. Concurrent callers share one
  /// [HttpServer.bind]: the second one would otherwise race the first and
  /// leave a socket listening with nobody serving it.
  Future<HttpServer> _serverOrStart() async {
    final running = _server;
    if (running != null) return running;
    final starting = _starting ??= _start();
    try {
      return _server ??= await starting;
    } catch (_) {
      // A failed bind leaves nothing to share: the next call retries.
      _starting = null;
      rethrow;
    }
  }

  Future<HttpServer> _start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final client = HttpClient()
      ..autoUncompress = false
      ..connectionTimeout = _connectTimeout
      ..idleTimeout = _idleTimeout;
    _client = client;
    server.listen((request) {
      unawaited(_handle(request, client));
    });
    _log.d('stream proxy on 127.0.0.1:${server.port}');

    return server;
  }

  Future<void> _handle(HttpRequest request, HttpClient client) async {
    final response = request.response;
    try {
      if (request.uri.path != '/$_token') {
        response.statusCode = HttpStatus.notFound;
        await response.close();

        return;
      }
      final cachedId = request.uri.queryParameters['c'];
      if (cachedId != null) {
        await _serveCached(request, cachedId);

        return;
      }
      final original = request.uri.queryParameters['s'];
      final parsedOriginal = original == null ? null : Uri.tryParse(original);
      if (original == null ||
          parsedOriginal == null ||
          parsedOriginal.host.isEmpty) {
        response.statusCode = HttpStatus.badRequest;
        await response.close();

        return;
      }
      final videoId = request.uri.queryParameters['v'];

      // A new track: the bytes captured for the previous one are of no
      // further use, and only the playing track's are.
      final track = videoId ?? '';
      if (track.isNotEmpty && track != _lastTrack) {
        _lastTrack = track;
        cache?.dropCapturesExcept(track);
      }

      final cached = cache?.completeFile(videoId ?? '');
      if (cached != null) {
        _log.d('$track served from the cache');
        await _serveFile(request, cached);

        return;
      }

      if (request.method == 'HEAD') {
        final clen = int.tryParse(parsedOriginal.queryParameters['clen'] ?? '');
        response.statusCode = HttpStatus.ok;
        if (clen != null && clen > 0) {
          response.headers.set(HttpHeaders.contentLengthHeader, clen);
        }
        response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
        await response.close();

        return;
      }

      final clientRange = request.headers.value(HttpHeaders.rangeHeader);
      var target = _freshByOriginal[original] ?? original;
      var targetClen = int.tryParse(
        Uri.parse(target).queryParameters['clen'] ?? '',
      );

      // A seek back into what the track already played is answered from
      // the capture on disk: those bytes came down the wire once, and
      // asking the edge for them again is what made a backward seek sit
      // silent through a round trip (or a re-resolve) while it waited.
      final captured = cache?.capturedPrefix(track, total: targetClen);
      if (captured != null &&
          await _serveCaptured(
            request,
            captured,
            track: track,
            total: targetClen,
          )) {
        return;
      }

      var fetched = await _fetch(
        client,
        request.method,
        target,
        clientRange,
        targetClen,
      );

      final resolver = resolveFresh;
      if (fetched.response.statusCode == HttpStatus.forbidden &&
          resolver != null &&
          videoId != null) {
        final fresh = await resolver(videoId);
        if (fresh != null && fresh.isNotEmpty && fresh != target) {
          _rememberFresh(original, fresh);
          await _discard(fetched.response);
          target = fresh;
          targetClen = int.tryParse(
            Uri.parse(fresh).queryParameters['clen'] ?? '',
          );
          fetched = await _fetch(
            client,
            request.method,
            fresh,
            clientRange,
            targetClen,
          );
        }
      }

      final upstream = fetched.response;
      // The edge cut a stream that was already running: the bytes before
      // this offset came from it, and a fresh URL was refused too. Hold the
      // request while the player swaps the track over to another source,
      // so the backend does not take the refusal as the end of the song.
      final cutAt = _requestedStart(clientRange);
      if (upstream.statusCode == HttpStatus.forbidden &&
          cutAt != null &&
          cutAt > 0 &&
          videoId != null &&
          onStreamStalled != null) {
        // The refused upstream goes first: the hold below can last as
        // long as the source switch takes, and its connection is done.
        await _discard(upstream);
        await _holdStalled(videoId, cutAt);
        try {
          await response.close();
        } on Object catch (_) {}

        return;
      }
      _log.d(
        '$track ${request.method} range=${fetched.range ?? '(none)'} '
        'clen=$targetClen -> ${upstream.statusCode}',
      );
      response.statusCode = upstream.statusCode;
      for (final header in const [
        'content-type',
        'content-length',
        'content-range',
        'accept-ranges',
        'cache-control',
        'expires',
      ]) {
        final values = upstream.headers.value(header);
        if (values != null) response.headers.set(header, values);
      }
      // Capture what the engine is already streaming, so a track played
      // once is on disk for the next time without a second download.
      final serveable =
          upstream.statusCode == HttpStatus.ok ||
          upstream.statusCode == HttpStatus.partialContent;
      final capture = (request.method == 'GET' && videoId != null && serveable)
          ? cache?.beginCapture(
              videoId,
              _startOf(upstream, clientRange),
              total: targetClen,
            )
          : null;
      if (capture == null) {
        await _pipeBody(response, _relay(upstream));
      } else {
        try {
          await _pipeBody(
            response,
            _relay(
              upstream.map((chunk) {
                capture.add(chunk);

                return chunk;
              }),
            ),
          );
        } finally {
          await capture.close();
        }
      }
    } on Object catch (error) {
      _log.w('proxy request failed: $error');
      try {
        response.statusCode = HttpStatus.badGateway;
        await response.close();
      } on Object catch (_) {}
    }
  }

  /// Answers a request for [videoId]'s cached file, and 404s when there is
  /// none.
  ///
  /// Nothing here reaches for the network: a downloaded track is the one
  /// thing that can play without it, and a missing file has to fail rather
  /// than quietly start streaming.
  Future<void> _serveCached(HttpRequest request, String videoId) async {
    final response = request.response;
    final file = cache?.completeFile(videoId);
    if (file == null) {
      _log.d('$videoId not cached: nothing to serve');
      response.statusCode = HttpStatus.notFound;
      await response.close();

      return;
    }
    if (_lastTrack != videoId) {
      _lastTrack = videoId;
      cache?.dropCapturesExcept(videoId);
    }
    _log.d('$videoId served from the cache, no upstream');
    await _serveFile(request, file);
  }

  /// Relays [body] into [response] and closes it whatever happens, so a
  /// stalled or failed body cannot leave the client waiting on a response
  /// that is never finished.
  Future<void> _pipeBody(HttpResponse response, Stream<List<int>> body) async {
    try {
      await response.addStream(body);
    } finally {
      try {
        await response.close();
      } on Object catch (_) {}
    }
  }

  /// Relays [body], giving up when no byte arrives for [_bodyIdleTimeout].
  ///
  /// The upstream client's `idleTimeout` only expires connections sitting in
  /// the pool; an in-flight response whose socket goes quiet never times out
  /// on its own. Without this the request handler waits for the OS to give
  /// up (minutes), and with capture on, its `.part` stays claimed the whole
  /// time: `trim()` and `dropCapturesExcept()` skip it, and `beginCapture()`
  /// refuses the track.
  Stream<List<int>> _relay(Stream<List<int>> body) => body.timeout(
    _bodyIdleTimeout,
    onTimeout: (sink) => sink.addError(
      TimeoutException('upstream body stalled', _bodyIdleTimeout),
    ),
  );

  /// Opens [target] with the client's own range first. Only when the edge
  /// refuses it does the request fall back to a bounded chunk: an
  /// open-ended range that is accepted streams the whole rest of the
  /// file, which is what keeps a track playing past the first megabyte.
  ///
  /// A URL that refused a range once keeps refusing it, so the refusal is
  /// remembered and the next request goes straight to the bounded chunk:
  /// after a seek that round trip is time the listener spends in silence.
  Future<({HttpClientResponse response, String? range})> _fetch(
    HttpClient client,
    String method,
    String target,
    String? clientRange,
    int? contentLength,
  ) async {
    final bounded = _boundedRange(clientRange, contentLength);
    if (bounded != clientRange && _strictUrls.contains(target)) {
      return (
        response: await _open(client, method, target, bounded),
        range: bounded,
      );
    }
    final upstream = await _open(client, method, target, clientRange);
    if (upstream.statusCode != HttpStatus.forbidden) {
      return (response: upstream, range: clientRange);
    }
    _rememberStrict(target);
    if (bounded == clientRange) {
      return (response: upstream, range: clientRange);
    }
    await _discard(upstream);

    return (
      response: await _open(client, method, target, bounded),
      range: bounded,
    );
  }

  /// Serves the part of a range that [prefix] already holds on disk.
  ///
  /// Returns false when the request does not start inside the captured
  /// bytes — a forward seek into territory that still has to be fetched —
  /// so the caller falls through to the network. The response ends where
  /// the capture does, and the client asks for the rest, which is exactly
  /// the offset the capture continues from.
  Future<bool> _serveCaptured(
    HttpRequest request,
    ({File file, int length}) prefix, {
    required String track,
    int? total,
  }) async {
    final range = request.headers.value(HttpHeaders.rangeHeader);
    final match = range == null
        ? null
        : RegExp(r'bytes=(\d*)-(\d*)').firstMatch(range);
    final start = int.tryParse(match?.group(1) ?? '');
    if (start == null || start >= prefix.length) return false;
    final requestedEnd = int.tryParse(match?.group(2) ?? '');
    final last = prefix.length - 1;
    final end = requestedEnd == null || requestedEnd > last
        ? last
        : requestedEnd;
    final response = request.response;
    response.statusCode = HttpStatus.partialContent;
    response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
    response.headers.set('content-type', 'audio/mp4');
    response.headers.set(
      HttpHeaders.contentRangeHeader,
      'bytes $start-$end/${total ?? '*'}',
    );
    response.headers.set(HttpHeaders.contentLengthHeader, '${end - start + 1}');
    _log.d(
      '$track $start-$end from the capture '
      '(${prefix.length} bytes held)',
    );
    try {
      await response.addStream(prefix.file.openRead(start, end + 1));
      await response.close();
    } on Object catch (error) {
      // The headers are already out, so this request cannot be answered
      // again: a second response on it throws and leaves it unclosed. Cut
      // the body short and let the client's next request take the network.
      _log.d('capture serve failed: $error');
      try {
        await response.close();
      } on Object catch (_) {}
    }

    return true;
  }

  /// Releases a refused response's connection without blocking the
  /// request that replaces it.
  Future<void> _discard(HttpClientResponse response) async {
    try {
      await response.drain<void>();
    } on Object catch (_) {}
  }

  /// Serves [file] to [request], honoring its range so the engine can seek
  /// inside a cached track.
  Future<void> _serveFile(HttpRequest request, File file) async {
    await cache?.sanitizeStoredFile(file);
    final response = request.response;
    final total = await file.length();
    response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
    response.headers.set('content-type', 'audio/mp4');
    final range = request.headers.value(HttpHeaders.rangeHeader);
    final match = range == null
        ? null
        : RegExp(r'bytes=(\d*)-(\d*)').firstMatch(range);
    if (match == null || total == 0) {
      response.statusCode = HttpStatus.ok;
      response.headers.set(HttpHeaders.contentLengthHeader, '$total');
      if (request.method == 'HEAD') {
        await response.close();

        return;
      }
      await response.addStream(file.openRead());
      await response.close();

      return;
    }
    final requestedStart = int.tryParse(match.group(1) ?? '');
    final suffix = int.tryParse(match.group(2) ?? '');
    // `bytes=-N` asks for the last N bytes, not for the first N.
    final start =
        requestedStart ??
        (suffix == null ? 0 : (total - suffix < 0 ? 0 : total - suffix));
    if (start >= total) {
      response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
      response.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$total');
      response.headers.set(HttpHeaders.contentLengthHeader, '0');
      await response.close();

      return;
    }
    final requestedEnd = requestedStart == null ? null : suffix;
    final end = (requestedEnd ?? total - 1).clamp(start, total - 1);
    response.statusCode = HttpStatus.partialContent;
    response.headers.set(
      HttpHeaders.contentRangeHeader,
      'bytes $start-$end/$total',
    );
    response.headers.set(HttpHeaders.contentLengthHeader, '${end - start + 1}');
    if (request.method == 'HEAD') {
      await response.close();

      return;
    }
    await response.addStream(file.openRead(start, end + 1));
    await response.close();
  }

  /// Where in the file [upstream] starts, for the capture: the offset the
  /// engine asked for, or 0 when it asked for everything.
  int _startOf(HttpClientResponse upstream, String? clientRange) {
    // A 200 answers the whole representation even when the client asked for
    // a range. Its body starts at zero, not at the requested offset.
    if (upstream.statusCode == HttpStatus.ok) return 0;
    final served = upstream.headers.value(HttpHeaders.contentRangeHeader);
    final fromServed = served == null
        ? null
        : RegExp(r'bytes (\d+)-').firstMatch(served);
    if (fromServed != null) {
      return int.tryParse(fromServed.group(1) ?? '') ?? 0;
    }
    if (clientRange == null) return 0;
    final match = RegExp(r'bytes=(\d+)-').firstMatch(clientRange);

    return int.tryParse(match?.group(1) ?? '') ?? 0;
  }

  Future<HttpClientResponse> _open(
    HttpClient client,
    String method,
    String target,
    String? range,
  ) async {
    final upstream = await client
        .openUrl(method, Uri.parse(target))
        .timeout(_connectTimeout);
    upstream.headers.set(
      HttpHeaders.userAgentHeader,
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64)',
    );
    upstream.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
    if (range != null) {
      upstream.headers.set(HttpHeaders.rangeHeader, range);
    }
    try {
      return await upstream.close().timeout(_headerTimeout);
    } on TimeoutException {
      upstream.abort();
      rethrow;
    }
  }

  void _rememberFresh(String original, String fresh) {
    _freshByOriginal[original] = fresh;
    if (_freshByOriginal.length > _maxFresh) {
      _freshByOriginal.remove(_freshByOriginal.keys.first);
    }
  }

  void _rememberStrict(String target) {
    if (!_strictUrls.add(target)) return;
    if (_strictUrls.length > _maxStrict) {
      _strictUrls.remove(_strictUrls.first);
    }
  }

  /// Holds a refused continuation open while the player switches the track
  /// over, bounded by [stallHold] so a recovery that never answers cannot
  /// pin the connection.
  Future<void> _holdStalled(String videoId, int offset) async {
    final stalled = onStreamStalled;
    if (stalled == null) return;
    _log.d('$videoId stalled at $offset: holding for a source switch');
    await Future.any<void>([
      Future<void>.sync(() => stalled(videoId, offset)),
      Future<void>.delayed(stallHold),
    ]).catchError((Object _) {});
  }

  /// Byte offset a client's range starts at: 0 with no range, null for a
  /// suffix range (`bytes=-N`), which names no start.
  static int? _requestedStart(String? range) {
    if (range == null) return 0;
    final match = RegExp(r'bytes=(\d+)-').firstMatch(range);

    return int.tryParse(match?.group(1) ?? '');
  }

  String? _boundedRange(String? range, int? contentLength) {
    final clen = contentLength;
    if (clen == null || clen <= 0) return range;
    final match = range == null
        ? null
        : RegExp(r'bytes=(\d*)-(\d*)').firstMatch(range);
    final first = match?.group(1);
    final second = match?.group(2);
    if (first != null && first.isEmpty) {
      // `bytes=-N` names the last N bytes, not a range starting at zero.
      final suffix = int.tryParse(second ?? '');
      if (suffix != null && suffix > 0) {
        final length = min(suffix, _chunkSize);
        final start = length >= clen ? 0 : clen - length;

        return 'bytes=$start-${clen - 1}';
      }
    }
    final start = int.tryParse(first ?? '') ?? 0;
    final requestedEnd = int.tryParse(second ?? '');
    var end = requestedEnd ?? (start + _chunkSize - 1);
    if (end < start) end = start;
    if (end > start + _chunkSize - 1) end = start + _chunkSize - 1;
    if (end >= clen) end = clen - 1;
    if (start >= clen) return 'bytes=${clen - 1}-${clen - 1}';

    return 'bytes=$start-$end';
  }
}
