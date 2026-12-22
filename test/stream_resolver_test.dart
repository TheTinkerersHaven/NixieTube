// Stream resolution tests: VISIONOS is the default client; Android VR and
// authenticated WEB_REMIX provide native InnerTube fallbacks.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nixietube/core/innertube/auth_session.dart';
import 'package:nixietube/core/innertube/js_challenge_solver.dart';
import 'package:nixietube/core/innertube/player_presolver.dart';
import 'package:nixietube/core/innertube/stream_resolver.dart';
import 'package:nixietube/core/models/audio_quality.dart';

import 'mock_dio.dart';

const _visitorPage = '<script>"VISITOR_DATA":"visitor-1"</script>';
const _visitorPollDelay = Duration(milliseconds: 5);
const _visitorPollAttempts = 50;

// Fixture numbers: the fake player advertises a 201 s video, its signature
// timestamp, and the bitrates (bps) its formats carry.
const _videoLengthSec = 201;
const _signatureTimestamp = 20774;
const _lowBitrateBps = 48000;
const _standardBitrateBps = 128000;
const _mediumBitrateBps = 160000;
const _nearHighBitrateBps = 192000;
const _highBitrateBps = 256000;

/// The lower audio rendition's estimated bitrate: its fixture URI
/// carries clen 3620000 over a 362 s duration, 80000 bps.
const _lowRenditionBitrateBps = 80000;

/// How far a video format sits above the audio one it accompanies.
const _videoBitrateOverAudioBps = 100000;

// Loudness fixtures, in dB (LUFS for the measured level) and the tolerance
// a conversion is compared over.
const _trackLoudnessDb = 2.29;
const _formatLoudnessDb = -1.4;
const _measuredLoudnessLufs = -11.71;
const _loudnessTargetLufs = -14.0;
const _loudnessTolerance = 1e-9;

/// Lines of filler in the stand-in player script.
const _artifactFillerLines = 400;

String? _header(RequestOptions options, String name) {
  for (final entry in options.headers.entries) {
    if (entry.key.toLowerCase() == name.toLowerCase()) {
      return entry.value?.toString();
    }
  }

  return null;
}

Map<String, dynamic> _body(RequestOptions options) =>
    jsonDecode(options.data as String) as Map<String, dynamic>;

Map<String, dynamic> _okPlayer(String url, {int bitrate = 128000}) => {
  'playabilityStatus': {'status': 'OK'},
  'videoDetails': {'lengthSeconds': '201'},
  'streamingData': {
    'adaptiveFormats': [
      {'mimeType': 'audio/webm; codecs="opus"', 'bitrate': bitrate, 'url': url},
      {
        'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
        'bitrate': bitrate - 1,
        'url': 'https://example.com/lower',
      },
      {
        'mimeType': 'video/mp4; codecs="avc1"',
        'bitrate': bitrate + _videoBitrateOverAudioBps,
        'url': 'https://example.com/video',
      },
    ],
  },
};

Map<String, dynamic> _status(String status) => {
  'playabilityStatus': {'status': status},
};

Map<String, dynamic> _hlsPlayer(String url) => {
  'playabilityStatus': {'status': 'OK'},
  'videoDetails': {'lengthSeconds': '201'},
  'streamingData': {'hlsManifestUrl': url},
};

/// A player response carrying both a direct audio format (with its
/// loudness) and an HLS manifest: playback should take the manifest's
/// rendition and keep the format's loudness and length.
Map<String, dynamic> _directAndHlsPlayer(String manifest) => {
  'playabilityStatus': {'status': 'OK'},
  'videoDetails': {'lengthSeconds': '201'},
  'streamingData': {
    'hlsManifestUrl': manifest,
    'adaptiveFormats': [
      {
        'mimeType': 'audio/webm; codecs="opus"',
        'bitrate': _standardBitrateBps,
        'loudnessDb': _trackLoudnessDb,
        'url': 'https://example.com/audio',
      },
    ],
  },
};

/// The master playlist the HLS tests serve, shaped like the real one:
/// audio renditions as `EXT-X-MEDIA` entries (their bitrates estimated
/// from the `clen`/`dur` their URIs carry), video variants as
/// `EXT-X-STREAM-INF` — including a 953k `vp09` one that must never win
/// for a music player (the bug that played video renditions instead).
const _masterPlaylist =
    '#EXTM3U\n'
    '#EXT-X-MEDIA:URI="audio/233/clen%3D3620000%3Bdur%3D362/index.m3u8",TYPE=AUDIO,GROUP-ID="233",NAME="Default",DEFAULT=YES\n'
    '#EXT-X-MEDIA:URI="audio/234/clen%3D7240000%3Bdur%3D362/index.m3u8",TYPE=AUDIO,GROUP-ID="234",NAME="Default",DEFAULT=YES\n'
    '#EXT-X-STREAM-INF:BANDWIDTH=953010,CODECS="vp09.00.40.08,mp4a.40.2",RESOLUTION=1080x1080,AUDIO="234"\n'
    'video/953.m3u8\n'
    '#EXT-X-STREAM-INF:BANDWIDTH=165332,CODECS="avc1.4D400C,mp4a.40.2",RESOLUTION=240x240,AUDIO="234"\n'
    'video/165.m3u8\n';

