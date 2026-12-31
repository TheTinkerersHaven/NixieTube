// Spotify Canvas lookup via Spotify's Web Player Pathfinder v2 GraphQL API.
//
// Authentication uses the user's `sp_dc` browser cookie (captured via the
// embedded Spotify login WebView and kept in the platform secret store) to
// obtain a short-lived Web Player access token and client token. Track URIs
// are matched via Spotify's search API, then queried against
// `POST https://api-partner.spotify.com/pathfinder/v2/query` using plain JSON
// (`operationName: "canvas"`), returning the direct `.cnvs.mp4` URL from
// `data.trackUnion.canvas.url`.

import 'dart:async' show unawaited;
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show ChangeNotifier;
import 'package:nixietube/core/models/models.dart' show Track;
import 'package:nixietube/sys/http_client.dart';
import 'package:nixietube/sys/lastfm.dart' show cleanInfoTitle;
import 'package:nixietube/sys/log.dart';
import 'package:nixietube/sys/sys_config.dart';

/// Default persisted query SHA-256 hash for Spotify's `canvas` GraphQL query.
///
/// Overridable via [SysConfig.spotifyCanvasHash] or a remote config JSON at
/// [SysConfig.spotifyRemoteConfigUrl] if Spotify rotates it.
const defaultSpotifyCanvasSha256Hash =
    '575138ab27cd5c1b3e54da54d0a7cc8d85485402de26340c2145f0f6bb5e7a9f';

/// Default persisted query SHA-256 hash for Spotify's `searchTracks` GraphQL
/// query on Pathfinder v2 (avoids `api.spotify.com/v1/search` 429 rate limits
/// on Web Player tokens).
const defaultSpotifySearchTracksSha256Hash =
    'b02683192a98dde7966b5e6655a79eeb62713eab703eda9902c932818dd52751';

/// Default Spotify Web Player client ID used for `clienttoken` requests when
/// the token response omits one.
const _defaultWebPlayerClientId = 'd8a5ed958d274c2e8ee717e6a4b0971d';

/// Default Web Player client version advertised to `clienttoken.spotify.com`.
const _defaultClientVersion = '1.2.52.442.g07234828';

/// Browser User-Agent sent to Spotify Web Player endpoints.
const _spotifyUserAgent =
    'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

/// Default TOTP version and cipher bytes for `open.spotify.com/api/token`.
///
/// Overridable from the remote config JSON (`totpVer` / `totpSecret`).
const _defaultTotpVer = 5;
const List<int> _defaultTotpCipherBytes = <int>[
  12,
  56,
  76,
  33,
  88,
  44,
  88,
  33,
  78,
  78,
  11,
  66,
  22,
  22,
  55,
  69,
  54,
];

const _pathfinderEndpoint =
    'https://api-partner.spotify.com/pathfinder/v2/query';
const _serverTimeEndpoint = 'https://open.spotify.com/api/server-time';
const _webTokenEndpoint = 'https://open.spotify.com/api/token';
const _legacyTokenEndpoint = 'https://open.spotify.com/get_access_token';
const _clientTokenEndpoint = 'https://clienttoken.spotify.com/v1/clienttoken';
const _searchEndpoint = 'https://api.spotify.com/v1/search';

const _totpStepMs = 30000;
const _totpDigits = 6;
const _totpModulo = 1000000;
const _totpXorMod = 33;
const _totpXorOffset = 9;
const _tokenRefreshSkewMs = 60000;
const _defaultAccessTokenTtlMs = 3600000;
const _defaultClientTokenTtlSeconds = 3600;
const _remoteConfigTtl = Duration(hours: 6);
const _canvasHitTtl = Duration(hours: 6);
const _canvasMissTtl = Duration(minutes: 30);
const _maxDurationDiffMs = 15000;
const _searchLimit = 10;
const _deviceIdLength = 32;
const _hexRadix = 16;
const _msPerSec = 1000;
const _httpOk = 200;
const _httpUnauthorized = 401;
const _httpServerError = 500;
const _totpCounterBytes = 8;
const _totpOffsetMask = 0x0f;
const _totpByteMask = 0xff;
const _totpSignMask = 0x7f;
const _totpShift24 = 24;
const _totpShift16 = 16;
const _totpShift8 = 8;
const _scoreExactTitle = 50;
const _scorePartialTitle = 25;
const _scoreArtistMatch = 40;
const _scoreArtistMismatch = -20;
const _scoreDurationExact = 20;
const _scoreDurationClose = 10;
const _scoreDurationMismatch = -15;
const _durationExactToleranceMs = 3000;
const _minMatchScore = 25;

/// Short-lived Spotify Web Player token payload captured from `open.spotify.com`.
typedef SpotifyWebToken = ({
  String accessToken,
  int? expiresAtMs,
  String? clientId,
  String? clientToken,
});

