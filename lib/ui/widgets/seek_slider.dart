// Shared seek slider: the M3E slider (gapped track, bar
// thumb that shrinks on press) plus the two motions the
// transport needs — a smooth glide when tapping a point
// to seek, and an end-to-start sweep when a song ends.

import 'dart:ui' show lerpDouble;

import 'package:flutter/gestures.dart' show kPrimaryButton;
import 'package:flutter/scheduler.dart' show Ticker;
// m3e_core exports its own `Cubic` (a polygon shape); the bar wants the
// animation curve of the same name.
import 'package:m3e_core/m3e_core.dart' hide Cubic;
import 'package:material_ui/material_ui.dart';

import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/format.dart';

const _downloadedTrackAlpha = 0.38;
const _focusRingGap = 4.0;

/// The downloaded portion of the inactive track, painted over the original
/// slider without covering its thumb, active track or the gap between them.
class DownloadedTrackPainter extends CustomPainter {
  /// Creates a painter with the interactive slider's current geometry.
  const DownloadedTrackPainter({
    required this.valueFraction,
    required this.downloadedFraction,
    required this.colors,
    required this.enabled,
    required this.showFocusRing,
    required this.interactionProgress,
  });

  /// Where the thumb is, from 0 to 1.
  final double valueFraction;

  /// How much of the track is downloaded, from 0 to 1, or null when unknown.
  final double? downloadedFraction;

  /// The same colours the interactive slider uses.
  final M3ESliderColors colors;

  /// Whether the interactive slider is enabled.
  final bool enabled;

  /// Whether the slider's traditional-focus ring widens the thumb gap.
  final bool showFocusRing;

  /// The slider's hover/press animation, from 0 to 1.
  final double interactionProgress;

  /// The exact inactive-track rectangle the downloaded portion may paint.
  /// Null when there is no downloaded segment beyond the thumb to show.
  Rect? downloadedRect(Size size) {
    final downloaded = downloadedFraction;
    if (downloaded == null) return null;
    final value = valueFraction.clamp(0.0, 1.0);
    final downloadedValue = downloaded.clamp(0.0, 1.0);
    if (downloadedValue <= value) return null;

    const margin = M3ESliderDefaults.thumbRadius;
    final trackLength = size.width - 2 * margin;
    if (trackLength <= 0) return null;
    final thumbThickness =
        lerpDouble(
          M3ESliderDefaults.thumbWidth,
          M3ESliderDefaults.thumbWidth / 2,
          interactionProgress,
        ) ??
        M3ESliderDefaults.thumbWidth;
    final gap =
        M3ESliderDefaults.thumbTrackGapSize +
        (showFocusRing ? _focusRingGap : 0.0);
    const start = margin;
    final end = size.width - margin;
    final thumbPosition = start + trackLength * value;
    final inactiveStart = (thumbPosition + thumbThickness / 2 + gap).clamp(
      start,
      end,
    );
    final downloadedPosition = (start + trackLength * downloadedValue).clamp(
      start,
      end,
    );
    if (downloadedPosition <= inactiveStart) return null;

    return Rect.fromLTRB(
      inactiveStart,
      size.height / 2 - M3ESliderDefaults.trackHeight / 2,
      downloadedPosition,
      size.height / 2 + M3ESliderDefaults.trackHeight / 2,
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    final rect = downloadedRect(size);
    if (rect == null) return;
    final trackColor = enabled
        ? colors.activeTrackColor
        : colors.disabledActiveTrackColor;
    final trackPaint = Paint()
      ..color = trackColor.withValues(alpha: _downloadedTrackAlpha)
      ..style = PaintingStyle.fill;
    const cornerRadius = Radius.circular(M3ESliderDefaults.trackHeight / 2);
    final rrect = RRect.fromRectAndCorners(
      rect,
      topLeft: const Radius.circular(
        M3ESliderDefaults.trackInsideCornerSize,
      ),
      bottomLeft: const Radius.circular(
        M3ESliderDefaults.trackInsideCornerSize,
      ),
      topRight: cornerRadius,
      bottomRight: cornerRadius,
    );
    canvas.drawRRect(rrect, trackPaint);

    // When the overlay reaches the original inactive track's stop dot, put
    // the dot back with the same colour and geometry the slider itself uses.
    final stopCenter = Offset(
      size.width -
          M3ESliderDefaults.thumbRadius -
          M3ESliderDefaults.trackHeight / 2,
      size.height / 2,
    );
    const stopRadius = M3ESliderDefaults.tickSize / 2;
    if (rect.right >= stopCenter.dx - stopRadius) {
      final stopPaint = Paint()
        ..color = trackColor
        ..style = PaintingStyle.fill;
      canvas.drawCircle(stopCenter, stopRadius, stopPaint);
    }
  }

  @override
  bool shouldRepaint(covariant DownloadedTrackPainter oldDelegate) {
    return oldDelegate.valueFraction != valueFraction ||
        oldDelegate.downloadedFraction != downloadedFraction ||
        oldDelegate.colors != colors ||
        oldDelegate.enabled != enabled ||
        oldDelegate.showFocusRing != showFocusRing ||
        oldDelegate.interactionProgress != interactionProgress;
  }
}

/// Seek slider with local drag state, a glide when a
/// point is tapped, and an end-to-start sweep when the
/// position resets (song finished / repeat). The seek
/// itself still fires on release so playback never
/// stutters mid-drag.
class SeekSlider extends StatefulWidget {
  /// Takes the app state whose position the bar shows, and the optional thumb
  /// height and loading flag.
  const SeekSlider({
    super.key,
    required this.state,
    this.enabled = true,
    this.thumbHeight,
    this.loading = false,
  });

