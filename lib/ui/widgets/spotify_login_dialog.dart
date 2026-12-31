// In-app Spotify sign-in for Canvas lookups (Android WebView + desktop WebKit).
//
// Captures Spotify's `sp_dc` session cookie from the native cookie jar (which
// includes HttpOnly cookies invisible to `document.cookie`). Disconnecting
// Spotify only removes `spotify.spDc` from the app's secret store and never
// clears the system WebView cookie jar, so YouTube Music stays signed in.

import 'dart:async';
import 'dart:convert';

import 'package:desktop_webview_window/desktop_webview_window.dart';
import 'package:m3e_core/m3e_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/sys/haptics.dart';
import 'package:nixietube/sys/log.dart';
import 'package:nixietube/sys/platform_features.dart';
import 'package:nixietube/sys/spotify_canvas.dart' show SpotifyWebToken;
import 'package:nixietube/ui/widgets/browser_login_mobile.dart'
    show readSystemCookies;
import 'package:nixietube/ui/widgets/haptic_dialog.dart';
import 'package:webview_flutter/webview_flutter.dart';

const _log = TaggedLog('spotify_canvas');

/// Result of signing into Spotify via the embedded WebView.
typedef SpotifyLoginResult = ({String spDc, SpotifyWebToken? token});

/// JS snippet injected into `open.spotify.com` to capture Spotify's own
/// Web Player access token (either from `/api/token` responses or from
/// outgoing `Authorization: Bearer ...` + `client-token` request headers on
/// Spotify API / Pathfinder requests) and forward it to Dart.
const _spotifyTokenHookScript =
    '(function(){'
    'if(window.__nixieSpotifyTokenHooked)return;'
    'window.__nixieSpotifyTokenHooked=true;'
    'var lastBearer=null,lastClientToken=null;'
    'function post(obj){'
    'var payload=JSON.stringify(obj);'
    'try{if(window.nixietubeSpotifyToken)window.nixietubeSpotifyToken.postMessage(payload);}catch(e){}'
    'try{if(window.desktopWebview)window.desktopWebview.postMessage("nixietubeSpotifyToken",payload);}catch(e){}'
    '}'
    'function emitFromBody(text){'
    'try{'
    'var d=JSON.parse(text);'
    'if(d&&d.accessToken&&d.isAnonymous!==true){'
    'lastBearer=d.accessToken;'
    'post({'
    'accessToken:d.accessToken,'
    'expiresAtMs:d.accessTokenExpirationTimestampMs||null,'
    'clientId:d.clientId||null,'
    'clientToken:lastClientToken'
    '});'
    '}'
    '}catch(e){}'
    '}'
    'function checkSessionTag(){'
    'try{'
    'var el=document.getElementById("session");'
    'if(el&&el.textContent)emitFromBody(el.textContent);'
    '}catch(e){}'
    '}'
    'if(document.readyState==="loading"){document.addEventListener("DOMContentLoaded",checkSessionTag);}'
    'else{checkSessionTag();}'
    'function inspectHeader(k,v){'
    'if(!k||!v)return;'
    'var lk=String(k).toLowerCase();'
    'var sv=String(v).trim();'
    'if(lk==="authorization"&&sv.toLowerCase().indexOf("bearer ")===0){'
    'var tok=sv.slice(7).trim();'
    'if(tok.length>20)lastBearer=tok;'
    '}else if(lk==="client-token"&&sv.length>10){'
    'lastClientToken=sv;'
    '}'
    '}'
    'function inspectHeaders(h){'
    'if(!h)return;'
    'try{'
    'if(typeof h.forEach==="function"){h.forEach(function(v,k){inspectHeader(k,v);});}'
    'else if(Array.isArray(h)){for(var i=0;i<h.length;i++){if(h[i]&&h[i].length>=2)inspectHeader(h[i][0],h[i][1]);}}'
    'else if(typeof h==="object"){Object.keys(h).forEach(function(k){inspectHeader(k,h[k]);});}'
    '}catch(e){}'
    'if(lastBearer){'
    'post({accessToken:lastBearer,expiresAtMs:null,clientId:null,clientToken:lastClientToken});'
    '}'
    '}'
    'var origFetch=window.fetch;'
    'if(origFetch){'
    'window.fetch=function(input,init){'
    'var url=typeof input==="string"?input:(input&&input.url)||"";'
    'if(input&&typeof input==="object"&&input.headers)inspectHeaders(input.headers);'
    'if(init&&init.headers)inspectHeaders(init.headers);'
    'var p=origFetch.apply(this,arguments);'
    'if(url.indexOf("/api/token")>=0||url.indexOf("/get_access_token")>=0){'
    'p.then(function(r){try{r.clone().text().then(emitFromBody);}catch(e){}}).catch(function(){});'
    '}'
    'return p;'
    '};'
    '}'
    'var origOpen=XMLHttpRequest.prototype.open;'
    'var origSetHeader=XMLHttpRequest.prototype.setRequestHeader;'
    'var origSend=XMLHttpRequest.prototype.send;'
    'XMLHttpRequest.prototype.open=function(m,u){'
    'this.__nixieUrl=String(u||"");'
    'return origOpen.apply(this,arguments);'
    '};'
    'XMLHttpRequest.prototype.setRequestHeader=function(k,v){'
    'inspectHeader(k,v);'
    'if(lastBearer)post({accessToken:lastBearer,expiresAtMs:null,clientId:null,clientToken:lastClientToken});'
    'return origSetHeader.apply(this,arguments);'
    '};'
    'XMLHttpRequest.prototype.send=function(){'
    'if(this.__nixieUrl&&(this.__nixieUrl.indexOf("/api/token")>=0||this.__nixieUrl.indexOf("/get_access_token")>=0)){'
    'this.addEventListener("load",function(){emitFromBody(this.responseText);});'
    '}'
    'return origSend.apply(this,arguments);'
    '};'
    '})();';

