// Pure comparisons that decide whether a PlayerState emission changes
// playback content or only position/volume. They live outside AppState so
// Riverpod page/player providers can use them without reading the app state.

import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/core/player/player_state.dart';

/// Multiplier that folds the queue length into [queueSignature].
const _signatureLengthFactor = 31;

/// Offset that keeps an empty queue's signature away from zero.
const _signatureSeed = 7;

/// Multiplier that folds each item's id and rating into the running hash
/// (`h * 33 + c`, the classic string-hash step).
const _signatureItemFactor = 33;

/// Mask that holds the mix to 29 bits, so a signature stays a small
/// positive int wherever it is compared or stored.
const _signatureMask = 0x1fffffff;

/// Content signature for change detection: length plus per-item identity
/// and rating. Ratings arrive through the player stream, so they must
/// participate or like buttons would go stale.
int queueSignature(List<Track> queue) {
  var h = queue.length * _signatureLengthFactor + _signatureSeed;
  for (final t in queue) {
    h = _signatureMask & (h * _signatureItemFactor + t.videoId.hashCode);
    h = _signatureMask & (h * _signatureItemFactor + t.rating.index);
  }

  return h;
}

/// True when [next] differs from [prev] only in playback progress
/// (position ticks). Everything else — track, transport, queue content,
/// settings — requires a full rebuild. `durationMs` participates because
/// its 0→actual latch reveals the duration label; `seekEpoch` because
/// sliders re-anchor on it.
bool isProgressOnlyUpdate(PlayerState prev, PlayerState next) {
  // A new instance of the track or the queue means the player rebuilt them:
  // a track change, or the late enrichment merging fuller credits into a
  // sparse row. That is a content change even when the ids and ratings
  // match, and treating it as progress is what left the player bar and the
  // Now Playing header showing the pre-enrichment row for the whole song.
  if (!identical(prev.current, next.current) ||
      !identical(prev.queue, next.queue)) {
    return false;
  }

  return prev.current?.videoId == next.current?.videoId &&
      prev.current?.rating == next.current?.rating &&
      prev.playing == next.playing &&
      prev.loading == next.loading &&
      prev.stopped == next.stopped &&
      prev.durationMs == next.durationMs &&
      prev.seekEpoch == next.seekEpoch &&
      prev.volume == next.volume &&
      prev.index == next.index &&
      prev.shuffle == next.shuffle &&
      prev.repeat == next.repeat &&
      prev.autoplay == next.autoplay &&
      prev.error == next.error &&
      prev.sleepTimerMode == next.sleepTimerMode &&
      prev.sleepTimerEndsAtMs == next.sleepTimerEndsAtMs;
}

/// True when [next] differs from [prev] only in volume: everything a
/// progress tick covers, plus the volume equality flipped. Volume drags
/// (throttled to ~8/s) must bump the app's volume tick, not rebuild the
/// whole app through its notifyListeners.
bool isVolumeOnlyUpdate(PlayerState prev, PlayerState next) {
  return prev.volume != next.volume &&
      prev.current?.videoId == next.current?.videoId &&
      prev.current?.rating == next.current?.rating &&
      prev.playing == next.playing &&
      prev.loading == next.loading &&
      prev.stopped == next.stopped &&
      prev.durationMs == next.durationMs &&
      prev.seekEpoch == next.seekEpoch &&
      prev.index == next.index &&
      prev.shuffle == next.shuffle &&
      prev.repeat == next.repeat &&
      prev.autoplay == next.autoplay &&
      prev.error == next.error &&
      prev.sleepTimerMode == next.sleepTimerMode &&
      prev.sleepTimerEndsAtMs == next.sleepTimerEndsAtMs &&
      queueSignature(prev.queue) == queueSignature(next.queue);
}
