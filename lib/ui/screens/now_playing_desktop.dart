// Desktop Now Playing: the balanced header (close + source on the left,
// truly centered tab strip, contextual fullscreen lyrics + overflow on the
// right) and the widescreen stage above the bottom player dock.

import 'dart:async';

import 'package:m3e_core/m3e_core.dart';
import 'package:material_ui/material_ui.dart' hide RepeatMode;
import 'package:provider/provider.dart';

import '../../core/models/models.dart';
import '../../core/player/player_state.dart';
import '../app_state.dart';
import '../theme.dart';
import '../widgets/player_dock.dart';
import '../widgets/quality_pill.dart';
import 'now_playing_screen.dart';

/// The stage's tabs in the order the desktop shows them: the same running
/// order as the phone's sheet (Up next, then Lyrics, then Info), which is
/// also the shared index each one is.
const List<int> _desktopTabOrder = [0, 1, 2];
const List<String> _desktopTabLabels = ['Up next', 'Lyrics', 'Info'];

/// Width of the centred tab strip, and of the tools that cling to the right
/// edge beside it (provider switch, fullscreen button, overflow menu).
///
/// The strip is centred on the window, so the tools only clear it while the
/// header is at least the strip plus one set of tools on either side; under
/// that the provider switch steps aside and the fullscreen button — which is
/// narrower — stays. Measured, not guessed: M3E sizes both to their labels.
const double _tabStripWidth = 340.0;
const double _lyricsToolsWidth = 364.0;

/// Desktop layout for Now Playing.
class NowPlayingDesktop extends StatelessWidget {
  const NowPlayingDesktop({
    super.key,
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
    final state = context.read<AppState>();
    final sourceName = context.select<AppState, String>(
      (s) => s.playerState.queueSourceName,
    );
    final tab = context.select<AppState, int>((s) => s.nowPlayingTabIndex);
    final theme = Theme.of(context);
    final isLyricsTab = tab == 1;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(28, 4, 28, 0),
          child: LayoutBuilder(
            builder: (context, constraints) {
              // Reserve space for the centered tab strip so long playlist or
              // album names ellipsize cleanly instead of colliding with it.
              final sideBudget = ((constraints.maxWidth - 310) / 2).clamp(
                120.0,
                420.0,
              );
              // Only while the lyrics are up, and only where they fit beside
              // the centred strip: the switch is the one tool that can wait.
              final showSource =
                  isLyricsTab &&
                  constraints.maxWidth >=
                      _tabStripWidth + 2 * _lyricsToolsWidth;

              return SizedBox(
                height: 44,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    // Left: dismiss button and queue source context.
                    Align(
                      alignment: Alignment.centerLeft,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: sideBudget),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton.filledTonal(
                              icon: const Icon(
                                Icons.keyboard_arrow_down_rounded,
                              ),
                              tooltip: 'Close',
                              onPressed: state.closeNow,
                            ),
                            const SizedBox(width: 14),
                            Flexible(
                              // One line: the label stays small and muted,
                              // the source carries the weight beside it.
                              child: Text.rich(
                                TextSpan(
                                  children: [
                                    TextSpan(
                                      text: 'PLAYING FROM',
                                      style: theme.textTheme.labelSmall
                                          ?.copyWith(
                                            color: theme
                                                .colorScheme
                                                .onSurfaceVariant,
                                            letterSpacing: 1.1,
                                            fontWeight: FontWeight.w700,
                                          ),
                                    ),
                                    TextSpan(
                                      text: '  ·  ',
                                      style: theme.textTheme.labelSmall
                                          ?.copyWith(
                                            color: theme
                                                .colorScheme
                                                .onSurfaceVariant,
                                            fontWeight: FontWeight.w700,
                                          ),
                                    ),
                                    TextSpan(
                                      text: sourceName,
                                      style: theme.textTheme.titleMedium
                                          ?.copyWith(
                                            fontWeight: FontWeight.w700,
                                          ),
                                    ),
                                  ],
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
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

                    // Right: contextual fullscreen lyrics button (only when
                    // viewing Lyrics) + overflow actions.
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
                                ? Padding(
                                    key: const ValueKey('header-lyrics-tools'),
                                    padding: const EdgeInsets.only(right: 4),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        // Provider switch: only meaningful
                                        // while the lyrics are up, so it
                                        // arrives and leaves with them.
                                        if (showSource) ...[
                                          LyricsProviderButton(state: state),
                                          const SizedBox(width: 4),
                                        ],
                                        IconButton(
                                          icon: const Icon(
                                            Icons.fullscreen_rounded,
                                          ),
                                          tooltip: 'Fullscreen lyrics',
                                          onPressed: state.expandLyrics,
                                        ),
                                      ],
                                    ),
                                  )
                                : const SizedBox.shrink(
                                    key: ValueKey('header-lyrics-tools-empty'),
                                  ),
                          ),
                          // What the resolver got for this track, right
                          // where its actions are.
                          const QualityPill(),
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
    return M3EToggleButtonGroup(
      key: const ValueKey('now-pane-strip'),
      type: M3EButtonGroupType.connected,
      size: M3EButtonSize.sm,
      semanticLabel: 'Now Playing tabs',
      selectedIndex: index < 0 ? 0 : index,
      onSelectedIndexChanged: (i) {
        // Selection-required: tapping the active pane keeps it.
        if (i == null) return;
        onSelect(_desktopTabOrder[i]);
      },
      actions: [
        for (final label in _desktopTabLabels)
          M3EToggleButtonGroupAction(label: Text(label)),
      ],
      decoration: toggleButtonGroupDecoration(Theme.of(context).colorScheme),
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
    return M3EPopupMenuButton<NowMenuAction>(
      tooltip: 'More actions',
      style: const M3EMenuStyle(maxWidth: 360),
      icon: const Icon(Icons.more_vert_rounded),
      onSelected: (action) => unawaited(handleNowMenu(context, action, track)),
      itemBuilder: (context) => [
        const M3EPopupMenuItem<NowMenuAction>(
          value: NowMenuAction.shareLink,
          child: Row(
            children: [
              Icon(Icons.link_rounded),
              SizedBox(width: 12),
              Text('Share link'),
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