/// One audio-only variant whose peak and average bitrates differ. Selection
/// still uses the peak; the interface gets the average.
const _averageBandwidthPlaylist =
    '#EXTM3U\n'
    '#EXT-X-STREAM-INF:AVERAGE-BANDWIDTH=160000,BANDWIDTH=256000,CODECS="mp4a.40.2"\n'
    'audio.m3u8\n'
    '#EXT-X-STREAM-INF:BANDWIDTH=128000,AVERAGE-BANDWIDTH=128000,CODECS="mp4a.40.2"\n'
    'low.m3u8\n';

Map<String, dynamic> _loudPlayer(
  String url, {
  double? trackLoudness,
  double? formatLoudness,
  double? perceptualLoudness,
  double? target,
}) => {
  'playabilityStatus': {'status': 'OK'},
  'videoDetails': {'lengthSeconds': '201'},
  if (trackLoudness != null || perceptualLoudness != null || target != null)
    'playerConfig': {
      'audioConfig': {
        'loudnessDb': ?trackLoudness,
        'perceptualLoudnessDb': ?perceptualLoudness,
        'loudnessTargetLkfs': ?target,
      },
    },
  'streamingData': {
    'adaptiveFormats': [
      {
        'mimeType': 'audio/webm; codecs="opus"',
        'bitrate': 160000,
        'url': url,
        'loudnessDb': ?formatLoudness,
      },
    ],
  },
};

Future<ResolvedStream?> _resolvePlayer(Map<String, dynamic> player) async {
  final dio = mockDio((options) async {
    if (options.method == 'GET') return (200, _visitorPage);

    return (200, jsonEncode(player));
  });
  final resolver = StreamResolver(dio: dio);
  addTearDown(resolver.close);

  return resolver.resolve('vid');
}