/// Remote-configurable parameters for Spotify Canvas queries and token TOTP.
class SpotifyRemoteConfig {
  /// Creates a config bundle with the given hashes and TOTP parameters.
  const SpotifyRemoteConfig({
    this.canvasSha256Hash = defaultSpotifyCanvasSha256Hash,
    this.searchTracksSha256Hash = defaultSpotifySearchTracksSha256Hash,
    this.totpVer = _defaultTotpVer,
    this.totpCipherBytes = _defaultTotpCipherBytes,
  });

  /// Persisted query SHA-256 hash for `operationName: "canvas"`.
  final String canvasSha256Hash;

  /// Persisted query SHA-256 hash for `operationName: "searchTracks"`.
  final String searchTracksSha256Hash;

  /// TOTP version sent to `open.spotify.com/api/token`.
  final int totpVer;

  /// Cipher bytes transformed to derive the HMAC-SHA1 TOTP secret.
  final List<int> totpCipherBytes;

  /// Parses a remote JSON payload, keeping defaults for any omitted fields.
  factory SpotifyRemoteConfig.fromJson(Map<dynamic, dynamic> json) {
    String? hash;
    for (final key in const ['canvasSha256Hash', 'sha256Hash', 'canvasHash']) {
      final raw = json[key]?.toString().trim();
      if (raw != null && raw.isNotEmpty) {
        hash = raw;
        break;
      }
    }
    String? searchHash = json['searchTracksSha256Hash']?.toString().trim();
    if (searchHash != null && searchHash.isEmpty) searchHash = null;

    if (json['persistedQueries'] is Map) {
      final queries = json['persistedQueries'] as Map<dynamic, dynamic>;
      if (hash == null) {
        final raw = queries['canvas']?.toString().trim();
        if (raw != null && raw.isNotEmpty) hash = raw;
      }
      if (searchHash == null) {
        final raw = queries['searchTracks']?.toString().trim();
        if (raw != null && raw.isNotEmpty) searchHash = raw;
      }
    }

    final rawVer = json['totpVer'];
    final totpVer = rawVer is int
        ? rawVer
        : int.tryParse(rawVer?.toString() ?? '') ?? _defaultTotpVer;

    List<int>? secretBytes;
    final rawSecret = json['totpSecret'] ?? json['secretBytes'];
    if (rawSecret is List) {
      final parsed = <int>[];
      for (final item in rawSecret) {
        final v = item is int ? item : int.tryParse(item.toString());
        if (v != null) parsed.add(v);
      }
      if (parsed.isNotEmpty) secretBytes = parsed;
    }

    return SpotifyRemoteConfig(
      canvasSha256Hash: hash ?? defaultSpotifyCanvasSha256Hash,
      searchTracksSha256Hash:
          searchHash ?? defaultSpotifySearchTracksSha256Hash,
      totpVer: totpVer,
      totpCipherBytes: secretBytes ?? _defaultTotpCipherBytes,
    );
  }
}

/// Computes Spotify's 6-digit HMAC-SHA1 TOTP for [timestampMs] using
/// [cipherBytes].
String generateSpotifyTotp(List<int> cipherBytes, int timestampMs) {
  final transformed = StringBuffer();
  for (var i = 0; i < cipherBytes.length; i++) {
    transformed.write(cipherBytes[i] ^ ((i % _totpXorMod) + _totpXorOffset));
  }
  final keyBytes = utf8.encode(transformed.toString());
  final counter = timestampMs ~/ _totpStepMs;
  final counterBytes = Uint8List(_totpCounterBytes);
  final data = ByteData.view(counterBytes.buffer);
  data.setInt64(0, counter);

  final digest = Hmac(sha1, keyBytes).convert(counterBytes).bytes;
  final offset = digest.last & _totpOffsetMask;
  final binary =
      ((digest[offset] & _totpSignMask) << _totpShift24) |
      ((digest[offset + 1] & _totpByteMask) << _totpShift16) |
      ((digest[offset + 2] & _totpByteMask) << _totpShift8) |
      (digest[offset + 3] & _totpByteMask);

  return (binary % _totpModulo).toString().padLeft(_totpDigits, '0');
}

/// Builds the Pathfinder v2 JSON request payload for `operationName: "canvas"`.
Map<String, Object?> buildSpotifyCanvasQueryBody({
  required String trackId,
  required String sha256Hash,
}) => <String, Object?>{
  'variables': <String, Object?>{'trackUri': 'spotify:track:$trackId'},
  'operationName': 'canvas',
  'extensions': <String, Object?>{
    'persistedQuery': <String, Object?>{'version': 1, 'sha256Hash': sha256Hash},
  },
};

