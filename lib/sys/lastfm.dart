// Last.fm scrobbling over the ws.audioscrobbler.com API: session auth
// (request token approved in the browser),
// MD5-signed calls, now-playing updates on track start, and scrobbles once
// the standard playback threshold is reached (half the track or 4 minutes,
// tracks over 30 seconds). Credentials live in [SysConfig]; nothing is sent
// when disabled or logged out.

import 'dart:async';
import 'dart:convert' show jsonDecode, utf8;

import 'package:crypto/crypto.dart' show md5;
import 'package:dio/dio.dart';

import 'package:nixietube/core/models/models.dart' show Track;
import 'package:nixietube/sys/http_client.dart' show newResilientClient;
import 'package:nixietube/sys/log.dart' show TaggedLog;
import 'package:nixietube/sys/scrobble_session.dart';
import 'package:nixietube/sys/sys_config.dart' show SysConfig;

/// Last.fm API endpoint for all signed calls.
const lastfmApiUrl = 'https://ws.audioscrobbler.com/2.0/';

const _log = TaggedLog('lastfm');

/// Browser URL where the user approves a request token.
const lastfmAuthUrl = 'https://www.last.fm/api/auth/';

/// Built-in shared Last.fm API credentials, used whenever the settings
/// fields are left empty so connecting needs no last.fm/api application
/// of your own. A custom key/secret in Settings always overrides these.
/// The secret lives in the binary like in every client that ships one —
/// acceptable for a free non-commercial app, and the override is there
/// if this key is ever revoked or rate-limited.
const defaultLastfmApiKey = '38d8a6ea0a40c47f428cbe7b887480f4';

/// The secret that pairs with [defaultLastfmApiKey], bundled for the same
/// reason and overridden by the Settings field.
const defaultLastfmSecret = '0dc85259b68c9164d18b490b04812857';

/// Max characters of an error message kept in status text.
const _errorSnippetLen = 80;

/// User-Agent sent with Last.fm API calls.
const _lastfmUserAgent = 'NixieTube/1.0';

/// The HTTP status range a Last.fm API answer has to fall in; anything
/// outside it is reported as an error instead of being read as a reply.
const _httpOkMin = 200;
const _httpOkMax = 300;

/// Primary artist name: only the first artist goes to the scrobbler. Falls
/// back to the joined credit line (which is empty for an unlinked track).
String lastfmArtistName(Track track) {
  for (final a in track.artists) {
    if (a.name.trim().isNotEmpty) return a.name;
  }

  return track.artistNames();
}

/// Matches a "feat. X" / "ft. X" / "featuring X" / "w/ X" credit clause,
/// optionally wrapped in `()`/`[]`, anywhere in a title. Used for
/// feature-credit stripping.
///
/// The marker has to start a word of its own: without the `\b` the `ft` in
/// the middle of "You left me hanging." read as one, and the clause ate
/// everything after it.
final _featureCreditRe = RegExp(
  r'''\s*[\(\[]?\b(?:feat\.?|ft\.?|featuring|w/)\s+[^)\]]+[\)\]]?''',
  caseSensitive: false,
);

/// Strips featuring credits from [title] so Last.fm receives the clean
/// release title ("Song (feat. Artist)" → "Song").
String cleanScrobbleTitle(String title) =>
    title.replaceAll(_featureCreditRe, '').trim();

/// Playback-noise check for bracketed title tags: an optional run of
/// filler words ("Official Music") in front of a noise keyword.
final _videoNoiseRe = RegExp(
  r'(?:(?:official|music|player)\s+)*(?:video|audio|lyrics?|visualizer|mv|m/v|2k|4k|hd|hq)\b',
  caseSensitive: false,
);

/// Removes trailing bracketed playback-noise tags from a track title so
/// YouTube variants ("Engravings (Official Video)") resolve to the Last.fm
/// release ("Engravings"). Musical versions (Remaster, Live…) stay — the
/// search fallback handles those when the direct lookup misses.
String cleanInfoTitle(String title) {
  var t = title.trim();
  while (true) {
    final m = RegExp(r'[(\[]([^)\]]+)[)\]]$').firstMatch(t);
    if (m == null || !_videoNoiseRe.hasMatch(m.group(1) ?? '')) break;
    t = t.substring(0, m.start).trim();
  }

  return t;
}

/// Last.fm client: web-auth handshake, now-playing updates, and scrobbles.
///
/// API key/secret come from Settings, falling back to the bundled
/// [defaultLastfmApiKey]/[defaultLastfmSecret] when the fields are left
/// empty; the session key persists in [SysConfig] after the browser
/// approval. All network use is opt-in via `SysConfig.lastfmEnabled`.
/// A [ScrobbleSession] (a ChangeNotifier) so the Settings card can watch
/// [status].
class LastFmService extends ScrobbleSession {
  /// Creates the client over the persisted settings, taking `dio` only as the
  /// seam a test uses instead of the shared resilient client, and reads the
  /// stored status straight away so the Settings card has one to show.
  LastFmService({required SysConfig config, Dio? dio}) {
    _config = config;
    _dio = dio ?? newResilientClient();
    refreshStatus();
  }