/// Parses a JSON string emitted by [_spotifyTokenHookScript].
SpotifyWebToken? parseCapturedSpotifyToken(String raw) {
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return null;
    final token = decoded['accessToken']?.toString().trim();
    if (token == null || token.isEmpty) return null;
    final rawExp = decoded['expiresAtMs'];
    final expMs = rawExp is int
        ? rawExp
        : int.tryParse(rawExp?.toString() ?? '');
    final cid = decoded['clientId']?.toString().trim();
    final ctok = decoded['clientToken']?.toString().trim();

    return (
      accessToken: token,
      expiresAtMs: expMs,
      clientId: (cid != null && cid.isNotEmpty) ? cid : null,
      clientToken: (ctok != null && ctok.isNotEmpty) ? ctok : null,
    );
  } on Object catch (_) {
    return null;
  }
}

/// Loads `open.spotify.com` in a short-lived hidden/off-screen WebView using
/// the saved `sp_dc` session and intercepts Spotify's own `/api/token`
/// response.
Future<SpotifyWebToken?> fetchSpotifyWebTokenViaWebView({
  String? spDc,
  Duration timeout = const Duration(seconds: 15),
}) async {
  final platform = currentPlatform();
  if (platform == AppPlatform.android) {
    return _fetchSpotifyWebTokenViaAndroidWebView(timeout: timeout);
  }
  if (isDesktop(platform)) {
    return _fetchSpotifyWebTokenViaDesktopWebView(
      spDc: spDc,
      timeout: timeout,
    );
  }

  return null;
}

