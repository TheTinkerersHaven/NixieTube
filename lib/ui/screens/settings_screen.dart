// Settings screen: account cards,
// listening-history toggle, accessibility options, and desktop
// integration toggles.
//
// Every section shares the same chrome: a [_SectionTitle] heading and
// an [_SettingsSegments] group built from M3ESegmentedList, so the whole
// screen reads as one uniform list without card surfaces or dividers.

import 'dart:async' show unawaited;

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:m3e_core/m3e_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/models/audio_quality.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/core/player/loudness.dart' show NormalizationLevel;
import 'package:nixietube/core/player/stream_proxy.dart';
import 'package:nixietube/sys/discord.dart';
import 'package:nixietube/sys/haptics.dart';
import 'package:nixietube/sys/listenbrainz.dart';
import 'package:nixietube/sys/log.dart';
import 'package:nixietube/sys/platform_features.dart';
import 'package:nixietube/sys/spotify_canvas.dart';
import 'package:nixietube/sys/sys_config.dart';
import 'package:nixietube/sys/version.dart';
import 'package:nixietube/ui/a11y.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/state/app_state_provider.dart';
import 'package:nixietube/ui/state/service_providers.dart';
import 'package:nixietube/ui/theme.dart';
import 'package:nixietube/ui/widgets/app_message.dart';
import 'package:nixietube/ui/widgets/browser_login_dialog.dart';
import 'package:nixietube/ui/widgets/downloads_manager.dart';
import 'package:nixietube/ui/widgets/haptic_dialog.dart';
import 'package:nixietube/ui/widgets/lastfm_auth_actions.dart';
import 'package:nixietube/ui/widgets/page_swap.dart';
import 'package:nixietube/ui/widgets/screen_list.dart';
import 'package:nixietube/ui/widgets/share_action.dart';
import 'package:nixietube/ui/widgets/spotify_login_dialog.dart';

/// Whether the settings list has the MPRIS row at all: MPRIS is a Linux
/// session-bus interface, so on any other host the integrations section
/// is Discord only and says so in its heading.
/// Account, playback, accessibility and app settings.
class SettingsScreen extends ConsumerStatefulWidget {
  /// Creates the settings screen; it reads its state from the context.
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

/// Settings index categories: title, short summary, icon and visual group.
enum _SettingsCategory {
  accounts(
    'Accounts',
    'YouTube Music, Spotify, Last.fm, ListenBrainz',
    Icons.manage_accounts_rounded,
  ),
  playback(
    'Playback',
    'Transitions, audio output and cache',
    Icons.play_circle_rounded,
  ),
  offline(
    'Offline',
    'Offline mode and saved songs',
    Icons.offline_pin_rounded,
  ),
  appearance(
    'Appearance',
    'Theme colours, Canvases and artist logos',
    Icons.palette_rounded,
  ),
  connections(
    'Connections',
    'History, scrobbling, Discord and sharing',
    Icons.hub_rounded,
  ),
  accessibility(
    'Accessibility',
    'Contrast, motion, haptics and links',
    Icons.accessibility_new_rounded,
  ),
  updates(
    'App updates',
    'Check for and install new releases',
    Icons.system_update_rounded,
  ),
  debug(
    'Debug',
    'Caches, logs and diagnostics',
    Icons.bug_report_rounded,
  ),
  setup(
    'Setup',
    'Run the first-run wizard again',
    Icons.rocket_launch_rounded,
  );

  const _SettingsCategory(this.title, this.subtitle, this.icon);

  /// The category name, used both by its index row and its page title.
  final String title;

  /// Short summary shown under the title.
  final String subtitle;

  final IconData icon;

  /// Whether this category belongs to the secondary system/advanced cluster
  /// on the settings index.
  bool get isSecondary => switch (this) {
    accessibility || updates || debug || setup => true,
    _ => false,
  };
}

/// Whether the index offers [category] on this host.
///
/// Only App updates is host-dependent: Android has an APK installer flow,
/// while iOS has no sideloading path in this build.
bool _offeredHere(_SettingsCategory category) =>
    category != _SettingsCategory.updates ||
    supportsSelfUpdate(currentPlatform());

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  /// The category the user opened, or null while the index is showing.
  _SettingsCategory? _open;

  /// Direction of the last index ↔ category move, so the page transition
  /// rises into a category and sinks back to the index.
  bool _forward = true;

  void _openCategory(_SettingsCategory category) => setState(() {
    _forward = true;
    _open = category;
  });

  void _closeCategory() => setState(() {
    _forward = false;
    _open = null;
  });

  /// The categories this host offers, in the order the index shows them.
  ///
  /// iOS drops App updates because it has no install path here. Android
  /// keeps the row and hands its APK to the system installer; the version
  /// remains on the index footer everywhere.
  List<_SettingsCategory> _categories() => [
    for (final category in _SettingsCategory.values)
      if (_offeredHere(category)) category,
  ];

  /// The first screen: grouped M3E category cards, each opening its own page.
  Widget _index(BuildContext context, AppState state) {
    final scheme = Theme.of(context).colorScheme;
    final categories = _categories();
    final primary = [
      for (final category in categories)
        if (!category.isSecondary) category,
    ];
    final secondary = [
      for (final category in categories)
        if (category.isSecondary) category,
    ];

    return _page(
      context,
      title: 'Settings',
      // Settings is pushed from the rail, so the desktop header keeps the
      // app's own back affordance on a phone.
      onBack: state.canGoBack ? state.goBack : null,
      children: [
        _SettingsSegments(
          // The list owns the tap, so the whole segment is the target —
          // padding included — and the press animation covers it.
          onTap: (i) => _openCategory(primary[i]),
          children: [
            for (final category in primary) _CategoryRow(category: category),
          ],
        ),
        const SizedBox(height: 16),
        _SettingsSegments(
          onTap: (i) => _openCategory(secondary[i]),
          children: [
            for (final category in secondary) _CategoryRow(category: category),
          ],
        ),
        const SizedBox(height: 24),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'NixieTube ${_shortVersion(appVersionLabel)} '
                '(build ${_buildNumber(appVersionLabel)})',
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: scheme.onSurfaceVariant),
              ),
              const SizedBox(height: 2),
              Text(
                'Made with ♥ by TheTinkerersHaven :3',
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// A category's own page: its controls, nothing else.
  Widget _category(
    BuildContext context,
    AppState state,
    _SettingsCategory category,
  ) => _page(
    context,
    title: category.title,
    subtitle: category.subtitle,
    onBack: _closeCategory,
    backOnWide: true,
    children: _controls(context, state, category),
  );

  /// The page shell shared by the index and every category: a large title
  /// with the app's back button beside it — in a phone's top bar, or on
  /// the title line itself on a wide window when [backOnWide] asks for it
  /// — above the scrolling body.
  Widget _page(
    BuildContext context, {
    required String title,
    String? subtitle,
    VoidCallback? onBack,
    bool backOnWide = false,
    required List<Widget> children,
  }) {
    final compact = isCompactLayout(context);
    final scheme = Theme.of(context).colorScheme;
    final heading = <Widget>[
      Text(
        title,
        style: Theme.of(context).textTheme.headlineMedium?.copyWith(
          fontWeight: FontWeight.w600,
        ),
      ),
      if (subtitle case final String text) ...[
        const SizedBox(height: 2),
        Text(
          text,
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: scheme.onSurfaceVariant),
        ),
      ],
    ];
    if (!compact) {
      // A wide window has no top bar to carry the way back, so a
      // category's arrow rides on the title's own line — the layout the
      // album pages' header already uses. Without it a category
      // stranded whoever opened it: nothing else on the page leads to
      // the index. The index itself is reached from the rail, so it
      // keeps the bare heading it has always had.
      return screenColumn(
        context: context,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (backOnWide && onBack != null)
                IconButton(
                  icon: const Icon(Icons.arrow_back_rounded),
                  tooltip: 'Back',
                  onPressed: Haptics.tapThen(onBack),
                ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: heading,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          ...children,
        ],
      );
    }

    return Column(
      children: [
        SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              screenPadding,
              8,
              screenPadding,
              8,
            ),
            child: Row(
              children: [
                if (onBack != null)
                  IconButton(
                    icon: const Icon(Icons.arrow_back_rounded),
                    tooltip: 'Back',
                    onPressed: Haptics.tapThen(onBack),
                  ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: heading,
                  ),
                ),
              ],
            ),
          ),
        ),
        Expanded(
          child: screenColumn(
            context: context,
            topInset: false,
            topPadding: 8,
            children: children,
          ),
        ),
      ],
    );
  }

  /// The controls a category holds, each group on its own surface.
  List<Widget> _controls(
    BuildContext context,
    AppState state,
    _SettingsCategory category,
  ) {
    switch (category) {
      case _SettingsCategory.accounts:
        return [
          const _SettingsGroup(
            title: 'YouTube Music',
            // Not a segmented list: the card owns a text field, and the list
            // rebuilds its children on focus changes.
            segmented: false,
            children: [_AccountCard()],
          ),
          const _SettingsGroup(
            title: 'Spotify',
            segmented: false,
            children: [_SpotifyAccountCard()],
          ),
          const _SettingsGroup(
            title: 'Scrobbling',
            children: [_LastFmAccountCard(), _ListenBrainzAccountCard()],
          ),
        ];
      case _SettingsCategory.playback:
        final audioCache = ref.watch(
          configStateProvider.select((c) => c.audioCacheEnabled),
        );
        final cacheMb = ref.watch(
          configStateProvider.select((c) => c.audioCacheMb),
        );
        final downloadAhead = ref.watch(
          configStateProvider.select((c) => c.audioDownloadAhead),
        );
        final quality = ref.watch(
          configStateProvider.select((c) => c.audioQuality),
        );
        final seamless = ref.watch(
          configStateProvider.select((c) => c.seamlessPlayback),
        );
        final trackGap = ref.watch(
          configStateProvider.select((c) => c.trackGapMs),
        );
        final attenuationDb = ref.watch(
          configStateProvider.select((c) => c.audioAttenuationDb),
        );
        final normalize = ref.watch(
          configStateProvider.select((c) => c.loudnessNormalization),
        );
        final normalizationLevel = ref.watch(
          configStateProvider.select((c) => c.normalizationLevel),
        );
        return [
          _SettingsGroup(
            title: 'Transitions',
            children: [
              _ToggleRow(
                title: 'Seamless playback',
                subtitle: seamless
                    ? 'Play tracks back-to-back without silence.'
                    : 'Pause ${_formatTrackGap(trackGap)} between tracks.',
                value: seamless,
                onChanged: (v) {
                  state.config.seamlessPlayback = v;
                  state.refreshConfig();
                },
              ),
              if (!seamless)
                _SteppedSliderRow(
                  title: 'Gap between tracks',
                  subtitle: 'Silence added before the next track starts.',
                  values: trackGapSteps,
                  value: trackGap,
                  format: _formatTrackGap,
                  onChanged: (v) {
                    state.config.trackGapMs = v;
                    state.refreshConfig();
                  },
                ),
            ],
          ),
          _SettingsGroup(
            title: 'Audio output',
            children: [
              _ChoiceRow<AudioQuality>(
                title: 'Audio quality',
                subtitle: '${quality.detail}.',
                value: quality,
                options: AudioQuality.values,
                labelOf: (q) => q.label,
                onChanged: (q) {
                  state.config.audioQuality = q;
                  state.refreshConfig();
                },
              ),
              _SteppedSliderRow(
                title: 'Output attenuation',
                subtitle: supportsVolumeSlider(currentPlatform())
                    ? 'Lower output level under the volume slider to prevent '
                          'clipping.'
                    : 'Lower output level to prevent clipping. Hardware volume '
                          'keys still control overall loudness.',
                values: attenuationDbSteps,
                value: attenuationDb,
                format: _formatAttenuation,
                onChanged: (v) {
                  state.config.audioAttenuationDb = v;
                  state.player.refreshGain();
                  state.refreshConfig();
                },
              ),
              _ToggleRow(
                title: 'Volume normalization',
                subtitle: normalize
                    ? 'Targets ${normalizationLevel.label.toLowerCase()} '
                          'loudness (${normalizationLevel.targetLufs.round()} LUFS), '
                          'cutting loud tracks and boosting quiet ones up to +6 dB.'
                    : 'Play tracks at their original loudness.',
                value: normalize,
                onChanged: (v) {
                  state.config.loudnessNormalization = v;
                  state.player.refreshGain();
                  state.refreshConfig();
                },
              ),
              if (normalize)
                _ChoiceRow<NormalizationLevel>(
                  title: 'Normalization level',
                  subtitle: '${normalizationLevel.detail}.',
                  value: normalizationLevel,
                  options: NormalizationLevel.values,
                  labelOf: (l) => l.label,
                  onChanged: (level) {
                    state.config.normalizationLevel = level;
                    state.player.refreshGain();
                    state.refreshConfig();
                  },
                ),
            ],
          ),
          _SettingsGroup(
            title: 'Audio cache',
            children: [
              _ToggleRow(
                title: 'Keep audio on disk',
                subtitle: _keptAudioLine(state.downloads?.usage()),
                value: audioCache,
                action: M3ETextButton(
                  onPressed: Haptics.tapThen(() {
                    unawaited(StreamProxy.instance.cache?.clear());
                  }),
                  child: const Text('Clear'),
                ),
                onChanged: (v) {
                  state.config.setBool('audio.cache', v);
                  state.refreshConfig();
                },
              ),
              if (audioCache) ...[
                _SteppedSliderRow(
                  title: 'Cache size',
                  subtitle:
                      'Maximum disk space for cached audio. Oldest files '
                      'are removed first.',
                  values: audioCacheMbSteps,
                  value: cacheMb,
                  format: _formatCacheSize,
                  onChanged: (v) {
                    state.config.audioCacheMb = v;
                    state.refreshConfig();
                  },
                ),
                _SteppedSliderRow(
                  title: 'Songs downloaded ahead',
                  subtitle: 'Upcoming tracks pre-cached for instant playback.',
                  values: [for (var i = 1; i <= maxAudioDownloadAhead; i++) i],
                  value: downloadAhead,
                  format: (v) => v == 1 ? '1 song' : '$v songs',
                  onChanged: (v) {
                    state.config.audioDownloadAhead = v;
                    state.refreshConfig();
                  },
                ),
              ],
            ],
          ),
        ];
      case _SettingsCategory.offline:
        final downloads = state.downloads;
        final offline = ref.watch(
          appShellStateProvider.select((s) => s.offline),
        );

        return [
          _SettingsGroup(
            title: 'Offline mode',
            children: [
              _ToggleRow(
                title: 'Work offline',
                subtitle: offline
                    ? 'Showing saved songs only.'
                    : 'Switch on to use saved songs with no network requests.',
                value: offline,
                onChanged: (v) => v ? state.goOffline() : state.goOnline(),
              ),
            ],
          ),
          _SettingsGroup(
            title: 'Saved songs',
            segmented: false,
            children: [
              if (downloads == null)
                const Text('Offline downloads are not available in this build.')
              else
                DownloadsManager(downloads: downloads),
            ],
          ),
        ];
      case _SettingsCategory.appearance:
        final appearance = ref.watch(
          configStateProvider.select(
            (c) => (
              artistLogos: c.showArtistLogos,
              spotifyConnected: c.spotifyConnected,
              spotifyCanvasEnabled: c.spotifyCanvasEnabled,
            ),
          ),
        );
        return [
          const _SettingsGroup(
            title: 'Theme',
            // The card keeps state of its own — which accordion is open and
            // which row's editor is unfolded — and a segmented list rebuilds
            // its children on focus changes, which would close them.
            segmented: false,
            children: [_ThemeCard()],
          ),
          _SettingsGroup(
            title: 'Visuals',
            children: [
              _ToggleRow(
                title: 'Spotify Canvases',
                subtitle: appearance.spotifyConnected
                    ? 'Show looping vertical videos behind Now Playing.'
                    : 'Connect Spotify in Accounts to enable.',
                value:
                    appearance.spotifyCanvasEnabled &&
                    appearance.spotifyConnected,
                enabled: appearance.spotifyConnected,
                onChanged: (v) {
                  state.config.spotifyCanvasEnabled = v;
                  state.refreshConfig();
                },
                onSettings: () {
                  unawaited(
                    showHapticDialog<void>(
                      context: context,
                      builder: (context) => const _SpotifyCanvasConfigDialog(),
                    ),
                  );
                },
              ),
              _ToggleRow(
                title: 'Artist logos',
                subtitle:
                    'Show artist wordmarks on artist pages when a transparent '
                    'logo is available.',
                value: appearance.artistLogos,
                onChanged: (v) {
                  state.config.showArtistLogos = v;
                  state.refreshConfig();
                },
              ),
            ],
          ),
        ];
      case _SettingsCategory.accessibility:
        final highContrast = ref.watch(
          configStateProvider.select((c) => c.highContrast),
        );
        final reducedMotion = ref.watch(
          configStateProvider.select((c) => c.reducedMotion),
        );
        final underlineLinks = ref.watch(
          configStateProvider.select((c) => c.underlineLinks),
        );
        final haptics = ref.watch(
          configStateProvider.select((c) => c.haptics),
        );
        return [
          _SettingsGroup(
            title: 'Display',
            children: [
              _ToggleRow(
                title: 'High contrast',
                subtitle: 'Increase text, border and surface contrast.',
                value: highContrast,
                onChanged: (v) {
                  state.config.highContrast = v;
                  state.refreshConfig();
                },
              ),
              _ToggleRow(
                title: 'Reduce motion',
                subtitle: 'Disable shimmer, crossfade and slide animations.',
                value: reducedMotion,
                onChanged: (v) {
                  state.config.reducedMotion = v;
                  state.refreshConfig();
                },
              ),
              _ToggleRow(
                title: 'Haptics',
                subtitle: 'Tactile feedback on supported devices.',
                value: haptics,
                onChanged: (v) {
                  state.config.haptics = v;
                  state.refreshConfig();
                  Haptics.toggle(v);
                },
              ),
            ],
          ),
          _SettingsGroup(
            title: 'Links',
            children: [
              _ToggleRow(
                title: 'Underline links',
                subtitle: 'Underline tappable links in song and album info.',
                value: underlineLinks,
                onChanged: (v) {
                  state.config.underlineLinks = v;
                  state.refreshConfig();
                },
              ),
            ],
          ),
        ];
      case _SettingsCategory.connections:
        return [const _ConnectionsSegments()];
      case _SettingsCategory.updates:
        return [
          const _SettingsSegments(children: [_AppUpdatesCard()]),
        ];
      case _SettingsCategory.debug:
        return [const _DebugSegments()];
      case _SettingsCategory.setup:
        return [
          const _SettingsSegments(children: [_OnboardingCard()]),
        ];
    }
  }

  @override
  Widget build(BuildContext context) {
    // The update banner opens Settings with App updates in mind: jump
    // straight into that category instead of making the user find it.
    final state = ref.read(appStateProvider.notifier);
    if (state.focusAppUpdates && _open == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        state.clearAppUpdatesFocus();
        setState(() => _open = _SettingsCategory.updates);
      });
    }
    final open = _open;

    // A phone's back press asks the app to go back: while a category is
    // open that means returning to the index, not leaving Settings.
    // Vetoing the pop also keeps the system from previewing a pop this
    // page would then refuse.
    return PopScope(
      canPop: open == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _closeCategory();
      },
      // The index and a category are two pages of one slot: swap them
      // with the app's page motion instead of cutting between them. A
      // category is one level down the hierarchy, so it arrives along the
      // axis from the end — in from the right, the way a pushed page comes
      // in — and the index comes back the same way in reverse. It is the
      // horizontal move on every layout: a vertical one on a tall window
      // travelled so far it read as a scroll through the page.
      child: PageSwap(
        forward: _forward,
        child: KeyedSubtree(
          key: ValueKey(open),
          child: open == null
              ? _index(context, state)
              : _category(context, state, open),
        ),
      ),
    );
  }
}