  late final SysConfig _config;
  late final Dio _dio;

  String _status = 'disabled';

  /// Set once the host disposed this service: an in-flight signed request
  /// that completes afterwards must not notify.
  bool _disposed = false;

  /// Human-readable state: "disabled", "signed in as …", "signed out",
  /// or "error: …".
  String get status => _status;

  /// Currently linked Last.fm username, or empty when logged out.
  String get username => _config.lastfmUsername;

  @override
  bool get readyToSend => ready();

  /// Effective API key: the Settings value, or the bundled shared
  /// credentials when the field is empty.
  String get _apiKey {
    final custom = _config.lastfmApiKey.trim();

    return custom.isEmpty ? defaultLastfmApiKey : custom;
  }

  /// Effective shared secret: same fallback rule as [_apiKey].
  String get _secret {
    final custom = _config.lastfmSecret.trim();

    return custom.isEmpty ? defaultLastfmSecret : custom;
  }

  /// True when scrobbling can run: enabled and holding a session. The
  /// key is always effectively present via the built-in fallback.
  bool ready() =>
      _config.lastfmEnabled && _config.lastfmSessionKey.trim().isNotEmpty;

  /// Requests a fresh auth token for the browser approval step.
  ///
  /// Returns the token, or null when it is missing or rejected.
  Future<String?> requestToken() async {
    try {
      final el = await _signedCall(
        {
          'method': 'auth.getToken',
          'api_key': _apiKey,
        },
        _secret,
      );
      final token = el['token'] as String?;
      if (token == null || token.trim().isEmpty) {
        _setStatus('error: ${_lastfmError(el)}');

        return null;
      }

      return token;
    } on Object catch (e) {
      _setStatus('error: ${_snippet('$e')}');

      return null;
    }
  }

  /// Browser URL where the user approves [token].
  String authorizeUrl(String token) =>
      '$lastfmAuthUrl?api_key=$_apiKey&token=$token';

  /// Exchanges an approved request [token] for a session, persisting it.
  ///
  /// Returns true when a session was stored.
  Future<bool> completeAuth(String token) async {
    if (token.trim().isEmpty) {
      _setStatus('error: approval token is missing — restart the login');

      return false;
    }
    try {
      final el = await _signedCall(
        {
          'method': 'auth.getSession',
          'api_key': _apiKey,
          'token': token,
        },
        _secret,
      );
      final session = el['session'];
      final sessionKey = session is Map
          ? (session['key'] as String?)?.trim() ?? ''
          : '';
      final name = session is Map
          ? (session['name'] as String?)?.trim() ?? ''
          : '';
      if (sessionKey.isEmpty || name.isEmpty) {
        _setStatus('error: ${_lastfmError(el)}');

        return false;
      }
      _config.lastfmSessionKey = sessionKey;
      _config.lastfmUsername = name;
      final before = _status;
      refreshStatus();
      // Even while scrobbling is toggled off (status stays "disabled"),
      // account-card listeners need to know a session was stored.
      if (!_disposed && _status == before) notifyListeners();

      return true;
    } on Object catch (e) {
      _setStatus('error: ${_snippet('$e')}');

      return false;
    }
  }

  /// Clears the stored session, keeping key/secret for the next login.
  void logout() {
    _config.lastfmSessionKey = '';
    _config.lastfmUsername = '';
    final before = _status;
    _setStatus(_config.lastfmEnabled ? 'signed out' : 'disabled');
    if (!_disposed && _status == before) notifyListeners();
  }

  /// Refreshes [status] from the current credentials.
  void refreshStatus() {
    if (!_config.lastfmEnabled) {
      _setStatus('disabled');
    } else if (_config.lastfmSessionKey.trim().isEmpty) {
      _setStatus('signed out');
    } else {
      _setStatus('signed in as ${_config.lastfmUsername}');
    }
  }

  /// Publishes a now-playing update; failures only surface via [status].
  Future<void> updateNowPlaying({
    required String artist,
    required String track,
    String? album,
    int durationSec = 0,
  }) async {
    if (!ready() || _blank(artist) || _blank(track)) return;
    await _signedTrackCall(
      method: 'track.updateNowPlaying',
      artist: artist,
      track: track,
      timestampSec: null,
      album: album,
      durationSec: durationSec,
    );
  }

  /// Scrobbles one play; failures only surface via [status].
  Future<bool> scrobble({
    required String artist,
    required String track,
    required int timestampSec,
    String? album,
    int durationSec = 0,
  }) async {
    if (!ready() || _blank(artist) || _blank(track)) return false;
    final ok = await _signedTrackCall(
      method: 'track.scrobble',
      artist: artist,
      track: track,
      timestampSec: timestampSec,
      album: album,
      durationSec: durationSec,
    );
    if (ok) _setStatus('signed in as ${_config.lastfmUsername}');

    return ok;
  }

