// Top-right overflow menu for an album or playlist detail view.
//
// It queues the whole record behind what is playing, copies its link and —
// on an album — opens its info. Play and Shuffle stay in the page's own
// header, where the decision to start something belongs.

import 'dart:async' show unawaited;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:m3e_core/m3e_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/sys/haptics.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/state/app_state_provider.dart';
import 'package:nixietube/ui/widgets/album_info.dart';
import 'package:nixietube/ui/widgets/album_panel.dart' show reportEnqueue;
import 'package:nixietube/ui/widgets/app_message.dart';
import 'package:nixietube/ui/widgets/haptic_dialog.dart';
import 'package:nixietube/ui/widgets/more_menu_button.dart';
import 'package:nixietube/ui/widgets/share_action.dart';

enum _DetailMenuAction { enqueue, share, copyLink, albumInfo, rename, delete }

/// The ⋮ button shown at the top-right of an album or playlist page.
class DetailMenuButton extends StatelessWidget {
  /// Builds the menu; it acts on [item] and the [tracks] the page lists, and
  /// offers Album info only when [album] is given.
  const DetailMenuButton({
    super.key,
    required this.item,
    required this.title,
    required this.tracks,
    this.album,
    this.playlist,
    this.onChanged,
  });

  /// The record as the catalogue addresses it, which is what Copy link turns
  /// into a URL.
  final BrowseItem item;

  /// The page's own title, naming the queue source and the info dialog.
  final String title;

  /// The tracks the page lists, in the order it lists them: the queue action
  /// takes this list, so what is on screen is what lands behind the queue.
  final List<Track> tracks;

  /// The album's record, on an album page: what the info dialog shows. A
  /// playlist has none, and the entry is left out.
  final AlbumDetail? album;

  /// The playlist's page, on a playlist page: an editable one adds Rename
  /// and Delete, which used to live in the library's own view of it.
  final PlaylistDetail? playlist;

  /// Called after a successful rename when the host owns the page's refresh.
  final VoidCallback? onChanged;

  void _onSelected(BuildContext context, _DetailMenuAction action) {
    final state = ProviderScope.containerOf(context, listen: false).read(
      appStateProvider.notifier,
    );
    switch (action) {
      case _DetailMenuAction.enqueue:
        Haptics.tap();
        reportEnqueue(context, state.enqueueTracks(tracks, sourceName: title));
      case _DetailMenuAction.share:
        Haptics.tap();
        unawaited(
          shareOrCopy(
            context,
            shareTextForRecord(
              title: title,
              subtitle: item.subtitle,
              url: state.browsableLink(item),
              kindLabel: item.kind?.label,
              template: shareTemplateOf(context),
            ),
            subject: title,
          ),
        );
      case _DetailMenuAction.copyLink:
        Haptics.tap();
        unawaited(
          Clipboard.setData(ClipboardData(text: state.browsableLink(item))),
        );
        if (context.mounted) {
          reportAppMessage(
            context,
            'Link copied to clipboard.',
            kind: AppMessageKind.success,
          );
        }
      case _DetailMenuAction.rename:
        final page = playlist;
        if (page == null || !context.mounted) return;
        unawaited(_rename(context, state, page));
      case _DetailMenuAction.delete:
        final page = playlist;
        if (page == null || !context.mounted) return;
        unawaited(_delete(context, state, page));
      case _DetailMenuAction.albumInfo:
        final record = album;
        if (record == null || !context.mounted) return;
        final theme = Theme.of(context);
        unawaited(
          showHapticDialog<void>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: Text(
                record.title.isNotEmpty ? record.title : item.title,
              ),
              content: SizedBox(
                width: 420,
                height: 420,
                child: AlbumInfoView(
                  album: record,
                  artist: record.artist,
                  theme: theme,
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: const Text('Close'),
                ),
              ],
            ),
          ),
        );
    }
  }

  /// Asks for a new name and applies it, reloading the page when it lands.
  Future<void> _rename(
    BuildContext context,
    AppState state,
    PlaylistDetail page,
  ) async {
    final controller = TextEditingController(text: page.title);
    final name = await showHapticDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Rename playlist'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Name'),
          onSubmitted: (value) => Navigator.of(dialogContext).pop(value.trim()),
        ),
        actions: [
          M3ETextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Cancel'),
          ),
          M3EFilledButton(
            onPressed: () =>
                Navigator.of(dialogContext).pop(controller.text.trim()),
            child: const Text('Rename'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (name == null || name.isEmpty || name == page.title) return;
    final ok = await state.renamePlaylist(page.id, name);
    if (!context.mounted) return;
    if (ok) onChanged?.call();
    reportAppMessage(
      context,
      ok ? 'Playlist renamed.' : 'Could not rename the playlist.',
      kind: ok ? AppMessageKind.success : AppMessageKind.failure,
    );
  }

  /// Confirms and deletes the playlist, leaving the page behind.
  Future<void> _delete(
    BuildContext context,
    AppState state,
    PlaylistDetail page,
  ) async {
    final confirmed = await showHapticDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete playlist?'),
        content: Text(
          '“${page.title}” will be deleted. This cannot be undone.',
        ),
        actions: [
          M3ETextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          M3EFilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    final ok = await state.deletePlaylist(page.id);
    if (!context.mounted) return;
    if (ok) {
      state.goBack();
    } else {
      reportAppMessage(
        context,
        'Could not delete the playlist.',
        kind: AppMessageKind.failure,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final record = album;
    final page = playlist;

    return MoreMenuButton(
      // The default flat trigger: the same component as the other headers'
      // ⋮, not a bespoke text-styled button. The entries are the page's.
      onOpen: Haptics.tap,
      sheetTitle: title,
      sheetSubtitle: item.subtitle,
      sheetArtworkUrl: item.displayArtwork,
      menuChildren: [
        if (tracks.isNotEmpty)
          M3EMenuItemButton(
            leadingIcon: const Icon(Icons.queue_music_rounded),
            onPressed: () => _onSelected(context, _DetailMenuAction.enqueue),
            child: const Text('Add to queue'),
          ),
        if (record != null)
          M3EMenuItemButton(
            leadingIcon: const Icon(Icons.info_outline_rounded),
            onPressed: () => _onSelected(context, _DetailMenuAction.albumInfo),
            child: const Text('Album info'),
          ),
        if (page != null && page.editable) ...[
          M3EMenuItemButton(
            leadingIcon: const Icon(Icons.drive_file_rename_outline_rounded),
            onPressed: () => _onSelected(context, _DetailMenuAction.rename),
            child: const Text('Rename playlist'),
          ),
          M3EMenuItemButton(
            leadingIcon: const Icon(Icons.delete_rounded),
            onPressed: () => _onSelected(context, _DetailMenuAction.delete),
            child: const Text('Delete playlist'),
          ),
        ],
        // The liked list is the app's own, with no address to copy.
        if (item.browseId != likedPlaylistId) ...[
          if (shareEntryAvailable())
            M3EMenuItemButton(
              leadingIcon: const Icon(Icons.share_rounded),
              onPressed: () => _onSelected(context, _DetailMenuAction.share),
              child: const Text('Share'),
            ),
          M3EMenuItemButton(
            leadingIcon: const Icon(Icons.link_rounded),
            onPressed: () => _onSelected(context, _DetailMenuAction.copyLink),
            child: const Text('Copy link'),
          ),
        ],
      ],
    );
  }
}
