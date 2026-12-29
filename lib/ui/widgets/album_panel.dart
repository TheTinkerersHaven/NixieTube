// Shared album/playlist panel: left art column (vertically centered),
// right sortable track list. One view for album detail and playlist
// detail.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/sys/haptics.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/state/app_state_provider.dart';
import 'package:nixietube/ui/theme.dart';
import 'package:nixietube/ui/widgets/album_panel_desktop.dart';
import 'package:nixietube/ui/widgets/album_panel_mobile.dart';
import 'package:nixietube/ui/widgets/app_message.dart';
import 'package:nixietube/ui/widgets/artwork_image.dart';

/// Album-style header reused for albums and playlists: art column + owner
/// row with creator avatar.
class AlbumPlaylistView extends ConsumerStatefulWidget {
  /// Creates the panel: a header built from the text, [art] and [owner], above
  /// the list of [tracks].
  const AlbumPlaylistView({
    super.key,
    required this.title,
    required this.subtitle,
    required this.description,
    required this.art,
    this.arts = const [],
    required this.owner,
    this.ownerAvatarUrl,
    required this.tracks,
    required this.numbered,
    this.isAlbum = false,
    this.topPadding = 64,
    this.listLoading = false,
    this.removable = false,
    this.onRemoveTrack,
    this.showViews = false,
    this.sort,
    this.onSortChanged,
  });

  /// The album's or playlist's name, in the header's largest text.
  final String title;

  /// The desktop header's line under the credit — kind, artist and year for an
  /// album, a song count for a saved playlist; an empty string leaves it out.
  final String subtitle;

  /// The prose below the counts, usually the album's or the playlist's own
  /// description; an empty string leaves it out, and the desktop clips a long
  /// one.
  final String description;

  /// The cover's URL; null lets the first track's artwork stand in for it.
  final String? art;

  /// Collage sources; more than one renders a 2x2 grid
  /// `PlaylistArt`, a single entry falls back to [art].
  final List<String> arts;

  /// Creator credit; see [OwnerRow] for avatar/click rules.
  final ArtistRef? owner;

  /// Avatar fallback when the owner has no channel (e.g. own account).
  final String? ownerAvatarUrl;

  /// The tracks the panel lists, in the order the backend sent them; the sort
  /// menu reorders a copy of it.
  final List<Track> tracks;

  /// Whether each row shows its place in the list.
  final bool numbered;

  /// True on album pages: the mobile header labels the card "Album"
  /// and the track rows drop the repeated cover and album name.
  final bool isAlbum;

  /// The gap the desktop list leaves above itself, so its sort bar clears a
  /// header floating over the page.
  final double topPadding;

  /// Show a spinner when [tracks] is empty and still loading.
  final bool listLoading;

  /// When true each row shows a remove action (user-editable playlists).
  final bool removable;

  /// Invoked to remove a track; only used when [removable] is true.
  final void Function(Track track)? onRemoveTrack;

  /// Shows each row's play count when the backend provided one.
  final bool showViews;

  /// The order the page is showing, when something above the panel also
  /// offers a queue action that has to match what is on screen — the detail
  /// page's ⋮ does. Null keeps the choice inside the panel.
  final int? sort;

  /// Called when the sort control changes; only used when [sort] is given,
  /// since the caller then owns the choice.
  final ValueChanged<int>? onSortChanged;

  @override
  ConsumerState<AlbumPlaylistView> createState() => _AlbumPlaylistViewState();
}

/// Covers the header tiles into its mosaic; fewer fall back to one art.
const _mosaicCovers = 4;

/// [tracks] in the order the sort control at [sort] asks for — the list the
/// panel shows, and the one a queue action above it must take, so what is on
/// screen is what lands behind the queue.
List<Track> tracksInSortOrder(List<Track> tracks, int sort) {
  final sorted = List<Track>.of(tracks);
  switch (sort) {
    case 1:
      sorted.sort((a, b) => a.title.compareTo(b.title));
    case 2:
      sorted.sort((a, b) => a.artistNames().compareTo(b.artistNames()));
    case 3:
      // Longest first, mirroring the reference client.
      sorted.sort((a, b) => b.durationSec.compareTo(a.durationSec));
  }

  return sorted;
}

