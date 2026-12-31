// Mobile Now Playing view: full-screen experience with large cover art,
// prominent transport controls, and swipe-up / sheet access to queue and lyrics.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:m3e_core/m3e_core.dart';
import 'package:material_ui/material_ui.dart' hide RepeatMode;
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/core/player/player_state.dart';
import 'package:nixietube/sys/haptics.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/screens/now_playing_screen.dart';
import 'package:nixietube/ui/state/app_state_provider.dart';
import 'package:nixietube/ui/state/player_providers.dart';
import 'package:nixietube/ui/theme.dart';
import 'package:nixietube/ui/widgets/artwork_image.dart';
import 'package:nixietube/ui/widgets/haptic_dialog.dart';
import 'package:nixietube/ui/widgets/more_menu_button.dart';

/// Mobile full-screen view for Now Playing.
class NowPlayingMobile extends ConsumerStatefulWidget {
  /// Creates the view for `track`, told which actions the account allows
  /// and what the sleep timer is doing.
  const NowPlayingMobile({
    super.key,
    required this.track,
    required this.signedIn,
    required this.libraryAvailable,
    required this.hasQueue,
    required this.sleepMode,
    required this.sleepEndsAt,
    this.hasCanvas = false,
  });

  /// The track on screen: its cover, title, credits and menu.
  final Track track;

  /// Whether an account is signed in, which is what draws the like and
  /// dislike buttons and allows adding the track to a playlist.
  final bool signedIn;

  /// Whether the library is reachable, so the menu can offer adding the
  /// track to a playlist.
  final bool libraryAvailable;

  /// Whether anything is queued behind the current track, which decides
  /// whether the menu offers clearing it.
  final bool hasQueue;

  /// Which sleep timer is running, drawn as the timer entry's icon.
  final SleepTimerMode sleepMode;

  /// When the sleep timer pauses playback, in epoch milliseconds; null
  /// unless `sleepMode` is a fixed duration.
  final int? sleepEndsAt;

  /// Whether a full-bleed Spotify Canvas video is currently visible behind
  /// the stage, in which case the static square cover fades out.
  final bool hasCanvas;

  @override
  ConsumerState<NowPlayingMobile> createState() => _NowPlayingMobileState();
}

/// How far a vertical swipe on the stage travels before its drag haptic
/// reaches full texture.
const double _swipeHapticTravel = 120.0;

/// How fast a vertical flick has to leave to close the stage or open the
/// sheet.
const double _swipeVelocity = 300.0;

/// The drag tracker's shape for the stage's vertical swipe: the texture
/// tick follows how far the finger has moved, and the commit's own
/// [Haptics.gestureEnd] supplies the click.
const _swipeHapticConfig = M3EHapticConfig(
  vibrateOnLowerBookend: false,
  vibrateOnUpperBookend: false,
  deltaProgressForDragThreshold: 0.2,
  progressBasedDragMinScale: 0.2,
  progressBasedDragMaxScale: 0.7,
  minimumDragInterval: Duration(milliseconds: 20),
);

/// Height the fixed control deck needs under the artwork at text scale 1,
/// and how much more each extra scale unit adds: the deck is not scaled by
/// the artwork, so the budget has to grow with the font.
const _deckBaseDp = 316.0;
const _deckPerScaleDp = 160.0;
const _canvasSecondaryInkAlpha = 0.88;
const _canvasHeaderButtonSize = 40.0;

/// Height the fixed control deck (title, credits, transport, sheet pill)
/// needs under the artwork at the current text scale.
///
/// The deck is not scaled by the artwork, so a fixed 316dp budget silently
/// overflowed as soon as the system font grew: at scale 2.0 the "Up next /
/// Lyrics / Info" pill ended up under the screen edge, with no other way
/// into the sheet.
double _deckBudget(BuildContext context) {
  final scale = MediaQuery.textScalerOf(context).scale(1);

  return _deckBaseDp + (scale - 1) * _deckPerScaleDp;
}

class _NowPlayingMobileState extends ConsumerState<NowPlayingMobile> {
  RatingStatus? _pendingRating;
  String? _pendingVideoId;
  M3EHapticTracker? _dragHaptics;
  double _dragTravel = 0;

  /// Whether the tabs sheet this view opened is still up. The sheet is a
  /// route of its own, so it outlives this widget: widening the window
  /// swaps this view for the desktop one, which has no sheet, and leaving
  /// the route up would strand a phone sheet over the desktop stage.
  bool _sheetOpen = false;

