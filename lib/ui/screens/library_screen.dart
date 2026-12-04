// Library screen: tabbed playlists,
// artists and liked songs, plus the open-playlist view.

import 'package:m3e_core/m3e_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/theme.dart';
import 'package:nixietube/ui/widgets/album_panel.dart';
import 'package:nixietube/ui/widgets/artwork_image.dart';
import 'package:nixietube/ui/widgets/cards.dart';
import 'package:nixietube/ui/widgets/detail_header.dart';
import 'package:nixietube/ui/widgets/page_swap.dart';
import 'package:nixietube/ui/widgets/palette_backdrop.dart';
import 'package:nixietube/ui/widgets/player_dock.dart' show playerBarHeight;
import 'package:nixietube/ui/widgets/rails.dart';
import 'package:nixietube/ui/widgets/screen_list.dart';
import 'package:provider/provider.dart';
import 'package:silky_scroll/silky_scroll.dart';

enum _PlaylistMenuAction { rename, delete }

/// Collage sources an opened playlist's view paints for [playlist].
///
/// Every playlist shows a mosaic of its first songs except the liked
/// list, which has a cover of its own (the liked-music artwork): it
/// shows that single image instead of a collage.
List<String> playlistViewArts(AccountPlaylist playlist) =>
    playlist.id == '__liked' ? const [] : playlist.arts;

/// Account library (playlists, artists, liked songs).
class LibraryScreen extends StatelessWidget {
  /// Builds the library tab; everything it shows is read from the app state
  /// above it.
  const LibraryScreen({super.key});

