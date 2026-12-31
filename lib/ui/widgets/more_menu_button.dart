// The app's one overflow trigger.
//
// Every page and header ⋮ goes through [MoreMenuButton]: the same
// [M3EMenuAnchor], the same transparent icon button and the same tooltip,
// so the control cannot drift back into a filled chip or a text-styled
// button. A track row already anchors its menu to the row and opens it at
// the button's position (right-click and hold included), so it uses
// [moreMenuIcon], the same trigger without its own anchor.

import 'dart:async' show unawaited;

import 'package:m3e_core/m3e_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/ui/widgets/action_sheet.dart';
import 'package:nixietube/ui/widgets/track_menu_scope.dart';

/// The app's standard ⋮: a transparent icon button with the neutral
/// [Icons.more_vert_rounded] and a 'More actions' tooltip.
///
/// Hosts that anchor the menu themselves (a track row, whose menu is opened
/// at the button's position) use this directly; [MoreMenuButton] builds the
/// same button.
Widget moreMenuIcon({
  Key? key,
  required Color color,
  ButtonStyle? style,
  VoidCallback? onPressed,
  String tooltip = 'More actions',
}) {
  return IconButton(
    key: key,
    icon: const Icon(Icons.more_vert_rounded),
    tooltip: tooltip,
    style: style ?? ButtonStyle(foregroundColor: WidgetStatePropertyAll(color)),
    onPressed: onPressed,
  );
}

/// The overflow menu at a page or header's top right.
///
/// One component for every ⋮ that owns its menu: the anchor, the trigger
/// and the open haptic live here, so the control reads the same on the
/// album/playlist pages, the phone's Now Playing and the desktop's. Pass
/// [triggerStyle] to wear the header's glass circle (the desktop Now
/// Playing) instead of the flat default; the menu entries are the host's.
class MoreMenuButton extends StatefulWidget {
  /// Creates a menu whose trigger is the app's ⋮.
  const MoreMenuButton({
    super.key,
    required this.menuChildren,
    this.tooltip = 'More actions',
    this.menuStyle,
    this.onOpen,
    this.onClose,
    this.triggerStyle,
    this.sheetTitle,
    this.sheetSubtitle,
    this.sheetArtworkUrl,
    this.sheetSquareCoverKey,
  });

  /// The entries the menu shows; the host builds them, so a menu can
  /// reflect the current download or like state when it is opened.
  final List<Widget> menuChildren;

  /// The tooltip on the trigger.
  final String tooltip;

  /// The menu's own style, such as its maximum width.
  final M3EMenuStyle? menuStyle;

  /// Called when the menu opens, for the open haptic.
  final VoidCallback? onOpen;

  /// Called when the menu closes.
  final VoidCallback? onClose;

  /// Overrides the trigger's button style; the default is a flat icon
  /// button in [ColorScheme.onSurfaceVariant].
  final ButtonStyle? triggerStyle;

  /// Optional item title shown in the mobile action-sheet header.
  final String? sheetTitle;

  /// Optional subtitle shown in the mobile action-sheet header.
  final String? sheetSubtitle;

  /// Optional cover artwork URL shown in the mobile action-sheet header.
  final String? sheetArtworkUrl;

  /// Optional square-cover cache key for the mobile action-sheet header.
  final String? sheetSquareCoverKey;

  @override
  State<MoreMenuButton> createState() => _MoreMenuButtonState();
}

class _MoreMenuButtonState extends State<MoreMenuButton> {
  final M3EMenuController _controller = M3EMenuController();

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.onSurfaceVariant;
    if (useMobileActionSheet(context)) {
      return moreMenuIcon(
        color: color,
        style: widget.triggerStyle,
        tooltip: widget.tooltip,
        onPressed: () {
          widget.onOpen?.call();
          unawaited(
            showActionSheet(
              context,
              menuItems: widget.menuChildren,
              title: widget.sheetTitle,
              subtitle: widget.sheetSubtitle,
              artworkUrl: widget.sheetArtworkUrl,
              squareCoverKey: widget.sheetSquareCoverKey,
              onClose: widget.onClose,
            ),
          );
        },
      );
    }

    return M3EMenuAnchor(
      controller: _controller,
      style: widget.menuStyle,
      menuChildren: widget.menuChildren,
      onOpen: widget.onOpen,
      onClose: widget.onClose,
      builder: (context, controller, _) => moreMenuIcon(
        color: color,
        style: widget.triggerStyle,
        tooltip: widget.tooltip,
        onPressed: () {
          final box = context.findRenderObject() as RenderBox?;
          if (box != null && box.hasSize) {
            final anchorBottomRight = box.localToGlobal(
              Offset(box.size.width, box.size.height),
            );
            if (openRootContextMenu(
              context,
              items: widget.menuChildren,
              globalPosition: anchorBottomRight,
              style: widget.menuStyle,
              onClose: widget.onClose,
            )) {
              widget.onOpen?.call();

              return;
            }
          }
          if (controller.isOpen) {
            controller.close();
          } else {
            controller.open();
          }
        },
      ),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }
}
