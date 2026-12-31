// Track list row: artwork, title, artist/album, duration, and an
// overflow menu. Rows stay lean on purpose: rating is one tap,
// everything else (queue, playlists, link, remove) lives in the ⋮
// spring menu and the right-click menu.

import 'dart:async' show unawaited;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:m3e_core/m3e_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/sys/haptics.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/format.dart';
import 'package:nixietube/ui/state/album_detail_providers.dart';
import 'package:nixietube/ui/state/app_state_provider.dart';
import 'package:nixietube/ui/theme.dart';
import 'package:nixietube/ui/widgets/action_sheet.dart';
import 'package:nixietube/ui/widgets/app_message.dart';
import 'package:nixietube/ui/widgets/artwork_image.dart';
import 'package:nixietube/ui/widgets/downloaded_mark.dart';
import 'package:nixietube/ui/widgets/more_menu_button.dart';
import 'package:nixietube/ui/widgets/share_action.dart';
import 'package:nixietube/ui/widgets/song_card.dart';
import 'package:nixietube/ui/widgets/track_menu_scope.dart';

/// Actions in a track row's overflow menu.
enum TrackRowAction {
  /// Queues the track to play straight after the current one, and starts it
  /// outright when nothing is playing.
  playNext,

  /// Starts a radio station seeded from this track.
  startRadio,

  /// Opens the dialog that adds the track to a playlist.
  addToPlaylist,

  /// Navigates to the track's primary artist page.
  goToArtist,

  /// Navigates to the track's album page.
  goToAlbum,

  /// Opens the track's YouTube page in the browser.
  openYoutube,

  /// Copies the track's youtu.be link to the clipboard.
  copyLink,

  /// Hands the track's link to the system share panel.
  share,

  /// Takes the track out of the playlist the row is shown in, through the
  /// host's callback.
  removeFromPlaylist,

  /// Opens the track's credits and technical details in a dialog.
  songInfo,
}

/// One track row. Rating buttons appear when [rateable] and signed in;
/// [showPlaylists] adds the dialog entry to the overflow menu, and
/// [removable] (with [onRemove]) adds the remove entry there.
class TrackRow extends ConsumerStatefulWidget {
  /// Creates a row for [track] that calls [onPlay] when the user picks it.
  const TrackRow({
    super.key,
    required this.track,
    this.index,
    this.playing = false,
    required this.onPlay,
    this.rateable = false,
    this.showPlaylists = false,
    this.removable = false,
    this.onRemove,
    this.showViews = false,
    this.preferViews = false,
    this.albumRows = false,
    this.flush = false,
    this.contextMenu = true,
    this.hovering,
    this.onMenuOpenChanged,
    this.menuItems,
  });

  /// The track the row shows and acts on.
  final Track track;

  /// The track's place in its list, drawn in the leading slot; null where the
  /// list is not numbered.
  final int? index;

  /// Whether this is the track the player is on, which tints the title and the
  /// number with the accent colour.
  final bool playing;

  /// Called when the row is tapped, which is how the track starts playing.
  final VoidCallback onPlay;

  /// Whether the like and dislike buttons show; they need a signed-in account
  /// as well.
  final bool rateable;

  /// Whether the overflow menu offers adding the track to a playlist.
  final bool showPlaylists;

  /// Shows a remove action (user-editable playlists).
  final bool removable;

  /// Called by the overflow menu's remove entry, which only appears when the
  /// row is [removable].
  final VoidCallback? onRemove;

  /// Shows the row's play count under the duration (artist top
  /// songs, album tracks) when the backend provided one.
  final bool showViews;

  /// Phones: the play count takes the trailing slot instead of the
  /// like/dislike buttons, which move into the row's menu. Artist pages
  /// rank songs by plays, so the count earns the space the thumbs took.
  final bool preferViews;

  /// Album detail rows: the hero card already shows the cover and the
  /// album name, so on phones the row drops the artwork thumbnail and
  /// the album name from the subtitle, and keeps a fixed 28dp index.
  final bool albumRows;

  /// On phones, drops the row's side padding so its content lines up
  /// with a header that sits flush on the same edge (the artist page's
  /// section header) instead of keeping the 12dp gutter.
  final bool flush;

  /// Whether right-click opens the overflow menu.
  final bool contextMenu;

  /// Builds the entries of this row's menu, both the ⋮ and the right-click
  /// one. Null falls back to [trackMenuItems], which is what a row standing
  /// on its own uses; a host that owns the row (Up next) passes its own list
  /// so the two surfaces cannot drift into two different menus.
  final List<Widget> Function(BuildContext context)? menuItems;

