// Desktop Now Playing: one header row — the source lockup on the left, the
// centred pane strip, the action controls on the right — and the widescreen
// stage above the bottom player dock.
//
// The row is built to a single height. Mixed heights were what made it read
// as separate parts, and a static badge in the middle of the buttons broke
// the run they form, so the stream's quality rides with the source instead.

import 'dart:async';

import 'package:m3e_core/m3e_core.dart';
import 'package:material_ui/material_ui.dart' hide RepeatMode;
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/core/models/stream_quality.dart';
import 'package:nixietube/core/player/player_state.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/screens/now_playing_screen.dart';
import 'package:nixietube/ui/widgets/player_dock.dart';
import 'package:nixietube/ui/widgets/share_action.dart';
import 'package:nixietube/ui/widgets/track_row.dart';
import 'package:provider/provider.dart';

/// The stage's tabs in the order the desktop shows them: the same running
/// order as the phone's sheet (Up next, then Lyrics, then Info), which is
/// also the shared index each one is. Every segment carries its icon, in the
/// segment's own colour, so a strip at rest has no blank slots.
const List<int> _desktopTabOrder = [0, 1, 2];
const List<String> _desktopTabLabels = ['Up next', 'Lyrics', 'Info'];
const List<IconData> _desktopTabIcons = [
  Icons.queue_music_rounded,
  Icons.lyrics_outlined,
  Icons.info_outline_rounded,
];

/// The one height the header's controls share.
///
/// Mixed heights were what made the row read as separate parts: the close
/// chevron, the strip, the lyrics tools and the overflow menu now land on a
/// single sightline instead of stepping down the right end.
const double _headerControlHeight = 48.0;

/// Gap between two of the header's action controls.
const double _headerToolGap = 8.0;

// The pane strip's segments: their padding, icon size and the gap between
// icon and label, all in the header's double-typed geometry.
const double _stripHPadding = 18.0;
const double _stripIconSize = 18.0;
const double _stripIconGap = 8.0;

/// The inner corner radius that keeps the connected group a stadium.
const double _paneInnerRadius = 8.0;

/// The pane strip's segments: tall enough to line up with the 48 dp circles
/// beside it. Each one shows its icon, so no segment changes its content —
/// and the centred strip keeps its width — as the selection moves.
final M3EButtonSize _stripSize = M3EButtonSize.custom(
  height: _headerControlHeight,
  hPadding: _stripHPadding,
  iconSize: _stripIconSize,
  iconGap: _stripIconGap,
);

/// Width of the centred tab strip.
///
/// The strip is centred on the window, so each side gets the room the strip
/// leaves; the header measures against this to decide how much the source
/// lockup may take and whether the provider switch still fits. Measured, not
/// guessed — `test/now_player_chrome_test.dart` pins it.
const double _tabStripWidth = 434.0;

/// Room the tools on the right end take when the provider switch is out
/// (provider pill, fullscreen button, overflow menu and their gaps).
const double _lyricsToolsWidth = 264.0;

/// The pane strip's own chrome: neutral containers, with the pane in view the
/// only thing wearing the accent.
///
/// The selected segment morphs into a full pill on M3E's expressive spatial
/// spring, so switching panes stretches rather than eases.
M3EToggleButtonDecoration _paneStripDecoration(ColorScheme scheme) {
  return M3EToggleButtonDecoration(
    backgroundColor: WidgetStateProperty.resolveWith(
      (states) => states.contains(WidgetState.selected)
          ? scheme.primary
          : nowPlayingGlass(),
    ),
    foregroundColor: WidgetStateProperty.resolveWith(
      (states) => states.contains(WidgetState.selected)
          ? scheme.onPrimary
          : scheme.onSurfaceVariant,
    ),
    side: WidgetStateProperty.resolveWith(
      (states) => states.contains(WidgetState.selected)
          ? BorderSide.none
          : nowPlayingGlassEdge(),
    ),
    // Outer corners full-round, inner seams tight: the connected group's
    // silhouette stays a stadium however the selection moves.
    connectedInnerRadius: _paneInnerRadius,
    motion: const M3EMotion.custom(stiffness: 400, damping: 0.65),
  );
}

