// The app's on-disk caches: enriched track credits, play counts, the
// locally remembered recents and the artist avatars.
//
// Each cache lives in its own JSON file next to the settings, so the
// settings file stays a readable list of `key=value` lines instead of
// a wall of escaped JSON.
//
// The caches used to be properties (`home.trackMeta` and friends) in
// `config.properties`; [AppState] moves those into their files once and
// drops the properties.

import 'dart:io' show File;

import 'package:nixietube/sys/atomic_io.dart';
import 'package:nixietube/sys/paths.dart';

/// The app's JSON caches on disk.
class CacheStore {
  /// Keeps the cache files under `dir`, or beside the settings when it is
  /// null.
  CacheStore({String? dir}) : _dir = dir ?? configDir().path;

  /// Where the cache files live (the config dir).
  final String _dir;

  /// The raw JSON of the cache [name], or null when there is none (or
  /// it cannot be read).
  String? read(String name) {
    try {
      final file = _file(name);
      if (!file.existsSync()) return null;
      final raw = file.readAsStringSync();

      return raw.isEmpty ? null : raw;
    } on Object catch (_) {
      return null;
    }
  }

  /// Writes the raw JSON of the cache [name].
  ///
  /// Atomic: a crash mid-write keeps the previous file instead of
  /// leaving a truncated one that would read back as "no cache".
  void write(String name, String json) {
    try {
      writeAtomicSync(_file(name).path, json);
    } on Object catch (_) {}
  }

  /// The file backing the cache [name].
  File _file(String name) => File('$_dir/$name.json');
}
