// The song card: the song-info panel as a modal, laid out as an album-art
// header, a three-column stats strip (year, duration, listens) and an info
// box for the genres, release details and article the metadata sources
// fill in. It pops up from the bottom as a draggable sheet on a compact
// (phone) layout and opens as a centered dialog on a wide one.

import 'dart:async' show unawaited;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:m3e_core/m3e_core.dart' show M3ELoadingIndicator;
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/sys/facts.dart';
import 'package:nixietube/sys/haptics.dart';
import 'package:nixietube/ui/format.dart';
import 'package:nixietube/ui/state/app_state_provider.dart';
import 'package:nixietube/ui/state/player_providers.dart';
import 'package:nixietube/ui/state/service_providers.dart';
import 'package:nixietube/ui/theme.dart';
import 'package:nixietube/ui/widgets/artwork_image.dart';
import 'package:nixietube/ui/widgets/haptic_dialog.dart';
import 'package:nixietube/ui/widgets/song_info.dart';
import 'package:nixietube/ui/widgets/syncing_indicator.dart';

/// Shows [track]'s song card: a modal bottom sheet on a compact layout and
/// a dialog on a wide one. The modal owns its route, so opening an artist
/// or album from it dismisses the card first.
Future<void> showSongCard(BuildContext context, Track track) {
  final scheme = Theme.of(context).colorScheme;
  if (isCompactLayout(context)) {
    return showHapticSheet<void>(
      context: context,
      isScrollControlled: true,
      // The shell's nav bar and mini player are painted above the nested
      // page navigator, so a sheet pushed there sits behind them. The root
      // navigator puts the sheet over the whole window.
      useRootNavigator: true,
      useSafeArea: true,
      backgroundColor: scheme.surfaceContainerLow,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (_) => LayoutBuilder(
        builder: (_, constraints) {
          return ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: constraints.maxHeight * 0.92,
            ),
            child: _SongCard(track: track, showHandle: true),
          );
        },
      ),
    );
  }

  return showHapticDialog<void>(
    context: context,
    builder: (dialogContext) => Dialog(
      backgroundColor: scheme.surfaceContainerLow,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(24)),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 460,
          maxHeight: MediaQuery.sizeOf(dialogContext).height * 0.86,
        ),
        child: _SongCard(track: track, showHandle: false),
      ),
    ),
  );
}

/// Opacity of the hairlines that separate the stats strip.
const _hairlineAlpha = 0.5;

/// What the card knows beyond the track itself: the metadata facts and
/// the calibrated listen count.
typedef _CardDetails = ({TrackFacts? facts, String plays});

/// The card's content: the identity header, the stats strip and the info
/// box, in one scroll view under an optional drag handle.
class _SongCard extends ConsumerStatefulWidget {
  const _SongCard({required this.track, required this.showHandle});

  final Track track;

  /// Whether to draw the sheet's drag handle. A wide dialog passes false.
  final bool showHandle;

  @override
  ConsumerState<_SongCard> createState() => _SongCardState();
}

class _SongCardState extends ConsumerState<_SongCard> {
  late Track _track;
  int? _likeCount;
  bool _syncingMissing = false;
  int _generation = 0;
  _CardDetails? _cachedDetails;
  Future<_CardDetails>? _details;

  @override
  void initState() {
    super.initState();
    final state = ref.read(appStateProvider.notifier);
    _track = state.withCachedMeta(widget.track);
    _likeCount = _track.likeCount >= 0
        ? _track.likeCount
        : state.songInfoLikeCount(_track.videoId);
    unawaited(_loadMissing());
    _startDetails();
  }

  /// Fills the year and like count a list row can lack. Rows carry only
  /// what the list parsed, while these two fields need a watch-next read
  /// (like count) and the album page (year). A late answer for a track
  /// the user already navigated away from is dropped.
  Future<void> _loadMissing() async {
    final missingYear = _track.album?.year.trim().isEmpty ?? true;
    if (!missingYear && _likeCount != null) return;
    final generation = ++_generation;
    _syncingMissing = true;
    final state = ref.read(appStateProvider.notifier);
    final result = await state.resolveSongInfo(_track);
    if (!mounted || generation != _generation) return;
    setState(() {
      _syncingMissing = false;
      _track = result.track;
      final likes = result.likeCount;
      if (likes != null && likes >= 0) _likeCount = likes;
    });
  }

