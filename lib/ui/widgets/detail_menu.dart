// Top-right overflow menu for an album or playlist detail view.
//
// It queues the whole record behind what is playing, copies its link and —
// on an album — opens its info. Play and Shuffle stay in the page's own
// header, where the decision to start something belongs.

import 'dart:async' show unawaited;

import 'package:flutter/services.dart';
import 'package:m3e_core/m3e_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/widgets/album_info.dart';
import 'package:nixietube/ui/widgets/album_panel.dart' show reportEnqueue;
import 'package:nixietube/ui/widgets/app_message.dart';
import 'package:nixietube/ui/widgets/share_action.dart';
import 'package:provider/provider.dart';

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

  void _onSelected(BuildContext context, _DetailMenuAction action) {
    final state = context.read<AppState>();
    switch (action) {
      case _DetailMenuAction.enqueue:
        reportEnqueue(context, state.enqueueTracks(tracks, sourceName: title));
      case _DetailMenuAction.share:
        unawaited(
          shareOrCopy(
            context,
            shareTextFor(title, state.browsableLink(item)),
            subject: title,
          ),
        );
      case _DetailMenuAction.copyLink:
        unawaited(
          Clipboard.setData(ClipboardData(text: state.browsableLink(item))),
        );
        if (context.mounted) {
          reportAppMessage(context, 'Link copied to clipboard.');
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
        showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(record.title.isNotEmpty ? record.title : item.title),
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
    final name = await showDialog<String>(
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
    if (ok) state.reloadDetail();
    reportAppMessage(
      context,
      ok ? 'Playlist renamed.' : 'Could not rename the playlist.',
    );
  }

  /// Confirms and deletes the playlist, leaving the page behind.
  Future<void> _delete(
    BuildContext context,
    AppState state,
    PlaylistDetail page,
  ) async {
    final confirmed = await showDialog<bool>(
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
      reportAppMessage(context, 'Could not delete the playlist.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final record = album;
    final page = playlist;

    return M3EPopupMenuButton<_DetailMenuAction>(
      tooltip: 'More actions',
      icon: const Icon(Icons.more_vert_rounded),
      // A 40dp circular tonal trigger (the popup's default style is
      // tonal; pinning the size to 40x40 makes the round shape a circle).
      triggerDecoration: const M3EButtonDecoration(
        fixedSize: Size(40, 40),
        padding: EdgeInsets.zero,
      ),
      onSelected: (action) => _onSelected(context, action),
      itemBuilder: (context) => [
        if (tracks.isNotEmpty)
          const M3EPopupMenuItem<_DetailMenuAction>(
            value: _DetailMenuAction.enqueue,
            child: Row(
              children: [
                Icon(Icons.queue_music_rounded),
                SizedBox(width: 12),
                Text('Add to queue'),
              ],
            ),
          ),
        if (record != null)
          const M3EPopupMenuItem<_DetailMenuAction>(
            value: _DetailMenuAction.albumInfo,
            child: Row(
              children: [
                Icon(Icons.info_outline_rounded),
                SizedBox(width: 12),
                Text('Album info'),
              ],
            ),
          ),
        if (page != null && page.editable) ...[
          const M3EPopupMenuItem<_DetailMenuAction>(
            value: _DetailMenuAction.rename,
            child: Row(
              children: [
                Icon(Icons.drive_file_rename_outline_rounded),
                SizedBox(width: 12),
                Text('Rename playlist'),
              ],
            ),
          ),
          const M3EPopupMenuItem<_DetailMenuAction>(
            value: _DetailMenuAction.delete,
            child: Row(
              children: [
                Icon(Icons.delete_rounded),
                SizedBox(width: 12),
                Text('Delete playlist'),
              ],
            ),
          ),
        ],
        // The liked list is the app's own, with no address to copy.
        if (item.browseId != likedPlaylistId) ...[
          if (shareEntryAvailable())
            const M3EPopupMenuItem<_DetailMenuAction>(
              value: _DetailMenuAction.share,
              child: Row(
                children: [
                  Icon(Icons.share_rounded),
                  SizedBox(width: 12),
                  Text('Share'),
                ],
              ),
            ),
          const M3EPopupMenuItem<_DetailMenuAction>(
            value: _DetailMenuAction.copyLink,
            child: Row(
              children: [
                Icon(Icons.link_rounded),
                SizedBox(width: 12),
                Text('Copy link'),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
