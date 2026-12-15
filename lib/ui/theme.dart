// Material 3 theme.
//
// Only the dark scheme is applied; the light scheme is defined but unused.

import 'package:m3e_core/m3e_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/sys/platform_features.dart'
    show currentPlatform, menusOpenOnHold;
import 'package:nixietube/ui/widgets/page_swap.dart'
    show NixiePageTransitionsBuilder;
import 'package:skeletonizer/skeletonizer.dart';

/// Shared outer padding applied by every top-level screen.
const double screenPadding = 20.0;

/// Outer padding for a phone: a 6-inch screen cannot spare the desktop
/// inset on both sides, so the gutter narrows while the content keeps the
/// same left edge on both layouts.
const double compactScreenPadding = 12.0;

/// The horizontal gutter for the current layout.
double screenGutterOf(BuildContext context) =>
    isCompactLayout(context) ? compactScreenPadding : screenPadding;

/// Horizontal gutter for the artist detail page: a fixed inset on
/// both sides instead of a centering formula, so the hero text, rows
/// and rails all share one left edge.
const double gutter = 32.0;

/// A text style the theme is expected to carry, loud when it does not.
///
/// Material fills in every role, so a missing one means the theme was
/// built incompletely: setting a hero title in the wrong voice — or in
/// no voice at all — hides that, while failing names it.
TextStyle _requiredStyle(TextStyle? style) {
  if (style == null) throw StateError('the app theme is missing a text style');

  return style;
}

/// Title style for artist names on the detail page: a slightly wider,
/// rounded cut of Google Sans Flex. Defined once so other title
/// surfaces can reuse the same axis settings.
TextStyle artistTitleStyle(BuildContext context) =>
    _requiredStyle(Theme.of(context).textTheme.displayMedium).copyWith(
      fontVariations: const [
        FontVariation('wght', 700),
        FontVariation('opsz', 28),
        FontVariation('ROND', 60),
        FontVariation('wdth', 112.5),
      ],
    );

/// Line height of a hero title, so the two-line Now Playing title and the
/// playlist name that copies it sit on the same rhythm.
const double _heroTitleLineHeight = 1.15;

/// The size [artistTitleStyle] falls back to when the theme carries none,
/// which every Material theme does.
const double _fallbackArtistTitleSize = 45.0;

/// One line of [artistTitleStyle], which is the height an artist's wordmark
/// takes when it stands in for the name: the hero row keeps its sightline
/// instead of growing around a logo.
double artistTitleHeight(BuildContext context) =>
    (artistTitleStyle(context).fontSize ?? _fallbackArtistTitleSize) *
    _heroTitleLineHeight;

/// The Now Playing title's size and tracking: big enough to anchor the left
/// column above the lyric line it sits beside, tighter than the type scale's
/// default so a long title still fits one line.
const double _nowPlayingTitleSize = 23.0;
const double _nowPlayingTitleTracking = -0.15;

/// The style a hero title is set in: the Now Playing track title's own
/// weight and width (a wide, rounded cut of Google Sans Flex), which an
/// album's or a playlist's name copies so both surfaces read as one voice.
TextStyle nowPlayingTitleStyle(BuildContext context) =>
    _requiredStyle(Theme.of(context).textTheme.headlineLarge).copyWith(
      fontSize: _nowPlayingTitleSize,
      fontWeight: FontWeight.w600,
      letterSpacing: _nowPlayingTitleTracking,
      height: _heroTitleLineHeight,
      color: Theme.of(context).colorScheme.onSurface,
      fontVariations: const [
        FontVariation('ROND', 50),
        FontVariation('wdth', 105),
      ],
    );

/// Small spacing scale used inside detail/panel layouts.
const double spaceXs = 4.0;

/// The second step of the scale: 8 logical pixels.
const double spaceSm = 8.0;

/// The third step of the scale: 16 logical pixels.
const double spaceMd = 16.0;

/// The fourth step of the scale: 24 logical pixels.
const double spaceLg = 24.0;

/// The widest step of the scale: 32 logical pixels.
const double spaceXl = 32.0;

/// Even vertical spacing between home sections.
const double homeSectionSpacing = 28.0;

/// Vertical spacing between home sections on a phone, where the screen is
/// shorter and rows sit closer together.
const double compactHomeSectionSpacing = 24.0;

/// The vertical spacing between home sections for the current layout.
double homeSectionSpacingOf(BuildContext context) =>
    isCompactLayout(context) ? compactHomeSectionSpacing : homeSectionSpacing;

