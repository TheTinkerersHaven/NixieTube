// Artist and playlist detail pages owned by Riverpod.
//
// The repositories own catalogue responses; the providers own the open
// page's loading and refresh state. The screen combines the page with the
// rating snapshot, and refreshes the page when the liked list changes.

import 'dart:async' show unawaited;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/screens/artist_screen.dart';
import 'package:nixietube/ui/state/album_detail_providers.dart'
    show ratingsSnapshotProvider;
import 'package:nixietube/ui/state/app_state_provider.dart';
import 'package:nixietube/ui/state/artist_playlist_providers.dart';
import 'package:nixietube/ui/state/navigation_providers.dart';
import 'package:nixietube/ui/theme.dart';
import 'package:nixietube/ui/widgets/album_panel.dart';
import 'package:nixietube/ui/widgets/detail_header.dart';
import 'package:nixietube/ui/widgets/detail_menu.dart';
import 'package:nixietube/ui/widgets/loading_placeholders.dart';
import 'package:nixietube/ui/widgets/palette_backdrop.dart';
import 'package:nixietube/ui/widgets/rails.dart';
import 'package:nixietube/ui/widgets/syncing_indicator.dart';
import 'package:skeletonizer/skeletonizer.dart';

/// Artist or playlist detail page for one browse item.
class ArtistPlaylistDetailScreen extends ConsumerStatefulWidget {
  /// Creates the page for [item], or for the current navigation entry when
  /// null.
  const ArtistPlaylistDetailScreen({super.key, this.item});

  /// The page's browse item. Null reads the current entry.
  final BrowseItem? item;

  @override
  ConsumerState<ArtistPlaylistDetailScreen> createState() =>
      _ArtistPlaylistDetailScreenState();
}

class _ArtistPlaylistDetailScreenState
    extends ConsumerState<ArtistPlaylistDetailScreen> {
  /// The order the track list is showing, as the panel's sort control sets
  /// it; the ⋮ menu above the panel queues the record in that order.
  int _sort = 0;

  /// The liked page is a view of the library, so a like or a library
  /// reload refreshes it rather than serving a stale copy.
  void _onLikedRevision() {
    final target = widget.item ?? ref.read(navigationProvider).detailItem;
    if (target != null && playlistIdFrom(target.browseId) == likedPlaylistId) {
      unawaited(ref.read(playlistDetailProvider(target).notifier).refresh());
    }
  }

  /// Playlist edits — a removed row, a dialog toggle — bump the playlist
  /// revision, so an open page refetches its membership.
  void _onPlaylistRevision() {
    final target = widget.item ?? ref.read(navigationProvider).detailItem;
    if (target != null && !target.browseId.startsWith('UC')) {
      unawaited(ref.read(playlistDetailProvider(target).notifier).refresh());
    }
  }

  @override
  Widget build(BuildContext context) {
    // A like or a playlist edit bumps the matching revision; the open page
    // refetches through its provider's notifier rather than a listener
    // held by hand.
    ref.listen(
      likedRevisionProvider,
      (_, _) => _onLikedRevision(),
    );
    ref.listen(
      playlistRevisionProvider,
      (_, _) => _onPlaylistRevision(),
    );

    final state = ref.read(appStateProvider.notifier);
    // The palette tick is watched, so a computed palette repaints this
    // page without a full app-state notification.
    final paletteTick = ref.watch(paletteTickProvider);
    final target =
        widget.item ??
        ref.watch(navigationProvider.select((s) => s.detailItem));
    if (target == null) return const SizedBox.shrink();

    final isPlaylist = !target.browseId.startsWith('UC');
    final ratings = ref.watch(ratingsSnapshotProvider);

    if (isPlaylist) {
      final playlistValue = ref.watch(playlistDetailProvider(target));
      if (playlistValue case AsyncLoading()) {
        return const _PlaylistSkeleton();
      }
      if (playlistValue case AsyncError(:final error)) {
        return Center(
          child: ErrorBox(
            message: friendlyError(error),
            onRetry: () =>
                ref.read(playlistDetailProvider(target).notifier).refresh(),
          ),
        );
      }
      final playlist = playlistValue.value;
      final stamped = switch (playlist) {
        final PlaylistDetail detail => detail.copyWith(
          tracks: stampTracks(detail.tracks, ratings),
        ),
        null => null,
      };

      return _playlistChrome(
        state: state,
        paletteTick: paletteTick,
        target: target,
        playlist: stamped,
        body: stamped == null
            ? _noDetails(context)
            : AlbumPlaylistView(
                title: stamped.title.isNotEmpty ? stamped.title : target.title,
                subtitle: stamped.subtitle.isNotEmpty
                    ? stamped.subtitle
                    : target.subtitle,
                description: '',
                art: stamped.artworkOr(target),
                owner: stamped.author,
                tracks: stamped.tracks,
                numbered: false,
                sort: _sort,
                onSortChanged: (value) => setState(() => _sort = value),
                topPadding: 16,
                removable: stamped.editable,
                onRemoveTrack: stamped.editable && stamped.id.isNotEmpty
                    ? (track) => state.removeTrackFromPlaylist(
                        stamped.id,
                        track,
                      )
                    : null,
              ),
        onChanged: stamped == null ? null : () => _refreshPage(ref, target),
        sort: _sort,
        syncing: playlistValue.isRefreshing,
      );
    }

    final artistValue = ref.watch(
      artistDetailProvider((
        id: target.browseId,
        params: target.browseParams,
      )),
    );

    if (artistValue case AsyncLoading()) {
      return const ArtistScreenSkeleton();
    }
    if (artistValue case AsyncError(:final error)) {
      return Center(
        child: ErrorBox(
          message: friendlyError(error),
          onRetry: () => ref
              .read(
                artistDetailProvider((
                  id: target.browseId,
                  params: target.browseParams,
                )).notifier,
              )
              .refresh(),
        ),
      );
    }
    final artist = artistValue.value;
    if (artist == null) {
      return _playlistChrome(
        state: state,
        paletteTick: paletteTick,
        target: target,
        playlist: null,
        body: _noDetails(context),
        onChanged: null,
        sort: _sort,
      );
    }

    return ArtistScreen(
      artist: artist.copyWith(
        topSongs: stampTracks(artist.topSongs, ratings),
      ),
    );
  }
}

