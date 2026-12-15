// One message bar for the whole app: the controller behind the shell's
// suspended snackbar, and the clock that decides when it leaves.
//
// A message replaces the one on screen rather than queueing behind it — the
// bar is a spring that settles, not a stack of notices — and it leaves on its
// timer, its action, or its close button.

import 'dart:async';

import 'package:flutter/foundation.dart' show ChangeNotifier, VoidCallback;

/// How long a message rests before leaving on its own.
const _messageDuration = Duration(seconds: 4);

/// How long the spring gets to carry the bar away before the host unmounts
/// it. Long enough for the bar to be gone; short enough to free the slot.
const _leaveDuration = Duration(milliseconds: 500);

/// One message the shell shows: the line, and the action it offers where
/// there is one.
class AppMessage {
  /// Creates a message; [actionLabel] adds the action button and [onAction]
  /// runs after the bar is dismissed.
  const AppMessage(this.text, {this.actionLabel, this.onAction});

  /// What the bar says.
  final String text;

  /// The action's label, or null for a message with nothing to press.
  final String? actionLabel;

  /// What the action does, once the bar is on its way out.
  final VoidCallback? onAction;
}

/// The shell's message state, provided above it and read by the host and the
/// callers of `showAppMessage`.
class AppMessages extends ChangeNotifier {
  AppMessage? _message;
  bool _visible = false;
  Timer? _timer;
  Timer? _leave;

  /// The message currently shown, or still leaving.
  AppMessage? get message => _message;

  /// Whether the bar is up; false while the spring carries it away.
  bool get visible => _visible;

  /// Shows [message], replacing whatever was there.
  void show(AppMessage message) {
    _timer?.cancel();
    _leave?.cancel();
    _message = message;
    _visible = true;
    notifyListeners();
    _timer = Timer(_messageDuration, dismiss);
  }

  /// Starts the bar's way out: the spring plays, then the host drops it.
  void dismiss() {
    _timer?.cancel();
    if (!_visible) return;
    _visible = false;
    notifyListeners();
    _leave?.cancel();
    _leave = Timer(_leaveDuration, () {
      if (_visible) return;
      _message = null;
      notifyListeners();
    });
  }

  /// Runs the message's action, then dismisses.
  void runAction() {
    final action = _message?.onAction;
    dismiss();
    action?.call();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _leave?.cancel();
    super.dispose();
  }
}
