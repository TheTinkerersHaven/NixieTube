// Artist action controls: the connected Subscribe / Shuffle / Radio group
// the phone panel lays across its row and the wide hero puts at the end of
// the artist name row, plus the Play all button both Top songs headers
// carry.

import 'dart:async' show unawaited;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:m3e_core/m3e_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/sys/haptics.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/state/app_state_provider.dart';
import 'package:nixietube/ui/state/navigation_providers.dart';
import 'package:nixietube/ui/theme.dart';
import 'package:nixietube/ui/widgets/app_message.dart';

/// Gap between the group's segments.
const double _segmentSpacing = 2.0;

/// Narrowest a stretched segment gets before its label starts to squeeze.
const double _minSegmentWidth = 88.0;

/// The Subscribe segment's share of the group when it carries the count:
/// icon, action and short count together need roughly half again the room
/// of Shuffle or Radio, so it takes that share and the rest split what's
/// left.
const double _subscribeSegmentShare = 0.46;

/// Subscribe (when signed in), Shuffle and Radio in one connected M3E
/// button group.
///
/// The phone panel puts it under the hero and stretches the segments across
/// the row ([fillWidth]); the wide hero leaves each segment at its content
/// width, so the group closes the name row's right edge.
class ArtistActionGroup extends ConsumerWidget {
  /// Creates the group for `artist`.
  const ArtistActionGroup({
    super.key,
    required this.artist,
    this.fillWidth = false,
    this.subscriberCount = '',
    this.semanticLabel = 'Artist actions',
  });

  /// The artist the segments act on: Subscribe follows this channel, Shuffle
  /// and Radio queue these songs.
  final ArtistDetail artist;

  /// Stretches the segments over the available width instead of sizing each
  /// one to its own label.
  final bool fillWidth;

  /// The subscriber count in YouTube's short form ("1.2M"), drawn after the
  /// Subscribe action. Empty when there is no Subscribe segment to carry it
  /// (signed out), where the host shows the count under the artist name
  /// instead.
  final String subscriberCount;

  /// Name read out for the group as a whole, ahead of its segments.
  final String semanticLabel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.read(appStateProvider.notifier);
    final scheme = Theme.of(context).colorScheme;
    final signedIn = ref.watch(
      accountStateProvider.select((s) => s.account != null),
    );
    final detailItem = ref.watch(
      navigationProvider.select((s) => s.detailItem),
    );
    final subscribed = ref.watch(
      subscribedChannelsProvider.select((ids) {
        return detailItem != null && ids.contains(detailItem.browseId);
      }),
    );
    // Subscribe leads as the group's main action when signed in; signed out,
    // only the listening modes remain.
    final channelId = signedIn ? detailItem?.browseId : null;
    final hasSongs = artist.topSongs.isNotEmpty;
    final count = channelId == null ? 2 : 3;

    void shuffle() => unawaited(state.playArtistSongs(artist, true));

    void radio() => unawaited(_startArtistRadio(context, state, artist));

    // The count rides beside the action in its short form and a smaller
    // size, on phones as on wide windows: the full "1.24M subscribers"
    // would be clipped, so only the number-and-unit token goes in. A
    // signed-out group has no Subscribe segment to carry it either way.
    final action = subscribed ? 'Subscribed' : 'Subscribe';
    final withCount = subscriberCount.isNotEmpty;
    Widget label() {
      if (!withCount) {
        return Text(
          action,
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.ellipsis,
        );
      }

      return Text.rich(
        TextSpan(
          text: action,
          children: [
            TextSpan(
              text: ' $subscriberCount',
              style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w400),
            ),
          ],
        ),
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.ellipsis,
      );
    }

    List<M3EToggleButtonGroupAction> actions(
      double? subscribeWidth,
      double? otherWidth,
    ) => [
      if (channelId != null)
        M3EToggleButtonGroupAction(
          icon: Icon(subscribed ? Icons.check_rounded : Icons.add_rounded),
          label: label(),
          tooltip: subscribed ? 'Subscribed' : 'Subscribe',
          semanticLabel: subscribed ? 'Subscribed' : 'Subscribe',
          width: subscribeWidth,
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
        width: otherWidth,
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
        width: otherWidth,
        enabled: hasSongs,
      ),
    ];

    Widget group(double? subscribeWidth, double? otherWidth) =>
        M3EToggleButtonGroup(
          type: M3EButtonGroupType.connected,
          spacing: _segmentSpacing,
          semanticLabel: semanticLabel,
          overflow: M3EButtonGroupOverflow.none,
          onSelectedIndexChanged: Haptics.selectIndexThen((i) {
            if (i == null) return;
            final lead = channelId == null ? -1 : 0;
            if (i == lead && channelId != null) {
              unawaited(state.toggleSubscribe(channelId));
            } else if (i == lead + 1) {
              shuffle();
            } else if (i == lead + 2) {
              radio();
            }
          }),
          actions: actions(subscribeWidth, otherWidth),
          decoration: toggleButtonGroupDecoration(scheme),
        );

    // Content-width segments keep the wide hero's name row from stretching
    // a three-button group over the whole window.
    if (!fillWidth) return group(null, null);

    return LayoutBuilder(
      builder: (context, c) {
        final available = c.maxWidth - _segmentSpacing * (count - 1);
        if (withCount && channelId != null) {
          // The Subscribe segment takes its larger share (see
          // [_subscribeSegmentShare]); Shuffle and Radio split the rest.
          final subscribe = (available * _subscribeSegmentShare).clamp(
            _minSegmentWidth,
            double.infinity,
          );
          final other = ((available - subscribe) / (count - 1)).clamp(
            _minSegmentWidth,
            double.infinity,
          );

          return group(subscribe, other);
        }
        final segment = (available / count).clamp(
          _minSegmentWidth,
          double.infinity,
        );

        return group(segment, segment);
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
  reportAppMessage(
    context,
    'Playing — but the station failed to load. Check your connection.',
    kind: AppMessageKind.failure,
  );
}

/// Play all for the artist's top songs, shaped to sit in the "Top songs"
/// header beside See all.
class ArtistPlayAllButton extends ConsumerWidget {
  /// Builds the button; it queues every top song at once and stays disabled
  /// while the artist has none.
  const ArtistPlayAllButton({super.key, required this.artist});

  /// The artist whose top songs Play all queues.
  final ArtistDetail artist;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.read(appStateProvider.notifier);

    return M3EFilledButton.icon(
      onPressed: artist.topSongs.isEmpty
          ? null
          : Haptics.tapThen(
              () => unawaited(state.playArtistSongs(artist, false)),
            ),
      icon: const Icon(Icons.play_arrow_rounded),
      label: const Text('Play all'),
      size: M3EButtonSize.fromBase(M3EButtonSize.sm, height: 36, iconSize: 20),
    );
  }
}
