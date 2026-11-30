// Artist action controls: the connected Subscribe / Shuffle / Radio group
// the phone panel lays across its row and the wide hero puts at the end of
// the artist name row, plus the Play all button both Top songs headers
// carry.

import 'dart:async' show unawaited;

import 'package:m3e_core/m3e_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/models/models.dart';
import '../app_state.dart';
import '../theme.dart';

/// Gap between the group's segments.
const double _segmentSpacing = 2.0;

/// Narrowest a stretched segment gets before its label starts to squeeze.
const double _minSegmentWidth = 88.0;

/// Subscribe (when signed in), Shuffle and Radio in one connected M3E
/// button group.
///
/// The phone panel puts it under the hero and stretches the segments across
/// the row ([fillWidth]); the wide hero leaves each segment at its content
/// width, so the group closes the name row's right edge.
class ArtistActionGroup extends StatelessWidget {
  const ArtistActionGroup({
    super.key,
    required this.artist,
    this.fillWidth = false,
    this.semanticLabel = 'Artist actions',
  });

  final ArtistDetail artist;

  /// Stretches the segments over the available width instead of sizing each
  /// one to its own label.
  final bool fillWidth;

  final String semanticLabel;

  @override
  Widget build(BuildContext context) {
    final state = context.read<AppState>();
    final scheme = Theme.of(context).colorScheme;
    final signedIn = context.select<AppState, bool>((s) => s.account != null);
    final detailItem = context.select<AppState, BrowseItem?>(
      (s) => s.detailItem,
    );
    final subscribed = context.select<AppState, bool>(
      (s) =>
          s.detailItem == null ? false : s.isSubscribed(s.detailItem!.browseId),
    );
    // Subscribe leads as the group's main action when signed in; signed out,
    // only the listening modes remain.
    final channelId = signedIn ? detailItem?.browseId : null;
    final hasSongs = artist.topSongs.isNotEmpty;
    final count = channelId == null ? 2 : 3;

    void shuffle() => unawaited(state.playArtistSongs(artist, true));

    void radio() => unawaited(_startArtistRadio(context, state, artist));

    List<M3EToggleButtonGroupAction> actions(double? width) => [
      if (channelId != null)
        M3EToggleButtonGroupAction(
          icon: Icon(subscribed ? Icons.check_rounded : Icons.add_rounded),
          label: Text(
            subscribed ? 'Subscribed' : 'Subscribe',
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.ellipsis,
          ),
          tooltip: subscribed ? 'Subscribed' : 'Subscribe',
          semanticLabel: subscribed ? 'Subscribed' : 'Subscribe',
          width: width,
          decoration: M3EToggleButtonDecoration(
            backgroundColor: WidgetStateProperty.all(
              subscribed ? scheme.primaryContainer : scheme.primary,
            ),
            foregroundColor: WidgetStateProperty.all(
              subscribed ? scheme.onPrimaryContainer : scheme.onPrimary,
            ),
          ),
        ),
      M3EToggleButtonGroupAction(
        icon: const Icon(Icons.shuffle_rounded),
        label: const Text(
          'Shuffle',
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.ellipsis,
        ),
        tooltip: 'Shuffle',
        semanticLabel: 'Shuffle',
        width: width,
        enabled: hasSongs,
      ),
      M3EToggleButtonGroupAction(
        icon: const Icon(Icons.radio_rounded),
        label: const Text(
          'Radio',
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.ellipsis,
        ),
        tooltip: 'Play radio',
        semanticLabel: 'Play radio',
        width: width,
        enabled: hasSongs,
      ),
    ];

    Widget group(double? width) => M3EToggleButtonGroup(
      type: M3EButtonGroupType.connected,
      size: M3EButtonSize.sm,
      spacing: _segmentSpacing,
      semanticLabel: semanticLabel,
      overflow: M3EButtonGroupOverflow.none,
      onSelectedIndexChanged: (i) {
        if (i == null) return;
        final lead = channelId == null ? -1 : 0;
        if (i == lead && channelId != null) {
          unawaited(state.toggleSubscribe(channelId));
        } else if (i == lead + 1) {
          shuffle();
        } else if (i == lead + 2) {
          radio();
        }
      },
      actions: actions(width),
      decoration: toggleButtonGroupDecoration(scheme),
    );

    // Content-width segments keep the wide hero's name row from stretching
    // a three-button group over the whole window.
    if (!fillWidth) return group(null);
    return LayoutBuilder(
      builder: (context, c) {
        final segment = ((c.maxWidth - _segmentSpacing * (count - 1)) / count)
            .clamp(_minSegmentWidth, double.infinity);
        return group(segment);
      },
    );
  }
}

/// Starts the artist radio, telling the user when the station could not be
/// loaded instead of leaving them with a silent no-op.
Future<void> _startArtistRadio(
  BuildContext context,
  AppState state,
  ArtistDetail artist,
) async {
  final res = await state.startArtistMix(artist);
  if (!context.mounted || res.movedOn) return;
  if (res.loaded) return;
  ScaffoldMessenger.of(context).showSnackBar(
    const SnackBar(
      content: Text(
        'Playing — but the station failed to load. Check your connection.',
      ),
    ),
  );
}

/// Play all for the artist's top songs, shaped to sit in the "Top songs"
/// header beside See all.
class ArtistPlayAllButton extends StatelessWidget {
  const ArtistPlayAllButton({super.key, required this.artist});

  final ArtistDetail artist;

  @override
  Widget build(BuildContext context) {
    final state = context.read<AppState>();
    return M3EFilledButton.icon(
      onPressed: artist.topSongs.isEmpty
          ? null
          : () => unawaited(state.playArtistSongs(artist, false)),
      icon: const Icon(Icons.play_arrow_rounded),
      label: const Text('Play all'),
      size: M3EButtonSize.fromBase(M3EButtonSize.sm, height: 36, iconSize: 20),
      shape: M3EButtonShape.round,
    );
  }
}
