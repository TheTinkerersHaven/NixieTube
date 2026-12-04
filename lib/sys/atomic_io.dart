// Atomic file writes: write a sibling temp file, flush it, then rename it
// over the target. A crash or kill mid-write then leaves the previous file
// intact instead of a truncated one — the settings file and every cache
// used to risk exactly that, since they wrote straight over the target.

import 'dart:io';

/// Writes [contents] to [path] atomically.
///
/// The temp file is a sibling, so the rename stays inside one filesystem
/// and is therefore atomic. A leftover temp from an earlier crash is
/// simply overwritten. Failures clean the temp up and rethrow, so callers
/// keep their existing best-effort try/catch.
void writeAtomicSync(String path, String contents, {bool restrictive = false}) {
  final tmp = File('$path.tmp');
  tmp.parent.createSync(recursive: true);
  try {
    tmp.writeAsStringSync(contents, flush: true);
    // Before the rename: the file is world-readable for the write itself,
    // and a crash between rename and a later chmod left it that way.
    if (restrictive) _restrictSync(tmp);
    tmp.renameSync(path);
  } on Object catch (_) {
    try {
      if (tmp.existsSync()) tmp.deleteSync();
    } on Object catch (_) {}
    rethrow;
  }
}

/// Makes [file] owner-only. dart:io has no chmod, so this shells out,
/// and a host without the tool keeps the default mode (best effort, as
/// before — but now it happens before the rename instead of after).
void _restrictSync(File file) {
  if (!Platform.isLinux && !Platform.isMacOS) return;
  try {
    Process.runSync('chmod', ['600', file.path]);
  } on Object catch (_) {}
}

/// [writeAtomicSync] for callers that are already async.
Future<void> writeAtomic(
  String path,
  String contents, {
  bool restrictive = false,
}) async {
  final tmp = File('$path.tmp');
  tmp.parent.createSync(recursive: true);
  try {
    await tmp.writeAsString(contents, flush: true);
    if (restrictive) _restrictSync(tmp);
    await tmp.rename(path);
  } on Object catch (_) {
    try {
      if (await tmp.exists()) await tmp.delete();
    } on Object catch (_) {}
    rethrow;
  }
}
