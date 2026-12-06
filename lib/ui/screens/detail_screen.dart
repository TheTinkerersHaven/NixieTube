// Detail screen: picks the body for an opened browse item — the artist
// page, or the shared album/playlist panel with its loading and error
// states.

import 'package:m3e_core/m3e_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/screens/artist_screen.dart';
import 'package:nixietube/ui/theme.dart';
import 'package:nixietube/ui/widgets/album_panel.dart';
import 'package:nixietube/ui/widgets/detail_header.dart';
import 'package:nixietube/ui/widgets/detail_menu.dart';
import 'package:nixietube/ui/widgets/loading_placeholders.dart';
import 'package:nixietube/ui/widgets/palette_backdrop.dart';
import 'package:nixietube/ui/widgets/rails.dart';
import 'package:provider/provider.dart';
import 'package:skeletonizer/skeletonizer.dart';

/// Coarse kind derived from a browse id's prefix, used to pick the
/// loading skeleton and the body layout without scattering `startsWith`
/// checks across the build method.
enum DetailKind {
  /// A channel: the artist page.
  artist,

  /// An album, the browse id's `MPRE` prefix.
  album,

  /// A playlist, which is what any other prefixed id turns out to be.
  playlist,

  /// A browse id of no known prefix, or no id at all.
  unknown,
}

DetailKind _detailKind(String? browseId) {
  if (browseId == null || browseId.isEmpty) return DetailKind.unknown;
  if (browseId.startsWith('UC')) return DetailKind.artist;
  if (browseId.startsWith('MPRE')) return DetailKind.album;

  return DetailKind.playlist;
}

/// Album/artist/playlist detail page for one browse item.
///
/// Stateful for one reason: the sort the page shows is owned here, so the ⋮
/// menu above the panel can queue the record in the order it is listed.
class DetailScreen extends StatefulWidget {
  /// Creates the page for [item], or for the current navigation entry when it
  /// is null.
  const DetailScreen({super.key, this.item});

  /// The item this page was opened for, as its navigation entry records
  /// it. Null reads the current entry instead, so the page can be built
  /// on its own (tests, previews) without a navigator around it.
  final BrowseItem? item;

  @override
  State<DetailScreen> createState() => _DetailScreenState();
}

class _DetailScreenState extends State<DetailScreen> {
  /// The order the track list is showing, as the panel's sort control sets
  /// it; the queue action takes the same order.
  int _sort = 0;

  /// Cover whose palette washes the background behind an open
  /// album/playlist: the detail's own art, else the first track's
  /// cover, else the originating card's thumbnail.
  String? _artUrlFor(DetailUiState detail, BrowseItem item) {
    final covers =
        (detail.album?.tracks ?? detail.playlist?.tracks ?? const <Track>[])
            .map((t) => t.displayArtwork)
            .whereType<String>()
            .where((u) => u.isNotEmpty)
            .toSet()
            .toList();

    return detail.album?.artworkOr(item) ??
        detail.playlist?.artworkOr(item) ??
        (covers.isEmpty ? null : covers.first);
  }

