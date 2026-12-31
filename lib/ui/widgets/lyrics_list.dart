// Synced-lyrics list with active-line follow, shared by the Now Playing
// lyrics tab and the full-screen lyrics view: tap-to-seek rows,
// auto-scroll tracking the song position, optional large type.

import 'dart:async' show unawaited;
import 'dart:math' show max, min, pi, sin;

import 'package:flutter/foundation.dart' show ValueListenable, setEquals;
import 'package:flutter/rendering.dart'
    show RenderAbstractViewport, ScrollDirection;
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:m3e_core/m3e_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:motor/motor.dart';
import 'package:nixietube/core/innertube/lyrics.dart' show lyricsCarryTiming;
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/sys/haptics.dart';
import 'package:nixietube/ui/a11y.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/state/app_state_provider.dart';
import 'package:nixietube/ui/theme.dart';
import 'package:nixietube/ui/widgets/palette_backdrop.dart';

/// One row of the lyrics list: a sung line, or the instrumental space
/// between two of them.
///
/// The breaks are rows of their own rather than decoration on a line, so
/// the list scrolls and centres them like anything else — during a long
/// passage what the eye is on is the passage.
sealed class _LyricRow {
  const _LyricRow(this.startMs);

  /// When this row starts, in song time.
  final int startMs;
}

class _LineRow extends _LyricRow {
  const _LineRow(this.lineIndex, super.startMs);

  /// Index into the list's `lyrics`.
  final int lineIndex;
}

class _InterludeRow extends _LyricRow {
  const _InterludeRow(super.startMs, this.endMs);

  /// When the next line comes in.
  final int endMs;
}

/// Synced lyric lines with a swelling active line that auto-scrolls
/// into view as `positionMs` advances.
/// How long the lyrics take to arrive when they come into view.
///
/// Short enough to feel like the page settling rather than a transition the
/// user has to wait out: the words are already there to be read while it
/// plays.
const Duration _entranceDuration = Duration(milliseconds: 340);

/// How many overlapping lines may be drawn as sung at once. A duet needs
/// two, a hook over a lead at most three; beyond that a provider's ends are
/// running long rather than another voice singing.
const int _maxVoices = 3;

/// How far past an edge the list has to be scrolled before that edge is
/// fully faded, and the width of the fade band itself.
const double lyricsFadeDistance = 40.0;

/// The most of a pane one fade band may take (half of it), so a very short
/// pane still keeps an opaque middle.
const double _maxEdgeBand = 0.5;

/// The lyrics list's edge mask for a list of [height] at [offset] within
/// [maxScrollExtent].
///
/// An edge only fades once there is something scrolled past it: at the start
/// of a song the first line sits at the top with nothing above it, and
/// dimming it read as a rendering bug. Same at the end of the list.
///
/// The band is a fixed [lyricsFadeDistance] pixels rather than a share of
/// the pane, so a short window and a tall one soften their edges by the
/// same amount.
LinearGradient lyricsEdgeMask({
  required double offset,
  required double maxScrollExtent,
  required double height,
}) {
  double progress(double moved) => (moved / lyricsFadeDistance).clamp(0.0, 1.0);
  final top = progress(offset);
  final bottom = progress(maxScrollExtent - offset);
  final gone = Colors.black.withValues(alpha: 0);
  final band = height <= 0
      ? 0.0
      : (lyricsFadeDistance / height).clamp(0.0, _maxEdgeBand);

  return LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [
      Color.lerp(Colors.black, gone, top) ?? Colors.black,
      Colors.black,
      Colors.black,
      Color.lerp(Colors.black, gone, bottom) ?? Colors.black,
    ],
    stops: [0, band, 1 - band, 1],
  );
}

/// The synced lines of the playing track, one row each, with the line being
/// sung swelling and scrolling itself into view.
class LyricsList extends ConsumerStatefulWidget {
  /// Takes the lines and the clock they follow, the scroll controller that
  /// keeps them in view, and the tab the list lives on when it is one of
  /// several.
  const LyricsList({
    super.key,
    required this.ctrl,
    required this.lyrics,
    required this.positionMs,
    required this.state,
    this.large = false,
    this.textAlign = TextAlign.center,
    this.visibleTabIndex,
    this.tabController,
    this.animateInitialArrival = true,
    this.fadeEdges = false,
  });

  /// Drives the scroll position, so opening the list can put it back at the
  /// line being sung and manual scrolling still works.
  final ScrollController ctrl;

  /// The lines to show, in the order they are sung; empty when the track has
  /// no lyrics.
  final List<LyricLine> lyrics;

  /// Playback position in milliseconds, which decides the line being sung and
  /// how much of it has gone by.
  final int positionMs;

  /// The app state the rows read for the colour the accent paints them in.
  final AppState state;

  /// Full-screen presentation: bigger type and airier rows.
  final bool large;

  /// How each line is aligned inside its measure: centred in the tab and the
  /// full-screen view, start-aligned in the desktop stage, where it lines up
  /// with the cover and the metadata beside it.
  final TextAlign textAlign;

  /// Tab index this list lives on, when inside a tab strip. The
  /// auto-scroll only runs while that tab is visible: off-tab updates
  /// never move the strip. Null (the fullscreen view) always follows.
  final int? visibleTabIndex;

  /// The tab strip's controller, when this list lives inside the tab
  /// strip. Used to gate auto-scroll to the active tab. Null in the
  /// fullscreen view (always follows playback).
  final TabController? tabController;

  /// Whether the first mount plays the vertical fade-in arrival. Tabbed panes
  /// that already slide in (Up next / Lyrics / Info) pass false so switching
  /// tabs never replays a bottom fade-in; a lyrics load or song swap still
  /// animates in `didUpdateWidget`.
  final bool animateInitialArrival;

  /// Whether the top and bottom edges of the scrolling list soften under a
  /// vertical gradient mask (desktop pane). Applied to the list alone so the
  /// floating "Follow" button above it stays crisp.
  final bool fadeEdges;

  @override
  ConsumerState<LyricsList> createState() => _LyricsListState();
}

