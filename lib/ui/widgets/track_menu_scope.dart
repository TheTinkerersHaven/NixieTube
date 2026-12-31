// One track menu at a time across the app.
//
// Every track row and rail card owns an [M3EMenuController], but an
// [M3EMenuAnchor] only closes sibling submenus of the same parent — two
// separate anchors can both stay open. Right-clicking another row while a
// menu is open would otherwise either stack a second menu or have the
// first menu's dismiss barrier swallow the click. The coordinator makes
// the newest menu win: opening one closes whichever menu is open.

import 'dart:async' show unawaited;

import 'package:m3e_core/m3e_core.dart';
import 'package:material_ui/material_ui.dart';

import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/sys/haptics.dart';
import 'package:nixietube/ui/theme.dart';
import 'package:nixietube/ui/widgets/action_sheet.dart';
import 'package:nixietube/ui/widgets/track_row.dart';

/// Exact vertical offset cancelling `M3EMenuTokens.anchorGap` (8.0) so a
/// cursor-anchored menu opens directly at the pointer pixel rather than
/// floating 8 dp away.
const Offset cursorMenuAlignmentOffset = Offset(0, -8);

/// Tracks the currently open track/context menu and optionally hosts one
/// root-overlay [M3EMenuAnchor] at window origin `(0, 0)` so menus opened
/// from inside nested navigators (such as the desktop page area beside the
/// rail) always land at the exact cursor position.
class TrackMenuCoordinator extends ChangeNotifier {
  M3EMenuController? _active;
  M3EMenuController? _previous;
  VoidCallback? _rootOpen;
  VoidCallback? _rootClose;
  List<Widget> _rootItems = const [];
  M3EMenuStyle? _rootStyle;
  Offset? _rootPosition;
  VoidCallback? _rootOnClose;
  bool _hasRootAnchor = false;

  /// Controllers whose anchor is currently mounted. A target drops its
  /// anchor while another menu is active, so opening has to wait for the
  /// rebuild that mounts it again.
  final Set<M3EMenuController> _mounted = {};

  /// The controller of the menu that is open, or null when none is.
  M3EMenuController? get active => _active;

  /// Whether a root-overlay anchor is mounted in the window stack.
  bool get hasRootAnchor => _hasRootAnchor;

  /// Current menu items for the root-overlay anchor.
  List<Widget> get rootItems => _rootItems;

  /// Current menu style for the root-overlay anchor.
  M3EMenuStyle? get rootStyle => _rootStyle;

  /// Current global cursor/button offset for the root-overlay anchor.
  Offset? get rootPosition => _rootPosition;

  /// Registers the root-overlay anchor callbacks (called by
  /// [TrackMenuRootAnchor]).
  void attachRoot({
    required VoidCallback onOpen,
    required VoidCallback onClose,
  }) {
    _rootOpen = onOpen;
    _rootClose = onClose;
    _hasRootAnchor = true;
  }

  /// Detaches the root-overlay anchor when unmounted.
  void detachRoot() {
    _rootOpen = null;
    _rootClose = null;
    _hasRootAnchor = false;
  }

  /// Opens a menu on the root overlay at [globalPosition], closing any other
  /// open menu first.
  void openRoot({
    required List<Widget> items,
    required Offset globalPosition,
    M3EMenuStyle? style,
    VoidCallback? onClose,
  }) {
    if (_active != null) {
      _previous = _active;
      _active = null;
      notifyListeners();
    }
    _rootOnClose?.call();
    _rootItems = items;
    _rootStyle = style;
    _rootPosition = globalPosition;
    _rootOnClose = onClose;
    _rootOpen?.call();
  }

  /// Notifies the coordinator that the root-overlay menu closed.
  void notifyRootClosed() {
    final cb = _rootOnClose;
    _rootOnClose = null;
    _rootPosition = null;
    cb?.call();
  }

  /// True when [controller]'s anchor should be removed: it is the menu
  /// that was just replaced, and its overlay has to go at once.
  bool shouldDropAnchor(M3EMenuController controller) =>
      identical(_previous, controller) && !identical(_active, controller);

  /// Records whether [controller]'s anchor is in the tree. Called from
  /// build (a plain set mutation, no notification).
  void setMounted(M3EMenuController controller, bool mounted) {
    if (mounted) {
      _mounted.add(controller);
    } else {
      _mounted.remove(controller);
    }
  }

  /// Opens [controller] at [position], closing the menu that is open.
  ///
  /// The previous target drops its anchor on the rebuild below, which
  /// removes its overlay at once: letting it animate out would make it
  /// jump, because [M3EMenuController.close] clears the anchor position
  /// that the overlay was laid out from.
  void open(M3EMenuController controller, {Offset? position}) {
    _rootClose?.call();
    final previous = _active;
    if (!identical(previous, controller)) {
      _previous = previous;
      _active = controller;
      notifyListeners();
    }
    if (_mounted.contains(controller)) {
      controller.open(position: position);

      return;
    }
    // The target mounts its anchor on the rebuild above; opening before
    // it is attached would be dropped, so wait for the next frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!identical(_active, controller)) return;
      if (!_mounted.contains(controller)) return;
      controller.open(position: position);
    });
  }

  /// Closes any open menu (root overlay or local anchor).
  void closeActive() {
    _rootClose?.call();
    final active = _active;
    if (active != null) {
      _previous = active;
      _active = null;
      notifyListeners();
    }
  }

  /// Forgets [controller] when its menu closes.
  void close(M3EMenuController controller) {
    if (!identical(_active, controller)) return;
    _active = null;
    _previous = null;
    notifyListeners();
  }
}

