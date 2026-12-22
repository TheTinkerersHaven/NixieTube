// Stream URL resolution via the InnerTube player endpoint.
//
// The anonymous VISIONOS client comes first: its audio URLs need no
// deciphering and serve arbitrary byte ranges, so a normal track plays
// straight from the URL. When VISIONOS answers with a login or
// age-restriction status, the signed-in WEB_REMIX client is asked instead
// and its signatureCipher formats are solved with the JS challenge solver
// (see js_challenge_solver.dart); a format is never handed to the player
// while it is still encrypted. TVHTML5 and Android VR are the last
// resorts for restricted tracks the solver cannot read.
//
// Solving means satisfying challenges the player script defines, and the
// expensive half of that — parsing the 2.6 MB script — depends only on the
// player version. So the solver prefers the pre-solved script published
// for that version (player_presolver.dart, produced by
// tool/ejs_presolve.js) and downloads the raw script only when no
// pre-solved one is available.

import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform, SocketException;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:nixietube/core/innertube/auth_session.dart';
import 'package:nixietube/core/innertube/desktop_botguard.dart';
import 'package:nixietube/core/innertube/js_challenge_solver.dart';
import 'package:nixietube/core/innertube/json.dart';
import 'package:nixietube/core/innertube/player_presolver.dart';
import 'package:nixietube/core/innertube/po_token.dart';
import 'package:nixietube/core/models/audio_quality.dart';
import 'package:nixietube/core/player/stream_proxy.dart';
import 'package:nixietube/sys/http_client.dart';
import 'package:nixietube/sys/log.dart';

/// Stream resolution diagnostics.
const _log = TaggedLog('stream');

const _visionosUserAgent =
    'Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 '
    '(KHTML, like Gecko) Version/26.0 Safari/605.1.15';
const _ytOrigin = 'https://www.youtube.com';
const _ytPlayer = 'https://www.youtube.com/youtubei/v1/player?alt=json';
const _musicPlayer = 'https://music.youtube.com/youtubei/v1/player?alt=json';

const _gateStatuses = {
  'LOGIN_REQUIRED',
  'AGE_VERIFICATION_REQUIRED',
  'AGE_CHECK_REQUIRED',
  'CONTENT_CHECK_REQUIRED',
};

class _PlayerClient {
  const _PlayerClient({
    required this.name,
    required this.id,
    required this.version,
    required this.userAgent,
    this.useMusicEndpoint = false,
    this.includeUserAgentInContext = false,
    this.osName,
    this.osVersion,
    this.deviceMake,
    this.deviceModel,
    this.androidSdkVersion,
    this.authenticated = false,
    this.useSignatureTimestamp = false,
    this.useCipherFallback = false,
    this.rangeLimited = false,
  });

  final String name;
  final String id;
  final String version;
  final String userAgent;
  final bool useMusicEndpoint;
  final bool includeUserAgentInContext;
  final String? osName;
  final String? osVersion;
  final String? deviceMake;
  final String? deviceModel;
  final String? androidSdkVersion;
  final bool authenticated;

  /// Whether the player response needs a `signatureTimestamp` from the
  /// watch page. Only the WEB clients do; sending one to a native client
  /// makes the request fail with an invalid-argument error.
  final bool useSignatureTimestamp;

  /// Whether formats that only carry a `signatureCipher` may be solved
  /// with the JS challenge solver instead of being skipped.
  final bool useCipherFallback;

  /// Whether this client's URLs refuse open-ended ranges and stop serving
  /// after about a megabyte, so they need the loopback proxy.
  final bool rangeLimited;
}

const _visionos = _PlayerClient(
  name: 'VISIONOS',
  id: '101',
  version: '1.02',
  userAgent: _visionosUserAgent,
  useMusicEndpoint: true,
  osName: 'visionOS',
  osVersion: '26.5.23O471',
  deviceMake: 'Apple',
  deviceModel: 'RealityDevice17,1',
);

const _androidVr165 = _PlayerClient(
  name: 'ANDROID_VR',
  id: '28',
  version: '1.65.10',
  userAgent:
      'com.google.android.apps.youtube.vr.oculus/1.65.10 '
      '(Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip',
  // The Android VR client is a YouTube client, not a Music one: the
  // music endpoint rejects it with HTTP 400, while youtube.com answers
  // with direct URLs (including age-restricted tracks). It therefore
  // keeps the resolver's default and is not sent to the music endpoint.
  includeUserAgentInContext: true,
  osName: 'Android',
  osVersion: '12L',
  deviceMake: 'Oculus',
  deviceModel: 'Quest 3',
  androidSdkVersion: '32',
  // Carries the cookie session when one exists. A fallback for tracks
  // the solver cannot read: its direct URLs need no deciphering, but the
  // edge stops serving them after about a megabyte.
  authenticated: true,
  rangeLimited: true,
);

const _androidVr161 = _PlayerClient(
  name: 'ANDROID_VR',
  id: '28',
  version: '1.61.48',
  userAgent:
      'com.google.android.apps.youtube.vr.oculus/1.61.48 '
      '(Linux; U; Android 12; en_US; Quest 3; '
      'Build/SQ3A.220605.009.A1; Cronet/132.0.6808.3)',
  includeUserAgentInContext: true,
  osName: 'Android',
  osVersion: '12',
  deviceMake: 'Oculus',
  deviceModel: 'Quest 3',
  androidSdkVersion: '32',
  authenticated: true,
  rangeLimited: true,
);

/// The browser the WEB_REMIX player request and the PO-token watch page
/// present. The phone's solver WebView is set to it too, so the BotGuard
/// snapshot and the HTTP requests describe the same browser.
const webRemixUserAgent =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:140.0) '
    'Gecko/20100101 Firefox/140.0';

const _webRemix = _PlayerClient(
  name: 'WEB_REMIX',
  id: '67',
  version: '1.20260707.12.00',
  userAgent: webRemixUserAgent,
  useMusicEndpoint: true,
  authenticated: true,
  useSignatureTimestamp: true,
  useCipherFallback: true,
  rangeLimited: true,
);

const _tvHtml5Downgraded = _PlayerClient(
  name: 'TVHTML5',
  id: '7',
  version: '5.20260707',
  userAgent: 'Mozilla/5.0 (ChromiumStylePlatform) Cobalt/Version',
  includeUserAgentInContext: true,
  // A fallback for restricted tracks: TVHTML5 answers an open-ended
  // range with the rest of the track, so its URLs play in full.
  authenticated: true,
);

/// Direct audio stream URL plus metadata.
class ResolvedStream {
  /// Describes one playable rendition: where it streams from, how large it is
  /// and whether the URL may be reused.
  const ResolvedStream({
    required this.url,
    required this.bitrate,
    this.codec,
    this.durationSec = 0,
    this.cacheable = true,
    this.rangeLimited = false,
    this.loudnessDb,
    this.hlsUrl,
  });

  /// The direct audio URL the engine opens; it carries the signature the edge
  /// checks and stops serving within hours.
  final String url;

  /// The rendition's bitrate in bits per second, which is what decides which
  /// format wins.
  final int bitrate;

  /// The codec name the response gave, such as `opus`; null when it named
  /// none.
  final String? codec;

  /// Whether this URL may be reused from cache. False for URLs minted by
  /// deciphering a `signatureCipher`: the signature/URL family is
  /// short-lived and replaying it minutes later is refused by the edge.
  final bool cacheable;

  /// Whether the edge refuses open-ended ranges on this URL and stops
  /// serving it after about a megabyte. Only those URLs need the loopback
  /// proxy; the VISIONOS URLs serve arbitrary ranges and play directly.
  final bool rangeLimited;

  /// How far the track sits above YouTube's loudness reference, in dB;
  /// null when the response did not say.
  ///
  /// The player response of the web client names it per format, or once
  /// for the whole track (`playerConfig.audioConfig`), and YouTube's own
  /// player scales the output by `-loudnessDb` to reach the reference.
  /// VISIONOS carries it per format too (probed live); the VR/TV clients
  /// may omit it, and there normalisation has nothing to apply.
  final double? loudnessDb;

  /// Track length from the same player response, or 0 when absent. The
  /// player's `videoDetails` carries it, so a resolved track's queue row
  /// gets its length for free; that is the only source signed-out
  /// sessions have (list rows themselves never carry one).
  final int durationSec;

  /// The HLS manifest the same response offered, or null when it named
  /// none. Playback prefers its rendition (see `_finish`): segments are
  /// separate requests, so the edge's per-URL byte budget never comes
  /// up, at the cost of the proxy capture a progressive play makes.
  final String? hlsUrl;