/// Extracts the direct `.cnvs.mp4` URL from a Pathfinder `canvas` response.
String? parseSpotifyCanvasUrl(Object? payload) {
  if (payload is! Map) return null;
  final data = payload['data'];
  if (data is! Map) return null;
  final trackUnion = data['trackUnion'];
  if (trackUnion is! Map) return null;
  final canvas = trackUnion['canvas'];
  if (canvas is! Map) return null;
  final url = canvas['url']?.toString().trim();
  if (url == null || url.isEmpty) return null;
  final parsed = Uri.tryParse(url);
  if (parsed == null || (parsed.scheme != 'https' && parsed.scheme != 'http')) {
    return null;
  }

  return url;
}

class _CachedCanvas {
  const _CachedCanvas({required this.url, required this.expiresAtMs});

  final String? url;
  final int expiresAtMs;
}

/// Resolves Spotify Canvas looping video URLs for tracks playing in NixieTube.
class SpotifyCanvasService extends ChangeNotifier {
  /// Creates the service backed by `_config` and an optional [dio] client.
  SpotifyCanvasService({
    required this._config,
    Dio? dio,
    DateTime Function()? now,
    this.fetchWebToken,
  }) : _dio = dio ?? newHttpClient(),
       _ownsDio = dio == null,
       _now = now ?? DateTime.now,
       _deviceId = _randomDeviceId();

  static const _log = TaggedLog('spotify_canvas');

  final SysConfig _config;
  final Dio _dio;
  final bool _ownsDio;
  final DateTime Function() _now;
  final String _deviceId;

  /// Optional platform WebView hook that loads `open.spotify.com` with the
  /// saved `sp_dc` cookie and intercepts Spotify's own `/api/token` response,
  /// avoiding stale hardcoded TOTP secrets when Spotify rotates them.
  final Future<SpotifyWebToken?> Function({String? spDc})? fetchWebToken;

  String? _accessToken;
  int _accessTokenExpiresAtMs = 0;
  String _clientId = _defaultWebPlayerClientId;

  String? _clientToken;
  int _clientTokenExpiresAtMs = 0;

  bool _needsReauth = false;

  /// True after Spotify returned HTTP 401, indicating the saved session
  /// expired and the user should reauthenticate in Settings → Accounts.
  bool get needsReauth => _needsReauth;

  void _markNeedsReauth(String context) {
    _accessToken = null;
    _accessTokenExpiresAtMs = 0;
    _clientToken = null;
    _clientTokenExpiresAtMs = 0;
    _log.w(
      'Spotify returned HTTP 401 ($context); session expired — '
      'please reauthenticate Spotify in Settings → Accounts',
    );
    if (!_needsReauth) {
      _needsReauth = true;
      notifyListeners();
    }
  }

  void _clearNeedsReauth() {
    if (!_needsReauth) return;
    _needsReauth = false;
    notifyListeners();
  }

  SpotifyRemoteConfig _remoteConfig = const SpotifyRemoteConfig();
  int _remoteConfigFetchedAtMs = 0;
  String _remoteConfigSourceUrl = '';

  final Map<String, _CachedCanvas> _cache = {};
  final Map<String, Future<String?>> _inFlight = {};

  /// Whether a Spotify `sp_dc` cookie is saved.
  bool get isConnected => _config.spotifySpDc.trim().isNotEmpty;

  /// Seeds an in-memory Web Player session captured directly from the login
  /// WebView so Canvas lookups can start immediately.
  void seedSession({
    required String accessToken,
    int? expiresAtMs,
    String? clientId,
    String? clientToken,
  }) {
    final trimmed = accessToken.trim();
    if (trimmed.isEmpty) return;
    _accessToken = trimmed;
    _accessTokenExpiresAtMs =
        expiresAtMs ??
        (_now().millisecondsSinceEpoch + _defaultAccessTokenTtlMs);
    if (clientId != null && clientId.trim().isNotEmpty) {
      _clientId = clientId.trim();
    }
    if (clientToken != null && clientToken.trim().isNotEmpty) {
      _clientToken = clientToken.trim();
      _clientTokenExpiresAtMs =
          _now().millisecondsSinceEpoch +
          _defaultClientTokenTtlSeconds * _msPerSec;
    }
    _clearNeedsReauth();
  }

  /// Clears cached tokens and canvas lookups (called on sign-in / sign-out).
  void resetSession() {
    _accessToken = null;
    _accessTokenExpiresAtMs = 0;
    _clientToken = null;
    _clientTokenExpiresAtMs = 0;
    _cache.clear();
    _clearNeedsReauth();
  }

  /// Returns whether a fresh cache entry exists for [videoId].
  bool hasCached(String videoId) {
    final entry = _cache[videoId];
    if (entry == null) return false;

    return _now().millisecondsSinceEpoch < entry.expiresAtMs;
  }

