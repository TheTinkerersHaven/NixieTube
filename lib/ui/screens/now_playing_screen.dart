// Full Now Playing view: tinted backdrop, cover, transport controls, and
// Up-next/Lyrics/Info tabs. Shows nothing when no track is loaded.

import 'dart:async';

import 'package:flutter/rendering.dart' show RenderProxyBox;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:m3e_core/m3e_core.dart';
import 'package:material_ui/material_ui.dart' hide RepeatMode;

import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/core/player/downloads.dart';
import 'package:nixietube/core/player/player_state.dart';
import 'package:nixietube/sys/haptics.dart';
import 'package:nixietube/ui/a11y.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/format.dart';
import 'package:nixietube/ui/motion.dart';
import 'package:nixietube/ui/screens/now_playing_desktop.dart';
import 'package:nixietube/ui/screens/now_playing_mobile.dart';
import 'package:nixietube/ui/state/app_state_provider.dart';
import 'package:nixietube/ui/state/player_providers.dart';
import 'package:nixietube/ui/theme.dart';
import 'package:nixietube/ui/widgets/app_message.dart';
import 'package:nixietube/ui/widgets/artwork_image.dart';
import 'package:nixietube/ui/widgets/haptic_dialog.dart';
import 'package:nixietube/ui/widgets/loading_placeholders.dart';
import 'package:nixietube/ui/widgets/lyrics_list.dart';
import 'package:nixietube/ui/widgets/lyrics_providers_dialog.dart';
import 'package:nixietube/ui/widgets/palette_backdrop.dart';
import 'package:nixietube/ui/widgets/player_bar.dart';
import 'package:nixietube/ui/widgets/seek_slider.dart';
import 'package:nixietube/ui/widgets/sleep_timer.dart';
import 'package:nixietube/ui/widgets/song_info.dart';
import 'package:nixietube/ui/widgets/track_row.dart';
import 'package:skeletonizer/skeletonizer.dart';

/// The Now Playing glass: a translucent white wash with a hairline edge,
/// worn over the cover-tinted backdrop instead of an opaque tonal fill.
///
/// The phone's action pills and the desktop header's controls share it, so
/// the two layouts read as one surface. A control layered inside the glass
/// (a button in the pill) is [nowPlayingGlassLayer].
Color nowPlayingGlass() => Colors.white.withValues(alpha: _glassFillAlpha);

/// The fill of a control layered inside [nowPlayingGlass].
Color nowPlayingGlassLayer() =>
    Colors.white.withValues(alpha: _glassLayerAlpha);

/// The hairline edge that makes the wash read as a pane.
BorderSide nowPlayingGlassEdge() =>
    BorderSide(color: Colors.white.withValues(alpha: _glassEdgeAlpha));

/// White over the artwork at these alphas: the wash of a glass control, the
/// layer a pressed control paints into it, and its hairline edge.
const double _glassFillAlpha = 0.08;
const double _glassLayerAlpha = 0.12;
const double _glassEdgeAlpha = 0.1;

/// The identity block under the Now Playing cover: the title's size lives in
/// [nowPlayingTitleStyle]; these are the two tiers below it, and the gaps
/// that keep the cover and the text reading as one unit, the title and its
/// artists sitting tightly together above the album's own line.
const double _artistLineSize = 15;
const double _artistLineOpacity = 0.8;
const double _releaseLineSize = 12.5;
const double _releaseLineOpacity = 0.72;
const double _albumIconOpacity = 0.65;
const double _coverToIdentityGap = 18;
const double _titleToArtistGap = 4;
const double _artistToAlbumGap = 7;
const double _albumLineIconSize = 13;
const double _albumLineIconGap = 5;
const double _creditDotGap = 6;
const double _releaseLineTracking = 0.0;

/// One line of text under the title: the artists' and the release's own
/// line heights.
const double _artistLineHeight = 1.25;
const double _releaseLineHeight = 1.2;

/// Width of the edge fade on a line that runs past its column.
const double _lineFadeWidth = 28;

/// Pace the identity line scrolls at while the pointer rests on it, in
/// pixels a second: slow enough to read the glyphs going by.
const double _lineScrollPxPerSecond = 48;

/// Floor for that travel, so even a small overflow is a visible move rather
/// than a jump.
const Duration _lineScrollMinDuration = Duration(milliseconds: 350);

/// How the line returns to its start once the pointer leaves: a short glide,
/// not the reading pace.
const Duration _lineReturnDuration = Duration(milliseconds: 220);

/// How long the scrolling line pauses at each end while the pointer rests on
/// it, so the first and last words can be read before it reverses.
const Duration _lineScrollEndPause = Duration(milliseconds: 800);

/// Share of the scroll duration spent easing in at the start and out at the
/// end; the middle stays linear.
const double _lineScrollRamp = 0.1;

/// A mostly linear curve with short quadratic ease-in and ease-out ramps at
/// both ends so the scroll starts and stops softly without dragging.
class _SoftLinearCurve extends Curve {
  const _SoftLinearCurve();

  @override
  double transformInternal(double t) {
    const r = _lineScrollRamp;
    if (t < r) return (t * t) / (2 * r * (1 - r));
    if (t <= 1 - r) return (t - r / 2) / (1 - r);
    final tail = 1 - t;

    return 1 - (tail * tail) / (2 * r * (1 - r));
  }
}

/// Under this many pixels from an end the line counts as there, so the fade
/// on that side is off.
const double _lineEndSlack = 0.5;

/// The most of a line one edge fade may cover: half, so the two fades of a
/// travelling line never meet.
const double _maxFadeShare = 0.5;