/// Desktop layout for Now Playing.
class NowPlayingDesktop extends StatelessWidget {
  /// Takes the track the stage shows and the four facts that decide which of
  /// the header's actions are offered.
  const NowPlayingDesktop({
    super.key,
    required this.track,
    required this.signedIn,
    required this.libraryAvailable,
    required this.hasQueue,
    required this.sleepMode,
    required this.sleepEndsAt,
  });

  /// The track playing, which the header's lockup names and every action of
  /// the overflow menu acts on.
  final Track track;

  /// Whether an account is signed in; with `libraryAvailable` this decides
  /// whether the menu offers Add to playlist.
  final bool signedIn;

  /// Whether the account's playlists were read, the other half of that
  /// decision.
  final bool libraryAvailable;

  /// Whether more tracks follow this one, which is when Clear up next is
  /// offered.
  final bool hasQueue;

  /// The sleep timer that is armed, which the menu entry's icon and wording
  /// follow.
  final SleepTimerMode sleepMode;

  /// When a timed sleep timer runs out, in milliseconds since the Unix epoch;
  /// null in every other mode.
  final int? sleepEndsAt;

  @override
  Widget build(BuildContext context) {
    final state = context.read<AppState>();
    final sourceName = context.select<AppState, String>(
      (s) => s.playerState.queueSourceName,
    );
    final tab = context.select<AppState, int>((s) => s.nowPlayingTabIndex);
    final isLyricsTab = tab == 1;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 28, top: 4, right: 28),
          child: LayoutBuilder(
            builder: (context, constraints) {
              // The strip is centred on the window, so each side gets what the
              // strip leaves of it: that is both the width the source lockup
              // ellipsizes into and the width the tools are allowed to take.
              final sideRoom =
                  constraints.maxWidth / 2 - _tabStripWidth / 2 - 28;
              final sideBudget = sideRoom.clamp(120.0, 420.0);
              // Only while the lyrics are up, and only where they fit beside
              // the centred strip: the switch is the one tool that can wait.
              final showProvider = isLyricsTab && sideRoom >= _lyricsToolsWidth;

              return SizedBox(
                height: _headerControlHeight,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    // Left: dismiss button, then the source lockup.
                    Align(
                      alignment: Alignment.centerLeft,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: sideBudget),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _HeaderIconButton(
                              icon: Icons.keyboard_arrow_down_rounded,
                              tooltip: 'Close',
                              onPressed: state.closeNow,
                            ),
                            const SizedBox(width: 14),
                            Flexible(child: _SourceLockup(source: sourceName)),
                          ],
                        ),
                      ),
                    ),

                    // Center: mathematically centered tab strip regardless of
                    // left or right cluster widths.
                    _DesktopTabStrip(
                      tab: tab,
                      onSelect: (value) => state.nowPlayingTabIndex = value,
                    ),

                    // Right: the lyrics tools while the lyrics are up, then
                    // the overflow. Every control wears the same container, so
                    // the end of the row reads as one set of buttons.
                    Align(
                      alignment: Alignment.centerRight,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          AnimatedSwitcher(
                            duration: const Duration(milliseconds: 180),
                            switchInCurve: Curves.easeOutCubic,
                            switchOutCurve: Curves.easeInCubic,
                            child: isLyricsTab
                                ? Row(
                                    key: const ValueKey('header-lyrics-tools'),
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      // Provider switch: only meaningful
                                      // while the lyrics are up, and only
                                      // while the strip leaves it room.
                                      if (showProvider) ...[
                                        LyricsProviderButton(
                                          state: state,
                                          height: _headerControlHeight,
                                        ),
                                        const SizedBox(width: _headerToolGap),
                                      ],
                                      _HeaderIconButton(
                                        icon: Icons.fullscreen_rounded,
                                        tooltip: 'Fullscreen lyrics',
                                        onPressed: state.expandLyrics,
                                      ),
                                    ],
                                  )
                                : const SizedBox.shrink(
                                    key: ValueKey('header-lyrics-tools-empty'),
                                  ),
                          ),
                          const SizedBox(width: _headerToolGap),
                          _NowMenuButton(
                            track: track,
                            signedIn: signedIn,
                            libraryAvailable: libraryAvailable,
                            hasQueue: hasQueue,
                            sleepMode: sleepMode,
                            sleepEndsAt: sleepEndsAt,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 16),
        Expanded(
          // The window's player bar sits over the bottom of this page, so
          // the stage clears [playerBarHeight] with extra breathing room.
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              40,
              0,
              40,
              playerBarHeight + 12 + MediaQuery.viewPaddingOf(context).bottom,
            ),
            child: NowStage(track: track, tab: tab),
          ),
        ),
      ],
    );
  }
}