/// An index row: M3E tonal circular icon badge, title and short summary.
class _CategoryRow extends StatelessWidget {
  const _CategoryRow({required this.category});

  final _SettingsCategory category;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;

    return Row(
      children: [
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: scheme.secondaryContainer,
            shape: BoxShape.circle,
          ),
          child: Icon(
            category.icon,
            size: 20,
            color: scheme.onSecondaryContainer,
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                category.title,
                style: text.titleMedium?.copyWith(fontWeight: FontWeight.w500),
              ),
              const SizedBox(height: 2),
              Text(
                category.subtitle,
                style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The expressive outer radius shared by every settings surface, so
/// standalone cards and segmented groups read as one family. Matches the
/// M3 Expressive segmented-list default.
const double _settingsSurfaceRadius = 24.0;

/// Inner padding of a settings surface: 16dp horizontal so row content
/// aligns inside segments and cards alike, 12dp vertical.
const EdgeInsets _settingsSurfacePadding = EdgeInsets.symmetric(
  horizontal: 16,
  vertical: 12,
);

/// A standalone settings card surface matching the M3 segmented group
/// styling (expressive radius, surfaceContainer background) without
/// the list focus-traversal wrappers that disrupt embedded text fields.
/// A settings group drawn as one M3 Expressive segmented list: each child
/// is a segment, so related controls share a surface without divider
/// lines. Uses the M3E default outer radius and even inner padding so the
/// segments and their content align on every width.
/// A labelled block of rows: a small heading over its own card.
///
/// A category used to be one flat card, which read as a wall once Playback
/// held ten rows of very different kinds. Each block now says what its rows
/// are about, so "Audio quality" and "Keep audio on disk" are visibly about
/// different things.
class _SettingsGroup extends StatelessWidget {
  const _SettingsGroup({
    required this.title,
    required this.children,
    this.segmented = true,
  });

  final String title;
  final List<Widget> children;

  /// Whether the rows are segments of one list.
  ///
  /// False for a block that is a single card with state of its own — the
  /// account card holds a text field, and a segmented list re-creates its
  /// children on focus changes, which used to wipe a pasted cookie.
  final bool segmented;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 12, right: 12, bottom: 8),
          child: Text(
            title,
            style: theme.textTheme.titleSmall?.copyWith(
              color: scheme.primary,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.2,
            ),
          ),
        ),
        if (segmented)
          _SettingsSegments(children: children)
        else
          _SettingsSurface(child: Column(children: children)),
        const SizedBox(height: 20),
      ],
    );
  }
}

/// The plain card a group uses when its content is one widget of its own.
class _SettingsSurface extends StatelessWidget {
  const _SettingsSurface({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Material(
      color: scheme.surfaceContainer,
      borderRadius: const BorderRadius.all(
        Radius.circular(_settingsSurfaceRadius),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(padding: _settingsSurfacePadding, child: child),
    );
  }
}

class _SettingsSegments extends StatelessWidget {
  const _SettingsSegments({required this.children, this.onTap});

  final List<Widget> children;

  /// Makes each segment tappable as one surface: the list handles the
  /// gesture, so the hit area is the segment's full bounds — including
  /// the padding a widget-level [InkWell] would leave dead — and the
  /// press animation comes with it.
  final void Function(int index)? onTap;

  @override
  Widget build(BuildContext context) {
    final onTap = this.onTap;

    return M3ESegmentedList(
      itemCount: children.length,
      itemBuilder: (context, i) => children[i],
      padding: _settingsSurfacePadding,
      onTap: onTap == null
          ? null
          : (index) {
              Haptics.select();
              onTap(index);
            },
    );
  }
}

/// A settings row whose value comes from a short list: the row shows the
/// current choice and opens a modal with the options.
class _ChoiceRow<T> extends StatelessWidget {
  const _ChoiceRow({
    required this.title,
    required this.subtitle,
    required this.value,
    required this.options,
    required this.labelOf,
    required this.onChanged,
  });

  final String title;
  final String subtitle;
  final T value;
  final List<T> options;
  final String Function(T) labelOf;
  final ValueChanged<T> onChanged;

  Future<void> _pick(BuildContext context) async {
    final picked = await showHapticDialog<T>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final option in options)
                M3ETextButton(
                  onPressed: () => Navigator.of(context).pop(option),
                  child: Row(
                    children: [
                      Icon(
                        option == value
                            ? Icons.check_rounded
                            : Icons.radio_button_unchecked_rounded,
                        size: 18,
                      ),
                      const SizedBox(width: 10),
                      Flexible(child: Text(labelOf(option))),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    if (picked != null) onChanged(picked);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        M3EFilledButton.tonal(
          onPressed: Haptics.tapThen(() => unawaited(_pick(context))),
          child: Text(labelOf(value)),
        ),
      ],
    );
  }
}

/// A settings row that triggers a one-shot action (e.g. clearing a cache).
class _ActionRow extends StatelessWidget {
  const _ActionRow({
    required this.title,
    required this.subtitle,
    required this.actionLabel,
    required this.onPressed,
  });

  final String title;
  final String subtitle;
  final String actionLabel;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;

    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: text.titleMedium),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        M3EFilledButton.tonal(
          onPressed: Haptics.tapThen(onPressed),
          child: Text(actionLabel),
        ),
      ],
    );
  }
}

/// A uniform settings toggle row: a title, an optional
/// description, a trailing switch, and an optional cog button that
/// opens a modal with the row's advanced fields (custom keys live
/// there so the card stays uncluttered). Every toggle in the
/// settings screen uses this so they read identically.
class _ToggleRow extends StatelessWidget {
  const _ToggleRow({
    required this.title,
    required this.value,
    required this.onChanged,
    this.subtitle,
    this.subtitleColor,
    this.enabled = true,
    this.onSettings,
    this.action,
  });