class _AlbumPlaylistViewState extends ConsumerState<AlbumPlaylistView> {
  /// The sort the panel chose itself, for the hosts that do not own it.
  int _localSort = 0;

  /// The order being shown: the caller's when it gave one.
  int get _sort => widget.sort ?? _localSort;

  String? _lastArtUrl;

  // Memoized sort: re-sorts only when the sort mode or the source list
  // identity changes, so rebuilds (playing-id, account, parent) don't
  // re-copy and re-sort the queue on every frame.
  int _cachedSort = -1;
  List<Track>? _cachedSource;
  List<Track>? _cachedSorted;

  /// Walked covers, memoised on the list instance: the scan behind it
  /// touches every track and its thumbnail list, and it ran on every
  /// rebuild — opening a few thousand-track playlist paid it three or four
  /// times before anything painted.
  List<Track>? _cachedCoversFor;
  List<String>? _cachedCovers;

  List<String> get _trackCovers {
    final cached = _cachedCovers;
    if (cached != null && identical(_cachedCoversFor, widget.tracks)) {
      return cached;
    }
    _cachedCoversFor = widget.tracks;

    return _cachedCovers = widget.tracks
        .map((t) => t.displayArtwork)
        .whereType<String>()
        .where((u) => u.isNotEmpty)
        .toSet()
        .toList();
  }

  List<Track> get _sorted {
    final cached = _cachedSorted;
    if (cached != null &&
        _cachedSort == _sort &&
        identical(_cachedSource, widget.tracks)) {
      return cached;
    }
    _cachedSort = _sort;
    _cachedSource = widget.tracks;

    return _cachedSorted = tracksInSortOrder(widget.tracks, _sort);
  }

  /// Hands the chosen order to the host when it owns one, and keeps it here
  /// otherwise.
  void _setSort(int value) {
    final onChanged = widget.onSortChanged;
    if (onChanged != null) {
      onChanged(value);

      return;
    }
    setState(() => _localSort = value);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final state = ref.read(appStateProvider.notifier);
    // Trigger palette computation when the artwork URL changes.
    final trackCovers = _trackCovers;
    final artUrl =
        widget.art ?? (trackCovers.isNotEmpty ? trackCovers.first : null);
    if (artUrl != _lastArtUrl) {
      _lastArtUrl = artUrl;
      unawaited(state.ensurePalette(artUrl));
    }
  }

  @override
  Widget build(BuildContext context) {
    final tracks = _sorted;

    final trackCovers = _trackCovers;
    final effectiveArt =
        widget.art ?? (trackCovers.isNotEmpty ? trackCovers.first : null);
    final effectiveArts = widget.arts.isNotEmpty
        ? widget.arts
        : (widget.art == null && trackCovers.length >= _mosaicCovers
              ? trackCovers.take(_mosaicCovers).toList()
              : const <String>[]);

    final compact = isCompactLayout(context);
    if (compact) {
      return AlbumPlaylistViewMobile(
        title: widget.title,
        description: widget.description,
        effectiveArt: effectiveArt,
        effectiveArts: effectiveArts,
        owner: widget.owner,
        ownerAvatarUrl: widget.ownerAvatarUrl,
        tracks: widget.tracks,
        sortedTracks: tracks,
        sort: _sort,
        onSortChanged: _setSort,
        numbered: widget.numbered,
        isAlbum: widget.isAlbum,
        listLoading: widget.listLoading,
        removable: widget.removable,
        onRemoveTrack: widget.onRemoveTrack,
        showViews: widget.showViews,
      );
    }

    return AlbumPlaylistViewDesktop(
      title: widget.title,
      subtitle: widget.subtitle,
      description: widget.description,
      effectiveArt: effectiveArt,
      effectiveArts: effectiveArts,
      owner: widget.owner,
      ownerAvatarUrl: widget.ownerAvatarUrl,
      tracks: widget.tracks,
      sortedTracks: tracks,
      sort: _sort,
      onSortChanged: _setSort,
      numbered: widget.numbered,
      topPadding: widget.topPadding,
      listLoading: widget.listLoading,
      removable: widget.removable,
      onRemoveTrack: widget.onRemoveTrack,
      showViews: widget.showViews,
    );
  }
}