/// The Lyrics / Up next / Info strip: a connected M3E group in the header,
/// reading and writing the shared Now Playing tab index.
class _DesktopTabStrip extends StatelessWidget {
  const _DesktopTabStrip({required this.tab, required this.onSelect});

  final int tab;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final index = _desktopTabOrder.indexOf(tab);
    final selected = index < 0 ? 0 : index;

    return M3EToggleButtonGroup(
      key: const ValueKey('now-pane-strip'),
      type: M3EButtonGroupType.connected,
      size: _stripSize,
      semanticLabel: 'Now Playing tabs',
      selectedIndex: selected,
      onSelectedIndexChanged: (i) {
        // Selection-required: tapping the active pane keeps it.
        if (i == null) return;
        onSelect(_desktopTabOrder[i]);
      },
      actions: [
        for (var i = 0; i < _desktopTabLabels.length; i++)
          M3EToggleButtonGroupAction(
            // Every segment shows its icon and takes the segment's own
            // foreground: the pane in view is read from the accent, not from
            // being the only one with a glyph. It also keeps the strip's
            // width fixed, so a centred strip never slides under the tap.
            icon: Icon(_desktopTabIcons[i], size: 18),
            label: Text(_desktopTabLabels[i]),
          ),
      ],
      decoration: _paneStripDecoration(Theme.of(context).colorScheme),
    );
  }
}

/// A header control's container: one tonal circle behind every icon the
/// header offers, at the height the whole row shares.
class _HeaderIconButton extends StatelessWidget {
  const _HeaderIconButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return IconButton(
      icon: Icon(icon),
      tooltip: tooltip,
      onPressed: onPressed,
      style: IconButton.styleFrom(
        // The mobile view's glass over the cover-tinted wash, with the same
        // hairline edge: neutral, so the accent stays on the pane in view.
        backgroundColor: nowPlayingGlass(),
        foregroundColor: scheme.onSurfaceVariant,
        side: nowPlayingGlassEdge(),
        fixedSize: const Size.square(_headerControlHeight),
        minimumSize: const Size.square(_headerControlHeight),
        padding: EdgeInsets.zero,
        shape: const CircleBorder(),
      ),
    );
  }
}

/// Where the queue comes from, stacked as an editorial lockup: the eyebrow
/// names the relationship, the source carries the weight, and the stream's
/// quality trails it as telemetry rather than sitting among the buttons.
class _SourceLockup extends StatelessWidget {
  const _SourceLockup({required this.source});

  final String source;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final quality = context.select<AppState, StreamQuality?>(
      (s) => s.playerState.quality,
    );
    final stream = quality == null || quality.isEmpty ? null : quality.label;
    final muted = scheme.onSurfaceVariant;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'PLAYING FROM',
          maxLines: 1,
          style: theme.textTheme.labelSmall?.copyWith(
            color: muted,
            letterSpacing: 1.1,
            fontWeight: FontWeight.w700,
            height: 1.1,
          ),
        ),
        const SizedBox(height: 2),
        Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: source,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  height: 1.2,
                ),
              ),
              if (stream != null)
                TextSpan(
                  text: '  ·  $stream',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: muted.withValues(alpha: 0.9),
                    letterSpacing: 0.2,
                    height: 1.2,
                  ),
                ),
            ],
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ],
    );
  }
}

/// The title row's overflow: everything about the song that is not a
/// transport control.
class _NowMenuButton extends StatelessWidget {
  const _NowMenuButton({
    required this.track,
    required this.signedIn,
    required this.libraryAvailable,
    required this.hasQueue,
    required this.sleepMode,
    required this.sleepEndsAt,
  });

