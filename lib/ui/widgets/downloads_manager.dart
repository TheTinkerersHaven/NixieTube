// The Settings section that manages saved downloads: every song kept for
// offline listening, with its size, a re-download and a delete.
//
// It reads the durable downloads directory through [Downloads], which
// republishes the cache's revision counter, so a download that starts or
// lands from anywhere in the app refreshes this list too.

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/core/player/downloads.dart';
import 'package:nixietube/sys/haptics.dart';
import 'package:nixietube/ui/widgets/artwork_image.dart';

/// Side of the square cover each row shows, and the radius it is rounded to.
const double _coverSize = 44;
const double _coverRadius = 8;

/// Lists the saved downloads and lets each be fetched again or removed.
class DownloadsManager extends StatelessWidget {
  /// Manages the downloads the app's [Downloads] seam exposes.
  const DownloadsManager({super.key, required this.downloads});

  /// The download cache the section reads and writes.
  final Downloads downloads;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;

    return ListenableBuilder(
      listenable: downloads,
      builder: (context, _) {
        final stored = downloads.downloaded();
        final total = stored.fold<int>(0, (sum, item) => sum + item.bytes);
        if (stored.isEmpty) {
          return Text(
            "Nothing saved for offline listening yet. Open a song's menu "
            'and choose Download to keep it here.',
            style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
          );
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${_songs(stored.length)} · ${formatStoredBytes(total)} saved',
              style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 8),
            for (final item in stored)
              _DownloadRow(downloads: downloads, item: item),
          ],
        );
      },
    );
  }
}

/// One saved song: cover, title and credits, size, and the two actions.
class _DownloadRow extends StatelessWidget {
  const _DownloadRow({required this.downloads, required this.item});

  final Downloads downloads;
  final StoredDownload item;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final info = item.track;
    final track = info == null ? null : Track.fromJson(info);
    final title = track?.title.trim() ?? '';
    final artists = track?.artistNames() ?? '';
    final progress = downloads.progressOf(item.videoId);
    final subtitle = progress != null
        ? 'Downloading… ${progress.total > 0 ? '${(progress.received / progress.total * 100).round()}%' : formatStoredBytes(progress.received)}'
        : [
            if (artists.isNotEmpty) artists else item.videoId,
            formatStoredBytes(item.bytes),
          ].join(' · ');

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          ArtworkImage(
            track?.displayArtwork,
            size: _coverSize,
            radius: _coverRadius,
            iconSize: _coverSize / 2,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title.isEmpty ? item.videoId : title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.bodyLarge,
                ),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            tooltip: 'Download again',
            onPressed: progress != null
                ? null
                : Haptics.tapThen(
                    () => unawaited(
                      downloads.redownload(item.videoId, info: info),
                    ),
                  ),
          ),
          IconButton(
            icon: const Icon(Icons.delete_outline_rounded),
            tooltip: 'Delete download',
            onPressed: progress != null
                ? null
                : Haptics.tapThen(() => downloads.remove(item.videoId)),
          ),
        ],
      ),
    );
  }
}

/// "1 song" / "N songs".
String _songs(int count) => count == 1 ? '1 song' : '$count songs';

/// Human size for a download: whole gigabytes once it gets there.
String formatStoredBytes(int bytes) {
  const mib = 1024 * 1024;
  if (bytes < 1024 * mib) return '${(bytes / mib).round()} MB';

  return '${(bytes / (1024 * mib)).toStringAsFixed(1)} GB';
}