  /// This stream with some fields replaced — the url fixes answer back.
  ResolvedStream copyWith({
    String? url,
    int? bitrate,
    String? codec,
    int? durationSec,
    bool? cacheable,
    bool? rangeLimited,
    double? loudnessDb,
    String? hlsUrl,
  }) => ResolvedStream(
    url: url ?? this.url,
    bitrate: bitrate ?? this.bitrate,
    codec: codec ?? this.codec,
    durationSec: durationSec ?? this.durationSec,
    cacheable: cacheable ?? this.cacheable,
    rangeLimited: rangeLimited ?? this.rangeLimited,
    loudnessDb: loudnessDb ?? this.loudnessDb,
    hlsUrl: hlsUrl ?? this.hlsUrl,
  );
}

/// Why a [StreamResolver.resolve] answered nothing.
///
/// The difference matters to the listener: an unreachable network is theirs
/// to fix and says nothing about the song, while a track YouTube will not
/// serve is the opposite. Both used to read "region/age restriction".
enum ResolveFailure {
  /// The request died on the way out — no connection, a DNS failure, a
  /// timeout — so nothing was learned about the track.
  offline,

  /// YouTube answered, and none of its clients offered a playable stream:
  /// region, age restriction, members-only, or a track that is not there.
  unplayable,

  /// Nothing has failed in this run.
  none,
}

/// A JSON number as a double, or null when it is not one.
double? _numOf(dynamic node) => switch (node) {
  final num n => n.toDouble(),
  final String s => double.tryParse(s),
  _ => null,
};

/// The reference level YouTube normalises to, used when a response names
/// the track's absolute loudness but not the distance from that target.
const _defaultLoudnessTargetLkfs = -14.0;

/// Bits in a byte, for turning a rendition's `clen` over its `dur` into
/// a bitrate estimate.
const _bitsPerByte = 8;

/// Milliseconds in a second and bits in a kilobit, for the media
/// playlist's bitrate sums.
const _msPerSecond = 1000;
const _bitsPerKilo = 1000;

/// How far [format] of [res] sits above YouTube's loudness reference.
///
/// The web client's player response carries it in three shapes, in
/// order of preference: on the format itself (a format mixed to its own
/// loudness), once for the track (`audioConfig.loudnessDb`), or as the
/// track's absolute level, which is the distance from the target. The
/// native clients carry none of them.
double? _loudnessOf(dynamic res, Map<dynamic, dynamic> format) {
  final own = _numOf(format['loudnessDb']);
  if (own != null) return own;
  final config = nav(res, const ['playerConfig', 'audioConfig']);
  if (config is Map) {
    final named = _numOf(config['loudnessDb']);
    if (named != null) return named;
    final absolute =
        _numOf(config['perceptualLoudnessDb']) ??
        _numOf(config['trackAbsoluteLoudnessLkfs']);
    if (absolute != null) {
      final target =
          _numOf(config['loudnessTargetLkfs']) ?? _defaultLoudnessTargetLkfs;

      return absolute - target;
    }
  }

  return null;
}

String? _codecOf(String mime) {
  final idx = mime.indexOf('codecs=');
  if (idx < 0) return null;
  var codecs = mime.substring(idx + 'codecs='.length).trim();
  codecs = codecs.replaceAll('"', '');
  final first = codecs.split(RegExp('[, ]')).firstOrNull;
  if (first == null || first.trim().isEmpty) return null;

  return first.trim();
}

/// A resolved stream plus the moment it expires from the cache.
class _CacheEntry {
  const _CacheEntry(this.stream, this.expiry);

  final ResolvedStream stream;
  final DateTime expiry;
}

/// One HLS master-playlist choice. [bandwidth] drives the quality ceiling;
/// [bitrate] is what the interface reports, preferring the declared average.
/// A rendition that names neither is 0: the interface then shows no number,
/// rather than the direct format's bitrate, which is another stream's.
class _HlsRendition {
  const _HlsRendition({
    required this.url,
    required this.bandwidth,
    this.averageBandwidth,
    this.audioOnly = true,
    this.isDefault = false,
  });

  final String url;
  final int bandwidth;
  final int? averageBandwidth;
  final bool audioOnly;
  final bool isDefault;

  int get bitrate => averageBandwidth ?? bandwidth;
}

/// The stream to play from [streams] at [quality].
///
/// The highest bitrate that fits the ceiling; when every stream is above
/// it, the lowest one instead (a smaller stream that plays beats a stall
/// on a slow link). Null when there is nothing to play.
@visibleForTesting
ResolvedStream? bestStreamFor(
  List<ResolvedStream> streams,
  AudioQuality quality,
) {
  if (streams.isEmpty) return null;
  final cap = quality.maxBitrate;
  ResolvedStream? best;
  ResolvedStream? lowest;
  for (final stream in streams) {
    if (lowest == null || stream.bitrate < lowest.bitrate) lowest = stream;
    if (cap != null && stream.bitrate > cap) continue;
    if (best == null || stream.bitrate > best.bitrate) best = stream;
  }

  return best ?? lowest;
}

/// How many times one resolve may refresh the visitor id.
///
/// One: a second client asking the same YouTube question usually gets the
/// same verdict, so refreshing for each of them multiplies homepage reads
/// without changing the answer.
class _VisitorBudget {
  bool _used = false;

  /// Whether the caller may refresh; false once somebody already did.
  bool take() => !_used && (_used = true);
}

/// Resolves direct audio stream URLs through the InnerTube player endpoint.
class StreamResolver {
  /// Builds a resolver over the session `auth` gives, or over the one `cookie`
  /// makes of it; every other argument is a seam a test replaces.
  StreamResolver({
    Dio? dio,
    AuthSession auth = const AuthSession.anonymous(),
    String? cookie,
    this._authProvider,
    this.challengeSolver,
    this.presolvedPlayers,
    this.quality,
    this.hlsManifestTimeout = const Duration(seconds: 30),
  }) : _dio = dio ?? newHttpClient(),
       _auth = cookie == null
           ? auth
           : AuthSession(
               cookie: cookie,
               sapisidHash: auth.sapisidHash,
               accessToken: auth.accessToken,
               sessionToken: auth.sessionToken,
             );

  /// Solves signatureCipher / throttling challenges. Injectable for
  /// tests; defaults to the platform WebView solver.
  final ChallengeSolver? challengeSolver;

  /// The pre-solved player scripts this resolver fetches. Injectable for
  /// tests; defaults to the published branch, read through [_dio].
  final PresolvedPlayers? presolvedPlayers;

  /// Maximum age of a cached visitor id before it is re-fetched.
  static const visitorTtl = Duration(minutes: 30);

  /// How long a resolved stream URL is reused before being re-resolved.
  /// Stream URLs can die server-side well before their `expire` timestamp,
  /// so the TTL is deliberately short.
  static const cacheTtl = Duration(minutes: 5);

  /// The bitrate ceiling the player asked for, re-read per resolve so a
  /// settings change applies to the next track. Null or [AudioQuality.auto]
  /// takes whatever is best.
  final AudioQuality Function()? quality;

  /// Upper bound for reading an HLS manifest. The default client has no
  /// socket timeouts of its own, so without this a blackholed manifest can
  /// hold the whole play request open instead of falling back to progressive.
  final Duration hlsManifestTimeout;

  /// Why the last [resolve] answered nothing, so the player can say whether
  /// to check the connection or the track. [ResolveFailure.none] after a
  /// resolve that found a stream.
  ResolveFailure lastFailure = ResolveFailure.none;

  Dio _dio;

  AuthSession _auth;
  final AuthSession Function()? _authProvider;
  ChallengeSolver? _jsSolver;
  PresolvedPlayers? _presolved;

  /// Mints the PO tokens that let a deciphered URL serve a whole track.
  PoTokenMinter? _poMinter;
  DesktopBotGuardRuntime? _botGuard;
  String? _poUserAgent;

  String? _visitor;

  /// The watch page's player bootstrap: the signature timestamp WEB_REMIX
  /// needs, the player version, and where its script lives. The script
  /// itself is only fetched when no pre-solved copy covers that version.
  String? _bootstrapPlayerId;
  String? _bootstrapJsPath;
  String? _bootstrapJs;
  int? _bootstrapSts;
  DateTime? _bootstrapAt;
  static const _bootstrapTtl = Duration(minutes: 30);

  /// When the cached visitor id was fetched. Visitor-bound stream URLs can
  /// die server-side well before their `expire` timestamp (the edge has
  /// returned 403 on minutes-old, IP-correct URLs), so the id is treated
  /// as perishable and re-fetched when older than [visitorTtl].
  DateTime? _visitorAt;

  /// Cached resolved streams keyed by video id. Only successful resolves
  /// are stored; a track that currently resolves to null is retried fresh
  /// each time in case it becomes playable later.
  final Map<String, _CacheEntry> _cache = {};