  /// The sheet's own route, captured as it opens, so [dispose] can take
  /// that route down rather than whatever happens to be on top of it (a
  /// dialog opened from the sheet, say).
  ModalRoute<void>? _sheetRoute;

  /// The root navigator, captured while this element is still mounted (in
  /// [didChangeDependencies]): looking it up from [dispose], whose element
  /// is already deactivated, fails.
  NavigatorState? _navigator;

  @override
  void initState() {
    super.initState();
    // Fullscreen lyrics was opened from this sheet and has just been
    // left: bring the sheet back on the Lyrics tab.
    final state = ref.read(appStateProvider.notifier);
    if (state.consumeLyricsSheetPending()) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _openSheet(context, initialTab: 1);
      });
    }
  }

  Future<void> _rate(RatingStatus rating) async {
    if (_pendingRating != null) return;
    final videoId = widget.track.videoId;
    setState(() {
      _pendingRating = rating;
      _pendingVideoId = videoId;
    });
    final state = ref.read(appStateProvider.notifier);
    await state.rateCurrentFeedback(context, rating);
    if (mounted && _pendingVideoId == videoId) {
      setState(() {
        _pendingRating = null;
        _pendingVideoId = null;
      });
    }
  }

  void _openArtist(AppState state, ArtistRef artist) {
    state.closeNow();
    unawaited(state.openArtist(artist, widget.track));
  }

  void _onVerticalDragStart(DragStartDetails details) {
    Haptics.gestureStart();
    _dragTravel = 0;
    _dragHaptics = M3EHapticTracker(
      baseHaptic: Haptics.dragFeedback,
      config: _swipeHapticConfig,
    )..start(0, details.globalPosition);
  }

  void _onVerticalDragUpdate(DragUpdateDetails details) {
    _dragTravel += details.primaryDelta ?? 0;
    _dragHaptics?.update(
      (_dragTravel.abs() / _swipeHapticTravel).clamp(0.0, 1.0),
      details.globalPosition,
    );
  }

  void _onVerticalDragEnd(
    DragEndDetails details,
    AppState state,
    BuildContext context,
  ) {
    _dragHaptics = null;
    _dragTravel = 0;
    final v = details.primaryVelocity ?? 0;
    if (v < -_swipeVelocity) {
      // The sheet's arrival is the haptic; the gesture's own end would
      // stack a second tick on top of it in the same frame.
      _openSheet(context);
    } else {
      Haptics.gestureEnd();
      if (v > _swipeVelocity) state.closeNow();
    }
  }

  void _openSheet(BuildContext context, {int initialTab = 0}) {
    if (_sheetOpen) return;
    _sheetOpen = true;
    final opened = showHapticSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(ExpressiveCorners.largeIncreased),
        ),
      ),
      builder: (sheetContext) {
        _sheetRoute = ModalRoute.of(sheetContext);
        // A plain sized box, not a DraggableScrollableSheet: that one
        // resizes only through the scroll controller it hands its builder,
        // which nothing here could use (the tabs own their lists), so its
        // min/max sizes and the grip were inert. Dragging down still
        // dismisses it through showModalBottomSheet itself.

        return FractionallySizedBox(
          heightFactor: 0.85,
          child: Builder(
            builder: (context) => Column(
              children: [
                const SizedBox(height: 8),
                // No grip bar: it promised a resize this sheet cannot do.
                const SizedBox(height: 4),
                Expanded(
                  child: RepaintBoundary(
                    child: SafeArea(
                      top: false,
                      child: Padding(
                        // Keep the tabs and their rows off the sheet's
                        // rounded edges and the gesture pill.
                        padding: const EdgeInsets.symmetric(
                          horizontal: screenPadding,
                        ),
                        child: TabsColumn(
                          initialTab: initialTab,
                          // Tapping an artist or album in the Info tab
                          // must close the sheet, or the page opens
                          // behind it.
                          onNavigate: () => Navigator.of(context).pop(),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
    unawaited(
      opened.whenComplete(() {
        _sheetOpen = false;
        _sheetRoute = null;
      }),
    );
  }

  List<Widget> _buildMenuItems(
    BuildContext context,
    AppState state,
    Track track,
  ) {
    final config = ref.read(configStateProvider);

    return nowMenuItems(
      context,
      state: state,
      track: track,
      signedIn: widget.signedIn,
      libraryAvailable: widget.libraryAvailable,
      hasQueue: widget.hasQueue,
      seamless: config.seamlessPlayback,
      spotifyConnected: config.spotifyConnected,
      spotifyCanvasEnabled: config.spotifyCanvasEnabled,
      sleepMode: widget.sleepMode,
      sleepEndsAt: widget.sleepEndsAt,
    );
  }

  /// The title row's overflow menu. Its entries are rebuilt from the
  /// download state, so reopening it after a download finishes says where
  /// the track stands now.
  Widget _menuAnchor(BuildContext context, AppState state, Track track) {
    final overCanvas = widget.hasCanvas;
    final button = MoreMenuButton(
      menuStyle: const M3EMenuStyle(maxWidth: 320),
      triggerStyle: IconButton.styleFrom(
        foregroundColor: overCanvas
            ? Colors.white
            : Theme.of(context).colorScheme.onSurfaceVariant,
        backgroundColor: overCanvas
            ? nowPlayingGlass(overCanvas: true)
            : Colors.transparent,
        side: overCanvas ? nowPlayingGlassEdge(overCanvas: true) : null,
        fixedSize: const Size.square(_canvasHeaderButtonSize),
        minimumSize: const Size.square(_canvasHeaderButtonSize),
        padding: EdgeInsets.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: const CircleBorder(),
      ),
      sheetTitle: track.title,
      sheetSubtitle: track.artistNames(),
      sheetArtworkUrl: track.displayArtwork,
      sheetSquareCoverKey: track.videoId,
      menuChildren: _buildMenuItems(context, state, track),
    );

    return SizedBox.square(
      dimension: _canvasHeaderButtonSize,
      child: overCanvas ? NowPlayingFrostedGlass(child: button) : button,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _navigator = Navigator.of(context, rootNavigator: true);
  }

  @override
  void didUpdateWidget(NowPlayingMobile old) {
    super.didUpdateWidget(old);
    if (old.track.videoId != widget.track.videoId) {
      _pendingRating = null;
      _pendingVideoId = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.read(appStateProvider.notifier);
    final track = widget.track;
    final player = ref.watch(playerStateProvider);
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;

    final playing = player.playing;
    final loading = player.loading;
    final shuffle = player.shuffle;
    final repeatOne = player.repeat == RepeatMode.one;
    final repeatOff = player.repeat == RepeatMode.off;
    final hasDuration = player.durationMs > 0;

    final overCanvas = widget.hasCanvas;
    final sourceName = player.queueSourceName;
    final actionPillBg = nowPlayingGlass(overCanvas: overCanvas);
    final actionLayerBg = nowPlayingGlassLayer(overCanvas: overCanvas);
    final glassEdge = nowPlayingGlassEdge(overCanvas: overCanvas);
    final primaryInk = overCanvas ? Colors.white : scheme.onSurface;
    final secondaryInk = overCanvas
        ? Colors.white.withValues(alpha: _canvasSecondaryInkAlpha)
        : scheme.onSurfaceVariant;
    final shadows = overCanvas ? nowPlayingCanvasShadows : null;

    final closeButton = IconButton(
      icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 26),
      tooltip: 'Close',
      style: IconButton.styleFrom(
        foregroundColor: overCanvas ? Colors.white : scheme.onSurface,
        backgroundColor: overCanvas ? actionPillBg : Colors.transparent,
        side: overCanvas ? glassEdge : null,
        fixedSize: const Size.square(_canvasHeaderButtonSize),
        minimumSize: const Size.square(_canvasHeaderButtonSize),
        padding: EdgeInsets.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: const CircleBorder(),
      ),
      onPressed: Haptics.tapThen(state.closeNow),
    );

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onVerticalDragStart: _onVerticalDragStart,
      onVerticalDragUpdate: _onVerticalDragUpdate,
      onVerticalDragEnd: (details) =>
          _onVerticalDragEnd(details, state, context),
      child: Column(
        children: [
          // Top bar: dismiss on left, source context in center,
          // overflow on right.
          Row(
            children: [
              SizedBox.square(
                dimension: _canvasHeaderButtonSize,
                child: overCanvas
                    ? NowPlayingFrostedGlass(child: closeButton)
                    : closeButton,
              ),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'PLAYING FROM',
                      maxLines: 1,
                      textAlign: TextAlign.center,
                      style: text.labelMedium?.copyWith(
                        color: secondaryInk,
                        letterSpacing: 1.1,
                        shadows: shadows,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      sourceName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: text.titleSmall?.copyWith(
                        color: primaryInk,
                        fontWeight: FontWeight.w700,
                        shadows: shadows,
                      ),
                    ),
                  ],
                ),
              ),
              // Rebuilt on every download step, so reopening the menu after
              // a download finishes says where the track stands now.
              if (state.downloads case final downloads?)
                ListenableBuilder(
                  listenable: downloads,
                  builder: (context, _) => _menuAnchor(context, state, track),
                )
              else
                _menuAnchor(context, state, track),
            ],
          ),
          // Main player content: cover pinned at top, unified control deck
          // centered in the middle space, and sheet triggers at the bottom.
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                const sideInset = 8.0;
                // Align every surface (cover, title/rating row, seek bar,
                // bottom pill, and the outer icon glyphs) on one 8 dp optical
                // rail, shrinking the cover only when height is tight.
                final maxArtByWidth = constraints.maxWidth - (sideInset * 2);
                final maxArtByHeight = math.max(
                  160.0,
                  constraints.maxHeight - _deckBudget(context),
                );
                final artSize = math.min(maxArtByWidth, maxArtByHeight);

                final artwork = Center(
                  child: AnimatedOpacity(
                    opacity: widget.hasCanvas ? 0.0 : 1.0,
                    duration: const Duration(milliseconds: 300),
                    curve: Curves.easeOutCubic,
                    child: RepaintBoundary(
                      child: ArtworkImage(
                        track.displayArtwork,
                        size: artSize,
                        radius: playerRadius,
                        iconSize: artSize / 4,
                        squareCoverKey: track.videoId,
                      ),
                    ),
                  ),
                );

                final controlDeck = Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Title and Like / Dislike Row
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: sideInset,
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  track.title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: text.headlineSmall?.copyWith(
                                    color: primaryInk,
                                    fontWeight: FontWeight.w700,
                                    height: 1.15,
                                    shadows: shadows,
                                    fontVariations: const [
                                      FontVariation('ROND', 50),
                                      FontVariation('wdth', 105),
                                    ],
                                  ),
                                ),
                                if (track.artists.isNotEmpty) ...[
                                  const SizedBox(height: 4),
                                  Wrap(
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      if (track.explicit)
                                        Padding(
                                          padding: const EdgeInsets.only(
                                            right: 4,
                                          ),
                                          child: Icon(
                                            Icons.explicit,
                                            size: 15,
                                            color: secondaryInk,
                                            shadows: shadows,
                                          ),
                                        ),
                                      for (
                                        var i = 0;
                                        i < track.artists.length;
                                        i++
                                      ) ...[
                                        InkWell(
                                          onTap: Haptics.tapThen(
                                            () => _openArtist(
                                              state,
                                              track.artists[i],
                                            ),
                                          ),
                                          borderRadius: const BorderRadius.all(
                                            Radius.circular(4),
                                          ),
                                          child: Text(
                                            track.artists[i].name,
                                            style: text.bodyMedium?.copyWith(
                                              color: secondaryInk,
                                              shadows: shadows,
                                            ),
                                          ),
                                        ),
                                        if (i != track.artists.length - 1)
                                          Text(
                                            ' • ',
                                            style: text.bodyMedium?.copyWith(
                                              color: secondaryInk,
                                              shadows: shadows,
                                            ),
                                          ),
                                      ],
                                    ],
                                  ),
                                ],
                              ],
                            ),
                          ),
                          if (widget.signedIn) ...[
                            const SizedBox(width: 4),
                            NowPlayingFrostedGlass(
                              enabled: overCanvas,
                              child: Container(
                                height: 44,
                                padding: const EdgeInsets.all(4),
                                decoration: BoxDecoration(
                                  color: actionPillBg,
                                  borderRadius: const BorderRadius.all(
                                    Radius.circular(999),
                                  ),
                                  border: Border.fromBorderSide(glassEdge),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    IconButton(
                                      visualDensity: VisualDensity.compact,
                                      icon:
                                          _pendingRating == RatingStatus.like &&
                                              _pendingVideoId == track.videoId
                                          ? const SizedBox(
                                              width: 18,
                                              height: 18,
                                              child: M3ELoadingIndicator(),
                                            )
                                          : Icon(
                                              track.rating == RatingStatus.like
                                                  ? Icons.thumb_up_rounded
                                                  : Icons.thumb_up_outlined,
                                              size: 20,
                                            ),
                                      tooltip: track.rating == RatingStatus.like
                                          ? 'Remove like'
                                          : 'Like',
                                      style: IconButton.styleFrom(
                                        foregroundColor:
                                            track.rating == RatingStatus.like
                                            ? scheme.primary
                                            : scheme.onSurface,
                                        fixedSize: const Size(36, 36),
                                      ),
                                      onPressed: _pendingRating != null
                                          ? null
                                          : () {
                                              final next =
                                                  track.rating ==
                                                      RatingStatus.like
                                                  ? RatingStatus.indifferent
                                                  : RatingStatus.like;
                                              Haptics.toggle(
                                                next !=
                                                    RatingStatus.indifferent,
                                              );
                                              unawaited(_rate(next));
                                            },
                                    ),
                                    const SizedBox(width: 4),
                                    IconButton(
                                      visualDensity: VisualDensity.compact,
                                      icon:
                                          _pendingRating ==
                                                  RatingStatus.dislike &&
                                              _pendingVideoId == track.videoId
                                          ? const SizedBox(
                                              width: 18,
                                              height: 18,
                                              child: M3ELoadingIndicator(),
                                            )
                                          : Icon(
                                              track.rating ==
                                                      RatingStatus.dislike
                                                  ? Icons.thumb_down_rounded
                                                  : Icons.thumb_down_outlined,
                                              size: 20,
                                            ),
                                      tooltip:
                                          track.rating == RatingStatus.dislike
                                          ? 'Remove dislike'
                                          : 'Dislike',
                                      style: IconButton.styleFrom(
                                        foregroundColor:
                                            track.rating == RatingStatus.dislike
                                            ? scheme.primary
                                            : scheme.onSurface,
                                        fixedSize: const Size(36, 36),
                                      ),
                                      onPressed: _pendingRating != null
                                          ? null
                                          : () {
                                              final next =
                                                  track.rating ==
                                                      RatingStatus.dislike
                                                  ? RatingStatus.indifferent
                                                  : RatingStatus.dislike;
                                              Haptics.toggle(
                                                next !=
                                                    RatingStatus.indifferent,
                                              );
                                              unawaited(_rate(next));
                                            },
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    // Seek Progress aligned with cover edges
                    if (hasDuration)
                      TransportProgress(
                        state: state,
                        widthFactor: 1.0,
                        thumbHeight: 34,
                        labelHorizontalPadding: sideInset,
                        overCanvas: overCanvas,
                      ),
                    const SizedBox(height: 12),
                    // Playback Controls Row
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          icon: Icon(Icons.shuffle_rounded, shadows: shadows),
                          tooltip: 'Shuffle',
                          color: shuffle ? scheme.primary : secondaryInk,
                          onPressed: loading
                              ? null
                              : () {
                                  Haptics.toggle(!shuffle);
                                  state.player.toggleShuffle();
                                },
                        ),
                        IconButton(
                          icon: Icon(
                            Icons.skip_previous_rounded,
                            size: 40,
                            shadows: shadows,
                          ),
                          tooltip: 'Previous',
                          style: IconButton.styleFrom(
                            minimumSize: const Size(56, 56),
                            foregroundColor: primaryInk,
                          ),
                          onPressed: loading
                              ? null
                              : Haptics.tapThen(() => state.player.previous()),
                        ),
                        if (loading)
                          const SizedBox(
                            width: 72,
                            height: 72,
                            child: Center(
                              child: M3ELoadingIndicator(
                                constraints: BoxConstraints.tightFor(
                                  width: 52,
                                  height: 52,
                                ),
                              ),
                            ),
                          )
                        else
                          IconButton.filled(
                            icon: Icon(
                              playing
                                  ? Icons.pause_rounded
                                  : Icons.play_arrow_rounded,
                              size: 40,
                            ),
                            tooltip: 'Play/pause',
                            style: IconButton.styleFrom(
                              backgroundColor: Colors.white,
                              foregroundColor: Colors.black,
                              minimumSize: const Size(72, 72),
                              shape: const RoundedRectangleBorder(
                                borderRadius: BorderRadius.all(
                                  Radius.circular(ExpressiveCorners.extraLarge),
                                ),
                              ),
                            ),
                            onPressed: Haptics.tapThen(
                              () => state.player.togglePlayPause(),
                            ),
                          ),
                        IconButton(
                          icon: Icon(
                            Icons.skip_next_rounded,
                            size: 40,
                            shadows: shadows,
                          ),
                          tooltip: 'Next',
                          style: IconButton.styleFrom(
                            minimumSize: const Size(56, 56),
                            foregroundColor: primaryInk,
                          ),
                          onPressed: loading
                              ? null
                              : Haptics.tapThen(() => state.player.next()),
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          icon: Icon(
                            repeatOne
                                ? Icons.repeat_one_rounded
                                : Icons.repeat_rounded,
                            shadows: shadows,
                          ),
                          tooltip: 'Repeat',
                          color: repeatOff ? secondaryInk : scheme.primary,
                          onPressed: loading
                              ? null
                              : Haptics.tapThen(
                                  () => state.player.cycleRepeat(),
                                ),
                        ),
                      ],
                    ),
                  ],
                );

                // The padding sits outside the frosted clip so the backdrop
                // blur hugs the pill's own rounded edge.
                final bottomActions = Padding(
                  padding: const EdgeInsets.only(
                    left: sideInset,
                    right: sideInset,
                    bottom: 4,
                  ),
                  child: NowPlayingFrostedGlass(
                    enabled: overCanvas,
                    child: Container(
                      height: 52,
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: actionPillBg,
                        borderRadius: const BorderRadius.all(
                          Radius.circular(999),
                        ),
                        border: Border.fromBorderSide(glassEdge),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: FilledButton.tonalIcon(
                              onPressed: () => _openSheet(context),
                              style: FilledButton.styleFrom(
                                backgroundColor: actionLayerBg,
                                foregroundColor: primaryInk,
                                fixedSize: const Size.fromHeight(44),
                                padding: EdgeInsets.zero,
                                shape: const StadiumBorder(),
                              ),
                              icon: const Icon(
                                Icons.queue_music_rounded,
                                size: 18,
                              ),
                              label: const Text('Up next'),
                            ),
                          ),
                          const SizedBox(width: 4),
                          Expanded(
                            child: FilledButton.tonalIcon(
                              onPressed: () =>
                                  _openSheet(context, initialTab: 1),
                              style: FilledButton.styleFrom(
                                backgroundColor: actionLayerBg,
                                foregroundColor: primaryInk,
                                fixedSize: const Size.fromHeight(44),
                                padding: EdgeInsets.zero,
                                shape: const StadiumBorder(),
                              ),
                              icon: const Icon(Icons.lyrics_rounded, size: 18),
                              label: const Text('Lyrics'),
                            ),
                          ),
                          const SizedBox(width: 4),
                          Center(
                            child: IconButton(
                              onPressed: () =>
                                  _openSheet(context, initialTab: 2),
                              tooltip: 'Info',
                              style: IconButton.styleFrom(
                                backgroundColor: actionLayerBg,
                                foregroundColor: primaryInk,
                                fixedSize: const Size(44, 44),
                              ),
                              icon: const Icon(
                                Icons.info_outline_rounded,
                                size: 18,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );

                final minContentHeight = artSize + _deckBudget(context);
                if (constraints.maxHeight >= minContentHeight) {
                  return SizedBox(
                    height: constraints.maxHeight,
                    child: Column(
                      children: [
                        const Spacer(),
                        artwork,
                        const Spacer(),
                        controlDeck,
                        const Spacer(),
                        bottomActions,
                      ],
                    ),
                  );
                }

                return SingleChildScrollView(
                  // The screen already pads the view by [screenPadding];
                  // adding more here only shrinks the phone content.
                  padding: EdgeInsets.zero,
                  child: Column(
                    children: [
                      artwork,
                      const SizedBox(height: 16),
                      controlDeck,
                      const SizedBox(height: 20),
                      bottomActions,
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    // The sheet outlives this view (see [_sheetOpen]): take it down with
    // the view, or a window widened to desktop keeps a phone sheet up over
    // a layout that has no sheets.
    final route = _sheetRoute;
    final navigator = _navigator;
    if (route != null && navigator != null && route.isActive) {
      _sheetOpen = false;
      _sheetRoute = null;
      navigator.removeRoute(route);
    }
    super.dispose();
  }
}
