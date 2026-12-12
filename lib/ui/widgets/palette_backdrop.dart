// Shared cover-tinted backdrop: the cover sampled as a
// 5x5 grid (see `coverBands`), rendered as a vertical
// gradient whose stops average each row of the grid —
// a heavily blurred version of the artwork at the cost
// of a single gradient draw. When the palette changes
// (song switch), the gradient crossfades over a short
// one-shot wash; the animation is not continuous, so
// the repaint cost is bounded to the transition.
//
// Used by the Now Playing view (track palette) and the
// album/playlist detail views (artwork palette), so the
// same luminance-aware wash that keeps text readable on
// light covers is available everywhere.

import 'dart:async' show unawaited;
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'package:nixietube/ui/a11y.dart';

/// Rec. 709 weights of the three channels in a relative luminance: green
/// carries most of what the eye reads as brightness, blue almost none.
const double _luminanceRed = 0.2126;
const double _luminanceGreen = 0.7152;
const double _luminanceBlue = 0.0722;

/// Relative luminance of an opaque color, 0 (black) to 1 (white).
///
/// The quick weighted sum of the raw channels, which is what the wash's
/// colours are compared with; contrast is judged by [relativeLuminance],
/// which linearises them first.
double luminance(Color c) =>
    _luminanceRed * c.r + _luminanceGreen * c.g + _luminanceBlue * c.b;

/// sRGB transfer-function constants: below [_srgbPivot] the curve is a
/// plain scale, above it a power of [_srgbExponent] around [_srgbOffset].
const double _srgbPivot = 0.03928;
const double _srgbLinearSpan = 12.92;
const double _srgbOffset = 0.055;
const double _srgbScale = 1.055;
const double _srgbExponent = 2.4;

/// WCAG relative luminance of an opaque color: the sRGB channels are
/// linearised first, which [luminance] deliberately does not do.
double relativeLuminance(Color c) {
  double channel(double value) => value <= _srgbPivot
      ? value / _srgbLinearSpan
      : math.pow((value + _srgbOffset) / _srgbScale, _srgbExponent).toDouble();

  return _luminanceRed * channel(c.r) +
      _luminanceGreen * channel(c.g) +
      _luminanceBlue * channel(c.b);
}

/// Contrast ratio of two opaque colors, as WCAG defines it: 1 when they
/// are the same tone, 21 between black and white.
double contrastRatio(Color a, Color b) {
  final first = relativeLuminance(a);
  final second = relativeLuminance(b);
  final lighter = first > second ? first : second;
  final darker = first > second ? second : first;

  return (lighter + _contrastPivot) / (darker + _contrastPivot);
}

/// The offset WCAG's ratio formula adds to both luminances, so a black
/// surface never divides by zero.
const double _contrastPivot = 0.05;

/// The contrast text wants against what sits behind it: WCAG AA for body
/// text (large text is allowed 3, but a lyric line is read at a glance).
const double _readableContrast = 4.5;

/// [accent] when it separates from [surface], else the scheme's light fixed
/// tone or its ink, whichever reads better: a cover can hand the accent a
/// tone too close to the wash for the line it highlights.
Color readableAccent(Color accent, Color surface, ColorScheme scheme) {
  if (contrastRatio(accent, surface) >= _readableContrast) return accent;
  final fixed = scheme.primaryFixed;
  final ink = scheme.onSurface;

  return contrastRatio(fixed, surface) >= contrastRatio(ink, surface)
      ? fixed
      : ink;
}

/// Luminance from which a palette color starts collapsing toward the
/// background, and the span over which that extra pull goes from none to
/// complete: a color below the floor keeps its tint entirely.
const double _washLuminanceFloor = 0.25;
const double _washLuminanceSpan = 0.75;

/// Top of a color channel's byte range, so a 0..1 channel scales to the
/// 0..255 the color constructors take.
const _channelMax = 255;

/// Blends [other] toward [base] by [amount], then pulls bright results
/// further toward the background so a light cover can never wash out the
/// text. The extra pull scales with the palette color's own luminance, so
/// dark artwork keeps its tint while near-white collapses to background.
Color washStop(Color other, double amount, Color base) {
  final lum = luminance(other);
  final extra = ((lum - _washLuminanceFloor) / _washLuminanceSpan).clamp(
    0.0,
    1.0,
  );
  final eff = amount + (1 - amount) * extra;
  int mix(double c, double b) =>
      (c + (b - c) * eff).round().clamp(0, _channelMax);

  return Color.fromRGBO(
    mix(other.r * _channelMax, base.r * _channelMax),
    mix(other.g * _channelMax, base.g * _channelMax),
    mix(other.b * _channelMax, base.b * _channelMax),
    1,
  );
}

