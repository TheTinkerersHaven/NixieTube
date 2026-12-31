// Context menu for browsable cards: albums, playlists and artists.
//
// Shares the track-menu plumbing (one menu at a time, cursor anchoring,
// artwork-safe anchor swaps) with rows and rail cards; only the actions
// differ.

import 'dart:async' show unawaited;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:m3e_core/m3e_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/sys/haptics.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/state/app_state_provider.dart';
import 'package:nixietube/ui/theme.dart';
import 'package:nixietube/ui/widgets/action_sheet.dart';
import 'package:nixietube/ui/widgets/album_info.dart';
import 'package:nixietube/ui/widgets/album_panel.dart' show reportEnqueue;
import 'package:nixietube/ui/widgets/app_message.dart';
import 'package:nixietube/ui/widgets/share_action.dart';
import 'package:nixietube/ui/widgets/track_menu_scope.dart';

/// Menu entries for a browsable card.
List<Widget> browseMenuItems(BuildContext context, BrowseItem item) {
  final state = ProviderScope.containerOf(context, listen: false).read(
    appStateProvider.notifier,
  );
  final playable = item.browseId.startsWith('MPRE') || item.isPlaylist;
  final albumInfoAvailable = _isAlbumId(item.browseId);
  // The liked list is the app's own, with no public address to share or copy.
  final shareable = item.browseId != likedPlaylistId;

  return [
    if (playable)
      M3EMenuItemButton(
        onPressed: Haptics.tapThen(
          () => unawaited(_playAlbumOrPlaylist(state, context, item)),
        ),
        leadingIcon: const Icon(Icons.play_arrow_rounded),
        child: const Text('Play'),
      ),
    if (playable)
      M3EMenuItemButton(
        onPressed: Haptics.tapThen(
          () => unawaited(_shuffleAlbumOrPlaylist(state, context, item)),
        ),
        leadingIcon: const Icon(Icons.shuffle_rounded),
        child: const Text('Shuffle'),
      ),
    if (playable)
      M3EMenuItemButton(
        onPressed: Haptics.tapThen(
          () => unawaited(_enqueueAlbumOrPlaylist(context, item)),
        ),
        leadingIcon: const Icon(Icons.queue_music_rounded),
        child: const Text('Add to queue'),
      ),
    M3EMenuItemButton(
      onPressed: Haptics.tapThen(() => state.openBrowsable(item)),
      leadingIcon: const Icon(Icons.open_in_new_rounded),
      child: const Text('Open'),
    ),
    if (albumInfoAvailable)
      M3EMenuItemButton(
        onPressed: () => unawaited(_showAlbumInfo(context, item)),
        leadingIcon: const Icon(Icons.info_outline_rounded),
        child: const Text('Album info'),
      ),
    if (shareable && shareEntryAvailable())
      M3EMenuItemButton(
        onPressed: Haptics.tapThen(
          () => unawaited(
            shareOrCopy(
              context,
              shareTextForRecord(
                title: item.title,
                subtitle: item.subtitle,
                url: state.browsableLink(item),
                kindLabel: item.kind?.label,
                template: shareTemplateOf(context),
              ),
              subject: item.title,
            ),
          ),
        ),
        leadingIcon: const Icon(Icons.share_rounded),
        child: const Text('Share'),
      ),
    if (shareable)
      M3EMenuItemButton(
        onPressed: Haptics.tapThen(() {
          unawaited(
            Clipboard.setData(ClipboardData(text: state.browsableLink(item))),
          );
          reportAppMessage(
            context,
            'Link copied to clipboard.',
            kind: AppMessageKind.success,
          );
        }),
        leadingIcon: const Icon(Icons.link_rounded),
        child: const Text('Copy link'),
      ),
  ];
}

/// An album id the info dialog can look up: albums and EPs/Singles carry
/// the MPRE prefix; other browsables (playlists, artists) don't.
bool _isAlbumId(String id) => id.startsWith('MPRE');

Future<void> _showAlbumInfo(BuildContext context, BrowseItem item) async {
  final state = ProviderScope.containerOf(context, listen: false).read(
    appStateProvider.notifier,
  );
  final detail = await state.albumDetailFor(item);
  if (!context.mounted) return;
  if (detail == null) {
    reportAppMessage(
      context,
      "Couldn't load this album — check your connection.",
      kind: AppMessageKind.failure,
    );

    return;
  }
  await showAlbumInfoDialog(
    context,
    album: detail,
    fallbackTitle: item.title,
  );
}

