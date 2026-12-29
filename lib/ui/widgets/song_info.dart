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

/// The song-info rows for one track: title, artists, album, year, duration,
/// likes, and the genres, release context and article the metadata sources
/// fill in.
///
/// A row that a list could not fill in — the album year and the like count —
/// is fetched on first build, and a track swapped in from the same row
/// replaces only what the new one carries, so the panel updates in place
/// while the Now Playing track is enriched.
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
  /// show this in a dialog or a bottom sheet (the song card, the song-info
  /// dialog, the mobile Now Playing sheet) pass a callback that dismisses
  /// themselves, so the page they open is not hidden behind it.
  final VoidCallback? onNavigate;

  /// Whether to show the Title/Artists rows at the top. The song card shows
  /// them in its header and passes false so they aren't repeated.
  final bool showIdentity;

  /// Whether the rows scroll in their own list. The song card puts the
  /// header and the rows in one scroll view, so it passes false.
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

  /// Fills the year and like count a list row can lack. Rows carry only
  /// what the list parsed, while these two fields need a watch-next read
  /// (like count) and the album page (year). A late answer for a track
  /// the user already navigated away from is dropped.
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
      // A later state update can carry the fields the first paint lacked
      // (the now-playing panel enriches the current track in place).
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
    // Commands (navigate, close) read the instance; the rendered values
    // come from the narrow selection below.
    final appState = ref.read(appStateProvider.notifier);
    // Only the fields this row renders; a config or transport change that
    // does not touch them does not rebuild it.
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
    // Duration latches 0 -> actual once the engine reports, but only for
    // the track that is actually playing; other tracks fall back to their
    // own duration.
    final durationMs = snapshot.currentVideoId == track.videoId
        ? snapshot.durationMs
        : 0;
    final shownMs = durationMs > 0
        ? durationMs
        : (track.durationSec > 0 ? track.durationSec * 1000 : 0);
    final linkDecoration = underlineLinks
        ? TextDecoration.underline
        : TextDecoration.none;
    final theme = widget.theme ?? Theme.of(context);
    Widget row(String label, String value, {VoidCallback? onTap}) {
      final scheme = theme.colorScheme;

      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SelectionContainer.disabled(
                  child: Text(
                    label,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
                if (onTap != null)
                  GestureDetector(
                    onTap: Haptics.tapThen(onTap),
                    child: Text(
                      value.isEmpty ? 'Unknown' : value,
                      style: theme.textTheme.bodyLarge?.copyWith(
                        color: scheme.primary,
                        decoration: linkDecoration,
                      ),
                    ),
                  )
                else
                  Text(
                    value.isEmpty ? 'Unknown' : value,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      color: scheme.onSurface,
                      decoration: TextDecoration.none,
                    ),
                  ),
              ],
            ),
          ),
          Divider(color: scheme.surfaceContainerHigh, height: 1),
        ],
      );
    }

    final children = <Widget>[
      if (widget.showIdentity) row('Title', track.title),
      if (widget.showIdentity && track.artists.isEmpty) row('Artists', ''),
      if (widget.showIdentity && track.artists.isNotEmpty)
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: 4,
                vertical: 6,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SelectionContainer.disabled(
                    child: Text(
                      'Artists',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (var i = 0; i < track.artists.length; i++) ...[
                          GestureDetector(
                            onTap: Haptics.tapThen(() {
                              widget.onNavigate?.call();
                              appState.closeNow();
                              unawaited(
                                appState.openArtist(track.artists[i], track),
                              );
                            }),
                            child: Text(
                              track.artists[i].name,
                              style: theme.textTheme.bodyLarge?.copyWith(
                                color: theme.colorScheme.primary,
                                decoration: linkDecoration,
                              ),
                            ),
                          ),
                          if (i != track.artists.length - 1)
                            Text(', ', style: theme.textTheme.bodyLarge),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Divider(
              color: theme.colorScheme.surfaceContainerHigh,
              height: 1,
            ),
          ],
        ),
      if (track.album case final album?)
        row(
          album.kind?.label ?? 'Album',
          album.name,
          onTap: album.browseId == null
              ? null
              : () {
                  widget.onNavigate?.call();
                  appState.closeNow();
                  unawaited(appState.openAlbum(track, album));
                },
        )
      else
        row('Album', ''),
      row('Year', track.album?.year ?? ''),
      row('Duration', shownMs > 0 ? formatClock(shownMs) : ''),
      row('Likes', compactCount(_likeCount ?? track.likeCount)),
      _SongFacts(
        track: track,
        key: ValueKey(track.videoId),
        theme: theme,
        row: row,
      ),
    ];

    return fm.SelectableRegion(
      selectionControls: emptyTextSelectionControls,
      child: widget.scrollable
          ? SilkyListView(
              scrollSpeed: 1.5,
              silkyScrollDuration: const Duration(milliseconds: 700),
              animationCurve: Curves.easeOutQuart,
              padding: const EdgeInsets.symmetric(vertical: 8),
              children: children,
            )
          : Column(children: children),
    );
  }
}

