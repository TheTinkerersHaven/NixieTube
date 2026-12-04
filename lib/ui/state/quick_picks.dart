// Quick-picks pool ranking, out of the screen so the state can memoise it.
//
// The ranking is proportional to the whole library (three sets, three sorts),
// and the home page rebuilds for reasons that leave every input identical — a
// playing-id change, a tick, a rating on another page.

import 'package:nixietube/core/models/models.dart';

/// Quick-picks source pool in three tiers: replayed songs first
/// (local or history play count above 1, any source), then recent
/// songs played at most once, then older songs (liked or history
/// tracks out of rotation here). Track objects come activity-first
/// (freshest metadata), then liked, then history. Within each tier,
/// tracks sort by `(_stableHash(videoId) ^ nonce)` — a stable
/// pseudo-random order that varies per launch ([nonce] rotates)
/// without re-dealing when the pool grows: newcomers slot in by
/// hash rank while existing tiles keep their relative order, so
/// background refreshes stop scrambling the grid. Capped at [cap]
/// tracks. Pure for unit tests (also used by the grid tests).
List<ShelfItem> rankPickSongs({
  required List<Track> activity,
  required List<Track> liked,
  required List<Track> history,
  required Map<String, int> counts,
  int cap = 30,
  int nonce = 0,
}) {
  final inActivity = <String>{for (final t in activity) t.videoId};
  final seen = <String>{};
  final replayed = <Track>[];
  final recent = <Track>[];
  final old = <Track>[];
  void consider(Track t) {
    if (t.videoId.isEmpty || !seen.add(t.videoId)) return;
    if ((counts[t.videoId] ?? 0) > 1) {
      replayed.add(t);
    } else if (inActivity.contains(t.videoId)) {
      recent.add(t);
    } else {
      old.add(t);
    }
  }

  for (final t in activity) {
    consider(t);
  }
  for (final t in liked) {
    consider(t);
  }
  for (final t in history) {
    consider(t);
  }
  int hashOrder(Track a, Track b) {
    final c = (_stableHash(a.videoId) ^ nonce).compareTo(
      _stableHash(b.videoId) ^ nonce,
    );

    return c != 0 ? c : a.videoId.compareTo(b.videoId);
  }

  replayed.sort(hashOrder);
  recent.sort(hashOrder);
  old.sort(hashOrder);
  final ordered = [...replayed, ...recent, ...old].take(cap).toList();

  return [for (final t in ordered) ShelfItem.song(t)];
}

/// The FNV-1a prime every byte is folded in with, and the 32-bit mask the
/// fold is kept under.
const _fnvPrime = 0x01000193;
const _fnv32Mask = 0xffffffff;

/// Deterministic string hash (FNV-1a): unlike [String.hashCode],
/// stable across runs and VMs, so tier orders (and their tests)
/// don't depend on the runtime.
int _stableHash(String s) {
  var h = 0x811c9dc5;
  for (var i = 0; i < s.length; i++) {
    h ^= s.codeUnitAt(i);
    h = (h * _fnvPrime) & _fnv32Mask;
  }

  return h;
}
