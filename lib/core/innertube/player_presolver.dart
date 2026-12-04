// Pre-solved player scripts, published by the repository's Actions job.
//
// Answering YouTube's `sig` and `n` challenges means parsing the whole
// ~2.6 MB player script with meriyah and printing the pieces back out with
// astring. That pass depends on nothing but the script itself, so it can
// run once off the device: `tool/ejs_presolve.js` does it on Node in under
// a second and publishes the result keyed by player version (an orphan
// `player-cache` branch in this repository). On an engine without a JIT the
// pass costs minutes, while evaluating the artifact costs a fraction of a
// second, so the device only does that.
//
// Fetching is content-addressed: the watch page already names the player
// version, so the artifact URL is derived from it and one download serves
// every challenge until YouTube rotates base.js. The download also
// replaces the 2.6 MB player script the local path would need.
//
// Nothing here is fatal. A version that is not published yet, an offline
// device and a stale cache all return null, and the caller solves the
// player script itself (see js_challenge_solver.dart).

import 'dart:io' show Directory, File;

import 'package:dio/dio.dart';

import 'package:nixietube/sys/atomic_io.dart';
import 'package:nixietube/sys/http_client.dart';
import 'package:nixietube/sys/log.dart';
import 'package:nixietube/sys/paths.dart';

const _log = TaggedLog('jsc');

/// Artifacts kept on disk. Each one is a few megabytes and YouTube keeps
/// at most a couple of player versions alive at a time, so a handful
/// covers the rotations a device can live through without a network.
const _keepOnDisk = 4;

/// Artifacts kept in memory. Each is a multi-megabyte string, so this stays
/// below what is kept on disk: a device plays one or two player versions at
/// a time, and a miss only costs a file read.
const _keepInMemory = 2;

/// Shortest body that can be a solver artifact rather than an error page.
const _minArtifactLength = 4096;

/// The status a published artifact is served with.
const _httpOk = 200;

/// Client for the pre-solved player scripts the project publishes.
class PresolvedPlayers {
  /// Reads artifacts from `baseUrl` over `dio` or the resilient client,
  /// keeping them under `dir` when one is named.
  PresolvedPlayers({
    Dio? dio,
    this.dir,
    this.baseUrl = defaultBaseUrl,
    this.timeout = const Duration(seconds: 20),
  }) : _dio = dio ?? newHttpClient();

  /// Where the artifacts are published: the `player-cache` branch of this
  /// repository, served straight from raw.githubusercontent (public, no
  /// credentials, no API rate limit).
  static const defaultBaseUrl =
      'https://raw.githubusercontent.com/TheTinkerersHaven/NixieTube/'
      'player-cache';

  /// Where the artifacts are cached; null keeps them in the app's cache
  /// directory. Tests and tooling pass a temporary one.
  final String? dir;

  /// Root URL the artifacts are served from.
  final String baseUrl;

  /// Upper bound for one download.
  final Duration timeout;

  /// Player versions are short hex-ish slugs like `b485e332`. Anything
  /// else is refused rather than pasted into a URL and a file name.
  static final _validId = RegExp(r'^[A-Za-z0-9_-]{1,64}$');

  final Dio _dio;

  /// The last artifacts read, so a screenful of resolves does not re-read
  /// several megabytes from disk for each track. Bounded to the versions in
  /// play at once: each entry is a multi-megabyte string.
  final Map<String, String> _memory = {};

  /// Fetches in flight, by version.
  final Map<String, Future<String?>> _fetching = {};

  /// Versions that came back empty, and when, so a rotation the branch has
  /// not published yet does not cost a network attempt per resolve.
  final Map<String, DateTime> _misses = {};
  static const _missTtl = Duration(minutes: 10);

  /// The artifact is the solver core's own output: player code that fills
  /// a `_result` object with the `sig` and `n` entry points. Anything else
  /// that came back (an error page, a truncated body) is treated as a miss
  /// instead of being handed to the engine.
  static bool looksPreprocessed(String script) =>
      script.length > _minArtifactLength && script.contains('_result.sig');

