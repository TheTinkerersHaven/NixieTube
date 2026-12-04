// Desktop album and playlist panel: 320px fixed left art and metadata column,
// and right sortable track list.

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
import 'package:skeletonizer/skeletonizer.dart';

/// Desktop 2-column layout for albums and playlists.
class AlbumPlaylistViewDesktop extends StatelessWidget {
  /// Takes the header's parts and the already-sorted list, and keeps nothing
  /// of its own: the sort it is given is the sort it draws.
  const AlbumPlaylistViewDesktop({
    super.key,
    required this.title,
    required this.subtitle,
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
    required this.topPadding,
    required this.listLoading,
    required this.removable,
    required this.onRemoveTrack,
    required this.showViews,
  });

  /// The album's or playlist's name, in the header's largest text and as the
  /// queue's source name.
  final String title;

  /// The line under the title — kind, artist and year for an album, a song
  /// count for a playlist; an empty string leaves it out.
  final String subtitle;

  /// The prose under the counts, usually the album's or the playlist's own
  /// description; blank leaves it out and a long one is cut at 280 characters.
  final String description;

  /// The cover's URL; null falls back to the first track's artwork.
  final String? effectiveArt;

  /// Collage sources for the art: more than one paints a grid, an empty list
  /// leaves the single cover to `effectiveArt`.
  final List<String> effectiveArts;

  /// The creator credit under the title; null, or a nameless owner, hides the
  /// row.
  final ArtistRef? owner;

  /// Avatar shown for an owner with no channel picture, such as the user's own
  /// account.
  final String? ownerAvatarUrl;

  /// Every track of the album or playlist, as the backend sent it; the counts
  /// under the title and the collage come from it.
  final List<Track> tracks;

  /// The same tracks in the order the sort buttons asked for, which is what
  /// the list shows and what Play and Shuffle queue.
  final List<Track> sortedTracks;

  /// Which of the four sort buttons reads as selected.
  final int sort;

  /// Called with the index of the sort button the user picked.
  final ValueChanged<int> onSortChanged;

  /// Whether each row shows its place in the list.
  final bool numbered;

  /// The gap the list leaves above itself, so its sort bar clears a header
  /// floating over the page.
  final double topPadding;

  /// Whether to draw placeholder rows while [tracks] is still empty and
  /// loading.
  final bool listLoading;

  /// Whether each row offers a remove action, which only an editable playlist
  /// does.
  final bool removable;

  /// Called with the track whose remove action was pressed; only used when
  /// `removable` is true.
  final void Function(Track track)? onRemoveTrack;

  /// Whether each row shows its play count, where the backend provided one.
  final bool showViews;

