// Throwaway probe (tool/, not shipped): does a blank `data:` document in
// WebKitGTK survive more than one `Function(...)` evaluation?
//
// That question is why DesktopWebViewChallengeSolver used to retire its
// document after every solve. It answered yes: four `Function(...)`
// evaluations and the real 3.8 MB artifact twice all ran in one blank
// `data:` document, so the retire (and the window churn) is gone. Re-run
// this if a future WebKit starts refusing the second evaluation.
//
// Run: flutter run -d linux -t tool/webkit_probe.dart

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:desktop_webview_window/desktop_webview_window.dart';
import 'package:material_ui/material_ui.dart';

/// The solver's own shape: a `Function(...)` compile behind a
/// `window`-held cache, then the entry points called.
const _small = '''
(() => {
  const held = window.__probe || (window.__probe = {compiled: false, n: null});
  if (!held.compiled) {
    const result = {n: null};
    Function('globalThis', '_result', 'var q = function (x) { return "n:" + x.length; }; _result.n = q;')({}, result);
    held.n = result.n;
    held.compiled = true;
  }
  if (typeof held.n !== 'function') return JSON.stringify({ok: false});
  return JSON.stringify({ok: true, answers: ['abc', 'defgh'].map(held.n)});
})()
''';

/// How many `Function(...)` evaluations one blank document is asked to
/// survive: the count the retire was dropped on.
const _smallEvalCount = 4;

/// Characters of the artifact's answer kept in the log line.
const _previewChars = 80;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SizedBox.shrink());
  final out = stdout;
  final done = Completer<void>();

  Future<void> probe() async {
    try {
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
      await web.launch(
        'data:text/html;charset=utf-8,<html><body></body></html>',
      );
      await Future<void>.delayed(const Duration(seconds: 2));

      for (var i = 1; i <= _smallEvalCount; i++) {
        final watch = Stopwatch()..start();
        try {
          final value = await web
              .evaluateJavaScript(_small)
              .timeout(const Duration(seconds: 20));
          out.writeln('small #$i: ${watch.elapsedMilliseconds} ms -> $value');
        } on Object catch (error) {
          out.writeln('small #$i: THREW $error');
        }
      }

      // The real published artifact: compile 3.8 MB twice in one document.
      final artifactFile = File('/tmp/eq/artifact.js');
      if (artifactFile.existsSync()) {
        final artifact = artifactFile.readAsStringSync();
        final call =
            '''
(() => {
  const held = window.__big || (window.__big = {compiled: false, n: null});
  if (!held.compiled) {
    const result = {n: null, sig: null};
    Function('globalThis', '_result', ${jsonEncode(artifact)})({}, result);
    held.n = result.n;
    held.sig = result.sig;
    held.compiled = true;
  }
  if (typeof held.n !== 'function') return JSON.stringify({ok: false});
  return JSON.stringify({ok: true, n: held.n('kQm2LxVt9ZbW7cRgT3Ls')});
})()''';
        for (var i = 1; i <= 2; i++) {
          final watch = Stopwatch()..start();
          try {
            final value = await web
                .evaluateJavaScript(call)
                .timeout(const Duration(seconds: 120));
            out.writeln(
              'artifact #$i: ${watch.elapsedMilliseconds} ms -> '
              '${value.toString().substring(0, value.toString().length.clamp(0, _previewChars))}',
            );
          } on Object catch (error) {
            out.writeln('artifact #$i: THREW $error');
          }
        }
      } else {
        out.writeln('artifact: skipped (no /tmp/eq/artifact.js)');
      }
      try {
        await web.close();
      } on Object catch (_) {}
    } on Object catch (error) {
      out.writeln('probe failed: $error');
    } finally {
      if (!done.isCompleted) done.complete();
    }
  }

  unawaited(probe());
  await done.future;
  await out.flush();
  exit(0);
}