/// Provides the app-wide [TrackMenuCoordinator] to track menus.
class TrackMenuScope extends InheritedWidget {
  /// Provides `coordinator` to the track menus below, which then open one
  /// menu between them.
  const TrackMenuScope({
    super.key,
    required this.coordinator,
    required super.child,
  });

  /// The coordinator above [context], or null when no scope is present
  /// (a bare widget test): callers then open their own menu directly.
  static TrackMenuCoordinator? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<TrackMenuScope>()?.coordinator;

  /// The coordinator that decides which menu is open; it outlives the
  /// scope, so the scope itself never notifies.
  final TrackMenuCoordinator coordinator;

  @override
  bool updateShouldNotify(TrackMenuScope oldWidget) => false;
}

/// Opens [controller] through the app coordinator when one is available.
void openTrackMenu(
  BuildContext context,
  M3EMenuController controller, {
  Offset? position,
}) {
  final coordinator = TrackMenuScope.maybeOf(context);
  if (coordinator == null) {
    controller.open(position: position);
  } else {
    coordinator.open(controller, position: position);
  }
}

/// Opens [items] on the root overlay at [globalPosition] when
/// [TrackMenuRootAnchor] is mounted (exact cursor placement even inside nested
/// navigators). Returns false when no root anchor is present so bare widget
/// tests can fall back to their local [M3EMenuAnchor].
bool openRootContextMenu(
  BuildContext context, {
  required List<Widget> items,
  required Offset globalPosition,
  M3EMenuStyle? style,
  VoidCallback? onClose,
}) {
  final coordinator = TrackMenuScope.maybeOf(context);
  if (coordinator == null || !coordinator.hasRootAnchor) return false;
  coordinator.openRoot(
    items: items,
    globalPosition: globalPosition,
    style: style,
    onClose: onClose,
  );

  return true;
}

/// Single window-root menu anchor positioned at `(0, 0)` so every right-click
/// and overflow menu renders in true window coordinates on the root overlay.
class TrackMenuRootAnchor extends StatefulWidget {
  /// Mounts inside the top-level window [Stack] (above nested navigators).
  const TrackMenuRootAnchor({super.key});

  @override
  State<TrackMenuRootAnchor> createState() => _TrackMenuRootAnchorState();
}

class _TrackMenuRootAnchorState extends State<TrackMenuRootAnchor> {
  final M3EMenuController _controller = M3EMenuController();
  TrackMenuCoordinator? _coordinator;
  Size? _lastWindowSize;

  void _openFromCoordinator() {
    if (!mounted) return;
    final pos = _coordinator?.rootPosition;
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _controller.open(position: pos);
    });
  }

  void _closeFromCoordinator() {
    if (_controller.isOpen) _controller.close();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = TrackMenuScope.maybeOf(context);
    if (!identical(next, _coordinator)) {
      _coordinator?.detachRoot();
      _coordinator = next;
      _coordinator?.attachRoot(
        onOpen: _openFromCoordinator,
        onClose: _closeFromCoordinator,
      );
    }
    final size = MediaQuery.sizeOf(context);
    if (_lastWindowSize != null && _lastWindowSize != size) {
      if (_controller.isOpen || _coordinator?.active != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          _coordinator?.closeActive();
          if (_controller.isOpen) _controller.close();
        });
      }
    }
    _lastWindowSize = size;
  }

  @override
  void dispose() {
    _coordinator?.detachRoot();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final coordinator = _coordinator;

    return Positioned(
      left: 0,
      top: 0,
      width: 0,
      height: 0,
      child: M3EMenuAnchor(
        controller: _controller,
        style: coordinator?.rootStyle,
        alignmentOffset: cursorMenuAlignmentOffset,
        menuChildren: coordinator?.rootItems ?? const [],
        onClose: () => _coordinator?.notifyRootClosed(),
        consumeOutsideTaps: false,
        builder: (_, _, _) => const SizedBox.shrink(),
      ),
    );
  }
}

/// Clears [controller] from the app coordinator when its menu closes.
void closeTrackMenu(BuildContext context, M3EMenuController controller) {
  TrackMenuScope.maybeOf(context)?.close(controller);
}