  @override
  Widget build(BuildContext context) {
    final state = context.read<AppState>();
    final playingId = context.select<AppState, String?>(
      (s) => s.playerState.current?.videoId,
    );
    final account = context.select<AppState, String?>((s) => s.account);
    final totalSec = tracks.fold(0, (n, t) => n + t.durationSec);

    return Row(
      children: [
        SizedBox(
          width: 320,
          height: double.infinity,
          child: LayoutBuilder(
            builder: (context, constraints) {
              return SingleChildScrollView(
                padding: const EdgeInsets.symmetric(
                  horizontal: screenPadding,
                  vertical: 16,
                ),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight: constraints.maxHeight > 32
                        ? constraints.maxHeight - 32
                        : 0,
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      PlaylistArt(
                        art: effectiveArt,
                        arts: effectiveArts,
                        size: 280,
                        tracks: tracks,
                      ),
                      const SizedBox(height: 16),
                      Text(
                        title,
                        style: Theme.of(context).textTheme.headlineSmall,
                        textAlign: TextAlign.center,
                      ),
                      if (owner?.name.trim().isNotEmpty ?? false) ...[
                        const SizedBox(height: 8),
                        OwnerRow(
                          owner: owner,
                          fallbackAvatarUrl: ownerAvatarUrl,
                        ),
                      ],
                      if (subtitle.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          subtitle,
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurfaceVariant,
                              ),
                        ),
                      ],
                      const SizedBox(height: 4),
                      Text(
                        '${tracks.length} songs'
                        '${totalSec > 0 ? ' • ${formatDuration(totalSec)}' : ''}',
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                      if (description.trim().isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text(
                          description.length > 280
                              ? '${description.substring(0, 280)}…'
                              : description,
                          maxLines: 5,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                      const SizedBox(height: 16),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          M3EFilledButton.icon(
                            onPressed: sortedTracks.isEmpty
                                ? null
                                : () => state.playSongs(
                                    sortedTracks,
                                    0,
                                    sourceName: title,
                                  ),
                            icon: const Icon(
                              Icons.play_arrow_rounded,
                              size: 32,
                            ),
                            label: const Text('Play'),
                          ),
                          const SizedBox(width: 8),
                          IconButton(
                            icon: const Icon(Icons.shuffle_rounded),
                            tooltip: 'Shuffle',
                            onPressed: sortedTracks.isEmpty
                                ? null
                                : () => state.playShuffled(
                                    sortedTracks,
                                    sourceName: title,
                                  ),
                          ),
                          // Queue the record behind whatever is playing
                          // instead of taking the queue over: the same
                          // quiet weight as Shuffle, since Play is the
                          // one decision this column asks for.
                          IconButton(
                            icon: const Icon(Icons.queue_music_rounded),
                            tooltip: 'Add to queue',
                            onPressed: sortedTracks.isEmpty
                                ? null
                                : () => enqueuePanelTracks(
                                    context,
                                    state,
                                    sortedTracks,
                                    title,
                                  ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        Expanded(
          child: Column(
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(
                  screenPadding,
                  topPadding,
                  screenPadding,
                  0,
                ),
                child: SizedBox(
                  width: double.infinity,
                  child: Builder(
                    builder: (context) {
                      final scheme = Theme.of(context).colorScheme;

                      return M3EToggleButtonGroup(
                        type: M3EButtonGroupType.connected,
                        semanticLabel: 'Sort order',
                        selectedIndex: sort,
                        onSelectedIndexChanged: (i) {
                          if (i == null) return;
                          onSortChanged(i);
                        },
                        actions: const [
                          M3EToggleButtonGroupAction(
                            label: Text(
                              'Default',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          M3EToggleButtonGroupAction(
                            label: Text(
                              'Title',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          M3EToggleButtonGroupAction(
                            label: Text(
                              'Artist',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          M3EToggleButtonGroupAction(
                            label: Text(
                              'Duration',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                        decoration: toggleButtonGroupDecoration(scheme),
                      );
                    },
                  ),
                ),
              ),
              Expanded(
                child: listLoading && sortedTracks.isEmpty
                    ? Skeletonizer(
                        enableSwitchAnimation: true,
                        child: ListView.builder(
                          padding: const EdgeInsets.fromLTRB(
                            screenPadding,
                            0,
                            screenPadding,
                            screenPadding + playerBarClearance,
                          ),
                          itemCount: placeholderTracks.length,
                          itemBuilder: (context, i) {
                            final t = placeholderTracks[i];

                            return TrackRow(
                              track: t,
                              index: numbered ? i + 1 : null,
                              onPlay: () {},
                              rateable: account != null,
                              showPlaylists: true,
                              removable: removable,
                            );
                          },
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(
                          screenPadding,
                          0,
                          screenPadding,
                          screenPadding + playerBarClearance,
                        ),
                        itemCount: sortedTracks.length,
                        itemBuilder: (context, i) {
                          final t = sortedTracks[i];
                          var idx = sortedTracks.indexWhere(
                            (e) => e.videoId == t.videoId,
                          );
                          if (idx < 0) idx = 0;
                          final remove = onRemoveTrack;

                          return TrackRow(
                            track: t,
                            index: numbered ? i + 1 : null,
                            playing: t.videoId == playingId,
                            onPlay: () => state.playSongs(sortedTracks, idx),
                            rateable: account != null,
                            showPlaylists: true,
                            showViews: showViews,
                            removable: removable,
                            onRemove: remove == null ? null : () => remove(t),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