  /// When non-null, the row uses this hover state instead of tracking
  /// its own. Hosts that wrap the row together with a sibling control
  /// (the Up next drag handle) pass it so both reveal and hide as one.
  final bool? hovering;

  /// Notifies the host when this row's overflow menu opens or closes,
  /// so sibling controls (e.g. the Up next drag handle) can stay
  /// revealed alongside the ⋮ button.
  final ValueChanged<bool>? onMenuOpenChanged;
  @override
  ConsumerState<TrackRow> createState() => _TrackRowState();
}

class _TrackRowState extends ConsumerState<TrackRow>
    with TrackMenuHost<TrackRow> {
  final GlobalKey _anchorKey = GlobalKey();
  final GlobalKey _moreKey = GlobalKey();

  bool _hovering = false;
  bool _menuOpen = false;

  /// The row's ⋮ menu, kept for as long as nothing it shows changes.
  ///
  /// The items are a dozen widgets, and this row is rebuilt on every scroll
  /// frame, on every playing-id change and once per step of a page's accent
  /// wash — while the menu itself opens rarely. The key is everything the
  /// items read: the like state (which flips an entry's wording), the
  /// rating, and the flags that add or drop one. Anything else reuses the
  /// list, so a rebuild costs one record comparison instead of a menu.
  (Object, List<Widget>)? _menu;
  List<Widget> _latestMenuItems = const [];

  void _openMobileSheet(List<Widget> items) {
    setState(() => _menuOpen = true);
    widget.onMenuOpenChanged?.call(true);
    unawaited(
      showActionSheet(
        context,
        menuItems: items,
        title: widget.track.title,
        subtitle: widget.track.artistNames(),
        artworkUrl: widget.track.displayArtwork,
        squareCoverKey: widget.track.videoId,
        onClose: () {
          if (mounted) {
            setState(() => _menuOpen = false);
            widget.onMenuOpenChanged?.call(false);
          }
        },
      ),
    );
  }

  void _openMoreMenu() {
    if (useMobileActionSheet(context)) {
      _openMobileSheet(_latestMenuItems);

      return;
    }
    setState(() => _menuOpen = true);
    widget.onMenuOpenChanged?.call(true);
    final buttonBox = _moreKey.currentContext?.findRenderObject() as RenderBox?;
    if (buttonBox != null && buttonBox.hasSize) {
      final globalBottomRight = buttonBox.localToGlobal(
        Offset(buttonBox.size.width, buttonBox.size.height),
      );
      if (openRootContextMenu(
        context,
        items: _latestMenuItems,
        globalPosition: globalBottomRight,
        onClose: () {
          if (mounted) {
            setState(() => _menuOpen = false);
            widget.onMenuOpenChanged?.call(false);
          }
        },
      )) {
        return;
      }
      final anchorBox =
          _anchorKey.currentContext?.findRenderObject() as RenderBox?;
      if (anchorBox != null && anchorBox.hasSize) {
        final local = anchorBox.globalToLocal(globalBottomRight);
        openTrackMenu(context, menuController, position: local);

        return;
      }
    }
    openTrackMenu(context, menuController);
  }

  String? get _viewsLabel {
    if (!widget.showViews) return null;
    final v = widget.track.views.trim();

    return v.isEmpty ? null : v;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final track = widget.track;
    final index = widget.index;
    final playing = widget.playing;
    final onPlay = widget.onPlay;
    final rateable = widget.rateable;
    final contextMenu = widget.contextMenu;
    final signedIn = ref.watch(
      accountStateProvider.select((s) => s.account != null),
    );
    final liked = ref.watch(
      ratingsSnapshotProvider.select(
        (s) => s.ratings[track.videoId] == RatingStatus.like,
      ),
    );
    // A host that wraps the row and a sibling control shares one hover
    // state with it, so both reveal together.
    final hovering = (widget.hovering ?? _hovering) || _menuOpen;
    // Phones cannot fit the duration column and both thumb buttons
    // beside a readable title: drop the play-count column and the
    // separate duration, fold the duration into the subtitle, and use
    // slightly smaller art and index so long titles survive. Album rows
    // additionally drop the artwork (the hero card carries the cover)
    // and the album name, and keep a fixed 28dp index.
    final compact = isCompactLayout(context);
    final albumRows = widget.albumRows;
    // A phone row has room for one trailing thing: on pages that rank songs
    // by plays, that thing is the count, and the thumbs move to the menu.
    final viewsLabel = _viewsLabel;
    final viewsAsTrailing = compact && widget.preferViews && viewsLabel != null;
    final subtitle = [
      track.artistNames(),
      if (!albumRows) track.album?.name ?? '',
      if (compact && track.durationSec > 0) formatDuration(track.durationSec),
    ].where((s) => s.trim().isNotEmpty).join(' • ');
    final tile = ListTile(
      // On phones the trailing like/dislike/⋮ buttons each carry 12dp
      // of icon inset, so the row pads its left side by the same 12dp:
      // artwork and icons then sit evenly inside the list's margins.
      // Hosts whose header sits flush with the list edge (the artist
      // page's section header) set [flush] instead, so the rows line up
      // with the header without an extra gutter.
      contentPadding: compact
          ? (widget.flush ? EdgeInsets.zero : const EdgeInsets.only(left: 12))
          : const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      visualDensity: compact ? VisualDensity.compact : null,
      onTap: Haptics.tapThen(onPlay),
      leading: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (index != null)
            SizedBox(
              width: compact && !albumRows ? 20 : 28,
              child: Text(
                '$index',
                textAlign: TextAlign.left,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: playing ? scheme.primary : scheme.onSurfaceVariant,
                ),
              ),
            ),
          if (!(compact && albumRows))
            ArtworkImage(
              track.displayArtwork,
              size: compact ? 44 : 48,
              radius: rowArtRadius,
              iconSize: compact ? 22 : 24,
              squareCoverKey: track.videoId,
            ),
        ],
      ),
      title: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              track.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                color: playing ? scheme.primary : scheme.onSurface,
              ),
            ),
          ),
          DownloadedMark(videoId: track.videoId),
        ],
      ),
      subtitle: subtitle.isEmpty && !track.explicit
          ? null
          : Text.rich(
              TextSpan(
                children: [
                  if (track.explicit)
                    WidgetSpan(
                      alignment: PlaceholderAlignment.middle,
                      child: Padding(
                        padding: const EdgeInsets.only(right: 4),
                        child: Icon(
                          Icons.explicit,
                          size: 14,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  TextSpan(text: subtitle),
                ],
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodyMedium
                  ?.copyWith(color: scheme.onSurfaceVariant),
            ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          // Duration/plays sit left of the action buttons, in open
          // space instead of crammed into the row's far corner. On
          // phones the duration lives in the subtitle, so this column
          // would only steal width from the title.
          if (viewsAsTrailing)
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 96),
                child: Text(
                  viewsLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(color: scheme.onSurfaceVariant),
                ),
              ),
            ),
          if (!compact && (track.durationSec > 0 || viewsLabel != null))
            SizedBox(
              width: 72,
              child: Padding(
                padding: const EdgeInsets.only(right: 4),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    if (track.durationSec > 0)
                      Text(
                        formatDuration(track.durationSec),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    if (viewsLabel != null)
                      Text(
                        viewsLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                  ],
                ),
              ),
            ),
          if (rateable && signedIn && !viewsAsTrailing) ...[
            IconButton(
              icon: Icon(
                liked ? Icons.thumb_up_rounded : Icons.thumb_up_outlined,
              ),
              tooltip: liked ? 'Remove like' : 'Like',
              color: liked ? scheme.primary : scheme.onSurface,
              onPressed: () {
                final next = !liked;
                Haptics.toggle(next);
                unawaited(
                  ref
                      .read(appStateProvider.notifier)
                      .rateTrackFeedback(
                        context,
                        track.videoId,
                        next ? RatingStatus.like : RatingStatus.indifferent,
                        track: track,
                      ),
                );
              },
            ),
            IconButton(
              icon: Icon(
                track.rating == RatingStatus.dislike
                    ? Icons.thumb_down_rounded
                    : Icons.thumb_down_outlined,
              ),
              tooltip: track.rating == RatingStatus.dislike
                  ? 'Remove dislike'
                  : 'Dislike',
              color: track.rating == RatingStatus.dislike
                  ? scheme.primary
                  : scheme.onSurface,
              onPressed: () {
                final next = track.rating != RatingStatus.dislike;
                Haptics.toggle(next);
                unawaited(
                  ref
                      .read(appStateProvider.notifier)
                      .rateTrackFeedback(
                        context,
                        track.videoId,
                        next ? RatingStatus.dislike : RatingStatus.indifferent,
                        track: track,
                      ),
                );
              },
            ),
          ] else if (!viewsAsTrailing) ...[
            if (track.rating == RatingStatus.like ||
                track.rating == RatingStatus.dislike)
              // Same 48dp box as the buttons, so the static icon keeps
              // the same right inset they have.
              SizedBox(
                width: 48,
                height: 48,
                child: Center(
                  child: Icon(
                    track.rating == RatingStatus.dislike
                        ? Icons.thumb_down_rounded
                        : Icons.thumb_up_rounded,
                    color: scheme.primary,
                  ),
                ),
              ),
          ],
          AnimatedSize(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutBack,
            child: hovering
                ? moreMenuIcon(
                    key: _moreKey,
                    color: scheme.onSurfaceVariant,
                    onPressed: Haptics.tapThen(_openMoreMenu),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
    // Hosts with their own row menu (Up Next) opt out so the row-local
    // right-click does not compete with the host's. When the host supplies
    // [hovering], it owns the hover region.
    final hovered = widget.hovering != null
        ? tile
        : MouseRegion(
            onEnter: (_) => setState(() => _hovering = true),
            onExit: (_) => setState(() => _hovering = false),
            child: tile,
          );
    // Reparenting the tile through a global key keeps its state (notably
    // the artwork decode) alive when the anchor is dropped for a menu swap.
    final card = KeyedSubtree(key: menuChildKey, child: hovered);
    // Wrap every row in an M3E menu anchor so the ⋮ button (and, when
    // enabled, right-click) opens the M3E popup menu instead of the
    // old spring pill stack. While another menu is open, drop the anchor:
    // its dispose removes the overlay at once, with no jumpy close.
    final showAnchor = anchorWanted;
    updateAnchorVisibility(showAnchor);
    // Phones that spent the trailing slot on the play count keep rating
    // reachable here.
    final menuRating = viewsAsTrailing && rateable && signedIn;
    final menuKey = (
      track.videoId,
      liked,
      track.rating,
      signedIn,
      widget.showPlaylists,
      menuRating,
      widget.removable,
    );
    final menu = _menu;
    final own = widget.menuItems;
    // A host's list is built fresh: it closes over the row's place in a
    // queue, and the memo below is keyed on this row's own state only.
    final menuItems = own != null
        ? own(context)
        : menu != null && menu.$1 == menuKey
        ? menu.$2
        : (_menu = (
            menuKey,
            trackMenuItems(
              context,
              track,
              showPlaylists: widget.showPlaylists,
              showRating: menuRating,
              onRemove: widget.removable ? widget.onRemove : null,
            ),
          )).$2;
    _latestMenuItems = menuItems;
    final anchored = showAnchor
        ? M3EMenuAnchor(
            key: _anchorKey,
            controller: menuController,
            alignmentOffset: cursorMenuAlignmentOffset,
            menuChildren: menuItems,
            onClose: () {
              closeTrackMenu(context, menuController);
              if (mounted) {
                setState(() => _menuOpen = false);
                widget.onMenuOpenChanged?.call(false);
              }
            },
            builder: (ctx, controller, _) => card,
            // Translucent: a right-click on another row must reach that row
            // (the coordinator then closes this menu). Primary taps still
            // land on the barrier, which dismisses the menu as before.
            consumeOutsideTaps: false,
            child: card,
          )
        : card;
    // A host that owns the row menu (Up Next) owns it on a phone too: the
    // row must not wire a long press to a *different* menu underneath it,
    // which is what made the queue sheet's own actions (remove, play next)
    // unreachable by touch.
    if (!contextMenu) return anchored;

    // A touch host has no hover for the ⋮ and no right-click: the hold
    // opens the menu there at any width, and a narrow window keeps it too.
    return GestureDetector(
      onSecondaryTapDown: contextMenu
          ? (details) {
              Haptics.contextClick();
              if (openRootContextMenu(
                context,
                items: menuItems,
                globalPosition: details.globalPosition,
                onClose: () {
                  if (mounted) {
                    setState(() => _menuOpen = false);
                    widget.onMenuOpenChanged?.call(false);
                  }
                },
              )) {
                setState(() => _menuOpen = true);
                widget.onMenuOpenChanged?.call(true);

                return;
              }
              openTrackMenu(
                context,
                menuController,
                position: details.localPosition,
              );
            }
          : null,
      onLongPressStart: holdOpensMenu(context)
          ? (details) {
              Haptics.longPress();
              if (useMobileActionSheet(context)) {
                _openMobileSheet(menuItems);

                return;
              }
              openTrackMenu(
                context,
                menuController,
                position: details.localPosition,
              );
            }
          : null,
      child: anchored,
    );
  }
}

/// Menu entries for a track's overflow menu: the row's ⋮ button and the
/// rail cards' right-click both use these, so the two never drift apart.
List<Widget> trackMenuItems(
  BuildContext context,
  Track track, {
  bool showPlaylists = true,
  bool showRating = false,
  VoidCallback? onRemove,
}) {
  final state = ProviderScope.containerOf(context, listen: false).read(
    appStateProvider.notifier,
  );

  /// Rates [track] the way the row's thumb buttons do.
  M3EMenuItemButton rating(
    RatingStatus target, {
    required IconData icon,
    required String label,
  }) {
    return M3EMenuItemButton(
      onPressed: () {
        Haptics.toggle(target != RatingStatus.indifferent);
        unawaited(
          state.rateTrackFeedback(context, track.videoId, target, track: track),
        );
      },
      leadingIcon: Icon(icon),
      child: Text(label),
    );
  }

  final liked = state.isLiked(track.videoId);

  return [
    M3EMenuItemButton(
      onPressed: Haptics.tapThen(
        () => runTrackAction(context, state, TrackRowAction.playNext, track),
      ),
      leadingIcon: const Icon(Icons.playlist_play_rounded),
      child: const Text('Play next'),
    ),
    M3EMenuItemButton(
      onPressed: Haptics.tapThen(
        () => runTrackAction(context, state, TrackRowAction.startRadio, track),
      ),
      leadingIcon: const Icon(Icons.radio_rounded),
      child: const Text('Start radio'),
    ),
    if (showRating) ...[
      if (liked)
        rating(
          RatingStatus.indifferent,
          icon: Icons.thumb_up_rounded,
          label: 'Remove like',
        )
      else
        rating(
          RatingStatus.like,
          icon: Icons.thumb_up_outlined,
          label: 'Like',
        ),
      if (track.rating == RatingStatus.dislike)
        rating(
          RatingStatus.indifferent,
          icon: Icons.thumb_down_rounded,
          label: 'Remove dislike',
        )
      else
        rating(
          RatingStatus.dislike,
          icon: Icons.thumb_down_outlined,
          label: 'Dislike',
        ),
    ],
    if (showPlaylists)
      M3EMenuItemButton(
        onPressed: () => runTrackAction(
          context,
          state,
          TrackRowAction.addToPlaylist,
          track,
        ),
        leadingIcon: const Icon(Icons.playlist_add_rounded),
        child: const Text('Add to playlist'),
      ),
    ...downloadMenuItems(state, track),
    if (track.artists.isNotEmpty)
      M3EMenuItemButton(
        onPressed: Haptics.tapThen(
          () =>
              runTrackAction(context, state, TrackRowAction.goToArtist, track),
        ),
        leadingIcon: const Icon(Icons.person_outline_rounded),
        child: const Text('Go to artist'),
      ),
    if (track.album?.browseId != null)
      M3EMenuItemButton(
        onPressed: Haptics.tapThen(
          () => runTrackAction(context, state, TrackRowAction.goToAlbum, track),
        ),
        leadingIcon: const Icon(Icons.album_outlined),
        child: const Text('Go to album'),
      ),
    M3EMenuItemButton(
      onPressed: Haptics.tapThen(
        () => runTrackAction(context, state, TrackRowAction.openYoutube, track),
      ),
      leadingIcon: const Icon(Icons.open_in_new_rounded),
      child: const Text('Open in YouTube'),
    ),
    if (shareEntryAvailable())
      M3EMenuItemButton(
        onPressed: Haptics.tapThen(
          () => runTrackAction(context, state, TrackRowAction.share, track),
        ),
        leadingIcon: const Icon(Icons.share_rounded),
        child: const Text('Share'),
      ),
    M3EMenuItemButton(
      onPressed: Haptics.tapThen(
        () => runTrackAction(context, state, TrackRowAction.copyLink, track),
      ),
      leadingIcon: const Icon(Icons.link_rounded),
      child: const Text('Copy link'),
    ),
    M3EMenuItemButton(
      onPressed: () =>
          runTrackAction(context, state, TrackRowAction.songInfo, track),
      leadingIcon: const Icon(Icons.info_outline_rounded),
      child: const Text('Song info'),
    ),
    if (onRemove != null)
      M3EMenuItemButton(
        onPressed: Haptics.tapThen(
          () => runTrackAction(
            context,
            state,
            TrackRowAction.removeFromPlaylist,
            track,
            onRemove: onRemove,
          ),
        ),
        leadingIcon: const Icon(Icons.remove_circle_outline_rounded),
        child: const Text('Remove from playlist'),
      ),
  ];
}

/// Where [track] stands as a download, as a track menu shows it: the label,
/// the icon, and what pressing it does — null while a download is in flight,
/// because that entry reports rather than restarts it.
///
/// Null as a whole while the audio cache is off, so no menu offers a
/// download nobody can make. Every menu that lists a track shares this, so
/// the row, the card and the Now Playing ⋮ all say the same thing, and a
/// download asked for here takes the song's lyrics with it.
({String label, IconData icon, VoidCallback? onTap})? downloadEntry(
  AppState state,
  Track track,
) {
  final downloads = state.downloads;
  if (downloads == null || !downloads.enabled) return null;
  final videoId = track.videoId;
  if (downloads.isDownloaded(videoId)) {
    return (
      label: 'Remove download',
      icon: Icons.download_done_rounded,
      onTap: () => downloads.remove(videoId),
    );
  }
  if (downloads.isDownloading(videoId)) {
    return (
      label: 'Downloading…',
      icon: Icons.downloading_rounded,
      onTap: null,
    );
  }

  return (
    label: 'Download',
    icon: Icons.download_rounded,
    onTap: () => unawaited(state.downloadTrack(track)),
  );
}

/// The download entries a track menu carries: none at all while the audio
/// cache is off, and otherwise one line saying where the track stands.
List<Widget> downloadMenuItems(AppState state, Track track) {
  final entry = downloadEntry(state, track);
  if (entry == null) return const [];

  return [
    M3EMenuItemButton(
      onPressed: Haptics.tapThen(entry.onTap),
      leadingIcon: Icon(entry.icon),
      child: Text(entry.label),
    ),
  ];
}

/// Runs one [TrackRowAction] for [track]. Shared by the row and the rail
/// cards so both menus behave identically.
void runTrackAction(
  BuildContext context,
  AppState state,
  TrackRowAction action,
  Track track, {
  VoidCallback? onRemove,
}) {
  switch (action) {
    case TrackRowAction.playNext:
      if (state.player.state.current == null) {
        state.player.playTracks([track]);
      } else {
        state.player.enqueueNext(track);
        if (context.mounted) {
          reportAppMessage(
            context,
            'Queued next',
            kind: AppMessageKind.success,
          );
        }
      }
    case TrackRowAction.startRadio:
      unawaited(
        state.startRadio(track).then((result) {
          if (!context.mounted) return;
          if (!result.loaded) {
            reportAppMessage(
              context,
              "Couldn't start radio — check your connection.",
              kind: AppMessageKind.failure,
            );
          } else {
            reportAppMessage(
              context,
              'Radio started (${result.queued} queued)',
              kind: AppMessageKind.success,
            );
          }
        }),
      );
    case TrackRowAction.addToPlaylist:
      unawaited(state.openPlaylistDialog(track));
    case TrackRowAction.goToArtist:
      if (track.artists.isEmpty) return;
      state.closeNow();
      unawaited(state.openArtist(track.artists.first, track));
    case TrackRowAction.goToAlbum:
      final album = track.album;
      if (album == null || album.browseId == null) return;
      state.closeNow();
      unawaited(state.openAlbum(track, album));
    case TrackRowAction.openYoutube:
      unawaited(
        state.openUrl('https://www.youtube.com/watch?v=${track.videoId}'),
      );
    case TrackRowAction.copyLink:
      unawaited(
        Clipboard.setData(
          ClipboardData(text: 'https://youtu.be/${track.videoId}'),
        ),
      );
      if (context.mounted) {
        reportAppMessage(
          context,
          'Link copied to clipboard.',
          kind: AppMessageKind.success,
        );
      }
    case TrackRowAction.share:
      unawaited(
        shareOrCopy(
          context,
          shareTextForTrack(track, template: shareTemplateOf(context)),
          subject: track.title,
        ),
      );
    case TrackRowAction.songInfo:
      if (!context.mounted) return;
      unawaited(showSongCard(context, track));
    case TrackRowAction.removeFromPlaylist:
      onRemove?.call();
  }
}
