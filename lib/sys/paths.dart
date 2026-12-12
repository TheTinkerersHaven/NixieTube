// Application directories.
//
// Desktop follows the XDG base directories (~/.config/nixietube and
// ~/.cache/nixietube). Mobile apps cannot write to their working
// directory or a HOME-relative path, so [initPlatformPaths] resolves the
// app's own sandbox once at startup and the rest of the app keeps using
// these synchronous accessors.

import 'dart:io' show Directory, Platform;

import 'package:path_provider/path_provider.dart';

/// Persistent root: settings, credentials and logs. On Android this is
/// the app's `files/` directory, which neither the system nor the user's
/// "clear cache" wipes.
String? _mobileSupportRoot;

/// Regenerable root: audio, artwork and the pre-solved player scripts.
/// On Android this is the app's `cache/` directory, which the system is
/// free to trim under storage pressure — which is exactly right for data
/// the app can fetch again, and keeps them out of the user's data quota.
String? _mobileCacheRoot;

/// Resolves the writable roots for Android/iOS. Call from `main` after
/// `WidgetsFlutterBinding.ensureInitialized` and before any service asks
/// for a directory. Desktop keeps its XDG roots and needs no setup.
Future<void> initPlatformPaths() async {
  if (!Platform.isAndroid && !Platform.isIOS) return;
  _mobileSupportRoot = await _resolveSupportRoot();
  _mobileCacheRoot = await _resolveCacheRoot();
  _dropLegacyCache();
}

/// Deletes the cache directory earlier releases kept inside the support
/// root (`<support>/cache`), now that caches live in the platform's own
/// cache directory.
///
/// Everything in it is regenerable, and nothing resolves there any more,
/// so leaving it would only duplicate the audio cache — up to its 4 GB cap
/// — for the rest of the install's life. Best effort: a read-only sandbox
/// keeps it and the app works the same.
void _dropLegacyCache() {
  final support = _mobileSupportRoot;
  final cache = _mobileCacheRoot;
  if (support == null || cache == null) return;
  final legacy = Directory('$support/cache');
  if (!legacy.existsSync()) return;
  // Never when the two roots happen to coincide.
  if (legacy.absolute.path == Directory(cache).absolute.path) return;
  try {
    legacy.deleteSync(recursive: true);
  } on Object catch (_) {}
}

Future<String?> _resolveSupportRoot() async {
  try {
    return (await getApplicationSupportDirectory()).path;
  } on Object catch (_) {
    // No plugin (a unit test) or an unmounted sandbox: documents is the
    // next best persistent store.
  }
  try {
    return (await getApplicationDocumentsDirectory()).path;
  } on Object catch (_) {
    return null;
  }
}

Future<String?> _resolveCacheRoot() async {
  try {
    return (await getApplicationCacheDirectory()).path;
  } on Object catch (_) {}
  try {
    return (await getTemporaryDirectory()).path;
  } on Object catch (_) {}

  // Never cached rather than crashed: a sandbox with no writable cache
  // still plays, it just re-downloads everything.
  return null;
}

/// Resolves one XDG base directory and appends [leaf] to it, creating
/// the result. [envKey] wins when set and non-empty; otherwise the
/// `$HOME`-relative [fallback] is used.
Directory _xdgDir(String envKey, String fallback, String leaf) {
  final configured = Platform.environment[envKey];
  final base = (configured != null && configured.isNotEmpty)
      ? configured
      : '${Platform.environment['HOME'] ?? '.'}/$fallback';

  return Directory('$base/$leaf')..createSync(recursive: true);
}

/// Application config dir (`~/.config/nixietube` on desktop, `config`
/// inside the app sandbox on mobile), created on access.
Directory configDir() {
  final root = _mobileSupportRoot;
  if (root != null) {
    return Directory('$root/config')..createSync(recursive: true);
  }

  return _xdgDir('XDG_CONFIG_HOME', '.config', 'nixietube');
}

/// Application cache dir (`~/.cache/nixietube` on desktop, the app's own
/// cache directory on mobile), created on access.
Directory cacheDir() => Directory(cacheDirPath())..createSync(recursive: true);

/// [cacheDir]'s path, resolved without creating the directory.
///
/// Services that only look for a cached file use this instead of
/// [cacheDir], so a run that never writes (the tests, a first launch)
/// leaves no directories of the user's behind.
String cacheDirPath() {
  final root = _mobileCacheRoot;
  if (root != null) return root;
  final configured = Platform.environment['XDG_CACHE_HOME'];
  final base = (configured != null && configured.isNotEmpty)
      ? configured
      : '${Platform.environment['HOME'] ?? '.'}/.cache';

  return '$base/nixietube';
}

/// Application data dir for what the user keeps across cache wipes:
/// explicit downloads (`~/.local/share/nixietube/downloads` on desktop,
/// `downloads` inside the app sandbox on mobile), created on access.
Directory downloadsDir() =>
    Directory(downloadsDirPath())..createSync(recursive: true);

/// [downloadsDir]'s path, resolved without creating the directory.
///
/// The persistent root, not the cache one: a song the user downloaded is
/// theirs, and a cache cleaner (or Android trimming the cache) must not take
/// it. [cacheDirPath] holds only what can be fetched again.
String downloadsDirPath() {
  final root = _mobileSupportRoot;
  if (root != null) return '$root/downloads';
  final configured = Platform.environment['XDG_DATA_HOME'];
  final base = (configured != null && configured.isNotEmpty)
      ? configured
      : '${Platform.environment['HOME'] ?? '.'}/.local/share';

  return '$base/nixietube/downloads';
}

/// Application log dir (`~/.cache/nixietube/logs` on desktop, `logs`
/// beside the settings on mobile), created on access.
///
/// On mobile the logs stay in the persistent root rather than the cache
/// directory: they are what a bug report reads, so a system cache trim
/// must not take them.
Directory logDir() {
  final root = _mobileSupportRoot;
  if (root != null) return Directory('$root/logs')..createSync(recursive: true);

  return Directory('${cacheDir().path}/logs')..createSync(recursive: true);
}
