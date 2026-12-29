import 'dart:async';

import 'package:flutter/widgets.dart';

import 'package:nixietube/sys/youtube_link.dart';

/// Forwards platform links to [handler] once the app has a frame to
/// navigate in.
///
/// A cold start can deliver the link before the first frame, and a warm
/// start can deliver several quickly; the queue keeps their order and lets
/// each action land after a frame so the navigator exists. A link that
/// throws must not stall the ones behind it.
class DeepLinkListener extends StatefulWidget {
  /// Creates a listener for [links] that routes each link to [handler]
  /// around [child].
  const DeepLinkListener({
    super.key,
    required this.links,
    required this.handler,
    required this.child,
  });

  /// The links the platform delivers, in arrival order.
  final Stream<String> links;

  /// What each link should do.
  final YouTubeLinkHandler handler;

  /// The app the listener wraps; it is returned unchanged.
  final Widget child;

  @override
  State<DeepLinkListener> createState() => _DeepLinkListenerState();
}

class _DeepLinkListenerState extends State<DeepLinkListener> {
  final List<String> _pending = [];
  bool _processing = false;
  // Cancelled in dispose when the listener is torn down, not in the
  // function that creates it — so the rule stays off by design here.
  // ignore: cancel_subscriptions
  StreamSubscription<String>? _subscription;

  @override
  void initState() {
    super.initState();
    _subscription = widget.links.listen(
      _enqueue,
      // A missing or rejected platform channel is not a link; the app
      // still has to run.
      onError: (Object _) {},
    );
  }

  void _enqueue(String raw) {
    _pending.add(raw);
    unawaited(_flush());
  }

  Future<void> _flush() async {
    if (_processing) return;
    _processing = true;
    try {
      // Let the first frame — and the navigator under it — exist before
      // navigating. Later links wait one frame each, which is invisible.
      await WidgetsBinding.instance.endOfFrame;
      while (_pending.isNotEmpty && mounted) {
        final raw = _pending.removeAt(0);
        try {
          await widget.handler.handle(raw);
        } on Object catch (_) {
          // One bad link must not strand the queue.
        }
      }
    } finally {
      _processing = false;
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;

  @override
  void dispose() {
    final subscription = _subscription;
    _subscription = null;
    if (subscription != null) unawaited(subscription.cancel());
    super.dispose();
  }
}