/// Saturation at or below which a cover tint already reads as near-neutral,
/// and the muted saturation and lightness ceiling a vivid one is pulled to.
const double _neutralSaturation = 0.45;
const double _tamedSaturation = 0.35;
const double _tamedLightnessCap = 0.2;

/// Pulls a vivid cover tint down to a muted, dark wash so it can sit behind
/// the UI accent without competing with it. Near-neutral covers and tints
/// that are already dark keep their color; [washStop] still collapses any
/// bright cover toward the surface.
Color tameWashTint(Color color) {
  final hsl = HSLColor.fromColor(color);
  if (hsl.saturation <= _neutralSaturation) return color;

  return hsl
      .withSaturation(_tamedSaturation)
      .withLightness(hsl.lightness.clamp(0.0, _tamedLightnessCap))
      .toColor();
}

/// How far muted type is pulled from the scheme's grey toward the cover's
/// own tone: enough to sit in the surface, not enough to lose the contrast
/// the scheme gave it.
const double _mutedTintShare = 0.18;

/// [text] tinted with the cover's overall tone, so muted type reads as part
/// of the warm surface instead of as flat grey floating over it. Returns
/// [text] unchanged when the palette is not available.
Color tintedMuted(List<Color>? palette, Color text) {
  if (palette == null || palette.length < _paletteCells) return text;
  var red = 0.0;
  var green = 0.0;
  var blue = 0.0;
  for (final cell in palette) {
    red += cell.r * _channelMax;
    green += cell.g * _channelMax;
    blue += cell.b * _channelMax;
  }
  final count = palette.length;
  final tone = tameWashTint(
    Color.fromRGBO(
      (red / count).round(),
      (green / count).round(),
      (blue / count).round(),
      1,
    ),
  );

  return Color.lerp(text, tone, _mutedTintShare) ?? text;
}

/// One side of the cover grid `coverBands` samples, and how many cells that
/// grid holds: the palette is square, so both the row stride and the average
/// across a row are this many cells.
const _gridColumns = 5;
const _paletteCells = _gridColumns * _gridColumns;

/// How far the accent is rotated away from the wash hue, in degrees.
/// A page whose pills sit in exactly the same hue as its own backdrop
/// reads as one flat color; a few degrees of separation keeps the accent
/// on top of the wash instead of inside it.
const double _accentHueShift = 12;

/// What makes a cell a usable accent seed: enough saturation to read as a
/// color at all, and a lightness in the mid range where a cell is neither
/// black-washed nor near-white.
const double _minAccentSaturation = 0.22;
const double _minAccentLightness = 0.06;
const double _maxAccentLightness = 0.94;

/// Lightness a vivid seed should sit near, and how hard the score falls away
/// from it: a dark or pastel cell is a weak seed even at full saturation.
const double _idealAccentLightness = 0.55;
const double _lightnessPenalty = 1.4;

/// Degrees in a full turn of the hue wheel.
const _degreesInTurn = 360;

/// The fixed saturation and lightness the accent is rebuilt at, so a
/// washed-out photo and a flat graphic both land on a usable accent.
const double _accentSaturation = 0.62;
const double _accentLightness = 0.74;

/// Accent derived from a cover-art [palette]: the hue of its most vivid
/// cell, rebuilt at a fixed saturation and lightness so a washed-out photo
/// and a flat graphic both give a usable accent instead of a grey one.
///
/// Null when the artwork carries no color worth taking — a monochrome
/// cover, or a palette that has not been computed yet — in which case the
/// page keeps the scheme's own accent.
Color? coverAccent(List<Color>? palette) {
  if (palette == null || palette.length < _paletteCells) return null;
  HSLColor? best;
  var bestScore = 0.0;
  for (final cell in palette) {
    final hsl = HSLColor.fromColor(cell);
    if (hsl.saturation < _minAccentSaturation ||
        hsl.lightness < _minAccentLightness ||
        hsl.lightness > _maxAccentLightness) {
      continue;
    }
    // Vivid, mid-toned cells win: a dark or pastel cell is a weak seed
    // for an accent even when it is the most saturated one.
    final score =
        hsl.saturation *
        (1 - (hsl.lightness - _idealAccentLightness).abs() * _lightnessPenalty);
    if (score > bestScore) {
      bestScore = score;
      best = hsl;
    }
  }
  if (best == null) return null;

  return best
      .withHue((best.hue + _accentHueShift) % _degreesInTurn)
      .withSaturation(_accentSaturation)
      .withLightness(_accentLightness)
      .toColor();
}

