import 'dart:io';
import 'dart:math' show min;

import 'package:flutter_test/flutter_test.dart';

import 'package:nixietube/core/player/stream_proxy.dart';

/// Bytes the fake edge serves before refusing every later range.
const _wall = 1024 * 1024;

/// Size of one bounded response from the fake edge.
const _chunk = 100 * 1024;

/// Whole size the fake edge claims for its file.
const _total = 2 * _wall;

void main() {
  late HttpServer upstream;
  late List<int> askedStarts;

  setUp(() async {
    askedStarts = <int>[];
    upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    upstream.listen((request) async {
      final range = request.headers.value(HttpHeaders.rangeHeader) ?? '';
      final match = RegExp(r'bytes=(\d+)-').firstMatch(range);
      final start = int.tryParse(match?.group(1) ?? '') ?? 0;
      askedStarts.add(start);
      if (start >= _wall) {
        request.response.statusCode = HttpStatus.forbidden;
        await request.response.close();

        return;
      }
      final end = min(start + _chunk, _wall) - 1;
      request.response.statusCode = HttpStatus.partialContent;
      request.response.headers.set(
        HttpHeaders.contentRangeHeader,
        'bytes $start-$end/$_total',
      );
      request.response.headers.set(
        HttpHeaders.contentLengthHeader,
        '${end - start + 1}',
      );
      request.response.add(List<int>.filled(end - start + 1, 0));
      await request.response.close();
    });
  });

  tearDown(() async {
    await upstream.close(force: true);
    await StreamProxy.instance.close();
  });

  Future<({int status, int bytes})> get(String url, String range) async {
    final client = HttpClient();
    try {
      final request = await client.getUrl(Uri.parse(url));
      request.headers.set(HttpHeaders.rangeHeader, range);
      final response = await request.close();
      var bytes = 0;
      await for (final chunk in response) {
        bytes += chunk.length;
      }

      return (status: response.statusCode, bytes: bytes);
    } finally {
      client.close(force: true);
    }
  }

  test('a refused continuation is held for a source switch', () async {
    StreamProxy.instance.stallHold = const Duration(milliseconds: 50);
    final stalls = <(String, int)>[];
    StreamProxy.instance.onStreamStalled = (videoId, offset) async {
      stalls.add((videoId, offset));
    };
    final url = await StreamProxy.instance.wrap(
      'http://127.0.0.1:${upstream.port}/media',
      videoId: 'v1',
    );

    final head = await get(url, 'bytes=0-');
    expect(head.status, HttpStatus.partialContent);
    var offset = head.bytes;
    while (offset < _wall) {
      final part = await get(url, 'bytes=$offset-');
      expect(part.status, HttpStatus.partialContent);
      expect(part.bytes, greaterThan(0));
      offset += part.bytes;
    }
    expect(offset, _wall);

    final tail = await get(url, 'bytes=$_wall-');
    expect(stalls, [('v1', _wall)]);
    // Held open, then closed empty: the refusal itself is never relayed.
    expect(tail.status, HttpStatus.ok);
    expect(tail.bytes, 0);
  });

  test('a suffix range stays a suffix when bounded', () async {
    final ranges = <String>[];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      final range = request.headers.value(HttpHeaders.rangeHeader) ?? '';
      ranges.add(range);
      if (ranges.length == 1) {
        request.response.statusCode = HttpStatus.forbidden;
      } else {
        request.response.statusCode = HttpStatus.partialContent;
        request.response.headers.contentLength = 0;
      }
      await request.response.close();
    });
    final url = await StreamProxy.instance.wrap(
      'http://127.0.0.1:${server.port}/media?clen=1000',
      videoId: 'v1',
    );

    await get(url, 'bytes=-100');

    expect(ranges, ['bytes=-100', 'bytes=900-999']);
  });

  test('a refusal at the start is not held', () async {
    StreamProxy.instance.stallHold = const Duration(milliseconds: 50);
    var stalls = 0;
    StreamProxy.instance.onStreamStalled = (videoId, offset) async {
      stalls++;
    };
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      request.response.statusCode = HttpStatus.forbidden;
      await request.response.close();
    });
    final dead = await StreamProxy.instance.wrap(
      'http://127.0.0.1:${server.port}/media',
      videoId: 'v1',
    );
    final answer = await get(dead, 'bytes=0-');
    expect(stalls, 0);
    expect(answer.status, HttpStatus.forbidden);
  });
}