  final String title;
  final String? subtitle;
  final Color? subtitleColor;
  final bool value;
  final bool enabled;
  final ValueChanged<bool> onChanged;

  /// Opens the advanced-fields modal, or null when the row has none.
  final VoidCallback? onSettings;

  /// An inline action (e.g. Sign out) placed before the cog.
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: Theme.of(context).textTheme.titleMedium),
              if (subtitle case final String s) ...[
                const SizedBox(height: 2),
                Text(
                  s,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: subtitleColor ?? scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
        ?action,
        if (onSettings != null)
          IconButton(
            icon: const Icon(Icons.settings_rounded),
            tooltip: 'Advanced settings',
            onPressed: onSettings,
          ),
        Switch(
          value: value,
          onChanged: enabled
              ? (v) {
                  Haptics.toggle(v);
                  onChanged(v);
                }
              : null,
        ),
      ],
    );
  }
}

/// Subtitle for the audio cache toggle.
String _keptAudioLine(({int count, int bytes})? usage) {
  final count = usage?.count ?? 0;
  if (usage == null || count == 0) {
    return 'Cache played and upcoming tracks for faster playback.';
  }
  final songs = count == 1 ? '1 song' : '$count songs';

  return '$songs · ${_formatStoredBytes(usage.bytes)} cached.';
}

/// Human size for what the cache holds: whole gigabytes once it gets there.
String _formatStoredBytes(int bytes) {
  const mib = 1024 * 1024;
  if (bytes < 1024 * mib) return '${(bytes / mib).round()} MB';

  return '${(bytes / (1024 * mib)).toStringAsFixed(1)} GB';
}

/// Human size for the cache slider: whole gigabytes once it gets there,
/// megabytes below.
String _formatCacheSize(int mb) => mb >= 1024 ? '${mb ~/ 1024} GB' : '$mb MB';

/// A track gap, in the unit that reads best at that size.
String _formatAttenuation(int db) => db <= 0 ? 'off' : '-$db dB';

String _formatTrackGap(int ms) {
  if (ms <= 0) return 'no pause';
  if (ms < 1000) return '$ms ms';
  final seconds = ms / 1000;

  return '${seconds == seconds.roundToDouble() ? seconds.round() : seconds} s';
}

/// A settings row that picks from a fixed list of steps: title and the
/// current value share a line, an explanation sits under it, then an
/// M3E slider that snaps to the steps and shows the value in its pill
/// while dragging. The choice is written once the gesture ends, so a
/// drag does not rewrite the settings file at every step.
class _SteppedSliderRow extends StatefulWidget {
  const _SteppedSliderRow({
    required this.title,
    required this.subtitle,
    required this.values,
    required this.value,
    required this.format,
    required this.onChanged,
  });

  final String title;
  final String subtitle;

  /// The steps, ascending; the slider has one position per entry.
  final List<int> values;
  final int value;
  final String Function(int value) format;
  final ValueChanged<int> onChanged;

  @override
  State<_SteppedSliderRow> createState() => _SteppedSliderRowState();
}

class _SteppedSliderRowState extends State<_SteppedSliderRow> {
  /// The nearest step, matching how the config reads a stray value.
  static int _nearestIndex(List<int> values, int value) {
    var best = 0;
    for (var i = 1; i < values.length; i++) {
      if ((values[i] - value).abs() < (values[best] - value).abs()) best = i;
    }

    return best;
  }

  late int _index = _nearestIndex(widget.values, widget.value);

  @override
  void didUpdateWidget(_SteppedSliderRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.value != oldWidget.value) {
      _index = _nearestIndex(widget.values, widget.value);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final label = widget.format(widget.values[_index]);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(widget.title, style: theme.textTheme.titleMedium),
            ),
            Text(
              label,
              style: theme.textTheme.labelLarge?.copyWith(
                color: scheme.primary,
              ),
            ),
          ],
        ),
        const SizedBox(height: 2),
        Text(
          widget.subtitle,
          style: theme.textTheme.bodySmall?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
        M3ESlider(
          value: _index.toDouble(),
          min: 0,
          max: (widget.values.length - 1).toDouble(),
          divisions: widget.values.length - 1,
          label: label,
          decoration: M3ESliderDecoration(
            haptic: Haptics.dragFeedback,
            hapticConfig: Haptics.discreteDrag,
          ),
          onChanged: (v) {
            final next = v.round().clamp(0, widget.values.length - 1);
            if (next == _index) return;
            setState(() => _index = next);
          },
          onChangeEnd: (_) {
            widget.onChanged(widget.values[_index]);
          },
        ),
      ],
    );
  }
}

/// Modal shell for a row's advanced fields: title on top, fields
/// below, and a single Close action. Content scrolls if the window
/// is short.
class _SettingsModal extends StatelessWidget {
  const _SettingsModal({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
      actions: [
        M3ETextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }
}

/// What the "System" colour source actually follows on this host: the XDG
/// portal / GTK theme on Linux desktop, wallpaper colours on Android, and
/// nothing on iOS (the built-in theme is used).
String _systemSourceNote() => switch (currentPlatform()) {
  AppPlatform.android =>
    'Follows your wallpaper accent colour when the system reports one; '
        'otherwise the built-in theme.',
  AppPlatform.ios =>
    'iOS reports no system accent colour, so the built-in theme is used.',
  _ =>
    'Follows your desktop accent colour when the system reports one '
        '(XDG portal / GTK theme); otherwise the built-in theme.',
};

/// Mask that drops the sign extension a stored ARGB read can carry, so a
/// preset compares equal to the value the config hands back.
const int _argbMask = 0xffffffff;

/// How long the accordion and a row's editor take to unfold. Short enough
/// to feel like a disclosure rather than a page move.
const Duration _disclosureDuration = Duration(milliseconds: 180);

/// Body text needs 4.5:1 against its background to stay readable (WCAG AA
/// for normal text); a control needs 3:1 to stay perceivable (AA for
/// non-text). The colour card warns rather than clamps: the pick is still
/// applied exactly as made.
const double _minTextContrast = 4.5;
const double _minControlContrast = 3.0;

/// One theme role a manual override can pin, with the copy that says what
/// the role paints and the config accessor pair it persists through.
enum _ThemeRole {
  primary(
    'Primary',
    'Play button, progress bar, active navigation pill',
    'theme-primary',
  ),
  secondary(
    'Secondary',
    'Toggles, filter chips, secondary badges',
    'theme-secondary',
  ),
  tertiary(
    'Tertiary',
    'Highlight accents and alternative states',
    'theme-tertiary',
  ),
  surface('Surface', 'Window, sidebar and card backgrounds', 'theme-surface');

  const _ThemeRole(this.label, this.help, this.keyPrefix);

  /// The role's name, as the editor row shows it.
  final String label;

  /// What the role paints in NixieTube, in the app's own words.
  final String help;

  /// Prefix of the ValueKeys this card gives the role's controls.
  final String keyPrefix;

  /// The colour pinned for this role, or null while it follows the scheme.
  int? pinnedIn(SysConfig config) => switch (this) {
    primary => config.themePrimaryOverride,
    secondary => config.themeSecondaryOverride,
    tertiary => config.themeTertiaryOverride,
    surface => config.themeSurfaceOverride,
  };

  /// Pins [argb] for this role, or lets the scheme paint it when null.
  void pin(SysConfig config, int? argb) {
    switch (this) {
      case primary:
        config.themePrimaryOverride = argb;
      case secondary:
        config.themeSecondaryOverride = argb;
      case tertiary:
        config.themeTertiaryOverride = argb;
      case surface:
        config.themeSurfaceOverride = argb;
    }
  }

  /// The role as the live scheme paints it, overrides included.
  Color inScheme(ColorScheme scheme) => switch (this) {
    primary => scheme.primary,
    secondary => scheme.secondary,
    tertiary => scheme.tertiary,
    surface => scheme.surface,
  };
}

/// How legible a [role] pinned in [argb] is: body text against the surface
/// when the role *is* the surface, otherwise the control's own stand-out
/// against the [surface] it sits on.
double _pinnedContrast(
  _ThemeRole role,
  int argb,
  Color surface,
  Color onSurface,
) => role == _ThemeRole.surface
    ? contrastRatio(Color(argb), onSurface)
    : contrastRatio(Color(argb), surface);

/// The contrast [role] needs to stay usable: the text ratio on the surface,
/// the control ratio for the three accents.
double _roleContrastMinimum(_ThemeRole role) =>
    role == _ThemeRole.surface ? _minTextContrast : _minControlContrast;

/// Opens the hex editor seeded with [initial] and answers the ARGB picked,
/// or null when the dialog is dismissed.
Future<int?> _askHex(
  BuildContext context, {
  required String title,
  required int initial,
}) async {
  return showHapticDialog<int>(
    context: context,
    builder: (_) => _HexColorDialog(title: title, initial: initial),
  );
}

/// Theme card: a live preview of what the palette paints, the colour source
/// (system accent or a seed), and the manual per-role overrides folded into
/// an accordion until they are wanted. Every control persists to config and
/// notifies, so the MaterialApp theme rebuilds in place.
class _ThemeCard extends ConsumerStatefulWidget {
  const _ThemeCard();

  @override
  ConsumerState<_ThemeCard> createState() => _ThemeCardState();
}

class _ThemeCardState extends ConsumerState<_ThemeCard> {
  /// Whether the manual-override rows are showing.
  bool _overridesOpen = false;

  /// The role whose editor is unfolded under its row, if any.
  _ThemeRole? _editor;

  /// Persists a role's colour and repaints the app with it.
  void _pin(_ThemeRole role, int? argb) {
    final state = ref.read(appStateProvider.notifier);
    role.pin(state.config, argb);
    state.refreshConfig();
  }

  void _pickSource(ThemeSource source) {
    final state = ref.read(appStateProvider.notifier);
    state.config.themeSource = source.name;
    state.refreshConfig();
  }

  void _pickSeed(int argb) {
    final state = ref.read(appStateProvider.notifier);
    state.config.themeSeedColor = argb;
    state.refreshConfig();
  }

  /// Clears every override in one write, so the theme repaints once.
  void _resetOverrides() {
    final state = ref.read(appStateProvider.notifier);
    for (final role in _ThemeRole.values) {
      role.pin(state.config, null);
    }
    state.refreshConfig();
  }

  /// Asks for a hex code for [role], seeded with the colour it paints now.
  Future<void> _pickRoleHex(_ThemeRole role) async {
    final state = ref.read(appStateProvider.notifier);
    final current =
        role.pinnedIn(state.config) ??
        role.inScheme(Theme.of(context).colorScheme).toARGB32();
    final picked = await _askHex(
      context,
      title: '${role.label} colour',
      initial: current,
    );
    if (picked == null) return;
    role.pin(state.config, picked);
    state.refreshConfig();
  }

  /// Asks for a hex code for the seed, seeded with the one in use.
  Future<void> _pickSeedHex() async {
    final state = ref.read(appStateProvider.notifier);
    final picked = await _askHex(
      context,
      title: 'Seed colour',
      initial: state.config.themeSeedColor,
    );
    if (picked == null) return;
    state.config.themeSeedColor = picked;
    state.refreshConfig();
  }

  void _toggleEditor(_ThemeRole role) => setState(() {
    _editor = _editor == role ? null : role;
  });

  /// The accordion's header: the chevron, what the section is for, and how
  /// many roles carry an override. The way to clear them all sits at the
  /// foot of the list it resets, where a narrow card still has room for it.
  Widget _overridesHeader(BuildContext context, int active) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return InkWell(
      key: const ValueKey('theme-overrides-toggle'),
      onTap: Haptics.tapThen(() {
        setState(() {
          _overridesOpen = !_overridesOpen;
          if (!_overridesOpen) _editor = null;
        });
      }),
      borderRadius: const BorderRadius.all(Radius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            AnimatedRotation(
              turns: _overridesOpen ? 0.25 : 0,
              duration: readReducedMotion(context)
                  ? Duration.zero
                  : _disclosureDuration,
              child: Icon(
                Icons.chevron_right_rounded,
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Manual overrides', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 2),
                  Text(
                    'Fine-tune single theme roles. Auto follows the active '
                    'scheme.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            _OverrideCountBadge(active: active),
          ],
        ),
      ),
    );
  }

  /// The colour source: its name and what it follows, with the System /
  /// Custom switch beside them on a wide card and under them on a phone,
  /// where side by side leaves the note three lines deep.
  Widget _sourceRow(BuildContext context, ThemeSource source) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final copy = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Colour source', style: theme.textTheme.titleMedium),
        const SizedBox(height: 2),
        Text(
          source == ThemeSource.system
              ? _systemSourceNote()
              : 'Built from the seed colour below.',
          style: theme.textTheme.bodySmall?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
      ],
    );
    final switchGroup = M3EToggleButtonGroup(
      type: M3EButtonGroupType.connected,
      semanticLabel: 'Theme colour source',
      selectedIndex: source == ThemeSource.system ? 0 : 1,
      onSelectedIndexChanged: Haptics.selectIndexThen((i) {
        // Selection-required: tapping the active source keeps it.
        if (i == null) return;
        _pickSource(i == 0 ? ThemeSource.system : ThemeSource.custom);
      }),
      actions: const [
        M3EToggleButtonGroupAction(label: Text('System')),
        M3EToggleButtonGroupAction(label: Text('Custom')),
      ],
      decoration: toggleButtonGroupDecoration(scheme),
    );

    if (isCompactLayout(context)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [copy, const SizedBox(height: 10), switchGroup],
      );
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: copy),
        const SizedBox(width: 12),
        switchGroup,
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final snapshot = ref.watch(
      configStateProvider.select(
        (c) => (
          themeSource: c.themeSource,
          themeSeedColor: c.themeSeedColor,
          primary: c.themePrimaryOverride,
          secondary: c.themeSecondaryOverride,
          tertiary: c.themeTertiaryOverride,
          surface: c.themeSurfaceOverride,
        ),
      ),
    );
    final source = ThemeSource.fromKey(snapshot.themeSource);
    final seed = snapshot.themeSeedColor;
    final pinned = <_ThemeRole, int?>{
      for (final role in _ThemeRole.values)
        role: switch (role) {
          _ThemeRole.primary => snapshot.primary,
          _ThemeRole.secondary => snapshot.secondary,
          _ThemeRole.tertiary => snapshot.tertiary,
          _ThemeRole.surface => snapshot.surface,
        },
    };
    final active = pinned.values.where((argb) => argb != null).length;
    final reduction = readReducedMotion(context)
        ? Duration.zero
        : _disclosureDuration;
    // The page a pinned control sits on: the surface override when there is
    // one, so a second pick is judged against it rather than the scheme it
    // replaced.
    final surfacePin = pinned[_ThemeRole.surface];
    final pageSurface = surfacePin == null ? scheme.surface : Color(surfacePin);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ThemePreview(scheme: scheme, surface: pageSurface),
        const SizedBox(height: 16),
        _sourceRow(context, source),
        if (source == ThemeSource.custom) ...[
          const SizedBox(height: 16),
          _SeedPicker(seed: seed, onPick: _pickSeed, onHex: _pickSeedHex),
        ],
        const SizedBox(height: 8),
        const Divider(height: 24),
        _overridesHeader(context, active),
        AnimatedSize(
          alignment: Alignment.topCenter,
          duration: reduction,
          curve: Curves.easeOutCubic,
          child: _overridesOpen
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final role in _ThemeRole.values)
                      _OverrideRow(
                        role: role,
                        pinned: pinned[role],
                        surface: pageSurface,
                        expanded: _editor == role,
                        onToggle: () => _toggleEditor(role),
                        onPick: (argb) => _pin(role, argb),
                        onHex: () => _pickRoleHex(role),
                      ),
                    if (active > 0)
                      Align(
                        alignment: Alignment.centerRight,
                        child: M3ETextButton(
                          key: const ValueKey('theme-overrides-reset'),
                          onPressed: Haptics.tapThen(_resetOverrides),
                          child: const Text('Reset all'),
                        ),
                      ),
                  ],
                )
              : const SizedBox(width: double.infinity),
        ),
      ],
    );
  }
}