  /// The pre-solved script for [playerId], from memory, then disk, then
  /// the published branch. Null when there is none, and never throws.
  Future<String?> fetch(String playerId) {
    final id = playerId.trim();
    if (!_validId.hasMatch(id)) return Future.value();
    final inMemory = _memory[id];
    if (inMemory != null) {
      // Touched, so the version being played is the last one evicted.
      _remember(id, inMemory);

      return Future.value(inMemory);
    }
    // One download per version, shared by every caller that wants it: a
    // tapped tile racing the queue's downloads used to fetch the same
    // multi-megabyte artifact several times at once.
    final running = _fetching[id];
    if (running != null) return running;
    final fetch = _fetchUncached(id);
    _fetching[id] = fetch;
    fetch.whenComplete(() {
      _fetching.remove(id)?.ignore();
    }).ignore();

    return fetch;
  }

  /// Forgets a version's cached artifact — memory, disk, and the negative
  /// cache — so the next fetch asks the branch (or falls back) again.
  ///
  /// A published artifact can be wrong: the CI tool verifies it against
  /// the player it extracted from, not against real challenge values, so a
  /// bad one used to be served to every resolve until base.js rotated.
  Future<void> invalidate(String playerId) async {
    final id = playerId.trim();
    if (!_validId.hasMatch(id)) return;
    _memory.remove(id);
    _fetching.remove(id)?.ignore();
    _misses.remove(id);
    try {
      final file = File(_path(id));
      if (await file.exists()) await file.delete();
    } on Object catch (_) {}
  }

  Future<String?> _fetchUncached(String id) async {
    final failedAt = _misses[id];
    if (failedAt != null && DateTime.now().difference(failedAt) < _missTtl) {
      return null;
    }
    final cached = await _readCached(id);
    if (cached != null) {
      _remember(id, cached);

      return cached;
    }
    try {
      final res = await _dio
          .getUri<String>(Uri.parse('$baseUrl/$id.js'))
          .timeout(timeout);
      final body = (res.data ?? '').trim();
      if (res.statusCode != _httpOk) {
        _log.d('no pre-solved player for $id: HTTP ${res.statusCode}');
        _misses[id] = DateTime.now();

        return null;
      }
      if (!looksPreprocessed(body)) {
        _log.w('pre-solved player for $id is not a solver artifact');
        _misses[id] = DateTime.now();

        return null;
      }
      _remember(id, body);
      await _writeCached(id, body);
      _log.d('fetched pre-solved player $id (${body.length} bytes)');

      return body;
    } on Object catch (error) {
      _log.d('pre-solved player for $id unavailable: $error');
      _misses[id] = DateTime.now();

      return null;
    }
  }

  /// Where [id]'s artifact lives. The directory is only created when a
  /// download is written, so a device that never finds one leaves the
  /// cache untouched.
  String _path(String id) => '${dir ?? '${cacheDirPath()}/players'}/$id.js';

  /// Reads the artifact from the cache. The read is a multi-megabyte file,
  /// so it stays off the isolate that draws the frame.
  Future<String?> _readCached(String id) async {
    try {
      final file = File(_path(id));
      if (!await file.exists()) return null;
      final script = await file.readAsString();

      return looksPreprocessed(script) ? script : null;
    } on Object catch (_) {
      return null;
    }
  }

  Future<void> _writeCached(String id, String script) async {
    try {
      await writeAtomic(_path(id), script);
      _prune();
    } on Object catch (error) {
      _log.d('could not cache the pre-solved player $id: $error');
    }
  }

  /// Keeps [script] as the most recently used artifact in memory, dropping
  /// the oldest beyond [_keepInMemory]. Insertion order is the order of use.
  void _remember(String id, String script) {
    _memory.remove(id);
    _memory[id] = script;
    while (_memory.length > _keepInMemory) {
      _memory.remove(_memory.keys.first);
    }
  }

  /// Drops the artifacts beyond [_keepOnDisk], oldest first.
  void _prune() {
    try {
      final directory = Directory(dir ?? '${cacheDirPath()}/players');
      if (!directory.existsSync()) return;
      final files =
          directory
              .listSync()
              .whereType<File>()
              .where((f) => f.path.endsWith('.js'))
              .toList()
            ..sort(
              (a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()),
            );
      for (final file in files.skip(_keepOnDisk)) {
        file.deleteSync();
      }
    } on Object catch (_) {
      // A cache that cannot be trimmed is not worth an error.
    }
  }
}
