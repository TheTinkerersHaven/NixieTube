// Discord Rich Presence over the local RPC socket.
//
// Discord renders the status line from the activity's `name`, and fills it
// in with the *application* name when we do not send one — so what the
// user picks in [DiscordStatusText] is sent as `name`, with the song and
// its artist on the lines below it.
//
// The IPC link is best-effort: Discord is often started after us, or
// restarted while we run, so a periodic retry re-attempts the handshake
// and re-pushes the current activity once it lands.

import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:nixietube/core/player/player_state.dart';
import 'package:nixietube/sys/discord_ipc.dart';
import 'package:nixietube/sys/sys_config.dart'
    show defaultDiscordAppId, defaultDiscordPauseHideMinutes;

// The presence contract and its activity payload live with the pure-Dart
// IPC client; re-exported so callers keep one import.
export 'discord_ipc.dart'
    show
        DiscordActivity,
        DiscordActivityType,
        DiscordAssets,
        DiscordButton,
        DiscordRpc,
        DiscordTimestamps;

/// The presence surface the app shell and Settings share. Desktop
/// implements it over the local IPC socket with [DiscordPresence]; phones
/// implement it over the Discord Social SDK's OAuth2 deep-link flow with
/// `DiscordSocialPresence` (discord_social.dart).
abstract class DiscordPresenceBase extends ChangeNotifier {
  /// Whether this host can show Discord presence at all.
  bool get supported;

  /// Human-readable link state for the Settings row.
  String get status;

  /// Whether the user has presence switched on. A host with no Discord
  /// socket keeps this false whatever is requested.
  bool get enabled;

  /// The Discord application id presence is registered under.
  String get appId;

  /// Which text the status line shows, above the song and artist lines.
  DiscordStatusText get statusText;

  /// How long a track may stay paused before its presence is withdrawn.
  Duration get pauseHideAfter;
  set pauseHideAfter(Duration value);

  /// Changes the pause-hide wait, re-evaluating the presence that is up so
  /// the new wait applies at once.
  void setPauseHideMinutes(int minutes);

  /// Switches presence on or off: connecting at once when it goes on, and
  /// dropping the link when it goes off.
  void setEnabled(bool value);

  /// Swaps the application id, dropping the live session so the next
  /// update reconnects under the new one.
  void setAppId(String value);

  /// Changes the status-line mode and re-pushes the presence showing.
  void setStatusText(DiscordStatusText mode);

  /// Starts background work (mobile: restore the token, listen for the
  /// deep link, connect the gateway). No-op on desktop.
  Future<void> start() async {}

  /// Pushes presence for `s`: the current track, its artists and the
  /// elapsed clock, or a withdrawal when nothing is playing.
  Future<void> update(PlayerState s);

  /// Clears the activity and drops the link; the next `update` reconnects.
  Future<void> shutdown() async {}
}

/// What the user picks for Discord's status line (persisted as
/// `discord.statusText`), sent as the activity's `name`.
enum DiscordStatusText {
  /// The status line shows the application's own name.
  app,

  /// The status line shows the song's title.
  song,

  /// The status line shows the song's artists.
  artists,

  /// The status line shows the song's album.
  album,
}

/// Settings-row label for each status-line choice.
String discordStatusTextLabel(DiscordStatusText mode) => switch (mode) {
  DiscordStatusText.app => 'App Name',
  DiscordStatusText.song => 'Song Title',
  DiscordStatusText.artists => 'Song Artist',
  DiscordStatusText.album => 'Song Album',
};

/// Parses a persisted status-text key, defaulting to app mode.
DiscordStatusText discordStatusTextFromKey(String key) => switch (key) {
  'song' => DiscordStatusText.song,
  'artists' => DiscordStatusText.artists,
  'album' => DiscordStatusText.album,
  _ => DiscordStatusText.app,
};

/// Serializes a status-text mode back to its config key.
String discordStatusTextKey(DiscordStatusText mode) => switch (mode) {
  DiscordStatusText.app => 'app',
  DiscordStatusText.song => 'song',
  DiscordStatusText.artists => 'artists',
  DiscordStatusText.album => 'album',
};

