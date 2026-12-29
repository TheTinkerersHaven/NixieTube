// The app's screen-swap transitions, in Material 3's terms.
//
// Every level of NixieTube replaces one view with another inside the same
// widget slot — a tab, an opened playlist, a settings category — and they all
// animate through [PageSwap] instead of each site inventing a cut or its own
// switcher. Real pushed routes go through [NixiePageTransitionsBuilder],
// which builds the same patterns out of the route's own animations.
//
// The pattern is chosen by the relationship, not by taste:
//
//  * a top-level destination change has no relationship → fade through;
//  * going into a page and coming back out is a hierarchy → forward and
//    backward, sliding in from the end of the axis (the right, in a
//    left-to-right layout);
//  * two panes beside one another are peers → lateral.
//
// See `motion.dart` for the tokens, the handover and the geometry every
// pattern shares.

import 'package:material_ui/material_ui.dart';

import 'package:nixietube/ui/a11y.dart';
import 'package:nixietube/ui/motion.dart';

/// Swaps between two views with an M3 transition pattern.
///
/// Give [child] a `ValueKey` that changes with the view, so a move that
/// keeps the same widget type (artist → album, category → category) still
/// animates. [fill] sizes each view to the whole slot; pass false when the
/// parent sizes to its child, as a page body may.
class PageSwap extends StatelessWidget {
  /// Creates the swap of one view for another, animated as [pattern] and sized
  /// by [fill].
  const PageSwap({
    super.key,
    required this.child,
    required this.forward,
    this.fill = true,
    this.pattern = MotionPattern.forwardBackward,
  });

  /// The view to show now.
  final Widget child;

  /// True when navigating forward (into a page, onto a tab), false when
  /// coming back. Decides which way the incoming view travels.
  final bool forward;

  /// Whether both views fill the slot. False lets the slot size to its
  /// children as a plain stack would.
  final bool fill;

  /// Which relationship the two views have. A slot that replaces a whole page
  /// with the one under it keeps the default (in from the end of the axis);
  /// peers beside one another show [MotionPattern.lateral].
  final MotionPattern pattern;

  @override
  Widget build(BuildContext context) =>
      MotionSwap(pattern: pattern, forward: forward, fill: fill, child: child);
}

/// The M3 patterns for real page routes, on the platforms that have no page
/// transition of their own.
///
/// Android and iOS keep the platform's transition — M3's transitions guidance
/// is explicit that both "should use platform defaults for forward and
/// backward navigation" — so `theme.dart` only hands the desktop platforms
/// here. Which pattern a page uses comes from its settings when they
/// implement [MotionRouteSettings]; a route that does not say gets forward
/// and backward, because a route is normally pushed onto another.
class NixiePageTransitionsBuilder extends PageTransitionsBuilder {
  /// Creates the builder; the transitions theme holds one per desktop platform.
  const NixiePageTransitionsBuilder();

  @override
  Duration get transitionDuration => MotionDuration.medium2;

  @override
  Duration get reverseTransitionDuration => MotionDuration.medium2;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (readReducedMotion(context)) {
      // Reduced motion: the page fades in on its own, with no travel and no
      // scale, and the page below stays where it is.
      return FadeTransition(
        opacity: CurvedAnimation(parent: animation, curve: MotionCurve.enter),
        child: child,
      );
    }
    final pattern = switch (route.settings) {
      final MotionRouteSettings settings => settings.motionPattern,
      _ => MotionPattern.forwardBackward,
    };

    return MotionRouteTransition(
      pattern: pattern,
      animation: animation,
      secondaryAnimation: secondaryAnimation,
      child: child,
    );
  }
}

/// One route wearing an M3 pattern, driven by its own two animations.
///
/// [animation] is the page arriving; [secondaryAnimation] is another page
/// landing on top of it. Both run over the same duration, so a page's own
/// entrance and its neighbour's exit share one clock — which is what makes a
/// push read as a single move.
///
/// What shows at the handover — the outgoing page is gone by then and the
/// incoming one has only started — is the window behind the two pages, which
/// every screen paints in the page colour, so the dip reads as a quick fade
/// rather than as a hole.
class MotionRouteTransition extends StatelessWidget {
  /// Creates the transition for one route, driven by its own two animations.
  const MotionRouteTransition({
    super.key,
    required this.pattern,
    required this.animation,
    required this.secondaryAnimation,
    required this.child,
  });

  /// The M3 relationship the two pages are moving through; a fade-through also
  /// scales the incoming page up from [motionFadeThroughScale].
  final MotionPattern pattern;

  /// The arriving page's progress, running from 0 to 1 as the route is pushed
  /// and back as it is popped.
  final Animation<double> animation;

  /// A page landing on top of this one: 0 while nothing is above it, 1 once the
  /// new page covers it, and the travel out of the way in between.
  final Animation<double> secondaryAnimation;

  /// The page's content, painted with the transition's opacity, offset and
  /// scale.
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([animation, secondaryAnimation]),
      child: child,
      builder: (context, _) {
        final arrive = animation.value;
        final leave = secondaryAnimation.value;
        if (arrive >= 1 && leave <= 0) return child;
        final fadeThrough = pattern == MotionPattern.fadeThrough;
        final travel = fadeThrough
            ? Offset.zero
            : motionTravelFor(MotionPattern.forwardBackward, forward: true);
        final eased = MotionCurve.emphasized.transform(arrive);
        final easingOut = MotionCurve.emphasized.transform(leave);
        final scale = fadeThrough
            ? motionFadeThroughScale + (1 - motionFadeThroughScale) * eased
            : 1.0;

        return Opacity(
          opacity: motionIncomingOpacity(arrive) * motionOutgoingOpacity(leave),
          child: FractionalTranslation(
            // The page under the incoming one keeps travelling the same way:
            // the two move as one surface, which is the point of sharing an
            // axis.
            translation: travel * (1 - eased) - travel * easingOut,
            child: scale == 1.0
                ? child
                : Transform.scale(scale: scale, child: child),
          ),
        );
      },
    );
  }
}
