// Mobile album and playlist panel: hero glass card, action row and
// tracklist header scrolling as one unified view with the tracks.

import 'package:m3e_core/m3e_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/format.dart';
import 'package:nixietube/ui/theme.dart';
import 'package:nixietube/ui/widgets/album_panel.dart';
import 'package:nixietube/ui/widgets/loading_placeholders.dart';
import 'package:nixietube/ui/widgets/track_row.dart';
import 'package:provider/provider.dart';
import 'package:silky_scroll/silky_scroll.dart';
import 'package:skeletonizer/skeletonizer.dart';

/// Horizontal outer margin shared by the hero card, the action row,
/// the tracklist header and the track rows.
const double _headerMargin = 16;

/// Mobile stacked layout for albums and playlists, scrolling as a single
/// unified view with the tracks.
class AlbumPlaylistViewMobile extends StatelessWidget {
  /// Creates the phone panel: a hero card and the action row above the
  /// list of `sortedTracks`, all scrolling as one view.
  const AlbumPlaylistViewMobile({
    super.key,
    required this.title,
    required this.description,
    required this.effectiveArt,
    required this.effectiveArts,
    required this.owner,
    required this.ownerAvatarUrl,
    required this.tracks,
    required this.sortedTracks,
    required this.sort,
    required this.onSortChanged,
    required this.numbered,
    required this.isAlbum,
    required this.listLoading,
    required this.removable,
    required this.onRemoveTrack,
    required this.showViews,
  });

  /// The album's or playlist's name, set in the hero card's largest text.
  final String title;

  /// The album's or playlist's own prose under the action row; clipped
  /// after 280 characters, and left out when it is blank.
  final String description;

  /// The single cover already resolved from the panel's art and its first
  /// track's artwork; null draws the placeholder.
  final String? effectiveArt;

  /// Collage sources for the hero cover: two or more tile as a grid, and
  /// an empty list falls back to `effectiveArt`.
  final List<String> effectiveArts;

  /// The creator credit under the title; nothing is drawn when it is null
  /// or nameless.
  final ArtistRef? owner;

  /// Avatar shown until the owner's own channel avatar is known.
  final String? ownerAvatarUrl;

  /// Every track of the album or playlist, unsorted: the header counts and
  /// sums these.
  final List<Track> tracks;

  /// The tracks the list shows, already in display order; the play and
  /// shuffle buttons act on this copy.
  final List<Track> sortedTracks;

  /// Which sort the header names, as an index into the Default, Title,
  /// Artist and Duration menu.
  final int sort;

  /// Called when the user picks another sort order.
  final ValueChanged<int> onSortChanged;

  /// Whether each row shows its place in the list.
  final bool numbered;

  /// True on album pages: the header counts an album, and the rows drop
  /// the repeated cover and album name.
  final bool isAlbum;

  /// Whether the list is still loading: while no track has arrived,
  /// placeholder rows shimmer under the header.
  final bool listLoading;

  /// Whether each row offers a remove action (user-editable playlists).
  final bool removable;

  /// Invoked with the track to remove; only used when `removable` is true.
  final void Function(Track track)? onRemoveTrack;

  /// Whether each row shows its play count when the backend provided one.
  final bool showViews;

  @override
  Widget build(BuildContext context) {
    final state = context.read<AppState>();
    final scheme = Theme.of(context).colorScheme;
    final playingId = context.select<AppState, String?>(
      (s) => s.playerState.current?.videoId,
    );
    final account = context.select<AppState, String?>((s) => s.account);
    final totalSec = tracks.fold(0, (n, t) => n + t.durationSec);

    const sortLabels = ['Default', 'Title', 'Artist', 'Duration'];

    // Compact "Sort: <mode>" pill chip. Four labels across a 400dp
    // phone would each get ~90dp, so the options live in the menu and
    // the chip keeps only the current one.
    Widget sortChip() {
      return SizedBox(
        height: 32,
        child: M3EPopupMenuButton<int>(
          tooltip: 'Sort order',
          initialValue: sort,
          itemBuilder: (context) => [
            for (var i = 0; i < sortLabels.length; i++)
              M3EPopupMenuItem<int>(value: i, child: Text(sortLabels[i])),
          ],
          onSelected: onSortChanged,
          // A compact pill trigger: tight 32dp box, snug horizontal
          // padding (the button's own touch-target minimum would
          // otherwise keep it taller).
          triggerDecoration: const M3EButtonDecoration(
            minimumSize: Size(0, 32),
            padding: EdgeInsets.symmetric(horizontal: 12),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Explicit tonal foreground: an unstyled label would take
              // the dark theme's onSurface (white) and vanish on light
              // seeds like peach.
              Icon(
                Icons.sort_rounded,
                size: 16,
                color: scheme.onSecondaryContainer,
              ),
              const SizedBox(width: 6),
              Text(
                'Sort: ${sortLabels[sort]}',
                style: Theme.of(context).textTheme.labelMedium
                    ?.copyWith(color: scheme.onSecondaryContainer),
              ),
            ],
          ),
        ),
      );
    }