  /// Synchronously returns the cached Canvas URL for [videoId], or null if
  /// uncached, expired, or known to have no Canvas.
  String? peek(String videoId) {
    final entry = _cache[videoId];
    if (entry == null) return null;
    if (_now().millisecondsSinceEpoch >= entry.expiresAtMs) return null;

    return entry.url;
  }

  /// Resolves the Spotify Canvas MP4 URL for [track], or null if unavailable.
  Future<String?> resolveForTrack(Track track) async {
    if (!isConnected) {
      _log.i('skip "${track.title}": Spotify not connected (no sp_dc)');

      return null;
    }
    if (!_config.spotifyCanvasEnabled) {
      _log.i('skip "${track.title}": Spotify Canvases disabled in settings');

      return null;
    }
    final key = track.videoId;
    if (hasCached(key)) {
      final cached = _cache[key]?.url;
      _log.i(
        cached != null
            ? 'cache HIT for "${track.title}" ($key): $cached'
            : 'cache MISS (no canvas) for "${track.title}" ($key)',
      );

      return cached;
    }

    final pending = _inFlight[key];
    if (pending != null) {
      _log.i('joining in-flight lookup for "${track.title}" ($key)');

      return pending;
    }

    _log.i(
      'lookup start for "${track.title}" by '
      '${track.artists.map((a) => a.name).join(", ")} ($key)',
    );
    final future = _resolveUncached(track);
    _inFlight[key] = future;
    unawaited(
      future.whenComplete(() {
        final _ = _inFlight.remove(key);
      }),
    );

    return future;
  }

  Future<String?> _resolveUncached(Track track) async {
    try {
      final remote = await _loadRemoteConfig();
      final accessToken = await _ensureAccessToken(remote);
      if (accessToken == null) {
        _log.w(
          'no canvas for "${track.title}": failed to get Spotify web access '
          'token',
        );

        return null;
      }

      final clientToken = await _ensureClientToken();
      if (clientToken == null) {
        _log.w(
          'no canvas for "${track.title}": failed to get Spotify client-token',
        );

        return null;
      }

      final searchResult = await _searchSpotifyTrackId(
        track,
        accessToken: accessToken,
        clientToken: clientToken,
        searchHash: remote.searchTracksSha256Hash,
      );
      final match = searchResult.match;
      if (match == null) {
        _log.i(
          'no canvas for "${track.title}": no matching Spotify track found '
          '(transientError=${searchResult.transientError})',
        );
        if (!searchResult.transientError) {
          _storeCache(track.videoId, null);
        }

        return null;
      }

      final hash = _effectiveCanvasHash(remote);
      final hashSource = _config.spotifyCanvasHash.trim().isNotEmpty
          ? 'local-override'
          : (_config.spotifyRemoteConfigUrl.trim().isNotEmpty
                ? 'remote-config'
                : 'default');
      _log.i(
        'matched "${track.title}" -> spotify:track:${match.id} '
        '("${match.name}", score=${match.score}); querying pathfinder/v2 '
        '(hash=$hashSource)',
      );
      final url = await _queryCanvasUrl(
        trackId: match.id,
        accessToken: accessToken,
        clientToken: clientToken,
        sha256Hash: hash,
      );
      _storeCache(track.videoId, url);
      if (url != null) {
        _log.i(
          'FOUND canvas for "${track.title}" (spotify:track:${match.id}): $url',
        );
      } else {
        _log.i(
          'NOT FOUND: spotify:track:${match.id} ("${track.title}") has no '
          'canvas',
        );
      }

      return url;
    } on Object catch (e) {
      _log.w('canvas lookup failed for "${track.title}": $e');

      return null;
    }
  }

  void _storeCache(String videoId, String? url) {
    final ttl = url != null ? _canvasHitTtl : _canvasMissTtl;
    _cache[videoId] = _CachedCanvas(
      url: url,
      expiresAtMs: _now().millisecondsSinceEpoch + ttl.inMilliseconds,
    );
  }

  String _effectiveCanvasHash(SpotifyRemoteConfig remote) {
    final local = _config.spotifyCanvasHash.trim();
    if (local.isNotEmpty) return local;

    return remote.canvasSha256Hash;
  }

  Future<SpotifyRemoteConfig> _loadRemoteConfig() async {
    final url = _config.spotifyRemoteConfigUrl.trim();
    if (url.isEmpty) return const SpotifyRemoteConfig();

    final nowMs = _now().millisecondsSinceEpoch;
    if (url == _remoteConfigSourceUrl &&
        nowMs - _remoteConfigFetchedAtMs < _remoteConfigTtl.inMilliseconds) {
      return _remoteConfig;
    }

    try {
      final response = await _dio.get<Object?>(
        url,
        options: Options(responseType: ResponseType.json),
      );
      final body = _decodeJsonMap(response.data);
      if (body != null) {
        _remoteConfig = SpotifyRemoteConfig.fromJson(body);
        _remoteConfigFetchedAtMs = nowMs;
        _remoteConfigSourceUrl = url;
      }
    } on Object catch (e) {
      _log.w('remote Spotify config fetch failed: $e');
    }

    return _remoteConfig;
  }