  @override
  Future<void> announce(Track track) => _pushNowPlaying(track);

  @override
  Future<bool> submit(
    Track track, {
    required int timestampSec,
    required int durationSec,
  }) => scrobble(
    artist: lastfmArtistName(track),
    track: cleanScrobbleTitle(track.title),
    timestampSec: timestampSec,
    album: track.album?.name,
    durationSec: durationSec,
  );

  @override
  void onScrobbleFailed(Track track, int failures) {
    _log.d(
      'scrobble attempt $failures failed for ${track.videoId}; retrying '
      'after ${scrobbleRetryDelayMs ~/ 1000}s of playback',
    );
  }

  @override
  void dispose() {
    _disposed = true;
    _dio.close();
    super.dispose();
  }

  void _setStatus(String value) {
    // A signed request can complete after teardown: notifying then asserts
    // in debug.
    if (_disposed) return;
    if (_status != value) {
      _status = value;
      notifyListeners();
    }
  }

  /// Runs one signed track call (now-playing or scrobble), reporting a
  /// failure through [status]. Returns whether Last.fm accepted it.
  Future<bool> _signedTrackCall({
    required String method,
    required String artist,
    required String track,
    required int? timestampSec,
    String? album,
    int durationSec = 0,
  }) async {
    try {
      final el = await _signedCall(
        _trackParams(
          method: method,
          artist: artist,
          track: track,
          timestampSec: timestampSec,
          album: album,
          durationSec: durationSec,
        ),
        _secret,
      );
      if (el['error'] != null) {
        _setStatus('error: ${_lastfmError(el)}');

        return false;
      }

      return true;
    } on Object catch (e) {
      _setStatus('error: ${_snippet('$e')}');

      return false;
    }
  }

  /// Reports [track] as the now-playing one; failures only surface via
  /// [status].
  Future<void> _pushNowPlaying(Track track) => updateNowPlaying(
    artist: lastfmArtistName(track),
    track: cleanScrobbleTitle(track.title),
    album: track.album?.name,
    durationSec: track.durationSec,
  );

  /// Track params shared by now-playing and scrobble calls.
  Map<String, String> _trackParams({
    required String method,
    required String artist,
    required String track,
    required int? timestampSec,
    required String? album,
    required int durationSec,
  }) {
    return {
      'method': method,
      'api_key': _apiKey,
      'sk': _config.lastfmSessionKey,
      'artist': artist,
      'track': track,
      if (timestampSec != null) 'timestamp': '$timestampSec',
      'album': album ?? '',
      if (durationSec > 0) 'duration': '$durationSec',
    };
  }

  /// Short human-readable Last.fm API error, or "request rejected".
  String _lastfmError(Map<String, dynamic> el) {
    final message = el['message'] as String?;
    if (message != null && message.trim().isNotEmpty) return message;

    return 'request rejected';
  }

  /// True when [value] is null or only whitespace.
  static bool _blank(String? value) => value == null || value.trim().isEmpty;

  /// Decodes a response body that Dio may hand back either as a JSON
  /// string or as an already-decoded object; null when it is neither a
  /// map nor decodable.
  static Map<String, dynamic>? _decodeBody(Object? data) {
    final decoded = data is String ? jsonDecode(data) : data;

    return decoded is Map ? Map<String, dynamic>.from(decoded) : null;
  }

  /// Truncates an error string to [_errorSnippetLen] chars, with a fallback.
  String _snippet(String raw, [String fallback = 'request failed']) {
    if (raw.isEmpty) return fallback;

    return raw.length > _errorSnippetLen
        ? raw.substring(0, _errorSnippetLen)
        : raw;
  }

  /// POSTs a signed API call and returns the decoded JSON body.
  ///
  /// [params] are the unsigned params including method and api_key; [secret]
  /// is the shared secret used for api_sig.
  Future<Map<String, dynamic>> _signedCall(
    Map<String, String> params,
    String secret,
  ) async {
    final keys = params.keys.toList()..sort();
    final sigBase = StringBuffer();
    for (final k in keys) {
      sigBase.write('$k${params[k]}');
    }
    sigBase.write(secret);
    final sig = md5.convert(utf8.encode(sigBase.toString())).toString();
    final res = await _dio.postUri<String>(
      Uri.parse(lastfmApiUrl),
      data: {...params, 'api_sig': sig, 'format': 'json'},
      options: Options(
        headers: {'User-Agent': _lastfmUserAgent},
        contentType: Headers.formUrlEncodedContentType,
      ),
    );
    final decoded = _decodeBody(res.data);
    // A non-2xx answer is not an answer from Last.fm's API. The shared
    // client accepts every status, so without this a gateway or
    // maintenance page would decode as "no error field" and a scrobble
    // would be marked sent that never was.
    final status = res.statusCode ?? 0;
    if (status < _httpOkMin || status >= _httpOkMax) {
      return {'error': status, 'message': 'HTTP $status'};
    }

    return decoded ?? const {};
  }
}
