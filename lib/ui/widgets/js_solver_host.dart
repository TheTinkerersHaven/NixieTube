// Hidden WebView host for the JavaScript challenge solver on phones.
//
// Android's and iOS's WebView engines are modern (Chromium / JavaScriptCore)
// and fast, and the app needs one anyway to mint the BotGuard PO tokens, so
// the challenge solve runs here instead of in a JavaScript runtime bundled
// with the app. This host keeps a 1x1 WebView alive in the app's tree and
// exposes a hook the core solver calls; the document carries a youtube.com
// origin because the PO-token VM reads the document it runs in. Desktop
// uses its own hidden windows instead (see js_challenge_solver.dart and
// desktop_botguard.dart).

import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter/widgets.dart';
import 'package:nixietube/core/innertube/js_challenge_solver.dart';
import 'package:nixietube/core/innertube/stream_resolver.dart'
    show webRemixUserAgent;
import 'package:nixietube/sys/log.dart';
import 'package:webview_flutter/webview_flutter.dart';

const _log = TaggedLog('jsc');

/// Wraps [child] with the hidden solver WebView on Android/iOS.
class JsSolverHost extends StatefulWidget {
  /// Creates the host around `child`, which keeps its place while the
  /// hidden WebView is stacked over it.
  const JsSolverHost({super.key, required this.child});

  /// The widget tree the host wraps.
  final Widget child;

  @override
  State<JsSolverHost> createState() => _JsSolverHostState();
}

/// How long the document may take to finish loading before the WebView
/// hook is written off and the core solver takes over.
const _readyTimeout = Duration(seconds: 20);

/// Ceiling for one `runJavaScriptReturningResult`, so a wedged platform
/// channel cannot hang a resolve either.
const _evalTimeout = Duration(seconds: 30);

class _JsSolverHostState extends State<JsSolverHost> {
  WebViewController? _controller;
  final Completer<void> _ready = Completer<void>();
  WebViewSolveHook? _hook;

  /// Set when the document failed to load or the WebView could not be
  /// created. The hook then fails at once: waiting out [_readyTimeout] on
  /// every play would add its 20 s to each age-restricted track.
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    if (Platform.isAndroid || Platform.isIOS) {
      unawaited(_boot());
    }
  }

  Future<void> _boot() async {
    try {
      final scripts = await Future.wait([
        rootBundle.loadString('assets/js/yt.solver.lib.js'),
        rootBundle.loadString('assets/js/yt.solver.core.min.js'),
      ]);
      final controller = WebViewController();
      unawaited(controller.setJavaScriptMode(JavaScriptMode.unrestricted));
      // BotGuard's snapshot describes the browser it runs in, and the
      // player request presents the same one.
      unawaited(controller.setUserAgent(webRemixUserAgent));
      unawaited(
        controller.setNavigationDelegate(
          NavigationDelegate(
            onPageFinished: (_) {
              if (!_ready.isCompleted) _ready.complete();
            },
            onWebResourceError: (error) {
              if (error.isForMainFrame != false) {
                _failed = true;
                _log.w('WebView document failed: ${error.description}');
              }
            },
          ),
        ),
      );
      // A YouTube base URL gives the document that origin: the PO-token
      // VM reads the document it runs in and a blank one yields a token
      // the edge refuses.
      unawaited(
        controller.loadHtmlString(
          _html(scripts[0], scripts[1]),
          baseUrl: 'https://www.youtube.com',
        ),
      );
      _controller = controller;
      _hook = (script) async {
        if (_failed) {
          throw const JsChallengeException('WebView solver unavailable');
        }
        // A document that never finishes loading must not hold the whole
        // resolve: the core solver falls back to its own engine when this
        // throws, which is far better than a play that never starts. The
        // failure is remembered, so the next play does not wait out the
        // same timeout again.
        try {
          await _ready.future.timeout(_readyTimeout);
        } on TimeoutException {
          _failed = true;
          rethrow;
        }
        if (_failed) {
          throw const JsChallengeException('WebView solver unavailable');
        }
        final result = await controller
            .runJavaScriptReturningResult(script)
            .timeout(_evalTimeout);

        return result.toString();
      };
      webviewSolveHook = _hook;
      if (mounted) setState(() {});
    } on Object catch (error) {
      // The core solver falls back to its own engine; a failed WebView
      // must not take the app down.
      _failed = true;
      _log.w('WebView solver host failed: $error');
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (controller == null) return widget.child;

    return Stack(
      children: [
        widget.child,
        Positioned(
          left: 0,
          top: 0,
          width: 1,
          height: 1,
          child: IgnorePointer(child: WebViewWidget(controller: controller)),
        ),
      ],
    );
  }

  @override
  void dispose() {
    if (identical(webviewSolveHook, _hook)) webviewSolveHook = null;
    super.dispose();
  }
}

String _html(String lib, String core) =>
    '''
<!DOCTYPE html>
<html><head><meta charset="utf-8"></head><body>
<script>$lib</script>
<script>
Object.assign(globalThis, lib.lib ?? lib);
globalThis.jsc = (function (require) {
$core
return jsc.default ?? jsc;
})((name) => globalThis[name]);
</script>
</body></html>
''';
