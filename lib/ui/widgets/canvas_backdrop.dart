// Full-bleed muted looping Spotify Canvas video backdrop for Now Playing.
//
// Renders behind the Now Playing controls and fades in smoothly once the
// `.cnvs.mp4` stream is ready. Always muted and opened with
// `mixWithOthers: true` so it never steals audio focus from music playback,
// pauses automatically whenever music playback pauses, samples a 5x5 color
// palette from the decoded video frame so Now Playing's accent can follow
// the Canvas, and paints a palette-tinted readability scrim over the top bar
// and bottom control deck.

import 'dart:async' show StreamSubscription, Timer, unawaited;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:nixietube/sys/log.dart';
import 'package:nixietube/sys/platform_features.dart'
    show AppPlatform, currentPlatform;
import 'package:nixietube/ui/widgets/palette_backdrop.dart'
    show coverAccent, luminance, tameWashTint;
import 'package:video_player/video_player.dart';

/// Fade duration when a Canvas video becomes ready or clears.
const _canvasFadeDuration = Duration(milliseconds: 420);

/// Buffer cap for the long-lived Linux mpv Canvas player (4 MB instead of
/// libmpv's 32 MB default — Canvas loops are short muted MP4 clips).
const _linuxCanvasBufferBytes = 4 * 1024 * 1024;

/// Polling cadence after `open()` finishes while waiting for the new clip's
/// dimensions to arrive (guards against missed stream events on cached clips).
const _linuxReadyCheckInterval = Duration(milliseconds: 250);

/// Fallback video dimensions when a stream reports zero size before its first
/// frame lands (standard 9:16 Spotify Canvas ratio).
const _fallbackCanvasSize = Size(720, 1280);

/// Delays for sampling the first non-black video frame into a 5x5 palette.
const _initialSampleDelay = Duration(milliseconds: 350);
const _retrySampleDelay = Duration(milliseconds: 650);

/// Low pixel ratio used with `RenderRepaintBoundary.toImage`: yields a small
/// ~20x40 RGBA buffer in a few milliseconds, plenty for a 5x5 average grid.
const _samplePixelRatio = 0.05;

/// Grid dimensions matching `coverBands` / `PaletteBackdrop` (5x5 = 25 cells).
const _gridSize = 5;
const _rgbaStride = 4;
const _alphaOffset = 3;
const _channelMax = 255;
const _hexRadix = 16;

/// Minimum average luminance for a sampled frame to count as real content
/// rather than a black fade-in or uninitialized surface.
const _minUsableFrameLuminance = 0.03;

/// Maximum cached Canvas palettes held in memory.
const _maxCachedPalettes = 64;

/// How much of the darkened video palette tint is mixed into the black scrim.
const _scrimTintMix = 0.28;

/// Adaptive flat scrim bounds: dark moody videos stay punchier while bright
/// daylight frames darken enough to protect foreground legibility.
const _mobileScrimMinAlpha = 0.38;
const _mobileScrimMaxAlpha = 0.66;
const _mobileScrimDefaultAlpha = 0.52;
const _desktopScrimMinAlpha = 0.56;
const _desktopScrimMaxAlpha = 0.76;
const _desktopScrimDefaultAlpha = 0.66;
const _scrimLumFloor = 0.12;
const _scrimLumSpan = 0.43;

/// In-memory cache of extracted 5x5 Canvas palettes keyed by video URL.
final Map<String, List<Color>> _canvasPaletteCache = <String, List<Color>>{};

