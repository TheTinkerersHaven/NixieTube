// The badge that names the stream the player actually got.
//
// It reads what the resolver picked rather than what the quality setting
// asked for: a track whose best stream is a 128 kbps AAC says so, instead
// of echoing the ceiling the settings asked for.
//
// Only the phone header wears this pill: there it ends a row of two controls
// with nothing to interrupt. The desktop header carries the same label in
// the source lockup instead, because a static badge between the lyrics tools
// and the overflow read as a third kind of button.

import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/models/stream_quality.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/theme.dart';
import 'package:provider/provider.dart';

/// Codec and bitrate of the playing stream, as one small pill.
///
/// Draws nothing until a stream has been resolved, and on a phone drops
/// the "kbps" suffix: the header there shares its width with the source
/// label, and the number alone already reads as a bitrate next to a codec.
class QualityPill extends StatelessWidget {
  /// Creates the pill from whichever stream the player reports.
  const QualityPill({super.key});

  @override
  Widget build(BuildContext context) {
    final quality = context.select<AppState, StreamQuality?>(
      (s) => s.playerState.quality,
    );
    if (quality == null || quality.isEmpty) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final compact = isCompactLayout(context);
    final label = compact ? quality.compactLabel : quality.label;

    return Semantics(
      label: 'Stream quality: ${quality.label}',
      excludeSemantics: true,
      child: Container(
        // Spacing lives here, not in the header rows: the pill draws nothing
        // when there is no stream, and a spacer in the row would leave a hole
        // where it would have been.
        //
        // The gaps say what belongs together. The stream's quality is part of
        // the track's own actions, so it sits close to the ⋮ and well away
        // from the lyrics tools — which are about the lyrics, not about the
        // stream. Around 8 reads as one group, around 20 as two.
        margin: EdgeInsets.only(left: compact ? 8 : 20, right: 8),
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 2),
        // The same glass the transport's thumbs sit in: a translucent wash
        // of the surface under it, a hairline of outline, and a capsule
        // edge — so the header's chrome reads as one material.
        decoration: BoxDecoration(
          color: scheme.onSurface.withValues(alpha: 0.08),
          borderRadius: const BorderRadius.all(Radius.circular(999)),
          border: Border.all(
            // The transport thumbs' own hairline: the pill is the same glass,
            // and it has to stay recognisably the same glass.
            color: scheme.outlineVariant.withValues(alpha: 0.45),
          ),
        ),
        child: Text(
          label,
          maxLines: 1,
          style: text.labelSmall?.copyWith(
            // A label, not a control: it sits below the icons' weight so the
            // eye goes to the actions first.
            color: scheme.onSurfaceVariant.withValues(alpha: 0.9),
            letterSpacing: 0.2,
          ),
        ),
      ),
    );
  }
}
