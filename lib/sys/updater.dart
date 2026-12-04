// Self-updater: checks GitHub releases for a newer AppImage and
// atomically replaces the running executable so the update takes
// effect on the next launch.
//
// Resource-light by design: the version check is a single GET to the
// GitHub releases API, the download is a single streamed request, and
// the replace is an atomic rename on the same filesystem. Every step
// is best-effort and never throws — a failed update is logged and the
// app keeps running.

import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:nixietube/sys/http_client.dart';
import 'package:nixietube/sys/log.dart';
import 'package:nixietube/sys/version.dart';

const _log = TaggedLog('updater');

const _githubOwner = 'TheTinkerersHaven';
const _githubRepo = 'NixieTube';

/// The status a successful GitHub API reply carries.
const _httpOk = 200;

/// The release page every build links to when it cannot install an
/// update itself (a phone build, a plain `flutter run`).
const githubReleasesPageUrl =
    'https://github.com/$_githubOwner/$_githubRepo/releases/latest';

/// The four magic bytes every ELF binary starts with (`0x7f E L F`).
const _elfMagic = [0x7f, 0x45, 0x4c, 0x46];

/// How long that header is, which is also how much of it is read.
const _elfMagicLength = 4;

/// Progress is reported every tenth of the payload when its length is
/// known, and every five mebibytes when it is not.
const _progressPercentStep = 10;
const _progressMiBStep = 5;

/// A newer release is available at [downloadUrl].
class UpdateInfo {
  /// Describes a release, given the version it carries and where to fetch it.
  const UpdateInfo({required this.version, required this.downloadUrl});

  /// Release version without the leading `v`.
  final String version;

  /// Direct download URL for the x86_64 AppImage asset.
  final String downloadUrl;
}

/// Checks GitHub releases and applies AppImage updates.
class Updater {
  /// Creates an updater, taking `dio`, `appImagePath` and `download` only
  /// as the seams a test uses to run without a network or a running AppImage.
  Updater({
    Dio? dio,
    String? appImagePath,
    Future<void> Function(String url, String path)? download,
  }) : _dio = dio ?? newHttpClient(),
       _appImagePathOverride = appImagePath,
       _downloadOverride = download;

  final Dio _dio;

  /// The install in flight, if any.
  ///
  /// The tray builds its own [Updater] and installs from its own menu, so a
  /// guard in the UI cannot cover every path. Two installs would download
  /// into the same temp file: the second truncates the first's download,
  /// and a size check on the hole then passes on a file that will not
  /// start. One install app-wide, with both callers sharing its result.
  static Future<String?>? _installing;

  /// Test seam: the `.AppImage` file to replace instead of resolving it
  /// from the environment.
  final String? _appImagePathOverride;

  /// Test seam: replaces the network download.
  final Future<void> Function(String url, String path)? _downloadOverride;

  /// The release page every build links to when it cannot install an
  /// update itself (a phone build, a plain `flutter run`).
  String get releasesPageUrl => githubReleasesPageUrl;

  /// Whether this build can replace its own binary in place.
  ///
  /// Only the Linux AppImage can: the running app is an AppImage file on
  /// disk that the download can be renamed over. A phone install (or any
  /// build launched from the SDK) has nothing to swap, so updates for it
  /// are installed from the release page instead.
  bool get canInstallInPlace =>
      _appImagePathOverride != null || _appImagePath() != null;

  /// Queries the GitHub releases API for the latest release and compares
  /// its version against [appVersion]. Returns [UpdateInfo] when a newer
  /// release exists, null when up to date or on any error. Never throws.
  Future<UpdateInfo?> checkForUpdates() async {
    try {
      final res = await _dio
          .getUri(
            Uri.parse(
              'https://api.github.com/repos/$_githubOwner/$_githubRepo/'
              'releases/latest',
            ),
            options: Options(
              headers: {
                'Accept': 'application/vnd.github+json',
                'User-Agent': 'NixieTube updater',
              },
            ),
          )
          .timeout(const Duration(seconds: 15));

      if (res.statusCode != _httpOk) {
        _log.w('Update check HTTP ${res.statusCode}: ${res.statusMessage}');

        return null;
      }

      final data = res.data;
      final release = data is String ? jsonDecode(data) as Map? : data as Map?;
      if (release == null) return null;

      final version = _releaseVersion(release);
      if (version == null || !_isNewer(version, appVersion.split('+').first)) {
        return null;
      }
      final assetUrl = _appImageAssetUrl(release);
      if (assetUrl == null) return null;

      return UpdateInfo(version: version, downloadUrl: assetUrl);
    } on Object catch (e) {
      _log.w('Update check failed: $e');

      return null;
    }
  }

  /// Downloads the [UpdateInfo] asset and atomically replaces the
  /// running AppImage with it. Returns the AppImage path on success,
  /// null on failure. Never throws.
  ///
  /// The file is written as `<appimage>.new` alongside the running
  /// AppImage, made executable, then renamed over it. On Linux the
  /// running process keeps its old inode, so the update takes effect on
  /// the next launch.
  ///
  /// The AppImage path comes from the `APPIMAGE` environment variable,
  /// which the AppImage runtime sets. [Platform.executable] points at
  /// the *mounted* bundle (`/tmp/.mount_…/usr/bin/nixietube`), not the
  /// `.AppImage` file, so it cannot be used to find the file to replace.
  Future<String?> applyUpdate(UpdateInfo info) {
    final running = _installing;
    if (running != null) return running;
    final future = _install(info);
    _installing = future;

    return future.whenComplete(() {
      if (identical(_installing, future)) _installing = null;
    });
  }

