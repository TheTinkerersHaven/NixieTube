// System tray integration (desktop): tray icon with transport
// controls, window show/hide on click, and quit. The window close
// button hides to the tray instead of quitting; Quit lives in the
// tray menu (and MPRIS) so playback survives closing the window.
//
// Resource-light by design: the cookie icon re-renders only when
// the theme colors move, and the Play label plus tooltip update only
// when the track or play state changes — never on progress ticks.
// Controller calls are safe no-ops without a loaded track, so menu
// items stay live instead of churning enabled states.

import 'dart:async';
import 'dart:io' show File, Platform;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart' show Color, ColorScheme;
import 'package:nativeapi/nativeapi.dart'
    show
        Application,
        ListenerId,
        Window,
        WindowCloseRequestedEvent,
        WindowEvent,
        WindowFocusedEvent,
        WindowMaximizedEvent,
        WindowMinimizedEvent,
        WindowOcclusionChangedEvent,
        WindowOcclusionState,
        WindowRestoredEvent;
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/core/player/player_controller.dart';
import 'package:nixietube/core/player/player_state.dart';
import 'package:nixietube/sys/log.dart';
import 'package:nixietube/sys/paths.dart' show cacheDir;
import 'package:nixietube/sys/tray_icon.dart' show renderTrayIcon;
import 'package:nixietube/sys/updater.dart' show Updater;
import 'package:nixietube/ui/theme.dart' show buildTheme;
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart' show WindowManager;

/// Play/Pause menu label for [playing].
String trayPlayPauseLabel(bool playing) => playing ? 'Pause' : 'Play';

/// Tooltip for [track] (`Title — artists`), or the app name.
String trayTooltipFor(Track? track) {
  if (track == null) return 'NixieTube';
  final artists = track.artistNames().trim();
  if (artists.isEmpty) return track.title;

  return '${track.title} — $artists';
}

/// Menu refresh identity: track, title, or play state changed.
/// Position-only ticks map to the same key, so nothing native is
/// touched for progress.
class TrayMenuKey {
  /// Creates the key from the three things the menu shows: the play state, the
  /// track and its title.
  const TrayMenuKey({
    required this.playing,
    required this.videoId,
    required this.title,
  });

  /// The key for `s`, so a state that only moved the playback position compares
  /// equal to the one before it.
  factory TrayMenuKey.of(PlayerState s) => TrayMenuKey(
    playing: s.playing,
    videoId: s.current?.videoId,
    title: s.current?.title,
  );

  /// Whether the player was playing when the key was taken; it decides which
  /// way the Play/Pause label reads.
  final bool playing;

  /// The playing track's video id, null while nothing is loaded.
  final String? videoId;

  /// The playing track's title, null while nothing is loaded.
  final String? title;

  @override
  int get hashCode => Object.hash(playing, videoId, title);

  @override
  bool operator ==(Object other) =>
      other is TrayMenuKey &&
      other.playing == playing &&
      other.videoId == videoId &&
      other.title == title;
}

/// System tray integration: transport menu, show/hide and quit,
/// driven by player states. Construct, then `start`; `dispose`
/// tears everything down. All native calls are best-effort so the
/// tray can never break startup.
const _log = TaggedLog('tray');

/// The icon is rendered this large and the compositor downscales it for the
/// tray, while the window icon stays sharp.
const _trayIconSizePx = 256;

/// An ARGB colour logs as [_argbHexDigits] digits of base [_argbRadix], so a
/// line can be pasted straight into a colour picker.
const _argbHexDigits = 8;
const _argbRadix = 16;

/// Keeps the tray icon and its menu in step with the player, and turns a window
/// close into a hide.
class TrayService {
  /// Creates the service for `controller`, quitting through `onQuit` and
  /// colouring the icon from `scheme`.
  TrayService({
    required PlayerController controller,
    required Future<void> Function() onQuit,
    required ValueListenable<ColorScheme?> scheme,
    void Function(bool visible)? onVisibilityChanged,
    Updater? updater,
  }) {
    _controller = controller;
    _onQuit = onQuit;
    _scheme = scheme;
    _onVisibilityChanged = onVisibilityChanged;
    _updater = updater ?? Updater();
  }

  late final PlayerController _controller;
  late final void Function(bool visible)? _onVisibilityChanged;
  bool _visible = true;

