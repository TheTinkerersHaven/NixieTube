// Dialog and sheet routes with the app's subtle arrival/departure haptic.
//
// A dialog or sheet is a state transition rather than a press: it announces
// itself with a light tick when it appears and again when it leaves. Controls
// that open one leave their own tap haptic off so the transition is the one
// event the finger feels.

import 'package:material_ui/material_ui.dart';
import 'package:nixietube/sys/haptics.dart';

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

/// Shows a modal bottom sheet with a subtle haptic when it opens and closes.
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
}) async {
  Haptics.subtle();
  final result = await showModalBottomSheet<T>(
    context: context,
    builder: builder,
    isScrollControlled: isScrollControlled,
    backgroundColor: backgroundColor,
    shape: shape,
    useRootNavigator: useRootNavigator,
    isDismissible: isDismissible,
    enableDrag: enableDrag,
    useSafeArea: useSafeArea,
  );
  Haptics.subtle();

  return result;
}
