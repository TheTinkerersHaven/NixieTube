// Album detail page owned by Riverpod.
//
// The catalogue response comes from [AlbumDetailRepository]; the like state
// comes from [ratingsSnapshotProvider]. The page combines them at render
// time, so a rating changes a row without touching the cached album and a
// page can leave without dropping the repository's copy.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/state/album_detail_providers.dart';
import 'package:nixietube/ui/state/app_state_provider.dart';
import 'package:nixietube/ui/state/navigation_providers.dart';
import 'package:nixietube/ui/state/rating_service.dart';
import 'package:nixietube/ui/theme.dart';
import 'package:nixietube/ui/widgets/album_panel.dart';
import 'package:nixietube/ui/widgets/detail_header.dart';
import 'package:nixietube/ui/widgets/detail_menu.dart';
import 'package:nixietube/ui/widgets/loading_placeholders.dart';
import 'package:nixietube/ui/widgets/palette_backdrop.dart';
import 'package:nixietube/ui/widgets/rails.dart';
import 'package:nixietube/ui/widgets/syncing_indicator.dart';
import 'package:skeletonizer/skeletonizer.dart';

/// Album detail page for one browse item, or for the current navigation
/// entry when [item] is null.
class AlbumDetailScreen extends ConsumerStatefulWidget {
  /// Creates the page for [item], or for the current entry when null.
  const AlbumDetailScreen({super.key, this.item});

  /// The album the page shows. Null reads the current navigation entry.
  final BrowseItem? item;

  @override
  ConsumerState<AlbumDetailScreen> createState() => _AlbumDetailScreenState();
}

class _AlbumDetailScreenState extends ConsumerState<AlbumDetailScreen> {
  /// The order the track list is showing, as the panel's sort control sets
  /// it; the ⋮ menu above the panel queues the record in that order.
  int _sort = 0;

  AlbumDetail _withRatings(AlbumDetail album, RatingsSnapshot? ratings) {
    if (ratings == null) return album;

    return album.copyWith(tracks: stampAlbumTracks(album.tracks, ratings));
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.read(appStateProvider.notifier);
    final target =
        widget.item ??
        ref.watch(navigationProvider.select((s) => s.detailItem));
    if (target == null) return const SizedBox.shrink();

    final albumValue = ref.watch(albumDetailProvider(target.browseId));
    final ratings = ref.watch(ratingsSnapshotProvider);

    if (albumValue case AsyncLoading()) {
      return const _AlbumSkeleton();
    }
    if (albumValue case AsyncError(:final error)) {
      return Center(
        child: ErrorBox(
          message: friendlyError(error),
          onRetry: () =>
              ref.read(albumDetailProvider(target.browseId).notifier).refresh(),
        ),
      );
    }
    final album = albumValue.value;
    if (album == null) {
      return Center(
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

    final stamped = _withRatings(album, ratings);
    final body = AlbumPlaylistView(
      title: stamped.title.isNotEmpty ? stamped.title : target.title,
      subtitle: stamped.subtitle.isNotEmpty
          ? stamped.subtitle
          : target.subtitle,
      description: stamped.description,
      art: stamped.artworkOr(target),
      owner: stamped.artist,
      tracks: stamped.tracks,
      numbered: true,
      isAlbum: true,
      showViews: true,
      topPadding: 16,
      sort: _sort,
      onSortChanged: (value) => setState(() => _sort = value),
    );

    final title = stamped.title.isNotEmpty ? stamped.title : target.title;
    final artUrl = stamped.artworkOr(target);

    final paletteTick = ref.watch(paletteTickProvider);

    return CoverAccent(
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
                tick: paletteTick,
              ),
            ),
          SafeArea(
            bottom: false,
            child: _DetailScrollFade(
              title: title,
              onBack: state.goBack,
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SyncingIndicator(syncing: albumValue.isRefreshing),
                  DetailMenuButton(
                    item: target,
                    title: title,
                    tracks: tracksInSortOrder(stamped.tracks, _sort),
                    album: stamped,
                  ),
                ],
              ),
              body: body,
            ),
          ),
        ],
      ),
    );
  }
}

/// Album/playlist detail body under the top bar, with the same collapsing
/// header and scroll fade as the other detail pages.
class _DetailScrollFade extends StatefulWidget {
  const _DetailScrollFade({
    required this.title,
    required this.onBack,
    required this.trailing,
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

/// Skeleton album page: the same panel as the loaded view with placeholder
/// songs, so rows reveal in place.
class _AlbumSkeleton extends StatelessWidget {
  const _AlbumSkeleton();

  @override
  Widget build(BuildContext context) {
    return const Skeletonizer(
      enableSwitchAnimation: true,
      child: AlbumPlaylistView(
        title: 'Loading songs',
        subtitle: '',
        description: '',
        art: null,
        owner: null,
        tracks: placeholderTracks,
        numbered: true,
        isAlbum: true,
      ),
    );
  }
}
