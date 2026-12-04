// Sleep inhibition while playing (Linux): holds a systemd sleep
// lock for the playing span so suspend/hibernate waits instead of
// cutting playback. The lock lives in a short-lived
// `systemd-inhibit` child (not in-process): if the app crashes, the
// child notices the dead parent and exits, releasing the lock
// instead of blocking sleep forever. Linux-only no-op elsewhere;
// every step is best-effort so a missing systemd-inhibit can never
// break playback.

import 'dart:async';
import 'dart:io' show Platform, Process, pid;

import 'package:nixietube/core/player/player_controller.dart';
import 'package:nixietube/core/player/player_state.dart';

/// Async factory for the lock holder, injectable for tests.
typedef SleepInhibitRunner = Future<SleepInhibitHandle> Function();

/// One held sleep lock.
abstract interface class SleepInhibitHandle {
  /// Lets the lock go, so the host may sleep again; calling it twice is
  /// harmless.
  Future<void> release();
}

/// `systemd-inhibit` child wrapper: killing it releases the lock.
class _SystemdHandle implements SleepInhibitHandle {
  _SystemdHandle(this._proc);

  final Process _proc;

  @override
  Future<void> release() async {
    try {
      _proc.kill();
    } on Object catch (_) {}
    try {
      await _proc.exitCode.timeout(const Duration(seconds: 2));
    } on Object catch (_) {}
  }
}

/// Blocks OS sleep while the player is playing, releasing on
/// pause/stop. Listens to player states like MPRIS; construct, then
/// [start]; [dispose] tears down (also releases any held lock, so
/// quitting never leaves sleep blocked).
class SleepInhibitService {
  /// Watches `controller`, taking locks through `runner` once [start] runs.
  SleepInhibitService({
    required PlayerController controller,
    SleepInhibitRunner? runner,
  }) {
    _controller = controller;
    _runner = runner ?? _systemdRunner;
  }

  late final PlayerController _controller;
  late final SleepInhibitRunner _runner;

  StreamSubscription<PlayerState>? _sub;
  SleepInhibitHandle? _lock;
  // Serialize the state handler: emissions land on a sync broadcast
  // stream, so two `playing` ticks can overlap across the `_runner()`
  // await and both pass the `_lock != null` check, spawning two
  // `systemd-inhibit` children (the first is then never killed and
  // keeps sleep blocked). The chain also re-checks the latest state
  // after each await, so a pause that lands while a lock is being
  // taken releases it right away.
  Future<void> _chain = Future<void>.value();
  bool _started = false;

  PlayerState _lastState = const PlayerState();

  /// Begins following the player, so the current playback state decides
  /// whether a lock is held; a second call does nothing. Off Linux it returns
  /// without subscribing.
  Future<void> start() async {
    if (_started) return;
    _started = true;
    if (!Platform.isLinux) return;
    _sub = _controller.states.listen(_onState);
    await _onState(_controller.state);
  }

  /// Stops following the player and releases any held lock, so quitting never
  /// leaves sleep blocked.
  Future<void> dispose() async {
    await _sub?.cancel();
    _sub = null;
    // Any acquisition already queued must not hand out a lock after
    // we let go: the drained handler now sees a paused player and
    // releases instead.
    _lastState = const PlayerState();
    try {
      await _chain.timeout(const Duration(seconds: 5));
    } on Object catch (_) {}
    await _releaseLock();
  }

  Future<void> _onState(PlayerState s) async {
    _lastState = s;
    final prev = _chain;
    final task = prev.then((_) => _applyState(_lastState));
    _chain = task;
    task.ignore();
    await task;
  }

  Future<void> _applyState(PlayerState s) async {
    if (s.playing) {
      if (_lock != null) return;
      try {
        _lock = await _runner();
        // A pause landed while the lock was being taken: release now.
        if (!_lastState.playing) await _releaseLock();
      } on Object catch (_) {
        _lock = null;
      }
    } else {
      await _releaseLock();
    }
  }

  /// Drops the held lock, if any, and releases it without throwing.
  Future<void> _releaseLock() async {
    final lock = _lock;
    _lock = null;
    if (lock == null) return;
    try {
      await lock.release();
    } on Object catch (_) {}
  }

  /// Spawns `systemd-inhibit` holding a sleep lock for as long as the
  /// child lives. The child watches our pid and exits on its own when
  /// we die, so a crash can't block sleep indefinitely.
  static Future<SleepInhibitHandle> _systemdRunner() async {
    final proc = await Process.start('systemd-inhibit', [
      '--what=sleep',
      '--who=NixieTube',
      '--why=Playback active',
      '--mode=block',
      'sh',
      '-c',
      r'while kill -0 "$1" 2>/dev/null; do sleep 10; done',
      'sh',
      pid.toString(),
    ]);
    // Reap (and observe) the child; release() kills it first.
    unawaited(proc.exitCode.then((_) {}));

    return _SystemdHandle(proc);
  }
}