/// The live preview strip: the scheme's own surface carrying a primary play
/// button and progress track, a secondary pill and a tertiary badge, so a
/// pinned role shows what it changes without leaving Settings.
class _ThemePreview extends StatelessWidget {
  const _ThemePreview({required this.scheme, required this.surface});

  /// The scheme the whole app is painted in, overrides included.
  final ColorScheme scheme;

  /// The page colour the strip paints itself in.
  final Color surface;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final ratio = contrastRatio(surface, scheme.onSurface);
    final readable = ratio >= _minTextContrast;
    final ink = readable ? scheme.onSurfaceVariant : scheme.error;

    return Container(
      key: const ValueKey('theme-preview'),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: surface,
        borderRadius: const BorderRadius.all(Radius.circular(16)),
        border: Border.fromBorderSide(
          BorderSide(color: scheme.outlineVariant),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: scheme.primary,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.play_arrow_rounded,
                  size: 22,
                  color: scheme.onPrimary,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Live palette preview',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.titleSmall?.copyWith(color: scheme.onSurface),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: const BorderRadius.all(Radius.circular(2)),
            child: LinearProgressIndicator(
              value: 0.4,
              minHeight: 4,
              backgroundColor: scheme.surfaceContainerHighest,
              color: scheme.primary,
            ),
          ),
          const SizedBox(height: 10),
          // The roles the strip paints, as a legend: it wraps rather than
          // squeezing the title when the card is phone-wide.
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _PreviewPill(
                label: 'Tertiary',
                background: scheme.tertiaryContainer,
                foreground: scheme.onTertiaryContainer,
              ),
              _PreviewPill(
                label: 'Secondary',
                icon: Icons.check_rounded,
                background: scheme.secondaryContainer,
                foreground: scheme.onSecondaryContainer,
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    readable
                        ? Icons.check_circle_rounded
                        : Icons.warning_amber_rounded,
                    size: 14,
                    color: ink,
                  ),
                  const SizedBox(width: 6),
                  // The strip can be phone-wide: the line wraps under the
                  // icon rather than running past the card.
                  Flexible(
                    child: Text(
                      'Text on surface · ${ratio.toStringAsFixed(1)}:1',
                      key: const ValueKey('theme-contrast'),
                      style: text.bodySmall?.copyWith(color: ink),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// One token's pill in the preview, painted in that role's container colour.
class _PreviewPill extends StatelessWidget {
  const _PreviewPill({
    required this.label,
    required this.background,
    required this.foreground,
    this.icon,
  });

  final String label;
  final Color background;
  final Color foreground;

  /// A glyph that leads the label, when the role carries one.
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: background,
        borderRadius: const BorderRadius.all(Radius.circular(999)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon case final IconData glyph) ...[
            Icon(glyph, size: 12, color: foreground),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: Theme.of(
              context,
            ).textTheme.labelSmall?.copyWith(color: foreground),
          ),
        ],
      ),
    );
  }
}

/// The accordion's status badge: "All Auto", or how many roles are pinned.
class _OverrideCountBadge extends StatelessWidget {
  const _OverrideCountBadge({required this.active});

  /// How many roles carry an override.
  final int active;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final pinned = active > 0;

    return Container(
      key: const ValueKey('theme-overrides-badge'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: pinned
            ? scheme.primaryContainer
            : scheme.surfaceContainerHighest,
        borderRadius: const BorderRadius.all(Radius.circular(999)),
      ),
      child: Text(
        pinned ? '$active customised' : 'All Auto',
        style: theme.textTheme.labelSmall?.copyWith(
          color: pinned ? scheme.onPrimaryContainer : scheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

/// The seed picker under a Custom source: the preset dots, and the seed's
/// own code, which opens the hex editor.
class _SeedPicker extends StatelessWidget {
  const _SeedPicker({
    required this.seed,
    required this.onPick,
    required this.onHex,
  });

  final int seed;
  final ValueChanged<int> onPick;
  final VoidCallback onHex;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Seed colour', style: theme.textTheme.titleMedium),
        const SizedBox(height: 2),
        Text(
          'Generates the primary, secondary, tertiary and surface tones.',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final preset in themeColorPresets)
              _SwatchDot(
                key: ValueKey('theme-seed-${preset.toRadixString(16)}'),
                value: preset,
                selected: (seed & _argbMask) == preset,
                onTap: () => onPick(preset),
              ),
            _HexPill(
              key: const ValueKey('theme-seed-hex'),
              argb: seed,
              onTap: onHex,
            ),
          ],
        ),
      ],
    );
  }
}

/// One manual-override row: what the role paints and the colour in use, and
/// — unfolded — the presets, the hex entry and the way back to Auto.
class _OverrideRow extends StatelessWidget {
  const _OverrideRow({
    required this.role,
    required this.pinned,
    required this.surface,
    required this.expanded,
    required this.onToggle,
    required this.onPick,
    required this.onHex,
  });

  final _ThemeRole role;

  /// The colour pinned for the role, or null on Auto.
  final int? pinned;

  /// The page colour the role is judged against.
  final Color surface;
  final bool expanded;
  final VoidCallback onToggle;
  final ValueChanged<int?> onPick;
  final VoidCallback onHex;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          key: ValueKey('${role.keyPrefix}-row'),
          onTap: Haptics.tapThen(onToggle),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(role.label, style: theme.textTheme.titleSmall),
                      const SizedBox(height: 1),
                      Text(
                        role.help,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                _OverrideTrigger(
                  role: role,
                  pinned: pinned,
                  surface: surface,
                  open: expanded,
                ),
              ],
            ),
          ),
        ),
        AnimatedSize(
          alignment: Alignment.topCenter,
          duration: readReducedMotion(context)
              ? Duration.zero
              : _disclosureDuration,
          curve: Curves.easeOutCubic,
          child: expanded
              ? _TokenEditor(
                  role: role,
                  pinned: pinned,
                  surface: surface,
                  onPick: onPick,
                  onHex: onHex,
                )
              : const SizedBox(width: double.infinity),
        ),
      ],
    );
  }
}

/// A row's colour control at rest: the colour the role paints now, whether
/// that is a pick or Auto, and a warning when it cannot be read.
class _OverrideTrigger extends StatelessWidget {
  const _OverrideTrigger({
    required this.role,
    required this.pinned,
    required this.surface,
    required this.open,
  });

  final _ThemeRole role;
  final int? pinned;

  /// The page colour a pinned control is judged against.
  final Color surface;
  final bool open;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final pinned = this.pinned;
    final painted = role.inScheme(scheme);
    final ratio = pinned == null
        ? null
        : _pinnedContrast(role, pinned, surface, scheme.onSurface);
    final minimum = _roleContrastMinimum(role);

    return Container(
      key: ValueKey('${role.keyPrefix}-trigger'),
      padding: const EdgeInsets.fromLTRB(5, 4, 6, 4),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        borderRadius: const BorderRadius.all(Radius.circular(999)),
        border: Border.all(
          color: open ? scheme.primary : scheme.outlineVariant,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _ColorDot(argb: painted.toARGB32(), size: 18),
          const SizedBox(width: 8),
          Text(
            pinned == null ? 'Auto' : formatHexColor(pinned),
            style: theme.textTheme.labelMedium?.copyWith(
              color: pinned == null
                  ? scheme.onSurfaceVariant
                  : scheme.onSurface,
            ),
          ),
          if (ratio case final double weakRatio when weakRatio < minimum) ...[
            const SizedBox(width: 6),
            Tooltip(
              message:
                  'Only ${weakRatio.toStringAsFixed(1)}:1 here, below the '
                  '${minimum.toStringAsFixed(1)}:1 it needs.',
              child: Icon(
                Icons.warning_amber_rounded,
                key: ValueKey('${role.keyPrefix}-contrast'),
                size: 16,
                color: scheme.error,
              ),
            ),
          ],
          const SizedBox(width: 2),
          Icon(
            open ? Icons.expand_less_rounded : Icons.expand_more_rounded,
            size: 18,
            color: scheme.onSurfaceVariant,
          ),
        ],
      ),
    );
  }
}

/// The editor unfolded under a row: the role's presets, its hex entry and
/// the way back to Auto. The surface gets curated neutrals rather than the
/// accent strip, which as a page colour leaves body text unreadable.
class _TokenEditor extends StatelessWidget {
  const _TokenEditor({
    required this.role,
    required this.pinned,
    required this.surface,
    required this.onPick,
    required this.onHex,
  });

  final _ThemeRole role;
  final int? pinned;

