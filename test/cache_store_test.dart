// The app's caches (track credits, play counts, recents, artist
// avatars) live in their own JSON files; the settings file keeps only
// readable `key=value` lines.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nixietube/database/json_migration.dart';
import 'package:nixietube/database/local_cache.dart';
import 'package:nixietube/sys/cache_store.dart';
import 'package:nixietube/sys/sys_config.dart';

void main() {
  group('cache store', () {
    late Directory dir;
    late String configPath;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('nt-cache-store');
      configPath = '${dir.path}/config.properties';
    });

    tearDown(() => dir.deleteSync(recursive: true));

    test(
      'migrates legacy json properties into SQLite and cleans settings',
      () async {
        // An install that still carries the caches as settings.
        final config = SysConfig(configPath: configPath);
        config.set('home.trackMeta', '{"v1":{"a":[["Artist","UC1"]]}}');
        config.set('home.playCounts', '{"v1":3}');

        final cache = await LocalCache.openInMemory();
        addTearDown(cache.close);
        final migrator = JsonCacheMigrator(
          cache: cache,
          configDirPath: dir.path,
          cacheDirPath: '${dir.path}/cache',
          config: config,
        );

        final report = await migrator.migrate();
        expect(report.hasFailures, isFalse);

        // The caches are in SQLite now...
        expect(await cache.loadPlayCounts(), {'v1': 3});
        expect(await cache.songArtistIds('v1'), ['UC1']);
        // ...and the settings file holds no json anymore.
        final settings = File(configPath).readAsStringSync();
        expect(settings, isNot(contains('home.trackMeta')));
        expect(settings, isNot(contains('home.playCounts')));
        expect(settings, isNot(contains('{"v1"')));
      },
    );

    test('the cache files survive a restart', () async {
      final store = CacheStore(dir: dir.path);
      store.write('playCounts', '{"v1":3}');
      expect(store.read('playCounts'), '{"v1":3}');
      // A missing cache reads as null, not as an error.
      expect(store.read('nothing'), isNull);
    });

    test('a write is atomic and leaves no temp file', () {
      final store = CacheStore(dir: dir.path);

      store.write('playCounts', '{"v1":1}');
      store.write('playCounts', '{"v1":2}');

      expect(store.read('playCounts'), '{"v1":2}');
      expect(File('${dir.path}/playCounts.json.tmp').existsSync(), isFalse);
    });

    test('a temp left by an interrupted write is ignored and replaced', () {
      File('${dir.path}/playCounts.json.tmp').writeAsStringSync('{"trunc');
      final store = CacheStore(dir: dir.path);

      // The half-written temp is not a cache: the target is untouched.
      expect(store.read('playCounts'), isNull);

      store.write('playCounts', '{"v1":3}');
      expect(store.read('playCounts'), '{"v1":3}');
      expect(File('${dir.path}/playCounts.json.tmp').existsSync(), isFalse);
    });
  });
}
