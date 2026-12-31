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
  ModalRoute<void>? _route;
  NavigatorState? _navigator;
  bool _dismissing = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!widget.showHandle) return;
    _navigator = Navigator.of(context, rootNavigator: true);
    _route = ModalRoute.of(context);
    if (!isCompactLayout(context) && !_dismissing) {
      _dismissing = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (isCompactLayout(context)) {
          _dismissing = false;

          return;
        }
        final route = _route;
        final navigator = _navigator;
        if (route != null && navigator != null && route.isActive) {
          navigator.removeRoute(route);
        }
      });
    }
  }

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
                          Row(
                            children: [
                              Expanded(
                                child: InfoStatTile(
                                  theme: theme,
                                  icon: Icons.calendar_today_rounded,
                                  label: 'Year',
                                  value: shownYear.isEmpty
                                      ? infoMissingValueDash
                                      : shownYear,
                                ),
                              ),
                              const SizedBox(width: infoStatGap),
                              Expanded(
                                child: InfoStatTile(
                                  theme: theme,
                                  icon: Icons.thumb_up_outlined,
                                  label: 'Likes',
                                  value: likes >= 0
                                      ? compactCount(likes)
                                      : infoMissingValueDash,
                                ),
                              ),
                              const SizedBox(width: infoStatGap),
                              Expanded(
                                child: InfoStatTile(
                                  theme: theme,
                                  icon: Icons.play_arrow_rounded,
                                  label: 'Listens',
                                  value: plays.isEmpty
                                      ? infoMissingValueDash
                                      : plays,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: infoSectionGap),
                          _InfoSections(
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

/// Shared M3E info sections below the stats strip: genre chips, release
/// details card, and editorial About card.
class _InfoSections extends StatelessWidget {
  const _InfoSections({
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
    final resolved = facts;
    final details = <InfoDetailEntry>[
      (
        icon: Icons.schedule_rounded,
        label: 'Duration',
        value: duration.isEmpty ? infoMissingValueDash : duration,
      ),
      if (resolved != null && resolved.released.isNotEmpty)
        (
          icon: Icons.event_rounded,
          label: 'Released',
          value: formatReleaseDate(resolved.released),
        ),
      if (resolved != null && resolved.label.isNotEmpty)
        (
          icon: Icons.business_outlined,
          label: 'Label',
          value: resolved.label,
        ),
      if (resolved != null && track.album == null && resolved.album.isNotEmpty)
        (
          icon: Icons.album_outlined,
          label: 'Album (${resolved.releaseSource.label})',
          value: resolved.album,
        ),
    ];
    final genres = resolved?.genres ?? const <String>[];
    final about = resolved?.about ?? '';
    final aboutSource = resolved?.aboutSource.label ?? '';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (genres.isNotEmpty) ...[
          InfoGenreChips(theme: theme, genres: genres),
          const SizedBox(height: infoSectionGap),
        ],
        InfoDetailsCard(theme: theme, entries: details),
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
        ] else if (about.isNotEmpty) ...[
          const SizedBox(height: infoSectionGap),
          InfoAboutCard(
            theme: theme,
            sourceLabel: aboutSource,
            text: about,
          ),
        ],
      ],
    );
  }
}
