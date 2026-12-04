// Accessibility motion helpers. The reduced-motion setting
// collapses animation durations to zero so motion-sensitive
// users get a static UI. Two flavours:
//
//   - [motionDuration] registers a dependency (call it inside
//     `build`) so the widget rebuilds when the setting flips;
//   - [readMotionDuration] only reads the current value (call
//     it from a callback, where registering is not possible).
//
// Both fall back to the full duration when no [AppState] is
// above the widget (standalone widget tests), matching the
// setting's off-by-default.

import 'package:material_ui/material_ui.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:provider/provider.dart';

/// Reads the reduced-motion flag, defaulting to false when no
/// [AppState] is in scope.
///
/// The OS "Reduce Motion" accessibility flag ([MediaQueryData.reduceMotion],
/// new in Flutter 3.50) is honored alongside the in-app toggle: a user who
/// asks the system to cut motion gets it everywhere, not only where the
/// app's own setting is on. `maybeReduceMotionOf` also registers a rebuild
/// on the aspect, so a live flip is picked up.
bool _reduced(BuildContext context, bool listen) {
  if (MediaQuery.maybeReduceMotionOf(context) ?? false) return true;
  try {
    if (listen) {
      return context.select<AppState, bool>((s) => s.config.reducedMotion);
    }

    return Provider.of<AppState>(context, listen: false).config.reducedMotion;
  } on ProviderNotFoundException {
    return false;
  }
}

/// Zero when reduced motion is on, else [d]. Call within `build`
/// so the widget rebuilds when the accessibility setting flips.
Duration motionDuration(BuildContext context, Duration d) =>
    _reduced(context, true) ? Duration.zero : d;

/// Zero when reduced motion is on, else [d]. Reads without
/// registering a dependency — safe to call outside `build`.
Duration readMotionDuration(BuildContext context, Duration d) =>
    _reduced(context, false) ? Duration.zero : d;

/// True when motion should collapse to a cut. Registers a dependency
/// (call it inside `build`), so a page transition rebuilds when the
/// setting flips.
bool reducedMotionOf(BuildContext context) => _reduced(context, true);

/// True when motion is reduced, read without registering a dependency —
/// safe to call from a callback, where a transition decides what it is
/// about to play.
bool readReducedMotion(BuildContext context) => _reduced(context, false);

/// True when the high-contrast theme is on. Registers a
/// dependency (call within `build`) so the widget rebuilds
/// when the setting flips; false when no [AppState] is in
/// scope (standalone widget tests).
bool highContrastOf(BuildContext context) {
  try {
    return context.select<AppState, bool>((s) => s.config.highContrast);
  } on ProviderNotFoundException {
    return false;
  }
}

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
