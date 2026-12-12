// Discord Rich Presence on Android via the official Discord Social SDK
// (discord_partner_sdk.aar in android/app/libs). No OAuth and no user
// token are involved: the installed Discord app hosts an AIDL RPC service
// (com.discord.socialsdk.rpc.IDiscordRpcService) that speaks the same JSON
// protocol as the desktop IPC socket, so presence is published as the
// application id alone. The Kotlin side (DiscordSdkPlugin.kt) binds the
// service; this file speaks the frames over a method channel.

import 'dart:async';
import 'dart:convert';
import 'dart:io' show pid;

import 'package:flutter/services.dart';

import 'package:nixietube/core/player/player_state.dart';
import 'package:nixietube/sys/discord.dart';
import 'package:nixietube/sys/log.dart';

const _log = TaggedLog('discord-sdk');

const MethodChannel _methodChannel = MethodChannel('nixietube/discord_sdk');
const MethodChannel _eventsChannel = MethodChannel(
  'nixietube/discord_sdk/events',
);

/// One SET_ACTIVITY frame payload (the JSON string the Discord app's RPC
/// service expects — identical to the desktop IPC frame body, minus the
/// 8-byte header which AIDL replaces).
String setActivityFrameJson({
  required int processId,
  required DiscordActivity? activity,
  required String nonce,
}) => jsonEncode({
  'cmd': 'SET_ACTIVITY',
  'nonce': nonce,
  'args': {'pid': processId, 'activity': activity?.toJson()},
});

/// How often a failed connect (Discord app missing or not running) is
/// retried while presence is enabled.
const discordSdkRetryInterval = Duration(seconds: 10);

/// Android implementation of [DiscordPresenceBase] on top of the Discord
/// app's RPC service, reached through the Social SDK AAR's AIDL interfaces.
class DiscordSdkPresence extends DiscordPresenceBase {
  /// Publishes presence as `appId`; `enabled` turns it on from the start and
  /// `supported` false marks the feature as missing on this build.
  DiscordSdkPresence({
    required String appId,
    bool enabled = false,
    DiscordStatusText statusText = DiscordStatusText.app,
    this.pauseHideAfter = discordPauseHideAfter,
    this.retryInterval = discordSdkRetryInterval,
    bool supported = true,
  }) {
    _appId = appId;
    _enabled = enabled && supported;
    _statusText = statusText;
    _supported = supported;
    if (!supported) _status = discordUnsupportedStatus;
  }

  @override
  Duration pauseHideAfter;

  /// How long to wait before another attempt at binding the Discord app's RPC
  /// service after one failed.
  final Duration retryInterval;

  late final String _appId;
  late bool _enabled;
  late DiscordStatusText _statusText;
  late final bool _supported;

  String _status = 'disabled';
  bool _connected = false;
  bool _started = false;
  Timer? _retryTimer;
  int _nonce = 0;

  /// The frame content last sent, without its nonce: every frame carries a
  /// fresh nonce, so comparing whole frames never deduped anything and the
  /// 2 Hz player emissions kept pushing SET_ACTIVITY frames (which Discord
  /// rate-limits, and which wake the app for nothing). Null forces a push.
  String? _lastSent;

  /// Set once the host disposed this service: an in-flight handshake that
  /// completes afterwards must not notify.
  bool _disposed = false;

  DateTime? _pausedAt;

  /// The track [_pausedAt] belongs to: a new track starts its pause clock
  /// over instead of inheriting the last one's.
  String? _pausedVideoId;
  PlayerState? _last;

  /// Handshakes tried in this run, so only the first one is immediate.
  int _connectAttempts = 0;

  @override
  bool get supported => _supported;

  @override
  String get status => _status;

  @override
  bool get enabled => _enabled;

  @override
  String get appId => _appId;

  @override
  DiscordStatusText get statusText => _statusText;

  @override
  Future<void> start() async {
    if (_started) return;
    _started = true;
    _eventsChannel.setMethodCallHandler(_onEvent);
    if (_enabled) await _connect();
  }

  @override
  Future<void> update(PlayerState s) async {
    _last = s;
    if (!_enabled || !_supported) return;
    if (!_connected) {
      // The retry timer is the only reconnector: the player emits twice a
      // second, and each of those ran the whole handshake — four package
      // queries per emission on a phone whose Discord is not running, and
      // a status line that flickered between "connecting" and "not
      // running" with it. The very first emission still tries at once, so
      // a running Discord is picked up without waiting out the interval.
      if (_connectAttempts == 0) {
        await _connect();
      } else {
        _scheduleRetry();
      }

      return;
    }
    final track = s.current;
    if (track == null) {
      _pausedAt = null;
      _pausedVideoId = null;
      await _send(null);

      return;
    }
    // A pause clock belongs to its track: carrying it over hid a new track
    // the moment it started, because the old track's pause was long past.
    if (_pausedVideoId != track.videoId) {
      _pausedVideoId = track.videoId;
      _pausedAt = null;
    }
    final pausedAt = _pausedAt;
    if (s.playing) {
      _pausedAt = null;
    } else if (pausedAt == null) {
      _pausedAt = DateTime.now();
    } else if (DateTime.now().difference(pausedAt) > pauseHideAfter) {
      await _send(null);

      return;
    }
    final activity = presenceActivity(s, _statusText);
    await _send(activity);
  }

