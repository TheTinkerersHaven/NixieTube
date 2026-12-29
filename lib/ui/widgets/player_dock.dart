// The desktop player bar's controls: the progress line, the expressive
// transport, the like/dislike capsule, and the volume group. They are shared
// across the bar's compact and fullscreen configurations so one dock serves
// both without layout shifts.

import 'dart:async' show unawaited;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:m3e_core/m3e_core.dart';
import 'package:material_ui/material_ui.dart' hide RepeatMode;
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/core/player/player_state.dart';
import 'package:nixietube/sys/haptics.dart';
import 'package:nixietube/sys/platform_features.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/format.dart';
import 'package:nixietube/ui/state/player_providers.dart';
import 'package:nixietube/ui/widgets/seek_slider.dart';
import 'package:nixietube/ui/widgets/volume_slider.dart';

/// Diameter / bounding box of the primary play/pause control.
const double barPlaySize = 46.0;

/// Height of the like/dislike capsule.
const double thumbPillHeight = 40.0;

/// Total height of the desktop player bar in either configuration.
///
/// Both compact and fullscreen layouts share this height — identical paddings,
/// progress slot, and control row — so opening Now Playing re-flows the
/// bar's contents without moving it or the page above it.
const double playerBarHeight = 96.0;

/// Corner radius of the play control while it is playing; paused it is a
/// circle, so the caller halves [barPlaySize] instead.
const double _playingCornerRadius = 14.0;

/// Inset that squares the thumb pill's button inside the pill.
const int _thumbButtonInset = 8;

/// A clock label rebuilt on progress ticks only, reading the live player
/// snapshot instead of rebuilding the surrounding bar.
class _Clock extends ConsumerWidget {
  const _Clock({required this.buildText});

  final Widget Function(PlayerState s) buildText;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final semantic = ref.watch(playerStateProvider);
    final position = ref.watch(playerPositionProvider);

    return buildText(semantic.copyWith(positionMs: position));
  }
}

/// Position, seek bar, and track length on one line:
/// `0:24 ─────────────── 2:59`.
///
/// The right clock displays total track length rather than remaining time so
/// the two ends of the bar read as the song's own bounds.
class PlayerProgress extends StatelessWidget {
  /// Creates the line; [thumbHeight] sizes the seek bar's thumb.
  const PlayerProgress({
    super.key,
    required this.state,
    this.thumbHeight = 14,
    this.enabled = true,
    this.loading = false,
  });

  /// The app state the clocks and the seek bar read.
  final AppState state;

  /// Height of the seek bar's thumb, so the bar matches the row it sits in.
  final double thumbHeight;

  /// False while nothing is loaded: the bar then renders an inert line.
  final bool enabled;

  /// Handed to the slider, which shows the loading squiggle in its own slot
  /// until a position can be drawn.
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
      fontFeatures: const [FontFeature.tabularFigures()],
    );

    return Row(
      children: [
        _Clock(buildText: (s) => Text(formatClock(s.positionMs), style: style)),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: RepaintBoundary(
              child: SeekSlider(
                state: state,
                enabled: enabled,
                thumbHeight: thumbHeight,
                loading: loading,
              ),
            ),
          ),
        ),
        _Clock(buildText: (s) => Text(formatClock(s.durationMs), style: style)),
      ],
    );
  }
}

/// Shuffle, previous, expressive squircle play/pause, next, and repeat.
///
/// The center button morphs between an M3 Expressive rounded square while
/// playing and a circle when paused, matching the mobile player's tactile
/// geometry inside a fixed [barPlaySize] footprint.
class PlayerTransport extends ConsumerWidget {
  /// Creates the transport row for [state].
  const PlayerTransport({
    super.key,
    required this.state,
    this.showSecondaryActions = true,
  });

  /// The app state the buttons drive.
  final AppState state;

  /// Whether to show Shuffle and Repeat alongside core transport controls.
  /// Hidden on narrow desktop windows (< 740px) to preserve title width.
  final bool showSecondaryActions;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final player = ref.watch(playerStateProvider);
    final track = player.current;
    final playing = player.playing;
    final loading = player.loading;
    final shuffle = player.shuffle;
    final repeat = player.repeat;
    final idle = track == null;