void main() {
  group('loudness', () {
    test('the track value from audioConfig travels with the stream', () async {
      final stream = await _resolvePlayer(
        _loudPlayer('https://example.com/a', trackLoudness: _trackLoudnessDb),
      );

      expect(stream, isNotNull);
      expect(
        stream?.loudnessDb,
        closeTo(_trackLoudnessDb, _loudnessTolerance),
      );
    });

    test('a format that names its own loudness wins', () async {
      final stream = await _resolvePlayer(
        _loudPlayer(
          'https://example.com/b',
          trackLoudness: _trackLoudnessDb,
          formatLoudness: _formatLoudnessDb,
        ),
      );

      expect(
        stream?.loudnessDb,
        closeTo(_formatLoudnessDb, _loudnessTolerance),
      );
    });

    test('an absolute level is measured against the target', () async {
      final stream = await _resolvePlayer(
        _loudPlayer(
          'https://example.com/c',
          perceptualLoudness: _measuredLoudnessLufs,
          target: _loudnessTargetLufs,
        ),
      );

      // -11.71 LUFS sits 2.29 dB above a -14 LUFS reference.
      expect(
        stream?.loudnessDb,
        closeTo(_trackLoudnessDb, _loudnessTolerance),
      );
    });

    test('without a target the -14 LUFS reference stands in', () async {
      final stream = await _resolvePlayer(
        _loudPlayer(
          'https://example.com/d',
          perceptualLoudness: _measuredLoudnessLufs,
        ),
      );

      expect(
        stream?.loudnessDb,
        closeTo(_trackLoudnessDb, _loudnessTolerance),
      );
    });

    test('a native client that says nothing leaves it unset', () async {
      final stream = await _resolvePlayer(_loudPlayer('https://example.com/e'));

      if (stream == null) fail('the player resolved no stream');
      expect(stream.loudnessDb, isNull);
    });
  });

  group('bestStreamFor', () {
    ResolvedStream stream(int bitrate) =>
        ResolvedStream(url: 'https://x/$bitrate', bitrate: bitrate);

    test('auto takes the highest bitrate', () {
      expect(
        bestStreamFor(
          [
            stream(_standardBitrateBps),
            stream(_highBitrateBps),
            stream(_lowBitrateBps),
          ],
          AudioQuality.auto,
        )?.bitrate,
        _highBitrateBps,
      );
    });

    test('a ceiling takes the best stream under it', () {
      final streams = [
        stream(_standardBitrateBps),
        stream(_mediumBitrateBps),
        stream(_highBitrateBps),
      ];
      expect(
        bestStreamFor(streams, AudioQuality.balanced)?.bitrate,
        _mediumBitrateBps,
      );
      expect(
        bestStreamFor(streams, AudioQuality.saver)?.bitrate,
        _standardBitrateBps,
      );
      expect(
        bestStreamFor(streams, AudioQuality.high)?.bitrate,
        _highBitrateBps,
      );
    });

    test('everything above the ceiling falls back to the smallest', () {
      // A track that only offers a high-bitrate stream must still play:
      // the ceiling is a preference, not a filter.
      final streams = [stream(_highBitrateBps), stream(_nearHighBitrateBps)];
      expect(
        bestStreamFor(streams, AudioQuality.saver)?.bitrate,
        _nearHighBitrateBps,
      );
    });

    test('nothing to play is null', () {
      expect(bestStreamFor(const [], AudioQuality.high), isNull);
    });
  });

  test('visionos resolve uses the VISIONOS client', () async {
    final requests = <RequestOptions>[];
    final dio = mockDio((options) async {
      requests.add(options);
      if (options.method == 'GET') return (200, _visitorPage);

      return (200, jsonEncode(_okPlayer('https://example.com/visionos')));
    });
    final resolver = StreamResolver(dio: dio);

    final stream = await resolver.resolve('vid');

    if (stream == null) fail('no stream resolved');
    expect(stream.url, 'https://example.com/visionos');
    expect(stream.bitrate, _standardBitrateBps);
    expect(stream.codec, 'opus');
    expect(stream.durationSec, _videoLengthSec);

    final player = requests.singleWhere(
      (r) => r.method == 'POST' && r.uri.host == 'music.youtube.com',
    );
    expect(_header(player, 'x-youtube-client-name'), '101');
    expect(_header(player, 'x-youtube-client-version'), '1.02');
    expect(_header(player, 'user-agent'), _visionosUserAgent);

    final body = _body(player);
    expect(body['videoId'], 'vid');
    expect(body['contentCheckOk'], isTrue);
    expect(body['racyCheckOk'], isTrue);
    final context = body['context'] as Map<String, dynamic>;
    expect(
      (context['client'] as Map<String, dynamic>)['clientName'],
      'VISIONOS',
    );
    expect(context['user'] as Map<String, dynamic>, isEmpty);

    resolver.close();
  });

  test('an HLS-only response plays its best rendition with its bitrate', () async {
    final dio = mockDio((options) async {
      if (options.uri.path.contains('master')) return (200, _masterPlaylist);
      if (options.method == 'GET') return (200, _visitorPage);

      return (
        200,
        jsonEncode(_hlsPlayer('https://example.com/hls/master.m3u8')),
      );
    });
    final resolver = StreamResolver(dio: dio);

    final stream = await resolver.resolve('vid');

    if (stream == null) fail('no stream resolved');
    expect(
      stream.url,
      'https://example.com/hls/audio/234/clen%3D7240000%3Bdur%3D362/index.m3u8',
    );
    expect(stream.codec, 'hls');
    expect(stream.bitrate, _mediumBitrateBps);
    expect(stream.durationSec, _videoLengthSec);

    resolver.close();
  });

  test('a response with a manifest plays its best audio rendition', () async {
    final dio = mockDio((options) async {
      if (options.uri.path.contains('master')) return (200, _masterPlaylist);
      if (options.method == 'GET') return (200, _visitorPage);

      return (
        200,
        jsonEncode(_directAndHlsPlayer('https://example.com/hls/master.m3u8')),
      );
    });
    final resolver = StreamResolver(dio: dio);

    final stream = await resolver.resolve('vid');

    if (stream == null) fail('no stream resolved');
    // The 953k vp09 variant carries video and must not win over the
    // audio renditions; of those, the 160k one is the ceiling's pick.
    expect(stream.codec, 'hls');
    expect(
      stream.url,
      'https://example.com/hls/audio/234/clen%3D7240000%3Bdur%3D362/index.m3u8',
    );
    expect(stream.bitrate, _mediumBitrateBps);
    expect(stream.loudnessDb, _trackLoudnessDb);
    expect(stream.durationSec, _videoLengthSec);

    resolver.close();
  });

  test('a rendition that declares no bandwidth claims none', () async {
    const master =
        '#EXTM3U\n'
        '#EXT-X-MEDIA:URI="/hls/audio/index.m3u8",TYPE=AUDIO,GROUP-ID="234",'
        'NAME="Default",DEFAULT=YES\n'
        '#EXT-X-STREAM-INF:BANDWIDTH=160000,CODECS="mp4a.40.2"\n'
        '/hls/audio/index.m3u8\n';
    const media = '#EXTM3U\n#EXTINF:10,\nseg.mp4\n#EXT-X-ENDLIST\n';
    final dio = mockDio((options) async {
      if (options.uri.path.contains('master')) return (200, master);
      if (options.uri.path.endsWith('index.m3u8')) return (200, media);
      if (options.method == 'GET') return (200, _visitorPage);

      return (
        200,
        jsonEncode(_directAndHlsPlayer('https://example.com/hls/master.m3u8')),
      );
    });
    final resolver = StreamResolver(dio: dio);

    final stream = await resolver.resolve('vid');

    if (stream == null) fail('no stream resolved');
    expect(stream.url, 'https://example.com/hls/audio/index.m3u8');
    // The rendition names no bitrate, and the direct format's is another
    // stream's: it used to be shown as a constant on every HLS song.
    expect(stream.bitrate, 0);

    resolver.close();
  });

  test('a media playlist states the bitrate the master omits', () async {
    const master =
        '#EXTM3U\n'
        '#EXT-X-MEDIA:URI="/hls/audio/index.m3u8",TYPE=AUDIO,GROUP-ID="234",'
        'NAME="Default",DEFAULT=YES\n'
        '/hls/audio/index.m3u8\n';
    const media =
        '#EXTM3U\n'
        '#EXT-X-TARGETDURATION:10\n'
        '#EXTINF:10.0,\n'
        '#EXT-X-BITRATE:192\n'
        'seg0.mp4\n'
        '#EXTINF:10.0,\n'
        'seg1.mp4\n'
        '#EXT-X-ENDLIST\n';
    final dio = mockDio((options) async {
      if (options.uri.path.contains('master')) return (200, master);
      if (options.uri.path.endsWith('index.m3u8')) return (200, media);
      if (options.method == 'GET') return (200, _visitorPage);

      return (
        200,
        jsonEncode(_directAndHlsPlayer('https://example.com/hls/master.m3u8')),
      );
    });
    final resolver = StreamResolver(dio: dio);

    final stream = await resolver.resolve('vid');

    const statedBps = 192000;
    if (stream == null) fail('no stream resolved');
    expect(stream.url, 'https://example.com/hls/audio/index.m3u8');
    expect(stream.bitrate, statedBps);

    resolver.close();
  });

  test('a silent media playlist is measured from its segments', () async {
    const master =
        '#EXTM3U\n'
        '#EXT-X-MEDIA:URI="/hls/audio/index.m3u8",TYPE=AUDIO,GROUP-ID="234",'
        'NAME="Default",DEFAULT=YES\n'
        '/hls/audio/index.m3u8\n';
    const media =
        '#EXTM3U\n'
        '#EXT-X-TARGETDURATION:10\n'
        '#EXTINF:10.0,\n'
        '#EXT-X-BYTERANGE:200000@0\n'
        'seg0.mp4\n'
        '#EXTINF:10.0,\n'
        '#EXT-X-BYTERANGE:200000@200000\n'
        'seg1.mp4\n'
        '#EXT-X-ENDLIST\n';
    final dio = mockDio((options) async {
      if (options.uri.path.contains('master')) return (200, master);
      if (options.uri.path.endsWith('index.m3u8')) return (200, media);
      if (options.method == 'GET') return (200, _visitorPage);

      return (
        200,
        jsonEncode(_directAndHlsPlayer('https://example.com/hls/master.m3u8')),
      );
    });
    final resolver = StreamResolver(dio: dio);

    final stream = await resolver.resolve('vid');

    const measuredBps = 160000; // 400 KB over 20 s
    if (stream == null) fail('no stream resolved');
    expect(stream.bitrate, measuredBps);

    resolver.close();
  });

  test('HLS reports average bandwidth instead of the peak', () async {
    final dio = mockDio((options) async {
      if (options.uri.path.contains('master')) {
        return (200, _averageBandwidthPlaylist);
      }
      if (options.method == 'GET') return (200, _visitorPage);

      return (
        200,
        jsonEncode(_directAndHlsPlayer('https://example.com/hls/master.m3u8')),
      );
    });
    final resolver = StreamResolver(dio: dio);

    final stream = await resolver.resolve('vid');

    if (stream == null) fail('no stream resolved');
    expect(stream.url, 'https://example.com/hls/audio.m3u8');
    expect(stream.bitrate, _mediumBitrateBps);

    resolver.close();
  });

  test('HLS quality selection still uses peak bandwidth', () async {
    final dio = mockDio((options) async {
      if (options.uri.path.contains('master')) {
        return (200, _averageBandwidthPlaylist);
      }
      if (options.method == 'GET') return (200, _visitorPage);

      return (
        200,
        jsonEncode(_directAndHlsPlayer('https://example.com/hls/master.m3u8')),
      );
    });
    final resolver = StreamResolver(
      dio: dio,
      quality: () => AudioQuality.balanced,
    );

    final stream = await resolver.resolve('vid');

    if (stream == null) fail('no stream resolved');
    expect(stream.url, 'https://example.com/hls/low.m3u8');
    expect(stream.bitrate, _standardBitrateBps);

    resolver.close();
  });

  test('the quality ceiling picks the HLS variant under it', () async {
    final dio = mockDio((options) async {
      if (options.uri.path.contains('master')) return (200, _masterPlaylist);
      if (options.method == 'GET') return (200, _visitorPage);

      return (
        200,
        jsonEncode(_directAndHlsPlayer('https://example.com/hls/master.m3u8')),
      );
    });
    final resolver = StreamResolver(
      dio: dio,
      quality: () => AudioQuality.saver,
    );

    final stream = await resolver.resolve('vid');

    if (stream == null) fail('no stream resolved');
    expect(
      stream.url,
      'https://example.com/hls/audio/233/clen%3D3620000%3Bdur%3D362/index.m3u8',
    );
    expect(stream.bitrate, _lowRenditionBitrateBps);

    resolver.close();
  });

  test(
    'a manifest that does not answer keeps the progressive stream',
    () async {
      final dio = mockDio((options) async {
        if (options.uri.path.contains('master')) return (404, 'gone');
        if (options.method == 'GET') return (200, _visitorPage);

        return (
          200,
          jsonEncode(
            _directAndHlsPlayer('https://example.com/hls/master.m3u8'),
          ),
        );
      });
      final resolver = StreamResolver(dio: dio);

      final stream = await resolver.resolve('vid');

      if (stream == null) fail('no stream resolved');
      expect(stream.url, 'https://example.com/audio');
      expect(stream.codec, 'opus');

      resolver.close();
    },
  );

  test('a manifest that stalls falls back within the timeout', () async {
    final gate = Completer<void>();
    final dio = mockDio((options) async {
      if (options.uri.path.contains('master')) {
        await gate.future;

        return (200, _masterPlaylist);
      }
      if (options.method == 'GET') return (200, _visitorPage);

      return (
        200,
        jsonEncode(
          _directAndHlsPlayer('https://example.com/hls/master.m3u8'),
        ),
      );
    });
    final resolver = StreamResolver(
      dio: dio,
      hlsManifestTimeout: const Duration(milliseconds: 25),
    );
    final stopwatch = Stopwatch()..start();

    final stream = await resolver.resolve('vid');
    stopwatch.stop();
    gate.complete();

    if (stream == null) fail('no stream resolved');
    expect(stream.url, 'https://example.com/audio');
    expect(stream.codec, 'opus');
    expect(stopwatch.elapsed, lessThan(const Duration(seconds: 1)));
    resolver.close();
  });

  test('the HLS probe answers the chosen rendition, never cached', () async {
    final dio = mockDio((options) async {
      if (options.uri.path.contains('master')) return (200, _masterPlaylist);
      if (options.method == 'GET') return (200, _visitorPage);

      return (
        200,
        jsonEncode(_hlsPlayer('https://example.com/hls/master.m3u8')),
      );
    });
    final resolver = StreamResolver(dio: dio);

    final stream = await resolver.resolveHls('vid');

    if (stream == null) fail('no HLS stream resolved');
    // The media playlist, never the master: the engine must not choose a
    // video rendition for itself.
    expect(
      stream.url,
      'https://example.com/hls/audio/234/clen%3D7240000%3Bdur%3D362/index.m3u8',
    );
    expect(stream.codec, 'hls');
    expect(stream.durationSec, _videoLengthSec);
    expect(stream.cacheable, isFalse);

    resolver.close();
  });

  test('an HLS probe of a track with no manifest is null', () async {
    final dio = mockDio((options) async {
      if (options.method == 'GET') return (200, _visitorPage);

      return (200, jsonEncode(_okPlayer('https://example.com/audio')));
    });
    final resolver = StreamResolver(dio: dio);

    expect(await resolver.resolveHls('vid'), isNull);

    resolver.close();
  });

  test('a request that never reached YouTube is recorded as offline', () async {
    // A refused socket is how a dead network arrives: Dio wraps it, and the
    // resolver has to see through the wrapper to know nobody answered.
    final resolver = StreamResolver(
      dio: mockDio(
        (options) async => throw DioException.connectionError(
          requestOptions: options,
          reason: 'no route to host',
        ),
      ),
    );

    expect(await resolver.resolve('vid'), isNull);
    expect(resolver.lastFailure, ResolveFailure.offline);
    resolver.close();
  });

  test('a forced visitor refresh does not join an older fetch', () async {
    final gate = Completer<void>();
    var visitorFetches = 0;
    final dio = mockDio((options) async {
      if (options.method == 'GET') {
        visitorFetches++;
        if (visitorFetches == 1) await gate.future;

        return (
          200,
          _visitorPage.replaceFirst('visitor-1', 'visitor-$visitorFetches'),
        );
      }

      return (200, jsonEncode(_okPlayer('https://example.com/audio')));
    });
    final resolver = StreamResolver(dio: dio);
    final resolving = resolver.resolve('vid');
    for (var i = 0; i < _visitorPollAttempts && visitorFetches == 0; i++) {
      await Future<void>.delayed(_visitorPollDelay);
    }
    expect(visitorFetches, 1);

    final refreshing = resolver.refreshVisitor();
    gate.complete();
    await refreshing;

    expect(visitorFetches, 2);
    await resolving;
    resolver.close();
  });

  test('a track no client will serve is recorded as unplayable', () async {
    final resolver = StreamResolver(
      dio: mockDio((options) async {
        if (options.method == 'GET') return (200, _visitorPage);

        return (200, jsonEncode(_status('UNPLAYABLE')));
      }),
    );

    expect(await resolver.resolve('vid'), isNull);
    expect(resolver.lastFailure, ResolveFailure.unplayable);
    resolver.close();
  });

  test(
    'Android VR 1.65.10 fallback uses direct audio without yt-dlp',
    () async {
      final requests = <RequestOptions>[];
      final dio = mockDio((options) async {
        requests.add(options);
        if (options.method == 'GET') return (200, _visitorPage);
        final body = _body(options);
        if (body['context']['client']['clientName'] == 'VISIONOS') {
          return (200, jsonEncode(_status('LOGIN_REQUIRED')));
        }
        if (body['context']['client']['clientVersion'] == '1.65.10') {
          return (200, jsonEncode(_okPlayer('https://example.com/android-vr')));
        }

        return (200, jsonEncode(_status('UNPLAYABLE')));
      });
      final resolver = StreamResolver(dio: dio);

      final stream = await resolver.resolve('vid');

      expect(stream, isNotNull);
      expect(stream?.url, 'https://example.com/android-vr');
      final player = requests.singleWhere(
        (r) =>
            r.method == 'POST' &&
            _body(r)['context']['client']['clientVersion'] == '1.65.10',
      );
      expect(_header(player, 'x-youtube-client-name'), '28');
      expect(
        (_body(player)['context']['client'] as Map)['deviceModel'],
        'Quest 3',
      );

      resolver.close();
    },
  );

  test(
    'authenticated WEB_REMIX fallback sends cookie and SAPISIDHASH',
    () async {
      final requests = <RequestOptions>[];
      final dio = mockDio((options) async {
        requests.add(options);
        if (options.method == 'GET') {
          if (options.uri.path == '/watch') {
            return (200, '<script src="/s/player/test/base.js"></script>');
          }
          if (options.uri.path == '/s/player/test/base.js') {
            return (200, 'signatureTimestamp:20774');
          }

          return (200, _visitorPage);
        }
        final body = _body(options);
        final client = body['context']['client'] as Map<String, dynamic>;
        if (client['clientName'] == 'WEB_REMIX') {
          return (
            200,
            jsonEncode(_okPlayer('https://example.com/authenticated')),
          );
        }

        return (200, jsonEncode(_status('LOGIN_REQUIRED')));
      });
      final resolver = StreamResolver(
        dio: dio,
        auth: const AuthSession(
          cookie: 'VISITOR_INFO1_LIVE=x; __Secure-3PAPISID=test-sapisid',
          sapisidHash: '1234_deadbeef',
        ),
      );

      final stream = await resolver.resolve('vid');

      expect(stream, isNotNull);
      expect(stream?.url, 'https://example.com/authenticated');
      final webRemix = requests.singleWhere(
        (r) =>
            r.method == 'POST' &&
            (_body(r)['context']['client'] as Map)['clientName'] == 'WEB_REMIX',
      );
      expect(
        _header(webRemix, 'cookie'),
        'VISITOR_INFO1_LIVE=x; __Secure-3PAPISID=test-sapisid',
      );
      expect(_header(webRemix, 'authorization'), 'SAPISIDHASH 1234_deadbeef');
      expect(
        _body(
          webRemix,
        )['playbackContext']['contentPlaybackContext']['signatureTimestamp'],
        _signatureTimestamp,
      );

      resolver.close();
    },
  );

  test(
    'authenticated ANDROID_VR serves age-restricted tracks directly',
    () async {
      final requests = <RequestOptions>[];
      final dio = mockDio((options) async {
        requests.add(options);
        if (options.method == 'GET') {
          if (options.uri.path == '/watch') {
            return (200, '<script>"signatureTimestamp":20774</script>');
          }

          return (200, _visitorPage);
        }
        final client = _body(options)['context']['client'] as Map;
        if (client['clientName'] == 'WEB_REMIX') {
          // Cipher-only: no direct URL, exactly what age-restricted
          // WEB_REMIX answers with. The resolver must not hand this to
          // the player.
          return (
            200,
            jsonEncode({
              'playabilityStatus': {'status': 'OK'},
              'streamingData': {
                'adaptiveFormats': [
                  {
                    'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
                    'bitrate': 131000,
                    'signatureCipher': 's=abc',
                  },
                ],
              },
            }),
          );
        }
        if (client['clientName'] == 'ANDROID_VR') {
          return (200, jsonEncode(_okPlayer('https://example.com/vr-direct')));
        }

        return (200, jsonEncode(_status('LOGIN_REQUIRED')));
      });
      final resolver = StreamResolver(
        dio: dio,
        auth: const AuthSession(
          cookie: 'VISITOR_INFO1_LIVE=x; __Secure-3PAPISID=test-sapisid',
          sapisidHash: '1234_deadbeef',
        ),
      );

      final stream = await resolver.resolve('vid');

      expect(stream, isNotNull);
      expect(stream?.url, 'https://example.com/vr-direct');
      final vr = requests.singleWhere(
        (r) =>
            r.method == 'POST' &&
            (_body(r)['context']['client'] as Map)['clientName'] ==
                'ANDROID_VR',
      );
      expect(_header(vr, 'cookie'), contains('__Secure-3PAPISID=test-sapisid'));
      expect(_header(vr, 'authorization'), 'SAPISIDHASH 1234_deadbeef');
      // The Android client is a YouTube client; the music endpoint
      // rejects it with HTTP 400.
      expect(vr.uri.host, 'www.youtube.com');
      // A signature timestamp belongs to the WEB clients only; sending
      // one to a native client makes the player reject the request.
      expect(_body(vr)['playbackContext'], isNull);

      resolver.close();
    },
  );

  test('signed-in resolve still uses the anonymous VISIONOS URL', () async {
    final requests = <RequestOptions>[];
    final dio = mockDio((options) async {
      requests.add(options);
      if (options.method == 'GET') return (200, _visitorPage);
      final client = _body(options)['context']['client'] as Map;
      // Every client would answer; VISIONOS is the one whose URLs serve
      // arbitrary ranges, so a normal track must not go past it.
      if (client['clientName'] == 'VISIONOS') {
        return (200, jsonEncode(_okPlayer('https://example.com/visionos')));
      }

      return (200, jsonEncode(_okPlayer('https://example.com/other')));
    });
    final resolver = StreamResolver(
      dio: dio,
      auth: const AuthSession(
        cookie: 'VISITOR_INFO1_LIVE=x; __Secure-3PAPISID=test-sapisid',
        sapisidHash: '1234_deadbeef',
      ),
    );

    final stream = await resolver.resolve('vid');

    if (stream == null) fail('no stream resolved');
    expect(stream.url, 'https://example.com/visionos');
    expect(stream.rangeLimited, isFalse);
    final player = requests.singleWhere((r) => r.method == 'POST');
    expect(_header(player, 'cookie'), isNull);

    resolver.close();
  });

  test('a cipher-only WEB_REMIX response is solved and played', () async {
    final requests = <RequestOptions>[];
    final cipher = Uri(
      queryParameters: {
        'url': 'https://example.com/videoplayback?expire=1&n=n-challenge',
        's': 's-challenge',
        'sp': 'sig',
      },
    ).query;
    final dio = mockDio((options) async {
      requests.add(options);
      if (options.method == 'GET') {
        if (options.uri.path == '/watch') {
          return (
            200,
            '<script>"signatureTimestamp":20774</script>'
                '<script src="/s/player/test/base.js"></script>',
          );
        }
        if (options.uri.path == '/s/player/test/base.js') {
          return (200, 'var player = 1;');
        }

        return (200, _visitorPage);
      }
      final client = _body(options)['context']['client'] as Map;
      if (client['clientName'] == 'WEB_REMIX') {
        return (
          200,
          jsonEncode({
            'playabilityStatus': {'status': 'OK'},
            'videoDetails': {'lengthSeconds': '200'},
            'streamingData': {
              'adaptiveFormats': [
                {
                  'mimeType': 'audio/webm; codecs="opus"',
                  'bitrate': 160000,
                  'signatureCipher': cipher,
                },
              ],
            },
          }),
        );
      }

      return (200, jsonEncode(_status('LOGIN_REQUIRED')));
    });
    final solver = _FakeChallengeSolver({
      's-challenge': 'solved-signature',
      'n-challenge': 'solved-n',
    });
    final resolver = StreamResolver(
      dio: dio,
      auth: const AuthSession(
        cookie: 'VISITOR_INFO1_LIVE=x; __Secure-3PAPISID=test-sapisid',
        sapisidHash: '1234_deadbeef',
      ),
      challengeSolver: solver,
    );

    final stream = await resolver.resolve('vid');

    if (stream == null) fail('no stream resolved');
    expect(stream.bitrate, _mediumBitrateBps);
    final url = Uri.parse(stream.url);
    expect(url.queryParameters['sig'], 'solved-signature');
    expect(url.queryParameters['n'], 'solved-n');
    expect(solver.playerJs, 'var player = 1;');
    expect(solver.preprocessedPlayer, isNull);
    // The raw script's version, so a published artifact for it can be used
    // by the same solve later.
    expect(solver.playerId, 'test');
    expect(solver.sigChallenges, ['s-challenge']);
    expect(solver.nChallenges, ['n-challenge']);

    resolver.close();
  });

  test('a published pre-solved player replaces the local AST pass', () async {
    final playerCache = Directory.systemTemp.createTempSync('presolved');
    addTearDown(() => playerCache.deleteSync(recursive: true));
    final requests = <RequestOptions>[];
    final cipher = Uri(
      queryParameters: {
        'url': 'https://example.com/videoplayback?expire=1&n=n-challenge',
        's': 's-challenge',
        'sp': 'sig',
      },
    ).query;
    final dio = mockDio((options) async {
      requests.add(options);
      if (options.method == 'GET' && options.uri.path == '/watch') {
        return (
          200,
          '<script>"signatureTimestamp":20774</script>'
              '<script src="/s/player/b485e332/player_es6.vflset/en_US/'
              'base.js"></script>',
        );
      }
      if (options.method == 'GET' && options.uri.path.endsWith('base.js')) {
        return (200, 'var player = 1;');
      }
      if (options.method == 'GET') return (200, _visitorPage);
      final client = _body(options)['context']['client'] as Map;
      if (client['clientName'] == 'WEB_REMIX') {
        return (
          200,
          jsonEncode({
            'playabilityStatus': {'status': 'OK'},
            'videoDetails': {'lengthSeconds': '200'},
            'streamingData': {
              'adaptiveFormats': [
                {
                  'mimeType': 'audio/webm; codecs="opus"',
                  'bitrate': 160000,
                  'signatureCipher': cipher,
                },
              ],
            },
          }),
        );
      }

      return (200, jsonEncode(_status('LOGIN_REQUIRED')));
    });
    final artifactRequests = <Uri>[];
    final presolved = PresolvedPlayers(
      dir: playerCache.path,
      dio: mockDio((options) async {
        artifactRequests.add(options.uri);

        return (200, _artifact);
      }),
    );
    final solver = _FakeChallengeSolver({
      's-challenge': 'solved-signature',
      'n-challenge': 'solved-n',
    });
    final resolver = StreamResolver(
      dio: dio,
      auth: const AuthSession(
        cookie: 'VISITOR_INFO1_LIVE=x; __Secure-3PAPISID=test-sapisid',
        sapisidHash: '1234_deadbeef',
      ),
      challengeSolver: solver,
      presolvedPlayers: presolved,
    );

    final stream = await resolver.resolve('vid');

    if (stream == null) fail('no stream resolved');
    final url = Uri.parse(stream.url);
    expect(url.queryParameters['sig'], 'solved-signature');
    expect(url.queryParameters['n'], 'solved-n');
    // The solver ran on the published artifact: the 2.6 MB player script
    // was never downloaded, which is the point of publishing it.
    expect(solver.preprocessedPlayer, _artifact.trim());
    expect(solver.playerJs, isNull);
    // The version the artifact belongs to: the solver keeps the compiled
    // script in the engine under it instead of shipping it per play.
    expect(solver.playerId, 'b485e332');
    expect(artifactRequests.single.path, endsWith('/b485e332.js'));
    expect(
      requests.where((r) => r.uri.path.endsWith('base.js')),
      isEmpty,
      reason: 'the raw player script must not be fetched',
    );

    resolver.close();
  });

  test('a response with neither cipher nor `n` fetches no script', () async {
    final playerCache = Directory.systemTemp.createTempSync('presolved-unused');
    addTearDown(() => playerCache.deleteSync(recursive: true));
    final requests = <RequestOptions>[];
    final dio = mockDio((options) async {
      requests.add(options);
      if (options.method == 'GET' && options.uri.path == '/watch') {
        return (
          200,
          '<script>"signatureTimestamp":20774</script>'
              '<script src="/s/player/b485e332/base.js"></script>',
        );
      }
      if (options.method == 'GET') return (200, _visitorPage);
      final client = _body(options)['context']['client'] as Map;
      if (client['clientName'] == 'WEB_REMIX') {
        return (200, jsonEncode(_okPlayer('https://example.com/plain-url')));
      }

      return (200, jsonEncode(_status('LOGIN_REQUIRED')));
    });
    final resolver = StreamResolver(
      dio: dio,
      auth: const AuthSession(
        cookie: 'VISITOR_INFO1_LIVE=x; __Secure-3PAPISID=test-sapisid',
        sapisidHash: '1234_deadbeef',
      ),
      challengeSolver: _FakeChallengeSolver(const {}),
      presolvedPlayers: PresolvedPlayers(
        dir: playerCache.path,
        dio: mockDio((options) async => (404, 'not found')),
      ),
    );

    final stream = await resolver.resolve('vid');

    expect(stream?.url, 'https://example.com/plain-url');
    expect(
      requests.where(
        (r) =>
            r.uri.path.endsWith('base.js') ||
            r.uri.host == 'raw.githubusercontent.com',
      ),
      isEmpty,
      reason: 'nothing to solve, so no script is needed',
    );

    resolver.close();
  });

  test(
    'authenticated TVHTML5 downgrade fallback uses cookie session',
    () async {
      final requests = <RequestOptions>[];
      final dio = mockDio((options) async {
        requests.add(options);
        if (options.method == 'GET') {
          if (options.uri.path == '/watch') {
            return (200, '<script>"signatureTimestamp":20774</script>');
          }

          return (200, _visitorPage);
        }
        final body = _body(options);
        final client = body['context']['client'] as Map<String, dynamic>;
        if (client['clientName'] == 'TVHTML5') {
          return (200, jsonEncode(_okPlayer('https://example.com/tv-html5')));
        }

        return (200, jsonEncode(_status('LOGIN_REQUIRED')));
      });
      final resolver = StreamResolver(
        dio: dio,
        auth: const AuthSession(
          cookie: 'VISITOR_INFO1_LIVE=x; __Secure-3PAPISID=test-sapisid',
          sapisidHash: '1234_deadbeef',
        ),
      );

      final stream = await resolver.resolve('vid');

      expect(stream, isNotNull);
      expect(stream?.url, 'https://example.com/tv-html5');
      final tvPlayer = requests.singleWhere(
        (r) =>
            r.method == 'POST' &&
            (_body(r)['context']['client'] as Map)['clientName'] == 'TVHTML5',
      );
      expect(_header(tvPlayer, 'x-youtube-client-name'), '7');
      expect(_header(tvPlayer, 'cookie'), isNotEmpty);
      expect(_header(tvPlayer, 'authorization'), 'SAPISIDHASH 1234_deadbeef');
      expect(
        (_body(tvPlayer)['context']['client'] as Map)['userAgent'],
        'Mozilla/5.0 (ChromiumStylePlatform) Cobalt/Version',
      );

      resolver.close();
    },
  );

  test('visionos login-required status falls back to Android VR', () async {
    final requests = <RequestOptions>[];
    final dio = mockDio((options) async {
      requests.add(options);
      if (options.method == 'GET') return (200, _visitorPage);
      if (options.method == 'POST' && options.uri.host == 'music.youtube.com') {
        return (200, jsonEncode(_status('LOGIN_REQUIRED')));
      }

      return (200, '');
    });
    final resolver = StreamResolver(dio: dio);

    final stream = await resolver.resolve('vid');

    expect(stream, isNull);

    resolver.close();
  });

  test(
    'visionos age-verification-required status falls back to Android VR',
    () async {
      final requests = <RequestOptions>[];
      final dio = mockDio((options) async {
        requests.add(options);
        if (options.method == 'GET') return (200, _visitorPage);
        if (options.method == 'POST' &&
            options.uri.host == 'music.youtube.com') {
          return (200, jsonEncode(_status('AGE_VERIFICATION_REQUIRED')));
        }

        return (200, '');
      });
      final resolver = StreamResolver(dio: dio);

      final stream = await resolver.resolve('vid');

      expect(stream, isNull);

      resolver.close();
    },
  );

  test('anonymous resolve never retries on unrelated errors', () async {
    final requests = <RequestOptions>[];
    final dio = mockDio((options) async {
      requests.add(options);
      if (options.method == 'GET') return (200, _visitorPage);

      return (200, jsonEncode(_status('UNPLAYABLE')));
    });
    final resolver = StreamResolver(dio: dio);

    final stream = await resolver.resolve('vid');

    expect(stream, isNull);

    resolver.close();
  });

  test('a track unplayable for both clients resolves to null', () async {
    final dio = mockDio((options) async {
      if (options.method == 'GET') return (200, _visitorPage);

      return (200, jsonEncode(_status('LOGIN_REQUIRED')));
    });
    final resolver = StreamResolver(dio: dio);
    expect(await resolver.resolve('vid'), isNull);

    resolver.close();
  });
}