/// Square 540px YTM artwork for Discord:
/// any googleusercontent `=w-h` thumbnail is rewritten to
/// `=w540-h540-l90-rj`, forcing YouTube's image server to center-crop
/// non-square (4:3 / 16:9) video thumbnails into a square cover. Anything
/// else yields no large image.
String? discordArtwork(String? url) {
  if (url == null || url.isEmpty) return null;
  if (url.contains('googleusercontent')) {
    final m = RegExp(r'=w(\d+)-h(\d+)').firstMatch(url);
    if (m == null) return null;

    return url.replaceFirst(RegExp(r'=w\d+-h\d+[^?]*'), '=w540-h540-l90-rj');
  }
  if (url.contains('i.ytimg.com')) {
    // Video stills are 16:9; Discord crops the large image to a square
    // thumbnail itself, so the raw still is fine. Force https and a
    // high-res variant when the URL carries a size suffix.
    var u = url;
    if (u.startsWith('//')) u = 'https:$u';
    if (u.startsWith('http://')) u = u.replaceFirst('http://', 'https://');

    return u;
  }

  return null;
}

/// Discord caps these fields at 128 characters (see `discord_ipc.dart`).
String _clipDiscord(String text) =>
    text.length > discordTextLimit ? text.substring(0, discordTextLimit) : text;

/// Builds the presence activity for a player snapshot, or null when
/// nothing should be shown. [mode] picks what the Discord status line
/// says: the activity headline ([DiscordActivity.name]), with the song and
/// its artist on the two lines below it.
DiscordActivity? presenceActivity(
  PlayerState s, [
  DiscordStatusText mode = DiscordStatusText.app,
]) {
  final track = s.current;
  if (track == null) return null;
  final title = _clipDiscord(track.title);
  final artist = _clipDiscord(track.artistNames());
  final album = _clipDiscord(track.album?.name ?? '');
  // The status line is the activity's own `name`. Left unset, Discord
  // substitutes the *application* name, so the choice only reaches the
  // screen when it is sent explicitly.
  final name = switch (mode) {
    DiscordStatusText.app => 'NixieTube',
    DiscordStatusText.song => title,
    DiscordStatusText.artists => artist,
    DiscordStatusText.album => album,
  };
  final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
  final posSec = s.positionMs ~/ 1000;
  final durSec = s.durationMs ~/ 1000;
  final art = discordArtwork(track.bestArtwork);

  return DiscordActivity(
    name: name,
    details: title,
    state: s.playing ? artist : '⏸ $artist'.trim(),
    timestamps: DiscordTimestamps(
      start: nowSec - posSec,
      end: (s.playing && durSec > 0) ? nowSec - posSec + durSec : null,
    ),
    assets: DiscordAssets(largeImage: art, largeText: track.album?.name),
    buttons: [
      DiscordButton(
        label: 'Listen on YouTube Music',
        url: 'https://music.youtube.com/watch?v=${track.videoId}',
      ),
    ],
  );
}

/// Status shown when the host cannot run a Discord client at all (phones):
/// there is no local IPC socket to connect to, so the row says so instead
/// of sitting at a retry loop that can never succeed.
const discordUnsupportedStatus = 'not available on this platform';

/// Status shown while the presence is enabled but Discord is not up: the
/// ordinary state on a desktop where the client is closed, or has been
/// restarted, and the retry timer will hook up on its own.
const discordNotRunningStatus = 'Discord app not running';

/// The status line for a failed handshake or push, in words.
///
/// The cause arrives as an exception, and its own text is a wall of errno,
/// socket paths and `Bad state:` prefixes — Discord not being up yet is
/// the ordinary case, not a fault, and a settings row is no place for a
/// stack trace. So each cause we recognise becomes a sentence in the same
/// vocabulary the phone build uses ([discordNotRunningStatus] is that
/// build's line too), and the raw error never reaches the UI.
String discordFailureStatus(Object error) {
  final text = '$error'.toLowerCase();
  // No client to talk to: the documented socket paths hold no socket, or
  // the one there refused the connection (a client that quit).
  const absent = [
    'not running',
    'ipc socket',
    'connection refused',
    'no such file',
    'socket',
  ];
  if (absent.any(text.contains)) return discordNotRunningStatus;
  if (text.contains('no ready') || text.contains('timeout')) {
    return 'Discord app not answering';
  }
  if (text.contains('client id') || text.contains('application id')) {
    return 'Discord refused the app id';
  }

  return 'Not connected';
}