  /// The app state the bar reads the position from and hands a seek to.
  final AppState state;

  /// Whether seeking is allowed (a track must be loaded).
  final bool enabled;

  /// Optional bar-thumb height; null keeps the M3E
  /// default. The mini player bar passes a shorter one,
  /// the Now Playing transport a taller one.
  final double? thumbHeight;

  /// True while the next stream is opening. The slider stays mounted — the
  /// travel back to the start has to survive a skip — but draws the bar's
  /// loading squiggle instead of the track until there is something to show.
  final bool loading;

  @override
  State<SeekSlider> createState() => _SeekSliderState();
}

class _SeekSliderState extends State<SeekSlider> with TickerProviderStateMixin {
  /// How long the bar takes to travel back to the start of a new track.
  static const _resetDuration = 800;

  /// The M3E slider's own hover/press thumb animation duration.
  static const _interactionDurationMs = 100;

  /// The fraction too small to be a movement of its own: below it the bar
  /// reads as being at the start of the track, and a drop smaller than it is
  /// not a song ending.
  static const _fractionEpsilon = 0.001;

  /// The tap-to-seek glide: a base cost, plus what a full-length seek adds,
  /// in milliseconds.
  static const _glideBaseMs = 90;
  static const _glideSpanMs = 300;

  /// The curve that motion follows: Material's standard easing, written out
  /// as the cubic bezier it is — a slow start, the bulk of the distance in
  /// the middle, and a soft landing on the start of the track. Both of the
  /// bar's own movements (the travel after a skip, the sweep after a song
  /// ends) share it, so the two read as the same gesture.
  static const _barCurve = Cubic(0.4, 0.0, 0.2, 1.0);

  // Tap-to-seek glide: the first onChanged of a gesture
  // (a tap) animates toward the point; drag continuations
  // snap to the finger instantly (their next update
  // cancels the glide within a frame or two).
  late final AnimationController _slideCtrl;

  // End-to-start sweep: a non-user backward jump in the
  // live position (song finished, repeat) sweeps the thumb
  // back instead of teleporting it.
  late final AnimationController _sweepCtrl;

  /// Runs while the bar is travelling back to the start.
  late final Ticker _resetTicker;

  /// Mirrors the M3E slider's hover/press animation for the overlay's gap.
  late final AnimationController _interactionCtrl;

  /// Shared with the M3E slider so the overlay knows when its focus gap
  /// applies.
  late final FocusNode _focusNode;