/// Type a section heading falls back to when the theme carries no
/// `titleLarge`: one line of it is what sets a heading's height.
const double _fallbackHeadingFontSize = 22.0;
const double _fallbackHeadingLineHeight = 1.3;

/// Height of a section heading row: exactly one line of the section
/// title, not the tallest control beside it.
///
/// Every heading (home rails, the personal block, the artist page rails)
/// is this tall, so a trailing button or scroll arrow can never make one
/// section's header taller than the next one's and shift the rhythm of
/// the feed.
double sectionHeadingHeight(ThemeData theme) {
  final style = theme.textTheme.titleLarge;
  final size = style?.fontSize ?? _fallbackHeadingFontSize;

  return size * (style?.height ?? _fallbackHeadingLineHeight);
}

/// Space a section heading leaves between itself and the rail or list
/// under it.
const double sectionHeaderGap = 8.0;

/// Heading row height for the rails, which carry scroll arrows: the
/// arrow buttons keep their 48dp touch targets, so their header is a
/// row tall rather than a line of text.
const double railHeadingHeight = 48.0;

/// The three tones the skeleton shimmer interpolates between: the bone,
/// a shoulder either side of the crest, and the crest itself.
const _skeletonBone = Color(0xFF2C2C2E);
const _skeletonShoulder = Color(0xFF36363A);
const _skeletonCrest = Color(0xFF434348);

/// The loading shimmer, shared by every skeleton scope in the app (home
/// feed, artwork tiles, rows, lyrics).
///
/// The package default is a narrow highlight skewed to one side of the
/// gradient with a long flat tail, which reads as a bright line crossing
/// the bones; its dark-mode default is nearly invisible on this theme.
/// This one is a wide, symmetric bell — flat bone in the outer sixth at
/// each edge, a ramp across the middle 0.64 of the width — so the light
/// rolls over the layout like a wave rather than slicing through it, and
/// it crests a shade dimmer so bones brighten without flashing.
///
/// Each bone paints its own gradient, so the sweep runs from -1 to 1
/// width instead of the default -0.5 to 1.5: at both ends the band sits
/// entirely outside the bone, which is what keeps the light entering from
/// the edge — with the package's bounds a third of every tile is already
/// lit on the first frame and the wrap re-lights it mid-tile, so the
/// shimmer appeared to start inside the cards.
///
/// [reduced] swaps the movement for a static solid bone: the placeholders
/// stay, the animation goes.
PaintingEffect skeletonEffect({bool reduced = false}) => reduced
    ? const SolidColorEffect(color: _skeletonBone)
    : const ShimmerEffect.raw(
        colors: [
          _skeletonBone,
          _skeletonShoulder,
          _skeletonCrest,
          _skeletonShoulder,
          _skeletonBone,
        ],
        stops: [0.16, 0.35, 0.5, 0.65, 0.84],
        lowerBound: -1.0,
        upperBound: 1.0,
        duration: Duration(milliseconds: 1800),
      );

/// Material 3 Expressive corner scale (10 steps, dp). The three newest
/// steps (largeIncreased, extraLargeIncreased, extraExtraLarge) serve
/// the larger components (FAB menu, toolbars, expressive buttons).
class ExpressiveCorners {
  const ExpressiveCorners._();

  /// Perfectly square: 0dp.
  static const double none = 0.0;

  /// Extra small: 4dp.
  static const double extraSmall = 4.0;

  /// Small: 8dp.
  static const double small = 8.0;

  /// Medium: 12dp.
  static const double medium = 12.0;

  /// Large: 16dp.
  static const double large = 16.0;

  /// Large increased: 20dp.
  static const double largeIncreased = 20.0;

  /// Extra large: 28dp.
  static const double extraLarge = 28.0;

  /// Extra large increased: 32dp.
  static const double extraLargeIncreased = 32.0;

  /// Extra extra large: 48dp.
  static const double extraExtraLarge = 48.0;
}

/// Default corner radius for cards and artwork tiles (Expressive medium).
const double cardRadius = ExpressiveCorners.medium;

/// Smaller corner radius for list-row artwork thumbnails (Expressive small).
const double rowArtRadius = ExpressiveCorners.small;

/// Large corner radius for the player bar and Now Playing artwork
/// (Expressive large increased).
const double playerRadius = ExpressiveCorners.largeIncreased;