  Future<String?> _ensureAccessToken(SpotifyRemoteConfig remote) async {
    final nowMs = _now().millisecondsSinceEpoch;
    if (_accessToken != null &&
        nowMs + _tokenRefreshSkewMs < _accessTokenExpiresAtMs) {
      return _accessToken;
    }

    final spDc = _config.spotifySpDc.trim();
    if (spDc.isEmpty) return null;

    // Prefer the platform WebView token hook when available: it runs
    // open.spotify.com's own JS bundle and TOTP generator against the
    // saved session cookie, so Spotify TOTP rotations never break it.
    if (fetchWebToken case final hook?) {
      try {
        _log.i('fetching Spotify web access token via WebView');
        final captured = await hook(spDc: spDc);
        if (captured != null && captured.accessToken.trim().isNotEmpty) {
          seedSession(
            accessToken: captured.accessToken,
            expiresAtMs: captured.expiresAtMs,
            clientId: captured.clientId,
            clientToken: captured.clientToken,
          );
          _log.i(
            'obtained Spotify web access token via WebView '
            '(clientId=$_clientId, hasClientToken=${captured.clientToken != null})',
          );

          return _accessToken;
        }
        _log.w(
          'WebView token fetch did not return an authenticated token; '
          'falling back to direct HTTP',
        );
      } on Object catch (e) {
        _log.w('WebView token fetch failed: $e');
      }
    }

    final serverTimeSec = await _fetchServerTimeSeconds();
    final serverTimeMs = serverTimeSec != null ? serverTimeSec * 1000 : nowMs;
    final totp = generateSpotifyTotp(remote.totpCipherBytes, nowMs);
    final totpServer = generateSpotifyTotp(
      remote.totpCipherBytes,
      serverTimeMs,
    );

    final headers = <String, Object>{
      'Cookie': 'sp_dc=$spDc',
      'User-Agent': _spotifyUserAgent,
      'Accept': 'application/json',
      'Referer': 'https://open.spotify.com/',
      'Origin': 'https://open.spotify.com',
    };

    final tokenMap =
        await _requestWebToken(
          _webTokenEndpoint,
          queryParameters: <String, Object>{
            'reason': 'init',
            'productType': 'web-player',
            'totp': totp,
            'totpServer': totpServer,
            'totpVer': remote.totpVer,
            'sTime': serverTimeSec ?? (nowMs ~/ 1000),
            'cTime': nowMs,
          },
          headers: headers,
        ) ??
        await _requestWebToken(
          _legacyTokenEndpoint,
          queryParameters: <String, Object>{
            'reason': 'transport',
            'productType': 'web_player',
          },
          headers: headers,
        );

    if (tokenMap == null) {
      _log.w('Spotify token endpoints returned no usable response');

      return null;
    }
    final token = tokenMap['accessToken']?.toString().trim();
    final anonymous = tokenMap['isAnonymous'] == true;
    if (token == null || token.isEmpty || anonymous) {
      _log.w(
        'Spotify sp_dc session did not yield an authenticated web token '
        '(isAnonymous=$anonymous, empty=${token == null || token.isEmpty})',
      );

      return null;
    }

    final rawExp = tokenMap['accessTokenExpirationTimestampMs'];
    final expMs = rawExp is int
        ? rawExp
        : int.tryParse(rawExp?.toString() ?? '') ??
              (nowMs + _defaultAccessTokenTtlMs);
    final cid = tokenMap['clientId']?.toString().trim();
    if (cid != null && cid.isNotEmpty) _clientId = cid;

    _accessToken = token;
    _accessTokenExpiresAtMs = expMs;
    _clearNeedsReauth();
    _log.i('obtained Spotify web access token (clientId=$_clientId)');

    return token;
  }

  Future<int?> _fetchServerTimeSeconds() async {
    try {
      final response = await _dio.get<Object?>(
        _serverTimeEndpoint,
        options: Options(
          headers: const {'User-Agent': _spotifyUserAgent},
          responseType: ResponseType.json,
        ),
      );
      final body = _decodeJsonMap(response.data);
      final raw = body?['serverTime'];
      if (raw is int) return raw;

      return int.tryParse(raw?.toString() ?? '');
    } on Object catch (_) {
      return null;
    }
  }