/// Samples an RGBA pixel buffer of [width]x[height] into a 5x5 grid of 25
/// averaged colors matching `coverBands` / `PaletteBackdrop`.
///
/// Returns null if the buffer is empty, transparent, or near-black (e.g. a
/// black fade-in or uninitialized frame).
List<Color>? sampleCanvasGridPalette(Uint8List rgba, int width, int height) {
  if (width <= 0 || height <= 0) return null;
  if (rgba.length < width * height * _rgbaStride) return null;

  final cells = <Color>[];
  var totalLum = 0.0;
  var opaquePixels = 0;

  for (var gy = 0; gy < _gridSize; gy++) {
    final yStart = (gy * height) ~/ _gridSize;
    final yEnd = ((gy + 1) * height) ~/ _gridSize;
    final safeYEnd = yEnd > yStart ? yEnd : yStart + 1;

    for (var gx = 0; gx < _gridSize; gx++) {
      final xStart = (gx * width) ~/ _gridSize;
      final xEnd = ((gx + 1) * width) ~/ _gridSize;
      final safeXEnd = xEnd > xStart ? xEnd : xStart + 1;

      var redTotal = 0;
      var greenTotal = 0;
      var blueTotal = 0;
      var count = 0;

      for (var y = yStart; y < safeYEnd && y < height; y++) {
        for (var x = xStart; x < safeXEnd && x < width; x++) {
          final offset = (y * width + x) * _rgbaStride;
          final a = rgba[offset + _alphaOffset];
          if (a == 0) continue;
          redTotal += rgba[offset];
          greenTotal += rgba[offset + 1];
          blueTotal += rgba[offset + 2];
          count++;
          opaquePixels++;
        }
      }

      if (count == 0) {
        cells.add(Colors.black);
      } else {
        final color = Color.fromRGBO(
          (redTotal / count).round().clamp(0, _channelMax),
          (greenTotal / count).round().clamp(0, _channelMax),
          (blueTotal / count).round().clamp(0, _channelMax),
          1,
        );
        totalLum += luminance(color);
        cells.add(color);
      }
    }
  }

  if (opaquePixels == 0) return null;
  final avgLum = totalLum / cells.length;
  if (avgLum < _minUsableFrameLuminance) return null;

  return cells;
}

/// Computes a deep scrim base color tinted subtly with [palette] (or pure
/// black when [palette] is empty).
Color canvasScrimBaseColor(List<Color>? palette) {
  if (palette == null || palette.isEmpty) return Colors.black;
  var redTotal = 0.0;
  var greenTotal = 0.0;
  var blueTotal = 0.0;
  for (final c in palette) {
    redTotal += c.r * _channelMax;
    greenTotal += c.g * _channelMax;
    blueTotal += c.b * _channelMax;
  }
  final avg = Color.fromRGBO(
    (redTotal / palette.length).round().clamp(0, _channelMax),
    (greenTotal / palette.length).round().clamp(0, _channelMax),
    (blueTotal / palette.length).round().clamp(0, _channelMax),
    1,
  );
  final tamed = tameWashTint(avg);

  return Color.lerp(Colors.black, tamed, _scrimTintMix) ?? Colors.black;
}

/// Computes an adaptive flat scrim opacity for [palette]: darker on bright
/// video frames and lighter on already-dark ones.
double adaptiveCanvasScrimAlpha(List<Color>? palette, {required bool compact}) {
  if (palette == null || palette.isEmpty) {
    return compact ? _mobileScrimDefaultAlpha : _desktopScrimDefaultAlpha;
  }
  var totalLum = 0.0;
  for (final c in palette) {
    totalLum += luminance(c);
  }
  final avgLum = totalLum / palette.length;
  final t = ((avgLum - _scrimLumFloor) / _scrimLumSpan).clamp(0.0, 1.0);
  if (compact) {
    return _mobileScrimMinAlpha +
        (_mobileScrimMaxAlpha - _mobileScrimMinAlpha) * t;
  }

  return _desktopScrimMinAlpha +
      (_desktopScrimMaxAlpha - _desktopScrimMinAlpha) * t;
}

/// Signature for replacing the live [VideoPlayer] in widget tests.
typedef CanvasVideoBuilder = Widget Function(
  BuildContext context,
  String url,
  bool playing,
);

/// Looping silent video backdrop for a track's Spotify Canvas.
class CanvasBackdrop extends StatefulWidget {
  /// Creates a backdrop for [url] that plays while [enabled] and [playing].
  const CanvasBackdrop({
    super.key,
    required this.url,
    required this.playing,
    required this.enabled,
    this.windowVisible = true,
    this.compact = true,
    this.alignment = Alignment.center,
    this.showScrim = true,
    this.fadeIn = true,
    this.scrimPalette,
    this.onReadyChanged,
    this.onPaletteExtracted,
    this.videoBuilder,
  });

  /// Direct `.cnvs.mp4` URL, or null when the current track has no Canvas.
  final String? url;

  /// Whether music playback is currently active; pauses the loop when false.
  final bool playing;

  /// Whether Canvas rendering is allowed (setting enabled and motion not
  /// reduced).
  final bool enabled;

  /// Whether the host window is currently visible (desktop tray/minimize
  /// signal complementing `AppLifecycleState`).
  final bool windowVisible;

  /// True on mobile/compact layouts (leaves a vivid hero window above the
  /// bottom control deck); false on desktop (uniform darker veil for panes).
  final bool compact;

  /// Alignment used when cropping the video to fill its box.
  final AlignmentGeometry alignment;