/// Bottom scroll clearance so list ends clear the player bar, which sits
/// over the bottom of full-height content.
const double playerBarClearance = 150.0;

/// The margin a suspended snackbar keeps from the window's sides.
const double snackBarEdge = 16.0;

/// Content height of the mobile bottom navigation bar, above the bottom
/// view inset. Compact enough that the bar plus the gesture area stay
/// close to the system navigation height.
const double mobileNavHeight = 64.0;

/// Height of the compact mobile mini player bar, including its margins
/// (8dp all round) and the progress line. The navigation bar sits
/// directly below it.
const double mobilePlayerBarHeight = 73.0;

/// Width below which the layout is a phone's: bottom navigation instead of
/// the desktop rail.
const _compactLayoutBreakpoint = 600;

/// Narrow (phone) layout: bottom navigation instead of the desktop rail.
bool isCompactLayout(BuildContext context) =>
    MediaQuery.sizeOf(context).width < _compactLayoutBreakpoint;

/// Whether a row's menu opens from a press-and-hold here.
///
/// The width picks the shape; the host picks what works. A phone has no
/// hover to reveal a ⋮ button and no right-click, so its rows keep the
/// hold at any width — including the wide layout a tablet or a sideways
/// phone gets — while a narrow window has it everywhere.
bool holdOpensMenu(BuildContext context) =>
    menusOpenOnHold(currentPlatform(), compact: isCompactLayout(context));

/// Width from which a window has room to set the artist bio beside the top
/// songs rather than stacking it under them.
const _wideLayoutBreakpoint = 900;

/// Wide window: room to set the artist bio beside the top songs rather
/// than stacking it under them.
bool isWideLayout(BuildContext context) =>
    MediaQuery.sizeOf(context).width >= _wideLayoutBreakpoint;

const _ytmRed = Color(0xFFFF0000);

/// Default custom seed (YTM red): the custom source with this
/// seed resolves to null, keeping the hand-tuned scheme below
/// exactly.
const int defaultSeedColor = 0xffff0000;

/// Seed/override swatch presets (opaque ARGB).
const List<int> themeColorPresets = <int>[
  0xffff0000, // YTM red (default)
  0xffff6d00, // orange
  0xffffb300, // amber
  0xff4caf50, // green
  0xff009688, // teal
  0xff00bcd4, // cyan
  0xff2196f3, // blue
  0xff7c4dff, // violet
  0xffe91e63, // pink
  0xff9e9e9e, // grey
];

/// A named surface preset: a neutral or low-chroma dark, never an accent.
///
/// The accent presets are unusable as a page colour — a saturated red behind
/// body text leaves it unreadable — so the surface role gets its own curated
/// set instead of the shared strip.
typedef SurfacePreset = ({String name, int argb});

/// The surface role's curated presets (opaque ARGB), tuned for the dark
/// scheme: near-black through tinted charcoals, all within a couple of
/// lightness steps of the built-in `#131314`.
const List<SurfacePreset> themeSurfacePresets = <SurfacePreset>[
  (name: 'OLED black', argb: 0xff0b0a0c),
  (name: 'Warm mauve', argb: 0xff161215),
  (name: 'Charcoal', argb: 0xff141416),
  (name: 'Graphite', argb: 0xff1a1a1d),
  (name: 'Slate blue', argb: 0xff10141a),
  (name: 'Deep forest', argb: 0xff101613),
  (name: 'Espresso', argb: 0xff171210),
  (name: 'Indigo night', argb: 0xff13111b),
];

/// The luminance offset WCAG's contrast formula adds to both sides, so two
/// identical blacks do not divide by zero.
const double _contrastOffset = 0.05;

/// Hex is base 16, and a code is either six digits (`RRGGBB`) or eight
/// (`AARRGGBB`).
const int _hexRadix = 16;
const int _rgbHexLength = 6;
const int _argbHexLength = 8;

/// The bits a six-digit code never carries, and the red/green/blue mask an
/// eight-digit one is shown without.
const int _opaqueAlpha = 0xff000000;
const int _rgbMask = 0xffffff;

/// WCAG 2.1 contrast ratio between two opaque colours: 1.0 for the same
/// colour, 21.0 for black against white.
double contrastRatio(Color a, Color b) {
  final aL = a.computeLuminance();
  final bL = b.computeLuminance();
  final lighter = aL > bL ? aL : bL;
  final darker = aL > bL ? bL : aL;

  return (lighter + _contrastOffset) / (darker + _contrastOffset);
}