  /// Prompts for a playlist name, creates it, and reports
  /// the outcome in a SnackBar.
  Future<void> _createPlaylist(BuildContext context, AppState state) async {
    final name = await showDialog<String>(
      context: context,
      builder: (context) => const _NewPlaylistDialog(),
    );
    if (name == null || name.isEmpty) return;
    final id = await state.createPlaylist(name);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          id != null
              ? 'Playlist “$name” created.'
              : 'Could not create the playlist.',
        ),
      ),
    );
  }

  /// Palette for the open-playlist wash. Resolves the same artwork
  /// URL as AlbumPlaylistView (which triggers the computation), so
  /// both read the same cached bands; empty until it lands.
  /// Trailing action in the shared header: settings at the library root,
  /// playlist edits when a playlist is open.
  Widget? _headerTrailing(
    BuildContext context,
    AppState state,
    OpenPlaylist? opened,
  ) {
    if (opened == null) {
      return IconButton(
        icon: const Icon(Icons.settings_rounded),
        tooltip: 'Settings',
        onPressed: () => state.go(Screen.settings),
      );
    }
    if (!opened.editable) return null;

    return M3EPopupMenuButton<_PlaylistMenuAction>(
      tooltip: 'More actions',
      icon: const Icon(Icons.more_vert_rounded),
      onSelected: (action) => _handlePlaylistEdit(
        context,
        state,
        opened,
        action == _PlaylistMenuAction.rename ? 'rename' : 'delete',
      ),
      itemBuilder: (context) => const [
        M3EPopupMenuItem<_PlaylistMenuAction>(
          value: _PlaylistMenuAction.rename,
          child: Row(
            children: [
              Icon(Icons.drive_file_rename_outline_rounded),
              SizedBox(width: 12),
              Text('Rename playlist'),
            ],
          ),
        ),
        M3EPopupMenuItem<_PlaylistMenuAction>(
          value: _PlaylistMenuAction.delete,
          child: Row(
            children: [
              Icon(Icons.delete_rounded),
              SizedBox(width: 12),
              Text('Delete playlist'),
            ],
          ),
        ),
      ],
    );
  }

  /// Cover whose palette washes the background behind an open
  /// playlist: the playlist's own art, else the first track's cover.
  String? _artUrlFor(OpenPlaylist opened) {
    final covers = opened.tracks
        .map((t) => t.displayArtwork)
        .whereType<String>()
        .where((u) => u.isNotEmpty)
        .toSet()
        .toList();

    return opened.playlist.art ?? (covers.isNotEmpty ? covers.first : null);
  }

  Widget _signInPrompt(BuildContext context, AppState state) {
    return Padding(
      padding: const EdgeInsets.all(screenPadding),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Sign in to see your library, likes and playlists.'),
          const SizedBox(height: 12),
          M3EFilledButton(
            onPressed: () => state.go(Screen.settings),
            child: const Text('Open Settings'),
          ),
        ],
      ),
    );
  }

  Widget _openPlaylist(
    BuildContext context,
    AppState state,
    OpenPlaylist opened,
  ) {
    final pl = opened.playlist;
    // Narrow selects: playlist view rebuilds only when the liked
    // note or the account fields it paints actually change.
    final note = context.select<AppState, String?>((s) => s.likedLoadNote);
    final account = context.select<AppState, String?>((s) => s.account);
    final accountAvatar = context.select<AppState, String?>(
      (s) => s.accountAvatar,
    );

    return AlbumPlaylistView(
      title: pl.title,
      subtitle: pl.id == '__liked'
          ? (note == null ? 'Automatic playlist' : 'Automatic playlist · $note')
          : opened.subtitle,
      description: '',
      art: pl.art,
      arts: playlistViewArts(pl),
      owner: pl.id == '__liked'
          ? (account != null ? ArtistRef(account) : null)
          : (opened.author ??
                (pl.owner.isEmpty
                    ? null
                    : ArtistRef(
                        pl.owner,
                        browseId: pl.ownerId.isEmpty ? null : pl.ownerId,
                      ))),
      ownerAvatarUrl: pl.id == '__liked' ? accountAvatar : null,
      tracks: opened.tracks,
      numbered: false,
      topPadding: 16,
      // libraryLoading rides the palette of list-empty states: select
      // it so skeleton fills only appear while loading fresh.
      listLoading:
          context.select<AppState, bool>((s) => s.libraryLoading) &&
          opened.tracks.isEmpty,
      // Only playlists the account can edit show remove actions; public
      // and read-only lists opened from any surface look the same.
      removable: opened.editable,
      onRemoveTrack: opened.editable
          ? (t) => state.removeTrackFromPlaylist(pl.id, t)
          : null,
    );
  }

  /// Renames or deletes the open playlist from the header menu.
  Future<void> _handlePlaylistEdit(
    BuildContext context,
    AppState state,
    OpenPlaylist opened,
    String action,
  ) async {
    if (action == 'rename') {
      final controller = TextEditingController(text: opened.playlist.title);
      final newName = await showDialog<String>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Rename playlist'),
          content: TextField(
            controller: controller,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'Name'),
            onSubmitted: (v) => Navigator.of(context).pop(v.trim()),
          ),
          actions: [
            M3ETextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cancel'),
            ),
            M3EFilledButton(
              onPressed: () =>
                  Navigator.of(context).pop(controller.text.trim()),
              child: const Text('Rename'),
            ),
          ],
        ),
      );
      if (newName == null ||
          newName.isEmpty ||
          newName == opened.playlist.title) {
        controller.dispose();

        return;
      }
      final ok = await state.renamePlaylist(opened.playlist.id, newName);
      controller.dispose();
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            ok ? 'Playlist renamed.' : 'Could not rename the playlist.',
          ),
        ),
      );

      return;
    }
    if (action == 'delete') {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Delete playlist?'),
          content: Text(
            '“${opened.playlist.title}” will be deleted. '
            'This cannot be undone.',
          ),
          actions: [
            M3ETextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            M3EFilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Delete'),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
      final ok = await state.deletePlaylist(opened.playlist.id);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            ok ? 'Playlist deleted.' : 'Could not delete the playlist.',
          ),
        ),
      );
    }
  }

  Widget _tabs(BuildContext context, AppState state) {
    // Narrow selects: tabs re-render only for loading-state change
    // and count changes, not for every app notification.
    final loading = context.select<AppState, bool>(
      (s) => s.libraryLoading && s.playlists.isEmpty,
    );
    final counts = context.select<AppState, (int, int)>(
      (s) => (s.playlists.length, s.artists.length),
    );
    if (loading) {
      return const Center(child: M3ELoadingIndicator());
    }
    final tabs = ['Playlists (${counts.$1})', 'Artists (${counts.$2})'];

    return DefaultTabController(
      length: 2,
      child: Column(
        children: [
          TabBar(tabs: [for (final t in tabs) Tab(text: t)]),
          Expanded(
            child: TabBarView(
              children: [
                _playlistsTab(context, state),
                _artistsTab(context, state),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _playlistsTab(BuildContext context, AppState state) {
    // Identity-stable select: identical playlists (unchanged order) do
    // not trigger a layout pass.
    final playlists = context.select<AppState, List<AccountPlaylist>>(
      (s) => s.playlists,
    );
    if (playlists.isEmpty) {
      return const Center(child: Text('No playlists yet.'));
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final cols = (constraints.maxWidth / 150).floor().clamp(2, 8);

        return SilkyGridView.builder(
          scrollSpeed: 1.5,
          silkyScrollDuration: const Duration(milliseconds: 700),
          animationCurve: Curves.easeOutQuart,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: cols,
          ),
          padding: const EdgeInsets.fromLTRB(
            screenPadding,
            screenPadding,
            screenPadding,
            screenPadding + playerBarClearance,
          ),
          itemCount: playlists.length,
          itemBuilder: (context, index) {
            final pl = playlists[index];

            return QuickPickCard(
              title: pl.title,
              subtitle: '${pl.itemCount} songs',
              art: pl.art ?? (pl.arts.isNotEmpty ? pl.arts.first : null),
              onTap: () => state.openPlaylist(pl),
            );
          },
        );
      },
    );
  }

  Widget _artistsTab(BuildContext context, AppState state) {
    // Narrow selects: artist rails rebuild only when roster or
    // listening history changes.
    final artists = context.select<AppState, List<BrowseItem>>(
      (s) => s.artists,
    );
    final recent = context.select<AppState, List<BrowseItem>>(
      (s) => s.recentArtists,
    );

    return screenList(
      children: [
        BrowseRail(
          title: 'Followed',
          items: artists,
          circular: true,
          onOpen: (item) => state.go(Screen.detail, detail: item),
        ),
        Text(
          'Recently listened',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 8),
        for (final a in recent)
          ListTile(
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 4,
              vertical: 2,
            ),
            onTap: () => state.go(Screen.detail, detail: a),
            leading: ArtworkImage(
              a.thumbnails.isEmpty
                  ? null
                  : a.thumbnails
                        .reduce((x, y) => x.width >= y.width ? x : y)
                        .url,
              size: 48,
              circular: true,
              iconSize: 24,
            ),
            title: Text(a.title, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(
              a.subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    // Narrow selects, not a full watch: the screen now rebuilds only for
    // playlist and sign-in changes, and the async backdrop palette
    // (ensurePalette → cached bands) arrives through state.paletteTick
    // instead of an app-wide notification. state.read() below covers
    // all imperative calls (callbacks), which never need reactivity.
    final state = context.read<AppState>();
    final opened = context.select<AppState, OpenPlaylist?>(
      (s) => s.openedPlaylist,
    );
    final account = context.select<AppState, String?>((s) => s.account);

    // Backdrop fills the whole screen, header row included: the
    // title and settings icon sit on the wash, like Now Playing.
    return Stack(
      fit: StackFit.expand,
      children: [
        if (opened != null)
          RepaintBoundary(
            child: ArtworkBackdrop(
              artUrl: _artUrlFor(opened),
              paletteFor: state.paletteFor,
              ensurePalette: state.ensurePalette,
              tick: state.paletteTick,
            ),
          ),
        // The wash behind stays full-bleed (it is the Stack's own
        // backdrop); only the header + content clear the status bar.
        SafeArea(
          bottom: false,
          child: PageSwap(
            // Opening the playlist is one level down the hierarchy, so it
            // comes in from the end of the axis and goes back out the same
            // way — the app's version of the forward-and-backward move a
            // pushed screen makes (and the one Settings uses), instead of
            // popping in.
            forward: opened != null,
            child: KeyedSubtree(
              key: ValueKey(opened?.playlist.id ?? '__library_root'),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  DetailHeader(
                    title: opened?.playlist.title ?? 'Library',
                    onBack: opened == null ? null : state.closePlaylist,
                    trailing: _headerTrailing(context, state, opened),
                  ),
                  if (opened != null)
                    Expanded(child: _openPlaylist(context, state, opened))
                  else if (account == null)
                    _signInPrompt(context, state)
                  else
                    Expanded(child: _tabs(context, state)),
                ],
              ),
            ),
          ),
        ),
        if (account != null && opened == null)
          Positioned(
            // The body fills the full screen, so measure from the real
            // bottom edge: clear whatever the shell stacks there — the
            // navigation bar and the mini player on a phone, the single
            // player bar on a desktop — then leave a small gap so the FAB
            // floats above the player rather than over it. The phone's two
            // rows used to be added on every layout, which floated the button
            // a navigation bar's height above a desktop's player bar.
            right: screenPadding,
            bottom:
                MediaQuery.viewPaddingOf(context).bottom +
                (isCompactLayout(context)
                    ? mobileNavHeight + mobilePlayerBarHeight
                    : playerBarHeight) +
                screenPadding,
            child: M3EFloatingActionButton(
              shape: M3EButtonShape.square,
              onPressed: () => _createPlaylist(context, state),
              tooltip: 'New playlist',
              child: const Icon(Icons.playlist_add_rounded),
            ),
          ),
      ],
    );
  }
}

/// Dialog prompting for a new playlist name.
///
/// The text controller is owned by the dialog's state and disposed only
/// when the dialog is fully removed from the tree, so dismissing or
/// canceling the dialog never leaves a disposed controller in use.
class _NewPlaylistDialog extends StatefulWidget {
  const _NewPlaylistDialog();

  @override
  State<_NewPlaylistDialog> createState() => _NewPlaylistDialogState();
}

class _NewPlaylistDialogState extends State<_NewPlaylistDialog> {
  final controller = TextEditingController();

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('New playlist'),
      content: TextField(
        controller: controller,
        autofocus: true,
        decoration: const InputDecoration(labelText: 'Name'),
        onSubmitted: (v) => Navigator.of(context).pop(v.trim()),
      ),
      actions: [
        M3ETextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        M3EFilledButton(
          onPressed: () => Navigator.of(context).pop(controller.text.trim()),
          child: const Text('Create'),
        ),
      ],
    );
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }
}
