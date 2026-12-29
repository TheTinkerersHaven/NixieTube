// Mobile artist panel: the content under the (shorter) collapsing
// banner hero — the full-width action group, compact top-song rows,
// the bio right after the songs and the rails last, all in the page's
// single scroll view.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:m3e_core/m3e_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/sys/haptics.dart';
import 'package:nixietube/ui/app_state.dart' show Screen;
import 'package:nixietube/ui/state/app_state_provider.dart';
import 'package:nixietube/ui/state/player_providers.dart'
    show playerStateProvider;
import 'package:nixietube/ui/theme.dart';
import 'package:nixietube/ui/widgets/about_card.dart';
import 'package:nixietube/ui/widgets/artist_action_group.dart';
import 'package:nixietube/ui/widgets/rails.dart';
import 'package:nixietube/ui/widgets/track_row.dart';

/// How many top songs the phone page previews (one column of five).
const int _topSongsCap = 5;

/// Compact stacked content for the artist page on phones, rendered
/// under the banner hero by `ArtistScreen`.
class ArtistPanelMobile extends ConsumerWidget {
  /// Builds the panel for `artist`, reading the playing track from the app
  /// state above it.
  const ArtistPanelMobile({super.key, required this.artist});

  /// The artist whose actions, top songs, bio and rails the panel lays out.
  final ArtistDetail artist;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.read(appStateProvider.notifier);
    final playingId = ref.watch(
      playerStateProvider.select((s) => s.current?.videoId),
    );
    final hasSongs = artist.topSongs.isNotEmpty;
    final hasBio = artist.description.trim().isNotEmpty;

    final songsPlaylistId = artist.songsPlaylistId;
    final seeAll = songsPlaylistId == null
        ? null
        : () {
            final item = BrowseItem(
              title: 'Top songs',
              subtitle: artist.name,
              browseId: songsPlaylistId,
              browseParams: artist.songsPlaylistParams,
              thumbnails: artist.thumbnails,
            );
            state.openPlaylistById(
              item.browseId,
              params: item.browseParams,
              item: item,
            );
          };

    final songs = artist.topSongs.take(_topSongsCap).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: spaceSm),
        // Every action in one connected group across the row: Subscribe
        // (when signed in) leads, and the listening modes follow.
        ArtistActionGroup(
          artist: artist,
          fillWidth: true,
          subscriberCount: artist.subscriberCount,
        ),
        if (hasSongs) ...[
          const SizedBox(height: spaceMd),
          // The title keeps the left keyline and the actions line up on
          // the right edge, the way the track rows below them do. The
          // title takes what it needs, so a long one ellipsises instead of
          // pushing the buttons off the row.
          Row(
            children: [
              Expanded(
                child: Text(
                  'Top songs',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              if (seeAll != null) ...[
                M3ETextButton(
                  onPressed: Haptics.tapThen(seeAll),
                  child: const Text('See all'),
                ),
                const SizedBox(width: spaceSm),
              ],
              ArtistPlayAllButton(artist: artist),
            ],
          ),
          for (var i = 0; i < songs.length; i++)
            TrackRow(
              track: songs[i],
              index: i + 1,
              playing: songs[i].videoId == playingId,
              onPlay: () => state.playArtistTopSong(artist, i),
              rateable: true,
              showPlaylists: true,
              showViews: true,
              preferViews: true,
              flush: true,
            ),
        ],
        // The bio reads right after the top songs, before the rails, so
        // it isn't buried under four carousels.
        if (hasBio) ...[
          const SizedBox(height: spaceMd),
          AboutCard(text: artist.description),
        ],
        const SizedBox(height: spaceMd),
        BrowseRail(
          title: 'Albums',
          items: artist.albums,
          onOpen: (item) => state.go(Screen.detail, detail: item),
          fillWidth: true,
        ),
        BrowseRail(
          title: 'Singles & EPs',
          items: artist.singlesAndEps,
          onOpen: (item) => state.go(Screen.detail, detail: item),
          fillWidth: true,
        ),
        BrowseRail(
          title: 'Related playlists',
          items: artist.relatedPlaylists,
          onOpen: (item) => item.isPlaylist
              ? state.openPlaylistById(item.browseId, item: item)
              : state.go(Screen.detail, detail: item),
          fillWidth: true,
        ),
        BrowseRail(
          title: 'Similar artists',
          items: artist.similarArtists,
          circular: true,
          onOpen: (item) => state.go(Screen.detail, detail: item),
          fillWidth: true,
        ),
        const SizedBox(height: playerBarClearance),
      ],
    );
  }
}