    // M3 Expressive shape morph: rounded square while playing, circle when paused.
    final playRadius = playing ? _playingCornerRadius : barPlaySize / 2;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showSecondaryActions) ...[
          IconButton(
            icon: const Icon(Icons.shuffle_rounded, size: 20),
            tooltip: 'Shuffle',
            color: shuffle ? scheme.primary : scheme.onSurfaceVariant,
            onPressed: loading
                ? null
                : () {
                    Haptics.toggle(!shuffle);
                    state.player.toggleShuffle();
                  },
          ),
          const SizedBox(width: 6),
        ],
        IconButton(
          icon: const Icon(Icons.skip_previous_rounded, size: 26),
          tooltip: 'Previous',
          onPressed: idle || loading
              ? null
              : Haptics.tapThen(() => state.player.previous()),
        ),
        const SizedBox(width: 8),
        SizedBox(
          width: barPlaySize,
          height: barPlaySize,
          child: loading
              // M3E loading shapes instead of a circular spinner, inside the
              // button's exact footprint so neighboring controls never shift.
              ? const Center(
                  child: M3ELoadingIndicator(
                    constraints: BoxConstraints.tightFor(
                      width: barPlaySize * 0.8,
                      height: barPlaySize * 0.8,
                    ),
                  ),
                )
              : AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  decoration: BoxDecoration(
                    color: idle
                        ? scheme.onSurface.withValues(alpha: 0.12)
                        : scheme.primary,
                    borderRadius: BorderRadius.circular(playRadius),
                  ),
                  child: IconButton(
                    icon: Icon(
                      playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                      size: 26,
                    ),
                    tooltip: playing ? 'Pause' : 'Play',
                    style: IconButton.styleFrom(
                      foregroundColor: scheme.onPrimary,
                      disabledForegroundColor: scheme.onSurface.withValues(
                        alpha: 0.38,
                      ),
                      fixedSize: const Size(barPlaySize, barPlaySize),
                      padding: EdgeInsets.zero,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(playRadius),
                      ),
                    ),
                    onPressed: idle
                        ? null
                        : Haptics.tapThen(() => state.player.togglePlayPause()),
                  ),
                ),
        ),
        const SizedBox(width: 8),
        IconButton(
          icon: const Icon(Icons.skip_next_rounded, size: 26),
          tooltip: 'Next',
          onPressed: idle || loading
              ? null
              : Haptics.tapThen(() => state.player.next()),
        ),
        if (showSecondaryActions) ...[
          const SizedBox(width: 6),
          IconButton(
            icon: Icon(
              repeat == RepeatMode.one
                  ? Icons.repeat_one_rounded
                  : Icons.repeat_rounded,
              size: 20,
            ),
            tooltip: 'Repeat',
            color: repeat == RepeatMode.off
                ? scheme.onSurfaceVariant
                : scheme.primary,
            onPressed: loading
                ? null
                : Haptics.tapThen(() => state.player.cycleRepeat()),
          ),
        ],
      ],
    );
  }
}

/// Like and dislike as one connected M3 capsule — matching the mobile Now
/// Playing control — using theme-adaptive surface tokens so it works across
/// both dark and light color schemes.
class PlayerThumbPair extends ConsumerStatefulWidget {
  /// Creates the pair; both buttons act on [state]'s current track.
  const PlayerThumbPair({super.key, required this.state});

  /// The app state the ratings are read from and written to.
  final AppState state;

  @override
  ConsumerState<PlayerThumbPair> createState() => _PlayerThumbPairState();
}

class _PlayerThumbPairState extends ConsumerState<PlayerThumbPair> {
  /// Rating request in flight: disables both buttons until settled so rapid
  /// taps can never race each other.
  RatingStatus? _pending;
  String? _pendingVideoId;