  /// The visitor fetch in flight, shared by every caller that needs one.
  Future<String?>? _visitorFetch;

  /// A forced refresh queued behind an older fetch, shared by all callers
  /// that asked for the new visitor generation.
  Future<String?>? _visitorRefresh;

  /// Updates the complete auth session used by authenticated player clients.
  set auth(AuthSession value) => _auth = value;

  /// Backwards-compatible cookie setter.
  set cookie(String? value) => _auth = AuthSession(
    cookie: value,
    sapisidHash: _auth.sapisidHash,
    accessToken: _auth.accessToken,
    sessionToken: _auth.sessionToken,
  );

  /// Releases the HTTP client. Call once at shutdown; in-flight
  /// requests fail fast instead of hanging on dispose.
  void close() {
    _dio.close();
    _poMinter?.close();
    _poMinter = null;
    unawaited(_botGuard?.close());
    _botGuard = null;
  }

  /// Drops all HTTP-side stream state the way an app restart would:
  /// pooled keepalive connections plus the cached visitor id. The next
  /// resolve refetches everything. Called when a stream-URL family
  /// keeps dying (edge 403s on fresh URLs), before surfacing an error.
  Future<void> reset() async {
    _visitor = null;
    _visitorAt = null;
    _cache.clear();
    // The minter holds its own client and BotGuard session: a reset that
    // only dropped the session kept minting from the same pooled sockets.
    _poMinter?.close();
    _poMinter = null;
    // The BotGuard document comes with it: a reset means "as if restarted",
    // and a wedged document would keep failing every mint that follows.
    unawaited(_botGuard?.close());
    _botGuard = null;
    // The pre-solver reads through this client, so it has to be replaced
    // together with it.
    _presolved = null;
    try {
      _dio.close();
    } on Object catch (_) {}
    _dio = newHttpClient();
  }

  /// Forces the next resolve to mint URLs under a fresh visitor id.
  /// Called on every stream retry: retries that re-resolve under the same
  /// poisoned visitor just mint another dead URL family.
  ///
  /// The cached entries were minted under the poisoned visitor, so they go
  /// with it: the retry that triggered this must not be answered from them.
  Future<void> refreshVisitor() async {
    _cache.clear();
    await _visitorData(true);
  }

  /// Fetches the cached visitor id ahead of the first resolve, so the
  /// first play does not wait on the YouTube homepage read that mints
  /// it. Fire-and-forget: failures are retried by the resolve path.
  void warmUp() {
    if (_visitor == null || _visitorAt == null) {
      unawaited(_visitorData(false));
    }
    // Warm the JS challenge solver too: its first desktop window takes
    // seconds to create, and the first age-restricted play should not pay
    // for that.
    final solver = _jsSolver ??= JsChallengeSolver();
    unawaited(solver.warmUp());
  }

  /// Resolves the highest-bitrate direct audio URL for [videoId], or null
  /// when nothing playable is offered.
  ///
  /// The anonymous VISIONOS client comes first, signed in or not: its
  /// audio URLs need no deciphering and serve arbitrary byte ranges, so a
  /// normal track plays straight from the URL. Only when VISIONOS answers
  /// with a login or age-restriction status does the resolver take the
  /// authenticated WEB_REMIX route and solve that client's signature and
  /// throttling challenges with the JS solver.
  ///
  /// [proxy] wraps range-limited URLs in the loopback proxy (the default).
  /// [force] bypasses the cache; the proxy uses it when it needs a fresh
  /// raw URL after the edge's per-URL budget runs out.
  /// [preferHls] (the default) hands back the response's HLS rendition
  /// when it offered one; the proxy's re-resolve passes false.
  Future<ResolvedStream?> resolve(
    String videoId, {
    bool proxy = true,
    bool force = false,
    bool preferHls = true,
  }) async {
    lastFailure = ResolveFailure.none;
    // Shared by every client this resolve tries, so the visitor id is
    // refreshed at most once for a track that no client can play.
    final visitorBudget = _VisitorBudget();
    final entry = _cache[videoId];
    if (!force &&
        entry != null &&
        entry.stream.cacheable &&
        DateTime.now().isBefore(entry.expiry)) {
      // The cache keeps the URL the player request minted, not the loopback
      // one the engine plays: finishing it here is what makes a cached
      // stream as playable as a freshly resolved one. Handing the raw URL
      // back instead skips the proxy, and a range-limited URL opens, plays
      // a fraction of a second and then stalls — every skip served from
      // this cache played the wrong thing or nothing at all.
      return await _finish(
        videoId,
        entry.stream,
        proxy,
        preferHls: preferHls,
      );
    }

    final provider = _authProvider;
    if (provider != null) {
      _auth = provider();
    }
    _log.d(
      'Resolve auth for $videoId: '
      'cookie=${_auth.cookie?.isNotEmpty ?? false} '
      'sapisidHash=${_auth.sapisidHash?.isNotEmpty ?? false} '
      'bearer=${_auth.accessToken?.isNotEmpty ?? false}',
    );

    final visitor = await _visitorData(false);
    final anonymous = await _resolveClient(
      videoId,
      _visionos,
      visitor,
      visitorBudget: visitorBudget,
    );
    if (anonymous != null) {
      _rememberStream(videoId, anonymous);

      return await _finish(videoId, anonymous, proxy, preferHls: preferHls);
    }
    final hasCookie = _auth.cookie?.isNotEmpty ?? false;
    if (hasCookie) {
      // Age-restricted music: WEB_REMIX answers with signatureCipher
      // only. Solving it needs the watch page's player version and
      // signature timestamp; both are cached across tracks. The PO
      // tokens are what let the deciphered URL serve the whole track.
      final bootstrap = await _watchBootstrap(videoId, authenticated: true);
      final tokens = await _mintPoTokens(videoId, visitor);
      final solved = await _resolveClient(
        videoId,
        _webRemix,
        visitor,
        signatureTimestamp: bootstrap.signatureTimestamp,
        challenges: () => _challenges(bootstrap, authenticated: true),
        poToken: tokens?.playerRequest,
        streamToken: tokens?.streamingData,
        userAgent: tokens == null ? null : _poUserAgent,
        visitorBudget: visitorBudget,
      );
      if (solved != null) {
        _rememberStream(videoId, solved);

        return await _finish(videoId, solved, proxy, preferHls: preferHls);
      }
      // The cookie session's other clients, for tracks WEB_REMIX refuses
      // or the solver cannot read. Their URLs are range-limited too.
      for (final client in const [
        _tvHtml5Downgraded,
        _androidVr165,
        _androidVr161,
      ]) {
        final stream = await _resolveClient(
          videoId,
          client,
          visitor,
          visitorBudget: visitorBudget,
        );
        if (stream != null) {
          _rememberStream(videoId, stream);

          return await _finish(videoId, stream, proxy, preferHls: preferHls);
        }
      }
    } else {
      // Signed out there is no session to solve ciphers with; the Android
      // VR clients still serve part of the public catalogue directly.
      for (final client in const [_androidVr165, _androidVr161]) {
        final stream = await _resolveClient(
          videoId,
          client,
          visitor,
          visitorBudget: visitorBudget,
        );
        if (stream != null) {
          _rememberStream(videoId, stream);

          return await _finish(videoId, stream, proxy, preferHls: preferHls);
        }
      }
    }
    // Every client answered and none had a stream: the track, not the link.
    if (lastFailure == ResolveFailure.none) {
      lastFailure = ResolveFailure.unplayable;
    }
    _log.w('No playable stream for $videoId (${lastFailure.name})');

    return null;
  }

  /// Resolves [videoId]'s HLS manifest as a stream, or null when the player
  /// offers none.
  ///
  /// The manifest's segments are separate requests, each with its own
  /// delivery budget, so this is the way past the edge's megabyte ceiling
  /// that cuts a progressive URL mid-track: the same track resolves to one
  /// long response there, and only replacing the player's source can switch.
  /// Never cacheable and never proxied: the engine reads the manifest and
  /// its segments itself.
  Future<ResolvedStream?> resolveHls(String videoId) async {
    final visitor = await _visitorData(false);
    dynamic res;
    try {
      res = await _playerRequest(videoId, _visionos, visitor);
    } on Object catch (error) {
      _noteTransportFailure(error);
      _log.w('HLS probe failed for $videoId: $error');

      return null;
    }
    final status = str(nav(res, const ['playabilityStatus', 'status']));
    if (status != null && status != 'OK') {
      _log.d('HLS probe for $videoId: status=$status');

      return null;
    }
    final hls = str(nav(res, const ['streamingData', 'hlsManifestUrl']));
    if (hls == null || hls.isEmpty) {
      _log.d('No HLS manifest for $videoId');

      return null;
    }
    // The media playlist, not the master: the engine then never chooses
    // for itself (a master could hand it a video rendition again). The
    // cache parses it as a playlist with no variants and takes it as is.
    final rendition = await _hlsRendition(hls);
    if (rendition == null) {
      _log.d('HLS manifest for $videoId did not answer');

      return null;
    }
    _log.i('HLS manifest for $videoId');

    return ResolvedStream(
      url: rendition.url,
      bitrate: rendition.bitrate,
      codec: 'hls',
      durationSec: _lengthOf(res) ?? 0,
      cacheable: false,
    );
  }