  /// The page colour a pinned control is judged against.
  final Color surface;
  final ValueChanged<int?> onPick;
  final VoidCallback onHex;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final painted = role.inScheme(scheme);
    final pinned = this.pinned;
    final ratio = pinned == null
        ? null
        : _pinnedContrast(role, pinned, surface, scheme.onSurface);
    final minimum = _roleContrastMinimum(role);

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        borderRadius: const BorderRadius.all(Radius.circular(16)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (role == _ThemeRole.surface)
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final preset in themeSurfacePresets)
                  _SurfaceChip(
                    key: ValueKey(
                      '${role.keyPrefix}-${preset.argb.toRadixString(16)}',
                    ),
                    preset: preset,
                    selected: pinned == preset.argb,
                    onTap: () => onPick(preset.argb),
                  ),
              ],
            )
          else
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final preset in themeColorPresets)
                  _SwatchDot(
                    key: ValueKey(
                      '${role.keyPrefix}-${preset.toRadixString(16)}',
                    ),
                    value: preset,
                    selected: pinned == preset,
                    onTap: () => onPick(preset),
                  ),
              ],
            ),
          const SizedBox(height: 10),
          // The code and the way back to Auto share a line where there is
          // one, and take a line each on a phone, where the two together
          // leave nothing for the text.
          SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                _HexPill(
                  key: ValueKey('${role.keyPrefix}-hex'),
                  argb: pinned ?? painted.toARGB32(),
                  onTap: onHex,
                ),
                M3ETextButton(
                  key: ValueKey('${role.keyPrefix}-auto'),
                  onPressed: pinned == null
                      ? null
                      : Haptics.selectThen(() => onPick(null)),
                  child: const Text('Use Auto'),
                ),
              ],
            ),
          ),
          if (ratio case final double weakRatio when weakRatio < minimum) ...[
            const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.warning_amber_rounded,
                  size: 16,
                  color: scheme.error,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    role == _ThemeRole.surface
                        ? 'Body text sits at ${weakRatio.toStringAsFixed(1)}:1 '
                              'on this surface, below the '
                              '${minimum.toStringAsFixed(1)}:1 it needs. The '
                              'pick is still applied as made.'
                        : 'Only ${weakRatio.toStringAsFixed(1)}:1 against the '
                              'page, below the ${minimum.toStringAsFixed(1)}:1 '
                              'a control needs to stand out.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.error,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// A named surface preset: its own colour as the dot, its name beside it.
class _SurfaceChip extends StatelessWidget {
  const _SurfaceChip({
    super.key,
    required this.preset,
    required this.selected,
    required this.onTap,
  });

  final SurfacePreset preset;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return InkWell(
      onTap: Haptics.selectThen(onTap),
      borderRadius: const BorderRadius.all(Radius.circular(999)),
      child: Container(
        padding: const EdgeInsets.fromLTRB(5, 4, 10, 4),
        decoration: BoxDecoration(
          borderRadius: const BorderRadius.all(Radius.circular(999)),
          border: Border.all(
            color: selected ? scheme.primary : scheme.outlineVariant,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _ColorDot(argb: preset.argb, size: 16),
            const SizedBox(width: 6),
            Text(
              preset.name,
              style: theme.textTheme.labelMedium?.copyWith(
                color: scheme.onSurface,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A hex code in a bordered pill: the way into the hex editor for the role
/// (or the seed) it sits under.
class _HexPill extends StatelessWidget {
  const _HexPill({super.key, required this.argb, required this.onTap});

  /// The code it shows, as ARGB.
  final int argb;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return InkWell(
      onTap: onTap,
      borderRadius: const BorderRadius.all(Radius.circular(999)),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          border: Border.fromBorderSide(BorderSide(color: scheme.outline)),
          borderRadius: const BorderRadius.all(Radius.circular(999)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.colorize_rounded,
              size: 14,
              color: scheme.onSurfaceVariant,
            ),
            const SizedBox(width: 6),
            Text(
              formatHexColor(argb),
              style: Theme.of(
                context,
              ).textTheme.labelMedium?.copyWith(color: scheme.onSurface),
            ),
          ],
        ),
      ),
    );
  }
}

/// Hex entry for one theme colour: validates the code as it is typed,
/// previews the colour, and answers the ARGB picked.
class _HexColorDialog extends StatefulWidget {
  const _HexColorDialog({required this.title, required this.initial});

  /// What the dialog is picking, for its title.
  final String title;

  /// The colour it opens on, as ARGB.
  final int initial;

  @override
  State<_HexColorDialog> createState() => _HexColorDialogState();
}

class _HexColorDialogState extends State<_HexColorDialog> {
  final TextEditingController _code = TextEditingController();

  @override
  void initState() {
    super.initState();
    _code.text = formatHexColor(widget.initial);
  }

  void _apply() {
    final parsed = parseHexColor(_code.text);
    if (parsed == null) return;
    Navigator.of(context).pop(parsed);
  }

  @override
  Widget build(BuildContext context) {
    final parsed = parseHexColor(_code.text);

    return AlertDialog(
      title: Text(widget.title),
      content: Row(
        children: [
          _ColorDot(argb: parsed ?? widget.initial, size: 32),
          const SizedBox(width: 12),
          Expanded(
            child: TextField(
              key: const ValueKey('theme-hex-field'),
              controller: _code,
              autofocus: true,
              textCapitalization: TextCapitalization.characters,
              decoration: InputDecoration(
                labelText: 'Hex code',
                hintText: '#2196F3',
                errorText: parsed == null
                    ? 'Six hex digits, like #2196F3.'
                    : null,
              ),
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _apply(),
            ),
          ),
        ],
      ),
      actions: [
        M3ETextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        M3EFilledButton(
          onPressed: parsed == null ? null : _apply,
          child: const Text('Apply'),
        ),
      ],
    );
  }

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }
}

/// A round colour chip: the swatch a preset dot and a row's live dot both
/// paint.
class _ColorDot extends StatelessWidget {
  const _ColorDot({
    required this.argb,
    required this.size,
    this.ringed = false,
  });

  /// The colour it paints, as opaque ARGB.
  final int argb;
  final double size;

  /// Whether to ring it in the accent, marking the preset in use.
  final bool ringed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: Color(argb),
        border: Border.all(
          color: ringed ? scheme.primary : scheme.outlineVariant,
          width: ringed ? 3 : 1,
        ),
      ),
    );
  }
}

/// One tappable preset dot: the colour itself, ringed when it is the one in
/// use, with its code as the tooltip.
class _SwatchDot extends StatelessWidget {
  const _SwatchDot({
    super.key,
    required this.value,
    required this.selected,
    required this.onTap,
  });

  /// Preset colour as 32-bit ARGB.
  final int value;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: formatHexColor(value),
      child: InkWell(
        onTap: Haptics.selectThen(onTap),
        borderRadius: const BorderRadius.all(Radius.circular(999)),
        child: _ColorDot(argb: value, size: 28, ringed: selected),
      ),
    );
  }
}

/// Debug tools: diagnostics summary, log viewer, verbose logging and cache
/// reset actions.
class _DebugSegments extends ConsumerStatefulWidget {
  const _DebugSegments();

  @override
  ConsumerState<_DebugSegments> createState() => _DebugSegmentsState();
}

class _DebugSegmentsState extends ConsumerState<_DebugSegments> {
  String _buildDiagnosticsText(AppState state) {
    final platform = currentPlatform().name;
    final usage = state.downloads?.usage();
    final saved = state.downloads?.downloaded() ?? const [];
    final savedBytes = saved.fold<int>(0, (sum, item) => sum + item.bytes);
    final spotifyConnected = state.config.spotifySpDc.trim().isNotEmpty;
    final lastfmSignedIn = state.config.lastfmSessionKey.trim().isNotEmpty;
    final listenbrainzSet = state.config.listenbrainzToken.trim().isNotEmpty;

    return [
      'NixieTube $appVersionLabel',
      'Platform: $platform',
      'YouTube Music: ${state.loginValid ? 'connected' : 'not connected'}',
      'Spotify: ${spotifyConnected ? 'connected' : 'not connected'}',
      'Last.fm: ${lastfmSignedIn ? 'connected' : 'not connected'}',
      'ListenBrainz: ${listenbrainzSet ? 'token set' : 'not connected'}',
      'Audio cache: ${usage?.count ?? 0} songs (${_formatStoredBytes(usage?.bytes ?? 0)})',
      'Saved offline: ${saved.length} songs (${_formatStoredBytes(savedBytes)})',
      'Log file: $logFilePath',
    ].join('\n');
  }

  Future<void> _copyDiagnostics(BuildContext context, AppState state) async {
    await Clipboard.setData(ClipboardData(text: _buildDiagnosticsText(state)));
    if (!context.mounted) return;
    reportAppMessage(
      context,
      'Diagnostics copied to clipboard.',
      kind: AppMessageKind.success,
    );
  }

  Future<void> _showLogViewer(BuildContext context) async {
    final logs = readRecentLogs();
    await showHapticDialog<void>(
      context: context,
      builder: (context) => _LogViewerDialog(logs: logs),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.read(appStateProvider.notifier);
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final usage = state.downloads?.usage();
    final savedCount = state.downloads?.downloaded().length ?? 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SettingsGroup(
          title: 'Diagnostics',
          segmented: false,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _DiagnosticLine(label: 'Version', value: appVersionLabel),
                _DiagnosticLine(
                  label: 'Platform',
                  value: currentPlatform().name,
                ),
                _DiagnosticLine(
                  label: 'Audio cache',
                  value:
                      '${usage?.count ?? 0} songs · '
                      '${_formatStoredBytes(usage?.bytes ?? 0)}',
                ),
                _DiagnosticLine(
                  label: 'Saved offline',
                  value: savedCount == 1 ? '1 song' : '$savedCount songs',
                ),
                const SizedBox(height: 6),
                Text(
                  'Log file: $logFilePath',
                  style: text.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.end,
                  children: [
                    M3EOutlinedButton.icon(
                      onPressed: Haptics.tapThen(
                        () => unawaited(_showLogViewer(context)),
                      ),
                      icon: const Icon(Icons.article_outlined),
                      label: const Text('View logs'),
                    ),
                    M3EFilledButton.tonal(
                      onPressed: Haptics.tapThen(
                        () => unawaited(_copyDiagnostics(context, state)),
                      ),
                      child: const Text('Copy diagnostics'),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
        _SettingsGroup(
          title: 'Logging',
          children: [
            _ToggleRow(
              title: 'Verbose console logs',
              subtitle: 'Print debug-level logs to console and logcat.',
              value: verboseConsoleLogging,
              onChanged: (v) {
                setState(() => verboseConsoleLogging = v);
              },
            ),
          ],
        ),
        _SettingsGroup(
          title: 'Caches & resets',
          children: [
            _ActionRow(
              title: 'Artwork cache',
              subtitle: 'Remove cached covers and re-fetch them.',
              actionLabel: 'Clear',
              onPressed: () {
                state.clearArtworkCache();
                reportAppMessage(
                  context,
                  'Artwork cache cleared.',
                  kind: AppMessageKind.success,
                );
              },
            ),
            _ActionRow(
              title: 'Audio cache',
              subtitle: 'Remove cached streams. Keeps saved offline songs.',
              actionLabel: 'Clear',
              onPressed: () {
                unawaited(StreamProxy.instance.cache?.clear());
                reportAppMessage(
                  context,
                  'Audio cache cleared.',
                  kind: AppMessageKind.success,
                );
              },
            ),
            _ActionRow(
              title: 'Lyrics cache',
              subtitle: 'Drop cached lyrics and reload the current track.',
              actionLabel: 'Clear',
              onPressed: () {
                state.clearLyricsCache();
                reportAppMessage(
                  context,
                  'Lyrics cache cleared.',
                  kind: AppMessageKind.success,
                );
              },
            ),
            _ActionRow(
              title: 'Spotify Canvas session',
              subtitle: 'Clear cached Spotify tokens and Canvas lookups.',
              actionLabel: 'Reset',
              onPressed: () {
                ref.read(spotifyCanvasServiceProvider).resetSession();
                reportAppMessage(
                  context,
                  'Spotify Canvas session reset.',
                  kind: AppMessageKind.success,
                );
              },
            ),
            _ActionRow(
              title: 'Search history',
              subtitle: 'Remove recent search queries.',
              actionLabel: 'Clear',
              onPressed: () {
                state.clearSearchHistory();
                reportAppMessage(
                  context,
                  'Search history cleared.',
                  kind: AppMessageKind.success,
                );
              },
            ),
            _ActionRow(
              title: 'Library sync',
              subtitle: 'Force a full refresh from YouTube Music.',
              actionLabel: 'Sync',
              onPressed: () {
                unawaited(state.loadLibrary());
                reportAppMessage(
                  context,
                  'Refreshing library…',
                );
              },
            ),
          ],
        ),
      ],
    );
  }
}

class _DiagnosticLine extends StatelessWidget {
  const _DiagnosticLine({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Text(
            label,
            style: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.end,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: text.bodyMedium,
            ),
          ),
        ],
      ),
    );
  }
}

class _LogViewerDialog extends StatelessWidget {
  const _LogViewerDialog({required this.logs});

  final String logs;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final hasLogs = logs.trim().isNotEmpty;