  /// Starts the facts and listen count together: they come from different
  /// services, and the card shows both at once.
  void _startDetails() {
    FactsService? facts;
    try {
      facts = ref.read(factsServiceProvider);
    } on Object catch (_) {
      facts = null;
    }
    final state = ref.read(appStateProvider.notifier);
    final views = playsLabel(widget.track.views);
    final cachedPlayCount = views.isEmpty
        ? state.ytmPlayCount(widget.track.videoId)
        : null;
    final syncPlays = views.isNotEmpty
        ? views
        : (cachedPlayCount != null && cachedPlayCount > 0
              ? compactCount(cachedPlayCount)
              : null);
    final cachedFacts = facts?.cachedTrackFacts(widget.track);
    if (syncPlays != null && (facts == null || cachedFacts != null)) {
      _cachedDetails = (facts: cachedFacts, plays: syncPlays);
      _details = null;

      return;
    }
    final plays = syncPlays != null
        ? Future<String>.value(syncPlays)
        : state
              .fetchYtmPlayCount(widget.track.videoId)
              .then((n) => n > 0 ? compactCount(n) : '');
    final factsFuture = facts == null
        ? Future<TrackFacts?>.value()
        : cachedFacts != null
        ? Future<TrackFacts?>.value(cachedFacts)
        : facts.trackFacts(widget.track).then<TrackFacts?>((f) => f);
    _details = _collect(factsFuture, plays);
  }