    final stats =
        '${isAlbum ? 'Album' : 'Playlist'} • ${tracks.length} songs'
        '${totalSec > 0 ? ' • ${formatDuration(totalSec)}' : ''}';
    final countLabel = '${tracks.length} songs';

    final header = Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // The hero: one glass card with the padded, rounded cover on
          // the left and the name/artist/meta stacked to its right.
          _AlbumHeaderCard(
            title: title,
            owner: owner,
            ownerAvatarUrl: ownerAvatarUrl,
            stats: stats,
            art: effectiveArt,
            arts: effectiveArts,
            tracks: tracks,
          ),
          const SizedBox(height: 12),
          // Play and Shuffle: two equal-width stadium pills.
          Row(
            children: [
              Expanded(
                child: M3EFilledButton.icon(
                  onPressed: sortedTracks.isEmpty
                      ? null
                      : () =>
                            state.playSongs(sortedTracks, 0, sourceName: title),
                  icon: const Icon(Icons.play_arrow_rounded),
                  label: const Text('Play'),
                  size: M3EButtonSize.fromBase(
                    M3EButtonSize.sm,
                    height: 44,
                    iconSize: 24,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: M3EFilledButton.tonalIcon(
                  onPressed: sortedTracks.isEmpty
                      ? null
                      : () =>
                            state.playShuffled(sortedTracks, sourceName: title),
                  icon: const Icon(Icons.shuffle_rounded),
                  label: const Text('Shuffle'),
                  size: M3EButtonSize.fromBase(
                    M3EButtonSize.sm,
                    height: 44,
                    iconSize: 24,
                  ),
                  // Plain tonal: the theme's secondaryContainer +
                  // onSecondaryContainer pair keeps the button clearly
                  // tappable on every seed (a translucent wash read as
                  // disabled gray on light seeds like peach).
                ),
              ),
              const SizedBox(width: 8),
              // Queueing a whole record: the same 44dp tone as the
              // Shuffle pill, square, so the row stays two labels and
              // one quiet icon rather than three competing pills.
              SizedBox.square(
                dimension: 44,
                child: IconButton.filledTonal(
                  icon: const Icon(Icons.queue_music_rounded, size: 22),
                  tooltip: 'Add to queue',
                  padding: EdgeInsets.zero,
                  style: IconButton.styleFrom(
                    fixedSize: const Size(44, 44),
                    minimumSize: const Size(44, 44),
                  ),
                  onPressed: sortedTracks.isEmpty
                      ? null
                      : () => enqueuePanelTracks(
                          context,
                          state,
                          sortedTracks,
                          title,
                        ),
                ),
              ),
            ],
          ),
          // The blurb the desktop panel shows belongs here too: the
          // parameter was threaded through and never read, so a phone
          // lost every album description.
          if (description.trim().isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              description.length > 280
                  ? '${description.substring(0, 280)}…'
                  : description,
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 12),
          ],
          const SizedBox(height: 16),
          // Tracklist header: song count left, sort chip right.
          SizedBox(
            height: 36,
            child: Row(
              children: [
                Text(
                  countLabel,
                  style: Theme.of(context).textTheme.bodyMedium
                      ?.copyWith(fontSize: 13, color: scheme.onSurfaceVariant),
                ),
                const Spacer(),
                sortChip(),
              ],
            ),
          ),
          const SizedBox(height: 8),
        ],
      ),
    );

    if (listLoading && sortedTracks.isEmpty) {
      return Skeletonizer(
        enableSwitchAnimation: true,
        child: SilkyListView.builder(
          padding: const EdgeInsets.fromLTRB(
            _headerMargin,
            0,
            _headerMargin,
            _headerMargin + playerBarClearance,
          ),
          itemCount: placeholderTracks.length + 1,
          itemBuilder: (context, i) {
            if (i == 0) return header;
            final t = placeholderTracks[i - 1];

            return TrackRow(
              track: t,
              index: numbered ? i : null,
              albumRows: isAlbum,
              onPlay: () {},
              rateable: account != null,
              showPlaylists: true,
              removable: removable,
            );
          },
        ),
      );
    }

    final removeTrack = onRemoveTrack;

    return SilkyListView.builder(
      padding: const EdgeInsets.fromLTRB(
        _headerMargin,
        0,
        _headerMargin,
        _headerMargin + playerBarClearance,
      ),
      itemCount: sortedTracks.length + 1,
      itemBuilder: (context, i) {
        if (i == 0) return header;
        final t = sortedTracks[i - 1];
        var idx = sortedTracks.indexWhere((e) => e.videoId == t.videoId);
        if (idx < 0) idx = 0;

        return TrackRow(
          track: t,
          index: numbered ? i : null,
          albumRows: isAlbum,
          playing: t.videoId == playingId,
          onPlay: () => state.playSongs(sortedTracks, idx, sourceName: title),
          rateable: account != null,
          showPlaylists: true,
          showViews: showViews,
          removable: removable,
          onRemove: removeTrack == null ? null : () => removeTrack(t),
        );
      },
    );
  }
}