Future<SpotifyWebToken?> _fetchSpotifyWebTokenViaAndroidWebView({
  required Duration timeout,
}) async {
  final completer = Completer<SpotifyWebToken?>();
  final controller = WebViewController();
  try {
    await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
    await controller.addJavaScriptChannel(
      'nixietubeSpotifyToken',
      onMessageReceived: (message) {
        final token = parseCapturedSpotifyToken(message.message);
        if (token != null && !completer.isCompleted) {
          completer.complete(token);
        }
      },
    );
    await controller.setNavigationDelegate(
      NavigationDelegate(
        onPageStarted: (url) {
          if (url.contains('open.spotify.com')) {
            unawaited(
              controller
                  .runJavaScript(_spotifyTokenHookScript)
                  .catchError((Object _) {}),
            );
          }
        },
        onPageFinished: (url) {
          if (url.contains('open.spotify.com')) {
            unawaited(
              controller
                  .runJavaScript(_spotifyTokenHookScript)
                  .catchError((Object _) {}),
            );
          }
        },
        onNavigationRequest: (request) {
          final uri = Uri.tryParse(request.url);
          if (uri == null || !(uri.scheme == 'https' || uri.scheme == 'http')) {
            return NavigationDecision.prevent;
          }

          return NavigationDecision.navigate;
        },
      ),
    );
    await controller.loadRequest(Uri.parse(spotifyWebPlayerUrl));
    final result = await completer.future.timeout(
      timeout,
      onTimeout: () => null,
    );
    if (result == null) {
      _log.w(
        'headless Spotify WebView token fetch timed out after ${timeout.inSeconds}s',
      );
    }

    return result;
  } on Object catch (e) {
    _log.w('headless Spotify WebView token fetch error: $e');

    return null;
  } finally {
    unawaited(
      controller
          .loadRequest(Uri.parse('about:blank'))
          .catchError((Object _) {}),
    );
  }
}

/// Builds a document-start script that seeds the saved `sp_dc` cookie into
/// WebKitGTK's in-memory cookie jar (desktop WebKit does not persist cookies
/// across process restarts) and triggers a one-time reload if the initial SSR
/// HTML landed before the cookie was present.
String _desktopSpDcSeedScript(String spDc) {
  final encoded = jsonEncode(spDc);

  return '(function(){'
      'try{'
      'if(!location.hostname||location.hostname.indexOf("spotify.com")<0)return;'
      'if(document.cookie.indexOf("sp_dc=")<0){'
      'document.cookie="sp_dc="+$encoded+"; domain=.spotify.com; path=/; secure; samesite=lax";'
      'if(!sessionStorage.getItem("__nixieSpDcSeeded")){'
      'sessionStorage.setItem("__nixieSpDcSeeded","1");'
      'location.reload();'
      '}'
      '}'
      '}catch(e){}'
      '})();';
}

/// Loads `open.spotify.com` in a hidden desktop WebKit window (`openHidden: true`)
/// seeded with the saved `sp_dc` cookie and intercepts Spotify's own
/// `/api/token` response and `Authorization` / `client-token` headers.
Future<SpotifyWebToken?> _fetchSpotifyWebTokenViaDesktopWebView({
  String? spDc,
  required Duration timeout,
}) async {
  final completer = Completer<SpotifyWebToken?>();
  Webview? webview;
  try {
    webview = await WebviewWindow.create(
      configuration: const CreateConfiguration(
        title: 'Spotify',
        windowWidth: 800,
        windowHeight: 600,
        openHidden: true,
      ),
    ).timeout(const Duration(seconds: 10));
    webview.addJavaScriptHandler('nixietubeSpotifyToken', (data, _) {
      final raw = data is String ? data : jsonEncode(data);
      final token = parseCapturedSpotifyToken(raw);
      if (token != null && !completer.isCompleted) {
        completer.complete(token);
      }
    });
    final trimmedSpDc = spDc?.trim() ?? '';
    if (trimmedSpDc.isNotEmpty) {
      await webview.addScriptToExecuteOnDocumentCreated(
        _desktopSpDcSeedScript(trimmedSpDc),
      );
    }
    await webview.addScriptToExecuteOnDocumentCreated(_spotifyTokenHookScript);
    await webview.launch(spotifyWebPlayerUrl);
    final result = await completer.future.timeout(
      timeout,
      onTimeout: () => null,
    );
    if (result == null) {
      _log.w(
        'hidden desktop Spotify WebView token fetch timed out after '
        '${timeout.inSeconds}s',
      );
    }

    return result;
  } on Object catch (e) {
    _log.w('hidden desktop Spotify WebView token fetch error: $e');

    return null;
  } finally {
    if (webview != null) {
      try {
        unawaited(webview.close());
      } on Object catch (_) {}
    }
  }
}