  Future<void> _rate(RatingStatus rating) async {
    if (_pending != null) return;
    final videoId = ref.read(playerStateProvider).current?.videoId;
    if (videoId == null) return;
    setState(() {
      _pending = rating;
      _pendingVideoId = videoId;
    });
    await widget.state.rateCurrentFeedback(context, rating);
    if (mounted && _pendingVideoId == videoId) {
      setState(() {
        _pending = null;
        _pendingVideoId = null;
      });
    }
  }

  @override
  void didUpdateWidget(PlayerThumbPair old) {
    super.didUpdateWidget(old);
    final id = ref.read(playerStateProvider).current?.videoId;
    if (_pendingVideoId != null && id != _pendingVideoId) {
      _pending = null;
      _pendingVideoId = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final signedIn = widget.state.account != null;
    final track = ref.watch(playerStateProvider.select((s) => s.current));
    if (!signedIn || track == null) return const SizedBox.shrink();

    final scheme = Theme.of(context).colorScheme;
    const buttonSize = thumbPillHeight - _thumbButtonInset;

    Widget thumb({
      required RatingStatus status,
      required IconData marked,
      required IconData unmarked,
      required String label,
    }) {
      final active = track.rating == status;
      final busy = _pending == status;
      final icon = busy
          ? const SizedBox(width: 18, height: 18, child: M3ELoadingIndicator())
          : Icon(
              active ? marked : unmarked,
              size: 20,
              color: active ? scheme.primary : scheme.onSurface,
            );

      return IconButton(
        icon: icon,
        tooltip: active ? 'Remove ${label.toLowerCase()}' : label,
        visualDensity: VisualDensity.compact,
        style: IconButton.styleFrom(
          fixedSize: const Size(buttonSize, buttonSize),
          minimumSize: const Size(buttonSize, buttonSize),
          padding: EdgeInsets.zero,
          // No circle behind the thumb: the capsule is the only shape here,
          // and the icon's own accent tint already says which one is set.
          // (This also drops the press/hover state layer, which painted a
          // second circle inside the capsule.)
          overlayColor: Colors.transparent,
        ),
        onPressed: _pending != null
            ? null
            : () {
                final next = active ? RatingStatus.indifferent : status;
                Haptics.toggle(next != RatingStatus.indifferent);
                unawaited(_rate(next));
              },
      );
    }

    return Container(
      height: thumbPillHeight,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: scheme.onSurface.withValues(alpha: 0.08),
        borderRadius: const BorderRadius.all(Radius.circular(999)),
        border: Border.all(
          color: scheme.outlineVariant.withValues(alpha: 0.45),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          thumb(
            status: RatingStatus.like,
            marked: Icons.thumb_up_rounded,
            unmarked: Icons.thumb_up_outlined,
            label: 'Like',
          ),
          const SizedBox(width: 2),
          thumb(
            status: RatingStatus.dislike,
            marked: Icons.thumb_down_rounded,
            unmarked: Icons.thumb_down_outlined,
            label: 'Dislike',
          ),
        ],
      ),
    );
  }
}

/// Speaker icon and volume slider, side by side.
///
/// Desktop only: mobile devices use hardware volume keys, and the slider
/// would take width away from the track title.
class PlayerVolumeGroup extends StatelessWidget {
  /// Creates the group; [sliderWidth] is the room the slider gets before
  /// the track title starts losing any.
  const PlayerVolumeGroup({
    super.key,
    required this.state,
    this.sliderWidth = 96,
  });

  /// The app state the slider reads and writes the volume on.
  final AppState state;

  /// Width of the volume slider.
  final double sliderWidth;

  @override
  Widget build(BuildContext context) {
    if (!supportsVolumeSlider(currentPlatform())) {
      return const SizedBox.shrink();
    }
    final scheme = Theme.of(context).colorScheme;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Tooltip(
          message: 'Volume',
          child: Icon(
            Icons.volume_up_rounded,
            size: 18,
            color: scheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(width: 8),
        SizedBox(
          width: sliderWidth,
          child: VolumeSlider(state: state, trackHeight: 12, thumbHeight: 18),
        ),
      ],
    );
  }
}