  final Track track;
  final bool signedIn;
  final bool libraryAvailable;
  final bool hasQueue;
  final SleepTimerMode sleepMode;
  final int? sleepEndsAt;

  @override
  Widget build(BuildContext context) {
    final seamless = context.select<AppState, bool>(
      (s) => s.config.seamlessPlayback,
    );
    final scheme = Theme.of(context).colorScheme;

    return M3EPopupMenuButton<NowMenuAction>(
      tooltip: 'More actions',
      style: const M3EMenuStyle(maxWidth: 360),
      icon: const Icon(Icons.more_vert_rounded),
      // The same circle as every other header control; the trigger would
      // otherwise be a size smaller than the row it sits in.
      triggerDecoration: M3EButtonDecoration(
        fixedSize: const Size.square(_headerControlHeight),
        padding: EdgeInsets.zero,
        borderRadius: _headerControlHeight / 2,
        backgroundColor: WidgetStatePropertyAll(nowPlayingGlass()),
        foregroundColor: WidgetStatePropertyAll(scheme.onSurfaceVariant),
        side: WidgetStatePropertyAll(nowPlayingGlassEdge()),
      ),
      onSelected: (action) => unawaited(handleNowMenu(context, action, track)),
      itemBuilder: (context) => [
        const M3EPopupMenuItem<NowMenuAction>(
          value: NowMenuAction.shareLink,
          child: Row(
            children: [
              Icon(Icons.link_rounded),
              SizedBox(width: 12),
              Text('Copy link'),
            ],
          ),
        ),
        if (shareEntryAvailable())
          M3EPopupMenuItem<NowMenuAction>(
            onTap: () => unawaited(
              shareOrCopy(
                context,
                shareTextForTrack(track),
                subject: track.title,
              ),
            ),
            child: const Row(
              children: [
                Icon(Icons.share_rounded),
                SizedBox(width: 12),
                Text('Share'),
              ],
            ),
          ),
        const M3EPopupMenuItem<NowMenuAction>(
          value: NowMenuAction.openYoutube,
          child: Row(
            children: [
              Icon(Icons.open_in_new_rounded),
              SizedBox(width: 12),
              Text('Open in YouTube'),
            ],
          ),
        ),
        if (signedIn && libraryAvailable)
          M3EPopupMenuItem<NowMenuAction>(
            onTap: () =>
                unawaited(context.read<AppState>().openPlaylistDialog(track)),
            child: const Row(
              children: [
                Icon(Icons.playlist_add_rounded),
                SizedBox(width: 12),
                Text('Add to playlist'),
              ],
            ),
          ),
        // Asked when the menu opens, so it says where the track stands now
        // rather than what it stood at the last paint.
        if (downloadEntry(context.read<AppState>(), track) case final entry?)
          M3EPopupMenuItem<NowMenuAction>(
            onTap: entry.onTap,
            child: Row(
              children: [
                Icon(entry.icon),
                const SizedBox(width: 12),
                Text(entry.label),
              ],
            ),
          ),
        if (hasQueue)
          const M3EPopupMenuItem<NowMenuAction>(
            value: NowMenuAction.clearUpNext,
            child: Row(
              children: [
                Icon(Icons.delete_sweep_outlined),
                SizedBox(width: 12),
                Text('Clear up next'),
              ],
            ),
          ),
        M3EPopupMenuItem<NowMenuAction>(
          value: NowMenuAction.seamlessPlayback,
          child: Row(
            children: [
              Icon(
                seamless
                    ? Icons.check_box_rounded
                    : Icons.check_box_outline_blank_rounded,
              ),
              const SizedBox(width: 12),
              const Text('Seamless playback'),
            ],
          ),
        ),
        M3EPopupMenuItem<NowMenuAction>(
          value: NowMenuAction.sleepTimer,
          child: Row(
            children: [
              Icon(
                sleepMode != SleepTimerMode.off
                    ? Icons.bedtime_rounded
                    : Icons.bedtime_outlined,
              ),
              const SizedBox(width: 12),
              Flexible(
                child: Text(
                  sleepMenuLabel(sleepMode, sleepEndsAt),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
