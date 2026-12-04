// Material 3 motion: the tokens, and the transition patterns built from
// them.
//
// M3 names a transition by the *relationship* between the two states, and a
// pattern is a geometry plus a stagger — not a duration and a curve picked to
// taste. `m3.material.io/styles/motion/transitions` is the reference:
//
//  * [MotionPattern.fadeThrough] — top level. A navigation rail or bar tap
//    moves between destinations that have no relationship: the outgoing view
//    fades out, the incoming one fades in from 92 %, on no axis at all, so the
//    eye reads "a new place" rather than "a move".
//  * [MotionPattern.forwardBackward] — hierarchy. A page one level down (a
//    settings category, a playlist, an album) slides in from the end of the
//    axis while fading, and going back slides it away again: the pattern both
//    Android and iOS use for consecutive levels, and the one M3's guidelines
//    name for it.
//  * [MotionPattern.lateral] — peers. Content at the same level (the panes
//    beside one another in the Now Playing strip) slides in unison along X
//    with no fade, so the move hints that the row itself can be swiped.
//
// What every pattern here shares, and what the guidelines ask for:
//
//  * one clock. The outgoing view is gone by [motionHandover] of the
//    transition and the incoming one begins there, so the two are never both
//    half-visible: M3 wants clean fades, not a cross fade of two translucent
//    screens.
//  * one axis. The geometry runs for the whole transition on the emphasized
//    curve, so both halves travel as one surface in one direction ("unified
//    direction of movement").
//  * a reduced-motion setting swaps the travel and the scale for a short plain
//    fade — the guidelines ask for subtle fades there, not for a cut.
//
// Container transform (an element growing into the page it opens) is the
// fourth pattern and is deliberately not used for the player: fading a
// fullscreen tree forces an offscreen composite of the whole window, which is
// the raster work `app.dart` slides instead. See `PageSwap` for the slot-sized
// version of these patterns and for the route builder.

import 'package:material_ui/material_ui.dart';

import 'package:nixietube/ui/a11y.dart';

/// M3 duration tokens the app uses. The scale runs from a state change
/// (short) to a whole-screen move (long); a transition should take the token
/// for what it is changing, not one picked to taste.
abstract final class MotionDuration {
  /// 100 ms — a control changing state.
  static const short2 = Duration(milliseconds: 100);

  /// 150 ms — the smallest move worth animating.
  static const short3 = Duration(milliseconds: 150);

  /// 200 ms — a reduced-motion fade: a cross fade short enough to hide that
  /// it is one.
  static const short4 = Duration(milliseconds: 200);

  /// 250 ms — a small surface arriving.
  static const medium1 = Duration(milliseconds: 250);

  /// 300 ms — the standard transition length, and what an in-slot swap uses
  /// unless it has a reason not to.
  static const medium2 = Duration(milliseconds: 300);

  /// 400 ms — a large surface, or a move that spans the window.
  static const medium4 = Duration(milliseconds: 400);

  /// 450 ms — what Android's own page transitions take.
  static const long1 = Duration(milliseconds: 450);

  /// 500 ms — a backdrop or colour wash settling behind everything else.
  static const long2 = Duration(milliseconds: 500);
}

/// The curves M3 pairs with the direction of travel.
///
/// Emphasized easing: entering content decelerates into place (fast, then
/// slow), leaving content accelerates away (slow, then fast). Using the same
/// curve both ways is what makes a transition feel like it stalls at the
/// start of the exit. [emphasized] is the whole-transition curve, for the
/// geometry both halves share.
abstract final class MotionCurve {
  /// Emphasized — a move that begins and ends on screen.
  static const emphasized = Cubic(0.2, 0.0, 0.0, 1.0);

  /// Emphasized decelerate — for anything arriving.
  static const enter = Cubic(0.05, 0.7, 0.1, 1.0);

  /// Emphasized accelerate — for anything leaving.
  static const exit = Cubic(0.3, 0.0, 0.8, 0.15);
}

/// Where the handover sits: the outgoing view is gone by this share of the
/// transition, and the incoming one starts there. 35 % is the split M3's own
/// fade-through uses, and it is what keeps the two halves from ever being
/// half-visible at the same time.
const double motionHandover = 0.35;

/// How far a forward-or-backward swap travels, as a fraction of the slot: the
/// 25 % of the surface Android's own page transition slides. The guidelines
/// warn against sliding a whole screen's width for a transition this common.
const double motionSlideFraction = 0.25;

/// The scale an incoming fade-through view starts from.
const double motionFadeThroughScale = 0.92;

/// Which M3 transition pattern a swap should use.
enum MotionPattern {
  /// No relationship: a top-level destination change.
  fadeThrough,

  /// Vertical hierarchy: a screen one level down, and the way back out.
  forwardBackward,

  /// Peers beside one another: panes of one level, moving in unison.
  lateral,
}

/// Implemented by a route's settings when the route knows which pattern fits.
///
/// `PageTransitionsTheme` picks one builder per platform for every page, so
/// without this a top-level tab switch and a drill into an album would have
/// to share a transition — they do not have the same relationship, and M3
/// gives them different patterns.
abstract interface class MotionRouteSettings {
  /// The pattern the route is pushed and popped with; a route that cannot say
  /// gets forward-and-backward, because a page is normally pushed onto another.
  MotionPattern get motionPattern;
}

/// The travel a pattern takes for [forward] moves, as a fraction of the slot.
///
/// A forward move brings the incoming view in from the end of the axis and
/// sends the outgoing one the same way, which is what makes a back move read
/// as the reverse of the forward one.
Offset motionTravelFor(MotionPattern pattern, {required bool forward}) {
  final sign = forward ? 1.0 : -1.0;

  return switch (pattern) {
    MotionPattern.fadeThrough => Offset.zero,
    MotionPattern.forwardBackward => Offset(motionSlideFraction * sign, 0),
    MotionPattern.lateral => Offset(sign, 0),
  };
}

