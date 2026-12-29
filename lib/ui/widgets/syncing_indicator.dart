// Subtle, non-invasive indicator shown while local/cached data is on screen
// and fresh remote data is being fetched in the background.

import 'package:m3e_core/m3e_core.dart';
import 'package:material_ui/material_ui.dart';

/// Default diameter of the compact syncing spinner.
const double _defaultSpinnerSize = 16;

/// Pill background opacity when a label accompanies the spinner.
const double _pillAlpha = 0.72;

/// Pill corner radius.
const double _pillRadius = 999;

/// A small, non-invasive spinner that appears only while [syncing] is true.
///
/// Renders [SizedBox.shrink] when idle so no animation frames are scheduled
/// outside active background syncs.
class SyncingIndicator extends StatelessWidget {
  /// Creates a syncing indicator; pass [label] (e.g. `'Syncing'`) to show a
  /// compact pill, or omit it for a bare spinner.
  const SyncingIndicator({
    super.key,
    required this.syncing,
    this.label,
    this.size = _defaultSpinnerSize,
  });

  /// Whether a remote refresh is in flight over already-visible local data.
  final bool syncing;

  /// Optional short label shown beside the spinner inside a muted pill.
  final String? label;

  /// Diameter of the spinner.
  final double size;

  @override
  Widget build(BuildContext context) {
    if (!syncing) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final text = label?.trim() ?? '';
    final spinner = M3ELoadingIndicator(
      constraints: BoxConstraints.tightFor(width: size, height: size),
      color: scheme.onSurfaceVariant,
    );

    if (text.isEmpty) {
      return Tooltip(
        message: 'Syncing…',
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: spinner,
        ),
      );
    }

    return Tooltip(
      message: '$text…',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHigh.withValues(alpha: _pillAlpha),
          borderRadius: const BorderRadius.all(Radius.circular(_pillRadius)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            spinner,
            const SizedBox(width: 6),
            Text(
              text,
              style: theme.textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