Future<void> _playAlbumOrPlaylist(
  AppState state,
  BuildContext context,
  BrowseItem item,
) async {
  final ok = await state.playBrowsable(item);
  if (!ok && context.mounted) {
    reportAppMessage(
      context,
      "Couldn't load this list — check your connection.",
      kind: AppMessageKind.failure,
    );
  }
}

/// Queues the whole record behind what is playing; the list is loaded here,
/// so the menu is the only place that has to know how to fetch one.
Future<void> _enqueueAlbumOrPlaylist(
  BuildContext context,
  BrowseItem item,
) async {
  final state = ProviderScope.containerOf(context, listen: false).read(
    appStateProvider.notifier,
  );
  final result = await state.enqueueBrowsable(item);
  if (result == null) {
    if (!context.mounted) return;
    reportAppMessage(
      context,
      "Couldn't load this list — check your connection.",
      kind: AppMessageKind.failure,
    );

    return;
  }
  if (!context.mounted) return;
  reportEnqueue(context, result);
}

Future<void> _shuffleAlbumOrPlaylist(
  AppState state,
  BuildContext context,
  BrowseItem item,
) async {
  final ok = await state.playBrowsableShuffled(item);
  if (!ok && context.mounted) {
    reportAppMessage(
      context,
      "Couldn't load this list — check your connection.",
      kind: AppMessageKind.failure,
    );
  }
}

/// Right-click and ⋮ menu for a browsable card.
class BrowseMenuTarget extends StatefulWidget {
  /// Creates the target around `child`, opening the menu for `item` on
  /// right-click, on a long press, or from the ⋮ anchor where a pointer
  /// can hover.
  const BrowseMenuTarget({super.key, required this.item, required this.child});

  /// The browsable card the menu acts on: play, shuffle, queue and the
  /// rest.
  final BrowseItem item;

  /// The card itself, wrapped so that it can be pressed.
  final Widget child;

  @override
  State<BrowseMenuTarget> createState() => _BrowseMenuTargetState();
}

class _BrowseMenuTargetState extends State<BrowseMenuTarget>
    with TrackMenuHost {
  @override
  Widget build(BuildContext context) {
    final showAnchor = anchorWanted;
    updateAnchorVisibility(showAnchor);
    final keyed = KeyedSubtree(key: menuChildKey, child: widget.child);
    // A touch host has no hover for the ⋮ and no right-click: press and
    // hold opens the same menu at the press point, at any width — a
    // tablet or a sideways phone takes the wide layout and keeps the hold.
    final void Function(LongPressStartDetails)? longPress =
        holdOpensMenu(context)
        ? (details) {
            Haptics.longPress();
            if (useMobileActionSheet(context)) {
              unawaited(
                showActionSheet(
                  context,
                  menuItems: browseMenuItems(context, widget.item),
                  title: widget.item.title,
                  subtitle: widget.item.subtitle,
                  artworkUrl: widget.item.displayArtwork,
                ),
              );

              return;
            }
            openTrackMenu(
              context,
              menuController,
              position: details.localPosition,
            );
          }
        : null;
    Widget wrap(Widget child) => GestureDetector(
      onSecondaryTapDown: (details) {
        Haptics.contextClick();
        final items = browseMenuItems(context, widget.item);
        if (openRootContextMenu(
          context,
          items: items,
          globalPosition: details.globalPosition,
        )) {
          return;
        }
        openTrackMenu(
          context,
          menuController,
          position: details.localPosition,
        );
      },
      onLongPressStart: longPress,
      child: child,
    );
    if (!showAnchor) return wrap(keyed);

    return wrap(
      M3EMenuAnchor(
        controller: menuController,
        alignmentOffset: cursorMenuAlignmentOffset,
        menuChildren: browseMenuItems(context, widget.item),
        builder: (ctx, controller, child) => child ?? keyed,
        onClose: () => closeTrackMenu(context, menuController),
        consumeOutsideTaps: false,
        child: keyed,
      ),
    );
  }
}