/// Refreshes an open playlist page, bypassing its repository cache.
void _refreshPage(WidgetRef ref, BrowseItem item) {
  unawaited(ref.read(playlistDetailProvider(item).notifier).refresh());
}

/// The art a playlist page washes itself with: the page's own cover, else
/// the first track cover, else the thumbnail the caller opened it from.
String? _artUrlFor(PlaylistDetail? playlist, BrowseItem target) {
  final own = playlist?.artworkOr(target);
  if (own != null) return own;
  final covers = (playlist?.tracks ?? const <Track>[])
      .map((track) => track.displayArtwork)
      .whereType<String>()
      .where((url) => url.isNotEmpty)
      .toSet()
      .toList();

  return covers.isEmpty ? null : covers.first;
}

/// The playlist page's cover/header chrome, shared by loaded and empty
/// states.
Widget _playlistChrome({
  required AppState state,
  required int? paletteTick,
  required BrowseItem target,
  required PlaylistDetail? playlist,
  required Widget body,
  required VoidCallback? onChanged,
  required int sort,
  bool syncing = false,
}) {
  final playlistTitle = playlist?.title ?? '';
  final title = playlistTitle.isNotEmpty ? playlistTitle : target.title;
  final artUrl = _artUrlFor(playlist, target);
  final tracks = playlist?.tracks ?? const <Track>[];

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
                SyncingIndicator(syncing: syncing),
                DetailMenuButton(
                  item: target,
                  title: title,
                  tracks: tracksInSortOrder(tracks, sort),
                  playlist: playlist,
                  onChanged: onChanged,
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

/// The placeholder shown when a page has no catalogue payload.
Widget _noDetails(BuildContext context) {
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

/// Playlist skeleton: placeholder rows in the playlist layout.
class _PlaylistSkeleton extends StatelessWidget {
  const _PlaylistSkeleton();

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
        numbered: false,
      ),
    );
  }
}
