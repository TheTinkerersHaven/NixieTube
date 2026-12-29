// Local metadata database.
//
// Drift owns the schema and migrations; the repositories in this directory
// own the queries. The database is the persisted source for track metadata,
// artists, albums, covers, recents, play counts and the artist caches.

import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

part 'database.g.dart';

/// Drift-backed local metadata database.
@DriftDatabase(include: {'database.drift'})
class LocalDatabase extends _$LocalDatabase {
  /// Opens a database using [e].
  LocalDatabase(super.e);

  @override
  int get schemaVersion => 1;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON');
      await customStatement('PRAGMA journal_mode = WAL');
      await customStatement('PRAGMA synchronous = NORMAL');
      await customStatement('PRAGMA busy_timeout = 5000');
    },
  );

  /// Opens the app database in the app support directory.
  static Future<LocalDatabase> open() async {
    final dir = await getApplicationSupportDirectory();
    await dir.create(recursive: true);
    final file = File(p.join(dir.path, 'nixietube.db'));

    return LocalDatabase(
      DatabaseConnection(
        NativeDatabase.createInBackground(file),
        closeStreamsSynchronously: true,
      ),
    );
  }

  /// Opens an in-memory database synchronously for tests and default providers.
  factory LocalDatabase.inMemory() {
    return LocalDatabase(
      DatabaseConnection(
        NativeDatabase.memory(),
        closeStreamsSynchronously: true,
      ),
    );
  }

  /// Opens an in-memory database for tests and local tooling.
  static Future<LocalDatabase> openInMemory() async => LocalDatabase.inMemory();
}