/// Spotify login page that redirects to the Web Player once signed in.
const spotifyLoginPageUrl =
    'https://accounts.spotify.com/en/login?continue=https%3A%2F%2Fopen.spotify.com%2F';

/// Spotify Web Player URL whose cookie jar receives `sp_dc`.
const spotifyWebPlayerUrl = 'https://open.spotify.com/';

/// Floating "Connect Spotify" button injected on `open.spotify.com` in the
/// desktop WebKit login window.
const _spotifyLoginButtonScript =
    '(function(){'
    'try{'
    'if(!location.hostname||location.hostname.indexOf("open.spotify.com")<0)return;'
    'function addBtn(){'
    'if(document.getElementById("nixietube-spotify-check"))return;'
    'if(!document.body)return;'
    'var b=document.createElement("button");'
    'b.id="nixietube-spotify-check";'
    'b.textContent="I\'ve signed in \\u2014 connect Spotify";'
    'b.style.cssText="position:fixed;bottom:24px;right:24px;z-index:2147483647;'
    'padding:12px 18px;font-size:14px;font-weight:600;color:#000;'
    'background-color:#1ed760;border:none;border-radius:999px;cursor:pointer;'
    'box-shadow:0 2px 8px rgba(0,0,0,.4);";'
    'b.addEventListener("click",function(){'
    r'b.disabled=true;b.textContent="Reading session\u2026";'
    'try{window.desktopWebview.postMessage("nixietubeSpotifyLogin");}'
    'catch(e){b.disabled=false;b.textContent="I\'ve signed in \\u2014 connect Spotify";}'
    '});'
    'document.body.appendChild(b);'
    '}'
    'if(document.readyState==="loading"){document.addEventListener("DOMContentLoaded",addBtn);}'
    'else{addBtn();}'
    'setInterval(addBtn,3000);'
    '}catch(e){}'
    '})();';

/// Extracts the `sp_dc` value from a raw `Cookie` header string, or null if
/// absent or empty.
String? extractSpotifySpDc(String? rawCookieHeader) {
  if (rawCookieHeader == null || rawCookieHeader.trim().isEmpty) return null;
  for (final part in rawCookieHeader.split(';')) {
    final idx = part.indexOf('=');
    if (idx <= 0) continue;
    final name = part.substring(0, idx).trim();
    if (name != 'sp_dc') continue;
    final value = part.substring(idx + 1).trim();
    if (value.isNotEmpty) return value;
  }

  return null;
}

/// Extracts `sp_dc` from desktop WebView cookie entries (filtering for
/// Spotify domains).
String? extractSpotifySpDcFromEntries(List<Map<String, String>> entries) {
  for (final entry in entries) {
    final name = entry['name']?.trim() ?? '';
    if (name != 'sp_dc') continue;
    final domain = (entry['domain'] ?? '').toLowerCase();
    if (domain.isNotEmpty && !domain.contains('spotify.com')) continue;
    final value = entry['value']?.trim() ?? '';
    if (value.isNotEmpty) return value;
  }

  return null;
}

/// Outcome of checking the WebView cookie store for a Spotify session.
class SpotifyLoginCheck {
  /// Wraps the extracted `sp_dc` cookie or the status explaining why it is
  /// missing.
  const SpotifyLoginCheck(this.spDc, this.status);

  /// The extracted `sp_dc` token when signed in.
  final String? spDc;

  /// Human-readable message when [spDc] is null.
  final String? status;
}

/// Reads the Spotify cookie store via [readCookies] and extracts `sp_dc`.
Future<SpotifyLoginCheck> checkSpotifyLoginCookie(
  Future<String?> Function() readCookies,
) async {
  String? raw;
  try {
    raw = await readCookies();
  } on Object catch (_) {
    return const SpotifyLoginCheck(
      null,
      'Could not read Spotify cookies — try again.',
    );
  }
  final spDc = extractSpotifySpDc(raw);
  if (spDc != null) return SpotifyLoginCheck(spDc, null);

  return const SpotifyLoginCheck(
    null,
    'No signed-in Spotify session found yet — finish logging in, then tap again.',
  );
}

