// The badge next to the Now Playing actions that names the stream the
// player actually got.
//
// It reads what the resolver picked rather than what the quality setting
// asked for: a track whose best stream is a 128 kbps AAC says so, instead
// of echoing the ceiling the settings asked for.

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../theme.dart';
import '../../core/models/stream_quality.dart';

/// Codec and bitrate of the playing stream, as one small pill.
///
/// Draws nothing until a stream has been resolved, and on a phone drops
/// the "kbps" suffix: the header there shares its width with the source
/// label, and the number alone already reads as a bitrate next to a codec.
class QualityPill extends StatelessWidget {
  const QualityPill({super.key});

  @override
  Widget build(BuildContext context) {
    final quality = context.select<AppState, StreamQuality?>(
      (s) => s.playerState.quality,
    );
    if (quality == null || quality.isEmpty) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final label = isCompactLayout(context)
        ? quality.compactLabel
        : quality.label;
    return Semantics(
      label: 'Stream quality: ${quality.label}',
      excludeSemantics: true,
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 4),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
        // The same glass the transport's thumbs sit in: a translucent wash
        // of the surface under it, a hairline of outline, and a capsule
        // edge — so the header's chrome reads as one material.
        decoration: BoxDecoration(
          color: scheme.onSurface.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: scheme.outlineVariant.withValues(alpha: 0.45),
          ),
        ),
        child: Text(
          label,
          maxLines: 1,
          style: text.labelSmall?.copyWith(
            color: scheme.onSurfaceVariant,
            letterSpacing: 0.2,
          ),
        ),
      ),
    );
  }
}