  void _setVisible(bool visible) {
    if (_visible == visible) return;
    _visible = visible;
    _onVisibilityChanged?.call(visible);
  }

  late final Future<void> Function() _onQuit;
  late final ValueListenable<ColorScheme?> _scheme;
  late final Updater _updater;

  StreamSubscription<PlayerState>? _sub;
  TrayIcon? _icon;
  Menu? _menu;
  MenuItem? _playPauseItem;
  ListenerId? _iconListenerId;
  Window? _window;
  ListenerId? _windowListenerId;
  final Map<MenuItem, ListenerId> _itemListeners = {};
  TrayMenuKey? _lastKey;
  Color? _lastIconBg;
  Color? _lastIconFg;
  bool? _lastIconPlaying;
  bool _started = false;

  /// Current scheme, falling back to the built-in one before the
  /// themed shell publishes (matches MaterialApp's own fallback).
  ColorScheme get _effectiveScheme => _scheme.value ?? buildTheme().colorScheme;

  /// Opens the tray and wires its icon, menu and window listener to the player;
  /// does nothing on a platform, or a host, without tray support.
  Future<void> start() async {
    if (_started) return;
    if (!(Platform.isLinux || Platform.isMacOS || Platform.isWindows)) {
      return;
    }
    // Close-to-tray does not depend on the icon existing: attach it before
    // the tray checks so a host with no tray support still hides the window
    // on close instead of losing its only quit path.
    _attachWindow();
    try {
      if (!TrayManager.instance.isSupported()) return;
      final icon = TrayIcon.create();
      if (icon == null) return;
      // Only mark a started tray once there is one: an early return used to
      // leave a host that gained tray support later without one for the
      // rest of the run.
      _started = true;
      _icon = icon;
      await _renderIcon(_effectiveScheme, playing: _controller.state.playing);
      icon.setTooltip('NixieTube');
      icon.setContextMenuTrigger(ContextMenuTrigger.rightClicked);
      final menu = Menu.create();
      if (menu == null) return;
      _menu = menu;
      MenuItem? add(String label, void Function() action) {
        final item = MenuItem.createWithLabelAndType(
          label,
          MenuItemType.normal,
        );
        if (item == null) return null;
        menu.addItem(item);
        _itemListeners[item] = item.addListener((event) {
          if (event is MenuItemClickedEvent && event.itemId == item.id) {
            action();
          }
        });

        return item;
      }

      _playPauseItem = add('Play', () => _controller.togglePlayPause());
      add('Previous', () => _controller.previous());
      add('Next', () => _controller.next());
      menu.addSeparator();
      add('Check for updates', () => unawaited(_checkForUpdates()));
      add('Show / Hide', toggleWindow);
      add('Quit', () => _onQuit());
      icon.setContextMenu(menu);
      _iconListenerId = icon.addListener((event) {
        switch (event) {
          case TrayIconClickedEvent():
            unawaited(toggleWindow());
          case TrayIconRightClickedEvent():
            icon.openContextMenu();
          case TrayIconDoubleClickedEvent():
            break;
        }
      });
      _scheme.addListener(_onScheme);
      _sub = _controller.states.listen(_onState);
      _onState(_controller.state);
    } on Object catch (_) {
      // Best-effort: the tray must never break startup.
    }
  }

  /// Detaches every listener and disposes the icon and menu; safe to call when
  /// nothing was ever started.
  void dispose() {
    unawaited(_sub?.cancel());
    _sub = null;
    try {
      _scheme.removeListener(_onScheme);
      final listenerId = _windowListenerId;
      final window = _window;
      if (window != null && listenerId != null) {
        window.removeListener(listenerId);
      }
      _windowListenerId = null;
      _window = null;
      final icon = _icon;
      if (icon != null) {
        final listenerId = _iconListenerId;
        if (listenerId != null) {
          icon.removeListener(listenerId);
        }
        icon.setContextMenu(null);
        icon.dispose();
      }
      for (final entry in _itemListeners.entries) {
        try {
          entry.key.removeListener(entry.value);
        } on Object catch (_) {}
        try {
          entry.key.dispose();
        } on Object catch (_) {}
      }
      _itemListeners.clear();
      _menu?.dispose();
    } on Object catch (_) {}
    _icon = null;
    _menu = null;
    _playPauseItem = null;
  }