/// Opens the Spotify WebView login dialog for the current platform and
/// returns the captured `sp_dc` cookie (plus any intercepted web token), or
/// null on cancel/timeout.
Future<SpotifyLoginResult?> showSpotifyLoginDialog(
  BuildContext context, {
  Duration timeout = const Duration(minutes: 5),
}) {
  if (currentPlatform() == AppPlatform.android) {
    return showMobileSpotifyLoginDialog(context, timeout: timeout);
  }

  return showDesktopSpotifyLoginDialog(context, timeout: timeout);
}

/// Android in-app WebView dialog for Spotify sign-in.
Future<SpotifyLoginResult?> showMobileSpotifyLoginDialog(
  BuildContext context, {
  Future<String?> Function()? readCookies,
  Widget? page,
  Duration timeout = const Duration(minutes: 5),
}) {
  final reader =
      readCookies ??
      () async {
        final primary = await readSystemCookies(Uri.parse(spotifyWebPlayerUrl));
        if (extractSpotifySpDc(primary) != null) return primary;

        return readSystemCookies(Uri.parse('https://spotify.com'));
      };

  return showHapticDialog<SpotifyLoginResult>(
    context: context,
    builder: (context) => _MobileSpotifyLoginDialog(
      readCookies: reader,
      page: page,
      timeout: timeout,
    ),
  );
}

/// Desktop out-of-process WebKit window for Spotify sign-in.
Future<SpotifyLoginResult?> showDesktopSpotifyLoginDialog(
  BuildContext context, {
  Duration timeout = const Duration(minutes: 5),
}) {
  return showHapticDialog<SpotifyLoginResult>(
    context: context,
    builder: (context) => _DesktopSpotifyLoginDialog(timeout: timeout),
  );
}

class _MobileSpotifyLoginDialog extends StatefulWidget {
  const _MobileSpotifyLoginDialog({
    required this.readCookies,
    required this.timeout,
    this.page,
  });

  final Future<String?> Function() readCookies;
  final Duration timeout;
  final Widget? page;

  @override
  State<_MobileSpotifyLoginDialog> createState() =>
      _MobileSpotifyLoginDialogState();
}

class _MobileSpotifyLoginDialogState extends State<_MobileSpotifyLoginDialog> {
  Timer? _timeout;
  bool _done = false;
  bool _checking = false;
  String? _status;
  SpotifyWebToken? _capturedToken;

  @override
  void initState() {
    super.initState();
    _timeout = Timer(widget.timeout, () => _finish(null));
  }

  Future<void> _finish(SpotifyLoginResult? result) async {
    if (_done) return;
    _done = true;
    _timeout?.cancel();
    if (mounted) Navigator.of(context).pop(result);
  }

