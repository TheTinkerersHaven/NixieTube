// Playback state providers for the player surfaces.
//
// `PlayerController` remains the single owner of playback and emits every
// snapshot. These providers expose that stream to widgets without making
// the widgets read AppState. Position and volume move on their own
// notifiers so a progress tick or a volume drag does not rebuild the
// semantic transport/queue state; the semantic snapshot excludes those two
// fields' freshness, and widgets that display them read the focused
// providers.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:nixietube/core/player/player_state.dart';
import 'package:nixietube/ui/state/player_state_compare.dart';
// The controller is built from the app's services in service_providers;
// this file re-exports the name for the players and their tests.
import 'package:nixietube/ui/state/service_providers.dart'
    show playerControllerProvider;

/// The app's player controller, built once from the app's services.
///
/// Tests override it with the same instance passed to `AppState`.
export 'service_providers.dart' show playerControllerProvider;

/// Semantic playback state: track, queue, transport, loading, errors and
/// sleep-timer settings. Position and volume live in their own providers.
final playerStateProvider = NotifierProvider<PlayerStateNotifier, PlayerState>(
  PlayerStateNotifier.new,
);

/// The engine-reported playback position, in milliseconds.
final playerPositionProvider = NotifierProvider<PlayerPositionNotifier, int>(
  PlayerPositionNotifier.new,
);

/// The user's volume on the app's 0–100 scale.
final playerVolumeProvider = NotifierProvider<PlayerVolumeNotifier, int>(
  PlayerVolumeNotifier.new,
);

/// Mirrors the controller's semantic snapshots; position and volume are
/// kept by their own notifiers.
class PlayerStateNotifier extends Notifier<PlayerState> {
  @override
  PlayerState build() {
    final player = ref.watch(playerControllerProvider);
    final subscription = player.states.listen(_onState);
    ref.onDispose(() {
      unawaited(subscription.cancel());
    });

    return player.state;
  }

  void _onState(PlayerState next) {
    final prev = state;
    if (isProgressOnlyUpdate(prev, next) || isVolumeOnlyUpdate(prev, next)) {
      return;
    }
    state = next;
  }
}

/// Mirrors the controller's playback position, in milliseconds.
class PlayerPositionNotifier extends Notifier<int> {
  @override
  int build() {
    final player = ref.watch(playerControllerProvider);
    final subscription = player.states.listen(
      (next) => state = next.positionMs,
    );
    ref.onDispose(() {
      unawaited(subscription.cancel());
    });

    return player.state.positionMs;
  }
}

/// Mirrors the user's current volume, separate from semantic snapshots.
class PlayerVolumeNotifier extends Notifier<int> {
  @override
  int build() {
    final player = ref.watch(playerControllerProvider);
    final subscription = player.states.listen((next) => state = next.volume);
    ref.onDispose(() {
      unawaited(subscription.cancel());
    });

    return player.state.volume;
  }
}