  Future<Map<dynamic, dynamic>?> _requestWebToken(
    String url, {
    required Map<String, Object> queryParameters,
    required Map<String, Object> headers,
  }) async {
    try {
      final response = await _dio.get<Object?>(
        url,
        queryParameters: queryParameters,
        options: Options(
          headers: headers,
          responseType: ResponseType.json,
          validateStatus: (status) =>
              status != null && status < _httpServerError,
        ),
      );
      if (response.statusCode != _httpOk) {
        if (response.statusCode == _httpUnauthorized) {
          _markNeedsReauth('token request $url');
        } else {
          _log.w('token request $url returned HTTP ${response.statusCode}');
        }

        return null;
      }

      return _decodeJsonMap(response.data);
    } on Object catch (_) {
      return null;
    }
  }

  Future<String?> _ensureClientToken() async {
    final nowMs = _now().millisecondsSinceEpoch;
    if (_clientToken != null &&
        nowMs + _tokenRefreshSkewMs < _clientTokenExpiresAtMs) {
      return _clientToken;
    }

    try {
      final response = await _dio.post<Object?>(
        _clientTokenEndpoint,
        data: <String, Object?>{
          'client_data': <String, Object?>{
            'client_version': _defaultClientVersion,
            'client_id': _clientId,
            'js_sdk_data': <String, Object?>{
              'device_brand': 'unknown',
              'device_model': 'unknown',
              'os': 'linux',
              'os_version': 'unknown',
              'device_id': _deviceId,
              'device_type': 'computer',
            },
          },
        },
        options: Options(
          headers: const <String, Object>{
            'Accept': 'application/json',
            'Content-Type': 'application/json',
            'User-Agent': _spotifyUserAgent,
          },
          responseType: ResponseType.json,
          validateStatus: (status) =>
              status != null && status < _httpServerError,
        ),
      );
      if (response.statusCode != _httpOk) {
        if (response.statusCode == _httpUnauthorized) {
          _markNeedsReauth('clienttoken');
        } else {
          _log.w('Spotify clienttoken returned HTTP ${response.statusCode}');
        }

        return null;
      }
      final body = _decodeJsonMap(response.data);
      final granted = body?['granted_token'];
      if (granted is! Map) return null;
      final token = granted['token']?.toString().trim();
      if (token == null || token.isEmpty) return null;

      final rawExp = granted['expires_after_seconds'];
      final expSec = rawExp is int
          ? rawExp
          : int.tryParse(rawExp?.toString() ?? '') ??
                _defaultClientTokenTtlSeconds;

      _clientToken = token;
      _clientTokenExpiresAtMs = nowMs + expSec * 1000;
      _log.i('obtained Spotify client-token (ttl=${expSec}s)');

      return token;
    } on Object catch (e) {
      _log.w('Spotify client token request failed: $e');

      return null;
    }
  }

  Future<({_TrackMatch? match, bool transientError})> _searchSpotifyTrackId(
    Track track, {
    required String accessToken,
    required String clientToken,
    required String searchHash,
  }) async {
    final cleanedTitle = cleanInfoTitle(track.title).trim();
    final title = cleanedTitle.isNotEmpty ? cleanedTitle : track.title.trim();
    if (title.isEmpty) return (match: null, transientError: false);

    final primaryArtist = track.artists.isNotEmpty
        ? track.artists.first.name.trim()
        : '';
    final query = primaryArtist.isNotEmpty ? '$title $primaryArtist' : title;
    final targetArtists = track.artists.map((a) => a.name).toList();
    final targetDurationMs = track.durationSec * _msPerSec;

    // 1. Primary: Pathfinder v2 `searchTracks` (same endpoint and auth as
    //    `canvas`, avoiding `api.spotify.com/v1/search` 429 rate limits on
    //    Web Player tokens).
    final pathfinderItems = await _searchPathfinderTracks(
      query: query,
      accessToken: accessToken,
      clientToken: clientToken,
      sha256Hash: searchHash,
    );
    if (pathfinderItems != null) {
      if (pathfinderItems.isEmpty) {
        _log.i('Pathfinder searchTracks returned 0 tracks for "$query"');

        return (match: null, transientError: false);
      }

      return (
        match: _pickBestTrack(
          pathfinderItems,
          targetTitle: title,
          targetArtists: targetArtists,
          targetDurationMs: targetDurationMs,
        ),
        transientError: false,
      );
    }

    // 2. Fallback: REST `api.spotify.com/v1/search`.
    final response = await _dio.get<Object?>(
      _searchEndpoint,
      queryParameters: <String, Object>{
        'q': query,
        'type': 'track',
        'limit': _searchLimit,
      },
      options: Options(
        headers: <String, Object>{
          'Authorization': 'Bearer $accessToken',
          'Accept': 'application/json',
          'User-Agent': _spotifyUserAgent,
        },
        responseType: ResponseType.json,
        validateStatus: (status) => status != null && status < _httpServerError,
      ),
    );
    if (response.statusCode != _httpOk) {
      if (response.statusCode == _httpUnauthorized) {
        _markNeedsReauth('REST search');
      } else {
        _log.w(
          'Spotify REST search failed for "$query": HTTP ${response.statusCode}',
        );
      }

      return (match: null, transientError: true);
    }

    final body = _decodeJsonMap(response.data);
    final tracks = body?['tracks'];
    if (tracks is! Map) return (match: null, transientError: false);
    final items = tracks['items'];
    if (items is! List || items.isEmpty) {
      _log.i('Spotify REST search returned 0 tracks for "$query"');

      return (match: null, transientError: false);
    }

    return (
      match: _pickBestTrack(
        items,
        targetTitle: title,
        targetArtists: targetArtists,
        targetDurationMs: targetDurationMs,
      ),
      transientError: false,
    );
  }

