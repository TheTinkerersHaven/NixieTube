import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/sys/spotify_canvas.dart';
import 'package:nixietube/sys/sys_config.dart';
import 'package:nixietube/ui/widgets/canvas_backdrop.dart';
import 'package:nixietube/ui/widgets/spotify_login_dialog.dart';

import 'mock_dio.dart';

const _sampleTotpBaseMs = 1700000000000;
const _sampleTotpNextMs = 1700000060000;
const _sampleTokenTtlMs = 3600000;

Track _sampleTrack({
  String videoId = 'vid-1',
  String title = 'Midnight City',
  String artist = 'M83',
  int durationSec = 243,
}) => Track(
  videoId: videoId,
  title: title,
  artists: [ArtistRef(artist)],
  durationSec: durationSec,
);

void main() {
  group('Spotify Canvas helpers', () {
    test('generateSpotifyTotp produces deterministic 6-digit codes', () {
      const secret = [12, 56, 76, 33, 88, 44];
      final a = generateSpotifyTotp(secret, _sampleTotpBaseMs);
      final b = generateSpotifyTotp(secret, _sampleTotpBaseMs);
      final c = generateSpotifyTotp(secret, _sampleTotpNextMs);

      expect(a, hasLength(6));
      expect(int.tryParse(a), isNotNull);
      expect(a, equals(b));
      expect(a, isNot(equals(c)));
    });

    test('buildSpotifyCanvasQueryBody uses Pathfinder v2 canvas payload', () {
      final body = buildSpotifyCanvasQueryBody(
        trackId: '1eyzqe2QqGZUmfcPZtrIyt',
        sha256Hash: defaultSpotifyCanvasSha256Hash,
      );

      expect(body['operationName'], equals('canvas'));
      expect(
        body['variables'],
        equals({
          'trackUri': 'spotify:track:1eyzqe2QqGZUmfcPZtrIyt',
        }),
      );
      expect(
        body['extensions'],
        equals({
          'persistedQuery': {
            'version': 1,
            'sha256Hash': defaultSpotifyCanvasSha256Hash,
          },
        }),
      );
    });

    test('parseSpotifyCanvasUrl reads data.trackUnion.canvas.url', () {
      const mp4 = 'https://canvaz.scdn.co/upload/artist/abc/video/xyz.cnvs.mp4';
      expect(
        parseSpotifyCanvasUrl({
          'data': {
            'trackUnion': {
              'canvas': {'url': mp4},
            },
          },
        }),
        equals(mp4),
      );
      expect(
        parseSpotifyCanvasUrl({
          'data': {
            'trackUnion': {'canvas': null},
          },
        }),
        isNull,
      );
      expect(
        parseSpotifyCanvasUrl({
          'data': {
            'trackUnion': {
              'canvas': {'url': 'javascript:alert(1)'},
            },
          },
        }),
        isNull,
      );
    });

    test(
      'SpotifyRemoteConfig.fromJson parses rotated hash and TOTP fields',
      () {
        final cfg = SpotifyRemoteConfig.fromJson({
          'persistedQueries': {'canvas': 'rotated-hash-123'},
          'totpVer': 7,
          'totpSecret': [1, 2, 3, 4],
        });

        expect(cfg.canvasSha256Hash, equals('rotated-hash-123'));
        expect(cfg.totpVer, equals(7));
        expect(cfg.totpCipherBytes, equals([1, 2, 3, 4]));
      },
    );

    test('extractSpotifySpDc and extractSpotifySpDcFromEntries find sp_dc', () {
      expect(
        extractSpotifySpDc('sp_t=abc; sp_dc=AQD_token_123; sp_key=xyz'),
        equals('AQD_token_123'),
      );
      expect(extractSpotifySpDc('sp_t=abc; sp_key=xyz'), isNull);
      expect(
        extractSpotifySpDcFromEntries([
          {'domain': '.example.com', 'name': 'sp_dc', 'value': 'wrong'},
          {'domain': '.spotify.com', 'name': 'sp_dc', 'value': 'right_sp_dc'},
        ]),
        equals('right_sp_dc'),
      );
    });

    test('checkSpotifyLoginCookie returns token or helpful status', () async {
      final ok = await checkSpotifyLoginCookie(
        () async => 'sp_dc=AQD_live_cookie',
      );
      expect(ok.spDc, equals('AQD_live_cookie'));
      expect(ok.status, isNull);

      final missing = await checkSpotifyLoginCookie(() async => 'sp_t=only');
      expect(missing.spDc, isNull);
      expect(missing.status, isNotNull);
    });
  });

  group('SpotifyCanvasService', () {
    late Directory tmp;
    late SysConfig config;

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('nixie_spotify_canvas_');
      config = SysConfig(configPath: '${tmp.path}/config.properties');
    });

    tearDown(() {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });

    test('resolves Canvas via Pathfinder v2 JSON and caches result', () async {
      await config.setCredential('spotify.spDc', 'AQD_valid_sp_dc');
      const canvasMp4 =
          'https://canvaz.scdn.co/upload/artist/m83/video/midnight.cnvs.mp4';
      var pathfinderCalls = 0;
      Map<String, Object?>? capturedBody;
      Map<String, dynamic>? capturedHeaders;

      final dio = mockDio((options) async {
        final uri = options.uri.toString();
        if (uri.contains('open.spotify.com/api/server-time')) {
          return (200, jsonEncode({'serverTime': 1700000000}));
        }
        if (uri.contains('open.spotify.com/api/token')) {
          expect(options.headers['Cookie'], equals('sp_dc=AQD_valid_sp_dc'));

          return (
            200,
            jsonEncode({
              'accessToken': 'web-access-token',
              'accessTokenExpirationTimestampMs':
                  DateTime.now().millisecondsSinceEpoch + _sampleTokenTtlMs,
              'clientId': 'client-id-123',
              'isAnonymous': false,
            }),
          );
        }
        if (uri.contains('clienttoken.spotify.com/v1/clienttoken')) {
          return (
            200,
            jsonEncode({
              'response_type': 'RESPONSE_GRANTED_TOKEN_RESPONSE',
              'granted_token': {
                'token': 'client-token-xyz',
                'expires_after_seconds': 3600,
              },
            }),
          );
        }
        if (uri.contains('api.spotify.com/v1/search')) {
          expect(
            options.headers['Authorization'],
            equals('Bearer web-access-token'),
          );

          return (
            200,
            jsonEncode({
              'tracks': {
                'items': [
                  {
                    'id': '1eyzqe2QqGZUmfcPZtrIyt',
                    'name': 'Midnight City',
                    'duration_ms': 243000,
                    'artists': [
                      {'name': 'M83'},
                    ],
                  },
                ],
              },
            }),
          );
        }
        if (uri == 'https://api-partner.spotify.com/pathfinder/v2/query') {
          final body = (options.data as Map).cast<String, Object?>();
          if (body['operationName'] == 'searchTracks') {
            return (
              200,
              jsonEncode({
                'data': {
                  'searchV2': {
                    'tracksV2': {
                      'items': [
                        {
                          'item': {
                            'data': {
                              'uri': 'spotify:track:1eyzqe2QqGZUmfcPZtrIyt',
                              'name': 'Midnight City',
                              'duration': {'totalMilliseconds': 243000},
                              'artists': {
                                'items': [
                                  {
                                    'profile': {'name': 'M83'},
                                  },
                                ],
                              },
                            },
                          },
                        },
                      ],
                    },
                  },
                },
              }),
            );
          }
          pathfinderCalls++;
          capturedHeaders = options.headers;
          capturedBody = body;

          return (
            200,
            jsonEncode({
              'data': {
                'trackUnion': {
                  'canvas': {'url': canvasMp4},
                },
              },
            }),
          );
        }

        return (404, '{}');
      });

      final service = SpotifyCanvasService(config: config, dio: dio);
      addTearDown(service.close);

      final track = _sampleTrack();
      final first = await service.resolveForTrack(track);
      final second = await service.resolveForTrack(track);

      expect(first, equals(canvasMp4));
      expect(second, equals(canvasMp4));
      expect(service.hasCached(track.videoId), isTrue);
      expect(service.peek(track.videoId), equals(canvasMp4));
      expect(pathfinderCalls, equals(1));

      expect(
        capturedHeaders?['Authorization'],
        equals('Bearer web-access-token'),
      );
      expect(capturedHeaders?['client-token'], equals('client-token-xyz'));
      expect(capturedBody?['operationName'], equals('canvas'));
      expect(
        (capturedBody?['variables'] as Map?)?['trackUri'],
        equals('spotify:track:1eyzqe2QqGZUmfcPZtrIyt'),
      );
      final pq =
          (capturedBody?['extensions'] as Map?)?['persistedQuery'] as Map?;
      expect(pq?['version'], equals(1));
      expect(pq?['sha256Hash'], equals(defaultSpotifyCanvasSha256Hash));
    });

    test('loads rotated sha256Hash from remote config JSON', () async {
      await config.setCredential('spotify.spDc', 'AQD_valid_sp_dc');
      config.spotifyRemoteConfigUrl = 'https://config.example/spotify.json';
      String? sentHash;

      final dio = mockDio((options) async {
        final uri = options.uri.toString();
        if (uri == 'https://config.example/spotify.json') {
          return (
            200,
            jsonEncode({'canvasSha256Hash': 'remote-rotated-hash-999'}),
          );
        }
        if (uri.contains('open.spotify.com/api/server-time')) {
          return (200, jsonEncode({'serverTime': 1700000000}));
        }
        if (uri.contains('open.spotify.com/api/token')) {
          return (
            200,
            jsonEncode({
              'accessToken': 'tok',
              'accessTokenExpirationTimestampMs':
                  DateTime.now().millisecondsSinceEpoch + _sampleTokenTtlMs,
              'isAnonymous': false,
            }),
          );
        }
        if (uri.contains('clienttoken.spotify.com/v1/clienttoken')) {
          return (
            200,
            jsonEncode({
              'granted_token': {
                'token': 'ctok',
                'expires_after_seconds': 3600,
              },
            }),
          );
        }
        if (uri.contains('api.spotify.com/v1/search')) {
          return (
            200,
            jsonEncode({
              'tracks': {
                'items': [
                  {
                    'id': 'track123',
                    'name': 'Midnight City',
                    'duration_ms': 243000,
                    'artists': [
                      {'name': 'M83'},
                    ],
                  },
                ],
              },
            }),
          );
        }
        if (uri == 'https://api-partner.spotify.com/pathfinder/v2/query') {
          final body = options.data as Map<dynamic, dynamic>;
          final ext = body['extensions'] as Map<dynamic, dynamic>;
          final pq = ext['persistedQuery'] as Map<dynamic, dynamic>;
          sentHash = pq['sha256Hash']?.toString();

          return (
            200,
            jsonEncode({
              'data': {
                'trackUnion': {
                  'canvas': {'url': 'https://canvaz.scdn.co/test.cnvs.mp4'},
                },
              },
            }),
          );
        }

        return (404, '{}');
      });

      final service = SpotifyCanvasService(config: config, dio: dio);
      addTearDown(service.close);

      final url = await service.resolveForTrack(_sampleTrack());
      expect(url, equals('https://canvaz.scdn.co/test.cnvs.mp4'));
      expect(sentHash, equals('remote-rotated-hash-999'));
    });

    test('skips network when disconnected or disabled', () async {
      var calls = 0;
      final dio = mockDio((_) async {
        calls++;

        return (200, '{}');
      });
      final service = SpotifyCanvasService(config: config, dio: dio);
      addTearDown(service.close);

      expect(await service.resolveForTrack(_sampleTrack()), isNull);
      expect(calls, equals(0));

      await config.setCredential('spotify.spDc', 'AQD_valid');
      config.spotifyCanvasEnabled = false;
      expect(await service.resolveForTrack(_sampleTrack()), isNull);
      expect(calls, equals(0));
    });

    test('marks needsReauth on HTTP 401 and clears on resetSession', () async {
      await config.setCredential('spotify.spDc', 'AQD_expired');
      final dio = mockDio((options) async {
        final uri = options.uri.toString();
        if (uri.contains('server-time')) {
          return (200, '{"serverTime": 1700000}');
        }
        if (uri.contains('api/token')) return (401, '{}');
        if (uri.contains('get_access_token')) return (401, '{}');

        return (404, '{}');
      });
      final service = SpotifyCanvasService(config: config, dio: dio);
      addTearDown(service.close);

      var notifications = 0;
      service.addListener(() => notifications++);

      expect(service.needsReauth, isFalse);
      expect(await service.resolveForTrack(_sampleTrack()), isNull);
      expect(service.needsReauth, isTrue);
      expect(notifications, equals(1));

      service.resetSession();
      expect(service.needsReauth, isFalse);
      expect(notifications, equals(2));
    });
  });

  group('CanvasBackdrop widget', () {
    testWidgets('renders video when enabled and hides when disabled', (
      tester,
    ) async {
      bool? readyState;
      const canvasUrl = 'https://canvaz.scdn.co/loop.cnvs.mp4';

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CanvasBackdrop(
              url: canvasUrl,
              playing: true,
              enabled: true,
              onReadyChanged: (ready) => readyState = ready,
              videoBuilder: (_, url, playing) =>
                  Text('video:$url:$playing', key: const Key('canvas-video')),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byKey(const Key('canvas-video')), findsOneWidget);
      expect(readyState, isTrue);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CanvasBackdrop(
              url: canvasUrl,
              playing: true,
              enabled: false,
              onReadyChanged: (ready) => readyState = ready,
              videoBuilder: (_, url, playing) =>
                  Text('video:$url:$playing', key: const Key('canvas-video')),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byKey(const Key('canvas-video')), findsNothing);
      expect(readyState, isFalse);
    });

    test(
      'sampleCanvasGridPalette extracts 5x5 colors and skips black frames',
      () {
        const size = 10;
        const stride = 4;
        const alphaOffset = 3;
        const paletteCells = 25;
        const red = 220;
        const green = 80;
        const blue = 40;
        const opaque = 255;
        final bright = Uint8List(size * size * stride);
        for (var i = 0; i < bright.length; i += stride) {
          bright[i] = red;
          bright[i + 1] = green;
          bright[i + 2] = blue;
          bright[i + alphaOffset] = opaque;
        }

        final palette = sampleCanvasGridPalette(bright, size, size);
        expect(palette, isNotNull);
        expect(palette, hasLength(paletteCells));
        expect(
          palette?.first,
          equals(const Color.fromRGBO(red, green, blue, 1)),
        );

        final black = Uint8List(size * size * stride);
        for (var i = alphaOffset; i < black.length; i += stride) {
          black[i] = opaque;
        }
        expect(sampleCanvasGridPalette(black, size, size), isNull);

        const darkChannel = 16;
        const brightChannel = 240;
        final darkAlpha = adaptiveCanvasScrimAlpha(
          const [Color.fromRGBO(darkChannel, darkChannel, darkChannel, 1)],
          compact: true,
        );
        final brightAlpha = adaptiveCanvasScrimAlpha(
          const [
            Color.fromRGBO(brightChannel, brightChannel, brightChannel, 1),
          ],
          compact: true,
        );
        expect(brightAlpha, greaterThan(darkAlpha));
      },
    );
  });
}
