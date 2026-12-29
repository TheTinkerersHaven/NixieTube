// Library screen: tabbed playlists,
// artists and liked songs.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:m3e_core/m3e_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/sys/haptics.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/state/app_state_provider.dart';
import 'package:nixietube/ui/theme.dart';
import 'package:nixietube/ui/widgets/app_message.dart';
import 'package:nixietube/ui/widgets/artwork_image.dart';
import 'package:nixietube/ui/widgets/cards.dart';
import 'package:nixietube/ui/widgets/detail_header.dart';
import 'package:nixietube/ui/widgets/haptic_dialog.dart';
import 'package:nixietube/ui/widgets/player_dock.dart' show playerBarHeight;
import 'package:nixietube/ui/widgets/rails.dart';
import 'package:nixietube/ui/widgets/screen_list.dart';
import 'package:nixietube/ui/widgets/syncing_indicator.dart';
import 'package:silky_scroll/silky_scroll.dart';

/// Account library (playlists, artists, liked songs).
class LibraryScreen extends ConsumerWidget {
  /// Builds the library tab; everything it shows is read from the app state
  /// above it.
  const LibraryScreen({super.key});

  /// Prompts for a playlist name, creates it, and reports
  /// the outcome in a SnackBar.
  Future<void> _createPlaylist(BuildContext context, AppState state) async {
    final name = await showHapticDialog<String>(
      context: context,
      builder: (context) => const _NewPlaylistDialog(),
    );
    if (name == null || name.isEmpty) return;
    final id = await state.createPlaylist(name);
    if (!context.mounted) return;
    reportAppMessage(
      context,
      id != null
          ? 'Playlist “$name” created.'
          : 'Could not create the playlist.',
      kind: id != null ? AppMessageKind.success : AppMessageKind.failure,
    );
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
            onPressed: Haptics.tapThen(() => state.go(Screen.settings)),
            child: const Text('Open Settings'),
          ),
        ],
      ),
    );
  }

  Widget _tabs(BuildContext context, WidgetRef ref) {
    // Narrow selects: tabs re-render only for loading-state change
    // and count changes, not for every app notification.
    final loading = ref.watch(
      libraryStateProvider.select(
        (s) => s.libraryLoading && s.playlists.isEmpty,
      ),
    );
    final counts = ref.watch(
      libraryStateProvider.select(
        (s) => (s.playlists.length, s.artists.length),
      ),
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
                _playlistsTab(ref),
                _artistsTab(context, ref),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _playlistsTab(WidgetRef ref) {
    // Identity-stable select: identical playlists (unchanged order) do
    // not trigger a layout pass.
    final playlists = ref.watch(
      libraryStateProvider.select((s) => s.playlists),
    );
    final state = ref.read(appStateProvider.notifier);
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

  Widget _artistsTab(BuildContext context, WidgetRef ref) {
    // Narrow selects: artist rails rebuild only when roster or
    // listening history changes.
    final artists = ref.watch(libraryStateProvider.select((s) => s.artists));
    final recent = ref.watch(
      libraryStateProvider.select((s) => s.recentArtists),
    );
    final state = ref.read(appStateProvider.notifier);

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
            onTap: Haptics.tapThen(
              () => state.go(Screen.detail, detail: a),
            ),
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
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.read(appStateProvider.notifier);
    final account = ref.watch(accountStateProvider.select((s) => s.account));
    final syncing = ref.watch(
      libraryStateProvider.select(
        (s) =>
            s.libraryLoading &&
            (s.playlists.isNotEmpty ||
                s.artists.isNotEmpty ||
                s.liked.isNotEmpty),
      ),
    );

    // The library is the index of the account's own lists. Opening one
    // pushes a page of its own — albums and playlists share that view — so
    // nothing here has a second mode.
    return Stack(
      fit: StackFit.expand,
      children: [
        SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              DetailHeader(
                title: 'Library',
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SyncingIndicator(syncing: syncing, label: 'Syncing'),
                    if (syncing) const SizedBox(width: 4),
                    IconButton(
                      icon: const Icon(Icons.settings_rounded),
                      tooltip: 'Settings',
                      onPressed: Haptics.tapThen(
                        () => state.go(Screen.settings),
                      ),
                    ),
                  ],
                ),
              ),
              if (account == null)
                _signInPrompt(context, state)
              else
                Expanded(child: _tabs(context, ref)),
            ],
          ),
        ),
        if (account != null)
          Positioned(
            // The body fills the full screen, so measure from the real
            // bottom edge: clear whatever the shell stacks there — the
            // navigation bar and the mini player on a phone, the single
            // player bar on a desktop — then leave a small gap so the FAB
            // floats above the player rather than over it.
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