/// Saturation the accent's own roles share, and the more neutral one its
/// container step takes, plus the lightness of each role, darkest first.
const double _roleSaturation = 0.45;
const double _containerSaturation = 0.28;
const double _onPrimaryLightness = 0.12;
const double _primaryContainerLightness = 0.24;
const double _onPrimaryContainerLightness = 0.92;
const double _secondaryContainerLightness = 0.28;
const double _onSecondaryContainerLightness = 0.9;

/// Turns [base] into a scheme whose accent roles are the cover accent,
/// keeping every surface and text tier the app resolved from the user's
/// theme: a page tints its controls with the artwork, it does not change
/// mood on every song change.
ColorScheme coverAccentScheme(ColorScheme base, Color accent) {
  final hsl = HSLColor.fromColor(accent);
  Color tone(double saturation, double lightness) =>
      hsl.withSaturation(saturation).withLightness(lightness).toColor();

  return base.copyWith(
    primary: accent,
    onPrimary: tone(_roleSaturation, _onPrimaryLightness),
    primaryContainer: tone(_roleSaturation, _primaryContainerLightness),
    onPrimaryContainer: tone(_roleSaturation, _onPrimaryContainerLightness),
    // The tonal pill (Play/Shuffle, the Sort chip) is the accent's
    // container step, so it has to move with the accent too.
    secondaryContainer: tone(
      _containerSaturation,
      _secondaryContainerLightness,
    ),
    onSecondaryContainer: tone(
      _roleSaturation,
      _onSecondaryContainerLightness,
    ),
  );
}

/// Scopes the cover accent to the content of one page.
///
/// Album and playlist pages and Now Playing sit under this: their pills,
/// chips, like state and sliders take the artwork's hue, while the mini
/// player, the navigation and every other page keep the scheme's accent —
/// two accents on one screen would read as a bug. High contrast skips it
/// for the same reason the wash does: separation must not depend on
/// artwork luminance. The accent crossfades when the artwork changes,
/// over the wash's own [PaletteBackdrop.paletteWash].
class CoverAccent extends StatelessWidget {
  /// Wraps [child] in the accent [palette] yields, when there is one.
  const CoverAccent({super.key, required this.palette, required this.child});

  /// 5x5 cover palette, as `coverBands` computes it.
  final List<Color>? palette;

  /// The subtree that wears the accent.
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (highContrastOf(context)) return child;
    final accent = coverAccent(palette);
    if (accent == null) return child;

    return SchemeFade(
      scheme: coverAccentScheme(Theme.of(context).colorScheme, accent),
      duration: motionDuration(context, PaletteBackdrop.paletteWash),
      child: child,
    );
  }
}

/// How many distinct schemes a [SchemeFade] steps through.
///
/// Ten steps over half a second read as a crossfade; sixty do not read any
/// better, and each one hands a new [ColorScheme] to every descendant that
/// reads the theme. On an album page that is each visible track row, so the
/// difference is ~36 rebuilds of the whole page against 10.
const int schemeFadeSteps = 10;

/// Crossfades the scheme its subtree wears.
///
/// The first build applies [scheme] as it stands — an accent belongs to the
/// artwork already on screen, so there is nothing to fade from — and a
/// change animates over [duration] from wherever the last fade had got to,
/// so an interrupted one carries on instead of snapping back.
///
/// The fade is quantised: [schemeFadeSteps] distinct schemes exist for any
/// transition, so a `Theme.of` dependant rebuilds a handful of times rather
/// than once per frame. Roles lerp in sRGB, which is what a page accent
/// changing hue looks like anyway (a slightly duller midpoint than deriving
/// each role from a lerped accent, and two orders of magnitude cheaper: the
/// HSL conversions in [coverAccentScheme] run once per build instead of per
/// frame).
class SchemeFade extends StatefulWidget {
  /// Wraps [child] in a theme that steps from the scheme in force to
  /// [scheme] over [duration].
  const SchemeFade({
    super.key,
    required this.scheme,
    required this.duration,
    required this.child,
  });

  /// The scheme the subtree should wear once the fade settles.
  final ColorScheme scheme;

  /// How long a change takes. [Duration.zero] cuts, as reduced motion asks.
  final Duration duration;

