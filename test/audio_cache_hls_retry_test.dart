import 'dart:convert' show latin1;
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nixietube/core/player/audio_cache.dart';

const _initBytes = 100;
const _seg0End = 2100;
const _seg1End = 3600;
const _bodyBytes = 5000;
const _bytePatternModulus = 251;

Uint8List _payload(int length) {
  final bytes = Uint8List(length);
  for (var i = 0; i < length; i++) {
    bytes[i] = i % _bytePatternModulus;
  }

  return bytes;
}

/// A raw HTTP edge that can deliver half a segment and then leave the
/// client waiting. Every response says `Connection: close`, so a retry can
/// never inherit the previous response's parser state.
class _RawHlsEdge {
  _RawHlsEdge(this.body);

  final Uint8List body;
  final Map<String, int> attempts = {};
  bool emptyFirstSeg2 = false;
  int seg2Attempts = 0;
  late final ServerSocket server;

  String get manifestUrl => 'http://127.0.0.1:${server.port}/master.m3u8';

  Future<void> start() async {
    server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    server.listen(_handle);
  }

  Future<void> _handle(Socket socket) async {
    try {
      final request = await _readRequest(socket);
      final path = request?.split(' ').elementAt(1) ?? '/';
      switch (path) {
        case '/master.m3u8':
          await _sendText(
            socket,
            '#EXTM3U\n'
            '#EXT-X-MEDIA:URI="/media.m3u8",TYPE=AUDIO,GROUP-ID="a",NAME="Default",DEFAULT=YES\n'
            '#EXT-X-STREAM-INF:BANDWIDTH=160000,CODECS="mp4a.40.2",AUDIO="a"\n'
            '/media.m3u8\n',
          );
        case '/media.m3u8':
          await _sendText(
            socket,
            '#EXTM3U\n#EXT-X-TARGETDURATION:10\n'
            '#EXT-X-MAP:URI="/init.mp4"\n'
            '#EXTINF:5,\n/seg0.mp4\n#EXTINF:5,\n/seg1.mp4\n'
            '#EXTINF:5,\n/seg2.mp4\n#EXT-X-ENDLIST\n',
          );
        case '/init.mp4':
          await _send(socket, body.sublist(0, _initBytes));
        case '/seg0.mp4':
          await _send(socket, body.sublist(_initBytes, _seg0End));
        case '/seg1.mp4':
          final attempt = (attempts[path] ?? 0) + 1;
          attempts[path] = attempt;
          final slice = body.sublist(_seg0End, _seg1End);
          if (attempt == 1) {
            final partial = slice.sublist(0, slice.length ~/ 2);
            socket.write(
              'HTTP/1.1 200 OK\r\n'
              'Content-Length: ${slice.length}\r\n'
              'Connection: close\r\n\r\n',
            );
            socket.add(partial);
            await socket.flush();
            await Future<void>.delayed(const Duration(milliseconds: 100));
            socket.destroy();

            return;
          }
          await _send(socket, slice);
        case '/seg2.mp4':
          seg2Attempts++;
          if (emptyFirstSeg2 && seg2Attempts == 1) {
            socket.write(
              'HTTP/1.1 200 OK\r\nConnection: close\r\n\r\n',
            );
            await socket.flush();
            await socket.close();

            return;
          }
          await _send(socket, body.sublist(_seg1End, _bodyBytes));
        default:
          socket.write(
            'HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\n'
            'Connection: close\r\n\r\n',
          );
          await socket.flush();
          await socket.close();
      }
    } on Object catch (_) {
      socket.destroy();
    }
  }

  Future<String?> _readRequest(Socket socket) async {
    final bytes = <int>[];
    await for (final chunk in socket) {
      bytes.addAll(chunk);
      final text = latin1.decode(bytes);
      if (text.contains('\r\n\r\n')) return text;
    }

    return null;
  }

  Future<void> _sendText(Socket socket, String text) => _send(
    socket,
    latin1.encode(text),
    contentType: 'application/vnd.apple.mpegurl',
  );

  Future<void> _send(
    Socket socket,
    List<int> bytes, {
    String contentType = 'application/octet-stream',
  }) async {
    socket.write(
      'HTTP/1.1 200 OK\r\n'
      'Content-Length: ${bytes.length}\r\n'
      'Content-Type: $contentType\r\n'
      'Connection: close\r\n\r\n',
    );
    socket.add(bytes);
    await socket.flush();
    await socket.close();
  }
}

void main() {
  test('a failed HLS segment attempt cannot duplicate its prefix', () async {
    final dir = await Directory.systemTemp.createTemp('nt-hls-raw-retry');
    addTearDown(() => dir.delete(recursive: true));
    final edge = _RawHlsEdge(_payload(_bodyBytes));
    await edge.start();
    addTearDown(() => edge.server.close());
    final cache = AudioCache(
      dirPath: dir.path,
      resolveUrl: (_) async => null,
      resolveHlsUrl: (_) async => edge.manifestUrl,
      readIdleTimeout: const Duration(milliseconds: 30),
    );
    addTearDown(cache.close);

    await cache.download('track');

    final file = cache.completeFile('track');
    if (file == null) fail('the retried HLS download never completed');
    expect(await file.readAsBytes(), edge.body);
    expect(edge.attempts['/seg1.mp4'], 2);
  });

  test('an empty HLS segment response is retried', () async {
    final dir = await Directory.systemTemp.createTemp('nt-hls-empty-retry');
    addTearDown(() => dir.delete(recursive: true));
    final edge = _RawHlsEdge(_payload(_bodyBytes))..emptyFirstSeg2 = true;
    await edge.start();
    addTearDown(() => edge.server.close());
    final cache = AudioCache(
      dirPath: dir.path,
      resolveUrl: (_) async => null,
      resolveHlsUrl: (_) async => edge.manifestUrl,
      readIdleTimeout: const Duration(milliseconds: 30),
    );
    addTearDown(cache.close);

    await cache.download('track');

    final file = cache.completeFile('track');
    if (file == null) fail('the empty segment was not retried');
    expect(await file.readAsBytes(), edge.body);
    expect(edge.seg2Attempts, 2);
  });

  test(
    'a response header that never arrives does not pin a download',
    () async {
      final dir = await Directory.systemTemp.createTemp('nt-header-stall');
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final sockets = <Socket>[];
      server.listen((socket) {
        sockets.add(socket);
        socket.listen((_) {});
      });
      final cache = AudioCache(
        dirPath: dir.path,
        resolveUrl: (_) async => 'http://127.0.0.1:${server.port}/track?clen=4',
        readIdleTimeout: const Duration(milliseconds: 40),
      );
      addTearDown(() async {
        cache.close();
        for (final socket in sockets) {
          socket.destroy();
        }
        await server.close();
        await dir.delete(recursive: true);
      });

      await cache.download('track').timeout(const Duration(milliseconds: 500));

      expect(cache.completeFile('track'), isNull);
    },
  );
}
