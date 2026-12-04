// Playback queue state.
//
// Immutable snapshots; the controller owns mutation and emits copies.

import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/core/models/stream_quality.dart';

/// Queue repeat behavior.
enum RepeatMode {
  /// Play the queue once and stop at the end.
  off,

  /// Wrap around to the first track after the last one.
  all,

  /// Repeat the current track.
  one,
}

/// Sleep timer mode: pause playback after a duration, at the end of
/// the current track, or at the end of the queue. Off by default.
enum SleepTimerMode {
  /// No timer; the queue plays on.
  off,

  /// Pause once the state's `sleepTimerEndsAtMs` has passed.
  duration,

  /// Pause when the current track ends.
  endOfTrack,

  /// Pause when the last queued track ends.
  endOfQueue,
}

/// Observable playback snapshot emitted by `PlayerController`.
class PlayerState {
  /// Creates a snapshot. Every field has a default — even the current
  /// track — so a fresh state is an idle, empty queue.
  const PlayerState({
    this.current,
    this.playing = false,
    this.stopped = false,
    this.loading = false,
    this.positionMs = 0,
    this.seekEpoch = 0,
    this.trackEpoch = 0,
    this.durationMs = 0,
    this.volume = 80,
    this.queue = const [],
    this.queueSourceName = 'Your queue',
    this.index = -1,
    this.shuffle = false,
    this.repeat = RepeatMode.off,
    this.autoplay = true,
    this.sleepTimerMode = SleepTimerMode.off,
    this.sleepTimerEndsAtMs,
    this.quality,
    this.error,
  });

  /// Currently loaded track, if any.
  final Track? current;

  /// True while audio is coming out of the engine.
  final bool playing;

  /// True after an explicit stop (session cleared).
  final bool stopped;

  /// True while the next stream URL is resolving/starting.
  final bool loading;

  /// Playback position in milliseconds, as last reported by the engine.
  final int positionMs;

  /// Incremented on every seek so sliders can re-anchor.
  final int seekEpoch;

  /// Incremented whenever the loaded track changes. A view uses it to let go
  /// of whatever it was animating for the previous song.
  final int trackEpoch;

  /// Track duration in milliseconds (catalog value until the engine reports).
  final int durationMs;

  /// The volume the user set, on the app's own 0–100 scale, before the
  /// attenuation and loudness correction that reach the engine.
  final int volume;

  /// What the resolver picked for the stream behind [current] — its codec,
  /// bitrate and YouTube's loudness for it. Null until a stream has been
  /// resolved, and cleared when the queue is.
  final StreamQuality? quality;

  /// Tracks queued for playback, in playing order.
  final List<Track> queue;

  /// Where the queue came from — an album, a playlist, "Your queue".
  final String queueSourceName;

  /// Position of [current] in [queue]; -1 when nothing is loaded.
  final int index;

  /// True while the shuffled order is the playing order.
  final bool shuffle;

  /// How the queue repeats when it reaches its end.
  final RepeatMode repeat;

  /// True when a finished queue carries on into the radio of its last
  /// track instead of stopping.
  final bool autoplay;

  /// Last playback error worth showing, if any.
  final String? error;

  /// Active sleep timer mode ([SleepTimerMode.off] when unset).
  final SleepTimerMode sleepTimerMode;

  /// Epoch millis when a duration timer fires; null unless the mode
  /// is [SleepTimerMode.duration]. The UI derives the countdown from
  /// this, so no extra ticking timer is needed — the position ticker
  /// already re-emits state twice a second.
  final int? sleepTimerEndsAtMs;

  /// Returns a copy with the given fields replaced. The function-typed
  /// parameters are what lets a caller set a nullable field back to null.
  PlayerState copyWith({
    Track? Function()? current,
    bool? playing,
    bool? stopped,
    bool? loading,
    int? positionMs,
    int? seekEpoch,
    int? trackEpoch,
    int? durationMs,
    int? volume,
    StreamQuality? Function()? quality,
    List<Track>? queue,
    String? queueSourceName,
    int? index,
    bool? shuffle,
    RepeatMode? repeat,
    bool? autoplay,
    SleepTimerMode? sleepTimerMode,
    int? Function()? sleepTimerEndsAtMs,
    String? Function()? error,
  }) {
    return PlayerState(
      current: current != null ? current() : this.current,
      playing: playing ?? this.playing,
      stopped: stopped ?? this.stopped,
      loading: loading ?? this.loading,
      positionMs: positionMs ?? this.positionMs,
      seekEpoch: seekEpoch ?? this.seekEpoch,
      trackEpoch: trackEpoch ?? this.trackEpoch,
      durationMs: durationMs ?? this.durationMs,
      volume: volume ?? this.volume,
      quality: quality != null ? quality() : this.quality,
      queue: queue ?? this.queue,
      queueSourceName: queueSourceName ?? this.queueSourceName,
      index: index ?? this.index,
      shuffle: shuffle ?? this.shuffle,
      repeat: repeat ?? this.repeat,
      autoplay: autoplay ?? this.autoplay,
      sleepTimerMode: sleepTimerMode ?? this.sleepTimerMode,
      sleepTimerEndsAtMs: sleepTimerEndsAtMs != null
          ? sleepTimerEndsAtMs()
          : this.sleepTimerEndsAtMs,
      error: error != null ? error() : this.error,
    );
  }
}