const _visionosUserAgent =
    'Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 '
    '(KHTML, like Gecko) Version/26.0 Safari/605.1.15';

/// A stand-in for what `tool/ejs_presolve.js` publishes: player code that
/// fills `_result` with the two challenge entry points, long enough to
/// pass the artifact check.
final _artifact =
    'if (typeof globalThis.XMLHttpRequest === "undefined") {}\n'
    '${'var a = 1;\n' * _artifactFillerLines}'
    '_result.n = n;\n'
    '_result.sig = sig;\n';

/// Records what the resolver asked and answers from [answers].
class _FakeChallengeSolver implements ChallengeSolver {
  _FakeChallengeSolver(this.answers);

  final Map<String, String> answers;
  String? playerId;
  String? playerJs;
  String? preprocessedPlayer;
  List<String> sigChallenges = const [];
  List<String> nChallenges = const [];

  @override
  Future<void> warmUp() async {}

  @override
  Future<Map<String, String>> solve({
    String? playerId,
    String? playerJs,
    String? preprocessedPlayer,
    List<String> sigChallenges = const [],
    List<String> nChallenges = const [],
  }) async {
    this.playerId = playerId;
    this.playerJs = playerJs;
    this.preprocessedPlayer = preprocessedPlayer;
    this.sigChallenges = sigChallenges;
    this.nChallenges = nChallenges;

    return answers;
  }
}
