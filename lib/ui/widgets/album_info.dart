// Album info view: quick-stats strip (year, type, tracks/runtime), genre
// chips, grouped release details (artist, release date, label, country), and
// an editorial About card (YouTube Music's description or Wikipedia prose),
// built from the shared M3 Expressive components in `song_info.dart`.

import 'package:flutter/widgets.dart' as fm;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:m3e_core/m3e_core.dart' show M3ELoadingIndicator;
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/sys/facts.dart';
import 'package:nixietube/sys/musicbrainz.dart' show MusicBrainzRelease;
import 'package:nixietube/ui/format.dart' show formatReleaseDate;
import 'package:nixietube/ui/state/service_providers.dart';
import 'package:nixietube/ui/widgets/haptic_dialog.dart';
import 'package:nixietube/ui/widgets/song_info.dart';
import 'package:silky_scroll/silky_scroll.dart';

/// Seconds in an hour: track lengths are stored in seconds.
const _secondsPerHour = 3600;
const _emptyIconSize = 36.0;
const _emptyIconAlpha = 0.55;

/// Label for a [ReleaseKind], or empty when unclassified.
String _kindLabel(ReleaseKind? kind) => kind?.label ?? '';

/// The length of the album's tracks, e.g. `2 hr 34 min` or `38 min`.
String _totalRuntime(List<Track> tracks) {
  var total = 0;
  for (final t in tracks) {
    total += t.durationSec;
  }
  if (total <= 0) return '';
  final hours = total ~/ _secondsPerHour;
  final minutes = (total % _secondsPerHour) ~/ 60;
  if (hours > 0) {
    return minutes > 0 ? '$hours hr $minutes min' : '$hours hr';
  }

  return '${minutes < 1 ? 1 : minutes} min';
}

/// The album info modal body: stats strip, genres, release details, and About.
class AlbumInfoView extends ConsumerStatefulWidget {
  /// Creates the view for [album], with [artist] driving the lookups.
  const AlbumInfoView({
    super.key,
    required this.album,
    this.artist,
    this.theme,
  });

  /// The album whose summary, year, runtime and credits the view lays out.
  final AlbumDetail album;

  /// The album's artist, when the album page carried one. Drives the lookups;
  /// null skips them.
  final ArtistRef? artist;

  /// The theme the dialog paints with; null takes the one in scope.
  final ThemeData? theme;

  @override
  ConsumerState<AlbumInfoView> createState() => _AlbumInfoViewState();
}

