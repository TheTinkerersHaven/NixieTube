// Dialog and sheet routes with the app's subtle arrival/departure haptic.
//
// A dialog or sheet is a state transition rather than a press: it announces
// itself with a light tick when it appears and again when it leaves. Controls
// that open one leave their own tap haptic off so the transition is the one
// event the finger feels.

import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';
import 'package:nixietube/sys/haptics.dart';

/// Default top corner radius when a modal sheet does not specify a shape.
const double _defaultSheetRadius = 28.0;

/// Blur sigma behind modal sheets: soft enough to melt moving Canvas video or
/// background rows into a smoky dark glass without looking hazy.
const double _sheetBlurSigma = 18.0;

/// Opacity of the smoky black fill: almost solid for effortless text contrast,
/// with just enough translucency for the backdrop blur to breathe through.
const double _smokySheetAlpha = 0.84;

/// How much of the sheet's theme surface color mixes into pure black so the
/// smoky fill stays dark while harmonizing with tinted dark surfaces.
const double _smokyTintBlend = 0.25;

/// Faint hairline along the sheet's top edge so the rounded silhouette reads
/// cleanly against dark pages.
const double _sheetEdgeAlpha = 0.1;

/// Standard M3 drag handle dimensions when `showDragHandle` is enabled.
const double _dragHandleWidth = 32.0;
const double _dragHandleHeight = 4.0;
const double _dragHandleAlpha = 0.4;
const double _dragHandleTopPadding = 12.0;
const double _dragHandleBottomPadding = 4.0;

/// Shows a dialog with a subtle haptic when it opens and when it closes.
Future<T?> showHapticDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  bool useSafeArea = true,
  bool useRootNavigator = true,
  RouteSettings? routeSettings,
}) async {
  Haptics.subtle();
  final result = await showDialog<T>(
    context: context,
    builder: builder,
    barrierDismissible: barrierDismissible,
    useSafeArea: useSafeArea,
    useRootNavigator: useRootNavigator,
    routeSettings: routeSettings,
  );
  Haptics.subtle();

  return result;
}

/// Shows a modal bottom sheet with a subtle haptic when it opens and closes,
/// wrapped in the app's almost-solid smoky black blurred surface.
Future<T?> showHapticSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool isScrollControlled = false,
  Color? backgroundColor,
  ShapeBorder? shape,
  bool useRootNavigator = false,
  bool isDismissible = true,
  bool enableDrag = true,
  bool useSafeArea = false,
  bool showDragHandle = false,
}) async {
  Haptics.subtle();
  final borderRadius = shape is RoundedRectangleBorder
      ? shape.borderRadius
      : const BorderRadius.vertical(top: Radius.circular(_defaultSheetRadius));
  final result = await showModalBottomSheet<T>(
    context: context,
    builder: (sheetContext) => _SmokySheetSurface(
      borderRadius: borderRadius,
      tintBase: backgroundColor,
      showDragHandle: showDragHandle,
      child: builder(sheetContext),
    ),
    isScrollControlled: isScrollControlled,
    backgroundColor: Colors.transparent,
    elevation: 0,
    shape: shape,
    useRootNavigator: useRootNavigator,
    isDismissible: isDismissible,
    enableDrag: enableDrag,
    useSafeArea: useSafeArea,
  );
  Haptics.subtle();

  return result;
}

/// Almost-solid smoky black blurred container for modal bottom sheets.
class _SmokySheetSurface extends StatelessWidget {
  const _SmokySheetSurface({
    required this.borderRadius,
    required this.tintBase,
    required this.showDragHandle,
    required this.child,
  });

  final BorderRadiusGeometry borderRadius;
  final Color? tintBase;
  final bool showDragHandle;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final base = tintBase ?? scheme.surface;
    final fill =
        (Color.lerp(Colors.black, base, _smokyTintBlend) ?? Colors.black)
            .withValues(alpha: _smokySheetAlpha);

    return ClipRRect(
      borderRadius: borderRadius,
      child: BackdropFilter(
        filter: ImageFilter.blur(
          sigmaX: _sheetBlurSigma,
          sigmaY: _sheetBlurSigma,
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: fill,
            borderRadius: borderRadius,
            border: Border(
              top: BorderSide(
                color: Colors.white.withValues(alpha: _sheetEdgeAlpha),
              ),
            ),
          ),
          child: Material(
            type: MaterialType.transparency,
            child: showDragHandle
                ? Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        margin: const EdgeInsets.only(
                          top: _dragHandleTopPadding,
                          bottom: _dragHandleBottomPadding,
                        ),
                        width: _dragHandleWidth,
                        height: _dragHandleHeight,
                        decoration: BoxDecoration(
                          color: scheme.onSurfaceVariant.withValues(
                            alpha: _dragHandleAlpha,
                          ),
                          borderRadius: const BorderRadius.all(
                            Radius.circular(_dragHandleHeight),
                          ),
                        ),
                      ),
                      Flexible(child: child),
                    ],
                  )
                : child,
          ),
        ),
      ),
    );
  }
}