class _LyricsListState extends ConsumerState<LyricsList>
    with TickerProviderStateMixin {
  /// A break shorter than this is a breath, not a passage: the words stop
  /// for two or three seconds constantly, and a squiggle for each of those
  /// would turn the page into a progress bar. Information decides it: with
  /// line timings only, the gap is what the words leave uncovered.
  static const _interludeMinMs = 6000;

  /// Where the followed line sits in the viewport: a little above centre,
  /// so the lines still to come are the ones the eye lands on.
  static const _followAlignment = 0.35;

  /// Vertical padding of a row, before the estimate doubles it: the large
  /// type of the full-screen view breathes more than the tab's.
  static const _largeRowPadding = 12;
  static const _rowPadding = 8;

  /// Space the large type keeps above the first row, and the tab's.
  static const _largeListTopPadding = 32;
  static const _listTopPadding = 24;

  /// The column's measure caps: how wide a lyric column may run, in the
  /// tab and in the full-screen view.
  static const _columnMeasure = 640.0;
  static const _largeColumnMeasure = 800.0;

  /// The list's and a row's horizontal padding at each layout, for the
  /// estimate above: the list pads 4dp a side on a wide window, 0 on a
  /// phone; a row pads 12 a side wide, 8 on a phone.
  static const _listWideGutter = 8.0;
  static const _rowWideGutter = 24.0;
  static const _rowCompactGutter = 16.0;

  /// The singer label's own height allowance in an estimate: its top and
  /// bottom padding.
  static const _singerLabelVerticalPadding = 11.0;

  /// A label's size and line height when the theme gives none, for the
  /// estimate above.
  static const _fallbackLabelFontSize = 11.0;
  static const _fallbackLabelLineHeight = 1.4;

  /// How far the active line swells: a phone keeps it smaller so the line
  /// still fits at peak scale.
  static const _compactSwellScale = 0.1;
  static const _swellScale = 0.2;

  /// Distance in tab units below which a tab in a `TabBarView` has entered
  /// the viewport (including mid-swipe), so lyrics snap to the active line
  /// as soon as they start sliding into view.
  static const _tabOffscreenThreshold = 0.99;

  /// Maximum post-frame refinement passes after jumping to an off-screen row
  /// estimate so the final position lands cleanly on the row's real box.
  static const _maxFollowRefinements = 2;

  /// Pixel slack within which the list is already considered centred on the
  /// active row, avoiding redundant follow jumps.
  static const _followSettleSlack = 0.5;

  /// Styling constants for the floating "Follow" pill shown while detached.
  static const _followButtonBottomInset = 16.0;
  static const _followButtonIconSize = 18.0;
  static const _followButtonHorizontalPadding = 16.0;
  static const _followButtonVerticalPadding = 10.0;
  static const _followButtonElevation = 4.0;
  static const _followButtonShadowAlpha = 0.45;
  static const _followButtonBorderAlpha = 0.35;
  static const _followButtonHiddenScale = 0.92;
  static const _followButtonTransition = Duration(milliseconds: 200);
  static const _followScrollDuration = Duration(milliseconds: 300);

  /// A hue per voice, the voice that sings the most lines taking the lead
  /// accent, or empty when there is only one to colour. The scheme's three
  /// accents cover the ordinary duet and trio; a fourth voice wraps around
  /// rather than inventing a colour, which would leave the palette.
  static Map<String, Color> _voiceColors(
    List<LyricLine> lyrics,
    ColorScheme scheme,
  ) {
    final keys = _voiceKeys(lyrics);
    if (keys.length < 2) return const {};
    final palette = [scheme.primary, scheme.secondary, scheme.tertiary];

    return {
      for (var i = 0; i < keys.length; i++)
        keys[i]: palette[i % palette.length],
    };
  }

  /// Whoever sings line [index], when this line starts their part and the
  /// lyrics are a duet or larger. A single named voice is just the artist,
  /// and naming them above every line would be noise.
  static String? _singerLabelAt(
    List<LyricLine> lyrics,
    int index,
    Map<String, Color> voices,
  ) {
    if (voices.length < 2) return null;
    final name = lyrics[index].singerName;
    if (name == null) return null;
    if (index > 0 && lyrics[index - 1].singerName == name) return null;

    return name;
  }

  /// When [line] stops being sung, or -1 when nothing says.
  ///
  /// Only a stated end counts: the provider's own stamp, or the last word's
  /// when the line is word-timed. A line-synced file that only carries
  /// start times knows nothing about where its words stop, and guessing it
  /// would put a passage where a slow line is still being sung.
  static int _sungEndOf(LyricLine line) {
    var end = line.endMs > line.timeMs ? line.endMs : -1;
    if (line.words.isNotEmpty) {
      final last = line.words.last;
      end = max(end, last.endOr(last.startMs));
    }

    return end > line.timeMs ? end : -1;
  }

  /// Whoever sings [line], as far as colouring is concerned: the name when
  /// one is known, else the provider's own id.
  ///
  /// Ids matter because Apple's records name their agents far less often
  /// than they ship them — Godzilla comes back with two voices and no names
  /// at all — and colouring by name alone left every such duet in one hue.
  static String? _voiceKey(LyricLine line) => line.singerName ?? line.singer;

  /// The voice keys, the voice that sings the most lines first, one per
  /// voice.
  ///
  /// The order is a weight, not a first appearance: an opener who sings a
  /// line or two and leaves must not take the lead's side and colour for
  /// the rest of the song — that is what left three lines on the left and
  /// everything else on the right. Voices that sing the same number of
  /// lines keep the order they first sing in, so a back-and-forth duet is
  /// laid out the way it sounds.
  static List<String> _voiceKeys(List<LyricLine> lyrics) {
    final counts = <String, int>{};
    final firstSung = <String, int>{};
    for (final line in lyrics) {
      final key = _voiceKey(line);
      if (key == null) continue;
      firstSung.putIfAbsent(key, () => firstSung.length);
      counts.update(key, (n) => n + 1, ifAbsent: () => 1);
    }
    // A Map iterates in insertion order, and List.sort is not stable: the
    // first-sung rank is spelled out as the tie-break rather than left to
    // whichever order the sort happens to leave.

    return counts.keys.toList()..sort((a, b) {
      final byCount = (counts[b] ?? 0).compareTo(counts[a] ?? 0);

      return byCount != 0
          ? byCount
          : (firstSung[a] ?? 0).compareTo(firstSung[b] ?? 0);
    });
  }

  /// The list's arrival, played whenever the lyrics come into view: a short
  /// fade, a few dp of rise and a hair of growth.
  ///
  /// It moves what is painted, never what is laid out, so the first
  /// centring still lands on the line being sung and the entrance cannot
  /// fight the follow that comes with it.
  late final AnimationController _entrance = AnimationController(
    vsync: this,
    duration: _entranceDuration,
    value: 1,
  );

  /// The song's position between the player's reports.
  ///
  /// The player reports twice a second. Reading the line boundary from those
  /// reports meant a line starting just after one stayed dark for up to half
  /// a second — long enough that the first two or three syllables went by
  /// before the highlight arrived. This clock fills the gap, and both the
  /// active line and its words are read from it.
  final ValueNotifier<int> _clock = ValueNotifier<int>(0);

  /// Row heights measured for the off-screen follow, by row index, with the
  /// measure they were taken at. A line change reuses them: re-shaping
  /// every line above the target on each follow made a long song jank.
  final Map<int, double> _estimatedRowHeights = {};
  double _estimatedMeasure = -1;

  /// Actual viewport width of the lyrics list, used to estimate wrapped line
  /// heights when jumping to an off-screen active row.
  double _viewportWidth = 0;

  @override
  void initState() {
    super.initState();
    _anchorMs = widget.positionMs;
    _clock.value = _anchorMs;
    _layOutRows();
    _syncActive(_anchorMs);
    _ticker = createTicker(_tick);
    _syncClock();
  }

  Ticker? _ticker;

  /// Ticker time at the last anchor, and at the last frame.
  Duration _anchorAt = Duration.zero;

  Duration _last = Duration.zero;

  /// Reported position at the anchor.
  int _anchorMs = 0;

  /// The rows being sung now; the newest of them is [_index], the one the
  /// follow centres. Empty between lines and during a passage.
  Set<int> _active = const {};

  /// The line the clock says is being sung; -1 before the first one.
  int _index = -1;

  /// The rows drawn, in order: every line, with an interlude between two
  /// lines whose timing leaves a long enough break.
  List<_LyricRow> _rows = const [];

  /// Last line index we auto-scrolled to. Progress ticks rebuild twice a
  /// second; without this guard every tick restarts a 300ms scroll
  /// animation, which janks and fights manual scrolling.
  int _autoIndex = -1;

  /// Whether the active line has been centred since this list was last
  /// visible. Opening the lyrics must land on the line being sung, whatever
  /// the list did the last time it was on screen.
  bool _centred = false;

  /// Whether auto-scroll is currently locked to the active line. Manual user
  /// scrolling clears this so the reader can browse freely without being
  /// yanked back; tapping "Follow", tapping a lyric line, changing songs, or
  /// returning to the tab sets it back to true.
  bool _following = true;

  /// Generation counter for scheduled follow-scroll callbacks so any
  /// in-flight estimate refinement stops immediately if the user scrolls
  /// away, switches tabs, or changes tracks.
  int _followGen = 0;

  /// Whether the lyrics tab was last seen on screen (even partially during a
  /// swipe) and the last selected tab index, used to reset [_following] and
  /// [_centred] only when the user actually leaves or enters the tab.
  bool _wasPeeking = false;
  int? _lastTabIndex;

  /// The lyrics [_rows] was laid out from, so the layout follows a swap
  /// without being rebuilt on every tick.
  List<LyricLine>? _rowsOf;

  /// The strip this list lives on, watched so a return to the tab is noticed
  /// even when nothing else rebuilds the list while it is off screen.
  TabController? _tabs;
  Animation<double>? _tabAnimation;

  /// One stable key per row. Rows keep their Element (and their
  /// AnimatedDefaultTextStyle state) as the active line moves, so the
  /// highlight swells instead of snapping — keying only the active row
  /// would remount two rows on every line change and the animation
  /// would never play. Doubles as the auto-scroll measuring point.
  List<GlobalKey> _rowKeys = const [];

  /// Whether the first arrival has been played.
  ///
  /// The reduced-motion setting is read through an inherited widget, which
  /// `initState` may not touch, so the first arrival is set up here — before
  /// the first build, which is why the list is never painted settled first.
  bool _arrived = false;

  /// Plays the arrival, or — with motion turned off — simply has the list
  /// there, the way a cut, not a fade, is what that setting asks for.
  void _playEntrance() {
    if (!mounted) return;
    final duration = readMotionDuration(context, _entranceDuration);
    if (duration == Duration.zero) {
      _entrance.value = 1;

      return;
    }
    _entrance.duration = duration;
    _entrance.forward(from: 0);
  }

  /// The arrival itself. Anchored at the top: growing from the centre would
  /// slide the line being centred away from where the follow just put it.
  Widget _arrival(Widget child) {
    return AnimatedBuilder(
      animation: _entrance,
      builder: (context, inner) {
        final t = Curves.easeOutCubic.transform(_entrance.value);

        return Opacity(
          key: const ValueKey('lyrics-arrival'),
          opacity: t,
          // A fade must not take the words off the accessibility tree: at
          // zero the default drops the whole subtree, so a screen reader
          // would find an empty page for the first third of a second.
          alwaysIncludeSemantics: true,
          child: Transform.translate(
            offset: Offset(0, (1 - t) * 12),
            child: Transform.scale(
              scale: 0.985 + 0.015 * t,
              alignment: Alignment.topCenter,
              child: inner,
            ),
          ),
        );
      },
      child: child,
    );
  }

  /// Lays the rows out: every line, plus a passage wherever the timings
  /// leave a stretch long enough with nothing sung in it.
  ///
  /// Two places qualify. Before the first line, because the first stamp is
  /// itself the proof that nothing is sung yet. And between two lines, when
  /// the first one says where it stops and the next one starts long enough
  /// after — a line that says nothing about its end is never split, or a
  /// slow ballad would sprout a passage under every word.
  void _layOutRows() {
    if (identical(_rowsOf, widget.lyrics)) return;
    _rowsOf = widget.lyrics;
    _estimatedRowHeights.clear();
    final lyrics = widget.lyrics;
    final rows = <_LyricRow>[];
    for (var i = 0; i < lyrics.length; i++) {
      final line = lyrics[i];
      if (i == 0 && line.timeMs >= _interludeMinMs) {
        rows.add(_InterludeRow(0, line.timeMs));
      }
      rows.add(_LineRow(i, line.timeMs));
      if (i + 1 >= lyrics.length) continue;
      final next = lyrics[i + 1];
      final end = _sungEndOf(line);
      if (line.timeMs < 0 || next.timeMs <= line.timeMs || end < 0) continue;
      final sungEnd = min(end, next.timeMs);
      if (next.timeMs - sungEnd >= _interludeMinMs) {
        rows.add(_InterludeRow(sungEnd, next.timeMs));
      }
    }
    _rows = rows;
  }

  /// Whether the lyrics tab has entered the viewport (either selected or
  /// sliding into view during a swipe).
  bool _isVisible() {
    final tabIndex = widget.visibleTabIndex;
    if (tabIndex == null) return true;
    final tabs = _tabs;
    if (tabs == null) return true;
    final anim = _tabAnimation;
    if (anim != null) {
      return (anim.value - tabIndex).abs() < _tabOffscreenThreshold;
    }

    return tabs.index == tabIndex && !tabs.indexIsChanging;
  }

  /// Reacts to explicit tab index switches (taps / programmatic jumps):
  /// leaving or re-entering the lyrics tab resets free-scroll so the user
  /// always lands on the active line.
  void _onTabChanged() {
    if (!mounted) return;
    final tabIndex = widget.visibleTabIndex;
    final tabs = _tabs;
    if (tabIndex == null || tabs == null) return;
    final current = tabs.index;
    final prev = _lastTabIndex;
    _lastTabIndex = current;
    if (current == prev) return;
    _followGen++;
    if (current == tabIndex) {
      setState(() {
        _centred = false;
        _following = true;
      });
    } else {
      _centred = false;
      if (!_following) {
        setState(() => _following = true);
      }
    }
  }

  /// Reacts to continuous `TabBarView` swipes so the lyrics snap to the
  /// active line the instant the pane starts sliding into view, without
  /// resetting if the user merely nudges the page slightly while reading.
  void _onTabAnimationTick() {
    if (!mounted) return;
    final peeking = _isVisible();
    if (peeking == _wasPeeking) return;
    _wasPeeking = peeking;
    _followGen++;
    if (peeking) {
      setState(() {
        _centred = false;
        _following = true;
      });
    } else {
      _centred = false;
      if (!_following) {
        setState(() => _following = true);
      }
    }
  }

  /// Detaches auto-follow when the user scrolls the list manually (touch
  /// drag, mouse wheel, or trackpad) so they can browse freely without being
  /// pulled back to the active line.
  bool _onScrollNotification(ScrollNotification notification) {
    if (notification.depth != 0) return false;
    if (notification.metrics.axis != Axis.vertical) return false;
    if (notification.metrics.maxScrollExtent <= 0) return false;
    if (!lyricsCarryTiming(widget.lyrics)) return false;

    final userInitiated =
        (notification is UserScrollNotification &&
            notification.direction != ScrollDirection.idle) ||
        (notification is ScrollUpdateNotification &&
            notification.dragDetails != null);
    if (!userInitiated) return false;

    _followGen++;
    if (_following) {
      setState(() => _following = false);
    }

    return false;
  }

  /// Re-attaches auto-follow and smoothly returns to the active line (or the
  /// top of the lyrics if playback is still before the first timestamp).
  void _resumeFollowing() {
    if (!mounted) return;
    setState(() {
      _following = true;
      _centred = true;
      _autoIndex = _index;
    });
    if (_index >= 0) {
      _followLine(_index, jump: false);
    } else {
      _followTop(jump: false);
    }
  }

  /// Scrolls back to the start of the list (used when a new track starts
  /// before its first timestamp, or when resuming follow during an intro).
  void _followTop({required bool jump}) {
    final gen = ++_followGen;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || gen != _followGen || !_following) return;
      final ctrl = widget.ctrl;
      if (!ctrl.hasClients) return;
      if (ctrl.offset <= _followSettleSlack) return;
      if (jump) {
        ctrl.jumpTo(0);
      } else {
        scrollToOffset(context, ctrl, 0);
      }
    });
  }

  /// Exact scroll offset that puts row [index] at [_followAlignment] inside
  /// this list's own viewport, or null if the row is not currently mounted.
  ///
  /// Uses [RenderAbstractViewport.getOffsetToReveal] directly on the vertical
  /// [ScrollController] instead of [Scrollable.ensureVisible] so scrolling
  /// never pulls an ancestor `TabBarView` / `PageView`.
  double? _exactOffsetForRow(int index) {
    if (index < 0 || index >= _rowKeys.length) return null;
    final renderObject = _rowKeys[index].currentContext?.findRenderObject();
    if (renderObject == null || !renderObject.attached) return null;
    final viewport = RenderAbstractViewport.maybeOf(renderObject);
    if (viewport == null) return null;
    final position = widget.ctrl.position;
    final revealed = viewport.getOffsetToReveal(renderObject, _followAlignment);
    if (!revealed.offset.isFinite) return null;

    return revealed.offset.clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
  }

  /// Puts line [index] on screen — centred at once when [jump], easing there
  /// when the song simply moved on to it or the user tapped "Follow".
  void _followLine(int index, {required bool jump}) {
    final gen = ++_followGen;
    _scheduleFollow(
      index,
      jump: jump,
      gen: gen,
      remainingRefinements: _maxFollowRefinements,
    );
  }

  void _scheduleFollow(
    int index, {
    required bool jump,
    required int gen,
    required int remainingRefinements,
  }) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || gen != _followGen || !_following) return;
      final ctrl = widget.ctrl;
      if (!ctrl.hasClients) return;
      // The lyrics may have swapped since this frame was scheduled; the
      // fresh key list may no longer cover the stale index.
      if (index < 0 || index >= _rowKeys.length) return;
      final exact = _exactOffsetForRow(index);
      if (exact != null) {
        if ((ctrl.offset - exact).abs() <= _followSettleSlack) return;
        if (jump) {
          ctrl.jumpTo(exact);
        } else {
          scrollToOffset(context, ctrl, exact);
        }

        return;
      }
      // The row is off-screen and not built yet: move to the estimated
      // offset, then refine against the row's real render box once it mounts.
      final position = ctrl.position;
      final target =
          (_estimatedOffsetTo(index) -
                  position.viewportDimension * _followAlignment)
              .clamp(position.minScrollExtent, position.maxScrollExtent);
      if (jump) {
        ctrl.jumpTo(target);
        if (remainingRefinements > 0) {
          _scheduleFollow(
            index,
            jump: true,
            gen: gen,
            remainingRefinements: remainingRefinements - 1,
          );
        }

        return;
      }
      final duration = readMotionDuration(context, _followScrollDuration);
      if (duration == Duration.zero) {
        ctrl.jumpTo(target);
        if (remainingRefinements > 0) {
          _scheduleFollow(
            index,
            jump: true,
            gen: gen,
            remainingRefinements: remainingRefinements - 1,
          );
        }

        return;
      }
      unawaited(
        ctrl
            .animateTo(target, duration: duration, curve: Curves.easeOut)
            .whenComplete(() {
              if (!mounted || gen != _followGen || !_following) return;
              if (remainingRefinements > 0) {
                _scheduleFollow(
                  index,
                  jump: false,
                  gen: gen,
                  remainingRefinements: remainingRefinements - 1,
                );
              }
            }),
      );
    });
  }

  /// Where row [index] starts, estimated from the rows above it: each
  /// lyric line is measured at the column's width, so a line that wraps
  /// counts every line it needs — the one-line-per-row shortcut this
  /// replaced landed a jump short by a line for every wrapped line above
  /// the target, which on a long song is the whole way down the list.
  ///
  /// Only the off-screen follow needs it; once the row is built the follow
  /// fine-tunes against its real box.
  double _estimatedOffsetTo(int index) {
    final type = Theme.of(context).textTheme;
    final sung =
        (widget.large ? type.headlineMedium : type.titleLarge) ??
        DefaultTextStyle.of(context).style;
    // The same pinned metrics the rows are laid out in (see the row
    // builder): weight fixed, so the advances the painter measures with
    // are the ones the paragraph breaks with.
    final layout = sung.copyWith(
      fontWeight: FontWeight.w400,
      fontVariations: [
        for (final axis in sung.fontVariations ?? const <FontVariation>[])
          if (axis.axis != 'wght') axis,
        const FontVariation('wght', 400),
      ],
    );
    final lineHeight =
        (layout.fontSize ?? _fallbackFontSize) *
        (layout.height ?? _fallbackLineHeight);
    final compact = isCompactLayout(context);
    final swellScale = compact ? _compactSwellScale : _swellScale;
    // The column the rows are laid out in, from the list's actual horizontal
    // width: the list's own horizontal padding and the row's, then the same
    // cap and swell divisor as the builder.
    final gutter = compact
        ? _rowCompactGutter
        : _listWideGutter + _rowWideGutter;
    final width = _viewportWidth > 0
        ? _viewportWidth
        : MediaQuery.sizeOf(context).width;
    final available = max(0.0, width - gutter);
    final measure = min(
      widget.large ? _largeColumnMeasure : _columnMeasure,
      available / (1 + swellScale),
    );
    if (measure != _estimatedMeasure) {
      _estimatedMeasure = measure;
      _estimatedRowHeights.clear();
    }
    final rowPadding = widget.large ? _largeRowPadding : _rowPadding;
    final labelStyle = type.labelSmall;
    final labelHeight =
        (labelStyle?.fontSize ?? _fallbackLabelFontSize) *
            (labelStyle?.height ?? _fallbackLabelLineHeight) +
        _singerLabelVerticalPadding;
    final voices = _voiceColors(widget.lyrics, Theme.of(context).colorScheme);
    final direction = Directionality.of(context);
    var offset = (widget.large ? _largeListTopPadding : _listTopPadding)
        .toDouble();
    for (var r = 0; r < index; r++) {
      final cached = _estimatedRowHeights[r];
      if (cached != null) {
        offset += cached;

        continue;
      }
      final row = _rows[r];
      double height;
      if (row is _InterludeRow) {
        height =
            2 * rowPadding +
            (widget.large
                ? _InterludeLine._largeHeight
                : _InterludeLine._height);
      } else {
        final lineIndex = (row as _LineRow).lineIndex;
        final line = widget.lyrics[lineIndex];
        var lines = 1;
        if (measure > 0 && line.text.isNotEmpty) {
          final painter = TextPainter(
            text: TextSpan(text: line.text, style: layout),
            textDirection: direction,
          );
          painter.layout(maxWidth: measure);
          lines = max(1, painter.computeLineMetrics().length);
          painter.dispose();
        }
        height = lines * lineHeight + 2 * rowPadding;
        if (_singerLabelAt(widget.lyrics, lineIndex, voices) != null) {
          height += labelHeight;
        }
      }
      _estimatedRowHeights[r] = height;
      offset += height;
    }

    return offset;
  }

  /// Re-anchors the clock at [ms]. Only called from `didUpdateWidget`,
  /// whose build follows at once, so the highlight index is set directly.
  void _reanchor(int ms) {
    _anchorMs = ms;
    _anchorAt = _last;
    _clock.value = ms;
    _syncActive(ms);
  }

  void _syncClock() {
    final ticker = _ticker;
    if (ticker == null) return;
    if (widget.state.player.state.playing) {
      if (!ticker.isActive) {
        // A restarted ticker counts from zero again.
        _last = Duration.zero;
        _anchorAt = Duration.zero;
        _anchorMs = widget.positionMs;
        _clock.value = _anchorMs;
        ticker.start();
      }
    } else if (ticker.isActive) {
      ticker.stop();
      _clock.value = widget.positionMs;
    }
  }

  void _tick(Duration elapsed) {
    _last = elapsed;
    final at = _anchorMs + (elapsed - _anchorAt).inMilliseconds;
    _clock.value = at;
    // Only a line change rebuilds the rows: the words of the active ones
    // follow [_clock] on their own.
    final next = _activeAt(at);
    if (setEquals(next, _active)) return;
    setState(() {
      _active = next;
      _index = next.isEmpty ? -1 : next.reduce((a, b) => a > b ? a : b);
    });
  }

  void _ensureKeys(int count) {
    if (_rowKeys.length != count) {
      _rowKeys = List.generate(count, (_) => GlobalKey());
    }
  }

  /// Recomputes [_active] and [_index] for [ms]. Called where the build
  /// follows at once (init, re-anchor, a lyric swap), so it assigns directly.
  void _syncActive(int ms) {
    final next = _activeAt(ms);
    _active = next;
    _index = next.isEmpty ? -1 : next.reduce((a, b) => a > b ? a : b);
  }

  /// The rows being sung at [ms].
  ///
  /// A duet can have two voices on top of each other, and a provider that
  /// stamps line ends says exactly which lines overlap: every line whose
  /// span still covers [ms] is active, not only the one that started last.
  /// A provider that stamps starts alone leaves no span open, which is a
  /// single voice by nature; there the last line begun stays lit. The set
  /// stops at [_maxVoices] newest lines, so a file whose ends run long
  /// cannot light half the page at once.
  Set<int> _activeAt(int ms) {
    final lyrics = widget.lyrics;
    if (!lyricsCarryTiming(lyrics)) return const {};
    final active = <int>[];
    var lastRow = -1;
    var lastLine = -1;
    for (var i = 0; i < _rows.length; i++) {
      final row = _rows[i];
      if (row.startMs > ms) break;
      lastRow = i;
      if (row is! _LineRow) continue;
      lastLine = i;
      if (lyrics[row.lineIndex].endMs > ms) active.add(i);
    }
    if (active.isEmpty) {
      // Between lines the last one stays lit; a passage row in between owns
      // the moment instead, and its squiggle is the one that fills.
      if (lastRow >= 0) {
        final row = _rows[lastRow];
        if (row is _InterludeRow && ms < row.endMs) return {lastRow};
      }
      if (lastLine < 0 || lastRow != lastLine) return const {};

      return {lastLine};
    }
    if (active.length <= _maxVoices) return active.toSet();

    return active.sublist(active.length - _maxVoices).toSet();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_arrived) {
      _arrived = true;
      if (widget.animateInitialArrival) _playEntrance();
    }
    final tabs = widget.tabController ?? DefaultTabController.maybeOf(context);
    if (tabs == _tabs) return;
    _tabs?.removeListener(_onTabChanged);
    _tabAnimation?.removeListener(_onTabAnimationTick);
    _tabs = tabs;
    _tabAnimation = tabs?.animation;
    _lastTabIndex = tabs?.index;
    _wasPeeking = _isVisible();
    _tabs?.addListener(_onTabChanged);
    _tabAnimation?.addListener(_onTabAnimationTick);
  }

  @override
  void didUpdateWidget(LyricsList old) {
    super.didUpdateWidget(old);
    if (old.large != widget.large) _estimatedRowHeights.clear();
    if (!identical(old.lyrics, widget.lyrics)) {
      _followGen++;
      _autoIndex = -1;
      _centred = false;
      _following = true;
      _layOutRows();
      _syncActive(_clock.value);
      if (_index < 0 && _isVisible()) {
        _followTop(jump: true);
      }
      // The words that were loading have landed: they arrive, rather than
      // replacing the skeleton in one frame.
      _playEntrance();
    }
    if (old.positionMs != widget.positionMs) {
      _reanchor(widget.positionMs);
    }
    _syncClock();
  }

  @override
  Widget build(BuildContext context) {
    _layOutRows();
    _ensureKeys(_rows.length);
    final rows = _rows;
    final lyrics = widget.lyrics;
    final ctrl = widget.ctrl;
    final timed = lyricsCarryTiming(lyrics);
    // From the clock, not from the last report: see [_clock]. Before the
    // first timestamp nothing is sung yet, so this stays -1 and no line
    // highlights early.
    final currentIndex = _index;
    // Off-tab lists highlight but never scroll, and re-arm auto-follow so
    // returning to the tab always lands on the line being sung.
    final visible = _isVisible();
    if (!visible) {
      _centred = false;
      _following = true;
    }
    if (visible &&
        _following &&
        currentIndex >= 0 &&
        (!_centred || currentIndex != _autoIndex)) {
      final jump = !_centred;
      _centred = true;
      _autoIndex = currentIndex;
      _followLine(currentIndex, jump: jump);
    }
    final scheme = Theme.of(context).colorScheme;
    // Muted type takes a touch of the cover's tone, like the metadata in the
    // stage: over the warm wash, flat grey reads as floating over it.
    final mutedText = tintedMuted(
      widget.state.coverPalette,
      scheme.onSurfaceVariant,
    );
    // A duet gets a hue per voice, drawn from the theme's own accents so the
    // parts read apart without leaving the palette. One voice keeps the
    // single accent the rest of the app uses.
    final voiceColors = _voiceColors(lyrics, scheme);
    // What each voice aligns to in a duet: the voice that sings the most
    // takes the left, the next the right, the rest alternating, so every
    // part keeps a consistent side for the whole song — on a phone as much
    // as on a wide window — and a guest who opens the song with a line or
    // two never leaves three lines on the left and the rest of the song on
    // the right. A single voice keeps the list's own alignment instead.
    final voiceKeys = _voiceKeys(lyrics);
    final voiceAlignment = voiceKeys.length >= 2
        ? {
            for (final (i, key) in voiceKeys.indexed)
              key: i.isEven ? TextAlign.start : TextAlign.end,
          }
        : const <String, TextAlign>{};
    final multiVoice = voiceColors.length >= 2;
    final reducedMotion = ref.watch(
      configStateProvider.select((c) => c.reducedMotion),
    );
    // Resolve the swell duration once, above the list: `watch`
    // may not run inside `itemBuilder` (it would rebuild the
    // whole sliver instead of the row that cares).
    final swell = motionDuration(ref, const Duration(milliseconds: 150));
    // A phone keeps the swell smaller: the active line is scaled up from
    // its own side, so a full-width line only stays on screen when the
    // growth is absorbed by the padding (see the constraint below).
    final compact = isCompactLayout(context);
    // A smaller swell on a phone buys back some of the measure it costs:
    // the line has to fit at peak scale, so the divisor below is a real
    // width tax on a 400dp screen.
    final swellScale = compact ? _compactSwellScale : _swellScale;

    // No scrollbar: the list follows playback on its own and a thumb
    // flashing twice a second is visual noise.
    final listView = LayoutBuilder(
      builder: (context, constraints) {
        _viewportWidth = constraints.maxWidth;

        return NotificationListener<ScrollNotification>(
          onNotification: _onScrollNotification,
          child: ScrollConfiguration(
            behavior: const ScrollBehavior().copyWith(scrollbars: false),
            child: _arrival(
              ListView.builder(
                controller: ctrl,
                padding: EdgeInsets.symmetric(
                  vertical: widget.large ? 32 : 24,
                  horizontal: compact ? 0 : 4,
                ),
                itemCount: rows.length,
                itemBuilder: (context, i) {
                  final row = rows[i];
                  if (row is _InterludeRow) {
                    return Padding(
                      // Keyed like a lyric row, and for the same reason: the follow
                      // puts the active row's own box at the same place on screen.
                      // Without the key the passage had no context to scroll to, so
                      // the list fell back to an estimated offset and parked the
                      // squiggle at the top of the viewport.
                      key: _rowKeys[i],
                      padding: EdgeInsets.symmetric(
                        vertical: widget.large ? 12 : 8,
                        horizontal: compact ? 8 : 12,
                      ),
                      child: Center(
                        child: _InterludeLine(
                          startMs: row.startMs,
                          endMs: row.endMs,
                          clock: _clock,
                          // Only the rows being sung follow the clock; the ones
                          // below draw an empty track and keep no ticker busy.
                          active: _active.contains(i),
                          large: widget.large,
                          reducedMotion: reducedMotion,
                          accent: scheme.primary,
                          track: scheme.onSurfaceVariant,
                        ),
                      ),
                    );
                  }
                  final lineRow = row as _LineRow;
                  final line = lyrics[lineRow.lineIndex];
                  final active = _active.contains(i);
                  final voiceKey = _voiceKey(line);
                  final voice = voiceColors[voiceKey];
                  // In a duet each voice keeps its side (see [voiceAlignment]);
                  // everything else follows the list's own alignment, active or
                  // not, so a line never jumps sideways when it starts being sung.
                  final lineAlign =
                      voiceAlignment[voiceKey] ??
                      (multiVoice ? TextAlign.start : widget.textAlign);
                  final singerLabel = _singerLabelAt(
                    lyrics,
                    lineRow.lineIndex,
                    voiceColors,
                  );
                  // One set of metrics for the whole list, taken from the sung
                  // style. The line is laid out in it whether it is sung or not,
                  // so its words break in one place and never move: the idle
                  // line is that same layout drawn smaller, and a transform is
                  // the one kind of emphasis that cannot re-wrap anything. The
                  // weight is fixed for the same reason — wght changes glyph
                  // advances, so a lighter idle weight would re-break its words
                  // the moment they were sung.
                  final type = Theme.of(context).textTheme;
                  final idleSize =
                      (widget.large ? type.titleLarge : type.bodyLarge)
                          ?.fontSize;
                  final sung =
                      (widget.large ? type.headlineMedium : type.titleLarge) ??
                      DefaultTextStyle.of(context).style;
                  final layout = sung.copyWith(
                    fontWeight: FontWeight.w400,
                    // Rebuild the axis list rather than replacing it: the other
                    // axes (optical size, roundness) are the font's look, and
                    // only the weight is pinned, so that every row shares one
                    // set of advances.
                    fontVariations: [
                      for (final axis
                          in sung.fontVariations ?? const <FontVariation>[])
                        if (axis.axis != 'wght') axis,
                      const FontVariation('wght', 400),
                    ],
                  );
                  // How much smaller the idle line is drawn: bodyLarge next to
                  // titleLarge on a phone, titleLarge next to headlineMedium in
                  // the full-screen view.
                  final idleScale = ((idleSize ?? 16) / (layout.fontSize ?? 22))
                      .clamp(0.5, 1.0);
                  // The voice's hue stands in for the accent on this line: full
                  // strength while it is being sung, dimmed while it waits.
                  final sungColor = readableAccent(
                    voice ?? scheme.primary,
                    scheme.surface,
                    scheme,
                  );
                  final waitingColor = (voice ?? mutedText).withValues(
                    alpha: 0.55,
                  );
                  final color = active
                      ? sungColor
                      : (timed ? waitingColor : scheme.onSurface);

                  return InkWell(
                    key: _rowKeys[i],
                    onTap: line.timeMs >= 0
                        ? Haptics.tapThen(() {
                            widget.state.player.seekTo(line.timeMs);
                            if (!_following) {
                              setState(() {
                                _following = true;
                                _centred = true;
                                _autoIndex = i;
                              });
                            } else {
                              _centred = true;
                              _autoIndex = i;
                            }
                            _followLine(i, jump: false);
                          })
                        : null,
                    child: Padding(
                      padding: EdgeInsets.symmetric(
                        vertical: widget.large ? 12 : 8,
                        // Narrow gutters: the capped measure below already keeps
                        // a wide window readable, and on a phone every dp of
                        // margin is a dp of lyric.
                        horizontal: compact ? 8 : 12,
                      ),
                      // Lines are measured against the width they have, not the
                      // window: a lyrics column that runs edge to edge is hard to
                      // read on a phone and unreadable on a wide monitor, so the
                      // text takes a capped measure and the swell is absorbed by
                      // that cap instead of pushing the line off screen.
                      //
                      // One column, centred in the pane, is the whole list's
                      // stage: left lines sit on its left edge, right lines on
                      // its right, centred lines in its middle. The column itself
                      // never moves — only the side a line anchors to does, which
                      // is what keeps a duet's voices reading as two sides of one
                      // block rather than lines thrown to the pane's edges.
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final measure = min(
                            widget.large ? _largeColumnMeasure : _columnMeasure,
                            constraints.maxWidth / (1 + swellScale),
                          );

                          // The line has one layout for its whole life: being
                          // sung changes the colour and the scale, never the
                          // metrics. The row is therefore already the height it
                          // will be when active, and no line below it moves when
                          // the highlight arrives.
                          //
                          // The column is placed by where the line grows to, not
                          // where it lays out: [measure] is already divided by
                          // the swell, so centring the layout box would spill
                          // the growth past the pane's far edge by half the
                          // slack. Shifting the layout column toward the line's
                          // side by that slack centres the painted column
                          // instead, and the last word is never clipped.
                          final paintedMeasure = measure * (1 + swellScale);
                          final slack =
                              (constraints.maxWidth - paintedMeasure) / 2;
                          final span = constraints.maxWidth - measure;
                          final sideShift = span > 0
                              ? (2 * slack) / span - 1
                              : 0.0;

                          return Align(
                            // The one column every line shares, centred in the pane
                            // once grown.
                            alignment: Alignment(
                              switch (lineAlign) {
                                TextAlign.end => -sideShift,
                                TextAlign.center => 0,
                                _ => sideShift,
                              },
                              0,
                            ),
                            child: SizedBox(
                              width: measure,
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                // Cross-axis follows the line's side: start for a
                                // left line so the karaoke Stack's children sit on
                                // the left, end for a right one. A stretching row
                                // would hand the Stack the full measure and hang
                                // the line on the left either way.
                                crossAxisAlignment: switch (lineAlign) {
                                  TextAlign.end => CrossAxisAlignment.end,
                                  TextAlign.center => CrossAxisAlignment.center,
                                  _ => CrossAxisAlignment.start,
                                },
                                children: [
                                  // Whoever starts singing here, named once above
                                  // their first line. Part of the row for good, so
                                  // the line's height never changes while it is
                                  // sung.
                                  if (singerLabel != null)
                                    _SingerLabel(
                                      singerLabel,
                                      color:
                                          voiceColors[singerLabel] ?? sungColor,
                                      textAlign: lineAlign,
                                    ),
                                  // A 0.5 damping ratio overshoots by ~16% at the
                                  // first peak and then rings back twice: pop in,
                                  // spring back, spring forward, slight spring
                                  // back. 0.75 cuts the ring to ~3%, which lands
                                  // as a single small overshoot: the swell settles
                                  // instead of rocking.
                                  // Every active line in [_active] gets the swell so
                                  // overlapping lines can grow together.
                                  SingleMotionBuilder(
                                    motion: const M3EMotion.custom(
                                      stiffness: 300,
                                      damping: 0.75,
                                    ).toMotion(),
                                    value: active ? 1.0 : 0.0,
                                    active: !reducedMotion,
                                    builder: (context, scale, _) {
                                      // Idle size → sung size, with the spring's
                                      // overshoot on top so the line swells past its
                                      // resting size and settles back. Both ends are
                                      // the sizes the type scale asks for; only the
                                      // transform moves.
                                      final grow =
                                          idleScale + (1 - idleScale) * scale;

                                      return Transform.scale(
                                        // Growing from the line's own side, not its
                                        // centre: a right-side line swells inward
                                        // from the column's right edge instead of
                                        // drifting toward the middle as it sings.
                                        alignment: switch (lineAlign) {
                                          TextAlign.end =>
                                            Alignment.centerRight,
                                          TextAlign.center => Alignment.center,
                                          _ => Alignment.centerLeft,
                                        },
                                        scale: grow * (1 + scale * swellScale),
                                        child: AnimatedDefaultTextStyle(
                                          duration: swell,
                                          curve: Curves.easeOut,
                                          textAlign: lineAlign,
                                          // Colour is the only thing that animates:
                                          // every metric is the same in both states,
                                          // so the paragraph is laid out once and
                                          // its words stay where they are.
                                          style: layout.copyWith(color: color),
                                          // Only the line being sung needs its words:
                                          // the rest stay one plain run, which is cheap
                                          // and measures exactly like the karaoke row.
                                          child: active && line.wordTimed
                                              ? _KaraokeText(
                                                  line: line,
                                                  clock: _clock,
                                                  sung: sungColor,
                                                  idle: waitingColor,
                                                  textAlign: lineAlign,
                                                )
                                              : Text(line.text),
                                        ),
                                      );
                                    },
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        );
      },
    );

    final Widget scrolled = widget.fadeEdges
        ? ListenableBuilder(
            listenable: ctrl,
            builder: (context, child) {
              final position = ctrl.hasClients ? ctrl.position : null;

              return ShaderMask(
                shaderCallback: (bounds) => lyricsEdgeMask(
                  offset: position?.pixels ?? 0,
                  maxScrollExtent: position?.maxScrollExtent ?? 0,
                  height: bounds.height,
                ).createShader(bounds),
                blendMode: BlendMode.dstIn,
                child: child,
              );
            },
            child: listView,
          )
        : listView;

    final showFollow = timed && !_following && rows.isNotEmpty;
    final buttonDuration = motionDuration(ref, _followButtonTransition);

    return Stack(
      fit: StackFit.expand,
      children: [
        scrolled,
        Positioned(
          left: 0,
          right: 0,
          bottom: _followButtonBottomInset,
          child: Center(
            child: AnimatedSwitcher(
              duration: buttonDuration,
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              transitionBuilder: (child, animation) => FadeTransition(
                opacity: animation,
                child: ScaleTransition(
                  scale: Tween<double>(
                    begin: _followButtonHiddenScale,
                    end: 1.0,
                  ).animate(animation),
                  child: child,
                ),
              ),
              child: showFollow
                  ? Tooltip(
                      key: const ValueKey('lyrics-follow-tooltip'),
                      message: 'Follow active line',
                      child: FilledButton.icon(
                        key: const ValueKey('lyrics-follow-button'),
                        onPressed: Haptics.tapThen(_resumeFollowing),
                        icon: const Icon(
                          Icons.my_location_rounded,
                          size: _followButtonIconSize,
                        ),
                        label: const Text('Follow'),
                        style: FilledButton.styleFrom(
                          backgroundColor: scheme.primaryContainer,
                          foregroundColor: scheme.onPrimaryContainer,
                          elevation: _followButtonElevation,
                          shadowColor: Colors.black.withValues(
                            alpha: _followButtonShadowAlpha,
                          ),
                          side: BorderSide(
                            color: scheme.primary.withValues(
                              alpha: _followButtonBorderAlpha,
                            ),
                          ),
                          shape: const StadiumBorder(),
                          padding: const EdgeInsets.symmetric(
                            horizontal: _followButtonHorizontalPadding,
                            vertical: _followButtonVerticalPadding,
                          ),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                      ),
                    )
                  : const SizedBox.shrink(
                      key: ValueKey('lyrics-follow-hidden'),
                    ),
            ),
          ),
        ),
      ],
    );
  }

  @override
  void dispose() {
    _followGen++;
    _tabs?.removeListener(_onTabChanged);
    _tabAnimation?.removeListener(_onTabAnimationTick);
    _ticker?.dispose();
    _entrance.dispose();
    _clock.dispose();
    super.dispose();
  }
}

/// The instrumental space between two lines, drawn as a squiggle that
/// fills while it plays.
///
/// A long break with nothing on screen reads as broken lyrics: the words
/// have scrolled away and the page stops moving. This is the song still
/// playing — a line that fills at the speed the passage is passing, so the
/// eye knows the next words are due and how soon. It only exists where the
/// timings leave a gap wide enough to be sure of it.
class _InterludeLine extends StatelessWidget {
  const _InterludeLine({
    required this.startMs,
    required this.endMs,
    required this.clock,
    required this.active,
    required this.large,
    required this.reducedMotion,
    required this.accent,
    required this.track,
  });

  /// Long enough to read as a line of its own, short enough not to be
  /// mistaken for the lyric it stands in for.
  static const _width = 96.0;

  /// Shorter than the progress bar this used to be drawn with, tall enough
  /// that the wave still reads as one: a hairline rule is too quiet to say
  /// the song is still going.
  static const _height = 10.0;

  static const _largeHeight = 12.0;

  /// How far the wave travels each second of the song: one crest every
  /// one-and-a-half seconds, a rolling wave rather than a spinner.
  static const _travelPerSecond = 8.0;

  final int startMs;

  final int endMs;

  final ValueListenable<int> clock;

  /// Whether this is the row passing right now: only that one follows the
  /// clock, so a page of interludes costs nothing.
  final bool active;

  final bool large;

  final bool reducedMotion;

  final Color accent;

  final Color track;

  Widget _bar(double played, double phase) {
    return RepaintBoundary(
      child: SizedBox(
        width: _width,
        height: large ? _largeHeight : _height,
        child: CustomPaint(
          painter: LyricsSquigglePainter(
            progress: played,
            phase: phase,
            accent: accent.withValues(alpha: 0.75),
            track: track.withValues(alpha: 0.24),
            strokeWidth: large ? 2.4 : 2.0,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!active) return _bar(0, 0);

    return ValueListenableBuilder<int>(
      valueListenable: clock,
      builder: (context, positionMs, _) {
        final span = endMs - startMs;
        final played = span <= 0
            ? 0.0
            : ((positionMs - startMs) / span).clamp(0.0, 1.0);

        // The travel comes from the song's own clock too, so the squiggle
        // stops when the song does and no ticker of its own is ever added
        // to this page.
        return _bar(
          played,
          reducedMotion ? 0 : positionMs / 1000 * _travelPerSecond,
        );
      },
    );
  }
}

/// The squiggle a lyric passage is drawn as: one slow wave, its played part
/// lit.
///
/// Hand-painted rather than built on the Material progress indicator on
/// purpose. The indicator animates every value it is given (about 300 ms of
/// easing), so a passage fed a fresh value each frame never catches up and
/// is still short of the end when the next line starts; it also runs a
/// ticker of its own, which is work the player bar and this page would
/// compete for. This paints exactly the value it is handed.
class LyricsSquigglePainter extends CustomPainter {
  /// Paints one passage's wave, its played part in `accent` and the rest of
  /// the row as a flat line in `track`.
  const LyricsSquigglePainter({
    required this.progress,
    required this.phase,
    required this.accent,
    required this.track,
    this.wavelength = 12,
    this.strokeWidth = 2,
    this.gapSize = 4,
  });

  /// Share of the passage already played, 0..1.
  final double progress;

  /// Horizontal offset of the wave in logical pixels.
  final double phase;

  /// The colour of the played part.
  final Color accent;

  /// The colour of the rest.
  final Color track;

  /// Distance between two crests.
  final double wavelength;

  /// Thickness of the line the wave is drawn with, in logical pixels; it also
  /// caps how tall the crests can stand.
  final double strokeWidth;

  /// Blank space between the played part and the rest, so the two runs read
  /// as a bar filling rather than as one line that changes colour.
  final double gapSize;

  /// Share of the passage the wave spends rising out of the flat line.
  static const _riseShare = 0.1;

  /// Where the wave starts settling back into a line.
  static const _fallStart = 0.95;

  /// Share of the passage the fall takes.
  static const _fallShare = 0.05;

  /// How tall the wave stands, as a share of its full amplitude, at
  /// [progress].
  ///
  /// The passage starts and ends as a flat line, the way the progress
  /// indicator this replaced drew it: a wave rising out of the track where
  /// the words stop, rolling along through the music, and settling back into
  /// a line as the next lyric comes in. The thresholds are the indicator's
  /// own (10% and 95%), ramped rather than stepped so the change is smooth
  /// without an animation of its own.
  static double amplitudeAt(double progress) {
    final played = progress.clamp(0.0, 1.0);
    if (played <= _riseShare) return played / _riseShare;
    if (played >= _fallStart) return (1 - played) / _fallShare;

    return 1;
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    Paint stroke(Color color) => Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..color = color;
    final mid = size.height / 2;
    final played = size.width * progress.clamp(0.0, 1.0);
    // The part still to play is a flat line: the wave belongs to what is
    // playing now, not to the row's whole width.
    final trackFrom = played > 0 ? played + gapSize : 0.0;
    if (trackFrom < size.width) {
      canvas.drawLine(
        Offset(trackFrom, mid),
        Offset(size.width, mid),
        stroke(track),
      );
    }
    if (played <= 0) return;
    canvas.save();
    canvas.clipRect(Rect.fromLTWH(0, 0, played, size.height));
    canvas.drawPath(_wave(size, amplitudeAt(progress)), stroke(accent));
    canvas.restore();
  }

  @override
  bool shouldRepaint(LyricsSquigglePainter old) =>
      old.progress != progress ||
      old.phase != phase ||
      old.accent != accent ||
      old.track != track ||
      old.wavelength != wavelength ||
      old.strokeWidth != strokeWidth ||
      old.gapSize != gapSize;

  Path _wave(Size size, double amplitudeShare) {
    final mid = size.height / 2;
    final amplitude = max(0.0, mid - strokeWidth) * amplitudeShare;
    double heightAt(double x) =>
        sin((x + phase) / wavelength * 2 * pi) * amplitude;
    final path = Path()..moveTo(0, mid + heightAt(0));
    for (var x = 1.0; x <= size.width; x += 1) {
      path.lineTo(x, mid + heightAt(x));
    }

    return path;
  }
}

/// The name of the singer whose part starts on the line below.
class _SingerLabel extends StatelessWidget {
  const _SingerLabel(
    this.name, {
    required this.color,
    this.textAlign = TextAlign.center,
  });

  final String name;
  final Color color;
  final TextAlign textAlign;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 10, bottom: 1),
      child: Text(
        name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        textAlign: textAlign,
        style: Theme.of(context).textTheme.labelSmall
            ?.copyWith(color: color, letterSpacing: 0.4),
      ),
    );
  }
}

/// How much heavier the words already sung are drawn, as a share of the
/// row's font size: a stroke traced round each glyph, which thickens the
/// stems by ~2% without touching a single advance.
///
/// Real weight would be the obvious way to say this, but the bundled font
/// is variable and `wght` moves the glyph widths — measured at +1% to +4%
/// a line. A line sitting near the wrap point would then need a second line
/// the moment its words started filling in, moving everything below it.
/// Stroking instead keeps the paragraph's metrics identical, so the words
/// stay exactly where they were.
const _sungStrokeShare = 0.018;

/// A lyric's font size and line height when the theme gives none.
const _fallbackFontSize = 22.0;
const _fallbackLineHeight = 1.4;

/// One lyric line drawn word by word.
///
/// The position comes from the list's own clock, which fills the gap between
/// the player's twice-a-second reports: reading the words from the reported
/// position would light each one late by up to half a second.
class _KaraokeText extends StatefulWidget {
  const _KaraokeText({
    required this.line,
    required this.clock,
    required this.sung,
    required this.idle,
    this.textAlign = TextAlign.center,
  });

  final LyricLine line;
  final ValueListenable<int> clock;
  final Color sung;
  final Color idle;
  final TextAlign textAlign;

  @override
  State<_KaraokeText> createState() => _KaraokeTextState();
}

/// Which words of the line are sung, recomputed as the clock runs but
/// rebuilt only when a *word boundary* is crossed.
///
/// Everything this row paints is a function of that answer — a colour per
/// word, or a stroke or nothing — so a position that falls inside the same
/// word changes nothing on screen. Rebuilding on the clock itself did:
/// each frame allocated a fresh `Paint()` per sung word, and because a
/// `Paint` has no `operator ==`, the outline paragraph's style compared
/// unequal every time and `RenderParagraph` re-ran the whole line's shaping
/// pass 60 times a second. The fill pass short-circuited (its colours do
/// compare equal), which is exactly why only the outline was expensive.
class _KaraokeTextState extends State<_KaraokeText> {
  static bool _sameWords(List<bool> a, List<bool> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }

    return true;
  }

  @override
  void initState() {
    super.initState();
    widget.clock.addListener(_onClock);
  }

  late List<bool> _sung = _sungAt(widget.clock.value);

  void _onClock() {
    final next = _sungAt(widget.clock.value);
    if (_sameWords(next, _sung)) return;
    setState(() => _sung = next);
  }

  List<bool> _sungAt(int positionMs) => [
    for (final word in widget.line.words) word.startMs <= positionMs,
  ];

  Widget _paragraph(BuildContext context) {
    final fontSize =
        DefaultTextStyle.of(context).style.fontSize ?? _fallbackFontSize;
    final stroke = fontSize * _sungStrokeShare;
    // Two passes of one paragraph: the filled text, then a stroke traced
    // over the words already sung. Both lay out the same string in the same
    // style, so the second sits exactly on the first — a stroke is paint,
    // not metrics.
    Widget layer({required bool outline}) => Text.rich(
      TextSpan(
        children: [
          for (var i = 0; i < widget.line.words.length; i++)
            TextSpan(
              text: widget.line.words[i].text,
              style: _wordStyle(
                sung: _sung[i],
                outline: outline,
                stroke: stroke,
              ),
            ),
        ],
      ),
      textAlign: widget.textAlign,
    );

    return Stack(
      clipBehavior: Clip.none,
      children: [
        layer(outline: false),
        // The outline repeats the same words for the eye only: a screen
        // reader must hear the line once.
        ExcludeSemantics(child: layer(outline: true)),
      ],
    );
  }

  /// One word's style for the fill pass or the outline pass.
  ///
  /// The outline pass paints nothing for words that are not sung yet: it
  /// still carries their text so both paragraphs break lines identically.
  ///
  /// The stroke paint is built per sung word, which is now once per word
  /// rather than once per frame; the `TextStyle` other than it is const, so
  /// an unchanged pass compares equal and skips layout.
  TextStyle _wordStyle({
    required bool sung,
    required bool outline,
    required double stroke,
  }) {
    if (!outline) {
      return TextStyle(color: sung ? widget.sung : widget.idle);
    }
    if (!sung) return const TextStyle(color: Color(0x00000000));

    return TextStyle(
      foreground: Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeJoin = StrokeJoin.round
        ..color = widget.sung,
    );
  }

  @override
  void didUpdateWidget(_KaraokeText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.clock != oldWidget.clock) {
      oldWidget.clock.removeListener(_onClock);
      widget.clock.addListener(_onClock);
      _sung = _sungAt(widget.clock.value);
    } else if (widget.line != oldWidget.line) {
      _sung = _sungAt(widget.clock.value);
    }
  }

  @override
  Widget build(BuildContext context) {
    return _paragraph(context);
  }

  @override
  void dispose() {
    widget.clock.removeListener(_onClock);
    super.dispose();
  }
}
