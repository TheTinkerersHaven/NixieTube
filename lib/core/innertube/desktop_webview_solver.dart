// Desktop JavaScript challenge solver: the EJS bundle runs in a hidden
// 1x1 WebView window (WebKitGTK on Linux, WebView2 on Windows, WKWebView
// on macOS). These engines are modern and fast; keeping the solver in a
// platform WebView also avoids loading a second JavaScriptCore next to
// the login window's.

import 'dart:async';

import 'package:desktop_webview_window/desktop_webview_window.dart';

/// Owns one hidden WebView reused for every solve.
class DesktopWebViewChallengeSolver {
  Webview? _web;
  Future<Webview>? _opening;
  Future<String> _tail = Future.value('');

  /// Evaluates [script] and returns the JSON string it produced.
  ///
  /// Solves are serialized: the WebView runs one script at a time, and
  /// the prefetch fires several resolves together.
  ///
  /// The document is kept, not retired: a blank `data:` page has no
  /// Trusted Types policy, so repeated `Function(...)` evaluations work
  /// there — measured with `tool/webkit_probe.dart`, four small ones and
  /// the real 3.8 MB artifact twice in one document, all answering. That
  /// is what lets a pre-solved player stay compiled in `window` between
  /// solves (347 ms to compile, 84 ms to answer again) instead of being
  /// recompiled by every fresh page.
  Future<String> solve({
    required String lib,
    required String core,
    required String script,
  }) {
    final run = _tail.then((_) => _solveNow(lib, core, script));
    _tail = run.then((_) => '', onError: (_) => '');

    return run;
  }

  /// Closes the hidden window. Safe to call when none was created.
  Future<void> close() async {
    final web = _web;
    _web = null;
    _opening = null;
    await web?.close();
  }

  Future<Webview> _ensure(String lib, String core) async {
    final existing = _web;
    if (existing != null) return existing;
    final opening = _opening;
    if (opening != null) return opening;
    final future = _open(lib, core);
    _opening = future;
    try {
      return await future;
    } catch (_) {
      if (identical(_opening, future)) _opening = null;
      rethrow;
    }
  }

  Future<Webview> _open(String lib, String core) async {
    final web = await WebviewWindow.create(
      configuration: const CreateConfiguration(
        windowWidth: 1,
        windowHeight: 1,
        openHidden: true,
        titleBar: TitleBarOptions(
          showNavigation: false,
          showReload: false,
          showTitle: false,
          showHost: false,
        ),
      ),
    );
    try {
      await web.addScriptToExecuteOnDocumentCreated(
        '$lib\n'
        'Object.assign(globalThis, lib.lib ?? lib);\n'
        'globalThis.jsc = (function (require) {\n'
        '$core\n'
        'return jsc.default ?? jsc;\n'
        '})((name) => globalThis[name]);',
      );
      // A data: URL gives the solver its own blank document without the
      // default composer page's Trusted Types CSP, which rejects the
      // solver's `Function(...)` evaluation on every load after the first.
      await web.launch(
        'data:text/html;charset=utf-8,<html><body></body></html>',
      );
      await _waitUntilLoaded(web);
    } on Object catch (_) {
      // The window exists already: closing it here is what keeps a failing
      // solve from leaving a hidden browser (tens of MB) behind for the
      // rest of the run.
      try {
        await web.close();
      } on Object catch (_) {}
      rethrow;
    }
    _web = web;
    _opening = null;

    return web;
  }

  Future<void> _waitUntilLoaded(Webview web) async {
    if (!_isLoading(web)) return;
    final done = Completer<void>();
    void listener() {
      if (!_isLoading(web) && !done.isCompleted) done.complete();
    }

    web.navigationState.addListener(listener);
    try {
      await done.future.timeout(const Duration(seconds: 10));
    } finally {
      web.navigationState.removeListener(listener);
    }
  }

  bool _isLoading(Webview web) => web.navigationState.value.isLoading;

  Future<String> _solveNow(String lib, String core, String script) async {
    final web = await _ensure(lib, core);
    final Object? result;
    try {
      // Bounded inside the serialized unit: the caller's timeout rejects
      // its own future but leaves this one — and therefore [_tail] —
      // pending, so every later solve queued behind a wedged document and
      // timed out too.
      result = await web
          .evaluateJavaScript(script)
          .timeout(const Duration(seconds: 30));
    } catch (_) {
      await _discard(web);
      rethrow;
    }

    return result?.toString() ?? '';
  }

  /// Drops a WebView that stopped answering, so the next solve opens a
  /// fresh document instead of queueing behind the dead one.
  Future<void> _discard(Webview web) async {
    if (identical(_web, web)) _web = null;
    _opening = null;
    try {
      await web.close();
    } on Object catch (_) {}
  }
}