class _AlbumInfoViewState extends ConsumerState<AlbumInfoView> {
  AlbumFacts? _cached;
  Future<AlbumFacts>? _future;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    final artist = widget.artist?.name.trim() ?? '';
    final album = widget.album.title.trim();
    final FactsService facts;
    try {
      facts = ref.read(factsServiceProvider);
    } on Object catch (_) {
      _cached = null;
      _future = null;

      return;
    }
    if (artist.isEmpty || album.isEmpty) {
      _cached = null;
      _future = null;

      return;
    }
    final cached = facts.cachedAlbumFacts(artist, album);
    if (cached != null) {
      _cached = cached;
      _future = null;

      return;
    }
    _cached = null;
    _future = facts.albumFacts(artist, album, year: widget.album.year);
  }

  @override
  void didUpdateWidget(covariant AlbumInfoView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldArtist = oldWidget.artist?.name ?? '';
    final newArtist = widget.artist?.name ?? '';
    final oldTitle = oldWidget.album.title;
    final newTitle = widget.album.title;
    if (oldArtist != newArtist || oldTitle != newTitle) _load();
  }

  List<Widget> _buildStatTiles(ThemeData theme, AlbumDetail album) {
    final tiles = <Widget>[];
    final year = album.year.trim();
    if (year.isNotEmpty) {
      tiles.add(
        Expanded(
          child: InfoStatTile(
            theme: theme,
            icon: Icons.calendar_today_rounded,
            label: 'Year',
            value: year,
          ),
        ),
      );
    }
    final kind = _kindLabel(album.kind);
    if (kind.isNotEmpty) {
      tiles.add(
        Expanded(
          child: InfoStatTile(
            theme: theme,
            icon: Icons.album_outlined,
            label: 'Type',
            value: kind,
          ),
        ),
      );
    }
    final count = album.tracks.length;
    if (count > 0) {
      final runtime = _totalRuntime(album.tracks);
      final value = runtime.isEmpty
          ? '$count songs'
          : '$count songs · $runtime';
      tiles.add(
        Expanded(
          child: InfoStatTile(
            theme: theme,
            icon: Icons.queue_music_rounded,
            label: 'Tracks',
            value: value,
          ),
        ),
      );
    }

    return tiles;
  }

  List<InfoDetailEntry> _buildDetails(
    AlbumDetail album,
    MusicBrainzRelease? release,
  ) {
    final entries = <InfoDetailEntry>[];
    final artist = widget.artist?.name.trim() ?? '';
    if (artist.isNotEmpty) {
      entries.add((
        icon: Icons.person_outline_rounded,
        label: 'Artist',
        value: artist,
      ));
    }
    if (release != null) {
      final type = [
        if (release.primaryType.isNotEmpty) release.primaryType,
        ...release.secondaryTypes,
      ].join(' · ');
      if (release.date.isNotEmpty) {
        entries.add((
          icon: Icons.event_rounded,
          label: 'Released',
          value: formatReleaseDate(release.date),
        ));
      }
      if (release.label.isNotEmpty) {
        entries.add((
          icon: Icons.business_outlined,
          label: 'Label',
          value: release.label,
        ));
      }
      if (release.country.isNotEmpty) {
        entries.add((
          icon: Icons.public_rounded,
          label: 'Country',
          value: release.country,
        ));
      }
      // Only when YouTube Music didn't classify the release itself.
      if (album.kind == null && type.isNotEmpty) {
        entries.add((
          icon: Icons.album_outlined,
          label: 'Type',
          value: type,
        ));
      }
    }

    return entries;
  }

  Widget _buildContent(
    ThemeData theme, {
    required AlbumDetail album,
    required AlbumFacts facts,
    required bool loading,
  }) {
    final ytDescription = album.description.trim();
    final aboutText = ytDescription.isNotEmpty
        ? ytDescription
        : facts.about.trim();
    final statTiles = _buildStatTiles(theme, album);
    final details = _buildDetails(album, facts.release);
    final hasAny =
        statTiles.isNotEmpty ||
        facts.genres.isNotEmpty ||
        details.isNotEmpty ||
        aboutText.isNotEmpty;

    if (!hasAny) {
      if (loading) {
        return Center(
          child: M3ELoadingIndicator(
            constraints: const BoxConstraints.tightFor(
              width: infoLoadingIndicatorSize,
              height: infoLoadingIndicatorSize,
            ),
            color: theme.colorScheme.onSurfaceVariant,
          ),
        );
      }

      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.info_outline_rounded,
              size: _emptyIconSize,
              color: theme.colorScheme.onSurfaceVariant.withValues(
                alpha: _emptyIconAlpha,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              'No info available.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      );
    }

    final sections = <Widget>[];
    if (statTiles.isNotEmpty) {
      sections.add(
        Row(
          children: [
            for (var i = 0; i < statTiles.length; i++) ...[
              if (i > 0) const SizedBox(width: infoStatGap),
              statTiles[i],
            ],
          ],
        ),
      );
    }
    if (facts.genres.isNotEmpty) {
      if (sections.isNotEmpty) {
        sections.add(const SizedBox(height: infoSectionGap));
      }
      sections.add(InfoGenreChips(theme: theme, genres: facts.genres));
    }
    if (details.isNotEmpty) {
      if (sections.isNotEmpty) {
        sections.add(const SizedBox(height: infoSectionGap));
      }
      sections.add(InfoDetailsCard(theme: theme, entries: details));
    }
    if (aboutText.isNotEmpty) {
      if (sections.isNotEmpty) {
        sections.add(const SizedBox(height: infoSectionGap));
      }
      sections.add(InfoAboutCard(theme: theme, text: aboutText));
    }
    if (loading) {
      sections.add(
        Padding(
          padding: const EdgeInsets.symmetric(vertical: infoSectionGap),
          child: Center(
            child: M3ELoadingIndicator(
              constraints: const BoxConstraints.tightFor(
                width: infoLoadingIndicatorSize,
                height: infoLoadingIndicatorSize,
              ),
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      );
    }

    return fm.SelectableRegion(
      selectionControls: emptyTextSelectionControls,
      child: SilkyListView(
        scrollSpeed: 1.5,
        silkyScrollDuration: const Duration(milliseconds: 700),
        animationCurve: Curves.easeOutQuart,
        padding: const EdgeInsets.fromLTRB(4, 4, 4, 12),
        children: sections,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme ?? Theme.of(context);
    final album = widget.album;
    final future = _future;
    final cached = _cached;

    if (future == null && cached == null) {
      return _buildContent(
        theme,
        album: album,
        facts: const AlbumFacts(),
        loading: false,
      );
    }

    return FutureBuilder<AlbumFacts>(
      initialData: cached,
      future: future,
      builder: (context, snapshot) {
        final facts = snapshot.data ?? const AlbumFacts();
        final loading =
            snapshot.connectionState == ConnectionState.waiting &&
            !snapshot.hasData;

        return _buildContent(
          theme,
          album: album,
          facts: facts,
          loading: loading,
        );
      },
    );
  }
}

/// Shows [album]'s info inside the shared M3 Expressive modal dialog shell.
Future<void> showAlbumInfoDialog(
  BuildContext context, {
  required AlbumDetail album,
  String? fallbackTitle,
  ThemeData? theme,
}) {
  final effectiveTheme = theme ?? Theme.of(context);
  final scheme = effectiveTheme.colorScheme;
  final title = album.title.isNotEmpty
      ? album.title
      : (fallbackTitle ?? 'Album info');

  return showHapticDialog<void>(
    context: context,
    builder: (dialogContext) => Dialog(
      backgroundColor: scheme.surfaceContainerLow,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(infoHeroRadius)),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 460,
          maxHeight: MediaQuery.sizeOf(dialogContext).height * 0.82,
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: effectiveTheme.textTheme.titleLarge?.copyWith(
                        color: scheme.onSurface,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.of(dialogContext).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: infoSectionGap),
              Flexible(
                child: AlbumInfoView(
                  album: album,
                  artist: album.artist,
                  theme: effectiveTheme,
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