  /// Records a failure that never reached YouTube, which is the one the
  /// listener can act on. A request the service answered — however uselessly
  /// — is not one of these.
  void _noteTransportFailure(Object error) {
    if (lastFailure == ResolveFailure.offline) return;
    if (!_isTransportFailure(error)) return;
    lastFailure = ResolveFailure.offline;
  }

  /// Whether [error] happened on the way out: no connection, no DNS, or a
  /// socket that went quiet before the answer arrived.
  static bool _isTransportFailure(Object error) {
    if (error is DioException) {
      return switch (error.type) {
        DioExceptionType.connectionError ||
        DioExceptionType.connectionTimeout ||
        DioExceptionType.sendTimeout ||
        DioExceptionType.receiveTimeout => true,
        _ => error.error is SocketException,
      };
    }

    return error is SocketException || error is TimeoutException;
  }

  /// Cached visitor id, fetched from the YouTube homepage once. Stream URLs
  /// are bound to it; [refresh] re-fetches after a rejection (visitor ids
  /// rotate server-side).
  Future<String?> _visitorData(bool refresh) async {
    final visitorAt = _visitorAt;
    if (!refresh &&
        _visitor != null &&
        visitorAt != null &&
        DateTime.now().difference(visitorAt) < visitorTtl) {
      return _visitor;
    }
    final pendingRefresh = _visitorRefresh;
    if (pendingRefresh != null) return pendingRefresh;
    // One fetch at a time: a burst of resolves (a shelf of tiles, a retry
    // racing the prefetch) would otherwise each download the homepage.
    final running = _visitorFetch;
    if (running != null) {
      if (!refresh) return running;
      // A refresh must not inherit the visitor the old fetch was already
      // bringing back. Queue one new generation and share it with every
      // other caller that asks for a refresh while this one is pending.
      late final Future<String?> next;
      next = running.then((_) => _startVisitorFetch()).whenComplete(() {
        if (identical(_visitorRefresh, next)) _visitorRefresh = null;
      });
      _visitorRefresh = next;

      return next;
    }
    final fetch = _startVisitorFetch();
    if (refresh) _visitorRefresh = fetch;

    return fetch;
  }

  /// Starts one tracked homepage read. Cleanup is part of the returned
  /// future, so a refresh chained behind it cannot observe a stale handle.
  Future<String?> _startVisitorFetch() {
    late final Future<String?> tracked;
    tracked = _fetchVisitor().whenComplete(() {
      if (identical(_visitorFetch, tracked)) _visitorFetch = null;
      if (identical(_visitorRefresh, tracked)) _visitorRefresh = null;
    });
    _visitorFetch = tracked;

    return tracked;
  }

  Future<String?> _fetchVisitor() async {
    try {
      final res = await _dio
          .getUri<String>(
            Uri.parse(_ytOrigin),
            options: Options(headers: {'User-Agent': _visionosUserAgent}),
          )
          .timeout(const Duration(seconds: 30));
      final m = RegExp('"VISITOR_DATA":"([^"]+)"').firstMatch(res.data ?? '');
      final visitor = m?.group(1);
      if (visitor == null || visitor.isEmpty) return _visitor;
      _visitor = visitor;
      _visitorAt = DateTime.now();

      return visitor;
    } on Object catch (_) {
      return _visitor;
    }
  }

  Future<dynamic> _playerRequest(
    String videoId,
    _PlayerClient client,
    String? visitor, {
    int? signatureTimestamp,
    String? poToken,
    String? userAgent,
  }) async {
    final clientContext = <String, dynamic>{
      'clientName': client.name,
      'clientVersion': client.version,
      'hl': 'en',
      'gl': 'US',
    };
    if (visitor != null && visitor.isNotEmpty) {
      clientContext['visitorData'] = visitor;
    }
    if (client.includeUserAgentInContext) {
      clientContext['userAgent'] = client.userAgent;
    }
    if (client.osName != null) clientContext['osName'] = client.osName;
    if (client.osVersion != null) clientContext['osVersion'] = client.osVersion;
    if (client.deviceMake != null) {
      clientContext['deviceMake'] = client.deviceMake;
    }
    if (client.deviceModel != null) {
      clientContext['deviceModel'] = client.deviceModel;
    }
    if (client.androidSdkVersion != null) {
      clientContext['androidSdkVersion'] = client.androidSdkVersion;
    }
    final body = <String, dynamic>{
      'context': {
        'client': clientContext,
        'user': client.authenticated && !_auth.isAnonymous
            ? const {'isSignedIn': true}
            : const <String, dynamic>{},
      },
      'videoId': videoId,
      'contentCheckOk': true,
      'racyCheckOk': true,
      if (client.useSignatureTimestamp && signatureTimestamp != null)
        'playbackContext': {
          'contentPlaybackContext': {'signatureTimestamp': signatureTimestamp},
        },
      if (poToken != null && poToken.isNotEmpty)
        'serviceIntegrityDimensions': {'poToken': poToken},
      if (!client.useMusicEndpoint) 'videoCheckOk': true,
    };

    final origin = client.useMusicEndpoint
        ? 'https://music.youtube.com'
        : _ytOrigin;
    final endpoint = client.useMusicEndpoint ? _musicPlayer : _ytPlayer;
    final headers = <String, String>{
      'User-Agent': userAgent ?? client.userAgent,
      'X-YouTube-Client-Name': client.id,
      'X-YouTube-Client-Version': client.version,
      'X-Goog-Api-Format-Version': '1',
      'Origin': origin,
      'X-Origin': origin,
      'Referer': '$origin/',
      'Accept-Language': 'en-US,en;q=0.9',
      'Content-Type': 'application/json',
    };
    if (visitor != null && visitor.isNotEmpty) {
      headers['X-Goog-Visitor-Id'] = visitor;
    }
    if (client.authenticated) {
      final cookie = _auth.cookie;
      if (cookie != null && cookie.isNotEmpty) {
        headers['Cookie'] = cookie;
      }
      headers['X-Goog-AuthUser'] = '0';
      final sapisidHash = _auth.sapisidHash;
      if (sapisidHash != null && sapisidHash.isNotEmpty) {
        headers['Authorization'] = 'SAPISIDHASH $sapisidHash';
      }
    }

    final res = await _dio
        .postUri<String>(
          Uri.parse(endpoint),
          data: jsonEncode(body),
          options: Options(headers: headers),
        )
        .timeout(const Duration(seconds: 30));
    final data = res.data ?? '';
    _log.d(
      'Player HTTP $videoId via ${client.name}/${client.version}: '
      'status=${res.statusCode} bytes=${data.length}',
    );

    return decodeJsonResponse(data);
  }

  Future<_PlayerBootstrap> _watchBootstrap(
    String videoId, {
    required bool authenticated,
  }) async {
    final headers = <String, String>{
      'User-Agent': _webRemix.userAgent,
      'Accept-Language': 'en-US,en;q=0.9',
    };
    final cookie = _auth.cookie;
    if (authenticated && cookie != null && cookie.isNotEmpty) {
      headers['Cookie'] = cookie;
    }
    final cached = _bootstrapPlayerId;
    final bootstrappedAt = _bootstrapAt;
    if (cached != null &&
        bootstrappedAt != null &&
        DateTime.now().difference(bootstrappedAt) < _bootstrapTtl) {
      return _PlayerBootstrap(
        signatureTimestamp: _bootstrapSts,
        playerId: cached,
      );
    }
    try {
      final res = await _dio
          .getUri<String>(
            Uri.parse(
              '$_ytOrigin/watch'
              '?v=$videoId&bpctr=9999999999&has_verified=1',
            ),
            options: Options(headers: headers),
          )
          .timeout(const Duration(seconds: 30));
      final data = res.data ?? '';
      _log.d(
        'Watch bootstrap for $videoId: HTTP ${res.statusCode}, '
        '${data.length} bytes, authenticated=$authenticated',
      );
      int? timestamp = int.tryParse(
        RegExp(r'"signatureTimestamp"\s*:\s*(\d+)')
                .firstMatch(data)
                ?.group(1) ??
            '',
      );
      timestamp ??= int.tryParse(
        RegExp(r'\bsts\s*[:=]\s*(\d+)').firstMatch(data)?.group(1) ?? '',
      );
      // The page names the player script the whole site runs: one
      // version, whose challenges the solver can answer for every track.
      final jsPath = RegExp(r'/s/player/([^/\s"<>]+)/[^\s"<>]*base[.]js')
          .firstMatch(data);
      final playerId = jsPath?.group(1);
      final path = jsPath?.group(0);
      if (path != null && path.isNotEmpty) {
        // A rotated player invalidates the script kept for the old one:
        // challenges are per version, so a stale script would be wrong.
        if (playerId != null && playerId != _bootstrapPlayerId) {
          _bootstrapJs = null;
        }
        _bootstrapPlayerId = playerId;
        _bootstrapJsPath = path;
        _bootstrapAt = DateTime.now();
      } else if (timestamp == null) {
        _log.w('Watch bootstrap has no signatureTimestamp or player JS');
      }
      if (timestamp == null && path != null && path.isNotEmpty) {
        // The page carried no timestamp, so it lives in the script's own
        // bootstrap; reading it there leaves the script cached for the
        // solve that may follow.
        timestamp = await _signatureTimestampFromScript(
          authenticated: authenticated,
        );
      }
      if (timestamp != null) _bootstrapSts = timestamp;

      return _PlayerBootstrap(
        signatureTimestamp: timestamp ?? _bootstrapSts,
        playerId: playerId,
      );
    } on Object catch (error) {
      _log.w('Watch bootstrap failed for $videoId: $error');

      return _PlayerBootstrap(
        signatureTimestamp: _bootstrapSts,
        playerId: _bootstrapPlayerId,
      );
    }
  }