/// Hero glass card for phones: a 20dp-radius translucent white card
/// (same glass as the Now Playing up-next/lyrics/info bar) with a
/// hairline border, a 120dp rounded cover padded in on the left, and
/// the album name, artist row and meta line stacked — vertically
/// centered, 6dp apart — to its right.
class _AlbumHeaderCard extends StatelessWidget {
  const _AlbumHeaderCard({
    required this.title,
    required this.owner,
    required this.ownerAvatarUrl,
    required this.stats,
    required this.art,
    required this.arts,
    required this.tracks,
  });

  static const double _radius = 20;
  static const double _padding = 16;
  static const double _artSize = 120;
  static const double _artRadius = 12;
  static const double _gap = 16;

  final String title;
  final ArtistRef? owner;
  final String? ownerAvatarUrl;
  final String stats;
  final String? art;
  final List<String> arts;
  final List<Track> tracks;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Container(
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.08),
        borderRadius: const BorderRadius.all(Radius.circular(_radius)),
        border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
      ),
      padding: const EdgeInsets.all(_padding),
      child: Row(
        children: [
          SizedBox(
            width: _artSize,
            height: _artSize,
            child: PlaylistArt(
              art: art,
              arts: arts,
              size: _artSize,
              tracks: tracks,
              radius: _artRadius,
            ),
          ),
          const SizedBox(width: _gap),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  // The Now Playing title's width at the card's own 20sp,
                  // set bold: the hero name is the one thing on the page
                  // that has to read at a glance.
                  style: nowPlayingTitleStyle(context).copyWith(
                    fontSize: 24,
                    color: scheme.onSurface,
                    fontWeight: FontWeight.w700,
                    fontVariations: const [
                      FontVariation('wght', 700),
                      FontVariation('ROND', 50),
                      FontVariation('wdth', 105),
                    ],
                  ),
                ),
                if (owner?.name.trim().isNotEmpty ?? false) ...[
                  const SizedBox(height: 6),
                  OwnerRow(
                    owner: owner,
                    fallbackAvatarUrl: ownerAvatarUrl,
                    avatarSize: 22,
                    textStyle: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      fontVariations: const [FontVariation('wght', 600)],
                    ),
                    padding: EdgeInsets.zero,
                  ),
                ],
                const SizedBox(height: 6),
                Text(
                  stats,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                    fontWeight: FontWeight.w500,
                    fontVariations: const [FontVariation('wght', 500)],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
