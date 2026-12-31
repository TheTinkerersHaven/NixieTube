// The desktop player bar: one always-present component at the bottom of the
// window. It has two configurations — compact while browsing, expanded while
// Now Playing is open — sharing the exact same height and midpoint transport
// so opening Now Playing smoothly re-flows its contents without shifting the
// page above it.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/sys/haptics.dart';
import 'package:nixietube/ui/a11y.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/state/app_state_provider.dart';
import 'package:nixietube/ui/state/player_providers.dart';
import 'package:nixietube/ui/state/service_providers.dart';
import 'package:nixietube/ui/theme.dart';
import 'package:nixietube/ui/widgets/artwork_image.dart';
import 'package:nixietube/ui/widgets/palette_backdrop.dart';
import 'package:nixietube/ui/widgets/player_bar_mobile.dart';
import 'package:nixietube/ui/widgets/player_dock.dart';
import 'package:nixietube/ui/widgets/sleep_timer.dart';

/// Bottom player bar; tap the compact surface to expand Now Playing.
///
/// Selects only the fields it renders (track, loading, layout flags) so
/// palette extraction, lyric ticks, and unrelated [AppState] updates skip
/// rebuilding the bar's artwork, metadata, and transport controls.
///
/// Narrow windows delegate to [PlayerBarMobile], which sits above the
/// mobile navigation bar.
class PlayerBar extends ConsumerWidget {
  /// Creates the bar; [tappable] opens Now Playing when the bar is
  /// pressed, and [alwaysCompact] forces the phone's narrow layout.
  const PlayerBar({
    super.key,
    this.tappable = true,
    this.alwaysCompact = false,
  });

  /// Whether tapping the compact bar opens Now Playing (or Search when idle).
  /// False for embedded copies inside fullscreen views.
  final bool tappable;

  /// Keeps the compact identity layout even when [AppState.nowOpen] is true
  /// (used by the fullscreen lyrics overlay).
  final bool alwaysCompact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (isCompactLayout(context)) {
      return PlayerBarMobile(tappable: tappable);
    }

    final player = ref.watch(playerStateProvider);
    final track = player.current;
    final loading = player.loading;
    final open = ref.watch(
      nowPlayingUiStateProvider.select((s) => s.nowOpen),
    );
    final lyricsFull = ref.watch(
      nowPlayingUiStateProvider.select((s) => s.lyricsFull),
    );
    final canvasActive = ref.watch(desktopCanvasActiveProvider);
    final expanded = open && !alwaysCompact;
    // When a desktop Canvas fills the left stage, move the track identity
    // (cover + title + artists) down into the dock so the video stays clear.
    final showIdentity = !expanded || canvasActive;
    final state = ref.read(appStateProvider.notifier);
    final scheme = Theme.of(context).colorScheme;

    void handleExpandOrCollapse() {
      if (lyricsFull) {
        state.collapseLyrics();

        return;
      }
      if (state.nowOpen) {
        state.closeNow();
      } else if (track != null) {
        state.openNow();
      } else {
        state.go(Screen.search);
      }
    }

    final subtitle = track == null
        ? ''
        : [
            track.artistNames(),
            track.album?.name ?? '',
          ].where((s) => s.trim().isNotEmpty).join(' · ');

    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;
    const topRadius = 22.0;

    // While the player is open the dock wears the cover's accent, like the
    // page above it; browsing it keeps the theme's own accent. The switch is
    // a lerp of the whole scheme, so the play button, the thumbs and the
    // chevron cross-fade in step with the page sliding up.
    Widget accented(Widget dock) => _BarAccent(active: open, child: dock);

