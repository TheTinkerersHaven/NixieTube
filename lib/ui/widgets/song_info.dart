import 'dart:async' show unawaited;

import 'package:flutter/widgets.dart' as fm;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:m3e_core/m3e_core.dart' show M3ELoadingIndicator;
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/sys/facts.dart';
import 'package:nixietube/sys/haptics.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/format.dart';
import 'package:nixietube/ui/state/app_state_provider.dart';
import 'package:nixietube/ui/state/player_providers.dart';
import 'package:nixietube/ui/state/service_providers.dart';
import 'package:silky_scroll/silky_scroll.dart';

/// Shared geometry and surface alphas for the M3 Expressive info layouts.
const double infoHeroRadius = 24;

/// Corner radius for grouped info cards.
const double infoSectionRadius = 20;

/// Corner radius for quick-stat tiles.
const double infoStatTileRadius = 16;

/// Vertical spacing between info cards/sections.
const double infoSectionGap = 12;

/// Horizontal spacing between quick-stat tiles.
const double infoStatGap = 8;

/// Fallback text shown when a numeric or text stat is unavailable.
const String infoMissingValueDash = '—';

/// Default size for loading indicators inside info views.
const double infoLoadingIndicatorSize = 32;

const double _cardPadH = 18;
const double _cardPadV = 16;
const double _cardSurfaceAlpha = 0.42;
const double _cardBorderAlpha = 0.16;
const double _dividerAlpha = 0.22;
const double _chipSurfaceAlpha = 0.55;
const double _aboutLineHeight = 1.55;
const double _aboutTextAlpha = 0.9;
const double _sourcePillPadH = 10;
const double _sourcePillPadV = 3;
const double _detailRowPadV = 12;
const double _detailIconSize = 18;
const double _statIconSize = 16;
const double _explicitIconSize = 16;
const double _albumIconSize = 15;
const double _msPerSecond = 1000;

/// Song info view for one track: an identity hero card, a compact quick-stats
/// strip (duration, likes, plays), genre chips, release details, and an
/// editorial biography card filled in from keyless metadata sources.
///
/// Missing year and like count values are fetched on first build, and track
/// updates enrich the displayed values in place without resetting layout.
class SongInfoView extends ConsumerStatefulWidget {
  /// Creates the view for a track, drawn with `theme` when the host wants it
  /// to differ from the ambient theme.
  const SongInfoView({
    super.key,
    required this.track,
    this.theme,
    this.onNavigate,
    this.showIdentity = true,
    this.scrollable = true,
  });

  /// The track whose details are shown.
  final Track track;

  /// The theme the rows are drawn with, or the inherited theme when null.
  final ThemeData? theme;

  /// Called just before the view opens an artist or album. Hosts that
  /// show this in a dialog or a bottom sheet dismiss themselves here.
  final VoidCallback? onNavigate;

  /// Whether to show the Title/Artists/Album hero card at the top. The song
  /// card shows them in its header and passes false so they aren't repeated.
  final bool showIdentity;

  /// Whether the sections scroll in their own list. The song card puts the
  /// header and these sections in one scroll view, so it passes false.
  final bool scrollable;

  @override
  ConsumerState<SongInfoView> createState() => _SongInfoViewState();
}