    return AlertDialog(
      title: const Text('Recent logs'),
      content: SizedBox(
        width: 560,
        height: 360,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: scheme.surfaceContainerLowest,
            borderRadius: const BorderRadius.all(Radius.circular(12)),
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(12),
            child: SelectableText(
              hasLogs ? logs : 'No log entries recorded yet.',
              style: text.bodySmall?.copyWith(
                fontFamily: 'monospace',
                color: hasLogs ? scheme.onSurface : scheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
      ),
      actions: [
        if (hasLogs)
          M3ETextButton(
            onPressed: Haptics.tapThen(() {
              unawaited(Clipboard.setData(ClipboardData(text: logs)));
              reportAppMessage(
                context,
                'Logs copied to clipboard.',
                kind: AppMessageKind.success,
              );
            }),
            child: const Text('Copy'),
          ),
        M3ETextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }
}

/// MPRIS media-keys and Discord Rich Presence toggles, each its own
/// segment in the integrations group.
///
/// Rows the host cannot support are dropped rather than shown dead:
/// MPRIS exists only on a Linux session bus. Discord is the exception —
/// its row stays on a phone, disabled, because the presence is a feature
/// users look for and "not available here" answers it better than a
/// missing setting.
/// Everything that leaves the app, on one list: the presence it
/// publishes (media keys on a desktop, Discord elsewhere) and the
/// services it scrobbles plays to.
///
/// Phones have no desktop to integrate with, but the Discord row is
/// still worth showing (unavailable and saying why) rather than hiding
/// a capability the user may have read about.
class _ConnectionsSegments extends ConsumerWidget {
  const _ConnectionsSegments();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.read(appStateProvider.notifier);
    final mpris = ref.watch(mprisServiceProvider);
    final discord = ref.watch(discordServiceProvider);
    final scheme = Theme.of(context).colorScheme;
    final reportPlayback = ref.watch(
      configStateProvider.select((c) => c.reportPlayback),
    );
    final mprisEnabled = ref.watch(
      configStateProvider.select((c) => c.mprisEnabled),
    );
    final discordEnabled = ref.watch(
      configStateProvider.select((c) => c.discordEnabled),
    );
    final showMpris = mpris.supported;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SettingsGroup(
          title: 'Listening history',
          children: [
            _ToggleRow(
              title: 'Report listening history',
              subtitle: 'Sync plays to your YouTube Music history.',
              value: reportPlayback,
              onChanged: (v) {
                state.config.setBool('reportPlayback', v);
                state.refreshConfig();
              },
            ),
          ],
        ),
        const _SettingsGroup(
          title: 'Scrobbling',
          children: [_LastFmScrobbleRow(), _ListenBrainzScrobbleRow()],
        ),
        _SettingsGroup(
          title: 'Integrations',
          children: [
            if (showMpris)
              ListenableBuilder(
                listenable: mpris,
                builder: (context, _) => _ToggleRow(
                  title: 'MPRIS (media keys, playerctl)',
                  subtitle:
                      mpris.lastError ??
                      (mpris.active ? 'Active on the session bus' : 'Inactive'),
                  subtitleColor: mpris.lastError != null ? scheme.error : null,
                  value: mprisEnabled,
                  onChanged: (v) {
                    state.config.setBool('mpris.enabled', v);
                    mpris.setEnabled(v);
                    if (v && !mpris.active) {
                      unawaited(mpris.start());
                    }
                    state.refreshConfig();
                  },
                ),
              ),
            ListenableBuilder(
              listenable: discord,
              builder: (context, _) => _ToggleRow(
                title: 'Discord Rich Presence',
                subtitle: discord.supported
                    ? 'Status: ${discord.status}'
                    : discord.status,
                value: discordEnabled && discord.supported,
                enabled: discord.supported,
                onChanged: (v) {
                  state.config.setBool('discord.enabled', v);
                  discord.setEnabled(v);
                  state.refreshConfig();
                },
                onSettings: !discord.supported
                    ? null
                    : () {
                        unawaited(
                          showHapticDialog<void>(
                            context: context,
                            builder: (context) => const _DiscordAppIdDialog(),
                          ),
                        );
                      },
              ),
            ),
            const _ShareMessageRow(),
          ],
        ),
      ],
    );
  }
}

/// Spotify account card in Settings → Accounts.
class _SpotifyAccountCard extends ConsumerWidget {
  const _SpotifyAccountCard();

  Future<void> _connect(BuildContext context, WidgetRef ref) async {
    final result = await showSpotifyLoginDialog(context);
    if (!context.mounted || result == null || result.spDc.trim().isEmpty) {
      return;
    }
    final state = ref.read(appStateProvider.notifier);
    await state.config.setCredential('spotify.spDc', result.spDc.trim());
    final service = ref.read(spotifyCanvasServiceProvider)..resetSession();
    if (result.token case final token?) {
      service.seedSession(
        accessToken: token.accessToken,
        expiresAtMs: token.expiresAtMs,
        clientId: token.clientId,
        clientToken: token.clientToken,
      );
    }
    state.refreshConfig();
    if (!context.mounted) return;
    reportAppMessage(
      context,
      'Spotify connected.',
      kind: AppMessageKind.success,
    );
  }

  void _disconnect(BuildContext context, WidgetRef ref) {
    final state = ref.read(appStateProvider.notifier);
    state.config.remove('spotify.spDc');
    ref.read(spotifyCanvasServiceProvider).resetSession();
    state.refreshConfig();
    reportAppMessage(context, 'Spotify disconnected.');
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final spotify = ref.watch(spotifyCanvasServiceProvider);
    final connected = ref.watch(
      configStateProvider.select((c) => c.spotifyConnected),
    );

    return ListenableBuilder(
      listenable: spotify,
      builder: (context, _) {
        final needsReauth = connected && spotify.needsReauth;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(child: Text('Spotify', style: text.titleMedium)),
                _AuthStatus(
                  connected: connected && !needsReauth,
                  label: needsReauth
                      ? 'Reconnect needed'
                      : connected
                      ? 'Connected'
                      : 'Not connected',
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              needsReauth
                  ? 'Your Spotify session expired (HTTP 401). Please reconnect '
                        'to keep loading Canvas videos.'
                  : connected
                  ? 'Used for Canvas video backgrounds on Now Playing. Session '
                        'cookie is stored in your system secret store.'
                  : 'Sign in with Spotify to enable looping Canvas video '
                        'backgrounds on Now Playing.',
              style: text.bodySmall?.copyWith(
                color: needsReauth ? scheme.error : scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.end,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                M3EFilledButton.tonal(
                  onPressed: Haptics.tapThen(
                    () => unawaited(_connect(context, ref)),
                  ),
                  child: Text(connected ? 'Reconnect' : 'Connect Spotify'),
                ),
                if (connected)
                  M3ETextButton(
                    onPressed: Haptics.tapThen(() => _disconnect(context, ref)),
                    child: const Text('Sign out'),
                  ),
              ],
            ),
          ],
        );
      },
    );
  }
}

/// Optional overrides for Spotify's persisted GraphQL `canvas` query hash
/// and remote config JSON URL.
class _SpotifyCanvasConfigDialog extends ConsumerStatefulWidget {
  const _SpotifyCanvasConfigDialog();

  @override
  ConsumerState<_SpotifyCanvasConfigDialog> createState() =>
      _SpotifyCanvasConfigDialogState();
}

class _SpotifyCanvasConfigDialogState
    extends ConsumerState<_SpotifyCanvasConfigDialog> {
  late TextEditingController _hash;
  late TextEditingController _remoteUrl;
  bool _ready = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_ready) return;
    final config = ref.read(appStateProvider.notifier).config;
    _hash = TextEditingController(text: config.spotifyCanvasHash);
    _remoteUrl = TextEditingController(text: config.spotifyRemoteConfigUrl);
    _ready = true;
  }

  @override
  void dispose() {
    if (_ready) {
      _hash.dispose();
      _remoteUrl.dispose();
    }
    super.dispose();
  }

  void _save() {
    final state = ref.read(appStateProvider.notifier);
    state.config.spotifyCanvasHash = _hash.text.trim();
    state.config.spotifyRemoteConfigUrl = _remoteUrl.text.trim();
    ref.read(spotifyCanvasServiceProvider).resetSession();
    state.refreshConfig();
    Navigator.of(context).pop();
  }

  void _reset() {
    _hash.clear();
    _remoteUrl.clear();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;

    return AlertDialog(
      title: const Text('Spotify Canvas configuration'),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Leave blank to use the built-in persisted query hash. Set a '
              'custom hash or a remote JSON URL if Spotify rotates it.',
              style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _hash,
              decoration: const InputDecoration(
                labelText: 'Canvas sha256Hash override',
                hintText: defaultSpotifyCanvasSha256Hash,
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _remoteUrl,
              decoration: const InputDecoration(
                labelText: 'Remote config JSON URL (optional)',
                hintText: 'https://example.com/spotify-canvas.json',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
      ),
      actions: [
        M3ETextButton(
          onPressed: Haptics.tapThen(_reset),
          child: const Text('Reset defaults'),
        ),
        M3ETextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        M3EFilledButton(
          onPressed: Haptics.tapThen(_save),
          child: const Text('Save'),
        ),
      ],
    );
  }
}

/// Custom Discord application ID, kept behind the integration row's
/// cog. Empty means the built-in ID.
class _DiscordAppIdDialog extends ConsumerStatefulWidget {
  const _DiscordAppIdDialog();

  @override
  ConsumerState<_DiscordAppIdDialog> createState() =>
      _DiscordAppIdDialogState();
}

class _DiscordAppIdDialogState extends ConsumerState<_DiscordAppIdDialog> {
  late TextEditingController _appId;
  bool _appIdReady = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_appIdReady) return;
    _appId = TextEditingController(
      text: ref.read(appStateProvider.notifier).config.discordAppId,
    );
    _appIdReady = true;
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.read(appStateProvider.notifier);
    final discord = ref.read(discordServiceProvider);

    return Dialog(
      child: SizedBox(
        width: 560,
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Discord Rich Presence',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              Text(
                'Status text shown in Discord.',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 8),
              _DiscordStatusLinePicker(config: state.config),
              const SizedBox(height: 16),
              Text(
                'Hide presence after staying paused for:',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 8),
              _DiscordPauseHidePicker(config: state.config),
              const SizedBox(height: 16),
              TextField(
                controller: _appId,
                decoration: const InputDecoration(
                  labelText: 'Discord application ID',
                  helperText: 'Optional, leave empty for the built-in ID',
                  border: OutlineInputBorder(),
                ),
                onChanged: (v) {
                  state.config.set('discord.appId', v);
                  discord.setAppId(v);
                },
              ),
              const SizedBox(height: 16),
              Align(
                alignment: Alignment.centerRight,
                child: M3ETextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Close'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _appId.dispose();
    super.dispose();
  }
}

/// The share-message row: the current template under its title, with
/// its line breaks shown as middots so it stays readable on one line,
/// and an Edit button into the template dialog.
class _ShareMessageRow extends ConsumerWidget {
  const _ShareMessageRow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final template = ref.watch(
      configStateProvider.select((c) => c.shareTemplate),
    );
    final scheme = Theme.of(context).colorScheme;
    final shown = template.replaceAll('\n', ' · ').trim();

    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Share message',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 2),
              Text(
                shown.isEmpty ? 'Just the link.' : shown,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        M3ETextButton(
          onPressed: () => unawaited(
            showHapticDialog<void>(
              context: context,
              builder: (context) => const _ShareMessageDialog(),
            ),
          ),
          child: const Text('Edit'),
        ),
      ],
    );
  }
}

/// What the share dialog previews with: a song carrying every keyword,
/// and a record carrying the record ones.
const _sampleShareTrack = Track(
  videoId: 'abcdefghijk',
  title: 'Song title',
  artists: [ArtistRef('Artist A'), ArtistRef('Artist B')],
  album: AlbumRef('Album name', kind: ReleaseKind.album, year: '2024'),
  durationSec: 213,
);

/// The record the share dialog previews with, beside its link.
const _sampleRecordTitle = 'Album title';
const _sampleRecordSubtitle = 'Artist A · Album · 2024';
const _sampleRecordUrl = 'https://music.youtube.com/browse/MPREb1a2c3d4e5';

/// The share template editor: a text field holding the template, chips
/// that insert a keyword at the cursor, and a live preview on a sample
/// song and sample record. Writes through on every change, like the
/// Discord dialog's fields.
class _ShareMessageDialog extends ConsumerStatefulWidget {
  const _ShareMessageDialog();

  @override
  ConsumerState<_ShareMessageDialog> createState() =>
      _ShareMessageDialogState();
}

class _ShareMessageDialogState extends ConsumerState<_ShareMessageDialog> {
  late final TextEditingController _template;
  final _focus = FocusNode();
  bool _templateReady = false;

  void _changed() {
    final state = ref.read(appStateProvider.notifier);
    state.config.shareTemplate = _template.text;
    state.refreshConfig();
    setState(() {});
  }

  /// Inserts `<keyword>` where the caret is (replacing any selection),
  /// and leaves the caret right after it, ready for the next keystroke.
  void _insert(String keyword) {
    final inserted = '<$keyword>';
    final selection = _template.selection;
    final start = selection.isValid ? selection.start : _template.text.length;
    final end = selection.isValid ? selection.end : start;
    _template.value = TextEditingValue(
      text: _template.text.replaceRange(start, end, inserted),
      selection: TextSelection.collapsed(offset: start + inserted.length),
    );
    _focus.requestFocus();
  }