/// Parses `#RRGGBB` or `#AARRGGBB` (the `#` optional) into an ARGB value,
/// or null when [text] is not a colour. A six-digit code is taken as opaque.
int? parseHexColor(String text) {
  final digits = text.trim().replaceFirst('#', '');
  if (digits.length != _rgbHexLength && digits.length != _argbHexLength) {
    return null;
  }
  final value = int.tryParse(digits, radix: _hexRadix);
  if (value == null) return null;

  return digits.length == _rgbHexLength ? _opaqueAlpha | value : value;
}

/// [argb] as the `#RRGGBB` a person types. The alpha channel is left out:
/// every theme pick is opaque, and the extra pair only makes the code longer.
String formatHexColor(int argb) =>
    '#${(argb & _rgbMask).toRadixString(_hexRadix).padLeft(_rgbHexLength, '0').toUpperCase()}';

/// Theme color source (mirrors `SysConfig.themeSource`).
enum ThemeSource {
  /// Desktop accent via dynamic_color (falls back to built-in
  /// when the platform reports none).
  system,

  /// Seed-generated scheme.
  custom;

  /// Unknown keys fall back to custom so the app keeps its
  /// YTM-red look instead of surprising with system colors.
  static ThemeSource fromKey(String key) =>
      key == system.name ? system : custom;
}

const _defaultScheme = ColorScheme(
  brightness: Brightness.dark,
  primary: Color(0xFFFFB3B3),
  onPrimary: Color(0xFF680003),
  primaryContainer: Color(0xFF5C0E0E),
  onPrimaryContainer: Color(0xFFFFDAD4),
  secondary: Color(0xFFE7BDB7),
  onSecondary: Color(0xFF4A2C28),
  tertiary: Color(0xFFE7BDB7),
  onTertiary: Color(0xFF4A2C28),
  error: Color(0xFFFFB4AB),
  onError: Color(0xFF690005),
  surface: Color(0xFF131314),
  onSurface: Color(0xFFF5F0EE),
  surfaceContainerHighest: Color(0xFF28282A),
  surfaceContainerHigh: Color(0xFF28282A),
  surfaceContainer: Color(0xFF1E1E20),
  onSurfaceVariant: Color(0xFFD8CFCB),
  outline: Color(0xFF534341),
  outlineVariant: Color(0xFF3A3231),
);

// Accessibility high contrast: brighter text and borders plus
// more distinct surface tiers, so separation and legibility
// survive low vision. The base surface stays put — only the
// luminance of the foreground and the container steps move.
// Applies to the built-in scheme only; dynamic and seeded
// schemes are contrast-safe by construction.
const _hcScheme = ColorScheme(
  brightness: Brightness.dark,
  primary: Color(0xFFFFC9C4),
  onPrimary: Color(0xFF680003),
  primaryContainer: Color(0xFF5C0E0E),
  onPrimaryContainer: Color(0xFFFFDAD4),
  secondary: Color(0xFFF0D5CF),
  onSecondary: Color(0xFF4A2C28),
  tertiary: Color(0xFFF0D5CF),
  onTertiary: Color(0xFF4A2C28),
  error: Color(0xFFFFC1B8),
  onError: Color(0xFF690005),
  surface: Color(0xFF131314),
  onSurface: Color(0xFFFFFFFF),
  surfaceContainerHighest: Color(0xFF3D3D40),
  surfaceContainerHigh: Color(0xFF303033),
  surfaceContainer: Color(0xFF232326),
  onSurfaceVariant: Color(0xFFF0EAE7),
  outline: Color(0xFF8A736F),
  outlineVariant: Color(0xFF5E524F),
);

/// The three letter-spacing steps the text roles are set to: the wide one
/// on section titles and body copy, the medium one on track-row titles, and
/// the tight one on every small label.
const double _wideLetterSpacing = 0.25;
const double _mediumLetterSpacing = 0.15;
const double _tightLetterSpacing = 0.1;

