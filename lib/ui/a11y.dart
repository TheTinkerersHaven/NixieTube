// Accessibility motion helpers. The reduced-motion setting
// collapses animation durations to zero so motion-sensitive
// users get a static UI. Two flavours:
//
//   - [motionDuration] registers a dependency (call it inside
//     `build`) so the widget rebuilds when the setting flips;
//   - [readMotionDuration] only reads the current value (call
//     it from a callback, where registering is not possible).
//
// Both fall back to the full duration when no app state
// provider is above the widget (standalone widget tests),
// matching the setting's off-by-default.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/ui/state/app_state_provider.dart';

/// Reads the reduced-motion flag, defaulting to false when no app
/// state provider is in scope.
///
/// The OS "Reduce Motion" accessibility flag ([MediaQueryData.reduceMotion],
/// new in Flutter 3.50) is honored alongside the in-app toggle: a user who
/// asks the system to cut motion gets it everywhere, not only where the
/// app's own setting is on. `maybeReduceMotionOf` also registers a rebuild
/// on the aspect, so a live flip is picked up.
bool _reducedRead(BuildContext context) {
  if (MediaQuery.maybeReduceMotionOf(context) ?? false) return true;
  try {
    return ProviderScope.containerOf(
      context,
      listen: false,
    ).read(appStateProvider.notifier).config.reducedMotion;
  } on Object {
    return false;
  }
}

bool _reducedWatch(WidgetRef ref) {
  if (MediaQuery.maybeReduceMotionOf(ref.context) ?? false) return true;

  return ref.watch(configStateProvider.select((c) => c.reducedMotion));
}

bool _highContrastWatch(WidgetRef ref) =>
    ref.watch(configStateProvider.select((c) => c.highContrast));

/// Zero when reduced motion is on, else [d]. Call within `build`
/// so the widget rebuilds when the accessibility setting flips.
Duration motionDuration(WidgetRef ref, Duration d) =>
    _reducedWatch(ref) ? Duration.zero : d;

/// Zero when reduced motion is on, else [d]. Reads without
/// registering a dependency — safe to call outside `build`.
Duration readMotionDuration(BuildContext context, Duration d) =>
    _reducedRead(context) ? Duration.zero : d;

/// True when motion should collapse to a cut. Registers a dependency
/// (call it inside `build`), so a page transition rebuilds when the
/// setting flips.
bool reducedMotionOf(WidgetRef ref) => _reducedWatch(ref);

/// True when motion is reduced, read without registering a dependency —
/// safe to call from a callback, where a transition decides what it is
/// about to play.
bool readReducedMotion(BuildContext context) => _reducedRead(context);

/// True when the high-contrast theme is on. Registers a
/// dependency (call within `build`) so the widget rebuilds
/// when the setting flips.
bool highContrastOf(WidgetRef ref) => _highContrastWatch(ref);

/// Scrolls [controller] to [offset], honoring the reduced-motion
/// setting.
///
/// A zero-length scroll animation is not allowed by the framework, so
/// the reduced case jumps instead of animating — which is the very
/// motion the setting turns off.
void scrollToOffset(
  BuildContext context,
  ScrollController controller,
  double offset, {
  Duration duration = const Duration(milliseconds: 300),
  Curve curve = Curves.easeOut,
}) {
  if (readMotionDuration(context, duration) == Duration.zero) {
    controller.jumpTo(offset);

    return;
  }
  controller.animateTo(offset, duration: duration, curve: curve);
}
