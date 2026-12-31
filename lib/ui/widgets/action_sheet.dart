// Material 3 modal bottom sheet used in place of floating right-click /
// overflow popups on phones and compact viewports.
//
// Desktop keeps the anchored M3E popup menu; mobile and compact layouts route
// the exact same menu entries into this sheet so every action is thumb-
// reachable, shows which item is being acted on, and dismisses with a swipe.

import 'package:m3e_core/m3e_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/sys/platform_features.dart'
    show currentPlatform, isDesktop;
import 'package:nixietube/ui/theme.dart' show isCompactLayout;
import 'package:nixietube/ui/widgets/artwork_image.dart';
import 'package:nixietube/ui/widgets/haptic_dialog.dart' show showHapticSheet;

/// Top corner radius of the M3 modal action sheet.
const double _sheetRadius = 28;

/// Cap on the sheet's height as a fraction of the viewport, so even long
/// menus stay visually distinct when stacked over another sheet (Up next).
const double _maxSheetHeightFraction = 0.72;

/// Minimum height of each full-width action row.
const double _actionRowHeight = 52;

/// Icon size in each action row.
const double _actionIconSize = 22;

/// Disabled foreground opacity and header divider opacity.
const double _disabledAlpha = 0.38;
const double _dividerAlpha = 0.4;

/// True when overflow and long-press menus should open as a bottom sheet
/// instead of a floating desktop-style popup.
bool useMobileActionSheet(BuildContext context) =>
    isCompactLayout(context) || !isDesktop(currentPlatform());

/// Opens a Material 3 modal bottom sheet presenting [menuItems] (typically
/// `M3EMenuItemButton`s built by the existing menu helpers) with an optional
/// item header ([title], [subtitle], [artworkUrl]).
///
/// When the viewport widens into the desktop layout while the sheet is open,
/// the sheet is dismissed immediately.
Future<void> showActionSheet(
  BuildContext context, {
  required List<Widget> menuItems,
  String? title,
  String? subtitle,
  String? artworkUrl,
  String? squareCoverKey,
  VoidCallback? onClose,
}) {
  final scheme = Theme.of(context).colorScheme;
  final opened = showHapticSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    backgroundColor: scheme.surfaceContainerLow,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(_sheetRadius)),
    ),
    builder: (sheetContext) => _ActionSheetBody(
      menuItems: menuItems,
      title: title,
      subtitle: subtitle,
      artworkUrl: artworkUrl,
      squareCoverKey: squareCoverKey,
    ),
  );

  return opened.whenComplete(() => onClose?.call());
}

class _ActionSheetBody extends StatefulWidget {
  const _ActionSheetBody({
    required this.menuItems,
    this.title,
    this.subtitle,
    this.artworkUrl,
    this.squareCoverKey,
  });

  final List<Widget> menuItems;
  final String? title;
  final String? subtitle;
  final String? artworkUrl;
  final String? squareCoverKey;

  @override
  State<_ActionSheetBody> createState() => _ActionSheetBodyState();
}

class _ActionSheetBodyState extends State<_ActionSheetBody> {
  ModalRoute<void>? _route;
  NavigatorState? _navigator;
  bool _dismissing = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _navigator = Navigator.of(context, rootNavigator: true);
    _route = ModalRoute.of(context);
    if (!useMobileActionSheet(context) && !_dismissing) {
      _dismissing = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (useMobileActionSheet(context)) {
          _dismissing = false;

          return;
        }
        final route = _route;
        final navigator = _navigator;
        if (route != null && navigator != null && route.isActive) {
          navigator.removeRoute(route);
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final text = theme.textTheme;
    final maxHeight =
        MediaQuery.sizeOf(context).height * _maxSheetHeightFraction;
    final cleanTitle = widget.title?.trim() ?? '';
    final cleanSubtitle = widget.subtitle?.trim() ?? '';
    final hasHeader = cleanTitle.isNotEmpty || cleanSubtitle.isNotEmpty;

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (hasHeader) ...[
              Padding(
                padding: const EdgeInsets.only(left: 20, right: 20, bottom: 14),
                child: Row(
                  children: [
                    if (widget.artworkUrl != null ||
                        widget.squareCoverKey != null) ...[
                      ArtworkImage(
                        widget.artworkUrl,
                        squareCoverKey: widget.squareCoverKey,
                      ),
                      const SizedBox(width: 14),
                    ],
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (cleanTitle.isNotEmpty)
                            Text(
                              cleanTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: text.titleMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          if (cleanSubtitle.isNotEmpty) ...[
                            const SizedBox(height: 2),
                            Text(
                              cleanSubtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: text.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Divider(
                height: 1,
                thickness: 1,
                color: scheme.outlineVariant.withValues(alpha: _dividerAlpha),
              ),
              const SizedBox(height: 4),
            ],
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.only(bottom: 8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final item in widget.menuItems)
                      _buildEntry(context, item),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEntry(BuildContext context, Widget item) {
    if (item is! M3EMenuItemButton) return item;
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final onPressed = item.onPressed;
    final disabled = onPressed == null;
    final foreground = disabled
        ? scheme.onSurface.withValues(alpha: _disabledAlpha)
        : scheme.onSurface;
    final iconColor = disabled
        ? scheme.onSurfaceVariant.withValues(alpha: _disabledAlpha)
        : scheme.onSurfaceVariant;

    return InkWell(
      onTap: disabled
          ? null
          : () {
              Navigator.of(context).pop();
              onPressed();
            },
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: _actionRowHeight),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          child: Row(
            children: [
              if (item.leadingIcon case final leading?) ...[
                IconTheme.merge(
                  data: IconThemeData(
                    color: iconColor,
                    size: _actionIconSize,
                  ),
                  child: leading,
                ),
                const SizedBox(width: 16),
              ],
              Expanded(
                child: DefaultTextStyle.merge(
                  style: text.bodyLarge?.copyWith(color: foreground),
                  child: item.child ?? const SizedBox.shrink(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