  /// Reads `signatureTimestamp` out of the player script. Only used when
  /// the watch page did not carry one; the script stays cached for the
  /// solve that may follow.
  Future<int?> _signatureTimestampFromScript({
    required bool authenticated,
  }) async {
    final js = await _playerScript(authenticated: authenticated);
    if (js == null || js.isEmpty) return null;
    final match = RegExp(r'signatureTimestamp\s*[:=]\s*(\d+)').firstMatch(js);

    return int.tryParse(match?.group(1) ?? '');
  }

  /// The raw player script, downloaded on first need and kept for
  /// [_bootstrapTtl] like the rest of the bootstrap. Only the local solve
  /// path asks for it: a version with a published pre-solved script never
  /// pays for the 2.6 MB download.
  Future<String?> _playerScript({required bool authenticated}) async {
    final cached = _bootstrapJs;
    if (cached != null && cached.isNotEmpty) return cached;
    final path = _bootstrapJsPath;
    if (path == null || path.isEmpty) return null;
    final headers = <String, String>{
      'User-Agent': _webRemix.userAgent,
      'Accept-Language': 'en-US,en;q=0.9',
    };
    final cookie = _auth.cookie;
    if (authenticated && cookie != null && cookie.isNotEmpty) {
      headers['Cookie'] = cookie;
    }
    try {
      final res = await _dio
          .getUri<String>(
            Uri.parse('$_ytOrigin$path'),
            options: Options(headers: headers),
          )
          .timeout(const Duration(seconds: 30));
      final js = res.data ?? '';
      _log.d('Player script ${res.statusCode}: ${js.length} bytes');
      if (js.isEmpty) return null;
      _bootstrapJs = js;

      return js;
    } on Object catch (error) {
      _log.w('Player script download failed: $error');

      return null;
    }
  }

  /// The pre-solved script published for [playerId], or null when none is.
  Future<String?> _presolvedFor(
    String? playerId, {
    bool invalidate = false,
  }) async {
    if (playerId == null || playerId.isEmpty) return null;
    try {
      final presolved = _presolved ??=
          presolvedPlayers ?? PresolvedPlayers(dio: _dio);
      if (invalidate) await presolved.invalidate(playerId);

      return await presolved.fetch(playerId);
    } on Object catch (error) {
      _log.d('pre-solved player lookup failed: $error');

      return null;
    }
  }

  /// What the solver should run for [bootstrap]: the published pre-solved
  /// script when there is one, else the raw script. Null when neither is
  /// available, which leaves the formats that need a challenge unplayable.
  Future<_ChallengeSource?> _challenges(
    _PlayerBootstrap bootstrap, {
    required bool authenticated,
  }) async {
    final presolved = await _presolvedFor(bootstrap.playerId);
    if (presolved != null && presolved.isNotEmpty) {
      return _ChallengeSource(
        preprocessed: presolved,
        playerId: bootstrap.playerId,
      );
    }
    final js = await _playerScript(authenticated: authenticated);
    if (js == null || js.isEmpty) return null;

    return _ChallengeSource(playerJs: js, playerId: bootstrap.playerId);
  }

  void _logFormatShape(
    String videoId,
    _PlayerClient client,
    Map<dynamic, dynamic> res,
  ) {
    final streaming = res['streamingData'];
    if (streaming is! Map) {
      final error = res['error'];
      if (error is Map) {
        _log.w(
          'Player error for $videoId via ${client.name}/${client.version}: '
          '${error['code'] ?? '(no code)'} ${error['message'] ?? ''}',
        );
      } else {
        _log.w(
          'Player response for $videoId via ${client.name}/${client.version} '
          'has no streamingData',
        );
      }

      return;
    }

    var direct = 0;
    var cipher = 0;
    var audio = 0;
    for (final key in const ['adaptiveFormats', 'formats']) {
      final formats = streaming[key];
      if (formats is! List) continue;
      for (final format in formats) {
        if (format is! Map) continue;
        final mime = str(format['mimeType']) ?? '';
        if (!mime.startsWith('audio/')) continue;
        audio++;
        if (format['url'] is String && (format['url'] as String).isNotEmpty) {
          direct++;
        }
        if (format['signatureCipher'] is String) cipher++;
      }
    }
    final hls =
        streaming['hlsManifestUrl'] is String &&
        (streaming['hlsManifestUrl'] as String).isNotEmpty;
    final sabr =
        streaming['serverAbrStreamingUrl'] is String &&
        (streaming['serverAbrStreamingUrl'] as String).isNotEmpty;
    _log.d(
      'Stream shape for $videoId via ${client.name}/${client.version}: '
      'audio=$audio direct=$direct cipher=$cipher hls=$hls sabr=$sabr',
    );
  }

  /// Mints the PO tokens the WEB_REMIX route needs, or null when the
  /// BotGuard engine is unavailable. Best-effort: without a token the
  /// deciphered URL still plays its first megabyte.
  Future<PoTokenPair?> _mintPoTokens(String videoId, String? visitor) async {
    if (visitor == null || visitor.isEmpty) return null;
    try {
      final userAgent = await _botGuardUserAgent();
      final minter = _poMinter ??= PoTokenMinter(
        evaluate: _botGuardEval,
        userAgent: userAgent,
      );

      return await minter.mint(
        videoId: videoId,
        visitorData: visitor,
        cookie: _auth.cookie,
      );
    } on Object catch (error) {
      _log.w('PO token unavailable for $videoId: $error');

      return null;
    }
  }

  /// The browser the BotGuard document reports. Its snapshot describes
  /// that browser, so the watch page and the player request must present
  /// the same one. Phones run the solver WebView with [webRemixUserAgent].
  Future<String> _botGuardUserAgent() async {
    if (Platform.isAndroid || Platform.isIOS) {
      return _poUserAgent = webRemixUserAgent;
    }
    final cached = _poUserAgent;
    if (cached != null) return cached;
    final reported = await _botGuardEval('navigator.userAgent');
    final trimmed = reported.replaceAll('"', '').trim();

    return _poUserAgent = trimmed.isEmpty ? webRemixUserAgent : trimmed;
  }

  Future<String> _botGuardEval(String script) {
    if (Platform.isAndroid || Platform.isIOS) {
      final hook = webviewSolveHook;
      if (hook == null) {
        throw const PoTokenException('solver WebView is not ready');
      }

      return hook(script);
    }

    return (_botGuard ??= DesktopBotGuardRuntime()).evaluate(script);
  }