  Future<void> _check() async {
    if (_done || _checking) return;
    setState(() {
      _checking = true;
      _status = null;
    });
    final result = await checkSpotifyLoginCookie(widget.readCookies);
    if (!mounted || _done) return;
    if (result.spDc case final spDc?) {
      await _finish((spDc: spDc, token: _capturedToken));

      return;
    }
    setState(() {
      _checking = false;
      _status = result.status;
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;

    return Dialog(
      insetPadding: EdgeInsets.zero,
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      clipBehavior: Clip.antiAlias,
      child: SafeArea(
        child: Column(
          children: [
            Row(
              children: [
                IconButton(
                  icon: const Icon(Icons.close_rounded),
                  tooltip: 'Cancel',
                  onPressed: () => unawaited(_finish(null)),
                ),
                Expanded(
                  child: Text(
                    'Connect Spotify',
                    textAlign: TextAlign.center,
                    style: text.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 48),
              ],
            ),
            const Divider(height: 1),
            Expanded(
              child:
                  widget.page ??
                  _SpotifyLoginWebView(
                    url: spotifyLoginPageUrl,
                    onTokenCaptured: (token) => _capturedToken = token,
                  ),
            ),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: scheme.surfaceContainer,
                border: Border(top: BorderSide(color: scheme.outlineVariant)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    _status ??
                        'Sign in with Spotify until the Web Player opens, then '
                            'tap below to connect Canvas backgrounds.',
                    style: text.bodySmall?.copyWith(
                      color: _status == null
                          ? scheme.onSurfaceVariant
                          : scheme.error,
                    ),
                  ),
                  if (_checking) ...[
                    const SizedBox(height: 12),
                    const Center(child: M3ELoadingIndicator()),
                  ],
                  const SizedBox(height: 12),
                  M3EFilledButton.icon(
                    onPressed: _checking ? null : Haptics.tapThen(_check),
                    icon: const Icon(Icons.login_rounded),
                    label: Text(
                      _checking
                          ? 'Checking…'
                          : "I've signed in — connect Spotify",
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    _timeout?.cancel();
    _done = true;
    super.dispose();
  }
}

class _SpotifyLoginWebView extends StatefulWidget {
  const _SpotifyLoginWebView({
    required this.url,
    required this.onTokenCaptured,
  });

  final String url;
  final ValueChanged<SpotifyWebToken> onTokenCaptured;

  @override
  State<_SpotifyLoginWebView> createState() => _SpotifyLoginWebViewState();
}

class _SpotifyLoginWebViewState extends State<_SpotifyLoginWebView> {
  late final WebViewController _controller;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController();
    unawaited(_controller.setJavaScriptMode(JavaScriptMode.unrestricted));
    unawaited(
      _controller.addJavaScriptChannel(
        'nixietubeSpotifyToken',
        onMessageReceived: (message) {
          final token = parseCapturedSpotifyToken(message.message);
          if (token != null) widget.onTokenCaptured(token);
        },
      ),
    );
    unawaited(
      _controller.setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (url) {
            if (url.contains('open.spotify.com')) {
              unawaited(
                _controller
                    .runJavaScript(_spotifyTokenHookScript)
                    .catchError((Object _) {}),
              );
            }
          },
          onPageFinished: (url) {
            if (url.contains('open.spotify.com')) {
              unawaited(
                _controller
                    .runJavaScript(_spotifyTokenHookScript)
                    .catchError((Object _) {}),
              );
            }
          },
          onNavigationRequest: (request) {
            final uri = Uri.tryParse(request.url);
            if (uri == null ||
                !(uri.scheme == 'https' || uri.scheme == 'http')) {
              return NavigationDecision.prevent;
            }

            return NavigationDecision.navigate;
          },
        ),
      ),
    );
    unawaited(_controller.loadRequest(Uri.parse(widget.url)));
  }

  @override
  Widget build(BuildContext context) => WebViewWidget(controller: _controller);
}

class _DesktopSpotifyLoginDialog extends StatefulWidget {
  const _DesktopSpotifyLoginDialog({required this.timeout});

  final Duration timeout;

  @override
  State<_DesktopSpotifyLoginDialog> createState() =>
      _DesktopSpotifyLoginDialogState();
}

class _DesktopSpotifyLoginDialogState
    extends State<_DesktopSpotifyLoginDialog> {
  Webview? _webview;
  Timer? _timeoutTimer;
  SpotifyWebToken? _capturedToken;
  bool _done = false;
  bool _closed = false;
  bool _checking = false;
  String? _status;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_open());
  }

  Future<void> _open() async {
    try {
      final webview = await WebviewWindow.create(
        configuration: const CreateConfiguration(
          title: 'Connect Spotify',
          windowWidth: 1000,
          windowHeight: 700,
        ),
      ).timeout(const Duration(seconds: 10));
      if (!mounted || _done) {
        _safeClose(webview);

        return;
      }
      _webview = webview;
      webview
        ..addJavaScriptHandler(
          'nixietubeSpotifyLogin',
          (_, _) => unawaited(_checkNow()),
        )
        ..addJavaScriptHandler('nixietubeSpotifyToken', (data, _) {
          final raw = data is String ? data : jsonEncode(data);
          final token = parseCapturedSpotifyToken(raw);
          if (token != null) _capturedToken = token;
        });
      await webview.addScriptToExecuteOnDocumentCreated(
        _spotifyTokenHookScript,
      );
      await webview.addScriptToExecuteOnDocumentCreated(
        _spotifyLoginButtonScript,
      );
      await webview.launch(spotifyLoginPageUrl);
      _watchClose(webview);
      _timeoutTimer = Timer(widget.timeout, () => _finish(null));
      if (mounted) setState(() {});
    } on Object catch (_) {
      if (!mounted) return;
      setState(() => _error = 'Could not open the Spotify login window.');
    }
  }

  void _watchClose(Webview webview) {
    unawaited(
      webview.onClose.then(
        (_) {
          _closed = true;
          if (!_done) unawaited(_finish(null));
        },
        onError: (_) {},
      ),
    );
  }

  Future<void> _checkNow() async {
    final webview = _webview;
    if (_done || _closed || _checking || webview == null) return;
    setState(() {
      _checking = true;
      _status = null;
    });
    try {
      if (webview.navigationState.value.isLoading) {
        setState(
          () => _status = 'Page still loading — wait a moment and try again.',
        );

        return;
      }
      final all = await webview.getAllCookies().timeout(
        const Duration(seconds: 10),
      );
      if (_done || _closed || !mounted) return;
      final spDc = extractSpotifySpDcFromEntries(
        all
            .map((c) => {'domain': c.domain, 'name': c.name, 'value': c.value})
            .toList(),
      );
      if (spDc != null && spDc.isNotEmpty) {
        await _finish((spDc: spDc, token: _capturedToken));

        return;
      }
      if (!mounted || _done) return;
      setState(
        () => _status =
            'No signed-in Spotify session found yet — finish signing in to '
            'Spotify in the other window, then press again.',
      );
    } on Object catch (_) {
      if (!mounted || _done) return;
      setState(
        () => _status = 'Could not read the Spotify session — try again.',
      );
    } finally {
      if (mounted && !_done) setState(() => _checking = false);
    }
  }

  Future<void> _finish(SpotifyLoginResult? result) async {
    if (_done) return;
    _done = true;
    _timeoutTimer?.cancel();
    if (mounted) Navigator.of(context).pop(result);
  }

  void _safeClose(Webview? webview) {
    if (webview == null || _closed) return;
    _closed = true;
    Timer(const Duration(milliseconds: 500), () {
      try {
        unawaited(webview.close());
      } on Object catch (_) {}
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final ready = _webview != null && _error == null;

    return AlertDialog(
      title: const Text('Connect Spotify'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_error case final error?)
            Text(error, style: TextStyle(color: scheme.error))
          else if (!ready) ...[
            const M3ELoadingIndicator(),
            const SizedBox(height: 12),
            Text(
              'Opening the Spotify login window…',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ] else ...[
            Text(
              'Sign into Spotify in the login window. Once the Web Player '
              'opens, press the green floating button inside that window — or '
              'the button below. Only the session cookie is read, once.',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            if (_checking) ...[
              const SizedBox(height: 12),
              const M3ELoadingIndicator(),
            ],
            if (_status case final status?) ...[
              const SizedBox(height: 8),
              Text(
                status,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ],
      ),
      actions: [
        M3ETextButton(
          onPressed: _checking ? null : () => _finish(null),
          child: const Text('Cancel'),
        ),
        if (ready)
          M3EFilledButton(
            onPressed: _checking ? null : Haptics.tapThen(_checkNow),
            child: Text(_checking ? 'Checking…' : "I've signed in — check"),
          ),
      ],
    );
  }

  @override
  void dispose() {
    _timeoutTimer?.cancel();
    final webview = _webview;
    _webview = null;
    if (webview != null) _safeClose(webview);
    _done = true;
    super.dispose();
  }
}