  /// Passed through untouched: only descendants that read the scheme
  /// rebuild with the accent.
  final Widget child;

  @override
  State<SchemeFade> createState() => _SchemeFadeState();
}

class _SchemeFadeState extends State<SchemeFade>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(vsync: this);

  /// The schemes the fade travels between, and the step it has reached.
  late ColorScheme _from = widget.scheme;
  late ColorScheme _to = widget.scheme;
  int _step = schemeFadeSteps;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onTick);
  }

  void _onTick() {
    final step = (_controller.value * schemeFadeSteps).round();
    if (step != _step && mounted) setState(() => _step = step);
  }

  ColorScheme _at(int step) =>
      ColorScheme.lerp(_from, _to, step / schemeFadeSteps);

  @override
  void didUpdateWidget(SchemeFade oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.scheme == oldWidget.scheme) return;
    _from = _at(_step);
    _to = widget.scheme;
    if (widget.duration <= Duration.zero) {
      _controller.stop();
      _step = schemeFadeSteps;

      return;
    }
    _step = 0;
    _controller
      ..duration = widget.duration
      ..forward(from: 0);
  }

  @override
  Widget build(BuildContext context) => Theme(
    data: Theme.of(context).copyWith(colorScheme: _at(_step)),
    child: widget.child,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }
}

/// A [CoverAccent] that also requests its own palette, the way
/// [ArtworkBackdrop] requests its wash: [paletteFor] reads the computed
/// cache, [ensurePalette] computes it on a miss, and [tick] notifies when a
/// palette lands so the page's accent crossfades in.
///
/// Artist pages use it with their hero banner, so the pills, See all and
/// the playing row take the artist's own colour instead of the theme's.
class ArtworkAccent extends StatefulWidget {
  /// Tints the controls under it with [artUrl]'s palette, fetched through
  /// [paletteFor] and [ensurePalette].
  const ArtworkAccent({
    super.key,
    required this.artUrl,
    required this.paletteFor,
    required this.ensurePalette,
    required this.child,
    this.tick,
  });

  /// Artwork whose palette should tint the page's controls.
  final String? artUrl;

  /// Cache read: the computed palette for [artUrl], or null.
  final List<Color>? Function(String? url) paletteFor;

  /// Computes and caches the palette for [artUrl] when missing.
  final Future<List<Color>?> Function(String? url) ensurePalette;

  /// Bumped when any palette is computed; drives the accent rebuild.
  final Listenable? tick;

  /// The subtree that wears the accent.
  final Widget child;

  @override
  State<ArtworkAccent> createState() => _ArtworkAccentState();
}

class _ArtworkAccentState extends State<ArtworkAccent> {
  String? _requestedUrl;

  void _requestPalette() {
    final url = widget.artUrl;
    if (url == null || url.isEmpty || url == _requestedUrl) return;
    _requestedUrl = url;
    if (widget.paletteFor(url) == null) {
      unawaited(widget.ensurePalette(url));
    }
  }

  Widget _accented() => CoverAccent(
    palette: widget.paletteFor(widget.artUrl),
    child: widget.child,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _requestPalette();
  }

  @override
  void didUpdateWidget(ArtworkAccent oldWidget) {
    super.didUpdateWidget(oldWidget);
    _requestPalette();
  }

  @override
  Widget build(BuildContext context) {
    final tick = widget.tick;
    if (tick == null) return _accented();

    return ListenableBuilder(
      listenable: tick,
      builder: (context, _) => _accented(),
    );
  }
}

/// Backdrop built from a cover-art [palette] (5x5 grid
/// from `coverBands`, row-major TL→BR). Renders a plain
/// surface color when no palette is available yet.
class PaletteBackdrop extends StatelessWidget {
  /// Creates the wash; [palette] is a 5x5 cover grid, row-major.
  const PaletteBackdrop({super.key, required this.palette});

  /// One-shot crossfade length when the palette changes
  /// (track switch, artwork load). Kept short so the
  /// wash reads as a smooth transition without dragging.
  static const paletteWash = Duration(milliseconds: 600);

  /// The cover's palette, in row-major order from top left.
  final List<Color> palette;

