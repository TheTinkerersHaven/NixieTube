// ListenBrainz scrobbling over the submit-listens API: a user token from
// listenbrainz.org/settings, now-playing updates on track start, and one
// scrobble per play once the standard threshold is reached (half the track
// or 4 minutes, tracks over 30 seconds). The token lives in the platform
// secret store via [SysConfig].

import 'dart:async';
import 'dart:convert' show jsonEncode;

import 'package:dio/dio.dart';

import 'package:nixietube/core/models/models.dart' show Track;
import 'package:nixietube/sys/http_client.dart' show newResilientClient;
import 'package:nixietube/sys/lastfm.dart'
    show cleanScrobbleTitle, lastfmArtistName;
import 'package:nixietube/sys/scrobble_session.dart';
import 'package:nixietube/sys/sys_config.dart' show SysConfig;
import 'package:nixietube/sys/version.dart' show appVersion;

/// ListenBrainz listens endpoint.
const listenBrainzSubmitUrl = 'https://api.listenbrainz.org/1/submit-listens';

/// The 2xx window: ListenBrainz answers 200 when it accepted the listen.
const _httpOkFirst = 200;
const _httpOkLimit = 300;

/// User-Agent sent with ListenBrainz calls.
const _listenBrainzUserAgent =
    'NixieTube/$appVersion (https://github.com/TheTinkerersHaven/NixieTube)';

/// ListenBrainz client: now-playing updates and scrobbles.
///
/// The user token comes from Settings (stored in the secret store); all
/// network use is opt-in via `SysConfig.listenbrainzEnabled`. A
/// [ScrobbleSession] (a ChangeNotifier) so the Settings card can watch
/// [status].
class ListenBrainzService extends ScrobbleSession {
  /// Creates the client over [config] and reads its status from it at
  /// once; `dio` is the seam a test hands its own client to.
  ListenBrainzService({required this.config, Dio? dio})
    : _dio = dio ?? newResilientClient() {
    refreshStatus();
  }

  /// The settings the token and the opt-in toggle are read from; written
  /// only to clear the token on sign-out.
  final SysConfig config;
  final Dio _dio;

  String _status = 'disabled';

  /// Set once the host disposed this service: an in-flight submission
  /// that completes afterwards must not notify.
  bool _disposed = false;

  /// Short status for the Settings card: `disabled`, `token needed` or
  /// `token set`.
  String get status => _status;

  @override
  bool get readyToSend => ready();

  /// True when the toggle is on and a token is present.
  bool ready() =>
      config.listenbrainzEnabled && config.listenbrainzToken.trim().isNotEmpty;

  @override
  Future<void> announce(Track track) async {
    await _submit('playing_now', [_metadata(track)]);
  }

  @override
  Future<bool> submit(
    Track track, {
    required int timestampSec,
    required int durationSec,
  }) => _submit('single', [_metadata(track, listenedAtSec: timestampSec)]);

  /// Recomputes [status] from the current settings.
  void refreshStatus() {
    // A submission can complete after teardown: notifying then asserts in
    // debug.
    if (_disposed) return;
    final next = !config.listenbrainzEnabled
        ? 'disabled'
        : config.listenbrainzToken.trim().isEmpty
        ? 'token needed'
        : 'token set';
    if (next == _status) return;
    _status = next;
    notifyListeners();
  }

  /// Drops the stored token (Settings → sign out).
  void logout() {
    config.listenbrainzToken = '';
    refreshStatus();
  }

  @override
  void dispose() {
    _disposed = true;
    _dio.close();
    super.dispose();
  }

  /// Submits one listen (now-playing or scrobble) and reports success.
  Future<bool> _submit(
    String listenType,
    List<Map<String, dynamic>> payload,
  ) async {
    if (!ready()) return false;
    try {
      final res = await _dio.postUri<String>(
        Uri.parse(listenBrainzSubmitUrl),
        data: jsonEncode({'listen_type': listenType, 'payload': payload}),
        options: Options(
          headers: {
            'Authorization': 'Token ${config.listenbrainzToken.trim()}',
            'Content-Type': 'application/json',
            'User-Agent': _listenBrainzUserAgent,
          },
        ),
      );

      final status = res.statusCode;

      return status != null && status >= _httpOkFirst && status < _httpOkLimit;
    } on Object catch (_) {
      return false;
    }
  }

  /// One listen payload. [listenedAtSec] is present for scrobbles, not
  /// for now-playing.
  Map<String, dynamic> _metadata(Track track, {int? listenedAtSec}) {
    final album = track.album?.name.trim() ?? '';
    final payload = <String, dynamic>{
      'track_metadata': {
        'artist_name': lastfmArtistName(track),
        'track_name': cleanScrobbleTitle(track.title),
        if (album.isNotEmpty) 'release_name': album,
        'additional_info': {
          'media_player': 'NixieTube',
          'submission_client': 'NixieTube',
          'submission_client_version': appVersion,
          if (track.durationSec > 0) 'duration_ms': track.durationSec * 1000,
          if (track.videoId.isNotEmpty)
            'origin_url': 'https://youtu.be/${track.videoId}',
        },
      },
    };
    if (listenedAtSec != null) payload['listened_at'] = listenedAtSec;

    return payload;
  }
}
