// The tick that follows a downloaded song's name in a list or a card.
//
// It sits beside the name rather than inside it, so a title that runs out
// against its ellipsis never hides the fact that the song is kept, and it
// listens to the download cache itself: a download finishing repaints the
// mark without the row above it listening to every step.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/ui/state/app_state_provider.dart';

/// A download-done icon for [videoId], or nothing at all while the song is
/// not kept.
class DownloadedMark extends ConsumerWidget {
  /// Creates the mark; [gap] is the space between it and the name before it.
  const DownloadedMark({
    super.key,
    required this.videoId,
    this.size = 15,
    this.gap = 6,
  });

  /// The song the mark stands for.
  final String videoId;

  /// The icon's side.
  final double size;

  /// The space before the icon.
  final double gap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final downloads = ref.watch(
      appShellStateProvider.select((s) => s.downloads),
    );
    if (downloads == null) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;

    return ListenableBuilder(
      listenable: downloads,
      builder: (context, _) {
        if (!downloads.isDownloaded(videoId)) return const SizedBox.shrink();

        return Padding(
          padding: EdgeInsets.only(left: gap),
          child: Icon(
            Icons.download_done_rounded,
            size: size,
            color: scheme.onSurfaceVariant,
          ),
        );
      },
    );
  }
}