  Future<ResolvedStream?> _resolveClient(
    String videoId,
    _PlayerClient client,
    String? visitor, {
    int? signatureTimestamp,
    Future<_ChallengeSource?> Function()? challenges,
    String? poToken,
    String? streamToken,
    String? userAgent,
    _VisitorBudget? visitorBudget,
  }) async {
    dynamic res;
    for (final refresh in [false, true]) {
      // A track no client can play is a content verdict, not a poisoned
      // visitor: refreshing for every client turned one failed resolve
      // into a handful of homepage downloads. One refresh per resolve.
      if (refresh && visitorBudget != null && !visitorBudget.take()) break;
      final requestVisitor = await _visitorData(refresh);
      var transportFailed = false;
      try {
        res = await _playerRequest(
          videoId,
          client,
          requestVisitor,
          signatureTimestamp: signatureTimestamp,
          poToken: poToken,
          userAgent: userAgent,
        );
      } on Object catch (error) {
        transportFailed = true;
        _noteTransportFailure(error);
        _log.w(
          'Player request failed for $videoId via '
          '${client.name}/${client.version}: $error',
        );
        res = null;
      }
      final status = str(nav(res, const ['playabilityStatus', 'status']));
      if (status != null) {
        final reason =
            str(nav(res, const ['playabilityStatus', 'reason'])) ?? '';
        _log.d(
          'Player response for $videoId via ${client.name}/${client.version}: '
          'status=$status reason=${reason.isEmpty ? '(none)' : reason}',
        );
      }
      if (res is Map) {
        _logFormatShape(videoId, client, res);
      }
      if (status == 'OK') break;
      res = null;
      // A refresh is for a visitor YouTube refused, not for a connection
      // that never answered: a new visitor cannot fix the network, and the
      // one refresh a resolve gets is worth keeping for a client where it
      // might help.
      if (refresh || transportFailed || _gateStatuses.contains(status)) {
        break;
      }
    }
    if (res == null) return null;
    final stream = client.useCipherFallback
        ? await _streamFromWithCiphers(res, challenges)
        : _streamFrom(res);
    if (stream == null) return null;
    _log.i(
      'Resolved stream for $videoId via ${client.name} '
      '${client.version}: ${stream.bitrate} bps',
    );
    // A PO token lifts the edge's megabyte ceiling: the URL answers an
    // open-ended range with the whole track. It is still range-limited as
    // far as the player goes, because the tokenized URL is a deciphered
    // one: handing that to a platform engine is what 403s on the first
    // request, while the same URL answers the proxy's own request.
    final tokenized = streamToken != null && streamToken.isNotEmpty;
    if (tokenized && stream.codec != 'hls') {
      return stream.copyWith(
        url: _appendQuery(stream.url, 'pot', streamToken),
        rangeLimited: client.rangeLimited,
      );
    }
    if (!client.rangeLimited) return stream;

    return stream.copyWith(rangeLimited: true);
  }

  /// Solves the raw player script after a published artifact failed.
  ///
  /// Forgets the bad artifact first, so the next resolve does not fetch it
  /// back from the branch, then runs the local (slower) path. Null when
  /// even that does not answer.
  Future<ResolvedStream?> _solveRawFallback(
    _ChallengeSource source,
    List<_CipherFormat> ciphered,
    Set<String> nChallenges,
    ChallengeSolver solver, {
    String? hlsUrl,
  }) async {
    try {
      await _presolvedFor(source.playerId, invalidate: true);
      final js = await _playerScript(authenticated: true);
      if (js == null || js.isEmpty) return null;
      final solved = await solver.solve(
        playerId: source.playerId,
        playerJs: js,
        sigChallenges: [for (final format in ciphered) format.challenge],
        nChallenges: nChallenges.toList(),
      );

      // Reuse the ordinary post-solve URL assembly.
      return _streamFromSolved(ciphered, solved, hlsUrl: hlsUrl);
    } on Object catch (error) {
      _log.w('Cipher solve fallback failed: $error');

      return null;
    }
  }

  /// Applies the loopback proxy to range-limited URLs (when [proxy] is
  /// set) and returns the stream to hand to the engine.
  ///
  /// While the audio cache is on, every stream goes through the proxy even
  /// when its URL serves ranges directly: the cache only sees what the
  /// proxy relays, and a loopback URL stays valid for the whole track
  /// instead of expiring with the signed one underneath it.
  ///
  /// Playback prefers the response's HLS rendition when one was offered
  /// ([preferHls]): the engine fetches the manifest and its segments
  /// itself, each segment its own request with its own delivery budget —
  /// the megabyte wall, the bounded-chunk proxying and the re-resolve on
  /// refusal all fall away, and a deciphered track needs no solver at
  /// all when its response carries a manifest. The cost is the proxy
  /// capture: a streamed track is no longer stored by being heard (the
  /// queue-ahead downloads still fill the cache). Callers that splice
  /// ranges of one file — the proxy's own re-resolve — pass
  /// `preferHls: false` and get the progressive URL untouched.
  Future<ResolvedStream?> _finish(
    String videoId,
    ResolvedStream? stream,
    bool proxy, {
    bool preferHls = true,
  }) async {
    if (stream == null) return null;
    final hlsUrl = stream.hlsUrl;
    if (preferHls && hlsUrl != null) {
      final hls = await _hlsVariantStream(videoId, stream, hlsUrl);
      if (hls != null) {
        // The rendition replaces the direct URL as the reusable form:
        // replaying it needs no manifest fetch until the TTL lands.
        _rememberStream(videoId, hls);
        _log.d('stream for $videoId: hls ${_shapeOf(hls.url)}');

        return hls;
      }
    }
    final cached = StreamProxy.instance.servesCache;
    final wanted =
        proxy && stream.codec != 'hls' && (stream.rangeLimited || cached);
    if (!wanted) {
      _log.d('stream for $videoId: ${_shapeOf(stream.url)}');

      return stream;
    }
    final proxied = await _proxyStream(stream, videoId);
    if (proxied != null) {
      _log.d('stream for $videoId: ${_shapeOf(proxied.url)}');
    }

    return proxied;
  }

  /// The HLS rendition of [source]: the media playlist its manifest
  /// names for the bitrate the quality setting allows, carrying the
  /// direct format's duration and loudness (the rendition itself names
  /// neither where the pill and the normaliser can read them). Null
  /// when the manifest does not answer or names no variant — the caller
  /// keeps the progressive stream then.
  Future<ResolvedStream?> _hlsVariantStream(
    String videoId,
    ResolvedStream source,
    String manifestUrl,
  ) async {
    final rendition = await _hlsRendition(manifestUrl);
    if (rendition == null) {
      _log.d('HLS manifest for $videoId unavailable');

      return null;
    }

    // The rendition's own number, else what its media playlist states.
    // The direct format's bitrate describes another stream, and borrowing
    // it made every HLS song read the same constant.
    final bitrate = rendition.bitrate > 0
        ? rendition.bitrate
        : await _playlistBitrate(rendition.url);

    return ResolvedStream(
      url: rendition.url,
      bitrate: bitrate,
      codec: 'hls',
      durationSec: source.durationSec,
      loudnessDb: source.loudnessDb,
    );
  }

  /// The media playlist [manifestUrl] names, at the quality ceiling's
  /// rendition: the master itself when it is already a media playlist or
  /// names no variants, with any bitrate its own URI carries. Null when it
  /// does not answer or is not an HLS playlist at all.
  Future<_HlsRendition?> _hlsRendition(String manifestUrl) async {
    final master = await _manifestText(manifestUrl);
    if (master == null) return null;
    final firstLine = master
        .split('\n')
        .map((l) => l.trim())
        .firstWhere((l) => l.isNotEmpty, orElse: () => '');
    if (!firstLine.startsWith('#EXTM3U')) return null;
    final picked = _pickHlsVariant(
      master,
      manifestUrl,
      quality?.call().maxBitrate,
    );

    if (picked != null) return picked;
    final estimated = _estimateBandwidth(manifestUrl);

    return _HlsRendition(
      url: manifestUrl,
      bandwidth: estimated,
      // The media playlist is already in hand: read the bitrate it states
      // here instead of fetching the same URL a second time.
      averageBandwidth: estimated > 0 ? null : _bitrateFromPlaylist(master),
    );
  }

  /// A rendition's bitrate read from its own media playlist, or 0 when it
  /// states none. The master often names no bandwidth for its audio
  /// renditions; their playlists are the next honest source.
  Future<int> _playlistBitrate(String url) async {
    final text = await _manifestText(url);

    return text == null ? 0 : _bitrateFromPlaylist(text) ?? 0;
  }

  /// Fetches a playlist body, bounded by [hlsManifestTimeout] like the
  /// master read. Null when it does not answer.
  Future<String?> _manifestText(String url) async {
    try {
      final res = await _dio
          .get<String>(url, options: Options(responseType: ResponseType.plain))
          .timeout(hlsManifestTimeout);

      return res.data ?? '';
    } on Object catch (error) {
      _log.d('HLS playlist unavailable: $error');

      return null;
    }
  }

