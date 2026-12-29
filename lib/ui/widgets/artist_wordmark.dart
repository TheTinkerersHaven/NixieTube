// The artist's wordmark: the logo the metadata sources list for them,
// drawn where the hero title would be, and the name itself when there is no
// logo to draw.
//
// Only a cut-out is used. A logo that ships on a solid panel would paint
// its box over the banner, so [ArtworkStore.logoPng] answers empty for an
// image with no transparency to cut, and the name stays. The toggle in
// Settings → Appearance turns the whole thing off, name and all.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/artwork/artwork_store.dart';
import 'package:nixietube/sys/artist_logo.dart';
import 'package:nixietube/ui/a11y.dart';
import 'package:nixietube/ui/state/app_state_provider.dart';
import 'package:nixietube/ui/state/service_providers.dart';
import 'package:nixietube/ui/theme.dart';
import 'package:skeletonizer/skeletonizer.dart';

/// How long the hero takes to trade the name for the wordmark. Short: the
/// logo lands a beat after the page opens, and a page that reflows under
/// the eye reads as a glitch rather than as an arrival.
const _swapDuration = Duration(milliseconds: 220);

/// Room the wordmark gets, counted in lines of the artist title.
///
/// A logo is a mark, not a line of type: drawn one line tall, a near-square
/// one came out the size of an icon beside a 45 sp name. Two and a half
/// lines is past the room a wrapped name takes, which is what a square mark
/// needs to read as a logo rather than as an avatar — and it stops there
/// because a phone's hero is only ~260 dp tall and the row sits at its
/// bottom, with the back button above it.
const _wordmarkLines = 2.5;

/// Width the wordmark may run, in the same lines.
///
/// Without a ceiling a very wide mark ran the width of the hero and read as
/// a banner rather than as a title. Seven and a half lines is about what a
/// long artist name takes at this size, so a mark up to roughly 3:1 keeps
/// the full height and only the wider ones trade height for width.
const _wordmarkWidthLines = 7.5;

/// Luminance the page has to be under to count as a dark page, and the
/// luminance a monochrome mark has to be under (or over) to disappear into
/// it.
const _midLuminance = 0.5;
const _markDark = 0.35;
const _markLight = 0.65;

/// The artist's name, or their wordmark once one has been found.
///
/// The lookup runs while the name is already on screen — [ArtistLogoService]
/// for the addresses, then the shared [ArtworkStore] for the cut-out — so a
/// page opens with the name and only replaces it when there is something
/// better to show.
class ArtistWordmark extends ConsumerStatefulWidget {
  /// Creates the wordmark for [name].
  const ArtistWordmark({
    super.key,
    required this.name,
    required this.compact,
    this.loadWordmark,
  });

  /// The artist whose wordmark is wanted, as the page names them.
  final String name;

  /// True on a phone layout, where the name is centred and may wrap.
  final bool compact;

  /// Resolves the mark to draw, replacing the whole lookup; a test hands its
  /// own, so the widget can be driven without a network or a worker isolate.
  final Future<LogoCutout> Function(String name)? loadWordmark;

  @override
  ConsumerState<ArtistWordmark> createState() => _ArtistWordmarkState();
}

class _ArtistWordmarkState extends ConsumerState<ArtistWordmark> {
  Future<LogoCutout>? _future;

  /// Whether wordmarks are on, read without listening.
  ///
  /// `Provider.select` may only be called from `build`, which is where the
  /// dependency is taken; this read is what `didChangeDependencies` starts a
  /// lookup on, and the tree it leaves out answers "on" so a host that wires
  /// no settings still shows the logo.
  bool _configured() {
    try {
      return ref.read(appStateProvider.notifier).config.showArtistLogos;
    } on Object catch (_) {
      return true;
    }
  }