/// How often the presence re-attempts a handshake that is not up yet,
/// before a link has ever come up in this run.
const discordRetryInterval = Duration(seconds: 10);

/// How often the handshake is re-attempted once a link *has* been up and
/// been lost again.
///
/// Discord refuses a new handshake for roughly half a minute after a
/// session ends (measured against the live client): an immediate retry,
/// or a fixed one tighter than that, only ever lands inside the refusal
/// window, where it is rejected for keeping it open. The presence then
/// reports itself connected to a socket nothing is listening on, and no
/// amount of retrying brings it back — which is exactly how a lost link
/// turns into "the status-line picker does nothing".
const discordReconnectInterval = Duration(seconds: 35);

/// Ceiling the reconnect delay backs off to. Keeps a client that is being
/// restarted in a loop from being probed once per second forever.
const discordRetryMaxInterval = Duration(seconds: 60);

/// How long a playing session runs on the pushed start timestamp before
/// presence is re-sent to correct clock drift.
const discordResyncInterval = Duration(seconds: 30);

/// How far the live position may run ahead of (or behind) the pushed
/// presence's implication of "last seen position + elapsed" before the
/// push is re-sent immediately: misses this band mean a seek.
const discordSeekRealignment = Duration(milliseconds: 1200);

/// How long a track may stay paused before its presence is withdrawn.
const discordPauseHideAfter = Duration(minutes: defaultDiscordPauseHideMinutes);

/// Discord Rich Presence client: IPC lifecycle plus presence pushes.
class DiscordPresence extends DiscordPresenceBase {
  /// Creates the client for the application `appId`: `enabled` arms the
  /// presence, `statusText` picks the status line, and `rpc` replaces the
  /// IPC socket (tests). A `supported` false (a phone) leaves it inert and
  /// keeps the toggle from arming.
  DiscordPresence({
    String appId = '',
    bool enabled = false,
    DiscordStatusText statusText = DiscordStatusText.app,
    DiscordRpc? rpc,
    this.retryInterval = discordRetryInterval,
    this.reconnectInterval = discordReconnectInterval,
    this.maxRetryInterval = discordRetryMaxInterval,
    this.pauseHideAfter = discordPauseHideAfter,
    bool supported = true,
  }) {
    _appId = appId;
    _supported = supported;
    // Presence stays off on a host with no Discord socket: the toggle is
    // inert rather than enabled-and-never-connecting.
    _enabled = enabled && supported;
    _statusText = statusText;
    if (!supported) _status = discordUnsupportedStatus;
    _rpc = rpc ?? DiscordIpcClient();
  }

  /// How often a handshake that is not up yet is re-attempted while the
  /// presence is enabled and no link has been up yet.
  final Duration retryInterval;

  /// The retry interval once a link has been up and lost again; past the
  /// window in which Discord refuses a fresh handshake.
  final Duration reconnectInterval;

  /// Ceiling the retry delay backs off to.
  final Duration maxRetryInterval;

  /// How long a track may stay paused before its presence is withdrawn.
  @override
  Duration pauseHideAfter;

  late String _appId;
  late bool _supported;
  late bool _enabled;
  late DiscordStatusText _statusText;
  late final DiscordRpc _rpc;
  String _status = 'disabled';
  String _dedup = '';

  /// When playback paused on the current track, the moment it paused;
  /// cleared on play or track change. Presence is withdrawn once this
  /// ages past [discordPauseHideAfter].
  DateTime? _pausedAt;
  String? _pausedTrackId;

  /// Position bookkeeping for [update]'s resync cadence: the last pushed
  /// elapsed reading, whether playback was running then, and when it was
  /// pushed. Discord ticks the elapsed clock itself from the pushed
  /// start timestamp, so a re-push is owed only when the player diverged
  /// from that clock (a seek within the same track) or periodically, to
  /// correct small drift — one frame per ~half a minute, not on every
  /// 500 ms tick.
  int _pushedPosMs = 0;
  bool _pushedPlaying = false;
  DateTime _pushedAt = DateTime.now();
  bool _initialized = false;