/// One track's assembled info: the keyless facts and the YTM play count.
typedef _SongInfo = ({TrackFacts facts, String plays});

/// The rows the metadata sources fill in: genres, release context and a
/// paragraph about the artist.
///
/// [FactsService] keeps its own answers — on disk, for a fortnight — so the
/// widget asks again on every mount and only the first one costs a request.
class _SongFacts extends ConsumerStatefulWidget {
  const _SongFacts({
    super.key,
    required this.track,
    required this.theme,
    required this.row,
  });

  final Track track;

  /// Theme captured by [SongInfoView] so rows style identically to the
  /// rest of the list even inside the song-info dialog.
  final ThemeData theme;

  /// The same label/value row builder the static rows use, so the metadata
  /// rows share the padding, divider and selection treatment.
  final Widget Function(String label, String value) row;

  @override
  ConsumerState<_SongFacts> createState() => _SongFactsState();
}

class _SongFactsState extends ConsumerState<_SongFacts> {
  _SongInfo? _cached;
  Future<_SongInfo>? _future;

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// Starts the facts and the play count together: they come from different
  /// services, and the panel shows both at once.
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
    // List rows carry "1.2M plays"-style strings; queue rows have nothing,
    // so the canonical count is fetched once and cached in [AppState].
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

  @override
  Widget build(BuildContext context) {
    final future = _future;
    final cached = _cached;
    if (future == null && cached == null) return const SizedBox.shrink();

    return FutureBuilder<_SongInfo>(
      initialData: cached,
      future: future,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting &&
            !snapshot.hasData) {
          // Centered M3E morphing shapes, no text; the rows below
          // appear in place once the lookups settle.
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Center(
              child: M3ELoadingIndicator(
                constraints: const BoxConstraints.tightFor(
                  width: 36,
                  height: 36,
                ),
                color: widget.theme.colorScheme.onSurfaceVariant,
              ),
            ),
          );
        }
        final (:facts, :plays) =
            snapshot.data ?? (facts: const TrackFacts(), plays: '');
        const dash = '—';
        final rows = <Widget>[
          widget.row(
            'Genres',
            facts.genres.isEmpty ? dash : facts.genres.join(', '),
          ),
          widget.row('YTM plays', plays.isEmpty ? dash : plays),
        ];
        // A YouTube upload without album metadata gets the release a source
        // names, marked with the one that named it.
        if (widget.track.album == null && facts.album.isNotEmpty) {
          rows.add(
            widget.row('Album (${facts.releaseSource.label})', facts.album),
          );
        }
        if (facts.released.isNotEmpty) {
          rows.add(widget.row('Released', formatReleaseDate(facts.released)));
        }
        if (facts.label.isNotEmpty) rows.add(widget.row('Label', facts.label));
        if (facts.about.isNotEmpty) {
          rows.add(
            widget.row('About (${facts.aboutSource.label})', facts.about),
          );
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: rows,
        );
      },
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