/// Full Now Playing view with cover, transport, and tabs.
class NowPlayingScreen extends ConsumerWidget {
  /// Builds the view, reading the track, its palette and the queue from the
  /// player provider (and the account/palette from the app state above).
  const NowPlayingScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final player = ref.watch(playerStateProvider);
    final track = player.current;
    if (track == null) return const SizedBox.shrink();
    final nowPlaying = ref.watch(
      nowPlayingUiStateProvider.select(
        (s) => (palette: s.coverPalette, full: s.lyricsFull),
      ),
    );
    final account = ref.watch(
      accountStateProvider.select(
        (s) =>
            (signedIn: s.account != null, libraryAvailable: s.libraryAvailable),
      ),
    );
    final palette = nowPlaying.palette;
    final full = nowPlaying.full;
    final signedIn = account.signedIn;
    final libraryAvailable = account.libraryAvailable;
    final hasQueue = player.queue.isNotEmpty;
    final sleepMode = player.sleepTimerMode;
    final sleepEndsAt = player.sleepTimerEndsAtMs;
    final backdrop = Theme.of(context).colorScheme.surface;
    if (full) {
      return CoverAccent(
        palette: palette,
        child: _FullscreenLyricsView(
          track: track,
          palette: palette,
          backdrop: backdrop,
        ),
      );
    }
    final compact = isCompactLayout(context);
    // The transport, chips, and slider take the cover's accent over the wash
    // derived from the same palette. The player bar and navigation sit
    // outside this, on the scheme's own accent.
    Widget page = Scaffold(
      backgroundColor: backdrop,
      body: Stack(
        fit: StackFit.expand,
        children: [
          // Own layer: the 600ms palette wash animation repaints here
          // without touching the cover and transport above it.
          RepaintBoundary(child: PaletteBackdrop(palette: palette)),
          // The backdrop still fills behind the bars; the transport and
          // tabs stay clear of the status bar and the gesture pill. A
          // desktop page pads its own rows so the dock can run full-bleed.
          Padding(
            padding: compact
                ? EdgeInsets.only(
                    left: screenPadding,
                    top: screenPadding + MediaQuery.viewPaddingOf(context).top,
                    right: screenPadding,
                    bottom:
                        screenPadding +
                        MediaQuery.viewPaddingOf(context).bottom,
                  )
                : EdgeInsets.only(
                    top: screenPadding + MediaQuery.viewPaddingOf(context).top,
                  ),
            child: compact
                ? NowPlayingMobile(
                    track: track,
                    signedIn: signedIn,
                    libraryAvailable: libraryAvailable,
                    hasQueue: hasQueue,
                    sleepMode: sleepMode,
                    sleepEndsAt: sleepEndsAt,
                  )
                : NowPlayingDesktop(
                    track: track,
                    signedIn: signedIn,
                    libraryAvailable: libraryAvailable,
                    hasQueue: hasQueue,
                    sleepMode: sleepMode,
                    sleepEndsAt: sleepEndsAt,
                  ),
          ),
        ],
      ),
    );

    if (!compact) {
      page = ClipRRect(child: page);
    }

    return CoverAccent(palette: palette, child: page);
  }
}

/// The desktop stage: the cover and track identity on the left, and the
/// selected pane — lyrics first — on the right.
///
/// The pane stages in after the overlay's slide, so the transition's first
/// frames only carry the cover and the dock.
class NowStage extends ConsumerStatefulWidget {
  /// Takes the track the stage identifies and the shared tab index it opens
  /// on.
  const NowStage({super.key, required this.track, required this.tab});

  /// The track whose cover and credits the left column shows.
  final Track track;

  /// The shared tab index (0 Up next, 1 Lyrics, 2 Info).
  final int tab;

  @override
  ConsumerState<NowStage> createState() => _NowStageState();
}

class _NowStageState extends ConsumerState<NowStage> {
  /// The lyrics list's scroll state, owned above the pane so switching to
  /// another tab (which unmounts the list) keeps the reader's place.
  final _LyricsScroll _lyrics = _LyricsScroll();

  @override
  void initState() {
    super.initState();
    _tab = widget.tab;
  }

  /// The tab last shown, so a switch knows which way along the strip it
  /// moved: the panes are laid out in strip order, and a lateral move that
  /// always travelled one way would read as a rewind half the time.
  int _tab = 0;
  bool _forward = true;