  /// Whether wordmarks are on, as `build` reads it: taking the dependency is
  /// what makes a flip in Settings rebuild the page.
  ///
  /// The filter that keeps a one-shade mark visible, or null when it reads on
  /// the page as it is.
  ///
  /// The identity row sits on the page's own surface at the bottom of the
  /// banner, so a white wordmark disappears in a light theme and a black one
  /// in a dark theme. A coloured mark is left alone: tinting it flat would
  /// throw away the colour that makes it a logo.
  static ColorFilter? _contrastFilter(LogoCutout cutout, ColorScheme scheme) {
    if (!cutout.monochrome) return null;
    final page = scheme.surface.computeLuminance();
    final vanishes =
        (page < _midLuminance && cutout.luminance < _markDark) ||
        (page >= _midLuminance && cutout.luminance > _markLight);
    if (!vanishes) return null;

    return ColorFilter.mode(scheme.onSurface, BlendMode.srcIn);
  }

  /// The mark for the artist: every address the sources know, tried in order,
  /// until one is a cut-out. Empty when none is.
  Future<LogoCutout> _load() async {
    final load = widget.loadWordmark;
    if (load != null) return load(widget.name);
    final ArtistLogoService logos;
    final state = ref.read(appStateProvider.notifier);
    try {
      logos = ref.read(artistLogoServiceProvider);
    } on Object catch (_) {
      return LogoCutout.none;
    }
    final candidates = await logos.candidates(widget.name);
    for (final candidate in candidates) {
      final cutout = await state.art.logoPng(candidate.url);
      if (cutout.isAvailable) return cutout;
    }

    return LogoCutout.none;
  }

  /// The plain name, exactly as the hero drew it before there were logos.
  Widget _name(BuildContext context) => Text(
    widget.name,
    key: const ValueKey('artist-name'),
    maxLines: widget.compact ? 2 : 1,
    overflow: TextOverflow.ellipsis,
    textAlign: widget.compact ? TextAlign.center : null,
    style: artistTitleStyle(context),
  );

  /// The logo, fitted inside [_wordmarkLines] lines of the title and
  /// [_wordmarkWidthLines] of them across: `BoxFit.contain` keeps its aspect
  /// ratio, so a wide wordmark runs across and a squarer one runs down, and
  /// a mark too wide for the ceiling loses height instead of growing into a
  /// banner.
  Widget _wordmark(BuildContext context, LogoCutout cutout) {
    final line = artistTitleHeight(context);
    final filter = _contrastFilter(cutout, Theme.of(context).colorScheme);
    Widget image = Image.memory(
      cutout.png,
      fit: BoxFit.contain,
      // stop putting this back to center and centerLeft!
      alignment: widget.compact ? Alignment.bottomCenter : Alignment.bottomLeft,
      filterQuality: FilterQuality.high,
      gaplessPlayback: true,
      semanticLabel: widget.name,
    );
    if (filter != null) {
      image = ColorFiltered(colorFilter: filter, child: image);
    }

    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: line * _wordmarkWidthLines),
      child: SizedBox(
        key: const ValueKey('artist-wordmark'),
        height: line * _wordmarkLines,
        width: double.infinity,
        child: image,
      ),
    );
  }

  bool _isSkeleton(BuildContext context) =>
      Skeletonizer.maybeOf(context)?.enabled ?? false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_isSkeleton(context)) return;
    if (_configured() && _future == null) _future = _load();
  }

  @override
  Widget build(BuildContext context) {
    // Skeleton placeholders carry dummy text ("Artist Name"), so never look
    // up a wordmark for them.
    if (_isSkeleton(context)) return _name(context);
    // Off is off: no swap, just the name.
    final enabled = ref.watch(
      configStateProvider.select((c) => c.showArtistLogos),
    );
    if (!enabled) return _name(context);
    final reduceMotion = reducedMotionOf(ref);
    final duration = reduceMotion ? Duration.zero : _swapDuration;

    return FutureBuilder<LogoCutout>(
      future: _future,
      builder: (context, snapshot) {
        final cutout = snapshot.data;
        final Widget child;
        if (cutout == null || !cutout.isAvailable) {
          child = _name(context);
        } else {
          child = _wordmark(context, cutout);
        }

        // The row grows or shrinks by however many lines the name took, so
        // the height change is animated with the swap rather than snapping
        // the content below it.
        return AnimatedSize(
          duration: duration,
          curve: Curves.easeOutCubic,
          alignment: widget.compact ? Alignment.topCenter : Alignment.topLeft,
          child: AnimatedSwitcher(duration: duration, child: child),
        );
      },
    );
  }
}