/// Queues a whole album or playlist behind what is already playing, and
/// says so.
///
/// The action changes nothing on the page — no row gains a state, no
/// counter moves — so the snackbar is the only evidence the press
/// landed. Starting from an empty queue is the exception: the player
/// fills in with the record, which says it louder than a snackbar.
void enqueuePanelTracks(
  BuildContext context,
  AppState state,
  List<Track> tracks,
  String sourceName,
) {
  reportEnqueue(context, state.enqueueTracks(tracks, sourceName: sourceName));
}

/// Says how a queue action went: how many songs landed, unless the press
/// started the record instead (which says it louder) or nothing landed.
void reportEnqueue(
  BuildContext context,
  ({int added, bool started}) result,
) {
  if (result.started || result.added == 0) return;
  reportAppMessage(
    context,
    result.added == 1
        ? 'Added 1 song to the queue'
        : 'Added ${result.added} songs to the queue',
    kind: AppMessageKind.success,
  );
}

/// Collage cells draw their icon at a quarter of the cell, so it keeps
/// its weight however large the artwork is.
const _cellIconDivisor = 4;

/// Icon size for a lone cover, which has no cell to divide.
const double _singleArtIconSize = 64;

/// Playlist artwork: 2x2 collage when several arts are given, single
/// artwork otherwise.
class PlaylistArt extends StatelessWidget {
  /// Creates the artwork from the collage sources in [arts] and the single
  /// cover in [art].
  const PlaylistArt({
    super.key,
    required this.art,
    required this.arts,
    required this.size,
    this.tracks = const [],
    this.radius,
  });

  /// The single cover, drawn when [arts] has nothing to tile.
  final String? art;

  /// The collage sources: two or more fill the square with a grid of cells, and
  /// a lone one falls back to [art].
  final List<String> arts;

  /// The width and height of the artwork in logical pixels; each collage cell
  /// takes half of it.
  final double size;

  /// Corner radius; defaults to [cardRadius]. Pass 0 when an outer
  /// clip already rounds the corners (e.g. a header card).
  final double? radius;

  /// Tracks behind the collage sources, when known. Cells reuse the
  /// track tile (square-cover resolution with album-art fallback) so
  /// small collage sources resolve to sharp art instead of grain;
  /// unmatched sources render plainly as before.
  final List<Track> tracks;

  Widget _cell(String? url, double tile, {double? radius, double? iconSize}) {
    Track? track;
    if (url != null) {
      for (final t in tracks) {
        if (t.displayArtwork == url) {
          track = t;
          break;
        }
      }
    }
    final r = radius ?? 0;
    final i = iconSize ?? tile / _cellIconDivisor;
    if (track != null) {
      return ArtworkImage(
        track.displayArtwork,
        size: tile,
        radius: r,
        iconSize: i,
        squareCoverKey: track.videoId,
      );
    }

    return ArtworkImage(url, size: tile, radius: r, iconSize: i);
  }