/// The opacity of the outgoing half at [t] (0…1 of the whole transition).
double motionOutgoingOpacity(double t) =>
    1 - MotionCurve.exit.transform((t / motionHandover).clamp(0.0, 1.0));

/// The opacity of the incoming half at [t].
double motionIncomingOpacity(double t) => MotionCurve.enter.transform(
  ((t - motionHandover) / (1 - motionHandover)).clamp(0.0, 1.0),
);

/// A slot that swaps one view for another with an M3 pattern.
///
/// Give [child] a key that changes with the view. The outgoing view stays
/// mounted for the length of the transition (it is part of the motion, not a
/// hole behind the new one) but takes no taps and reads nothing out. A
/// second swap arriving mid-flight drops the intermediate view: two moves at
/// once would read as a stutter, which is why Material's own transitions do
/// the same.
class MotionSwap extends StatefulWidget {
  /// Creates a slot that swaps one view for another, moving them with [pattern]
  /// over [duration].
  const MotionSwap({
    super.key,
    required this.child,
    this.pattern = MotionPattern.forwardBackward,
    this.forward = true,
    this.fill = true,
    this.duration = MotionDuration.medium2,
  });

  /// The view to show now.
  final Widget child;

  /// Which relationship the two views have.
  final MotionPattern pattern;

  /// True when navigating forward (into a page, onto a tab), false when
  /// coming back. Decides which way the incoming view travels.
  final bool forward;

  /// Whether both views fill the slot. False lets the slot size to its
  /// children as a plain stack would.
  final bool fill;

  /// How long one move takes; a reduced-motion setting shortens it to a
  /// plain fade instead of cutting.
  final Duration duration;

  @override
  State<MotionSwap> createState() => _MotionSwapState();
}

class _MotionSwapState extends State<MotionSwap>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    value: 1,
  );

  /// Keeps the incoming view's element subtree alive when the transition
  /// settles and drops the `Stack` / `Opacity` / transform wrappers, so
  /// transient state (scroll position, hover) is not lost.
  final GlobalKey _activeKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onTick);
    _controller.addStatusListener(_onStatus);
  }

  /// The view on its way out, and the direction of the move it belongs to.
  Widget? _leaving;
  bool _forward = true;

  /// Whether this move is a reduced-motion one: no travel, no scale, just the
  /// fade the guidelines ask for in place of a slide.
  bool _reduced = false;

  void _onTick() => setState(() {});

  void _onStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && _leaving != null) {
      setState(() => _leaving = null);
    }
  }

  /// The pattern this move runs: a reduced one is a fade with no axis, so the
  /// travel and the scale are both dropped.
  MotionPattern get _pattern =>
      _reduced ? MotionPattern.fadeThrough : widget.pattern;

  /// Full travel of this move, as a fraction of the slot.
  Offset get _travel =>
      _reduced ? Offset.zero : motionTravelFor(_pattern, forward: _forward);

  /// A lateral move is a slide, not a fade: the panes stay solid and cross the
  /// slot together, which is what makes the row read as swipeable.
  bool get _fades => _pattern != MotionPattern.lateral;

  Widget _leavingView(Widget child, double t) {
    // Both views travel along the same axis and in the same direction over the
    // whole transition, so they read as one surface moving through the slot.
    final away = -_travel * MotionCurve.emphasized.transform(t);

    return Opacity(
      opacity: _fades ? motionOutgoingOpacity(t) : 1.0,
      child: FractionalTranslation(translation: away, child: child),
    );
  }

  Widget _incomingView(Widget child, double t) {
    final p = MotionCurve.emphasized.transform(t);
    final Widget view;
    if (_pattern == MotionPattern.fadeThrough && !_reduced) {
      // No axis on a top-level change: the view grows a hair instead of
      // travelling, so the fade has a shape without implying a swipe.
      view = Transform.scale(
        scale: motionFadeThroughScale + (1 - motionFadeThroughScale) * p,
        child: child,
      );
    } else {
      view = FractionalTranslation(
        translation: _travel * (1 - p),
        child: child,
      );
    }

    return Opacity(
      opacity: _fades ? motionIncomingOpacity(t) : 1.0,
      child: view,
    );
  }

  @override
  void didUpdateWidget(MotionSwap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.child.key == oldWidget.child.key) return;
    _leaving = oldWidget.child;
    _forward = widget.forward;
    // Reduced motion keeps a fade: the guideline asks for subtle fades rather
    // than the intense sliding and scaling its full-motion sibling does.
    _reduced = readReducedMotion(context);
    _controller
      ..duration = _reduced ? MotionDuration.short4 : widget.duration
      ..forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    final t = _controller.value;
    final leaving = _leaving;
    final active = KeyedSubtree(key: _activeKey, child: widget.child);
    // Settled: the wrappers would be an opacity layer and two transforms
    // around the whole view for nothing.
    if (leaving == null && t >= 1) return active;

    // The views travel by a fraction of the slot, and a translation does not
    // take part in layout, so the moving view would paint over whatever sits
    // beside the slot — the cover column and the transport row, when a Now
    // Playing pane changes. The clip only exists while a move runs: a settled
    // swap returns the view bare, above this.
    return ClipRect(
      child: Stack(
        fit: widget.fill ? StackFit.expand : StackFit.loose,
        alignment: Alignment.topCenter,
        children: [
          if (leaving != null && t < 1)
            IgnorePointer(
              child: ExcludeSemantics(child: _leavingView(leaving, t)),
            ),
          _incomingView(active, t),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }
}