  @override
  Widget build(BuildContext context) {
    final backdrop = Theme.of(context).colorScheme.surface;
    // High contrast drops the cover-tinted wash for a solid
    // surface: text separation must never depend on artwork
    // luminance. The select rebuilds the backdrop when the
    // setting flips, swapping gradient and solid live.
    if (highContrastOf(context) || palette.length < _paletteCells) {
      return ColoredBox(color: backdrop);
    }
    final gradient = _gradient(palette, backdrop);

    // Begin == end on the first build (no visible animation),
    // so the gradient is shown immediately; on a palette
    // change TweenAnimationBuilder crossfades from the
    // currently displayed gradient to the new one.
    return TweenAnimationBuilder<Decoration?>(
      duration: motionDuration(context, paletteWash),
      tween: DecorationTween(
        begin: BoxDecoration(gradient: gradient),
        end: BoxDecoration(gradient: gradient),
      ),
      builder: (context, decoration, child) =>
          DecoratedBox(decoration: decoration ?? const BoxDecoration()),
    );
  }
}

/// A [PaletteBackdrop] that also requests its own palette: [paletteFor]
/// reads the computed cache, [ensurePalette] computes it on a miss, and
/// [tick] notifies when a palette lands so the wash repaints. Keeping the
/// request next to the render site — instead of relying on a panel's
/// mount-time trigger — makes the wash follow the artwork URL even when
/// it changes after the panel mounted (track paging, late-arriving track
/// covers), so the gradient doesn't collapse to a solid background once
/// loading finishes.
class ArtworkBackdrop extends StatefulWidget {
  /// Washes the background behind it with [artUrl]'s palette, asking for
  /// it through [ensurePalette] when the cache has none.
  const ArtworkBackdrop({
    super.key,
    required this.artUrl,
    required this.paletteFor,
    required this.ensurePalette,
    this.tick,
  });

  /// Cover whose palette should wash the background.
  final String? artUrl;

  /// Cache read: the computed palette for [artUrl], or null.
  final List<Color>? Function(String? url) paletteFor;

  /// Computes and caches the palette for [artUrl] when missing.
  final Future<List<Color>?> Function(String? url) ensurePalette;

  /// Bumped when any palette is computed; drives the repaint.
  final Listenable? tick;

  @override
  State<ArtworkBackdrop> createState() => _ArtworkBackdropState();
}

class _ArtworkBackdropState extends State<ArtworkBackdrop> {
  String? _requestedUrl;

  void _requestPalette() {
    final url = widget.artUrl;
    if (url == null || url.isEmpty || url == _requestedUrl) return;
    _requestedUrl = url;
    if (widget.paletteFor(url) == null) {
      unawaited(widget.ensurePalette(url));
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _requestPalette();
  }

  @override
  void didUpdateWidget(ArtworkBackdrop oldWidget) {
    super.didUpdateWidget(oldWidget);
    _requestPalette();
  }

  @override
  Widget build(BuildContext context) {
    final tick = widget.tick;
    if (tick == null) {
      return PaletteBackdrop(
        palette: widget.paletteFor(widget.artUrl) ?? const <Color>[],
      );
    }

    return ListenableBuilder(
      listenable: tick,
      builder: (context, _) => PaletteBackdrop(
        palette: widget.paletteFor(widget.artUrl) ?? const <Color>[],
      ),
    );
  }
}

/// How strongly the top row of the grid is washed, and how much more each
/// row below it is: the wash ramps toward the bottom, where captions and the
/// transport sit.
const double _washTopStrength = 0.08;
const double _washStrengthStep = 0.14;

/// Index of the last row of the grid, which the ramp is divided by so the
/// bottom row lands at full strength.
const _lastRowIndex = _gridColumns - 1;

/// One gradient stop per row of the grid, averaged across
/// the columns, so the gradient follows the cover's
/// vertical color flow. The wash ramps toward the bottom,
/// where captions and the transport sit.
LinearGradient _gradient(List<Color> palette, Color backdrop) {
  final stops = <Color>[];
  for (var row = 0; row < _gridColumns; row++) {
    var red = 0;
    var green = 0;
    var blue = 0;
    for (var col = 0; col < _gridColumns; col++) {
      final cell = palette[row * _gridColumns + col];
      red += (cell.r * _channelMax).round();
      green += (cell.g * _channelMax).round();
      blue += (cell.b * _channelMax).round();
    }
    final avg = tameWashTint(
      Color.fromRGBO(
        red ~/ _gridColumns,
        green ~/ _gridColumns,
        blue ~/ _gridColumns,
        1,
      ),
    );
    stops.add(
      washStop(
        avg,
        _washTopStrength + _washStrengthStep * row / _lastRowIndex,
        backdrop,
      ),
    );
  }

  return LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: stops,
  );
}