  /// The release's version without the leading `v`, or null when the
  /// tag is missing.
  static String? _releaseVersion(Map<dynamic, dynamic> release) {
    final tagName = release['tag_name'] as String? ?? '';
    final version = tagName.startsWith('v') ? tagName.substring(1) : tagName;

    return version.isEmpty ? null : version;
  }

  /// The x86_64 AppImage asset of [release], or null when it has none.
  static String? _appImageAssetUrl(Map<dynamic, dynamic> release) {
    final assets = release['assets'];
    if (assets is! List) return null;
    for (final a in assets) {
      if (a is! Map) continue;
      final name = a['name'] as String? ?? '';
      if (!name.endsWith('-x86_64.AppImage')) continue;
      final url = a['browser_download_url'] as String?;
      if (url != null && url.isNotEmpty) return url;
    }

    return null;
  }

  /// Returns true when [remote] is a higher version than [local]. Both
  /// are dot-separated numeric components; missing components count as
  /// zero.
  bool _isNewer(String remote, String local) {
    final r = remote.split('.');
    final l = local.split('.');
    final len = r.length > l.length ? r.length : l.length;
    for (var i = 0; i < len; i++) {
      final rv = i < r.length ? int.tryParse(r[i]) ?? 0 : 0;
      final lv = i < l.length ? int.tryParse(l[i]) ?? 0 : 0;
      if (rv != lv) return rv > lv;
    }

    return false;
  }

  Future<String?> _install(UpdateInfo info) async {
    final appImagePath = _appImagePathOverride ?? _appImagePath();
    if (appImagePath == null) {
      _log.w(
        'Not running from an AppImage: ${Platform.executable} '
        '(APPIMAGE unset)',
      );

      return null;
    }
    final appImage = File(appImagePath);
    if (!appImage.existsSync()) {
      _log.w('AppImage not found: $appImagePath');

      return null;
    }
    final newFile = File('$appImagePath.new.$pid');

    try {
      await newFile.parent.create(recursive: true);
      // Leftovers of attempts that were killed mid-download: the name is
      // per process, so only an explicit sweep finds the previous run's.
      try {
        final dir = newFile.parent;
        await for (final entry in dir.list(followLinks: false)) {
          if (entry is! File) continue;
          if (!entry.path.startsWith('$appImagePath.new')) continue;
          if (entry.path == newFile.path) continue;
          try {
            await entry.delete();
          } on Object catch (_) {}
        }
      } on Object catch (_) {}
      if (await newFile.exists()) await newFile.delete();
      await _download(info.downloadUrl, newFile.path);

      // A failed request can still hand back an error page; verify the
      // payload is an ELF binary before replacing a working AppImage.
      final downloaded = await newFile.length();
      final magic = downloaded >= _elfMagicLength
          ? await _readMagic(newFile)
          : const <int>[];
      if (downloaded < 1024 * 1024 || !_isElf(magic)) {
        _log.w(
          'Downloaded update is not an AppImage binary '
          '($downloaded bytes); discarding',
        );
        await newFile.delete();

        return null;
      }

      // Make the replacement executable. `Process.run` does not throw on
      // a non-zero exit, and renaming a file without the execute bit over
      // a working AppImage leaves an app that cannot start again.
      if (Platform.isLinux) {
        final chmod = await Process.run('chmod', ['755', newFile.path]);
        if (chmod.exitCode != 0) {
          _log.w('chmod 755 failed (${chmod.exitCode}); not replacing');
          await newFile.delete();

          return null;
        }
      }

      // Atomic replace on the same filesystem. The running process
      // keeps the old inode; the next launch uses the new one.
      await newFile.rename(appImagePath);
      _log.i('Update applied: $appImagePath');

      return appImagePath;
    } on Object catch (e) {
      _log.w('Apply update failed: $e');
      try {
        if (await newFile.exists()) await newFile.delete();
      } on Object catch (_) {}

      return null;
    }
  }

  /// Downloads [url] to [path], honoring the test seam.
  ///
  /// Progress is reported at most eleven times: every 10% when the
  /// payload length is known, or every 5 MiB when it isn't.
  Future<void> _download(String url, String path) async {
    final override = _downloadOverride;
    if (override != null) {
      await override(url, path);

      return;
    }
    _log.i('Downloading update');
    var lastStep = -1;
    await _dio
        .download(
          url,
          path,
          onReceiveProgress: (received, total) {
            final step = total > 0
                ? (received * _progressPercentStep) ~/ total
                : received ~/ (_progressMiBStep * 1024 * 1024);
            if (step <= lastStep) return;
            lastStep = step;
            _log.i(
              total > 0
                  ? 'Update download: ${(received * 100) ~/ total}%'
                  : 'Update download: ${received ~/ (1024 * 1024)} MiB',
            );
          },
        )
        .timeout(const Duration(minutes: 10));
  }

  /// True when [magic] is the four-byte ELF header.
  static bool _isElf(List<int> magic) {
    if (magic.length != _elfMagic.length) return false;
    for (var i = 0; i < _elfMagic.length; i++) {
      if (magic[i] != _elfMagic[i]) return false;
    }

    return true;
  }

  /// The first four bytes of [file], used to check the ELF magic.
  static Future<List<int>> _readMagic(File file) async {
    final raf = await file.open();
    try {
      return await raf.read(_elfMagicLength);
    } finally {
      await raf.close();
    }
  }

  /// The `.AppImage` file the running app was launched from, or null
  /// when this is not an AppImage build.
  String? _appImagePath() {
    final fromEnv = Platform.environment['APPIMAGE'];
    if (fromEnv != null && fromEnv.isNotEmpty) return fromEnv;
    // Running the AppImage file directly (no runtime mount) still
    // reports an executable that ends in `.AppImage`.
    final exe = Platform.executable;

    return exe.endsWith('.AppImage') ? exe : null;
  }
}
