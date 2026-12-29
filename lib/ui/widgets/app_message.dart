// App-level news — a failed load, a refused stream, a rating that could not
// be saved — shown the way the host takes it.
//
// Android gets the system's own toast: its bottom edge already carries the
// navigation bar, the transport and the gesture pill, and the system draws a
// toast above all of it without the app owning a single pixel. Every other
// host gets the shell's spring-borne message bar (`AppMessageHost`), which
// rises from behind the player bar on a wide window and from under the screen
// on a phone. A widget with no host above it — a row pumped on its own in a
// test — falls back to the ScaffoldMessenger snackbar, so a caller never has
// to know where it is mounted.

import 'dart:async' show unawaited;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/sys/haptics.dart';
import 'package:nixietube/sys/toast.dart';
import 'package:nixietube/ui/state/app_messages.dart';

export 'package:nixietube/ui/state/app_messages.dart' show AppMessageKind;

/// Shows [message] in the system toast where there is one, in the shell's
/// message bar where it is mounted, and in a snackbar otherwise.
///
/// [actionLabel] adds the bar's action — a toast has no button, so a message
/// with an action is always a bar — and [onAction] runs when it is pressed.
Future<void> showAppMessage(
  BuildContext context,
  String message, {
  String? actionLabel,
  VoidCallback? onAction,
  AppMessageKind kind = AppMessageKind.neutral,
}) async {
  // Resolved before the toast is asked for: both outlive the await and the
  // context must not be read after it.
  final messenger = ScaffoldMessenger.maybeOf(context);
  final messages = _messagesOf(context);
  if (onAction == null && await showSystemToast(message)) {
    announceAppMessage(kind);

    return;
  }
  if (messages != null) {
    messages.show(
      AppMessage(
        message,
        actionLabel: actionLabel,
        onAction: onAction,
        kind: kind,
      ),
    );

    return;
  }
  if (messenger == null) return;
  announceAppMessage(kind);
  messenger.showSnackBar(
    SnackBar(
      // An action must not pin the bar: it leaves on its timer like the rest,
      // and the close icon the theme adds stays the early way out.
      persist: false,
      content: Text(message),
      action: onAction == null
          ? null
          : SnackBarAction(
              label: actionLabel ?? 'Retry',
              onPressed: () {
                Haptics.tap();
                onAction();
              },
            ),
    ),
  );
}

/// Shows [message] without waiting for it: for a callback that has nothing
/// to do afterwards.
void reportAppMessage(
  BuildContext context,
  String message, {
  String? actionLabel,
  VoidCallback? onAction,
  AppMessageKind kind = AppMessageKind.neutral,
}) {
  unawaited(
    showAppMessage(
      context,
      message,
      actionLabel: actionLabel,
      onAction: onAction,
      kind: kind,
    ),
  );
}

/// The shell's message controller, when there is one above [context].
AppMessages? _messagesOf(BuildContext context) {
  try {
    final container = ProviderScope.containerOf(context, listen: false);
    // Read the state first: the default notifier throws when no controller
    // is overridden, which is what sends the message to the fallback
    // SnackBar instead of a detached bar.
    container.read(appMessagesProvider);

    return container.read(appMessagesProvider.notifier);
  } on Object {
    return null;
  }
}