  /// The bitrate a media playlist states or implies, in bps: the
  /// `#EXT-X-BITRATE` tags weighted by the durations they cover, else the
  /// bytes the segments name (`#EXT-X-BYTERANGE`, or `clen` in the URI)
  /// over those durations. Null when it names neither.
  static int? _bitrateFromPlaylist(String playlist) {
    const bitrateTag = '#EXT-X-BITRATE:';
    const rangeTag = '#EXT-X-BYTERANGE:';
    const durationTag = '#EXTINF:';
    var statedBpsMs = 0;
    var statedMs = 0;
    var segmentBytes = 0;
    var segmentMs = 0;
    var pendingKbps = 0;
    int? pendingRange;
    var lastMs = 0;
    for (final raw in playlist.split('\n')) {
      final line = raw.trim();
      if (line.startsWith(bitrateTag)) {
        pendingKbps = int.tryParse(line.substring(bitrateTag.length)) ?? 0;
      } else if (line.startsWith(rangeTag)) {
        pendingRange = int.tryParse(
          line.substring(rangeTag.length).split('@').first.trim(),
        );
      } else if (line.startsWith(durationTag)) {
        final seconds = double.tryParse(
          line.substring(durationTag.length).split(',').first,
        );
        lastMs = ((seconds ?? 0) * _msPerSecond).round();
        if (pendingKbps > 0) {
          statedBpsMs += pendingKbps * _bitsPerKilo * lastMs;
          statedMs += lastMs;
        }
      } else if (line.isNotEmpty && !line.startsWith('#')) {
        segmentBytes += pendingRange ?? _uriParam(line, 'clen') ?? 0;
        pendingRange = null;
        segmentMs += lastMs;
      }
    }
    if (statedMs > 0) return statedBpsMs ~/ statedMs;
    if (segmentMs > 0 && segmentBytes > 0) {
      return segmentBytes * _bitsPerByte * _msPerSecond ~/ segmentMs;
    }

    return null;
  }

