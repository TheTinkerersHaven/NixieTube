// Album info dialog: the album's summary (YouTube Music's own, or
// Wikipedia's when the page carries none), plus year, release type,
// runtime, track count, artist and genres, with the release facts — date,
// label, country — that MusicBrainz reports and Deezer fills in for a
// release the community database has not catalogued. Opened from the album
// page's ⋮ menu or the card right-click menu; same AlertDialog shell the
// song-info panel uses.

import 'package:flutter/widgets.dart' as fm;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:m3e_core/m3e_core.dart' show M3ELoadingIndicator;
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/sys/facts.dart';
import 'package:nixietube/sys/musicbrainz.dart' show MusicBrainzRelease;
import 'package:nixietube/ui/format.dart' show formatReleaseDate;
import 'package:nixietube/ui/state/service_providers.dart';
import 'package:silky_scroll/silky_scroll.dart';

/// Padding around the loading shapes that stand in for the facts while the
/// sources answer.
const _loadingPadding = 8.0;

/// How large the loading shapes are drawn.
const _loadingSize = 36.0;

/// Label for a [ReleaseKind], falling back to its enum name.
String _kindLabel(ReleaseKind? kind) {
  if (kind == null) return '';

  return kind.label;
}

/// The length of the album's tracks, e.g. `2 hr 34 min` or `38 min`.
/// Seconds in an hour: track lengths are stored in seconds.
const _secondsPerHour = 3600;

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

/// The album info dialog's body: the summary and the release facts, looked up
/// while it opens.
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

  Widget _row(
    BuildContext context,
    ThemeData theme,
    String label,
    String value,
  ) => _infoRow(theme, label, value);

  /// Renders the assembled rows. A spinner shows only when the album
  /// carries nothing at all yet and the lookup is still running, so the
  /// dialog is never blank-but-alive; once the facts render the panel is
  /// complete and no overlay is needed.
  Widget _buildBody(ThemeData theme, List<Widget> rows, bool loading) {
    if (rows.isEmpty) {
      if (loading) {
        return Center(
          child: M3ELoadingIndicator(
            constraints: const BoxConstraints.tightFor(
              width: _loadingSize,
              height: _loadingSize,
            ),
            color: theme.colorScheme.onSurfaceVariant,
          ),
        );
      }

      return Center(
        child: Text(
          'No info available.',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      );
    }

    return _list(theme, rows);
  }

  /// Year, release kind, track count and runtime; artist when the page
  /// carried one.
  void _appendFacts(AlbumDetail album, List<Widget> rows, ThemeData theme) {
    final year = album.year.trim();
    if (year.isNotEmpty) {
      rows.add(_row(context, theme, 'Year', year));
    }
    final kind = _kindLabel(album.kind);
    if (kind.isNotEmpty) {
      rows.add(_row(context, theme, 'Type', kind));
    }
    final count = album.tracks.length;
    if (count > 0) {
      final runtime = _totalRuntime(album.tracks);
      final value = runtime.isEmpty
          ? '$count songs'
          : '$count songs · $runtime';
      rows.add(_row(context, theme, 'Tracks', value));
    }
    final artist = widget.artist?.name.trim() ?? '';
    if (artist.isNotEmpty) {
      rows.add(_row(context, theme, 'Artist', artist));
    }
  }

  /// Adds the release facts (date, label, country, type) when a source knows
  /// the release.
  void _appendRelease(
    List<Widget> rows,
    ThemeData theme,
    MusicBrainzRelease? release,
  ) {
    if (release == null) return;
    final type = [
      if (release.primaryType.isNotEmpty) release.primaryType,
      ...release.secondaryTypes,
    ].join(' · ');
    if (release.date.isNotEmpty) {
      rows.add(
        _row(context, theme, 'Released', formatReleaseDate(release.date)),
      );
    }
    if (release.label.isNotEmpty) {
      rows.add(_row(context, theme, 'Label', release.label));
    }
    if (release.country.isNotEmpty) {
      rows.add(_row(context, theme, 'Country', release.country));
    }
    // Only when YouTube Music didn't classify the release itself.
    if (widget.album.kind == null && type.isNotEmpty) {
      rows.add(_row(context, theme, 'Type', type));
    }
  }

  Widget _list(ThemeData theme, List<Widget> rows) {
    return fm.SelectableRegion(
      selectionControls: emptyTextSelectionControls,
      child: SilkyListView(
        scrollSpeed: 1.5,
        silkyScrollDuration: const Duration(milliseconds: 700),
        animationCurve: Curves.easeOutQuart,
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: rows,
      ),
    );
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

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme ?? Theme.of(context);
    final album = widget.album;
    final ytDescription = album.description.trim();

    Widget buildAbout(String text) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'About',
                style: theme.textTheme.titleSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 4),
              Text(text, style: theme.textTheme.bodyMedium),
            ],
          ),
        ),
        Divider(color: theme.colorScheme.surfaceContainerHigh, height: 1),
      ],
    );

    // ---------- About + facts ----------
    // YouTube Music's own description when the page had one, otherwise the
    // article a source found.
    final future = _future;
    final cached = _cached;
    if (future == null && cached == null) {
      final rows = <Widget>[
        if (ytDescription.isNotEmpty) buildAbout(ytDescription),
      ];
      _appendFacts(album, rows, theme);

      return _buildBody(theme, rows, false);
    }

    return FutureBuilder<AlbumFacts>(
      initialData: cached,
      future: future,
      builder: (context, snapshot) {
        final facts = snapshot.data ?? const AlbumFacts();
        final loading =
            snapshot.connectionState == ConnectionState.waiting &&
            !snapshot.hasData;
        // The rows are rebuilt here, from scratch, on every snapshot: the
        // closure must never share a list with an earlier build, or the
        // facts would be appended once per rebuild.
        final rows = <Widget>[
          if (ytDescription.isNotEmpty)
            buildAbout(ytDescription)
          else if (facts.about.isNotEmpty)
            buildAbout(facts.about),
          if (facts.genres.isNotEmpty)
            _row(context, theme, 'Genres', facts.genres.join(', ')),
        ];
        _appendFacts(album, rows, theme);
        _appendRelease(rows, theme, facts.release);
        if (loading) {
          // The page's own facts are already up; the rest follows.
          rows.add(
            Padding(
              padding: const EdgeInsets.symmetric(vertical: _loadingPadding),
              child: Center(
                child: M3ELoadingIndicator(
                  constraints: const BoxConstraints.tightFor(
                    width: _loadingSize,
                    height: _loadingSize,
                  ),
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          );
        }

        return _buildBody(theme, rows, false);
      },
    );
  }
}

/// One fact row: small label over a selectable value, separated by a rule.
Widget _infoRow(ThemeData theme, String label, String value) {
  final scheme = theme.colorScheme;

  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            fm.SelectableRegion(
              selectionControls: emptyTextSelectionControls,
              child: Text(
                label,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
            const SizedBox(height: 2),
            Text(
              value.isEmpty ? 'Unknown' : value,
              style: theme.textTheme.bodyLarge?.copyWith(
                color: scheme.onSurface,
              ),
            ),
          ],
        ),
      ),
      Divider(color: scheme.surfaceContainerHigh, height: 1),
    ],
  );
}