  @override
  void setEnabled(bool value) {
    if (!supported) {
      _setStatus(discordUnsupportedStatus);

      return;
    }
    if (_enabled == value) return;
    _enabled = value;
    if (!value) {
      _lastSent = null;
      unawaited(_send(null));
      unawaited(_methodChannel.invokeMethod('disconnect'));
      _connected = false;
      _retryTimer?.cancel();
      _retryTimer = null;
      _setStatus('disabled');
    } else {
      unawaited(_connect());
    }
  }

  @override
  void setAppId(String value) {
    if (_appId == value) return;
    _appId = value;
    _lastSent = null;
    unawaited(_methodChannel.invokeMethod('disconnect'));
    _connected = false;
    if (_enabled) unawaited(_connect());
  }

  @override
  void setStatusText(DiscordStatusText mode) {
    _statusText = mode;
    _lastSent = null; // re-push with the new status line
    notifyListeners();
    final last = _last;
    if (_enabled && _connected && last != null) unawaited(update(last));
  }

  @override
  void setPauseHideMinutes(int minutes) {
    pauseHideAfter = Duration(minutes: minutes);
  }

  @override
  Future<void> shutdown() async {
    _lastSent = null;
    await _send(null);
    await _methodChannel.invokeMethod('disconnect');
    _connected = false;
  }

  @override
  void dispose() {
    _disposed = true;
    _retryTimer?.cancel();
    _eventsChannel.setMethodCallHandler(null);
    unawaited(_methodChannel.invokeMethod('disconnect'));
    super.dispose();
  }

  void _setStatus(String value) {
    // An in-flight handshake can complete after teardown: notifying then
    // asserts in debug.
    if (_disposed) return;
    if (_status != value) {
      _status = value;
      notifyListeners();
    }
  }

  Future<dynamic> _onEvent(MethodCall call) async {
    final event = call.arguments;
    if (event is! List || event.isEmpty) return null;
    switch (event[0]) {
      case 'connected':
        _connected = true;
        _retryTimer?.cancel();
        _retryTimer = null;
        _setStatus('connected');
        // Re-push the current track on the fresh link.
        final last = _last;
        if (last != null) unawaited(update(last));
      case 'closed':
        _connected = false;
        _setStatus('Discord app closed the link');
        _scheduleRetry();
      case 'frame':
        // READY / events from the app are not needed for presence.
        break;
    }

    return null;
  }

  Future<void> _connect() async {
    if (_connected) return;
    _connectAttempts++;
    final installed =
        await _methodChannel.invokeMethod<bool>('isInstalled') ?? false;
    if (!installed) {
      _setStatus('Discord app not installed');
      _scheduleRetry();

      return;
    }
    _setStatus('connecting');
    final ok = await _methodChannel.invokeMethod<bool>('connect', {
      'appId': _appId,
    });
    if (ok == true) {
      _connected = true;
      _setStatus('connected');
      // The frame goes out here rather than through [update]: a bare
      // update would see the link up and push the state, but the retry
      // path has to re-push even when the state itself did not change.
      final last = _last;
      if (last != null) unawaited(update(last));
    } else {
      _connected = false;
      _setStatus('Discord app not running');
      _scheduleRetry();
    }
  }

  void _scheduleRetry() {
    if (!_enabled || _connected || _retryTimer != null) return;
    _retryTimer = Timer(retryInterval, () {
      _retryTimer = null;
      unawaited(_connect());
    });
  }

  Future<void> _send(DiscordActivity? activity) async {
    final content = setActivityFrameJson(
      processId: pid,
      activity: activity,
      nonce: '',
    );
    if (content == _lastSent) return;
    _lastSent = content;
    final frame = setActivityFrameJson(
      processId: pid,
      activity: activity,
      nonce: '$pid-${_nonce++}',
    );
    try {
      await _methodChannel.invokeMethod('sendFrame', {'json': frame});
    } on Object catch (e) {
      _log.w('sendFrame failed: $e');
      // The frame never left: let the next emission try again.
      _lastSent = null;
    }
  }
}