  void _reset() {
    _template.value = const TextEditingValue(
      text: defaultShareTemplate,
      selection: TextSelection.collapsed(
        offset: defaultShareTemplate.length,
      ),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_templateReady) return;
    _template = TextEditingController(
      text: ref.read(appStateProvider.notifier).config.shareTemplate,
    )..addListener(_changed);
    _templateReady = true;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final template = _template.text;
    final songPreview = shareTextForTrack(
      _sampleShareTrack,
      template: template,
    );
    final recordPreview = shareTextForRecord(
      title: _sampleRecordTitle,
      subtitle: _sampleRecordSubtitle,
      url: _sampleRecordUrl,
      kindLabel: ReleaseKind.album.label,
      template: template,
    );

    return Dialog(
      child: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Share message', style: theme.textTheme.titleLarge),
                const SizedBox(height: 8),
                Text(
                  'Customize the text copied or shared when sharing a song, '
                  'album or playlist.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: _template,
                  focusNode: _focus,
                  minLines: 3,
                  maxLines: 6,
                  decoration: const InputDecoration(
                    labelText: 'Message template',
                    helperText:
                        'A line whose keywords are all empty is dropped, '
                        'with the punctuation around them.',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final keyword in shareTemplateKeywords)
                      Tooltip(
                        message: keyword.description,
                        child: ActionChip(
                          label: Text('<${keyword.name}>'),
                          onPressed: Haptics.tapThen(
                            () => _insert(keyword.name),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 20),
                Text('Preview', style: theme.textTheme.labelLarge),
                const SizedBox(height: 8),
                Text(
                  'Song',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                Text(songPreview, style: theme.textTheme.bodyMedium),
                const SizedBox(height: 12),
                Text(
                  'Album or playlist',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                Text(recordPreview, style: theme.textTheme.bodyMedium),
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    M3ETextButton(
                      onPressed: Haptics.tapThen(_reset),
                      child: const Text('Reset to default'),
                    ),
                    M3ETextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('Close'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _template.removeListener(_changed);
    _template.dispose();
    _focus.dispose();
    super.dispose();
  }
}

/// Status-line choice: app name, song title, song artist or song album.
///
/// Watches the presence rather than reading it once: the dialog itself
/// only `read`s it, so a read-only pick would keep painting the old
/// selection until the dialog was reopened.
class _DiscordStatusLinePicker extends ConsumerWidget {
  const _DiscordStatusLinePicker({required this.config});

  final SysConfig config;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final discord = ref.watch(discordServiceProvider);
    final scheme = Theme.of(context).colorScheme;
    const modes = DiscordStatusText.values;

    return ListenableBuilder(
      listenable: discord,
      builder: (context, _) => M3EToggleButtonGroup(
        type: M3EButtonGroupType.connected,
        semanticLabel: 'Discord status line',
        selectedIndex: modes.indexOf(discord.statusText),
        onSelectedIndexChanged: Haptics.selectIndexThen((i) {
          if (i == null) return;
          final mode = modes[i];
          config.set('discord.statusText', discordStatusTextKey(mode));
          discord.setStatusText(mode);
        }),
        actions: [
          for (final mode in modes)
            M3EToggleButtonGroupAction(
              label: Text(discordStatusTextLabel(mode)),
            ),
        ],
        decoration: toggleButtonGroupDecoration(scheme),
      ),
    );
  }
}

/// The account card: who is signed in, and how to sign in (or out).
class _AccountCard extends ConsumerStatefulWidget {
  const _AccountCard();

  @override
  ConsumerState<_AccountCard> createState() => _AccountCardState();
}

class _AccountCardState extends ConsumerState<_AccountCard> {
  final TextEditingController _cookie = TextEditingController();

  /// Runs the embedded login window, then signs in with the fresh
  /// session it returns (if any).
  Future<void> _loginWithBrowserWindow() async {
    final state = ref.read(appStateProvider.notifier);
    final cookie = await showBrowserLoginDialog(context);
    if (cookie == null || cookie.isEmpty || !context.mounted) return;
    try {
      await state.login(cookie);
    } on Object catch (_) {
      // login() reports known failures via loginDetail; never let a
      // transport error escape the button handler.
    }
  }

  /// Opens YouTube Music in the real system browser as a fallback
  /// when the embedded window misbehaves; import afterwards below.
  Future<void> _openSystemBrowser() async {
    await ref
        .read(appStateProvider.notifier)
        .openUrl(
          'https://music.youtube.com',
        );
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = ref.watch(
      accountStateProvider.select(
        (s) => (
          hasCookieSession: s.hasCookieSession,
          loginValid: s.loginValid,
          loginBusy: s.loginBusy,
          loginDetail: s.loginDetail,
          account: s.account,
        ),
      ),
    );
    final hasCookieSession = snapshot.hasCookieSession;
    final loginValid = snapshot.loginValid;
    final loginBusy = snapshot.loginBusy;
    final loginDetail = snapshot.loginDetail;
    // Whether this host can hand a browser's session to the app: the
    // desktop reads the browser's own cookie store, a phone cannot.
    final desktopHost = isDesktop(currentPlatform());
    final account = snapshot.account;
    final scheme = Theme.of(context).colorScheme;
    final state = ref.read(appStateProvider.notifier);
    final connected = hasCookieSession && loginValid;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                account ?? 'YouTube Music account',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            _AuthStatus(
              connected: connected,
              label: !hasCookieSession
                  ? 'Not connected'
                  : loginValid
                  ? 'Connected'
                  : 'Expired',
              expired: hasCookieSession && !loginValid,
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          connected
              ? 'Signed in. Playback, listening history and library are active.'
              : hasCookieSession
              ? 'Session expired. Sign in again to restore library access and '
                    'listening history.'
              : 'Sign in with a browser cookie session to enable playback, '
                    'listening history and your library.',
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: scheme.onSurfaceVariant),
        ),
        if (connected) ...[
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: M3ETextButton(
              onPressed: Haptics.tapThen(state.logoutCookie),
              child: const Text('Sign out'),
            ),
          ),
        ],
        if (!connected) ...[
          const SizedBox(height: 12),
          // The built-in login window is a WebKit view on desktop and the
          // system WebView on Android; iOS has neither, so there the
          // cookie import below is the whole flow.
          if (supportsEmbeddedLogin(currentPlatform())) ...[
            Text(
              'Method 1 — Built-in browser',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 6),
            Text(
              'Opens the sign-in page right here — sign in with Google '
              'and the session is picked up when you confirm.',
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 8),
            M3EFilledButton.icon(
              onPressed: loginBusy
                  ? null
                  : () => unawaited(_loginWithBrowserWindow()),
              icon: const Icon(Icons.login_rounded),
              label: Text(loginBusy ? 'Verifying…' : 'Log in with browser'),
            ),
            const SizedBox(height: 12),
            const Divider(),
            const SizedBox(height: 4),
            Text(
              'Method 2 — Manual import',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 6),
          ] else ...[
            Text(
              'Sign in from a browser',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 6),
            Text(
              'Sign in at music.youtube.com in a browser, then import its '
              'cookie below.',
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ],
          // The browser is part of the flow only where the app can read
          // its session: the desktop scans the local cookie store, while a
          // phone's browser keeps its cookies to itself.
          if (desktopHost) ...[
            M3EButton.icon(
              style: M3EButtonStyle.outlined,
              onPressed: loginBusy ? null : Haptics.tapThen(_openSystemBrowser),
              icon: const Icon(Icons.open_in_new_rounded),
              label: const Text('Open YouTube Music in your browser'),
            ),
            const SizedBox(height: 8),
          ],
          Text(
            // The DevTools recipe needs a desktop browser: a phone's has no
            // request inspector, so a phone is told to read the cookie off a
            // computer instead.
            desktopHost
                ? '1. In your browser, open music.youtube.com while logged in.\n'
                      '2. Open DevTools (F12) → Network tab, then play any song.\n'
                      '3. Click any youtubei/v1/ request → Headers → view '
                      'source → copy the whole Cookie value.'
                : '1. On a computer, open music.youtube.com in a browser '
                      'and sign in.\n'
                      '2. Open DevTools (F12) → Network, then play any song.\n'
                      '3. Copy the whole Cookie header from a youtubei/v1 '
                      'request and paste it below.',
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _cookie,
            decoration: const InputDecoration(
              labelText: 'Cookie header value',
              border: OutlineInputBorder(),
            ),
            maxLines: 3,
            minLines: 1,
          ),
          if (loginDetail != null) ...[
            const SizedBox(height: 8),
            Text(
              loginDetail,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
          const SizedBox(height: 8),
          M3EFilledButton(
            onPressed: loginBusy
                ? null
                : Haptics.tapThen(() => state.login(_cookie.text)),
            child: Text(loginBusy ? 'Verifying…' : 'Sign in'),
          ),
        ],
      ],
    );
  }

  @override
  void dispose() {
    _cookie.dispose();
    super.dispose();
  }
}

/// Runs the first-run setup again.
class _OnboardingCard extends ConsumerWidget {
  const _OnboardingCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.read(appStateProvider.notifier);
    final scheme = Theme.of(context).colorScheme;

    return Column(
      // Stretch so the trailing-aligned action button reaches the card's
      // right edge instead of hugging the widest text.
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('First-run setup', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 6),
        Text(
          'Re-run the welcome, sign-in and theme setup wizard.',
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: scheme.onSurfaceVariant),
        ),
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerRight,
          child: M3EButton.icon(
            style: M3EButtonStyle.outlined,
            onPressed: Haptics.tapThen(state.restartOnboarding),
            icon: const Icon(Icons.replay_rounded),
            label: const Text('Run the setup again'),
          ),
        ),
      ],
    );
  }
}

/// Small coloured status badge for a sign-in method.
class _AuthStatus extends StatelessWidget {
  const _AuthStatus({
    required this.connected,
    required this.label,
    this.expired = false,
  });

  final bool connected;
  final String label;
  final bool expired;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = connected
        ? scheme.primary
        : expired
        ? scheme.error
        : scheme.onSurfaceVariant;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: const BorderRadius.all(Radius.circular(999)),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(color: color),
      ),
    );
  }
}

/// Last.fm account card in Settings → Accounts: connection status,
/// browser-approval login, sign-out and optional custom API keys.
class _LastFmAccountCard extends ConsumerWidget {
  const _LastFmAccountCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final service = ref.watch(lastfmServiceProvider);
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;

    return ListenableBuilder(
      listenable: service,
      builder: (context, _) {
        final config = ref.read(appStateProvider.notifier).config;
        final status = service.status;
        final hasSession = config.lastfmSessionKey.trim().isNotEmpty;
        final username = config.lastfmUsername.trim();
        final signedIn = hasSession || status.startsWith('signed in as');

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Last.fm', style: text.titleMedium),
                      const SizedBox(height: 2),
                      Text(
                        signedIn
                            ? (username.isNotEmpty
                                  ? 'Signed in as $username'
                                  : 'Signed in')
                            : 'Sign in to scrobble your plays to Last.fm.',
                        style: text.bodySmall?.copyWith(
                          color: status.startsWith('error')
                              ? scheme.error
                              : scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.settings_rounded),
                  tooltip: 'Advanced settings',
                  onPressed: () {
                    unawaited(
                      showHapticDialog<void>(
                        context: context,
                        builder: (context) => const _LastFmKeysDialog(),
                      ),
                    );
                  },
                ),
                _AuthStatus(
                  connected: signedIn,
                  label: signedIn ? 'Connected' : 'Not connected',
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (signedIn)
              Align(
                alignment: Alignment.centerRight,
                child: M3ETextButton(
                  onPressed: Haptics.tapThen(service.logout),
                  child: const Text('Sign out'),
                ),
              )
            else
              const LastFmAuthActions(),
          ],
        );
      },
    );
  }
}

/// Last.fm scrobbling toggle in Settings → Connections.
class _LastFmScrobbleRow extends ConsumerStatefulWidget {
  const _LastFmScrobbleRow();

  @override
  ConsumerState<_LastFmScrobbleRow> createState() => _LastFmScrobbleRowState();
}

class _LastFmScrobbleRowState extends ConsumerState<_LastFmScrobbleRow> {
  late bool _enabled;
  bool _enabledLoaded = false;

  void _save({bool? enabled}) {
    final config = ref.read(appStateProvider.notifier).config;
    if (enabled != null) {
      _enabled = enabled;
      config.lastfmEnabled = enabled;
    }
    ref.read(lastfmServiceProvider).refreshStatus();
    setState(() {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_enabledLoaded) {
      _enabled = ref.read(appStateProvider.notifier).config.lastfmEnabled;
      _enabledLoaded = true;
    }
  }

  @override
  Widget build(BuildContext context) {
    final service = ref.watch(lastfmServiceProvider);

    return ListenableBuilder(
      listenable: service,
      builder: (context, _) {
        final status = service.status;
        final scheme = Theme.of(context).colorScheme;

        return _ToggleRow(
          title: 'Scrobble to Last.fm',
          subtitle: 'Status: $status',
          subtitleColor: status.startsWith('error') ? scheme.error : null,
          value: _enabled,
          onChanged: (v) => _save(enabled: v),
        );
      },
    );
  }
}

/// Custom Last.fm API key/secret, kept behind the card's cog. Empty
/// means the built-in shared credentials; saving different values
/// signs out the previous application's session.
class _LastFmKeysDialog extends ConsumerStatefulWidget {
  const _LastFmKeysDialog();