  /// The variant of [master] to play: an audio rendition (`EXT-X-MEDIA`
  /// `TYPE=AUDIO`) when the master names any — those are the music
  /// renditions, estimated from the `clen`/`dur` their URI carries — else
  /// the highest-bandwidth variant with no video codec. Within the pool
  /// the highest bandwidth the ceiling allows wins, or the lowest when
  /// every rendition sits above it (mirroring [bestStreamFor]). Null when
  /// the master names neither — it is a media playlist already.
  static _HlsRendition? _pickHlsVariant(
    String master,
    String manifestUrl,
    int? ceilingBps,
  ) {
    final lines = master.split('\n');
    final audios = <_HlsRendition>[];
    final variants = <_HlsRendition>[];
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      if (line.startsWith('#EXT-X-MEDIA:')) {
        if (!line.contains('TYPE=AUDIO')) continue;
        final uri = RegExp('URI="([^"]+)"').firstMatch(line)?.group(1);
        if (uri == null) continue;
        audios.add(
          _HlsRendition(
            url: Uri.parse(manifestUrl).resolve(uri).toString(),
            bandwidth: _estimateBandwidth(uri),
            isDefault: line.contains('DEFAULT=YES'),
          ),
        );
        continue;
      }
      if (!line.startsWith('#EXT-X-STREAM-INF')) continue;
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
            RegExp(
                  r'(?:^|[:,])BANDWIDTH=(\d+)',
                ).firstMatch(line)?.group(1) ??
                '',
          ) ??
          0;
      final declaredAverage = int.tryParse(
        RegExp(
              r'(?:^|[:,])AVERAGE-BANDWIDTH=(\d+)',
            ).firstMatch(line)?.group(1) ??
            '',
      );
      final estimated = _estimateBandwidth(uri);
      final codecs =
          RegExp('CODECS="([^"]*)"').firstMatch(line)?.group(1) ?? '';
      final audioOnly =
          !line.contains('RESOLUTION=') && !_hasVideoCodec(codecs);
      variants.add(
        _HlsRendition(
          url: Uri.parse(manifestUrl).resolve(uri).toString(),
          bandwidth: bandwidth,
          averageBandwidth:
              declaredAverage ?? (estimated > 0 ? estimated : null),
          audioOnly: audioOnly,
        ),
      );
    }

    if (audios.isNotEmpty) {
      if (audios.every((a) => a.bandwidth <= 0)) {
        return audios.where((a) => a.isDefault).firstOrNull ?? audios.first;
      }

      return _pickByCeiling(audios, ceilingBps);
    }
    if (variants.isEmpty) return null;
    final pool = variants.any((v) => v.audioOnly)
        ? variants.where((v) => v.audioOnly).toList()
        : variants;

    return _pickByCeiling(pool, ceilingBps);
  }

  /// The highest-bandwidth entry at or under [ceilingBps], or the lowest
  /// when every entry sits above it.
  static _HlsRendition? _pickByCeiling(
    List<_HlsRendition> pool,
    int? ceilingBps,
  ) {
    _HlsRendition? best;
    _HlsRendition? lowest;
    for (final v in pool) {
      if (lowest == null || v.bandwidth < lowest.bandwidth) lowest = v;
      if (ceilingBps != null && v.bandwidth > ceilingBps) continue;
      if (best == null || v.bandwidth > best.bandwidth) best = v;
    }

    return best ?? lowest;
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

  /// What a resolved URL carries, for the log: the host, and whether the
  /// signature, the `n` challenge and the PO token made it onto the URL.
  ///
  /// Their values stay out of the log, but their presence is what separates
  /// a URL the edge refuses (403 on the first request) from one that never
  /// got its answers, and a `loopback` here says the proxy will absorb the
  /// refusal itself.
  static String _shapeOf(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return 'unparseable';
    if (uri.host == '127.0.0.1') return 'loopback';
    final params = uri.queryParameters;
    bool has(String name) => (params[name] ?? '').isNotEmpty;

    return 'host=${uri.host} sig=${has('sig')} n=${has('n')} pot=${has('pot')}';
  }

  /// Routes a range-limited googlevideo URL through the loopback proxy.
  /// Those URLs refuse an open-ended range, so the engines that open one
  /// (mpv, and ExoPlayer on some builds) get a 403; the proxy asks for
  /// bounded chunks instead and re-resolves when the edge's per-URL
  /// budget runs out.
  Future<ResolvedStream?> _proxyStream(
    ResolvedStream? stream,
    String videoId,
  ) async {
    if (stream == null) return null;
    final uri = Uri.tryParse(stream.url);
    if (uri == null || !uri.host.endsWith('.googlevideo.com')) return stream;
    try {
      final playable = await StreamProxy.instance.wrap(
        stream.url,
        videoId: videoId,
      );

      return ResolvedStream(
        url: playable,
        bitrate: stream.bitrate,
        codec: stream.codec,
        durationSec: stream.durationSec,
        cacheable: stream.cacheable,
        loudnessDb: stream.loudnessDb,
      );
    } on Object catch (error) {
      _log.w('stream proxy unavailable: $error');

      return stream;
    }
  }

  /// The audio formats of a player response, split into the ones that carry
  /// a direct URL and the ones that only carry a `signatureCipher`.
  ///
  /// One walk for both consumers: the direct path takes only the URL list,
  /// the cipher path takes both, and a change to format selection (a new
  /// field, a different mime rule) is made once instead of twice.
  ({List<ResolvedStream> direct, List<_CipherFormat> ciphered}) _audioFormats(
    dynamic res,
  ) {
    final length = _lengthOf(res);
    final hlsUrl = str(nav(res, ['streamingData', 'hlsManifestUrl']));
    final direct = <ResolvedStream>[];
    final ciphered = <_CipherFormat>[];
    for (final key in ['adaptiveFormats', 'formats']) {
      final formats = nav(res, ['streamingData', key]);
      if (formats is! List) continue;
      for (final format in formats) {
        if (format is! Map) continue;
        final mime = str(format['mimeType']) ?? '';
        if (!mime.startsWith('audio/')) continue;
        final bitrate = format['bitrate'] is int ? format['bitrate'] as int : 0;
        final url = str(format['url']);
        if (url != null && url.isNotEmpty) {
          direct.add(
            ResolvedStream(
              url: url,
              bitrate: bitrate,
              codec: _codecOf(mime),
              durationSec: length ?? 0,
              loudnessDb: _loudnessOf(res, format),
              hlsUrl: hlsUrl,
            ),
          );
          continue;
        }
        final cipher = str(format['signatureCipher']);
        if (cipher == null || cipher.isEmpty) continue;
        final params = Uri.splitQueryString(cipher);
        final challenge = params['s'];
        final baseUrl = params['url'];
        final sp = params['sp'];
        if (challenge == null ||
            challenge.isEmpty ||
            baseUrl == null ||
            baseUrl.isEmpty) {
          continue;
        }
        ciphered.add(
          _CipherFormat(
            baseUrl: baseUrl,
            sigParam: (sp != null && sp.isNotEmpty) ? sp : 'sig',
            challenge: challenge,
            bitrate: bitrate,
            codec: _codecOf(mime),
            durationSec: length ?? 0,
            loudnessDb: _loudnessOf(res, format),
          ),
        );
      }
    }

    return (direct: direct, ciphered: ciphered);
  }

  /// Picks the highest-bitrate direct audio URL from a player response.
  ResolvedStream? _streamFrom(dynamic res) {
    final length = _lengthOf(res);
    final formats = _audioFormats(res);

    return _bestStream(formats.direct) ?? _hlsStream(res, length);
  }

  /// Same as [_streamFrom], but solves `signatureCipher` formats with the
  /// JS challenge solver. Direct URLs are still preferred when present.
  ///
  /// Age-restricted music is answered by WEB_REMIX with cipher-only
  /// formats: each carries `s` (the signature challenge), `sp` (the
  /// query name for the solved signature, usually `sig`) and the base
  /// `url`. The URL's `n` parameter is the throttling challenge. All
  /// challenges are solved in one solver call; the resulting URLs are
  /// ranked by bitrate. A solver failure fails closed (the formats are
  /// skipped, not handed to the player encrypted).
  ///
  /// [challenges] is only awaited when the response actually asks for a
  /// challenge: it may have to fetch the player script (or the pre-solved
  /// copy of it), and a response that needs neither must not pay for it.
  Future<ResolvedStream?> _streamFromWithCiphers(
    dynamic res,
    Future<_ChallengeSource?> Function()? challenges,
  ) async {
    final length = _lengthOf(res);
    final formats = _audioFormats(res);
    final direct = formats.direct;
    final ciphered = formats.ciphered;

    // Throttling challenges from both the ciphered and the direct URLs:
    // the solver call is already happening, so fixing `n` is free.
    final nChallenges = <String>{};
    for (final stream in direct) {
      final n = Uri.tryParse(stream.url)?.queryParameters['n'];
      if (n != null && n.isNotEmpty) nChallenges.add(n);
    }
    for (final format in ciphered) {
      final n = Uri.tryParse(format.baseUrl)?.queryParameters['n'];
      if (n != null && n.isNotEmpty) nChallenges.add(n);
    }
    if ((ciphered.isEmpty && nChallenges.isEmpty) || challenges == null) {
      return _bestStream(direct) ?? _hlsStream(res, length);
    }

    final source = await challenges();
    if (source == null) {
      _log.w('No player script to solve this response with');

      return _bestStream(direct) ?? _hlsStream(res, length);
    }
    final solver = challengeSolver ?? (_jsSolver ??= JsChallengeSolver());
    Map<String, String> solved;
    try {
      solved = await solver.solve(
        playerId: source.playerId,
        playerJs: source.playerJs,
        preprocessedPlayer: source.preprocessed,
        sigChallenges: [for (final format in ciphered) format.challenge],
        nChallenges: nChallenges.toList(),
      );
    } on Object catch (error) {
      _log.w('Cipher solve failed for a WEB_REMIX response: $error');
      // A published artifact can be wrong (the CI tool checks it against
      // the player it came from, not against live challenges). It used to
      // be served to every resolve until base.js rotated; dropping it and
      // solving the raw script tries again for real.
      if (source.preprocessed != null) {
        final retried = await _solveRawFallback(
          source,
          ciphered,
          nChallenges,
          solver,
          hlsUrl: str(nav(res, const ['streamingData', 'hlsManifestUrl'])),
        );
        if (retried != null) return retried;
      }

      return _bestStream(direct) ?? _hlsStream(res, length);
    }

    for (final format in ciphered) {
      final signed = _solvedStream(
        format,
        solved,
        hlsUrl: str(nav(res, const ['streamingData', 'hlsManifestUrl'])),
      );
      if (signed != null) direct.add(signed);
    }
    for (var i = 0; i < direct.length; i++) {
      final stream = direct[i];
      final fixed = _replaceQueryIfSolved(stream.url, 'n', solved);
      if (fixed != stream.url) {
        direct[i] = stream.copyWith(url: fixed);
      }
    }

    return _bestStream(direct) ?? _hlsStream(res, length);
  }

  /// One ciphered format with its signature applied, or null when the
  /// solver had no answer for it.
  ResolvedStream? _solvedStream(
    _CipherFormat format,
    Map<String, String> solved, {
    String? hlsUrl,
  }) {
    final sig = solved[format.challenge];
    if (sig == null || sig.isEmpty) return null;
    final url = _appendQuery(
      _replaceQueryIfSolved(format.baseUrl, 'n', solved),
      format.sigParam,
      sig,
    );

    return ResolvedStream(
      url: url,
      bitrate: format.bitrate,
      codec: format.codec,
      durationSec: format.durationSec,
      loudnessDb: format.loudnessDb,
      hlsUrl: hlsUrl,
      // Deciphered URLs are single-use-ish: never serve them from the
      // cache, or a replay minutes later gets a 403.
      cacheable: false,
    );
  }

  /// The best stream from a solve that did not go through
  /// [_streamFromWithCiphers] (the raw-script fallback).
  ResolvedStream? _streamFromSolved(
    List<_CipherFormat> ciphered,
    Map<String, String> solved, {
    String? hlsUrl,
  }) {
    final streams = [
      for (final format in ciphered)
        ?_solvedStream(format, solved, hlsUrl: hlsUrl),
    ];

    return streams.isEmpty ? null : _bestStream(streams);
  }

  int? _lengthOf(dynamic res) => int.tryParse(
    str(nav(res, const ['videoDetails', 'lengthSeconds'])) ?? '',
  );

  /// Caches [stream] for [videoId] unless it was minted by deciphering a
  /// signatureCipher (see [ResolvedStream.cacheable]).
  void _rememberStream(String videoId, ResolvedStream stream) {
    // Expired entries are only skipped on read, so without this a long
    // radio session kept one signed URL per track for the whole run.
    final now = DateTime.now();
    _cache.removeWhere((_, entry) => !now.isBefore(entry.expiry));
    if (!stream.cacheable) return;
    _cache[videoId] = _CacheEntry(stream, DateTime.now().add(cacheTtl));
  }

  ResolvedStream? _bestStream(List<ResolvedStream> streams) =>
      bestStreamFor(streams, quality?.call() ?? AudioQuality.auto);

  ResolvedStream? _hlsStream(dynamic res, int? length) {
    final hls = str(nav(res, const ['streamingData', 'hlsManifestUrl']));
    if (hls == null || hls.isEmpty) return null;

    return ResolvedStream(
      url: hls,
      bitrate: 0,
      codec: 'hls',
      durationSec: length ?? 0,
      loudnessDb: _loudnessOf(res, const {}),
      hlsUrl: hls,
    );
  }

  /// Replaces the `n` query parameter when the solver answered it.
  String _replaceQueryIfSolved(
    String url,
    String name,
    Map<String, String> solved,
  ) {
    final uri = Uri.tryParse(url);
    final challenge = uri?.queryParameters[name];
    if (uri == null || challenge == null || challenge.isEmpty) return url;
    final value = solved[challenge];
    if (value == null || value.isEmpty) return url;
    final params = Map<String, String>.of(uri.queryParameters)..[name] = value;

    return uri.replace(queryParameters: params).toString();
  }

  /// Adds [name]=[value] to [url].
  String _appendQuery(String url, String name, String value) {
    final uri = Uri.tryParse(url);
    if (uri == null) return url;
    final params = Map<String, String>.of(uri.queryParameters)..[name] = value;

    return uri.replace(queryParameters: params).toString();
  }
}

/// One audio format whose URL is only available as a signature cipher.
class _CipherFormat {
  const _CipherFormat({
    required this.baseUrl,
    required this.sigParam,
    required this.challenge,
    required this.bitrate,
    required this.codec,
    required this.durationSec,
    this.loudnessDb,
  });

  final String baseUrl;
  final String sigParam;
  final String challenge;
  final int bitrate;
  final String? codec;
  final int durationSec;
  final double? loudnessDb;
}

/// The watch page's player bootstrap: the signature timestamp WEB_REMIX
/// needs, plus the version and path of the player script the site runs.
class _PlayerBootstrap {
  const _PlayerBootstrap({this.signatureTimestamp, this.playerId});

  final int? signatureTimestamp;

  /// The player version the watch page named, which is what the published
  /// pre-solved scripts are keyed by.
  final String? playerId;
}

/// What the challenge solver should run for one player version: the
/// pre-solved script published for it, or the raw script as a fallback.
class _ChallengeSource {
  const _ChallengeSource({this.playerId, this.preprocessed, this.playerJs});

  /// The player version both scripts belong to. The solver keeps its
  /// compiled pre-solved script in the engine under this key, so a repeat
  /// solve for the same version ships only the challenges.
  final String? playerId;

  /// A script produced by the AST pass, answered without redoing it.
  final String? preprocessed;

  /// The raw player script, which needs the AST pass on this device.
  final String? playerJs;
}