/// State plumbing shared by every widget that hosts a track menu.
///
/// Owns the menu controller, keeps it registered with the app
/// coordinator, and rebuilds only when its anchor has to appear or
// disappear. Hosts add their own key to the subtree that must survive
// the swap (see [menuChildKey]).
mixin TrackMenuHost<T extends StatefulWidget> on State<T> {
  /// The menu this host opens.
  late final M3EMenuController menuController = M3EMenuController();

  /// Key for the subtree that moves in and out of the menu anchor, so
  /// reparenting it preserves state (notably decoded artwork).
  final GlobalKey menuChildKey = GlobalKey();

  TrackMenuCoordinator? _coordinator;
  bool _anchorVisible = true;

  /// Whether the anchor is currently in the tree.
  bool get anchorVisible => _anchorVisible;

  /// Whether the anchor should be in the tree: every host except the
  /// menu that was just replaced.
  bool get anchorWanted =>
      !(_coordinator?.shouldDropAnchor(menuController) ?? false);

  @override
  void initState() {
    super.initState();
    _coordinator = TrackMenuScope.maybeOf(context);
    _coordinator?.addListener(_onCoordinatorChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final coordinator = TrackMenuScope.maybeOf(context);
    if (!identical(coordinator, _coordinator)) {
      _coordinator?.removeListener(_onCoordinatorChanged);
      _coordinator = coordinator;
      _coordinator?.addListener(_onCoordinatorChanged);
    }
  }

  @override
  void dispose() {
    _coordinator?.removeListener(_onCoordinatorChanged);
    _coordinator?.setMounted(menuController, false);
    menuController.dispose();
    super.dispose();
  }

  void _onCoordinatorChanged() {
    if (!mounted) return;
    final visible = !(_coordinator?.shouldDropAnchor(menuController) ?? false);
    if (visible == _anchorVisible) return;
    setState(() => _anchorVisible = visible);
  }

  /// Records whether the anchor is in the tree. Call from build, after
  // computing visibility; a plain set mutation, no notification.
  void updateAnchorVisibility(bool visible) {
    _anchorVisible = visible;
    _coordinator?.setMounted(menuController, visible);
  }
}

///
/// Used by track rows, rail cards, quick-pick tiles and the song cards in
/// mixed shelves — anything that stands for one song. Set [enabled] to
/// false for hosts that own their own menu.
class TrackMenuTarget extends StatefulWidget {
  /// Wraps `child` so a right-click over it — or a long press on touch —
  /// opens the menu for `track`.
  const TrackMenuTarget({
    super.key,
    required this.track,
    required this.child,
    this.showPlaylists = true,
    this.enabled = true,
  });

  /// The song the menu acts on.
  final Track track;

  /// The widget the menu is anchored to, and the one on screen.
  final Widget child;

  /// Whether the menu offers adding the track to a playlist.
  final bool showPlaylists;

  /// Whether the menu is armed: false hands `child` back with no gesture
  /// behind it.
  final bool enabled;

  @override
  State<TrackMenuTarget> createState() => _TrackMenuTargetState();
}

class _TrackMenuTargetState extends State<TrackMenuTarget>
    with TrackMenuHost<TrackMenuTarget> {
  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    final showAnchor = anchorWanted;
    // While the previous menu is being replaced, drop the anchor: its
    // dispose removes the overlay immediately, with no jumpy close.
    updateAnchorVisibility(showAnchor);
    // A touch host has no hover for the ⋮ and no right-click: press and
    // hold opens the same menu at the press point, at any width — a
    // tablet or a sideways phone takes the wide layout and keeps the hold.
    // The variable carries the type: the closure is one arm of a
    // conditional whose other arm is null, so nothing else supplies it.
    final void Function(LongPressStartDetails)? longPress =
        holdOpensMenu(
          context,
        )
        ? (details) {
            Haptics.longPress();
            if (useMobileActionSheet(context)) {
              unawaited(
                showActionSheet(
                  context,
                  menuItems: trackMenuItems(
                    context,
                    widget.track,
                    showPlaylists: widget.showPlaylists,
                  ),
                  title: widget.track.title,
                  subtitle: widget.track.artistNames(),
                  artworkUrl: widget.track.displayArtwork,
                  squareCoverKey: widget.track.videoId,
                ),
              );

              return;
            }
            openTrackMenu(
              context,
              menuController,
              position: details.localPosition,
            );
          }
        : null;
    Widget wrap(Widget child) => GestureDetector(
      onSecondaryTapDown: (details) {
        Haptics.contextClick();
        final items = trackMenuItems(
          context,
          widget.track,
          showPlaylists: widget.showPlaylists,
        );
        if (openRootContextMenu(
          context,
          items: items,
          globalPosition: details.globalPosition,
        )) {
          return;
        }
        openTrackMenu(
          context,
          menuController,
          position: details.localPosition,
        );
      },
      onLongPressStart: longPress,
      child: child,
    );
    final child = KeyedSubtree(key: menuChildKey, child: widget.child);
    if (!showAnchor) return wrap(child);

    return wrap(
      M3EMenuAnchor(
        controller: menuController,
        alignmentOffset: cursorMenuAlignmentOffset,
        menuChildren: trackMenuItems(
          context,
          widget.track,
          showPlaylists: widget.showPlaylists,
        ),
        builder: (ctx, controller, _) => child,
        onClose: () => closeTrackMenu(context, menuController),
        // Translucent so a right-click on another tile reaches it; the
        // coordinator closes this menu as the new one opens.
        consumeOutsideTaps: false,
        child: child,
      ),
    );
  }
}