class _SongInfoViewState extends ConsumerState<SongInfoView> {
  late Track _track;
  int? _likeCount;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _track = widget.track;
    _likeCount = widget.track.likeCount >= 0 ? widget.track.likeCount : null;
    unawaited(_loadMissing());
  }

  /// Fills the year and like count a list row can lack.
  Future<void> _loadMissing() async {
    final missingYear = _track.album?.year.trim().isEmpty ?? true;
    if (!missingYear && _likeCount != null) return;
    final generation = ++_generation;
    final state = ref.read(appStateProvider.notifier);
    final result = await state.resolveSongInfo(_track);
    if (!mounted || generation != _generation) return;
    setState(() {
      _track = result.track;
      final likes = result.likeCount;
      if (likes != null && likes >= 0) _likeCount = likes;
    });
  }

  @override
  void didUpdateWidget(covariant SongInfoView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.track.videoId != widget.track.videoId) {
      _track = widget.track;
      _likeCount = widget.track.likeCount >= 0 ? widget.track.likeCount : null;
      unawaited(_loadMissing());
    } else if (oldWidget.track != widget.track) {
      final incoming = widget.track;
      final currentYear = _track.album?.year.trim() ?? '';
      final incomingYear = incoming.album?.year.trim() ?? '';
      if ((_track.album == null && incoming.album != null) ||
          (currentYear.isEmpty && incomingYear.isNotEmpty)) {
        _track = _track.copyWith(album: incoming.album);
      }
      if (_likeCount == null && incoming.likeCount >= 0) {
        _likeCount = incoming.likeCount;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final track = _track;
    final appState = ref.read(appStateProvider.notifier);
    final snapshot = ref.watch(
      playerStateProvider.select(
        (state) => (
          currentVideoId: state.current?.videoId,
          durationMs: state.durationMs,
        ),
      ),
    );
    final underlineLinks = ref.watch(
      configStateProvider.select((c) => c.underlineLinks),
    );
    final durationMs = snapshot.currentVideoId == track.videoId
        ? snapshot.durationMs
        : 0;
    final shownMs = durationMs > 0
        ? durationMs
        : (track.durationSec > 0
              ? (track.durationSec * _msPerSecond).round()
              : 0);
    final linkDecoration = underlineLinks
        ? TextDecoration.underline
        : TextDecoration.none;
    final theme = widget.theme ?? Theme.of(context);
    final likesText = compactCount(_likeCount ?? track.likeCount);

    final sections = <Widget>[
      if (widget.showIdentity) ...[
        _HeroIdentityCard(
          track: track,
          theme: theme,
          linkDecoration: linkDecoration,
          onOpenArtist: (artist) {
            widget.onNavigate?.call();
            appState.closeNow();
            unawaited(appState.openArtist(artist, track));
          },
          onOpenAlbum: (album) {
            widget.onNavigate?.call();
            appState.closeNow();
            unawaited(appState.openAlbum(track, album));
          },
        ),
        const SizedBox(height: infoSectionGap),
      ],
      _SongFactsSection(
        key: ValueKey(track.videoId),
        track: track,
        theme: theme,
        durationText: shownMs > 0 ? formatClock(shownMs) : infoMissingValueDash,
        likesText: likesText.isEmpty ? infoMissingValueDash : likesText,
        showReleaseIdentity: !widget.showIdentity,
      ),
    ];

    return fm.SelectableRegion(
      selectionControls: emptyTextSelectionControls,
      child: widget.scrollable
          ? SilkyListView(
              scrollSpeed: 1.5,
              silkyScrollDuration: const Duration(milliseconds: 700),
              animationCurve: Curves.easeOutQuart,
              padding: const EdgeInsets.fromLTRB(4, 6, 4, 16),
              children: sections,
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: sections,
            ),
    );
  }
}

/// Shared rounded tonal container for Info sections.
class InfoCard extends StatelessWidget {
  /// Wraps [child] in the shared M3E tonal card chrome.
  const InfoCard({
    super.key,
    required this.theme,
    required this.child,
    this.radius = infoSectionRadius,
    this.padding = const EdgeInsets.symmetric(
      horizontal: _cardPadH,
      vertical: _cardPadV,
    ),
  });

  /// Theme used to resolve container and outline colors.
  final ThemeData theme;

  /// Content laid out inside the card.
  final Widget child;

  /// Corner radius of the card.
  final double radius;

  /// Inner padding around [child].
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final scheme = theme.colorScheme;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh.withValues(alpha: _cardSurfaceAlpha),
        borderRadius: BorderRadius.all(Radius.circular(radius)),
        border: Border.all(
          color: scheme.outlineVariant.withValues(alpha: _cardBorderAlpha),
        ),
      ),
      child: Padding(padding: padding, child: child),
    );
  }
}

/// Top card displaying the track title, explicit marker, wrapped clickable
/// artist links, and release/album metadata.
class _HeroIdentityCard extends StatelessWidget {
  const _HeroIdentityCard({
    required this.track,
    required this.theme,
    required this.linkDecoration,
    required this.onOpenArtist,
    required this.onOpenAlbum,
  });

  final Track track;
  final ThemeData theme;
  final TextDecoration linkDecoration;
  final ValueChanged<ArtistRef> onOpenArtist;
  final ValueChanged<AlbumRef> onOpenAlbum;