  @override
  Widget build(BuildContext context) {
    final target =
        widget.item ??
        context.select<AppState, BrowseItem?>((s) => s.detailItem);
    final detail = context.select<AppState, DetailUiState>(
      (s) => s.detailOf(target),
    );
    final state = context.read<AppState>();
    // Read the three payloads once: they are mutable fields on the state,
    // so a plain null check would not promote them.
    final artist = detail.artist;
    final album = detail.album;
    final pl = detail.playlist;
    if (detail.loading) {
      switch (_detailKind(target?.browseId)) {
        case DetailKind.album:
          return const _DetailSkeleton(numbered: true);
        case DetailKind.artist:
          return const ArtistScreenSkeleton();
        case DetailKind.playlist:
          return const _DetailSkeleton(numbered: false);
        case DetailKind.unknown:
          return const Center(child: M3ELoadingIndicator());
      }
    }
    if (detail.error case final error?) {
      return Center(
        child: ErrorBox(message: error, onRetry: state.reloadDetail),
      );
    }
    Widget body;
    if (artist != null) {
      body = ArtistScreen(artist: artist);
    } else if (album != null) {
      body = AlbumPlaylistView(
        title: album.title.isNotEmpty
            ? album.title
            : (target?.title ?? 'Album'),
        subtitle: album.subtitle.isNotEmpty
            ? album.subtitle
            : (target?.subtitle ?? ''),
        description: album.description,
        art: album.artworkOr(target),
        owner: album.artist,
        tracks: album.tracks,
        numbered: true,
        isAlbum: true,
        showViews: true,
        topPadding: 16,
        sort: _sort,
        onSortChanged: (value) => setState(() => _sort = value),
      );
    } else if (pl != null) {
      body = AlbumPlaylistView(
        title: pl.title.isNotEmpty ? pl.title : (target?.title ?? 'Playlist'),
        subtitle: pl.subtitle.isNotEmpty
            ? pl.subtitle
            : (target?.subtitle ?? ''),
        description: '',
        art: pl.artworkOr(target),
        owner: pl.author,
        tracks: pl.tracks,
        numbered: false,
        sort: _sort,
        onSortChanged: (value) => setState(() => _sort = value),
        topPadding: 16,
        removable: pl.editable,
        onRemoveTrack: pl.editable && pl.id.isNotEmpty
            ? (t) async {
                final ok = await state.removeTrackFromPlaylist(pl.id, t);
                if (ok) state.reloadDetail();
              }
            : null,
      );
    } else {
      body = Center(
        child: Padding(
          padding: const EdgeInsets.all(gutter),
          child: Text(
            'No details available.',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyLarge,
          ),
        ),
      );
    }
    // Artist pages keep their own collapsing-banner app bar on every
    // layout; albums and playlists share the chrome below.
    if (artist != null) return body;
    final title = album?.title ?? pl?.title ?? target?.title ?? '';
    final artUrl = target == null ? null : _artUrlFor(detail, target);

    // The page's own controls (hero pills, the sort chip, like state,
    // sliders) take the cover's accent; the wash behind them was already
    // derived from the same palette. Rebuilt on paletteTick so a cover
    // resolved after the page opened still tints it.
    return ListenableBuilder(
      listenable: state.paletteTick,
      builder: (context, _) => CoverAccent(
        palette: state.paletteFor(artUrl),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (artUrl != null)
              RepaintBoundary(
                child: ArtworkBackdrop(
                  artUrl: artUrl,
                  paletteFor: state.paletteFor,
                  ensurePalette: state.ensurePalette,
                  tick: state.paletteTick,
                ),
              ),
            // The palette wash is the Stack's own backdrop and stays
            // full-bleed; the header and content clear the status bar.
            SafeArea(
              bottom: false,
              child: _DetailScrollFade(
                title: title,
                onBack: state.goBack,
                trailing: target == null
                    ? null
                    : DetailMenuButton(
                        item: target,
                        title: title,
                        tracks: tracksInSortOrder(
                          album?.tracks ?? pl?.tracks ?? const <Track>[],
                          _sort,
                        ),
                        album: album,
                        playlist: pl,
                      ),
                body: body,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Album/playlist detail body under the top bar. The page's hero card
/// shows the title at rest, so on phones the bar's title fades in only
/// once the list has scrolled ~100dp; the scroll offset reaches the
/// header through a notifier so scrolling never rebuilds the body.
class _DetailScrollFade extends StatefulWidget {
  const _DetailScrollFade({
    required this.title,
    required this.onBack,
    this.trailing,
    required this.body,
  });

  final String title;
  final VoidCallback? onBack;
  final Widget? trailing;
  final Widget body;

  @override
  State<_DetailScrollFade> createState() => _DetailScrollFadeState();
}

class _DetailScrollFadeState extends State<_DetailScrollFade> {
  final ValueNotifier<double> _scrollPixels = ValueNotifier<double>(0);

  bool _onScroll(ScrollNotification notification) {
    final pixels = notification.metrics.pixels;
    if (pixels != _scrollPixels.value) _scrollPixels.value = pixels;

    return false;
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DetailHeader(
          title: widget.title,
          onBack: widget.onBack,
          trailing: widget.trailing,
          scrollPixels: _scrollPixels,
        ),
        Expanded(
          child: NotificationListener<ScrollNotification>(
            onNotification: _onScroll,
            child: widget.body,
          ),
        ),
      ],
    );
  }

  @override
  void dispose() {
    _scrollPixels.dispose();
    super.dispose();
  }
}

/// Skeleton album/playlist detail: the same panel as the loaded
/// view with placeholder songs, so rows reveal in place.
class _DetailSkeleton extends StatelessWidget {
  const _DetailSkeleton({required this.numbered});

  final bool numbered;

  @override
  Widget build(BuildContext context) {
    return Skeletonizer(
      enableSwitchAnimation: true,
      child: AlbumPlaylistView(
        title: 'Loading songs',
        subtitle: '',
        description: '',
        art: null,
        owner: null,
        tracks: placeholderTracks,
        numbered: numbered,
        isAlbum: numbered,
      ),
    );
  }
}