  Future<_CardDetails> _collect(
    Future<TrackFacts?> facts,
    Future<String> plays,
  ) async {
    final resolved = await facts.catchError((_) => null);

    return (facts: resolved, plays: await plays);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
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
        : (track.durationSec > 0 ? track.durationSec * 1000 : 0);
    final linkDecoration = underlineLinks
        ? TextDecoration.underline
        : TextDecoration.none;
    final year = track.album?.year.trim() ?? '';
    final details = _details;
    void close() => Navigator.of(context).pop();

    return KeyedSubtree(
      key: const ValueKey('song-card'),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.showHandle)
            Padding(
              padding: const EdgeInsets.only(top: 12, bottom: 8),
              child: Center(
                child: Container(
                  width: 48,
                  height: 5,
                  decoration: BoxDecoration(
                    color: scheme.onSurfaceVariant.withValues(alpha: 0.45),
                    borderRadius: const BorderRadius.all(
                      Radius.circular(99),
                    ),
                  ),
                ),
              ),
            ),
          Flexible(
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(
                20,
                widget.showHandle ? 4 : 20,
                20,
                24,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      ArtworkImage(
                        track.displayArtwork,
                        size: 92,
                        radius: 16,
                        iconSize: 36,
                        squareCoverKey: track.videoId,
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              track.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.headlineSmall?.copyWith(
                                color: scheme.onSurface,
                                fontWeight: FontWeight.w800,
                                height: 1.15,
                              ),
                            ),
                            const SizedBox(height: 4),
                            if (track.artists.isEmpty)
                              Text(
                                'Unknown artist',
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                  fontWeight: FontWeight.w600,
                                ),
                              )
                            else
                              Wrap(
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  for (
                                    var i = 0;
                                    i < track.artists.length;
                                    i++
                                  ) ...[
                                    if (i > 0)
                                      Text(
                                        ', ',
                                        style: theme.textTheme.bodyMedium
                                            ?.copyWith(
                                              color: scheme.onSurfaceVariant,
                                              fontWeight: FontWeight.w600,
                                            ),
                                      ),
                                    GestureDetector(
                                      onTap: Haptics.tapThen(() {
                                        close();
                                        appState.closeNow();
                                        unawaited(
                                          appState.openArtist(
                                            track.artists[i],
                                            track,
                                          ),
                                        );
                                      }),
                                      child: Text(
                                        track.artists[i].name,
                                        style: theme.textTheme.bodyMedium
                                            ?.copyWith(
                                              color: scheme.primary,
                                              fontWeight: FontWeight.w600,
                                              decoration: linkDecoration,
                                            ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            if (track.album case final album?) ...[
                              const SizedBox(height: 2),
                              GestureDetector(
                                onTap: album.browseId == null
                                    ? null
                                    : Haptics.tapThen(() {
                                        close();
                                        appState.closeNow();
                                        unawaited(
                                          appState.openAlbum(track, album),
                                        );
                                      }),
                                child: Text(
                                  album.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: scheme.onSurfaceVariant,
                                    fontWeight: FontWeight.w500,
                                    decoration: album.browseId == null
                                        ? TextDecoration.none
                                        : linkDecoration,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      SyncingIndicator(syncing: _syncingMissing),
                      if (!widget.showHandle)
                        IconButton(
                          tooltip: 'Close',
                          onPressed: close,
                          icon: const Icon(Icons.close),
                        ),
                    ],
                  ),
                  const SizedBox(height: 22),
                  FutureBuilder<_CardDetails>(
                    initialData: _cachedDetails,
                    future: details,
                    builder: (context, snapshot) {
                      final waiting =
                          snapshot.connectionState == ConnectionState.waiting &&
                          !snapshot.hasData;
                      final data = snapshot.data;
                      final plays = data?.plays ?? playsLabel(track.views);
                      final likes = _likeCount ?? track.likeCount;
                      final facts = data?.facts;
                      final factYear = (facts?.released.split('-').first ?? '')
                          .trim();
                      final shownYear = year.isEmpty ? factYear : year;

                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _StatsStrip(
                            year: shownYear.isEmpty ? '—' : shownYear,
                            likes: likes >= 0 ? compactCount(likes) : '—',
                            listens: plays.isEmpty ? '—' : plays,
                          ),
                          const SizedBox(height: 16),
                          _InfoBox(
                            theme: theme,
                            waiting: waiting,
                            facts: facts,
                            track: track,
                            duration: shownMs > 0 ? formatClock(shownMs) : '',
                          ),
                        ],
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The three-column strip between the header and the info box: year,
/// likes and listens, separated by hairlines and bounded top and bottom.
class _StatsStrip extends StatelessWidget {
  const _StatsStrip({
    required this.year,
    required this.likes,
    required this.listens,
  });

  final String year;
  final String likes;
  final String listens;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final line = BorderSide(
      color: scheme.outlineVariant.withValues(alpha: _hairlineAlpha),
    );

    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: BoxDecoration(
        border: Border(top: line, bottom: line),
      ),
      child: Row(
        children: [
          Expanded(
            child: _Stat(label: 'Year', value: year),
          ),
          _StatDivider(color: line.color),
          Expanded(
            child: _Stat(label: 'Likes', value: likes),
          ),
          _StatDivider(color: line.color),
          Expanded(
            child: _Stat(label: 'Listens', value: listens),
          ),
        ],
      ),
    );
  }
}

/// A centred label/value pair inside [_StatsStrip].
class _Stat extends StatelessWidget {
  const _Stat({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label.toUpperCase(),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.labelSmall?.copyWith(
            color: scheme.onSurfaceVariant,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.9,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.titleMedium?.copyWith(
            color: scheme.onSurface,
            fontWeight: FontWeight.w700,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

/// The short vertical rule between two stats.
class _StatDivider extends StatelessWidget {
  const _StatDivider({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 1,
      height: 28,
      decoration: BoxDecoration(
        color: color,
        borderRadius: const BorderRadius.all(Radius.circular(99)),
      ),
    );
  }
}

/// The bordered box below the stats strip. It holds the genres, release
/// facts, likes and article while one exists, a spinner while the lookups
/// are still out, and a short placeholder when nothing is known.
class _InfoBox extends StatelessWidget {
  const _InfoBox({
    required this.theme,
    required this.waiting,
    required this.facts,
    required this.track,
    required this.duration,
  });

  final ThemeData theme;
  final bool waiting;
  final TrackFacts? facts;
  final Track track;
  final String duration;

  @override
  Widget build(BuildContext context) {
    final scheme = theme.colorScheme;
    final rows = <(String, String)>[
      ('Duration', duration.isEmpty ? '—' : duration),
    ];
    final resolved = facts;
    if (resolved != null) {
      if (resolved.genres.isNotEmpty) {
        rows.add(('Genres', resolved.genres.join(', ')));
      }
      if (resolved.label.isNotEmpty) {
        rows.add(('Label', resolved.label));
      }
      if (track.album == null && resolved.album.isNotEmpty) {
        rows.add(('Album (${resolved.releaseSource.label})', resolved.album));
      }
    }
    final about = resolved?.about ?? '';
    final aboutSource = resolved?.aboutSource.label ?? '';

    final Widget child;
    if (waiting) {
      child = Padding(
        padding: const EdgeInsets.symmetric(vertical: 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const M3ELoadingIndicator(
              constraints: BoxConstraints.tightFor(width: 36, height: 36),
            ),
            const SizedBox(height: 12),
            Text(
              'Getting more information...',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      );
    } else if (rows.isEmpty && about.isEmpty) {
      child = Padding(
        padding: const EdgeInsets.symmetric(vertical: 24),
        child: Center(
          child: Text(
            'No extra details yet',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ),
      );
    } else {
      child = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0) const SizedBox(height: 10),
            _FactRow(label: rows[i].$1, value: rows[i].$2),
          ],
          if (about.isNotEmpty) ...[
            if (rows.isNotEmpty) ...[
              const SizedBox(height: 14),
              Divider(
                height: 1,
                color: scheme.outlineVariant.withValues(alpha: 0.4),
              ),
              const SizedBox(height: 14),
            ],
            Text(
              aboutSource.isEmpty ? 'About' : 'About ($aboutSource)',
              style: theme.textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.6,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              about,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant,
                height: 1.45,
              ),
            ),
          ],
        ],
      );
    }

    return Container(
      constraints: const BoxConstraints(minHeight: 140),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: scheme.onSurface.withValues(alpha: 0.03),
        borderRadius: const BorderRadius.all(Radius.circular(20)),
        border: Border.all(
          color: scheme.outlineVariant.withValues(alpha: 0.45),
        ),
      ),
      child: Center(child: child),
    );
  }
}

/// One label/value line inside [_InfoBox].
class _FactRow extends StatelessWidget {
  const _FactRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: theme.textTheme.bodySmall?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            value,
            textAlign: TextAlign.end,
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurface,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }
}