  /// Queries Pathfinder v2 `searchTracks` and normalizes hits into the
  /// `{id, name, duration_ms, artists: [{name}]}` shape for `_pickBestTrack`.
  /// Returns null on HTTP/GraphQL failure so the caller can fall back.
  Future<List<Map<String, Object?>>?> _searchPathfinderTracks({
    required String query,
    required String accessToken,
    required String clientToken,
    required String sha256Hash,
  }) async {
    try {
      final response = await _dio.post<Object?>(
        _pathfinderEndpoint,
        data: <String, Object?>{
          'variables': <String, Object?>{
            'searchTerm': query,
            'offset': 0,
            'limit': _searchLimit,
            'numberOfTopResults': _searchLimit,
            'includeAudiobooks': false,
            'includeArtistHasConcertsField': false,
            'includePreReleases': false,
            'includeAuthors': false,
          },
          'operationName': 'searchTracks',
          'extensions': <String, Object?>{
            'persistedQuery': <String, Object?>{
              'version': 1,
              'sha256Hash': sha256Hash,
            },
          },
        },
        options: Options(
          headers: <String, Object>{
            'Content-Type': 'application/json',
            'Accept': 'application/json',
            'Authorization': 'Bearer $accessToken',
            'client-token': clientToken,
            'User-Agent': _spotifyUserAgent,
          },
          responseType: ResponseType.json,
          validateStatus: (status) =>
              status != null && status < _httpServerError,
        ),
      );
      if (response.statusCode != _httpOk) {
        if (response.statusCode == _httpUnauthorized) {
          _markNeedsReauth('pathfinder/v2 searchTracks');
        } else {
          _log.w(
            'pathfinder/v2 searchTracks failed for "$query": '
            'HTTP ${response.statusCode}',
          );
        }

        return null;
      }

      final body = _decodeJsonMap(response.data);
      if (body?['errors'] case final Object errors) {
        _log.w('pathfinder/v2 searchTracks returned errors: $errors');
      }
      final data = body?['data'];
      if (data is! Map) return null;
      final searchV2 = data['searchV2'];
      if (searchV2 is! Map) return null;
      final tracksV2 = searchV2['tracksV2'];
      if (tracksV2 is! Map) return null;
      final rawItems = tracksV2['items'];
      if (rawItems is! List) return const [];

      final out = <Map<String, Object?>>[];
      for (final entry in rawItems) {
        if (entry is! Map) continue;
        final item = entry['item'];
        if (item is! Map) continue;
        final trackData = item['data'];
        if (trackData is! Map) continue;

        var id = trackData['id']?.toString().trim() ?? '';
        if (id.isEmpty) {
          final uri = trackData['uri']?.toString().trim() ?? '';
          const prefix = 'spotify:track:';
          if (uri.startsWith(prefix)) id = uri.substring(prefix.length);
        }
        if (id.isEmpty) continue;

        final name = trackData['name']?.toString() ?? '';
        final durationMap = trackData['duration'];
        final durMs = durationMap is Map
            ? durationMap['totalMilliseconds']
            : null;
        final artistsMap = trackData['artists'];
        final artistItems = artistsMap is Map ? artistsMap['items'] : null;
        final artists = <Map<String, String>>[];
        if (artistItems is List) {
          for (final artistEntry in artistItems) {
            if (artistEntry is! Map) continue;
            final profile = artistEntry['profile'];
            final artistName = profile is Map
                ? profile['name']?.toString().trim()
                : null;
            if (artistName != null && artistName.isNotEmpty) {
              artists.add({'name': artistName});
            }
          }
        }
        out.add({
          'id': id,
          'name': name,
          'duration_ms': durMs,
          'artists': artists,
        });
      }

      return out;
    } on Object catch (e) {
      _log.w('pathfinder/v2 searchTracks exception for "$query": $e');

      return null;
    }
  }