  @override
  void initState() {
    super.initState();
    // Bounded (0..1): both animations terminate at 1.0,
    // unlike the spring motions which need unbounded
    // controllers to overshoot.
    _slideCtrl = AnimationController(vsync: this);
    _sweepCtrl = AnimationController(vsync: this);
    _interactionCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: _interactionDurationMs),
    );
    _focusNode = FocusNode();
    _resetTicker = createTicker(_onResetTick);
    widget.state.progressTick.addListener(_onProgress);
    // Progress ticks only carry the position; a new track or a duration
    // that arrives with it changes the slider's own range, and without
    // this the bar kept the previous range (a 0-duration state maps the
    // whole track onto 0..1, so a tap seeked to 0).
    widget.state.addListener(_onStateChanged);
  }

  void _setHovered(bool value) {
    final next = value && widget.enabled;
    if (_hovered == next) return;
    _hovered = next;
    _updateInteraction();
  }

  void _setPressed(bool value) {
    final next = value && widget.enabled;
    if (_pressed == next) return;
    _pressed = next;
    _updateInteraction();
  }

  void _updateInteraction() {
    if (_hovered || _pressed) {
      _interactionCtrl.forward();
    } else {
      _interactionCtrl.reverse();
    }
  }

  // Drag value (ms) while the finger is down.
  double? _dragValue;

  // Last value of the current gesture. M3ESlider reports
  // the slider's current value (not the gesture target) in
  // onChangeEnd, and the glide delays that rebuild — so the
  // seek target is tracked here instead.
  double? _gestureValue;
  Tween<double>? _slide;
  Tween<double>? _sweep;

  double _lastFraction = 0.0;
  int _changesThisGesture = 0;
  bool _hovered = false;
  bool _pressed = false;

  /// The fraction the thumb is drawn at, owned here rather than read off the
  /// player on every frame.
  ///
  /// It follows the reported position while the bar is following playback.
  /// When a skip or a track ending makes the player report zero, the bar
  /// instead travels back from where it was — driven by [_resetTicker], so
  /// the movement does not depend on what the player says — and only once it
  /// has arrived does the reported progress take over again.
  double _displayFraction = 0.0;

  /// The track epoch [_displayFraction] belongs to.
  int? _displayEpoch;
  double _resetFrom = 0.0;
  bool _resetting = false;

  // Track the sweep belongs to. A new track starts at the start, so
  // whatever the previous one was showing is dropped rather than glided
  // across: the bar belongs to one song at a time.
  String? _trackKey;

  /// Rebuilds when the app changes something the slider's range depends on.
  void _onStateChanged() {
    if (!mounted) return;
    setState(() {});
  }

  double _currentMax() {
    final s = widget.state.player.state;

    return s.durationMs > 0 ? s.durationMs.toDouble() : 1.0;
  }

  double _liveFraction() {
    final max = _currentMax();
    final s = widget.state.player.state;

    return s.positionMs.toDouble().clamp(0, max) / max;
  }

  /// Fraction of the track the thumb shows, honouring the
  /// drag value and whichever animation is running.
  double _displayedFraction(double liveFraction) {
    final drag = _dragValue;
    if (drag != null) {
      final max = _currentMax();

      return (drag / max).clamp(0.0, 1.0);
    }
    final slide = _slide;
    if (slide != null && _slideCtrl.isAnimating) {
      return slide.evaluate(_slideCtrl).clamp(0.0, 1.0);
    }
    final sweep = _sweep;
    if (sweep != null && _sweepCtrl.isAnimating) {
      return sweep.evaluate(_sweepCtrl).clamp(0.0, 1.0);
    }

    return liveFraction;
  }

  /// Starts the travel back to the start. The ticker is kicked from a
  /// post-frame callback: starting it inside `build` is not allowed, and the
  /// frame that noticed the change already draws the outgoing position.
  void _startReset(double from) {
    _resetFrom = from;
    _displayFraction = from;
    _resetting = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_resetting) return;
      _resetTicker
        ..stop()
        ..start();
    });
  }

  void _onResetTick(Duration elapsed) {
    final t = (elapsed.inMilliseconds / _resetDuration).clamp(0.0, 1.0);
    final value = _resetFrom * (1 - _barCurve.transform(t));
    setState(() {
      _displayFraction = t >= 1 ? 0 : value;
      // The travel is the bar's own movement, not a jump in the song: keep
      // the end-of-song detector's baseline on it. Without this the first
      // progress poll after the switch compares 0 against the old end and
      // sweeps the thumb back up to it — the second travel.
      _lastFraction = _displayFraction;
    });
    if (t >= 1) {
      // Arrived: land exactly on the start, whatever the reports say on
      // this frame.
      _resetting = false;
      _displayFraction = 0;
      _lastFraction = 0;
      _resetTicker.stop();
    }
  }

  void _onProgress() {
    final max = _currentMax();
    final s = widget.state.player.state;
    final fraction = s.positionMs.toDouble().clamp(0, max) / max;
    final key = s.current?.videoId;
    if (key != _trackKey) {
      // Another song took over. Its position starts at the start, and
      // the previous track's fraction is not a place to glide from —
      // cancel whatever was running and show the new value at once.
      _trackKey = key;
      _cancelSlide();
      _sweep = null;
      _sweepCtrl.stop();
      _dragValue = null;
      _lastFraction = fraction;

      return;
    }
    // A non-user backward jump = the song ended (or a
    // repeat): sweep from where it was back to the start
    // instead of teleporting the thumb. The reset that a
    // track change starts owns the bar, so leave it alone.
    if (!_resetting &&
        _dragValue == null &&
        !_slideCtrl.isAnimating &&
        fraction < _lastFraction - _fractionEpsilon) {
      _sweep = Tween(begin: _lastFraction, end: fraction);
      _sweepCtrl
        ..stop()
        ..value = 0.0
        ..animateTo(
          1.0,
          duration: const Duration(milliseconds: 400),
          curve: _barCurve,
        );
    }
    _lastFraction = fraction;
  }

  void _startSlide(double targetFraction) {
    final from = _displayedFraction(_liveFraction());
    _slide = Tween(begin: from, end: targetFraction);
    // Glide time scales with the distance: a small hop
    // is quick, a full-length seek still under half a
    // second.
    final dist = (targetFraction - from).abs();
    _slideCtrl
      ..stop()
      ..value = 0.0
      ..animateTo(
        1.0,
        duration: Duration(
          milliseconds: (_glideBaseMs + _glideSpanMs * dist).round(),
        ),
        curve: Curves.fastOutSlowIn,
      );
  }

  void _cancelSlide() {
    _slide = null;
    _slideCtrl.stop();
  }

  /// The downloaded segment, painted over the original slider only where its
  /// inactive track already is. The thumb, active track and gap stay untouched.
  Widget _secondaryTrack(
    double shown,
    double max,
    double? downloaded,
    M3ESliderColors colors,
  ) {
    return IgnorePointer(
      child: ExcludeSemantics(
        child: AnimatedBuilder(
          animation: Listenable.merge([_interactionCtrl, _focusNode]),
          builder: (context, _) {
            final showFocusRing =
                _focusNode.hasFocus &&
                FocusManager.instance.highlightMode ==
                    FocusHighlightMode.traditional;

            return CustomPaint(
              size: Size.infinite,
              painter: DownloadedTrackPainter(
                valueFraction: shown / max,
                downloadedFraction: downloaded == null
                    ? null
                    : downloaded / max,
                colors: colors,
                enabled: widget.enabled,
                showFocusRing: showFocusRing,
                interactionProgress: _interactionCtrl.value,
              ),
            );
          },
        ),
      ),
    );
  }

  /// The downloaded part of the current track in the slider's own units.
  /// A download with no measurable fraction stays hidden rather than
  /// inventing one; a complete kept download fills the track.
  double? _downloadedValue(double max) {
    final downloads = widget.state.downloads;
    final videoId = widget.state.player.state.current?.videoId;
    if (downloads == null || videoId == null || !downloads.enabled) {
      return null;
    }
    final fraction = downloads.fractionOf(videoId);
    if (fraction != null) return max * fraction.clamp(0.0, 1.0);
    if (downloads.isDownloaded(videoId)) return max;

    return null;
  }

  @override
  void didUpdateWidget(covariant SeekSlider oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((!oldWidget.loading && widget.loading) ||
        (oldWidget.enabled && !widget.enabled)) {
      _hovered = false;
      _pressed = false;
      _updateInteraction();
    }
  }

  @override
  Widget build(BuildContext context) {
    // Nothing to draw yet: the first open of a track. A load that happens
    // *between* tracks keeps the bar on screen instead — that is the travel
    // back to the start, and swapping it for a squiggle is what made a skip
    // look like it teleported.
    if (widget.loading && _displayFraction <= _fractionEpsilon) {
      // Same slot and same 12dp squiggle the bar used to host itself, so the
      // swap does not move anything.
      return const Center(
        child: SizedBox(height: 12, child: M3ELinearWavyProgressIndicator()),
      );
    }

    // Rebuilds on progress ticks and on either animation
    // controller, so the glide and the sweep repaint
    // smoothly without rebuilding the rest of the bar.
    final downloads = widget.state.downloads;

    return AnimatedBuilder(
      animation: Listenable.merge([
        widget.state.progressTick,
        _slideCtrl,
        _sweepCtrl,
        ?downloads,
      ]),
      builder: (context, _) {
        final max = _currentMax();
        final state = widget.state.player.state;
        final live = _displayedFraction(_liveFraction());
        if (state.trackEpoch != _displayEpoch) {
          final previous = _displayFraction;
          _displayEpoch = state.trackEpoch;
          _trackKey = state.current?.videoId;
          // Only the first change of a switch travels: replacing a queue
          // goes through the empty state, so two epochs can land in a row,
          // and restarting on the second sent the bar back up mid-flight.
          if (!_resetting) {
            _cancelSlide();
            _sweep = null;
            _sweepCtrl.stop();
            if (previous > _fractionEpsilon) {
              _startReset(previous);
            } else {
              _displayFraction = 0;
            }
          }
          // Either the travel or an already-empty bar put the thumb at the
          // start: the end-of-song detector has to agree, or the first
          // progress poll reads the difference as a song ending and sweeps
          // the thumb back up to the old position.
          _lastFraction = _displayFraction;
        } else if (!_resetting) {
          _displayFraction = live;
        }
        final shown = _displayFraction * max;
        final sliderColors = M3ESliderDefaults.colors(context);

        return RepaintBoundary(
          child: Listener(
            onPointerDown: (event) {
              if (event.buttons == kPrimaryButton) _setPressed(true);
            },
            onPointerUp: (_) => _setPressed(false),
            onPointerCancel: (_) => _setPressed(false),
            child: MouseRegion(
              onEnter: (_) => _setHovered(true),
              onExit: (_) => _setHovered(false),
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  minHeight: 2 * M3ESliderDefaults.thumbRippleRadius,
                ),
                child: Stack(
                  children: [
                    M3ESlider(
                      value: shown,
                      min: 0,
                      max: max,
                      focusNode: _focusNode,
                      // A non-null label shows the time pill above
                      // the thumb while pressed; it follows the
                      // glide and the sweep too.
                      label: formatClock(shown.round()),
                      decoration: M3ESliderDecoration(
                        colors: sliderColors,
                        thumbHeight: widget.thumbHeight,
                      ),
                      enabled: widget.enabled,
                      onChangeStart: widget.enabled
                          ? (_) {
                              _changesThisGesture = 0;
                              _gestureValue = null;
                              _cancelSlide();
                            }
                          : null,
                      onChanged: widget.enabled
                          ? (v) {
                              _gestureValue = v;
                              _changesThisGesture++;
                              if (_changesThisGesture == 1) {
                                // First change of the gesture: a tap
                                // (or the first drag frame) — glide to
                                // the point. A real drag cancels this
                                // on its next update.
                                _startSlide(v / max);
                              } else {
                                _cancelSlide();
                                setState(() => _dragValue = v);
                              }
                            }
                          : null,
                      onChangeEnd: widget.enabled
                          ? (v) {
                              // The gesture target, not the (possibly
                              // stale) reported value: the glide still
                              // owns the displayed value here.
                              final target = _gestureValue ?? v;
                              // Remember the target so the sweep never
                              // misreads the user's own backward seek.
                              _lastFraction = target / max;
                              _dragValue = null;
                              widget.state.player.seekTo(target.toInt());
                            }
                          : null,
                    ),
                    Positioned.fill(
                      child: _secondaryTrack(
                        shown,
                        max,
                        _downloadedValue(max),
                        sliderColors,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  void dispose() {
    widget.state.progressTick.removeListener(_onProgress);
    widget.state.removeListener(_onStateChanged);
    _slideCtrl.dispose();
    _sweepCtrl.dispose();
    _interactionCtrl.dispose();
    _focusNode.dispose();
    _resetTicker.dispose();
    super.dispose();
  }
}