    // Attached to the bottom edge and both sides with rounded top corners so
    // the dock reads as an elevated Material 3 Expressive surface.
    return accented(
      ClipRRect(
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(topRadius),
        ),
        child: Material(
          color: scheme.surfaceContainer,
          child: InkWell(
            // The whole bar is the affordance: anywhere that is not a control
            // opens the player (or closes it while browsing is over). Ink stays
            // transparent — the surface is a dock, not a button.
            onTap: tappable && !expanded
                ? Haptics.tapThen(handleExpandOrCollapse)
                : null,
            splashColor: Colors.transparent,
            highlightColor: Colors.transparent,
            hoverColor: Colors.transparent,
            child: CustomPaint(
              foregroundPainter: _TopRoundedBorderPainter(
                radius: topRadius,
                color: scheme.outlineVariant.withValues(alpha: 0.45),
              ),
              child: SizedBox(
                width: double.infinity,
                // Locks total bar height to [playerBarHeight] (+ system bottom inset)
                // so [NowPlayingDesktop] bottom clearance matches to the pixel:
                // 10px top + 24px progress + 6px gap + 46px controls + 10px bottom = 96.0.
                height: playerBarHeight + bottomInset,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(16, 10, 16, 10 + bottomInset),
                  child: Column(
                    children: [
                      // Song bounds sit at the two ends of the bar:
                      // elapsed position on the left, total track duration on the right.
                      SizedBox(
                        height: 24,
                        // Always the progress line, even while the next
                        // stream opens: the slider owns the travel back to
                        // the start, and unmounting it here is what made a
                        // skip teleport while a track ending animated. It
                        // draws the loading squiggle itself until there is a
                        // position to show.
                        child: PlayerProgress(
                          state: state,
                          enabled: track != null,
                          thumbHeight: 14,
                          loading: loading,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Expanded(
                        child: LayoutBuilder(
                          builder: (context, c) {
                            // Progressively reclaim horizontal space on narrower
                            // desktop windows so the track title never collapses.
                            final volumeWidth = c.maxWidth >= 820
                                ? (c.maxWidth >= 1000 ? 104.0 : 74.0)
                                : 0.0;
                            final compactTransport = c.maxWidth < 740;

                            return Row(
                              children: [
                                Expanded(
                                  child: AnimatedSwitcher(
                                    duration: const Duration(milliseconds: 180),
                                    switchInCurve: Curves.easeOutCubic,
                                    switchOutCurve: Curves.easeInCubic,
                                    layoutBuilder:
                                        (currentChild, previousChildren) {
                                          return Stack(
                                            alignment: Alignment.centerLeft,
                                            children: [
                                              ...previousChildren,
                                              ?currentChild,
                                            ],
                                          );
                                        },
                                    child: showIdentity
                                        ? _CompactIdentity(
                                            key: const ValueKey(
                                              'dock-left-compact',
                                            ),
                                            track: track,
                                            subtitle: subtitle,
                                            onTap: !tappable || expanded
                                                ? null
                                                : Haptics.tapThen(
                                                    handleExpandOrCollapse,
                                                  ),
                                          )
                                        : _FullscreenCluster(
                                            key: const ValueKey(
                                              'dock-left-expanded',
                                            ),
                                            state: state,
                                            track: track,
                                          ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                // Centre: shuffle, transport, and repeat locked to
                                // the horizontal midpoint in both bar configurations.
                                PlayerTransport(
                                  state: state,
                                  showSecondaryActions: !compactTransport,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.end,
                                    children: [
                                      PlayerThumbPair(state: state),
                                      if (volumeWidth > 0) ...[
                                        const SizedBox(width: 12),
                                        PlayerVolumeGroup(
                                          state: state,
                                          sliderWidth: volumeWidth,
                                        ),
                                      ],
                                      if (!expanded) ...[
                                        const SizedBox(width: 10),
                                        IconButton.filledTonal(
                                          icon: Icon(
                                            lyricsFull
                                                ? Icons
                                                      .keyboard_arrow_down_rounded
                                                : Icons
                                                      .keyboard_arrow_up_rounded,
                                          ),
                                          tooltip: lyricsFull
                                              ? 'Exit fullscreen lyrics'
                                              : (track != null
                                                    ? 'Open player'
                                                    : 'Search music'),
                                          style: IconButton.styleFrom(
                                            fixedSize: const Size(38, 38),
                                            minimumSize: const Size(38, 38),
                                          ),
                                          onPressed: Haptics.tapThen(
                                            handleExpandOrCollapse,
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Half of the 1px hairline: the centre of the stroke, which is where the
/// border has to be drawn to land on the pixel instead of across two.
const double _hairlineCentre = 0.5;

/// Strokes a 1px hairline border along the top-left arc, top edge, and
/// top-right arc without drawing an unwanted seam along the bottom edge.
class _TopRoundedBorderPainter extends CustomPainter {
  const _TopRoundedBorderPainter({required this.radius, required this.color});

  final double radius;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;

    final r = radius.clamp(0.0, size.width / 2);
    final path = Path()
      ..moveTo(_hairlineCentre, r)
      ..arcToPoint(Offset(r, _hairlineCentre), radius: Radius.circular(r))
      ..lineTo(size.width - r, _hairlineCentre)
      ..arcToPoint(
        Offset(size.width - _hairlineCentre, r),
        radius: Radius.circular(r),
      );

    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_TopRoundedBorderPainter oldDelegate) =>
      oldDelegate.radius != radius || oldDelegate.color != color;
}

/// Compact left zone: cover art and track metadata with subtle hover feedback.
class _CompactIdentity extends StatelessWidget {
  const _CompactIdentity({
    super.key,
    required this.track,
    required this.subtitle,
    this.onTap,
  });

  final Track? track;
  final String subtitle;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Align(
      alignment: Alignment.centerLeft,
      child: InkWell(
        onTap: onTap,
        borderRadius: const BorderRadius.all(Radius.circular(cardRadius)),
        child: Padding(
          padding: const EdgeInsets.only(right: 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ArtworkImage(
                track?.displayArtwork,
                size: 46,
                iconSize: 23,
                // Same square art the lists show (already cached), so the bar
                // never re-downloads.
                squareCoverKey: track?.videoId,
              ),
              const SizedBox(width: 14),
              Flexible(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      track?.title ?? 'Search for music to start playing',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodyLarge
                          ?.copyWith(fontWeight: FontWeight.w600),
                    ),
                    if (subtitle.isNotEmpty)
                      Text.rich(
                        TextSpan(
                          children: [
                            if (track?.explicit == true)
                              WidgetSpan(
                                alignment: PlaceholderAlignment.middle,
                                child: Padding(
                                  padding: const EdgeInsets.only(right: 4),
                                  child: Icon(
                                    Icons.explicit,
                                    size: 14,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            TextSpan(text: subtitle),
                          ],
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Expanded left zone: track & session utilities (sleep timer, playlist add)
/// that complement the top header without duplicating its pane strip or the
/// contextual fullscreen lyrics button.
class _FullscreenCluster extends ConsumerWidget {
  const _FullscreenCluster({
    super.key,
    required this.state,
    required this.track,
  });

  final AppState state;
  final Track? track;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final signedIn = ref.watch(
      accountStateProvider.select((s) => s.account != null),
    );
    final libraryAvailable = ref.watch(
      accountStateProvider.select((s) => s.libraryAvailable),
    );
    final currentTrack = track;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SleepTimerButton(),
        if (signedIn && libraryAvailable && currentTrack != null) ...[
          const SizedBox(width: 6),
          IconButton(
            icon: const Icon(Icons.playlist_add_rounded, size: 22),
            tooltip: 'Add to playlist',
            onPressed: () => unawaited(state.openPlaylistDialog(currentTrack)),
          ),
        ],
      ],
    );
  }
}

/// Wears the cover's accent while the player is open, and lerps back to the
/// theme's own accent when it closes.
///
/// The scheme is animated as a whole rather than switched, so every role the
/// dock paints with — the filled play button, the thumbs' tint, the tonal
/// chevron — moves together, in step with the Now Playing slide. [SchemeFade]
/// lands it in a handful of steps instead of one per frame: the dock holds
/// every transport control, and a new scheme per frame rebuilt all of them
/// twenty-five times over the open. High contrast skips it: separation must
/// not depend on artwork luminance, the same rule the page's own
/// [CoverAccent] follows.
class _BarAccent extends ConsumerWidget {
  const _BarAccent({required this.active, required this.child});

  final bool active;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final coverPalette = ref.watch(
      nowPlayingUiStateProvider.select((s) => s.coverPalette),
    );
    final canvasPalette = ref.watch(desktopCanvasPaletteProvider);
    final palette = canvasPalette ?? coverPalette;
    final theme = Theme.of(context);
    final base = theme.colorScheme;
    final accent = active && !highContrastOf(ref) ? coverAccent(palette) : null;
    final target = accent == null ? base : coverAccentScheme(base, accent);

    return SchemeFade(
      scheme: target,
      duration: motionDuration(ref, AppState.nowPlayingTransition),
      child: child,
    );
  }
}