  /// Whether [DiscordRpc.initialize] has ever completed. A later
  /// initialize answering "already been initialized" is then harmless
  /// (the disable/re-enable case); before one has succeeded it means a
  /// client that never came up, and no amount of retrying can finish it.
  bool _initConfirmed = false;
  Future<void>? _initFuture;
  String? _firstInitError;
  Timer? _retryTimer;
  PlayerState? _last;

  /// Set by [dispose]: a retry already in flight can still land after the
  /// notifier is gone, and notifying a disposed [ChangeNotifier] throws.
  bool _disposed = false;

  /// Handshake attempts in this run, so only the first is immediate.
  int _connectAttempts = 0;

  /// Whether a link has ever come up, which is what makes a later retry
  /// obey [reconnectInterval] instead of [retryInterval].
  bool _linkedOnce = false;

  /// Delay before the next handshake attempt; grows while the link stays
  /// down and is reset the moment one comes up.
  Duration _retryDelay = Duration.zero;

  /// Whether this host can reach a Discord client at all. False on
  /// phones, where Discord exposes no IPC socket; the presence is then
  /// inert and [status] says why.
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

  Duration get _retryFloor => _linkedOnce ? reconnectInterval : retryInterval;

  /// Whether the IPC link is up; false before the client even exists.
  bool get _connected => _initialized && _rpc.isConnected;

  /// Swaps the API application, dropping the live session: the next
  /// update reconnects under the new id.
  @override
  void setAppId(String value) {
    if (_appId == value) return;
    _appId = value;
    _forgetPresence();
    _connectAttempts = 0;
    _retryDelay = Duration.zero;
    if (_enabled) {
      unawaited(shutdown());
    }
  }

  /// Toggles presence, tearing down the IPC connection when off. A host
  /// without a Discord socket cannot enable it: the request is reported
  /// through [status] instead of arming a retry loop that could never
  /// connect.
  @override
  void setEnabled(bool value) {
    if (!supported) {
      if (_enabled) {
        _enabled = false;
        unawaited(shutdown());
      }
      _setStatus(discordUnsupportedStatus);

      return;
    }
    if (_enabled == value) return;
    _enabled = value;
    _forgetPresence();
    if (!value) {
      _cancelRetry();
      unawaited(shutdown());
    } else {
      _setStatus('idle');
      // Turning the presence back on means "connect now": without this the
      // counter that keeps the steady-state reconnects on the timer also
      // held this first attempt back, by up to the reconnect interval.
      _connectAttempts = 0;
      _retryDelay = Duration.zero;
      final last = _last;
      if (last != null) {
        unawaited(update(last));
      } else {
        _armRetry();
      }
    }
    notifyListeners();
  }

  /// Updates how long a paused track stays on Discord before being
  /// withdrawn. Re-evaluates the current presence so a change takes
  /// effect immediately.
  @override
  void setPauseHideMinutes(int minutes) {
    final value = Duration(minutes: minutes);
    if (pauseHideAfter == value) return;
    pauseHideAfter = value;
    notifyListeners();
    final last = _last;
    if (_enabled && last != null) unawaited(update(last));
  }

  /// Switches the status-line mode (persisted by the caller). The dedup
  /// key is forgotten so the very next update re-pushes under the new
  /// mode instead of waiting for the track to change.
  @override
  void setStatusText(DiscordStatusText value) {
    if (_statusText == value) return;
    _statusText = value;
    _forgetPresence();
    final last = _last;
    if (_enabled && last != null) unawaited(update(last));
    notifyListeners();
  }

  /// Pushes presence for [s], clearing when there is no track.
  ///
  /// When the link is down this only remembers the state and lets the
  /// retry timer reconnect: the player emits twice a second, and each of
  /// those used to run the whole handshake — forty unix-socket probes per
  /// seconds' worth of emissions against a Discord that is not running.
  @override
  Future<void> update(PlayerState s) async {
    if (_disposed) return;
    _last = s;
    if (!_enabled) {
      _cancelRetry();
      final idle = _supported ? 'disabled' : discordUnsupportedStatus;
      if (_status != idle) _setStatus(idle);

      return;
    }
    if (!_connected) {
      if (_connectAttempts == 0) {
        // The first attempt is awaited: a caller that just handed over a
        // state sees whether the presence came up, and the handshake does
        // not race the next emission.
        await _retryTick();
      } else {
        _armRetry();
      }

      return;
    }
    await _push(s);
  }