/// Builds the app [ThemeData]: the dynamic/system/custom scheme by
/// default, high-contrast palette when [highContrast], or [scheme]
/// verbatim when the caller already resolved one.
///
/// [snackBarBottomInset] is how far a suspended snackbar lifts off the
/// window's bottom edge. The shell passes the height of the furniture it
/// pins there (the player bar, plus the phone's navigation bar); the default
/// keeps only [snackBarEdge], which is what a test window with no bars wants.
ThemeData buildTheme({
  bool highContrast = false,
  ColorScheme? scheme,
  double snackBarBottomInset = snackBarEdge,
}) {
  final effective = scheme ?? (highContrast ? _hcScheme : _defaultScheme);
  final base = ThemeData(
    colorScheme: effective,
    scaffoldBackgroundColor: scheme == null
        ? const Color(0xFF0B0B0C)
        : effective.surface,
    useMaterial3: true,
    fontFamily: 'GoogleSansFlex',
    // Page motion. Phones keep the platform's own forward-and-backward
    // transition, which is what M3's transitions guidance asks for on both
    // Android and iOS: the system drives it, knows its gestures, and stays
    // current as the platform updates. Android's is the predictive-back
    // builder, whose ordinary push is M3's fade forwards; iOS and macOS keep
    // the framework's own Cupertino transition, which is what the default map
    // already answers for them. The desktop has no page transition of its
    // own, so its pages carry the app's own version of the same pattern,
    // chosen per route by the relationship the page has with the one it
    // covers.
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.android: PredictiveBackPageTransitionsBuilder(),
        TargetPlatform.linux: NixiePageTransitionsBuilder(),
        TargetPlatform.windows: NixiePageTransitionsBuilder(),
        TargetPlatform.fuchsia: NixiePageTransitionsBuilder(),
      },
    ),
  );

  return base.copyWith(
    // Snackbars in the M3 Expressive suspended form: a rounded bar floating
    // above the bottom edge instead of the full-width slab attached to it,
    // with the close affordance the guidelines pair with a bar that can wait
    // for the user. `persist` is per bar (it is not a theme field) — an
    // action no longer pins one by default, see `_ErrorWatcher`. The shell
    // passes the clearance under the bar, so it sits above the player bar
    // rather than over its controls.
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(16)),
      ),
      insetPadding: EdgeInsets.fromLTRB(
        snackBarEdge,
        0,
        snackBarEdge,
        snackBarBottomInset,
      ),
      showCloseIcon: true,
      elevation: 3,
    ),
    // De-bolded hierarchy: nothing above w500 anywhere. Emphasis
    // comes from size, spacing and color instead — heavy weights
    // clump together, especially on dark backgrounds. (A `wdth`
    // axis would be the expressive alternative, but google_fonts
    // serves Google Sans Flex as static per-weight cuts, so extra
    // width variations would be silently ignored.)
    textTheme: base.textTheme.emphasized.copyWith(
      // Overrides for the app's specific hierarchy:
      // Now Playing track title — presence via size, not weight.
      headlineMedium: base.textTheme.headlineMedium?.copyWith(
        fontFamily: 'GoogleSansFlex',
        fontWeight: FontWeight.w500,
        fontVariations: const [
          FontVariation('wght', 500),
          FontVariation('opsz', 28),
          FontVariation('ROND', 50),
        ],
      ),
      // Shelf / section titles — light enough to not shout.
      titleLarge: base.textTheme.titleLarge?.copyWith(
        fontFamily: 'GoogleSansFlex',
        fontWeight: FontWeight.w500,
        letterSpacing: _wideLetterSpacing,
        fontVariations: const [
          FontVariation('wght', 500),
          FontVariation('opsz', 22),
          FontVariation('ROND', 50),
        ],
      ),
      // Track row titles — regular weight, clean.
      titleMedium: base.textTheme.titleMedium?.copyWith(
        fontFamily: 'GoogleSansFlex',
        fontWeight: FontWeight.w400,
        letterSpacing: _mediumLetterSpacing,
        fontVariations: const [
          FontVariation('wght', 400),
          FontVariation('opsz', 16),
          FontVariation('ROND', 50),
        ],
      ),
      // Small titles — medium, aired out with spacing.
      titleSmall: base.textTheme.titleSmall?.copyWith(
        fontFamily: 'GoogleSansFlex',
        fontWeight: FontWeight.w500,
        letterSpacing: _tightLetterSpacing,
        fontVariations: const [
          FontVariation('wght', 500),
          FontVariation('opsz', 14),
          FontVariation('ROND', 50),
        ],
      ),
      // Body text — regular weight for readability.
      bodyLarge: base.textTheme.bodyLarge?.copyWith(
        fontWeight: FontWeight.w400,
        letterSpacing: _wideLetterSpacing,
        fontVariations: const [
          FontVariation('wght', 400),
          FontVariation('opsz', 16),
        ],
      ),
      bodyMedium: base.textTheme.bodyMedium?.copyWith(
        fontWeight: FontWeight.w400,
        letterSpacing: _wideLetterSpacing,
        fontVariations: const [
          FontVariation('wght', 400),
          FontVariation('opsz', 14),
        ],
      ),
      bodySmall: base.textTheme.bodySmall?.copyWith(
        fontWeight: FontWeight.w400,
        letterSpacing: _tightLetterSpacing,
        fontVariations: const [
          FontVariation('wght', 400),
          FontVariation('opsz', 12),
        ],
      ),
      // Buttons, chips, badges — medium with native spacing.
      labelLarge: base.textTheme.labelLarge?.copyWith(
        fontWeight: FontWeight.w500,
        letterSpacing: _tightLetterSpacing,
        fontVariations: const [
          FontVariation('wght', 500),
          FontVariation('opsz', 14),
        ],
      ),
      labelMedium: base.textTheme.labelMedium?.copyWith(
        fontWeight: FontWeight.w500,
        letterSpacing: _tightLetterSpacing,
        fontVariations: const [
          FontVariation('wght', 500),
          FontVariation('opsz', 12),
        ],
      ),
      labelSmall: base.textTheme.labelSmall?.copyWith(
        fontWeight: FontWeight.w500,
        letterSpacing: _tightLetterSpacing,
        fontVariations: const [
          FontVariation('wght', 500),
          FontVariation('opsz', 11),
        ],
      ),
    ),
  );
}