  Future<String?> _queryCanvasUrl({
    required String trackId,
    required String accessToken,
    required String clientToken,
    required String sha256Hash,
  }) async {
    final response = await _dio.post<Object?>(
      _pathfinderEndpoint,
      data: buildSpotifyCanvasQueryBody(
        trackId: trackId,
        sha256Hash: sha256Hash,
      ),
      options: Options(
        headers: <String, Object>{
          'Content-Type': 'application/json',
          'Accept': 'application/json',
          'Authorization': 'Bearer $accessToken',
          'client-token': clientToken,
          'User-Agent': _spotifyUserAgent,
        },
        responseType: ResponseType.json,
        validateStatus: (status) => status != null && status < _httpServerError,
      ),
    );
    if (response.statusCode != _httpOk) {
      if (response.statusCode == _httpUnauthorized) {
        _markNeedsReauth('pathfinder/v2 canvas');
      } else {
        _log.w(
          'pathfinder/v2 canvas query for spotify:track:$trackId returned '
          'HTTP ${response.statusCode}',
        );
      }

      return null;
    }

    final decoded = _decodeJsonMap(response.data);
    if (decoded?['errors'] case final Object errors) {
      _log.w('pathfinder/v2 canvas query returned errors: $errors');
    }

    return parseSpotifyCanvasUrl(decoded);
  }

  /// Releases the HTTP client if owned by this service.
  void close() {
    if (_ownsDio) _dio.close();
  }
}

typedef _TrackMatch = ({String id, String name, int score});

/// Selects the best matching Spotify track from search result [items].
_TrackMatch? _pickBestTrack(
  List<dynamic> items, {
  required String targetTitle,
  required List<String> targetArtists,
  required int targetDurationMs,
}) {
  final normTitle = _normalizeMatch(targetTitle);
  final normArtists = targetArtists
      .map(_normalizeMatch)
      .where((a) => a.isNotEmpty)
      .toList();

  String? bestId;
  var bestName = '';
  var bestScore = -1;

  for (final raw in items) {
    if (raw is! Map) continue;
    final id = raw['id']?.toString().trim();
    if (id == null || id.isEmpty) continue;

    final rawName = raw['name']?.toString() ?? '';
    final name = _normalizeMatch(cleanInfoTitle(rawName));
    final rawArtists = raw['artists'];
    final itemArtists = <String>[];
    if (rawArtists is List) {
      for (final a in rawArtists) {
        if (a is Map) {
          final n = _normalizeMatch(a['name']?.toString() ?? '');
          if (n.isNotEmpty) itemArtists.add(n);
        }
      }
    }
    final rawDur = raw['duration_ms'];
    final durMs = rawDur is int
        ? rawDur
        : int.tryParse(rawDur?.toString() ?? '');

    var score = 0;
    if (name == normTitle) {
      score += _scoreExactTitle;
    } else if (name.contains(normTitle) || normTitle.contains(name)) {
      score += _scorePartialTitle;
    }

    if (normArtists.isNotEmpty && itemArtists.isNotEmpty) {
      final matched = normArtists.any(
        (ta) => itemArtists.any(
          (ia) => ia == ta || ia.contains(ta) || ta.contains(ia),
        ),
      );
      if (matched) {
        score += _scoreArtistMatch;
      } else {
        // Different artist altogether: skip unless nothing better matches.
        score += _scoreArtistMismatch;
      }
    }

    if (targetDurationMs > 0 && durMs != null && durMs > 0) {
      final diff = (targetDurationMs - durMs).abs();
      if (diff <= _durationExactToleranceMs) {
        score += _scoreDurationExact;
      } else if (diff <= _maxDurationDiffMs) {
        score += _scoreDurationClose;
      } else {
        score += _scoreDurationMismatch;
      }
    }

    if (score > bestScore) {
      bestScore = score;
      bestId = id;
      bestName = rawName;
    }
  }

  return (bestId != null && bestScore >= _minMatchScore)
      ? (id: bestId, name: bestName, score: bestScore)
      : null;
}

final RegExp _nonAlnumRe = RegExp('[^a-z0-9]+');

String _normalizeMatch(String value) =>
    value.toLowerCase().replaceAll(_nonAlnumRe, ' ').trim();

Map<dynamic, dynamic>? _decodeJsonMap(Object? raw) {
  if (raw is Map) return raw;
  if (raw is String && raw.isNotEmpty) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) return decoded;
    } on Object catch (_) {}
  }

  return null;
}

String _randomDeviceId() {
  final rng = math.Random.secure();
  final buf = StringBuffer();
  for (var i = 0; i < _deviceIdLength; i++) {
    buf.write(rng.nextInt(_hexRadix).toRadixString(_hexRadix));
  }

  return buf.toString();
}
