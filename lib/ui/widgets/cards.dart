// Shelf cards: browse, track rail, quick-pick and similar-artist cards.

import 'package:material_ui/material_ui.dart';

import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/sys/haptics.dart';
import 'package:nixietube/ui/theme.dart';
import 'package:nixietube/ui/widgets/artwork_image.dart';
import 'package:nixietube/ui/widgets/browse_menu.dart';
import 'package:nixietube/ui/widgets/downloaded_mark.dart';
import 'package:nixietube/ui/widgets/track_menu_scope.dart';

/// Desktop card metrics: 208dp wide with a 4dp padding around it, and the
/// 200dp cover a full-width card draws, which also caps the art of a
/// narrower one.
const double _defaultCardWidth = 208.0;
const double _cardPadding = 4.0;
const double _minArtSize = 40.0;
const double _desktopArtSize = 200.0;

/// Card for a browsable shelf item (album, playlist, artist): 208dp wide,
/// 200dp art, two-line title plus subtitle.
class BrowseCard extends StatelessWidget {
  /// Creates the card for `item`: a cover over a one-line title and
  /// subtitle. A `track` makes it stand for a song and right-click opens
  /// the track menu instead of the browsable one.
  const BrowseCard({
    super.key,
    required this.item,
    required this.onTap,
    this.width,
    this.track,
    this.contextMenu = true,
  });

  /// The album, playlist or artist the card stands for.
  final BrowseItem item;

  /// Called when the card is tapped, which opens the item.
  final VoidCallback onTap;

  /// Card width, in dp; null keeps the desktop-default 208 with a full
  /// 200dp cover, and a narrower card shrinks the art with it.
  final double? width;

  /// When set, the card stands for a song and right-click opens the
  /// track menu (mixed shelves render their songs as browse cards).
  final Track? track;

  /// Whether right-click and the ⋮ button open the browsable menu.
  final bool contextMenu;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final art = item.thumbnails.isEmpty ? null : item.bestArtwork;
    final cardW = width ?? _defaultCardWidth;
    final compact = isCompactLayout(context);
    final cardPadding = compact ? 2.0 : _cardPadding;
    // One art-to-text gap everywhere (desktop and phones); single-line
    // title and subtitle keep every card the same height, so no card
    // can inflate its rail. The art fills the card's inner width, so no
    // dead space sits beside a cover inside its card.
    const artGap = 8.0;
    final artSize = width != null
        ? (cardW - cardPadding * 2).clamp(_minArtSize, _desktopArtSize)
        : _desktopArtSize;
    final card = InkWell(
      onTap: Haptics.tapThen(onTap),
      child: Container(
        width: cardW,
        padding: EdgeInsets.all(cardPadding),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ArtworkImage(
              art,
              size: artSize,
              iconSize: (artSize / 4).clamp(16.0, 48.0),
            ),
            const SizedBox(height: artGap),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    item.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ),
                if (this.track case final Track song)
                  DownloadedMark(videoId: song.videoId),
              ],
            ),
            Text(
              item.subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
    final track = this.track;
    if (track != null) return TrackMenuTarget(track: track, child: card);
    if (!contextMenu) return card;

    return BrowseMenuTarget(item: item, child: card);
  }
}

/// Rail card for a track with large artwork, title and artist line.
///
/// Right-click opens the shared track menu (Play next, Add to playlist,
/// Copy link, Song info). [contextMenu] can turn it off for hosts that
/// supply their own menu.
class TrackRailCard extends StatelessWidget {
  /// Creates the card for `track`, 208dp wide unless `width` says
  /// otherwise.
  const TrackRailCard({
    super.key,
    required this.track,
    this.playing = false,
    required this.onTap,
    this.contextMenu = true,
    this.showPlaylists = true,
    this.width,
  });

  /// The song the card stands for.
  final Track track;

  /// Whether this is the track the player is on: its title takes the
  /// accent colour.
  final bool playing;

  /// Called when the card is tapped, which is how the track starts
  /// playing.
  final VoidCallback onTap;

  /// Whether right-click opens the shared track menu.
  final bool contextMenu;

  /// Whether that menu offers adding the track to a playlist.
  final bool showPlaylists;

