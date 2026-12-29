// The shell's suspended snackbar, carried by a spring.
//
// On a wide window it rises from behind the player bar — the host sits below
// the bar in the window's stack, so its travel starts where the bar hides it.
// On a phone it rises from under the screen, since the bottom edge there
// belongs to the navigation bar and the transport. Either way it leaves the
// same way it arrived: the spring pulls it back down.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:m3e_core/m3e_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:motor/motor.dart';
import 'package:nixietube/sys/haptics.dart';
import 'package:nixietube/ui/a11y.dart';
import 'package:nixietube/ui/state/app_messages.dart';
import 'package:nixietube/ui/theme.dart';
import 'package:nixietube/ui/widgets/player_dock.dart';

/// The width a message bar stops growing at on a wide window.
const double _maxBarWidth = 640;

/// The spring the bar arrives and leaves on: firm and quick, with a small
/// overshoot so it reads as a settled object rather than a slide.
const _arrival = M3EMotion.custom(stiffness: 430, damping: 0.74);

/// The message bar, mounted in the shell's window stack just before the
/// player bar so the bar paints over its first few pixels.
class AppMessageHost extends ConsumerWidget {
  /// Creates the host; it reads the message state from above.
  const AppMessageHost({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(appMessagesProvider);
    final message = state.message;
    final visible = state.visible;
    if (message == null) return const SizedBox.shrink();
    final controller = ref.read(appMessagesProvider.notifier);
    final reduced = reducedMotionOf(ref);
    final compact = isCompactLayout(context);
    final safeBottom = MediaQuery.viewPaddingOf(context).bottom;
    // Where the bar rests, and how far it travels to get there: on a phone
    // the whole card starts under the screen; on a wide window it starts
    // behind the player bar, which is why the host paints below it.
    final restingBottom = compact
        ? snackBarEdge + safeBottom
        : playerBarHeight + snackBarEdge + safeBottom;
    final travel = compact ? snackBarEdge + safeBottom : restingBottom;

    return Positioned(
      left: snackBarEdge,
      right: snackBarEdge,
      bottom: restingBottom,
      child: IgnorePointer(
        ignoring: !visible,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: _maxBarWidth),
            child: SingleMotionBuilder(
              motion: _arrival.toMotion(),
              // The builder only mounts when a message arrives, so without
              // this the first spring would start at its target and the bar
              // would spawn in place instead of rising. The way out already
              // animates: it is a value change on the mounted builder.
              from: 0,
              value: visible ? 1.0 : 0.0,
              active: !reduced,
              builder: (context, t, _) {
                final opacity = t.clamp(0.0, 1.0);

                return Opacity(
                  opacity: opacity,
                  child: Transform.translate(
                    offset: Offset(0, (1 - t) * travel),
                    // The card's own height is the phone's other half of the
                    // trip: a fraction of one moves it exactly out of sight.
                    child: FractionalTranslation(
                      translation: Offset(0, 1 - t),
                      child: _MessageBar(
                        message: message,
                        onDismiss: controller.dismiss,
                        onAction: controller.runAction,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// The bar itself: an inverse-surface surface with the line, its action and
/// the close button, matching the M3 snackbar's own colours.
class _MessageBar extends StatelessWidget {
  const _MessageBar({
    required this.message,
    required this.onDismiss,
    required this.onAction,
  });

  final AppMessage message;
  final VoidCallback onDismiss;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final action = message.actionLabel;

    return Material(
      color: scheme.inverseSurface,
      elevation: 6,
      clipBehavior: Clip.antiAlias,
      borderRadius: const BorderRadius.all(Radius.circular(16)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
        child: Row(
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Text(
                  message.text,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onInverseSurface,
                  ),
                ),
              ),
            ),
            if (action != null)
              TextButton(
                onPressed: Haptics.tapThen(onAction),
                style: TextButton.styleFrom(
                  foregroundColor: scheme.inversePrimary,
                  minimumSize: const Size(0, 40),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                ),
                child: Text(action),
              ),
            IconButton(
              onPressed: Haptics.tapThen(onDismiss),
              tooltip: 'Dismiss',
              iconSize: 20,
              color: scheme.onInverseSurface,
              icon: const Icon(Icons.close_rounded),
            ),
          ],
        ),
      ),
    );
  }
}