  /// Shows the window when hidden, hides it when visible.
  Future<void> toggleWindow() async {
    try {
      final window = _window;
      if (window == null) return;
      if (window.isVisible) {
        window.hide();
        _setVisible(false);
      } else {
        window.show();
        window.focus();
        _setVisible(true);
      }
    } on Object catch (_) {}
  }

  /// Renders the cookie icon for [scheme] (tray + window icon),
  /// skipping redundant native sets when neither the colors nor the
  /// transport state moved. Rendered large: the compositor downscales
  /// for the tray while the window icon stays sharp.
  Future<void> _renderIcon(ColorScheme scheme, {required bool playing}) async {
    if (scheme.primary == _lastIconBg &&
        scheme.onPrimary == _lastIconFg &&
        playing == _lastIconPlaying &&
        _icon != null) {
      return;
    }
    _lastIconBg = scheme.primary;
    _lastIconFg = scheme.onPrimary;
    _lastIconPlaying = playing;
    _log.d(
      'rendering icon primary=#${scheme.primary.toARGB32().toRadixString(_argbRadix).padLeft(_argbHexDigits, '0')} playing=$playing',
    );
    try {
      final bytes = await renderTrayIcon(
        background: scheme.primary,
        foreground: scheme.onPrimary,
        playing: playing,
        size: _trayIconSizePx,
      );
      final file = File('${cacheDir().path}/tray-icon.png');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes, flush: true);
      final art = Image.fromFile(file.path);
      _icon?.icon = art;
      Application.instance.setIcon(file.path);
    } on Object catch (_) {}
  }

  /// Attaches the window listener that turns a close into a hide, once.
  void _attachWindow() {
    if (_windowListenerId != null) return;
    final window = WindowManager.instance.getCurrent();
    if (window == null) return;
    _window = window;
    _windowListenerId = window.addListener(_onWindowEvent);
  }

  void _onScheme() {
    unawaited(
      _renderIcon(_effectiveScheme, playing: _controller.state.playing),
    );
  }

  void _onState(PlayerState s) {
    final key = TrayMenuKey.of(s);
    if (key == _lastKey) return;
    final previous = _lastKey;
    final playingFlipped = previous != null && key.playing != previous.playing;
    _lastKey = key;
    try {
      _playPauseItem?.label = trayPlayPauseLabel(key.playing);
      // Some hosts snapshot the menu at open time: re-setting it
      // pushes the flipped Play/Pause label through. Only on flips,
      // so an open menu never flickers on track-only changes.
      if (playingFlipped) {
        final icon = _icon;
        final menu = _menu;
        if (icon != null && menu != null) icon.setContextMenu(menu);
      }
      _icon?.setTooltip(trayTooltipFor(s.current));
    } on Object catch (_) {}
    // The center glyph mirrors the transport state; the dedupe
    // inside skips track-only changes.
    unawaited(_renderIcon(_effectiveScheme, playing: key.playing));
  }

  /// Close hides to the tray; Quit stays in the tray menu. Also reports
  /// visibility transitions (minimize, restore, focus, occlusion) so
  /// expensive UI loops like Canvas video decoding pause reliably even on
  /// compositors that do not emit Flutter lifecycle events.
  void _onWindowEvent(WindowEvent event) {
    if (event is WindowCloseRequestedEvent) {
      event.request.cancel();
      _window?.hide();
      _setVisible(false);

      return;
    }
    if (event is WindowMinimizedEvent) {
      _setVisible(false);

      return;
    }
    if (event is WindowRestoredEvent ||
        event is WindowMaximizedEvent ||
        event is WindowFocusedEvent) {
      _setVisible(true);

      return;
    }
    if (event is WindowOcclusionChangedEvent) {
      switch (event.occlusionState) {
        case WindowOcclusionState.occluded:
          _setVisible(false);
        case WindowOcclusionState.visible:
          _setVisible(true);
        case WindowOcclusionState.unknown:
          break;
      }
    }
  }

  /// Checks GitHub for a newer release and, if found, downloads and
  /// atomically replaces the running AppImage. Silent on outcome — the
  /// update takes effect on the next launch. Best-effort: a failure is
  /// logged and the tray keeps working.
  Future<void> _checkForUpdates() async {
    final info = await _updater.checkForUpdates();
    if (info == null) return;
    await _updater.applyUpdate(info);
  }
}