  /// Whether to paint the uniform adaptive readability scrim on top of the
  /// video. Desktop callers can turn this off to paint a directional darkening
  /// gradient across the stage instead.
  final bool showScrim;

  /// Whether [CanvasBackdrop] manages its own fade-in opacity. Set to false
  /// when a parent fades the video and its overlay in together as one layer.
  final bool fadeIn;

  /// Optional palette used to tint the readability scrim instead of flat black.
  final List<Color>? scrimPalette;

  /// Called whenever the Canvas transitions between visible/ready and hidden.
  final ValueChanged<bool>? onReadyChanged;

  /// Called once a usable 5x5 color palette has been sampled from the video
  /// frame (or retrieved from the in-memory cache).
  final ValueChanged<List<Color>>? onPaletteExtracted;

  /// Optional test seam replacing the platform [VideoPlayer].
  final CanvasVideoBuilder? videoBuilder;

  @override
  State<CanvasBackdrop> createState() => _CanvasBackdropState();
}

class _LinuxCanvasPool {
  _LinuxCanvasPool._();

  static final _LinuxCanvasPool instance = _LinuxCanvasPool._();
  static const _log = TaggedLog('canvas_backdrop');

  Player? _player;
  VideoController? _controller;
  Future<void>? _configureFuture;
  int _nextToken = 0;
  int _activeToken = 0;
  bool _desiredPlaying = false;

  Player get player => _ensureInitialized().$1;
  VideoController get controller => _ensureInitialized().$2;

  (Player, VideoController) _ensureInitialized() {
    final existingPlayer = _player;
    final existingController = _controller;
    if (existingPlayer != null && existingController != null) {
      return (existingPlayer, existingController);
    }
    final player = Player(
      configuration: const PlayerConfiguration(
        muted: true,
        bufferSize: _linuxCanvasBufferBytes,
      ),
    );
    final controller = VideoController(
      player,
      configuration: const VideoControllerConfiguration(hwdec: 'auto-safe'),
    );
    _player = player;
    _controller = controller;
    _configureFuture = _configure(player);

    return (player, controller);
  }

  Future<void> _configure(Player player) async {
    try {
      await player.setPlaylistMode(PlaylistMode.single);
      await player.setVolume(0);
      final platform = player.platform;
      if (platform is NativePlayer) {
        await platform.setProperty('aid', 'no');
        await platform.setProperty('sid', 'no');
      }
    } on Object catch (e) {
      _log.w('failed to configure Linux Canvas mpv player: $e');
    }
  }

  int claim({required bool play}) {
    _desiredPlaying = play;

    return _activeToken = ++_nextToken;
  }

  Future<void> open(String url, {required int token}) async {
    final (player, _) = _ensureInitialized();
    await _configureFuture;
    if (_activeToken != token) return;
    await player.open(Media(url), play: _desiredPlaying);
    // Re-apply in case play/pause toggled while `player.open` was awaiting
    // initialization or video controller attachment.
    if (_activeToken != token) return;
    if (_desiredPlaying) {
      await player.play();
    } else {
      await player.pause();
    }
  }

  Future<void> setPlaying({required int token, required bool playing}) async {
    if (_activeToken != token) return;
    _desiredPlaying = playing;
    final player = _player;
    if (player == null) return;
    if (playing) {
      await player.play();
    } else {
      await player.pause();
    }
  }

  Future<void> release(int token) async {
    if (_activeToken != token) return;
    _desiredPlaying = false;
    final player = _player;
    if (player == null) return;
    try {
      await player.pause();
      await player.stop();
    } on Object catch (e) {
      _log.d('Linux Canvas stop skipped: $e');
    }
  }
}