  @override
  ConsumerState<_LastFmKeysDialog> createState() => _LastFmKeysDialogState();
}

class _LastFmKeysDialogState extends ConsumerState<_LastFmKeysDialog> {
  late TextEditingController _apiKey;
  late TextEditingController _secret;
  bool _ready = false;

  void _save({String? apiKey, String? secret}) {
    final config = ref.read(appStateProvider.notifier).config;
    final lastfm = ref.read(lastfmServiceProvider);
    final nextKey = apiKey ?? _apiKey.text;
    final nextSecret = secret ?? _secret.text;
    if (nextKey.trim() != config.lastfmApiKey ||
        nextSecret.trim() != config.lastfmSecret) {
      lastfm.logout();
    }
    config.lastfmApiKey = nextKey.trim();
    config.lastfmSecret = nextSecret.trim();
    lastfm.refreshStatus();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_ready) return;
    final config = ref.read(appStateProvider.notifier).config;
    _apiKey = TextEditingController(text: config.lastfmApiKey);
    _secret = TextEditingController(text: config.lastfmSecret);
    _ready = true;
  }

  @override
  Widget build(BuildContext context) {
    return _SettingsModal(
      title: 'Last.fm API credentials',
      children: [
        TextField(
          controller: _apiKey,
          decoration: const InputDecoration(
            labelText: 'Last.fm API key',
            helperText: 'Empty means the built-in shared key',
            border: OutlineInputBorder(),
          ),
          onChanged: (v) => _save(apiKey: v),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _secret,
          decoration: const InputDecoration(
            labelText: 'Last.fm shared secret',
            helperText: 'Empty means the built-in shared secret',
            border: OutlineInputBorder(),
          ),
          obscureText: true,
          onChanged: (v) => _save(secret: v),
        ),
      ],
    );
  }

  @override
  void dispose() {
    _apiKey.dispose();
    _secret.dispose();
    super.dispose();
  }
}

/// ListenBrainz account card in Settings → Accounts: token management and
/// status badge.
class _ListenBrainzAccountCard extends ConsumerStatefulWidget {
  const _ListenBrainzAccountCard();

  @override
  ConsumerState<_ListenBrainzAccountCard> createState() =>
      _ListenBrainzAccountCardState();
}

class _ListenBrainzAccountCardState
    extends ConsumerState<_ListenBrainzAccountCard> {
  ListenBrainzService? _watched;

  ListenBrainzService? _service() {
    try {
      return ref.read(listenBrainzServiceProvider);
    } on Object catch (_) {
      return null;
    }
  }

  void _onServiceChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final service = _service();
    if (identical(service, _watched)) return;
    _watched?.removeListener(_onServiceChanged);
    _watched = service;
    _watched?.addListener(_onServiceChanged);
  }

  @override
  Widget build(BuildContext context) {
    final config = ref.read(appStateProvider.notifier).config;
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final hasToken = config.listenbrainzToken.trim().isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('ListenBrainz', style: text.titleMedium),
                  const SizedBox(height: 2),
                  Text(
                    hasToken
                        ? 'User token saved in your secret store.'
                        : 'Add your user token from listenbrainz.org/settings.',
                    style: text.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            _AuthStatus(
              connected: hasToken,
              label: hasToken ? 'Connected' : 'Not connected',
            ),
          ],
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.end,
          children: [
            M3EFilledButton.tonal(
              onPressed: Haptics.tapThen(() {
                unawaited(
                  showHapticDialog<void>(
                    context: context,
                    builder: (context) => const _ListenBrainzTokenDialog(),
                  ).then((_) {
                    if (mounted) setState(() {});
                  }),
                );
              }),
              child: Text(hasToken ? 'Edit token' : 'Add token'),
            ),
            if (hasToken)
              M3ETextButton(
                onPressed: Haptics.tapThen(() {
                  ref.read(appStateProvider.notifier).config.listenbrainzToken =
                      '';
                  _service()?.logout();
                  setState(() {});
                }),
                child: const Text('Remove'),
              ),
          ],
        ),
      ],
    );
  }

  @override
  void dispose() {
    _watched?.removeListener(_onServiceChanged);
    super.dispose();
  }
}

/// ListenBrainz scrobbling toggle in Settings → Connections.
class _ListenBrainzScrobbleRow extends ConsumerStatefulWidget {
  const _ListenBrainzScrobbleRow();

  @override
  ConsumerState<_ListenBrainzScrobbleRow> createState() =>
      _ListenBrainzScrobbleRowState();
}

class _ListenBrainzScrobbleRowState
    extends ConsumerState<_ListenBrainzScrobbleRow> {
  late bool _enabled;
  bool _enabledLoaded = false;
  ListenBrainzService? _watched;

  void _save({bool? enabled}) {
    final config = ref.read(appStateProvider.notifier).config;
    if (enabled != null) {
      _enabled = enabled;
      config.listenbrainzEnabled = enabled;
    }
    _service()?.refreshStatus();
    setState(() {});
  }

  ListenBrainzService? _service() {
    try {
      return ref.read(listenBrainzServiceProvider);
    } on Object catch (_) {
      return null;
    }
  }

  void _onServiceChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_enabledLoaded) {
      _enabled = ref.read(appStateProvider.notifier).config.listenbrainzEnabled;
      _enabledLoaded = true;
    }
    final service = _service();
    if (identical(service, _watched)) return;
    _watched?.removeListener(_onServiceChanged);
    _watched = service;
    _watched?.addListener(_onServiceChanged);
  }

  @override
  Widget build(BuildContext context) {
    final config = ref.read(appStateProvider.notifier).config;
    final scheme = Theme.of(context).colorScheme;
    final hasToken = config.listenbrainzToken.trim().isNotEmpty;
    final status = !config.listenbrainzEnabled
        ? 'disabled'
        : hasToken
        ? 'token set'
        : 'token needed (add in Accounts)';

    return _ToggleRow(
      title: 'Scrobble to ListenBrainz',
      subtitle: 'Status: $status',
      subtitleColor: status.startsWith('token needed') ? scheme.error : null,
      value: _enabled,
      onChanged: (v) => _save(enabled: v),
    );
  }

  @override
  void dispose() {
    _watched?.removeListener(_onServiceChanged);
    super.dispose();
  }
}

/// ListenBrainz user token, kept behind the card's cog. The token lives
/// in the secret store, not in `config.properties`.
class _ListenBrainzTokenDialog extends ConsumerStatefulWidget {
  const _ListenBrainzTokenDialog();

  @override
  ConsumerState<_ListenBrainzTokenDialog> createState() =>
      _ListenBrainzTokenDialogState();
}

class _ListenBrainzTokenDialogState
    extends ConsumerState<_ListenBrainzTokenDialog> {
  late final TextEditingController _token;

  @override
  void initState() {
    super.initState();
    final config = ref.read(appStateProvider.notifier).config;
    _token = TextEditingController(text: config.listenbrainzToken);
  }

  void _save(String value) {
    final config = ref.read(appStateProvider.notifier).config;
    config.listenbrainzToken = value.trim();
    try {
      ref.read(listenBrainzServiceProvider).refreshStatus();
    } on Object catch (_) {
      // Sandbox settings without the service: the config write is enough.
    }
  }

  @override
  Widget build(BuildContext context) {
    return _SettingsModal(
      title: 'ListenBrainz token',
      children: [
        TextField(
          controller: _token,
          obscureText: true,
          decoration: const InputDecoration(
            labelText: 'User token',
            helperText: 'From listenbrainz.org/settings',
            border: OutlineInputBorder(),
          ),
          onChanged: _save,
        ),
      ],
    );
  }

  @override
  void dispose() {
    _token.dispose();
    super.dispose();
  }
}

/// App updates card: current version, a manual check button, and an
/// install button when a newer release is available on GitHub.
///
/// The whole update flow lives in [AppState], so the startup check that
/// raised the banner is the same one this card shows: opening Settings
/// from the banner already lands on the available version instead of
/// asking for another scan.
class _AppUpdatesCard extends ConsumerWidget {
  const _AppUpdatesCard();

  /// Current short version (e.g. "0.4.1").
  String get _currentVersion => appVersion.split('+').first;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final state = ref.read(appStateProvider.notifier);
    final snapshot = ref.watch(
      updatesStateProvider.select(
        (s) => (
          info: s.info,
          checking: s.checking,
          checked: s.checked,
          applying: s.applying,
          applied: s.applied,
          failed: s.failed,
        ),
      ),
    );
    final info = snapshot.info;
    final checking = snapshot.checking;
    final checked = snapshot.checked;
    final applying = snapshot.applying;
    final applied = snapshot.applied;
    final failed = snapshot.failed;
    final canInstall = state.canInstallUpdates;
    final inPlace = state.canInstallUpdatesInPlace;
    final busy = checking || applying;
    final bodyStyle = Theme.of(context).textTheme.bodySmall
        ?.copyWith(color: scheme.onSurfaceVariant);

    return Column(
      // Stretch so the trailing-aligned action buttons reach the card's
      // right edge instead of hugging the widest text.
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Current version', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 2),
        Text(_currentVersion, style: bodyStyle),
        const SizedBox(height: 12),
        if (!canInstall) ...[
          // A build run from the SDK has no AppImage to replace, so
          // "install" would be a dead button: the release page is the flow.
          Text(
            'This build cannot replace its own binary, so updates are '
            'installed from the release page.',
            style: bodyStyle,
          ),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerRight,
            child: M3EOutlinedButton.icon(
              onPressed: Haptics.tapThen(
                () => unawaited(state.openReleasesPage()),
              ),
              icon: const Icon(Icons.open_in_new_rounded),
              label: const Text('Open the download page'),
            ),
          ),
        ] else ...[
          Row(
            children: [
              Expanded(
                child: M3EOutlinedButton.icon(
                  onPressed: busy
                      ? null
                      : Haptics.tapThen(
                          () => unawaited(
                            state.checkForUpdates(force: true),
                          ),
                        ),
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('Check for updates'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (checking || applying)
            const LinearProgressIndicator()
          else if (applied)
            Text(
              inPlace
                  ? 'Update installed. Restart NixieTube to use the new version.'
                  : 'Update downloaded. Confirm the installation in Android.',
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: scheme.primary),
            )
          else if (failed)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  inPlace
                      ? 'The update could not be installed. Download the new '
                            'AppImage from the release page instead.'
                      : 'The update could not be opened. Allow NixieTube to '
                            'install apps in Android settings, then try again.',
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(color: scheme.error),
                ),
                if (!inPlace) ...[
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerRight,
                    child: M3EOutlinedButton.icon(
                      onPressed: Haptics.tapThen(
                        () => unawaited(state.openReleasesPage()),
                      ),
                      icon: const Icon(Icons.open_in_new_rounded),
                      label: const Text('Open the download page'),
                    ),
                  ),
                ],
              ],
            )
          else if (info != null)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Version ${info.version} is available.', style: bodyStyle),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerRight,
                  child: M3EFilledButton.icon(
                    onPressed: Haptics.tapThen(
                      () => unawaited(state.applyUpdate()),
                    ),
                    icon: const Icon(Icons.download_rounded),
                    label: const Text('Install update'),
                  ),
                ),
              ],
            )
          else if (checked)
            Text(
              'No updates available — you are on the latest version.',
              style: bodyStyle,
            ),
        ],
      ],
    );
  }
}

/// The short version from a label like "0.4.1+123" or just "0.3.1".
String _shortVersion(String label) {
  final parts = label.split('+');

  return parts.first;
}

/// The build number from a label like "0.4.1+123", or "unknown" when absent.
String _buildNumber(String label) {
  final parts = label.split('+');

  return parts.length > 1 ? parts[1] : 'unknown';
}

/// Pause-hide timeout: 5, 10 or 15 minutes.
class _DiscordPauseHidePicker extends ConsumerWidget {
  const _DiscordPauseHidePicker({required this.config});

  static const _options = [5, 10, 15];

  final SysConfig config;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final discord = ref.watch(discordServiceProvider);
    final scheme = Theme.of(context).colorScheme;

    return ListenableBuilder(
      listenable: discord,
      builder: (context, _) => M3EToggleButtonGroup(
        type: M3EButtonGroupType.connected,
        semanticLabel: 'Discord pause hide timeout',
        selectedIndex: _options.indexOf(discord.pauseHideAfter.inMinutes),
        onSelectedIndexChanged: Haptics.selectIndexThen((i) {
          if (i == null) return;
          final minutes = _options[i];
          config.set('discord.pauseHideMinutes', '$minutes');
          discord.setPauseHideMinutes(minutes);
        }),
        actions: [
          for (final m in _options)
            M3EToggleButtonGroupAction(label: Text('$m min')),
        ],
        decoration: toggleButtonGroupDecoration(scheme),
      ),
    );
  }
}