/// Mask that keeps a platform accent's ARGB channels and drops the sign
/// extension a 64-bit read carries.
const _argbMask = 0xffffffff;

/// Resolves the effective dark scheme for the theme settings,
/// or null to keep the built-in hand-tuned scheme exactly:
/// system source without platform colors (live or remembered),
/// or custom source with the default seed and no manual overrides.
ColorScheme? resolveColorScheme({
  required ThemeSource source,
  required int seedColor,
  ColorScheme? systemDark,
  int? rememberedSystemPrimary,
  int? primaryOverride,
  int? secondaryOverride,
  int? tertiaryOverride,
  int? surfaceOverride,
}) {
  ColorScheme? base;
  if (source == ThemeSource.system && systemDark != null) {
    base = systemDark;
  } else if (source == ThemeSource.system && rememberedSystemPrimary != null) {
    // The platform fetch hasn't landed yet (cold start): seed from
    // the remembered accent so the first frame — and the tray icon
    // rendered from it — already follow the system color.
    base = ColorScheme.fromSeed(
      seedColor: Color(rememberedSystemPrimary & _argbMask),
      brightness: Brightness.dark,
    );
  } else if (source == ThemeSource.custom &&
      (seedColor & _argbMask) != defaultSeedColor) {
    base = ColorScheme.fromSeed(
      seedColor: Color(seedColor & _argbMask),
      brightness: Brightness.dark,
    );
  }
  if (base == null &&
      primaryOverride == null &&
      secondaryOverride == null &&
      tertiaryOverride == null &&
      surfaceOverride == null) {
    return null;
  }
  base ??= _defaultScheme;
  if (primaryOverride == null &&
      secondaryOverride == null &&
      tertiaryOverride == null &&
      surfaceOverride == null) {
    return base;
  }

  // Manual overrides apply as-is on top of either source.
  return base.copyWith(
    primary: primaryOverride == null ? null : Color(primaryOverride),
    secondary: secondaryOverride == null ? null : Color(secondaryOverride),
    tertiary: tertiaryOverride == null ? null : Color(tertiaryOverride),
    surface: surfaceOverride == null ? null : Color(surfaceOverride),
  );
}

/// YTM red accent used sparingly (badges, active states).
Color get ytmRed => _ytmRed;

/// Shared toggle-button-group styling: each segment is individually
/// filled — secondary container unselected, primary selected — with
/// no surrounding outline. The `selected` widget state (added by the
/// group for checked buttons) drives both colors.
M3EToggleButtonDecoration toggleButtonGroupDecoration(ColorScheme scheme) {
  return M3EToggleButtonDecoration(
    backgroundColor: WidgetStateProperty.resolveWith(
      (states) => states.contains(WidgetState.selected)
          ? scheme.primary
          : scheme.secondaryContainer,
    ),
    foregroundColor: WidgetStateProperty.resolveWith(
      (states) => states.contains(WidgetState.selected)
          ? scheme.onPrimary
          : scheme.onSecondaryContainer,
    ),
  );
}