  /// Tears down the IPC connection. State is settled synchronously (so
  /// callers see the new status at once) and only the teardown awaits.
  ///
  /// The cached init future is dropped too: it holds a *completed*
  /// future, and reusing it after a disconnect would leave
  /// [_initialized] false forever, so re-enabling the presence could
  /// never hand it back — the status line would stay dead until restart.
  @override
  Future<void> shutdown() async {
    _forgetPresence();
    final wasInitialized = _initialized;
    _initialized = false;
    _initFuture = null;
    _setStatus(
      !_supported
          ? discordUnsupportedStatus
          : _enabled
          ? 'idle'
          : 'disabled',
    );
    if (wasInitialized) {
      try {
        if (_rpc.isConnected) await _rpc.clearActivity();
      } on Object catch (_) {}
      try {
        await _rpc.disconnect();
      } on Object catch (_) {}
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _cancelRetry();
    unawaited(shutdown());
    super.dispose();
  }

  void _setStatus(String value) {
    if (_disposed) return;
    if (_status != value) {
      _status = value;
      notifyListeners();
    }
  }

  void _forgetPresence() {
    _resetPushBookkeeping();
    _pausedAt = null;
    _pausedTrackId = null;
  }

  /// Clears the push bookkeeping so the next update re-sends the
  /// activity and the resync cadence starts from a clean slate.
  void _resetPushBookkeeping() {
    _dedup = '';
    _pushedPosMs = 0;
    _pushedPlaying = false;
    _pushedAt = DateTime.now();
  }

  Future<void> _ensureInitialized() {
    return _initFuture ??= _doInit();
  }

  Future<void> _doInit() async {
    try {
      await _rpc.initialize(
        _appId.trim().isEmpty ? defaultDiscordAppId : _appId.trim(),
      );
      _initialized = true;
      _initConfirmed = true;
    } catch (e) {
      final msg = '$e';
      // A client that answers "already been initialized" after a
      // successful initialize is simply re-initialized: that is the
      // disable/re-enable case, where the client is set up and only the
      // link was closed. Before any success the same message means a
      // half-built client, so the real cause is kept and reported
      // instead of faking a working one that then sits at "idle" until
      // the app restarts.
      if (_initConfirmed && msg.contains('already been initialized')) {
        _initialized = true;

        return;
      }
      _initFuture = null;
      // Keep the first real cause: a later "already been initialized"
      // must not mask what actually went wrong. It is mapped to a
      // sentence below rather than shown as an exception.
      final cause = _firstInitError ??= msg;
      _setStatus(discordFailureStatus(cause));
      rethrow;
    }
  }

  /// Makes sure the RPC client exists and its IPC link is up. Returns
  /// whether the link is usable; failures have already been folded into
  /// [status] for the settings row.
  Future<bool> _ensureConnected() async {
    if (!_connected) _connectAttempts++;
    try {
      await _ensureInitialized();
    } on Object catch (_) {
      // Init failure already surfaced as an error status; retry later.
      return false;
    }
    if (_connected) {
      _noteLinkUp();

      return true;
    }
    try {
      await _rpc.connect();
    } on Object catch (e) {
      // No Discord client around (or the IPC link is refused); stay idle
      // and retry on the timer. The row still says which state that is —
      // a bare "idle" cannot tell "Discord is not running yet" apart from
      // a client that will never come up — but in words, not as the
      // socket exception's own text.
      _setStatus(discordFailureStatus(e));

      return false;
    }
    if (_connected) _noteLinkUp();

    return _connected;
  }

  /// A handshake landed: from here on a lost link must wait out Discord's
  /// post-session refusal window before we probe again.
  void _noteLinkUp() {
    _linkedOnce = true;
    _retryDelay = _retryFloor;
  }

  /// Pushes the presence for [s]; the link is up.
  Future<void> _push(PlayerState s) async {
    if (!_enabled) {
      _cancelRetry();
      final idle = _supported ? 'disabled' : discordUnsupportedStatus;
      if (_status != idle) _setStatus(idle);

      return;
    }
    _armRetry();
    final track = s.current;
    // Track how long the current track has been paused; presence is
    // withdrawn once it exceeds [discordPauseHideAfter].
    if (s.playing || track == null) {
      _pausedAt = null;
      _pausedTrackId = track?.videoId;
    } else if (_pausedTrackId != track.videoId) {
      _pausedAt = DateTime.now();
      _pausedTrackId = track.videoId;
    } else {
      _pausedAt ??= DateTime.now();
    }
    final pausedAt = _pausedAt;
    final pausedTooLong =
        !s.playing &&
        track != null &&
        pausedAt != null &&
        DateTime.now().difference(pausedAt) >= pauseHideAfter;
    final key = pausedTooLong
        ? '${track.videoId}:hidden'
        : '${track?.videoId}:${s.playing}:${track?.rating.index}';
    if (key == _dedup && !_resyncDue(s)) return;
    if (!await _ensureConnected()) return;
    try {
      if (track == null || pausedTooLong) {
        if (_connected) {
          await _rpc.clearActivity();
        }
        _notePush(s, key);
        _setStatus('idle');

        return;
      }
      final activity = presenceActivity(s, _statusText);
      if (activity == null) return;
      await _rpc.setActivity(activity);
      _notePush(s, key);
      _setStatus('active');
    } on Object catch (e) {
      // The push died with the link: the same words as a failed
      // handshake, since it is the same cause.
      _setStatus(discordFailureStatus(e));
    }
  }

  /// True when the pushed presence no longer matches what the player
  /// reports: the position ran away from the clock the pushed start
  /// timestamp implies (a seek), or a playing session reached its
  /// periodic correction.
  bool _resyncDue(PlayerState s) {
    final sinceMs = DateTime.now().difference(_pushedAt).inMilliseconds;
    final expectedMs = _pushedPlaying ? _pushedPosMs + sinceMs : _pushedPosMs;
    if ((s.positionMs - expectedMs).abs() >
        discordSeekRealignment.inMilliseconds) {
      return true;
    }

    return _pushedPlaying && sinceMs >= discordResyncInterval.inMilliseconds;
  }

  /// Remembers what was just pushed so [_resyncDue] can tell a drift
  /// correction from a content change.
  void _notePush(PlayerState s, String key) {
    _dedup = key;
    _pushedPosMs = s.positionMs;
    _pushedPlaying = s.playing;
    _pushedAt = DateTime.now();
  }

  /// Keeps the handshake ready while the presence is enabled. A tick
  /// that finds the link up does nothing, so a healthy session pays only
  /// a timer wake-up.
  void _armRetry() {
    if (_disposed) return;
    if (_retryDelay == Duration.zero) _retryDelay = _retryFloor;
    if (_retryTimer != null) return;
    _retryTimer = Timer(_retryDelay, () {
      _retryTimer = null;
      if (!_enabled) return;
      unawaited(_retryTick());
    });
  }

  void _cancelRetry() {
    _retryTimer?.cancel();
    _retryTimer = null;
  }

  /// One retry tick: re-attempt the handshake, then decide how long the
  /// next attempt waits. The delay only ever grows while the link is down
  /// and is dropped back to the floor as soon as one comes up, so a lost
  /// link is picked up again quickly without hammering a Discord that is
  /// mid-restart.
  Future<void> _retryTick() async {
    await _retry();
    if (_disposed || !_enabled) return;
    if (_connected) {
      _retryDelay = _retryFloor;
      _armRetry();

      return;
    }
    final doubled = _retryDelay * 2;
    _retryDelay = doubled > maxRetryInterval ? maxRetryInterval : doubled;
    _armRetry();
  }

  /// Re-attempts the handshake, forgetting the last push so the fresh link
  /// re-renders the activity instead of believing it is already up.
  Future<void> _retry() async {
    if (!_enabled) {
      _cancelRetry();

      return;
    }
    if (_connected) return;
    final last = _last;
    if (last == null) return;
    if (!await _ensureConnected()) return;
    // Preserve pause timing across reconnects: a flaky link must not
    // reset the 15-minute hide clock. Only the push bookkeeping is
    // forgotten so the fresh link re-renders the activity.
    _resetPushBookkeeping();
    await _push(last);
  }
}