  @override
  Widget build(BuildContext context) {
    final scheme = theme.colorScheme;
    final album = track.album;
    final year = album?.year.trim() ?? '';

    return InfoCard(
      theme: theme,
      radius: infoHeroRadius,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  track.title,
                  style: theme.textTheme.titleLarge?.copyWith(
                    color: scheme.onSurface,
                    fontWeight: FontWeight.w700,
                    height: 1.2,
                  ),
                ),
              ),
              if (track.explicit) ...[
                const SizedBox(width: 8),
                SelectionContainer.disabled(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Icon(
                      Icons.explicit_rounded,
                      size: _explicitIconSize,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ],
          ),
          if (track.artists.isNotEmpty) ...[
            const SizedBox(height: 6),
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (var i = 0; i < track.artists.length; i++) ...[
                  GestureDetector(
                    onTap: Haptics.tapThen(
                      () => onOpenArtist(track.artists[i]),
                    ),
                    child: Text(
                      track.artists[i].name,
                      style: theme.textTheme.bodyLarge?.copyWith(
                        color: scheme.primary,
                        fontWeight: FontWeight.w500,
                        decoration: linkDecoration,
                      ),
                    ),
                  ),
                  if (i != track.artists.length - 1)
                    SelectionContainer.disabled(
                      child: Text(
                        ', ',
                        style: theme.textTheme.bodyLarge?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                ],
              ],
            ),
          ],
          if (album != null && album.name.trim().isNotEmpty) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                SelectionContainer.disabled(
                  child: Icon(
                    Icons.album_outlined,
                    size: _albumIconSize,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: album.browseId != null
                      ? GestureDetector(
                          onTap: Haptics.tapThen(() => onOpenAlbum(album)),
                          child: Text(
                            album.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: scheme.primary,
                              decoration: linkDecoration,
                            ),
                          ),
                        )
                      : Text(
                          album.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                ),
                if (year.isNotEmpty) ...[
                  SelectionContainer.disabled(
                    child: Text(
                      '  ·  $year',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// Compact 3-tile row for Duration, Likes, and Plays.
class _QuickStatsStrip extends StatelessWidget {
  const _QuickStatsStrip({
    required this.theme,
    required this.durationText,
    required this.likesText,
    required this.playsText,
  });

  final ThemeData theme;
  final String durationText;
  final String likesText;
  final String playsText;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: InfoStatTile(
            theme: theme,
            icon: Icons.schedule_rounded,
            label: 'Duration',
            value: durationText,
          ),
        ),
        const SizedBox(width: infoStatGap),
        Expanded(
          child: InfoStatTile(
            theme: theme,
            icon: Icons.thumb_up_outlined,
            label: 'Likes',
            value: likesText,
          ),
        ),
        const SizedBox(width: infoStatGap),
        Expanded(
          child: InfoStatTile(
            theme: theme,
            icon: Icons.play_arrow_rounded,
            label: 'Plays',
            value: playsText,
          ),
        ),
      ],
    );
  }
}

/// One rounded tonal stat tile used across song and album info strips.
class InfoStatTile extends StatelessWidget {
  /// Creates a stat tile with [icon], [label], and tabular [value].
  const InfoStatTile({
    super.key,
    required this.theme,
    required this.icon,
    required this.label,
    required this.value,
  });

  /// Theme used to resolve surface and typography styles.
  final ThemeData theme;

  /// Leading muted icon for the stat.
  final IconData icon;

  /// Short metric label shown beside [icon].
  final String label;

  /// Metric value displayed in tabular figures.
  final String value;

  @override
  Widget build(BuildContext context) {
    final scheme = theme.colorScheme;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh.withValues(alpha: _cardSurfaceAlpha),
        borderRadius: const BorderRadius.all(
          Radius.circular(infoStatTileRadius),
        ),
        border: Border.all(
          color: scheme.outlineVariant.withValues(alpha: _cardBorderAlpha),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SelectionContainer.disabled(
              child: Row(
                children: [
                  Icon(
                    icon,
                    size: _statIconSize,
                    color: scheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 5),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleMedium?.copyWith(
                color: scheme.onSurface,
                fontWeight: FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One key/value detail line inside [InfoDetailsCard].
typedef InfoDetailEntry = ({IconData icon, String label, String value});

/// One track's assembled info: the keyless facts and the YTM play count.
typedef _SongInfo = ({TrackFacts facts, String plays});

/// Renders the quick-stats strip immediately (with duration and likes) and
/// fills in plays, genres, release details, and biography as metadata resolves.
class _SongFactsSection extends ConsumerStatefulWidget {
  const _SongFactsSection({
    super.key,
    required this.track,
    required this.theme,
    required this.durationText,
    required this.likesText,
    required this.showReleaseIdentity,
  });

  final Track track;
  final ThemeData theme;
  final String durationText;
  final String likesText;
  final bool showReleaseIdentity;

  @override
  ConsumerState<_SongFactsSection> createState() => _SongFactsSectionState();
}

class _SongFactsSectionState extends ConsumerState<_SongFactsSection> {
  _SongInfo? _cached;
  Future<_SongInfo>? _future;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    final FactsService facts;
    final AppState state;
    try {
      facts = ref.read(factsServiceProvider);
      state = ref.read(appStateProvider.notifier);
    } on Object catch (_) {
      _cached = null;
      _future = null;

      return;
    }
    final views = playsLabel(widget.track.views);
    final cachedPlayCount = views.isEmpty
        ? state.ytmPlayCount(widget.track.videoId)
        : null;
    final syncPlays = views.isNotEmpty
        ? views
        : (cachedPlayCount != null && cachedPlayCount > 0
              ? compactCount(cachedPlayCount)
              : null);
    final cachedFacts = facts.cachedTrackFacts(widget.track);
    if (syncPlays != null && cachedFacts != null) {
      _cached = (facts: cachedFacts, plays: syncPlays);
      _future = null;

      return;
    }
    _cached = null;
    final plays = syncPlays != null
        ? Future<String>.value(syncPlays)
        : state
              .fetchYtmPlayCount(widget.track.videoId)
              .then((n) => n > 0 ? compactCount(n) : '');
    final factsFuture = cachedFacts != null
        ? Future<TrackFacts>.value(cachedFacts)
        : facts.trackFacts(widget.track);
    _future = _start(factsFuture, plays);
  }

  Future<_SongInfo> _start(
    Future<TrackFacts> facts,
    Future<String> plays,
  ) async {
    final resolved = await facts;

    return (facts: resolved, plays: await plays);
  }

  List<InfoDetailEntry> _buildDetails(TrackFacts facts) {
    final details = <InfoDetailEntry>[];
    final album = widget.track.album;
    if (widget.showReleaseIdentity &&
        album != null &&
        album.name.trim().isNotEmpty) {
      details.add((
        icon: Icons.album_outlined,
        label: album.kind?.label ?? 'Album',
        value: album.name,
      ));
    } else if (album == null && facts.album.isNotEmpty) {
      details.add((
        icon: Icons.album_outlined,
        label: 'Album (${facts.releaseSource.label})',
        value: facts.album,
      ));
    }
    if (facts.released.isNotEmpty) {
      details.add((
        icon: Icons.calendar_today_rounded,
        label: 'Released',
        value: formatReleaseDate(facts.released),
      ));
    } else if (album != null &&
        album.year.trim().isNotEmpty &&
        widget.showReleaseIdentity) {
      details.add((
        icon: Icons.calendar_today_rounded,
        label: 'Year',
        value: album.year.trim(),
      ));
    }
    if (facts.label.isNotEmpty) {
      details.add((
        icon: Icons.business_outlined,
        label: 'Label',
        value: facts.label,
      ));
    }

    return details;
  }

  @override
  Widget build(BuildContext context) {
    final future = _future;
    final cached = _cached;
    final theme = widget.theme;
    final scheme = theme.colorScheme;

    if (future == null && cached == null) {
      return _QuickStatsStrip(
        theme: theme,
        durationText: widget.durationText,
        likesText: widget.likesText,
        playsText: infoMissingValueDash,
      );
    }

    return FutureBuilder<_SongInfo>(
      initialData: cached,
      future: future,
      builder: (context, snapshot) {
        final waiting =
            snapshot.connectionState == ConnectionState.waiting &&
            !snapshot.hasData;
        final (:facts, :plays) =
            snapshot.data ?? (facts: const TrackFacts(), plays: '');
        final details = _buildDetails(facts);

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _QuickStatsStrip(
              theme: theme,
              durationText: widget.durationText,
              likesText: widget.likesText,
              playsText: plays.isEmpty ? infoMissingValueDash : plays,
            ),
            if (waiting) ...[
              const SizedBox(height: infoSectionGap),
              Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: M3ELoadingIndicator(
                    constraints: const BoxConstraints.tightFor(
                      width: infoLoadingIndicatorSize,
                      height: infoLoadingIndicatorSize,
                    ),
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ] else ...[
              if (facts.genres.isNotEmpty) ...[
                const SizedBox(height: infoSectionGap),
                InfoGenreChips(theme: theme, genres: facts.genres),
              ],
              if (details.isNotEmpty) ...[
                const SizedBox(height: infoSectionGap),
                InfoDetailsCard(theme: theme, entries: details),
              ],
              if (facts.about.isNotEmpty) ...[
                const SizedBox(height: infoSectionGap),
                InfoAboutCard(
                  theme: theme,
                  sourceLabel: facts.aboutSource.label,
                  text: facts.about,
                ),
              ],
            ],
          ],
        );
      },
    );
  }
}

/// Horizontal wrap of rounded tonal genre chips.
class InfoGenreChips extends StatelessWidget {
  /// Renders [genres] as stadium tonal pills.
  const InfoGenreChips({super.key, required this.theme, required this.genres});

  /// Theme used to resolve chip container and text colors.
  final ThemeData theme;

  /// Genre labels to render.
  final List<String> genres;

  @override
  Widget build(BuildContext context) {
    final scheme = theme.colorScheme;

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final genre in genres)
          DecoratedBox(
            decoration: BoxDecoration(
              color: scheme.secondaryContainer.withValues(
                alpha: _chipSurfaceAlpha,
              ),
              borderRadius: const BorderRadius.all(Radius.circular(999)),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Text(
                genre,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: scheme.onSecondaryContainer,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Grouped release details card with subtle hairline dividers only between
/// rows.
class InfoDetailsCard extends StatelessWidget {
  /// Creates a grouped details card from [entries].
  const InfoDetailsCard({
    super.key,
    required this.theme,
    required this.entries,
  });

  /// Theme used to resolve card, icon, and text colors.
  final ThemeData theme;

  /// Detail rows to display in order.
  final List<InfoDetailEntry> entries;

  @override
  Widget build(BuildContext context) {
    final scheme = theme.colorScheme;

    return InfoCard(
      theme: theme,
      padding: const EdgeInsets.symmetric(horizontal: _cardPadH, vertical: 4),
      child: Column(
        children: [
          for (var i = 0; i < entries.length; i++) ...[
            Padding(
              padding: const EdgeInsets.symmetric(vertical: _detailRowPadV),
              child: Row(
                children: [
                  SelectionContainer.disabled(
                    child: Icon(
                      entries[i].icon,
                      size: _detailIconSize,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(width: 12),
                  SelectionContainer.disabled(
                    child: Text(
                      entries[i].label,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Text(
                      entries[i].value,
                      textAlign: TextAlign.end,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: scheme.onSurface,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (i != entries.length - 1)
              Divider(
                height: 1,
                color: scheme.outlineVariant.withValues(alpha: _dividerAlpha),
              ),
          ],
        ],
      ),
    );
  }
}

/// Editorial biography/context card with an optional tonal source badge.
class InfoAboutCard extends StatelessWidget {
  /// Creates an About card for [text] with an optional [sourceLabel] pill.
  const InfoAboutCard({
    super.key,
    required this.theme,
    required this.text,
    this.sourceLabel = '',
  });

  /// Theme used to resolve card, badge, and prose colors.
  final ThemeData theme;

  /// Optional metadata source name shown as a pill (hidden when empty).
  final String sourceLabel;

  /// Body text of the About section.
  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = theme.colorScheme;

    return InfoCard(
      theme: theme,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SelectionContainer.disabled(
            child: Row(
              children: [
                Text(
                  'About',
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: scheme.onSurface,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (sourceLabel.isNotEmpty) ...[
                  const Spacer(),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerHighest.withValues(
                        alpha: _chipSurfaceAlpha,
                      ),
                      borderRadius: const BorderRadius.all(
                        Radius.circular(999),
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: _sourcePillPadH,
                        vertical: _sourcePillPadV,
                      ),
                      child: Text(
                        sourceLabel,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 10),
          Text(
            text,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: scheme.onSurface.withValues(alpha: _aboutTextAlpha),
              height: _aboutLineHeight,
            ),
          ),
        ],
      ),
    );
  }
}

/// YTM list rows carry the count as a localized display string ("653M
/// `plays`", "1,234,567 `views`"). When the string looks like a numeric
/// lead token plus one wordless unit token, the unit is dropped;
/// anything else ("No views") is kept verbatim.
String playsLabel(String views) {
  final parts = views.trim().split(RegExp(r'\s+'));
  if (parts.length > 1 &&
      RegExp(r'\d').hasMatch(parts.first) &&
      !RegExp(r'\d').hasMatch(parts.last)) {
    parts.removeLast();
  }

  return parts.join(' ');
}