  @override
  Widget build(BuildContext context) {
    final r = radius ?? cardRadius;
    if (arts.length > 1) {
      final tile = size / 2;
      Widget cell(int index) =>
          _cell(index < arts.length ? arts[index] : null, tile);

      return ClipRRect(
        borderRadius: BorderRadius.circular(r),
        child: SizedBox(
          width: size,
          height: size,
          child: Column(
            children: [
              Expanded(
                child: Row(
                  children: [
                    Expanded(child: cell(0)),
                    Expanded(child: cell(1)),
                  ],
                ),
              ),
              Expanded(
                child: Row(
                  children: [
                    Expanded(child: cell(2)),
                    Expanded(child: cell(3)),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }

    return _cell(
      arts.isNotEmpty ? arts.first : art,
      size,
      radius: r,
      iconSize: _singleArtIconSize,
    );
  }
}

/// Creator row: channel avatar + name, clickable only for verified artist
/// pages. Plain names, own channel and non-channel credits (compilations)
/// render as static text.
class OwnerRow extends ConsumerStatefulWidget {
  /// Creates the credit row for [owner], with [fallbackAvatarUrl] standing in
  /// until the channel's own avatar is known.
  const OwnerRow({
    super.key,
    required this.owner,
    required this.fallbackAvatarUrl,
    this.avatarSize = 24,
    this.textStyle,
    this.padding,
  });

  /// The credited artist or channel; null, or a credit with no name, draws
  /// nothing at all.
  final ArtistRef? owner;

  /// The avatar shown while the channel's own is being fetched, and instead of
  /// it for a channel that has none.
  final String? fallbackAvatarUrl;

  /// Avatar diameter; the letter fallback scales with it.
  final double avatarSize;

  /// Base style for the name; the clickable/color rules still apply
  /// on top via `copyWith`.
  final TextStyle? textStyle;

  /// Outer padding; defaults to a small hit-area padding.
  final EdgeInsetsGeometry? padding;

  @override
  ConsumerState<OwnerRow> createState() => _OwnerRowState();
}

class _OwnerRowState extends ConsumerState<OwnerRow> {
  String? _avatar;
  bool _clickable = false;
  String? _resolvedId;

  String? get _channelId {
    final id = widget.owner?.browseId;

    return (id != null && id.startsWith('UC')) ? id : null;
  }

  /// Resolves the owner's avatar and whether the credit opens a page.
  ///
  /// Only called from `didChangeDependencies` and `didUpdateWidget`, whose
  /// build follows at once, so the synchronous part sets its fields
  /// directly; a `setState` returns with the first answer that lands later.
  void _load() {
    final channelId = _channelId;
    if (channelId == null) {
      _avatar = widget.fallbackAvatarUrl;
      _clickable = false;
      _resolvedId = null;

      return;
    }
    if (_resolvedId == channelId) return;
    _resolvedId = channelId;
    _avatar = widget.fallbackAvatarUrl;
    _clickable = false;

    final state = ref.read(appStateProvider.notifier);
    unawaited(
      state.artistAvatar(channelId).then((url) {
        if (!mounted || _channelId != channelId) return;
        if (url != null && url.isNotEmpty) {
          setState(() => _avatar = url);
        }
      }),
    );

    unawaited(
      state.isAuthorClickable(channelId).then((isArtist) {
        if (!mounted || _channelId != channelId) return;
        setState(() => _clickable = isArtist);
      }),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _load();
  }

  @override
  void didUpdateWidget(OwnerRow old) {
    super.didUpdateWidget(old);
    if (old.owner?.browseId != widget.owner?.browseId ||
        old.fallbackAvatarUrl != widget.fallbackAvatarUrl) {
      _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final owner = widget.owner;
    if (owner == null || owner.name.trim().isEmpty) {
      return const SizedBox.shrink();
    }
    final scheme = Theme.of(context).colorScheme;
    final avatarSize = widget.avatarSize;
    final fallback = widget.fallbackAvatarUrl;
    final avatarUrl =
        _avatar ??
        ((fallback != null && fallback.isNotEmpty) ? fallback : null);
    final avatar = avatarUrl != null && avatarUrl.isNotEmpty
        ? ArtworkImage(
            avatarUrl,
            size: avatarSize,
            circular: true,
            iconSize: avatarSize / 2,
          )
        : Container(
            width: avatarSize,
            height: avatarSize,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: scheme.surfaceContainerHigh,
            ),
            alignment: Alignment.center,
            child: Text(
              owner.name.substring(0, 1).toUpperCase(),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
                fontSize: avatarSize / 2,
              ),
            ),
          );
    final baseStyle =
        widget.textStyle ?? Theme.of(context).textTheme.bodyMedium;
    final row = Row(
      mainAxisAlignment: MainAxisAlignment.center,
      mainAxisSize: MainAxisSize.min,
      children: [
        avatar,
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            owner.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: _clickable
                ? baseStyle?.copyWith(
                    color: scheme.primary,
                    fontWeight: FontWeight.w500,
                  )
                : baseStyle?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ),
      ],
    );
    final padding =
        widget.padding ??
        (_clickable
            ? const EdgeInsets.symmetric(horizontal: 8, vertical: 4)
            : const EdgeInsets.symmetric(vertical: 4));
    if (!_clickable) {
      return Padding(padding: padding, child: row);
    }

    return InkWell(
      borderRadius: const BorderRadius.all(Radius.circular(16)),
      onTap: Haptics.tapThen(
        () => ref.read(appStateProvider.notifier).openArtist(owner),
      ),
      child: Padding(padding: padding, child: row),
    );
  }
}