  @override
  void didUpdateWidget(NowStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.tab != _tab) {
      _forward = widget.tab > _tab;
      _tab = widget.tab;
    }
  }

  @override
  Widget build(BuildContext context) {
    final show = ref.watch(
      nowPlayingUiStateProvider.select((s) => s.nowReady && s.nowOpen),
    );

    return Center(
      child: ConstrainedBox(
        // Keeps the cover and lyrics visually connected on ultrawide monitors.
        constraints: const BoxConstraints(maxWidth: 1320),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(flex: 4, child: _StageIdentity(track: widget.track)),
            const SizedBox(width: 56),
            Expanded(
              flex: 5,
              child: show
                  ? MotionSwap(
                      // Three panes beside one another: peers, so the M3
                      // lateral pattern — the two slide in unison along X
                      // with no fade, which is what marks them as one set
                      // and hints the row itself can be swiped. The strip is
                      // the only way between them, and a cut made a change of
                      // plate read like the page had been redrawn.
                      pattern: MotionPattern.lateral,
                      // The direction follows the strip: moving right slides
                      // left, so the panes sit in the order the strip shows.
                      forward: _forward,
                      child: KeyedSubtree(
                        key: ValueKey(widget.tab),
                        child: switch (widget.tab) {
                          // The strip in the header is the only way between
                          // panes, so the lyrics list always follows
                          // playback.
                          1 => _DesktopLyricsPane(ctrl: _lyrics.ctrl),
                          2 => _InfoTab(theme: Theme.of(context)),
                          _ => const _UpNextTab(),
                        },
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    _lyrics.dispose();
    super.dispose();
  }
}

/// Desktop Lyrics pane: the synced lyrics, with their scroll edges softened
/// by a vertical gradient mask. The provider switch is in the header, beside
/// the fullscreen button.
///
/// The mask follows the scroll position: an edge only fades once there is
/// something scrolled past it. At the top of a song the first line sits at
/// the edge with nothing above it, and dimming it read as a rendering bug.
class _DesktopLyricsPane extends StatelessWidget {
  const _DesktopLyricsPane({required this.ctrl});

  final ScrollController ctrl;

  @override
  Widget build(BuildContext context) {
    // Rebuilds with the scroll: the mask's ends depend on where the list is.
    return ListenableBuilder(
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
      child: _LyricsBody(
        ctrl: ctrl,
        large: false,
        textAlign: TextAlign.start,
        animateInitialArrival: false,
      ),
    );
  }
}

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

/// Lyrics provider control: the provider that answered for this track,
/// beside a button that opens the priority sheet. Sits in the desktop
/// header and above the lyrics in the mobile sheet.
class LyricsProviderButton extends ConsumerWidget {
  /// Takes the app state the sheet reads and writes, and the height the host's
  /// control row locks its buttons to.
  const LyricsProviderButton({
    super.key,
    required this.state,
    this.height = 40,
    this.tonal = true,
  });

  /// The app state whose lyric provider the label names, and which the
  /// priority sheet edits.
  final AppState state;

  /// Height of the button's container. The desktop header locks every
  /// control to one height; the lyrics sheet lets it sit lighter.
  final double height;

  /// Whether the control wears its tonal pill. The desktop header wants one
  /// (it closes a row of filled circles); over the phone's lyrics the label
  /// alone is enough.
  final bool tonal;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = ref.watch(
      lyricsStateProvider.select((s) => s.lyricsProvider),
    );
    final scheme = Theme.of(context).colorScheme;

    return Tooltip(
      message: 'Lyrics providers',
      child: SizedBox(
        height: height,
        child: TextButton.icon(
          onPressed: () => showLyricsProvidersDialog(context, state: state),
          icon: const Icon(Icons.tune_rounded, size: 18),
          // A tonal pill rather than a bare label: borderless icon+text
          // floats unanchored beside the filled circles, and the header's
          // controls have to read as one set of buttons. The phone's sheet
          // asks for the bare label instead, with no pill around it.
          label: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 140),
            child: Text(
              provider?.label ?? 'Lyrics',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          style: TextButton.styleFrom(
            foregroundColor: scheme.onSurfaceVariant,
            backgroundColor: tonal ? nowPlayingGlass() : Colors.transparent,
            side: tonal ? nowPlayingGlassEdge() : BorderSide.none,
            padding: EdgeInsets.symmetric(horizontal: tonal ? 16 : 8),
            minimumSize: Size.zero,
            shape: const StadiumBorder(),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
        ),
      ),
    );
  }
}

/// The left column of the stage: the cover, then the title with the artist
/// and album on one line under it, locked to the cover's exact width.
class _StageIdentity extends ConsumerWidget {
  const _StageIdentity({required this.track});

  final Track track;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final track = this.track;
    final state = ref.read(appStateProvider.notifier);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final artistStyle = theme.textTheme.bodyMedium?.copyWith(
      fontSize: _artistLineSize,
      fontWeight: FontWeight.w400,
      height: _artistLineHeight,
      letterSpacing: 0,
      color: scheme.onSurface.withValues(alpha: _artistLineOpacity),
    );

    void openArtist(ArtistRef artist) {
      state.closeNow();
      unawaited(state.openArtist(artist, track));
    }

    void openAlbum() {
      state.closeNow();
      if (track.album case final album?) {
        unawaited(state.openAlbum(track, album));
      }
    }

    // Spaced by this padding alone, evenly on both sides: the links beside
    // it carry no horizontal padding of their own, which is what used to
    // put three times the gap before the dot as after it.
    Widget dot() => Padding(
      padding: const EdgeInsets.symmetric(horizontal: _creditDotGap),
      child: Text('·', style: artistStyle),
    );

    // Who made the song, and nothing else: the album used to trail the
    // credits after the same dot, where a name on a chip of its own read as
    // one more artist. It gets a line beneath them instead, in the smaller
    // body cut, so the hierarchy says which is which without a label.
    final credits = <Widget>[
      if (track.explicit)
        Padding(
          padding: const EdgeInsets.only(right: 6),
          child: Icon(Icons.explicit, size: 15, color: scheme.onSurfaceVariant),
        ),
      for (var i = 0; i < track.artists.length; i++) ...[
        _LinkText(
          track.artists[i].name,
          style: artistStyle,
          onTap: () => openArtist(track.artists[i]),
        ),
        if (i != track.artists.length - 1) dot(),
      ],
    ];
    final albumStyle = theme.textTheme.bodySmall?.copyWith(
      fontSize: _releaseLineSize,
      fontWeight: FontWeight.w400,
      height: _releaseLineHeight,
      letterSpacing: _releaseLineTracking,
      color: scheme.onSurfaceVariant.withValues(alpha: _releaseLineOpacity),
    );
    final album = track.album;
    // A single's "album" is the single itself: printing the title a second
    // time in a three-line stack says nothing. The page carries no release
    // type, so the line is simply left out rather than labelled.
    final showAlbum =
        album != null &&
        album.name.trim().toLowerCase() != track.title.trim().toLowerCase();

    return LayoutBuilder(
      builder: (context, c) {
        // The cover takes the column's width, capped so a tall window does
        // not grow it past the pane it sits beside.
        final art = [
          c.maxWidth,
          c.maxHeight * 0.64,
          400.0,
        ].reduce((a, b) => a < b ? a : b).clamp(140.0, 400.0);

        return Center(
          child: SizedBox(
            width: art,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                RepaintBoundary(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: const BorderRadius.all(
                        Radius.circular(playerRadius),
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.36),
                          blurRadius: 32,
                          offset: const Offset(0, 14),
                        ),
                      ],
                    ),
                    child: ArtworkImage(
                      track.displayArtwork,
                      size: art,
                      radius: playerRadius,
                      iconSize: art / 4,
                      // Same square art the lists show: its bytes are already
                      // on disk, so opening the player never re-downloads it.
                      squareCoverKey: track.videoId,
                    ),
                  ),
                ),
                const SizedBox(height: _coverToIdentityGap),
                // The identity cross-fades with the track, in step with the
                // cover and the palette: switching songs is one transition,
                // not three pops.
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 280),
                  switchInCurve: Curves.easeOut,
                  switchOutCurve: Curves.easeIn,
                  child: Column(
                    key: ValueKey(track.videoId),
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Every line stays one line: the column is as wide as
                      // the cover, so a wrapped title would push the block
                      // off the vertical centre it shares with the artwork.
                      // A line that runs past the edge fades instead.
                      _FadingLine(
                        child: Text(
                          track.title,
                          style: nowPlayingTitleStyle(context),
                          maxLines: 1,
                        ),
                      ),
                      if (credits.isNotEmpty) ...[
                        const SizedBox(height: _titleToArtistGap),
                        _FadingLine(
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: credits,
                          ),
                        ),
                      ],
                      if (showAlbum) ...[
                        const SizedBox(height: _artistToAlbumGap),
                        _FadingLine(
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.album_outlined,
                                size: _albumLineIconSize,
                                color: scheme.onSurfaceVariant.withValues(
                                  alpha: _albumIconOpacity,
                                ),
                              ),
                              const SizedBox(width: _albumLineIconGap),
                              _LinkText(
                                album.name,
                                style: albumStyle,
                                onTap: openAlbum,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// One line that never wraps or reflows: content wider than the column
/// slides under an edge fade, so the row keeps a single height and the
/// block stays centred on the artwork.
///
/// The child is laid out unbounded inside a horizontal, never-scrolling
/// viewport: a Row of links keeps its natural width instead of overflowing
/// (which would paint the debug stripes), and the fade covers whatever the
/// viewport clips. A line that fits is painted whole: the fade only runs
/// when the content actually overflows, measured rather than assumed.
///
/// The clipped part is not lost: resting the pointer on the line scrolls it
/// to its end at a reading pace and leaves it there, and the line glides
/// back when the pointer leaves. The fade follows the travel — it only sits
/// on an edge that still has text beyond it — so the end of a long title is
/// read against the page, not against a fade that would eat its last glyphs.
class _FadingLine extends StatefulWidget {
  const _FadingLine({required this.child});

  final Widget child;

  @override
  State<_FadingLine> createState() => _FadingLineState();
}

class _FadingLineState extends State<_FadingLine> {
  /// Drives the line under the pointer.
  final ScrollController _scroll = ScrollController();

  /// Whether the child is wider than the column: only then does the fade
  /// run. Measured on post-frame so the layout that decides it is settled.
  bool _overflows = false;

  /// The column the line is confined to, against which the child is
  /// measured.
  double _columnWidth = 0;

  /// The child's natural width at its intrinsic height.
  double _childWidth = 0;

  /// Incremented whenever hover state changes or the widget disposes so
  /// in-flight animations and pause timers stop cleanly.
  int _hoverEpoch = 0;

  /// Pause timer between forward/backward linear passes while hovered.
  Timer? _pauseTimer;

  /// Recomputes [_overflows] from the latest layout, asking for a rebuild
  /// only when the verdict changes.
  void _measure() {
    if (_columnWidth <= 0) return;
    final overflows = _childWidth > _columnWidth;
    if (overflows == _overflows) return;
    _overflows = overflows;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
  }

  /// Scrolls the line linearly between its ends with small pauses at each
  /// end while the pointer rests on it, and glides back when it leaves. A
  /// line that fits, or a reader who asked for less motion, is left alone:
  /// the fade already says the text runs on, and Song info has it in full.
  void _hover(bool inside) {
    _hoverEpoch++;
    _pauseTimer?.cancel();
    _pauseTimer = null;
    if (!_overflows || !_scroll.hasClients || readReducedMotion(context)) {
      return;
    }
    final end = _scroll.position.maxScrollExtent;
    if (end <= 0) return;
    if (!inside) {
      _scroll.animateTo(
        0,
        duration: _lineReturnDuration,
        curve: Curves.easeOut,
      );

      return;
    }
    unawaited(_scrollPass(epoch: _hoverEpoch, toEnd: true));
  }

  /// Runs one linear scroll leg toward [toEnd] (or back to 0), pauses briefly
  /// at the end, and reverses while [_hoverEpoch] remains [epoch].
  Future<void> _scrollPass({required int epoch, required bool toEnd}) async {
    if (!mounted || epoch != _hoverEpoch || !_scroll.hasClients) return;
    final maxExtent = _scroll.position.maxScrollExtent;
    if (maxExtent <= 0) return;
    final target = toEnd ? maxExtent : 0.0;
    final distance = (target - _scroll.position.pixels).abs();
    final travel = Duration(
      milliseconds: (distance / _lineScrollPxPerSecond * 1000).round(),
    );
    await _scroll.animateTo(
      target,
      duration: travel < _lineScrollMinDuration
          ? _lineScrollMinDuration
          : travel,
      curve: const _SoftLinearCurve(),
    );
    if (!mounted || epoch != _hoverEpoch) return;
    _pauseTimer = Timer(_lineScrollEndPause, () {
      if (!mounted || epoch != _hoverEpoch) return;
      unawaited(_scrollPass(epoch: epoch, toEnd: !toEnd));
    });
  }

  /// The mask over the line: a fade on each edge that still has text beyond
  /// it, and none where the line has run out.
  LinearGradient _mask(Rect bounds) {
    const white = Colors.white;
    final clear = white.withValues(alpha: 0);
    if (bounds.width <= 0 || !_overflows) {
      return const LinearGradient(colors: [white, white], stops: [0, 1]);
    }
    final fade = (_lineFadeWidth / bounds.width).clamp(0.0, _maxFadeShare);
    final position = _scroll.hasClients ? _scroll.position : null;
    final offset = position?.pixels ?? 0;
    final end = position?.maxScrollExtent ?? 0;
    final moreLeft = offset > _lineEndSlack;
    final moreRight = offset < end - _lineEndSlack;
    if (!moreLeft && !moreRight) {
      return const LinearGradient(colors: [white, white], stops: [0, 1]);
    }
    final colors = <Color>[];
    final stops = <double>[];
    if (moreLeft) {
      colors.add(clear);
      stops.add(0);
    }
    colors.add(white);
    stops.add(moreLeft ? fade : 0);
    colors.add(white);
    stops.add(moreRight ? 1 - fade : 1);
    if (moreRight) {
      colors.add(clear);
      stops.add(1);
    }

    return LinearGradient(colors: colors, stops: stops);
  }

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => _hover(true),
      onExit: (_) => _hover(false),
      child: AnimatedBuilder(
        animation: _scroll,
        builder: (context, _) => ShaderMask(
          shaderCallback: (bounds) => _mask(bounds).createShader(bounds),
          blendMode: BlendMode.dstIn,
          child: LayoutBuilder(
            builder: (context, constraints) {
              _columnWidth = constraints.maxWidth;
              WidgetsBinding.instance.addPostFrameCallback((_) => _measure());

              return SingleChildScrollView(
                controller: _scroll,
                scrollDirection: Axis.horizontal,
                physics: const NeverScrollableScrollPhysics(),
                child: _Measure(
                  onWidth: (width) {
                    _childWidth = width;
                    _measure();
                  },
                  child: widget.child,
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _hoverEpoch++;
    _pauseTimer?.cancel();
    _scroll.dispose();
    super.dispose();
  }
}

/// Reports its child's natural width once laid out, for the fade above.
class _Measure extends SingleChildRenderObjectWidget {
  const _Measure({required this.onWidth, super.child});

  final ValueChanged<double> onWidth;

  @override
  RenderProxyBox createRenderObject(BuildContext context) =>
      _RenderMeasure(onWidth);

  @override
  void updateRenderObject(BuildContext context, RenderProxyBox renderObject) {
    (renderObject as _RenderMeasure).onWidth = onWidth;
  }
}

class _RenderMeasure extends RenderProxyBox {
  _RenderMeasure(this._onWidth);

  ValueChanged<double> _onWidth;

  /// The width last handed to [_onWidth]: a relayout at the same width has
  /// nothing new to report, so it schedules no callback.
  double? _reported;

  set onWidth(ValueChanged<double> value) {
    if (_onWidth == value) return;
    _onWidth = value;
    markNeedsLayout();
  }

  @override
  void performLayout() {
    super.performLayout();
    // The unconstrained width the child took, which is the same number the
    // viewport then clips.
    final width = child?.size.width ?? 0;
    if (width.isFinite && width != _reported) {
      _reported = width;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _onWidth(width);
      });
    }
  }
}

/// Tappable text with a small hit padding and ink ripple.
class _LinkText extends StatelessWidget {
  const _LinkText(this.label, {required this.onTap, this.style});

  final String label;
  final TextStyle? style;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: Haptics.tapThen(onTap),
      borderRadius: const BorderRadius.all(Radius.circular(4)),
      // The tap padding extends the hit area upward and downward only, so
      // the glyphs themselves start on the column's edge: title, artists
      // and album share one left axis with the cover, and the dot between
      // two credits is spaced by its own padding alone.
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Text(label, style: style),
      ),
    );
  }
}

/// Seek slider + time labels, rebuilt on progress ticks only, reading the
/// live player snapshot instead of rebuilding the transport column.
///
/// The column itself is static: the slider and the labels own separate
/// listeners (and repaint boundaries), so a tick never rebuilds — or
/// repaints — the artwork, texts, and buttons above.
class TransportProgress extends StatelessWidget {
  /// Takes the app state the slider and the labels follow, and the width,
  /// thumb height and label inset of the transport column they sit in.
  const TransportProgress({
    super.key,
    required this.state,
    this.widthFactor = 0.9,
    this.thumbHeight = 48,
    this.labelHorizontalPadding = 0,
  });

  /// The app state whose player position and duration the slider and the
  /// labels read.
  final AppState state;

  /// Share of the available width the slider and the labels take, 1.0 for all
  /// of it.
  final double widthFactor;

  /// Height of the slider's bar thumb in logical pixels.
  final double thumbHeight;

  /// Inset of the time labels from the row's edges, in logical pixels.
  final double labelHorizontalPadding;

  @override
  Widget build(BuildContext context) {
    Widget wrap(Widget child) => widthFactor == 1.0
        ? child
        : FractionallySizedBox(widthFactor: widthFactor, child: child);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: double.infinity,
          child: wrap(
            RepaintBoundary(
              child: SeekSlider(state: state, thumbHeight: thumbHeight),
            ),
          ),
        ),
        wrap(
          Padding(
            padding: EdgeInsets.symmetric(horizontal: labelHorizontalPadding),
            child: const RepaintBoundary(child: _TimeLabels()),
          ),
        ),
      ],
    );
  }
}

/// Time labels with their own progress listener and repaint boundary,
/// so the 2Hz text change re-records only these two labels instead of
/// the whole transport column layer.
class _TimeLabels extends ConsumerWidget {
  const _TimeLabels();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final positionMs = ref.watch(playerPositionProvider);
    final durationMs = ref.read(playerStateProvider).durationMs;

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          formatClock(positionMs),
          style: Theme.of(context).textTheme.bodySmall,
        ),
        Text(
          formatClock(durationMs),
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }
}

/// The Up next / Lyrics / Info strip and its three panes, shown only once the
/// Now Playing page has something to show.
class TabsColumn extends ConsumerWidget {
  /// Takes the callback a host sheet closes itself with, and the tab to open
  /// on, or null for the one the user chose last time.
  const TabsColumn({super.key, this.onNavigate, this.initialTab});

  /// Forwarded to the Info tab's song info, so a host that shows these
  /// tabs in a sheet (the mobile Now Playing) can close itself when the
  /// user opens an artist or album.
  final VoidCallback? onNavigate;

  /// Tab to open on (Up next / Lyrics / Info). Null keeps the
  /// remembered one.
  final int? initialTab;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final show = ref.watch(
      nowPlayingUiStateProvider.select((s) => s.nowReady && s.nowOpen),
    );

    return show
        ? _TabsContent(onNavigate: onNavigate, initialTab: initialTab)
        : const SizedBox.shrink();
  }
}

/// The lyrics list's scroll state, shared by the tab strip and the
/// page it shows.
class _LyricsScroll {
  _LyricsScroll() {
    ctrl.addListener(_remember);
  }

  /// The list's scroll controller.
  final ScrollController ctrl = ScrollController();

  /// Where the reader left the lyrics.
  double offset = 0;

  void dispose() => ctrl.dispose();
  void _remember() {
    if (ctrl.hasClients) offset = ctrl.offset;
  }
}

class _TabsContent extends ConsumerStatefulWidget {
  const _TabsContent({this.onNavigate, this.initialTab});

  final VoidCallback? onNavigate;
  final int? initialTab;

  @override
  ConsumerState<_TabsContent> createState() => _TabsContentState();
}

class _TabsContentState extends ConsumerState<_TabsContent>
    with TickerProviderStateMixin {
  final _LyricsScroll _lyrics = _LyricsScroll();
  late final TabController _tabController;

  @override
  void initState() {
    super.initState();
    final state = ref.read(appStateProvider.notifier);
    _tabController = TabController(
      length: 3,
      vsync: this,
      initialIndex: (widget.initialTab ?? state.nowPlayingTabIndex).clamp(0, 2),
    );
    _tabController.addListener(() {
      if (!_tabController.indexIsChanging) {
        ref.read(appStateProvider.notifier).nowPlayingTabIndex =
            _tabController.index;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        TabBar(
          controller: _tabController,
          tabs: const [
            Tab(text: 'Up next'),
            Tab(text: 'Lyrics'),
            Tab(text: 'Info'),
          ],
        ),
        const SizedBox(height: 8),
        Expanded(
          child: TabBarView(
            controller: _tabController,
            children: [
              // Horizontal swipes in the mobile sheet switch tabs (Up next →
              // Lyrics), so disable swipe-to-remove on rows; removal stays in
              // each row's ⋮ menu.
              const _UpNextTab(allowSwipeRemove: false),
              _LyricsTab(lyrics: _lyrics, tabController: _tabController),
              _InfoTab(theme: Theme.of(context), onNavigate: widget.onNavigate),
            ],
          ),
        ),
      ],
    );
  }

  @override
  void dispose() {
    _tabController.dispose();
    _lyrics.dispose();
    super.dispose();
  }
}

/// Actions in the Now Playing title-row overflow menu.
enum NowMenuAction {
  /// Copies the track's YouTube link to the clipboard.
  shareLink,

  /// Opens the track's YouTube page in the browser.
  openYoutube,

  /// Empties the queue, once the user has confirmed it.
  clearUpNext,

  /// Opens the sheet that stops playback after a while, at the end of the
  /// track or at the end of the queue.
  sleepTimer,

  /// Flips gapless playback from wherever it stands.
  seamlessPlayback,
}

/// Runs a title-row menu action for the current [track].
Future<void> handleNowMenu(
  BuildContext context,
  NowMenuAction action,
  Track track,
) async {
  final state = ProviderScope.containerOf(context, listen: false).read(
    appStateProvider.notifier,
  );
  switch (action) {
    case NowMenuAction.shareLink:
      await Clipboard.setData(
        ClipboardData(text: 'https://youtu.be/${track.videoId}'),
      );
      if (context.mounted) {
        reportAppMessage(
          context,
          'Link copied to clipboard.',
          kind: AppMessageKind.success,
        );
      }
    case NowMenuAction.openYoutube:
      await state.openUrl('https://www.youtube.com/watch?v=${track.videoId}');
    case NowMenuAction.clearUpNext:
      if (context.mounted) unawaited(_confirmClearQueue(context, state));
    case NowMenuAction.sleepTimer:
      if (context.mounted) unawaited(showSleepTimerSheet(context));
    case NowMenuAction.seamlessPlayback:
      state.config.seamlessPlayback = !state.config.seamlessPlayback;
      state.refreshConfig();
  }
}

/// Menu label for the sleep timer entry.
String sleepMenuLabel(SleepTimerMode mode, int? endsAtMs) {
  switch (mode) {
    case SleepTimerMode.duration:
      if (endsAtMs == null) return 'Sleep timer';
      var left = (endsAtMs - DateTime.now().millisecondsSinceEpoch) ~/ 1000;
      if (left < 0) left = 0;
      final m = left ~/ 60;
      final s = left % 60;
      return 'Sleep timer ($m:${s.toString().padLeft(2, '0')} left)';
    case SleepTimerMode.endOfTrack:
      return 'Sleep timer (end of track)';
    case SleepTimerMode.endOfQueue:
      return 'Sleep timer (end of queue)';
    case SleepTimerMode.off:
      return 'Sleep timer';
  }
}

class _UpNextTab extends ConsumerStatefulWidget {
  const _UpNextTab({this.allowSwipeRemove = true});

  final bool allowSwipeRemove;

  @override
  ConsumerState<_UpNextTab> createState() => _UpNextTabState();
}

class _UpNextTabState extends ConsumerState<_UpNextTab> {
  /// Opacity of the black fill behind a queue chip, and of its white edge:
  /// enough to separate the chip from a cover-tinted backdrop without
  /// reading as a solid panel.
  static const double _chipFillAlpha = 0.35;
  static const double _chipEdgeAlpha = 0.16;

  /// How far the landing jump may be from the row's measured start before
  /// the safety-net scroll runs, in pixels.
  static const double _landingSettleSlack = 0.5;

  /// The list, moved once by [_landOn] when the pane opens.
  final ScrollController _scroll = ScrollController();

  /// The first row, whose height every row shares, and the playing row,
  /// which the landing corrects itself against.
  final GlobalKey _firstRowKey = GlobalKey();
  final GlobalKey _currentRowKey = GlobalKey();

  /// Whether the list has been put on the playing row already. Opening is
  /// the only time it moves: a skip while the pane is open must not yank the
  /// list out from under someone reading it.
  bool _landed = false;

  /// The height one row takes, read off the first, or null before layout.
  double? get _rowExtent {
    final box = _firstRowKey.currentContext?.findRenderObject();
    if (box is RenderBox && box.hasSize) return box.size.height;

    return null;
  }

  /// Puts the playing row at the top of the list once, when it opens.
  ///
  /// Driven by the list's own [ScrollMetricsNotification], which arrives
  /// after any layout that changed its dimensions: the pane's entrance can
  /// take several frames before the list has a real viewport, and counting
  /// frames for that was a race. The rows share one height, so
  /// `index × extent` is the offset the playing row starts at; the exact
  /// `ensureVisible` after the jump is the safety net for a row that turns
  /// out taller (a wrapped credit line), and does nothing when the estimate
  /// was right.
  void _landOn(int index, ScrollMetrics metrics) {
    if (_landed) return;
    if (index <= 0) {
      _landed = true;

      return;
    }
    // The extent has to be measured, never guessed: a constant a few dp off
    // lands the playing row just outside the viewport, where it is not
    // built and the exact correction below cannot reach it.
    final extent = _rowExtent;
    if (extent == null) return;
    final target = index * extent;
    // Not enough content laid out yet to reach it: a later notification,
    // from the layout that knows the whole queue, will say otherwise.
    if (metrics.maxScrollExtent < target) return;
    _landed = true;
    final clamped = target.clamp(
      metrics.minScrollExtent,
      metrics.maxScrollExtent,
    );
    _scroll.jumpTo(clamped);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // The jump already put the row's measured start at the top; the
      // safety net is only for a bad extent estimate (a first row shorter
      // than the wrapped rows below it), and paying for a second scroll
      // whenever it would not move is what made an opening feel stuck.
      if ((_scroll.position.pixels - clamped).abs() <= _landingSettleSlack) {
        return;
      }
      final row = _currentRowKey.currentContext;
      if (row == null) return;
      Scrollable.ensureVisible(row, alignment: 0);
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.read(appStateProvider.notifier);
    final player = ref.watch(playerStateProvider);
    final queue = player.queue;
    final index = player.index;
    final autoplay = player.autoplay;
    final currentId = player.current?.videoId;
    final scheme = Theme.of(context).colorScheme;
    final chipFill = Colors.black.withValues(alpha: _chipFillAlpha);
    final chipEdge = BorderSide(
      color: Colors.white.withValues(alpha: _chipEdgeAlpha),
    );

    final seenCounts = <String, int>{};
    final occurrences = List<int>.filled(queue.length, 0);
    for (var i = 0; i < queue.length; i++) {
      final id = queue[i].videoId;
      occurrences[i] = seenCounts[id] ?? 0;
      seenCounts[id] = occurrences[i] + 1;
    }

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
          child: Theme(
            data: Theme.of(context).copyWith(canvasColor: Colors.transparent),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  FilterChip(
                    selected: autoplay,
                    label: Text(
                      'Autoplay',
                      style: TextStyle(color: scheme.onSurface),
                    ),
                    backgroundColor: chipFill,
                    selectedColor: scheme.primary.withValues(alpha: 0.28),
                    checkmarkColor: scheme.onSurface,
                    side: chipEdge,
                    onSelected: (_) {
                      Haptics.toggle(!autoplay);
                      state.player.toggleAutoplay();
                    },
                  ),
                  const SizedBox(width: 10),
                  ActionChip(
                    avatar: Icon(
                      Icons.sensors_rounded,
                      size: 18,
                      color: scheme.onSurface,
                    ),
                    label: Text(
                      'Radio',
                      style: TextStyle(color: scheme.onSurface),
                    ),
                    backgroundColor: chipFill,
                    side: chipEdge,
                    onPressed: currentId == null
                        ? null
                        : () async {
                            Haptics.tap();
                            final current = state.player.state.current;
                            if (current == null) return;
                            final res = await state.startRadio(current);
                            if (!context.mounted) return;
                            if (state.player.state.current?.videoId !=
                                current.videoId) {
                              return;
                            }
                            reportAppMessage(
                              context,
                              !res.loaded
                                  ? 'Could not load the station — check '
                                        'your connection.'
                                  : res.queued > 0
                                  ? 'Radio: ${res.queued} station '
                                        'tracks queued.'
                                  : 'Station already in queue.',
                              kind: res.loaded
                                  ? AppMessageKind.neutral
                                  : AppMessageKind.failure,
                            );
                          },
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 4),
        Expanded(
          child: queue.isEmpty
              ? Center(
                  child: Text(
                    'Queue is empty — play something to get started.',
                    style: TextStyle(color: scheme.onSurfaceVariant),
                  ),
                )
              : NotificationListener<ScrollMetricsNotification>(
                  // The list's own layout says when there is a viewport to
                  // land in; see [_landOn].
                  onNotification: (note) {
                    _landOn(index, note.metrics);

                    return false;
                  },
                  child: ReorderableListView.builder(
                    scrollController: _scroll,
                    buildDefaultDragHandles: false,
                    padding: const EdgeInsets.only(bottom: 16),
                    itemCount: queue.length,
                    onReorderStart: (_) => Haptics.dragStart(),
                    onReorderEnd: (_) => Haptics.gestureEnd(),
                    onReorderItem: (oldIndex, newIndex) {
                      state.player.moveQueue(oldIndex, newIndex);
                    },
                    itemBuilder: (context, i) {
                      final t = queue[i];

                      return Dismissible(
                        key: ValueKey('${t.videoId}#${occurrences[i]}'),
                        direction: widget.allowSwipeRemove
                            ? DismissDirection.endToStart
                            : DismissDirection.none,
                        background: Container(
                          alignment: Alignment.centerRight,
                          padding: const EdgeInsets.only(right: 16),
                          color: scheme.errorContainer,
                          child: Icon(
                            Icons.delete_outline_rounded,
                            color: scheme.onErrorContainer,
                          ),
                        ),
                        onDismissed: (_) {
                          Haptics.gestureEnd();
                          _removeQueueTrack(context, state, i, t);
                        },
                        // The first row measures the shared extent, the
                        // playing row is where the opening landing corrects
                        // itself to; every other row needs no key.
                        child: KeyedSubtree(
                          key: i == 0
                              ? _firstRowKey
                              : i == index
                              ? _currentRowKey
                              : null,
                          child: _QueueRow(
                            index: i,
                            track: t,
                            playing: i == index,
                            onPlay: () => state.player.playAt(i),
                            state: state,
                          ),
                        ),
                      );
                    },
                  ),
                ),
        ),
      ],
    );
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }
}

/// One Up next row: the track plus its reorder handle.
class _QueueRow extends StatefulWidget {
  const _QueueRow({
    required this.index,
    required this.track,
    required this.playing,
    required this.onPlay,
    required this.state,
  });

  final int index;
  final Track track;
  final bool playing;
  final VoidCallback onPlay;
  final AppState state;

  @override
  State<_QueueRow> createState() => _QueueRowState();
}

class _QueueRowState extends State<_QueueRow> {
  bool _hovering = false;
  bool _menuOpen = false;

  /// The row's menu, for both the ⋮ and the right-click: the entries every
  /// track row offers, then the one that only makes sense in a queue.
  List<Widget> _queueMenuItems(BuildContext context) => [
    ...trackMenuItems(context, widget.track, showRating: true),
    M3EMenuItemButton(
      onPressed: Haptics.tapThen(
        () => _removeQueueTrack(
          context,
          widget.state,
          widget.index,
          widget.track,
        ),
      ),
      leadingIcon: const Icon(Icons.delete_outline_rounded),
      child: const Text('Remove from queue'),
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // The handle and the menu arrive under a mouse; a touch host has
    // neither, so both are a press away there at any width — a tablet or
    // a sideways phone takes the wide layout and keeps them.
    final touch = holdOpensMenu(context);
    final revealed = _hovering || _menuOpen || touch;
    final content = MouseRegion(
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      child: Row(
        children: [
          Expanded(
            child: TrackRow(
              track: widget.track,
              playing: widget.playing,
              onPlay: widget.onPlay,
              rateable: true,
              menuItems: _queueMenuItems,
              hovering: _hovering || _menuOpen,
              onMenuOpenChanged: (open) => setState(() => _menuOpen = open),
            ),
          ),
          _DownloadBadge(
            videoId: widget.track.videoId,
            downloads: widget.state.downloads,
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutBack,
            child: revealed
                ? ReorderableDragStartListener(
                    index: widget.index,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 16,
                      ),
                      child: Icon(
                        Icons.drag_handle_rounded,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );

    return KeyedSubtree(key: ValueKey(widget.track.videoId), child: content);
  }
}

/// Confirms before discarding everything but the current song.
Future<void> _confirmClearQueue(BuildContext context, AppState state) async {
  final clear = await showHapticDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Clear up next?'),
      content: const Text(
        'This removes every other song from the queue. '
        'The current song keeps playing.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Clear'),
        ),
      ],
    ),
  );
  if (clear == true) state.player.clearQueue();
}

/// Removes the queue entry at [index] with an Undo snackbar.
void _removeQueueTrack(
  BuildContext context,
  AppState state,
  int index,
  Track track,
) {
  state.player.removeAt(index);
  unawaited(
    showAppMessage(
      context,
      'Removed from queue',
      actionLabel: 'Undo',
      onAction: () => state.player.insertAt(index, track),
      kind: AppMessageKind.success,
    ),
  );
}

class _LyricsTab extends ConsumerWidget {
  const _LyricsTab({required this.lyrics, required this.tabController});

  final _LyricsScroll lyrics;
  final TabController tabController;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.read(appStateProvider.notifier);

    return Column(
      children: [
        Row(
          children: [
            const Spacer(),
            LyricsProviderButton(state: state, tonal: false),
            Expanded(
              child: Align(
                alignment: Alignment.centerRight,
                child: IconButton(
                  icon: const Icon(Icons.fullscreen_rounded),
                  tooltip: 'Fullscreen lyrics',
                  onPressed: Haptics.tapThen(() {
                    final fromSheet = ModalRoute.of(context) is PopupRoute;
                    state.expandLyrics();
                    if (fromSheet) {
                      state.markLyricsSheetPending();
                      Navigator.of(context).pop();
                    }
                  }),
                ),
              ),
            ),
          ],
        ),
        Expanded(
          child: _LyricsBody(
            ctrl: lyrics.ctrl,
            large: false,
            tabIndex: _LyricsBody.lyricsTabIndex,
            tabController: tabController,
            animateInitialArrival: false,
          ),
        ),
      ],
    );
  }
}

/// Lyrics content shared by the tab and the fullscreen view.
class _LyricsBody extends ConsumerWidget {
  const _LyricsBody({
    required this.ctrl,
    required this.large,
    this.tabIndex,
    this.tabController,
    this.textAlign = TextAlign.center,
    this.animateInitialArrival = true,
  });

  static const int lyricsTabIndex = 1;

  final ScrollController ctrl;
  final bool large;
  final int? tabIndex;
  final TabController? tabController;
  final TextAlign textAlign;
  final bool animateInitialArrival;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lyricsSnapshot = ref.watch(
      lyricsStateProvider.select(
        (s) => (lyrics: s.lyrics, loading: s.lyricsLoading),
      ),
    );
    final lyrics = lyricsSnapshot.lyrics;
    final loading = lyricsSnapshot.loading;
    final state = ref.read(appStateProvider.notifier);
    if (lyrics.isEmpty && loading) {
      return Skeletonizer(
        enableSwitchAnimation: true,
        child: LyricsList(
          ctrl: ctrl,
          lyrics: placeholderLyrics,
          positionMs: 0,
          state: state,
          large: large,
          textAlign: textAlign,
          visibleTabIndex: tabIndex,
          tabController: tabController,
          animateInitialArrival: animateInitialArrival,
        ),
      );
    }
    if (lyrics.isEmpty) {
      return Center(
        child: Text(
          'No lyrics available',
          style: TextStyle(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      );
    }

    final positionMs = ref.watch(playerPositionProvider);

    return LyricsList(
      ctrl: ctrl,
      lyrics: lyrics,
      positionMs: positionMs,
      state: state,
      large: large,
      textAlign: textAlign,
      visibleTabIndex: tabIndex,
      tabController: tabController,
      animateInitialArrival: animateInitialArrival,
    );
  }
}

/// Full-screen lyrics: big auto-scrolling lines with the mini player bar at
/// the bottom.
class _FullscreenLyricsView extends ConsumerStatefulWidget {
  const _FullscreenLyricsView({
    required this.track,
    required this.palette,
    required this.backdrop,
  });

  final Track track;
  final List<Color> palette;
  final Color backdrop;

  @override
  ConsumerState<_FullscreenLyricsView> createState() =>
      _FullscreenLyricsViewState();
}

class _FullscreenLyricsViewState extends ConsumerState<_FullscreenLyricsView> {
  final ScrollController _ctrl = ScrollController();

  @override
  Widget build(BuildContext context) {
    final state = ref.read(appStateProvider.notifier);
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      backgroundColor: widget.backdrop,
      body: Stack(
        fit: StackFit.expand,
        children: [
          RepaintBoundary(child: PaletteBackdrop(palette: widget.palette)),
          Padding(
            padding: EdgeInsets.fromLTRB(
              0,
              screenPadding + MediaQuery.viewPaddingOf(context).top,
              0,
              MediaQuery.viewPaddingOf(context).bottom,
            ),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: screenPadding,
                  ),
                  child: Row(
                    children: [
                      IconButton(
                        icon: const Icon(Icons.fullscreen_exit_rounded),
                        tooltip: 'Exit fullscreen lyrics',
                        onPressed: Haptics.tapThen(state.collapseLyrics),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              widget.track.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.titleLarge
                                  ?.copyWith(fontWeight: FontWeight.w600),
                            ),
                            Text(
                              widget.track.artistNames(),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodyMedium
                                  ?.copyWith(color: scheme.onSurfaceVariant),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: screenPadding,
                    ),
                    child: _LyricsBody(ctrl: _ctrl, large: true),
                  ),
                ),
                const PlayerBar(tappable: false, alwaysCompact: true),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }
}

class _InfoTab extends ConsumerWidget {
  const _InfoTab({this.theme, this.onNavigate});

  final ThemeData? theme;
  final VoidCallback? onNavigate;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final track = ref.watch(playerStateProvider.select((s) => s.current));
    if (track == null) return const SizedBox.shrink();

    return SongInfoView(track: track, theme: theme, onNavigate: onNavigate);
  }
}

/// The download progress of one queue row: a ring while its bytes are
/// landing, and nothing otherwise — the row's title already carries the
/// tick once the song is kept.
class _DownloadBadge extends StatelessWidget {
  const _DownloadBadge({required this.videoId, required this.downloads});

  final String videoId;
  final Downloads? downloads;

  @override
  Widget build(BuildContext context) {
    final downloads = this.downloads;
    if (downloads == null || !downloads.enabled) return const SizedBox.shrink();

    return ListenableBuilder(
      listenable: downloads,
      builder: (context, _) {
        // Only a download the user asked for is reported: the queue fills
        // the cache by itself, and a ring for that would name work nobody
        // started.
        if (!downloads.isDownloading(videoId)) return const SizedBox.shrink();
        final progress = downloads.progressOf(videoId);
        final received = progress?.received ?? 0;
        final total = progress?.total ?? 0;

        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              value: total > 0 ? received / total : null,
            ),
          ),
        );
      },
    );
  }
}