  /// Card width; null keeps the desktop-default 208. Compact rails pass
  /// a smaller width and the artwork shrinks with it.
  final double? width;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final cardW = width ?? _defaultCardWidth;
    final compact = isCompactLayout(context);
    final cardPadding = compact ? 2.0 : _cardPadding;
    // One art-to-text gap everywhere (desktop and phones); single-line
    // texts keep every card the same height. The art fills the card's
    // inner width, so no dead space sits beside a cover. Desktop keeps
    // the 200dp cover.
    const artGap = 8.0;
    final artSize = width != null
        ? (cardW - cardPadding * 2).clamp(_minArtSize, _desktopArtSize)
        : _desktopArtSize;
    final card = InkWell(
      onTap: Haptics.tapThen(onTap),
      child: Container(
        width: cardW,
        padding: EdgeInsets.all(cardPadding),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ArtworkImage(
              track.displayArtwork,
              size: artSize,
              iconSize: (artSize / 4).clamp(16.0, 48.0),
              squareCoverKey: track.videoId,
            ),
            const SizedBox(height: artGap),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    track.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: playing ? scheme.primary : scheme.onSurface,
                    ),
                  ),
                ),
                DownloadedMark(videoId: track.videoId),
              ],
            ),
            Text.rich(
              TextSpan(
                children: [
                  if (track.explicit)
                    WidgetSpan(
                      alignment: PlaceholderAlignment.middle,
                      child: Padding(
                        padding: const EdgeInsets.only(right: 4),
                        child: Icon(
                          Icons.explicit,
                          size: 13,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  TextSpan(
                    text: track.artistNames().isEmpty
                        ? (track.album?.name ?? '')
                        : track.artistNames(),
                  ),
                ],
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );

    return TrackMenuTarget(
      track: track,
      showPlaylists: showPlaylists,
      enabled: contextMenu,
      child: card,
    );
  }
}

/// Quick-pick card in the YTM style: title overlaid on the artwork with a
/// bottom scrim and an optional chevron, no text below the art.
class QuickPickCard extends StatelessWidget {
  /// Creates the tile: `title` and `subtitle` sit over `art` behind the
  /// bottom scrim, with a chevron when `showArrow`.
  const QuickPickCard({
    super.key,
    required this.title,
    required this.subtitle,
    required this.art,
    this.playing = false,
    this.squareCoverKey,
    this.showArrow = false,
    this.padding = const EdgeInsets.all(4),
    this.borderRadius = const BorderRadius.all(Radius.circular(cardRadius)),
    required this.onTap,
    this.track,
  });

  /// The line drawn over the artwork, in the accent colour when this
  /// tile's song is playing.
  final String title;

  /// The second line under the title; an empty string leaves it out.
  final String subtitle;

  /// Cover URL; null draws the placeholder icon instead.
  final String? art;

  /// Whether this tile's song is the one playing.
  final bool playing;

  /// Whether a chevron is drawn at the end of the text row.
  final bool showArrow;

  /// Space between the tile's edge and the artwork it clips.
  final EdgeInsetsGeometry padding;

  /// Corner radius the artwork is clipped to.
  final BorderRadius borderRadius;

  /// `videoId` used to resolve the square cover when [art] is a
  /// recognizably 16:9 still (`i.ytimg.com`): quick-pick tiles are
  /// square, so they show the true `yt3.googleusercontent.com` square
  /// art instead of a cropped frame (same rule as [TrackRailCard]).
  final String? squareCoverKey;

  /// Called when the tile is tapped.
  final VoidCallback onTap;

  /// When set, the tile stands for a song and right-click opens the
  /// track menu.
  final Track? track;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final card = Padding(
      padding: padding,
      child: ClipRRect(
        borderRadius: borderRadius,
        child: InkWell(
          onTap: Haptics.tapThen(onTap),
          child: AspectRatio(
            aspectRatio: 1,
            child: Stack(
              fit: StackFit.expand,
              children: [
                ArtworkImage(
                  art,
                  size: 200,
                  radius: 0,
                  iconSize: 48,
                  squareCoverKey: squareCoverKey,
                  expand: true,
                ),
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.transparent,
                        Color.fromRGBO(0, 0, 0, 0.7),
                      ],
                    ),
                  ),
                ),
                Positioned(
                  left: 8,
                  right: 8,
                  bottom: 8,
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodyMedium
                                  ?.copyWith(
                                    color: playing
                                        ? scheme.primary
                                        : Colors.white,
                                  ),
                            ),
                            if (subtitle.trim().isNotEmpty)
                              Text(
                                subtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(
                                      color: Colors.white.withValues(
                                        alpha: 0.75,
                                      ),
                                    ),
                              ),
                          ],
                        ),
                      ),
                      if (showArrow)
                        Icon(
                          Icons.chevron_right_rounded,
                          color: Colors.white.withValues(alpha: 0.9),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    final track = this.track;
    if (track == null) return card;

    return TrackMenuTarget(track: track, child: card);
  }
}

/// Circular-artwork card for an artist with title and subtitle.
class SimilarArtistCard extends StatelessWidget {
  /// Creates the card for `item`: a round cover with the name and
  /// subtitle centred under it.
  const SimilarArtistCard({super.key, required this.item, required this.onTap});

  /// The artist the card stands for.
  final BrowseItem item;

  /// Called when the card is tapped, which opens the artist.
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final art = item.thumbnails.isEmpty ? null : item.bestArtwork;
    final compact = isCompactLayout(context);
    final padding = compact ? 2.0 : _cardPadding;
    const artGap = 8.0;

    return InkWell(
      onTap: Haptics.tapThen(onTap),
      child: Container(
        width: 160,
        padding: EdgeInsets.all(padding),
        child: Column(
          children: [
            ArtworkImage(
              art,
              size: compact ? 156 : 136,
              circular: true,
              iconSize: 40,
            ),
            const SizedBox(height: artGap),
            Text(
              item.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodyMedium,
              textAlign: TextAlign.center,
            ),
            // Always render the subtitle line, empty or not, so every
            // similar-artist card has the same height in its rail.
            Text(
              item.subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: scheme.onSurfaceVariant),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}