class _CanvasBackdropState extends State<CanvasBackdrop>
    with WidgetsBindingObserver {
  static const _log = TaggedLog('canvas_backdrop');

  final GlobalKey _frameBoundaryKey = GlobalKey();
  VideoPlayerController? _controller;
  Widget? _videoPlayerWidget;
  Size _videoSize = _fallbackCanvasSize;
  Widget? _linuxVideoWidget;
  int _linuxToken = 0;
  StreamSubscription<VideoParams>? _linuxParamsSub;
  StreamSubscription<Duration>? _linuxDurationSub;
  StreamSubscription<int?>? _linuxWidthSub;
  StreamSubscription<String>? _linuxErrorSub;
  Timer? _linuxReadyTimer;
  Timer? _sampleTimer;
  bool _ready = false;
  bool _appForeground = true;
  int _loadGen = 0;

  bool get _useLinuxPool => currentPlatform() == AppPlatform.linux;

  bool get _shouldPlay =>
      widget.playing && _appForeground && widget.windowVisible;

  static bool _isForegroundState(AppLifecycleState? state) =>
      state == null ||
      (state != AppLifecycleState.hidden &&
          state != AppLifecycleState.paused &&
          state != AppLifecycleState.detached);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final nextForeground = _isForegroundState(state);
    if (_appForeground == nextForeground) return;
    _appForeground = nextForeground;
    _syncPlayback();
  }

  void _onControllerValue() {
    final controller = _controller;
    if (controller == null || !mounted) return;
    final rawSize = controller.value.size;
    final nextSize = (rawSize.width > 0 && rawSize.height > 0)
        ? rawSize
        : _fallbackCanvasSize;
    if (nextSize != _videoSize) {
      setState(() => _videoSize = nextSize);
    }
  }

  void _cancelLinuxWatchers() {
    unawaited(_linuxParamsSub?.cancel());
    _linuxParamsSub = null;
    unawaited(_linuxDurationSub?.cancel());
    _linuxDurationSub = null;
    unawaited(_linuxWidthSub?.cancel());
    _linuxWidthSub = null;
    unawaited(_linuxErrorSub?.cancel());
    _linuxErrorSub = null;
    _linuxReadyTimer?.cancel();
    _linuxReadyTimer = null;
  }

  void _releaseLinux() {
    _cancelLinuxWatchers();
    _linuxVideoWidget = null;
    final token = _linuxToken;
    _linuxToken = 0;
    if (token != 0) {
      unawaited(_LinuxCanvasPool.instance.release(token));
    }
  }

  void _releaseController() {
    _releaseLinux();
    final previous = _controller;
    _controller = null;
    _videoPlayerWidget = null;
    _videoSize = _fallbackCanvasSize;
    if (previous != null) {
      previous.removeListener(_onControllerValue);
      unawaited(previous.dispose());
    }
  }

  String? get _activeUrl {
    if (!widget.enabled) return null;
    final url = widget.url;
    if (url == null || url.isEmpty) return null;

    return url;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _appForeground = _isForegroundState(WidgetsBinding.instance.lifecycleState);
    final url = _activeUrl;
    if (widget.videoBuilder != null) {
      _setReady(url != null);
    } else if (url != null) {
      unawaited(_open(url));
    }
  }

  @override
  void didUpdateWidget(CanvasBackdrop old) {
    super.didUpdateWidget(old);
    final url = _activeUrl;
    if (widget.videoBuilder != null) {
      _setReady(url != null);

      return;
    }

    final urlChanged = old.url != widget.url;
    final enabledChanged = old.enabled != widget.enabled;
    if (urlChanged || enabledChanged) {
      if (url != null) {
        unawaited(_open(url));
      } else {
        _clearController();
      }

      return;
    }

    if (old.alignment != widget.alignment && _linuxVideoWidget != null) {
      _linuxVideoWidget = _buildLinuxVideoWidget();
    }

    if (old.playing != widget.playing ||
        old.windowVisible != widget.windowVisible) {
      _syncPlayback();
    }
  }

  Widget _buildLinuxVideoWidget() {
    final pool = _LinuxCanvasPool.instance;
    final alignment = widget.alignment;

    return SizedBox.expand(
      child: Video(
        controller: pool.controller,
        fit: BoxFit.cover,
        alignment: alignment is Alignment ? alignment : Alignment.center,
        fill: Colors.transparent,
        controls: null,
        wakelock: false,
        pauseUponEnteringBackgroundMode: false,
      ),
    );
  }

  void _setReady(bool value) {
    if (_ready == value) return;
    _ready = value;
    final cb = widget.onReadyChanged;
    if (cb != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) cb(value);
      });
    }
  }

  Future<void> _openLinux(
    String url,
    int gen,
    List<Color>? cachedPalette,
  ) async {
    final pool = _LinuxCanvasPool.instance;
    final token = pool.claim(play: _shouldPlay);
    _linuxToken = token;
    // Keep the texture mounted even before `_ready` flips true so media_kit's
    // VideoOutput never deadlocks waiting for its first texture callback.
    if (mounted) {
      setState(() {
        _linuxVideoWidget = _buildLinuxVideoWidget();
        _setReady(false);
      });
    }

    var revealed = false;
    void markReady(int width, int height) {
      if (revealed || !mounted || gen != _loadGen || _activeUrl == null) {
        return;
      }
      revealed = true;
      _cancelLinuxWatchers();
      _log.i(
        'canvas video ready (${width}x$height, playing=$_shouldPlay, reused=true)',
      );
      unawaited(pool.setPlaying(token: token, playing: _shouldPlay));
      setState(() => _setReady(true));
      if (cachedPalette == null) {
        _schedulePaletteSample(url, gen, attempt: 0);
      }
    }

    // Attach listeners BEFORE `pool.open` so fast/cached clips never emit
    // their dimensions or duration before we start listening.
    _linuxParamsSub = pool.player.stream.videoParams.listen((params) {
      final w = params.w ?? 0;
      final h = params.h ?? 0;
      if (w > 0 && h > 0) markReady(w, h);
    });
    _linuxWidthSub = pool.player.stream.width.listen((width) {
      final w = width ?? 0;
      final h = pool.player.state.height ?? 0;
      if (w > 0 && h > 0) markReady(w, h);
    });
    _linuxDurationSub = pool.player.stream.duration.listen((duration) {
      if (duration <= Duration.zero) return;
      final w = pool.player.state.width ?? 0;
      final h = pool.player.state.height ?? 0;
      if (w > 0 && h > 0) markReady(w, h);
    });
    _linuxErrorSub = pool.player.stream.error.listen((error) {
      if (error.isEmpty) return;
      _log.w('Linux Canvas mpv error ($url): $error');
    });

    try {
      _log.i('loading canvas video: $url');
      await pool.open(url, token: token);
      if (!mounted || gen != _loadGen || _activeUrl == null) {
        unawaited(pool.release(token));

        return;
      }
      // Periodic check after `open()` returns in case the clip has the exact
      // same dimensions/duration or buffered slower than a single-shot timer.
      _linuxReadyTimer = Timer.periodic(_linuxReadyCheckInterval, (timer) {
        if (revealed || !mounted || gen != _loadGen || _activeUrl == null) {
          timer.cancel();

          return;
        }
        final w = pool.player.state.width ?? 0;
        final h = pool.player.state.height ?? 0;
        if (w > 0 && h > 0 && pool.player.state.duration > Duration.zero) {
          timer.cancel();
          markReady(w, h);
        }
      });
    } on Object catch (e) {
      _cancelLinuxWatchers();
      _log.w('canvas video failed to open ($url): $e');
      if (mounted && gen == _loadGen && _ready) {
        setState(() => _setReady(false));
      }
    }
  }

  Future<void> _open(String url) async {
    final gen = ++_loadGen;
    _sampleTimer?.cancel();
    _sampleTimer = null;
    if (_useLinuxPool) {
      _cancelLinuxWatchers();
      _setReady(false);
      final cachedPalette = _canvasPaletteCache[url];
      if (cachedPalette != null) _emitPalette(cachedPalette);
      await _openLinux(url, gen, cachedPalette);

      return;
    }

    _releaseController();
    if (_ready && mounted) {
      setState(() => _setReady(false));
    } else {
      _setReady(false);
    }

    // Publish a cached palette for this URL right away so reopening Now
    // Playing doesn't wait for another frame capture.
    final cachedPalette = _canvasPaletteCache[url];
    if (cachedPalette != null) {
      _emitPalette(cachedPalette);
    }

    VideoPlayerController? next;
    try {
      _log.i('loading canvas video: $url');
      next = VideoPlayerController.networkUrl(
        Uri.parse(url),
        videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
      );
      await next.initialize();
      await next.setLooping(true);
      await next.setVolume(0);
      if (!mounted || gen != _loadGen || _activeUrl == null) {
        unawaited(next.dispose());

        return;
      }
      _controller = next;
      final rawSize = next.value.size;
      _videoSize = (rawSize.width > 0 && rawSize.height > 0)
          ? rawSize
          : _fallbackCanvasSize;
      _videoPlayerWidget = VideoPlayer(next);
      next.addListener(_onControllerValue);
      if (_shouldPlay) {
        await next.play();
      }
      if (!mounted || gen != _loadGen) return;
      _log.i(
        'canvas video ready (${next.value.size.width.round()}x'
        '${next.value.size.height.round()}, playing=$_shouldPlay)',
      );
      setState(() => _setReady(true));
      if (cachedPalette == null) {
        _schedulePaletteSample(url, gen, attempt: 0);
      }
    } on Object catch (e) {
      _log.w('canvas video failed to open ($url): $e');
      if (next != null) unawaited(next.dispose());
      if (mounted && gen == _loadGen && _ready) {
        setState(() => _setReady(false));
      }
    }
  }

  void _schedulePaletteSample(String url, int gen, {required int attempt}) {
    _sampleTimer?.cancel();
    final delay = attempt == 0 ? _initialSampleDelay : _retrySampleDelay;
    _sampleTimer = Timer(delay, () {
      unawaited(_capturePalette(url, gen, attempt: attempt));
    });
  }

  Future<void> _capturePalette(
    String url,
    int gen, {
    required int attempt,
  }) async {
    if (!mounted || gen != _loadGen || !_ready) return;
    final ctx = _frameBoundaryKey.currentContext;
    final render = ctx?.findRenderObject();
    if (render is! RenderRepaintBoundary) return;

    ui.Image? image;
    try {
      image = await render.toImage(pixelRatio: _samplePixelRatio);
      final data = await image.toByteData();
      if (!mounted || gen != _loadGen || data == null) return;
      final palette = sampleCanvasGridPalette(
        data.buffer.asUint8List(),
        image.width,
        image.height,
      );
      if (palette == null) {
        if (attempt == 0) {
          _schedulePaletteSample(url, gen, attempt: 1);
        }

        return;
      }
      if (_canvasPaletteCache.length >= _maxCachedPalettes) {
        final _ = _canvasPaletteCache.remove(_canvasPaletteCache.keys.first);
      }
      _canvasPaletteCache[url] = palette;
      final accent = coverAccent(palette);
      _log.i(
        'extracted canvas palette '
        '(accent=${accent != null ? '#${accent.toARGB32().toRadixString(_hexRadix)}' : 'neutral'})',
      );
      _emitPalette(palette);
    } on Object catch (e) {
      _log.d('canvas frame palette capture skipped: $e');
    } finally {
      image?.dispose();
    }
  }

  void _emitPalette(List<Color> palette) {
    final cb = widget.onPaletteExtracted;
    if (cb == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) cb(palette);
    });
  }

  void _syncPlayback() {
    if (_useLinuxPool) {
      if (_linuxToken != 0) {
        unawaited(
          _LinuxCanvasPool.instance.setPlaying(
            token: _linuxToken,
            playing: _shouldPlay,
          ),
        );
      }

      return;
    }
    final controller = _controller;
    if (controller == null || !_ready) return;
    if (_shouldPlay) {
      unawaited(controller.play());
    } else {
      unawaited(controller.pause());
    }
  }

  void _clearController() {
    _loadGen++;
    _sampleTimer?.cancel();
    _sampleTimer = null;
    _releaseController();
    _setReady(false);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _loadGen++;
    _sampleTimer?.cancel();
    _sampleTimer = null;
    _releaseController();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final url = _activeUrl;
    if (url == null) {
      return const SizedBox.shrink();
    }

    Widget? media;
    if (widget.videoBuilder case final builder?) {
      media = builder(context, url, widget.playing);
    } else if (_linuxVideoWidget case final linuxWidget?) {
      media = linuxWidget;
    } else if (_videoPlayerWidget case final playerWidget? when _ready) {
      // Size updates are tracked by `_onControllerValue` so buffering/position
      // ticks from `VideoPlayerController` never rebuild the video subtree.
      media = SizedBox.expand(
        child: FittedBox(
          fit: BoxFit.cover,
          alignment: widget.alignment,
          clipBehavior: Clip.hardEdge,
          child: SizedBox(
            width: _videoSize.width,
            height: _videoSize.height,
            child: playerWidget,
          ),
        ),
      );
    }

    final scrimBase = canvasScrimBaseColor(widget.scrimPalette);
    final scrimAlpha = adaptiveCanvasScrimAlpha(
      widget.scrimPalette,
      compact: widget.compact,
    );

    final showVideo = media != null && _ready;
    final content = media == null
        ? const SizedBox.shrink()
        : Stack(
            fit: StackFit.expand,
            children: [
              RepaintBoundary(key: _frameBoundaryKey, child: media),
              if (widget.showScrim)
                AnimatedContainer(
                  duration: _canvasFadeDuration,
                  curve: Curves.easeOutCubic,
                  color: scrimBase.withValues(alpha: scrimAlpha),
                ),
            ],
          );

    return IgnorePointer(
      child: widget.fadeIn
          ? AnimatedOpacity(
              opacity: showVideo ? 1.0 : 0.0,
              duration: _canvasFadeDuration,
              curve: Curves.easeOutCubic,
              child: content,
            )
          : content,
    );
  }
}
