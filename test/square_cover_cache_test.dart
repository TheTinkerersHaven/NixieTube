// Square-cover persistence over SQLite: resolved covers are stored via
// [LocalCache], survive restarts, deduplicate across Google resize variants,
// and clear cleanly with orphan cover garbage collection.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nixietube/core/innertube/inner_tube.dart';
import 'package:nixietube/database/local_cache.dart';

void main() {
  late Directory dir;
  late String dbPath;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('nt-cover-db');
    dbPath = '${dir.path}/nixietube.db';
  });

  tearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  test('resolved covers persist to SQLite and reload on restart', () async {
    final cache1 = await LocalCache.open(path: dbPath);
    final tube1 = InnerTube(localCache: cache1);
    tube1.noteSquareCover('v1', 'https://x/1.jpg');
    tube1.noteSquareCover('v2', 'https://x/2.jpg');
    await tube1.flushSquareCovers();
    tube1.close();
    await cache1.close();

    final cache2 = await LocalCache.open(path: dbPath);
    addTearDown(cache2.close);
    final tube2 = InnerTube(localCache: cache2);
    addTearDown(tube2.close);
    await tube2.loadSquareCovers();

    expect(tube2.cachedSquareCover('v1'), 'https://x/1.jpg');
    expect(tube2.cachedSquareCover('v2'), 'https://x/2.jpg');
  });

  test('updating a cover overwrites the older URL in SQLite', () async {
    final cache = await LocalCache.openInMemory();
    addTearDown(cache.close);
    final tube = InnerTube(localCache: cache);
    addTearDown(tube.close);

    tube.noteSquareCover('v1', 'https://x/stale.jpg');
    tube.noteSquareCover('v1', 'https://x/fresh.jpg');
    await tube.flushSquareCovers();

    final reloaded = InnerTube(localCache: cache);
    addTearDown(reloaded.close);
    await reloaded.loadSquareCovers();
    expect(reloaded.cachedSquareCover('v1'), 'https://x/fresh.jpg');
  });

  test(
    'clearing square covers detaches links and cleans orphan covers',
    () async {
      final cache = await LocalCache.openInMemory();
      addTearDown(cache.close);
      final tube = InnerTube(localCache: cache);
      addTearDown(tube.close);

      tube.noteSquareCover('v1', 'https://x/1.jpg');
      tube.noteSquareCover('v2', 'https://x/2.jpg');
      await tube.flushSquareCovers();

      tube.clearSquareCovers();
      await tube.flushSquareCovers();

      expect(tube.cachedSquareCover('v1'), isNull);
      expect(tube.cachedSquareCover('v2'), isNull);
      expect(await cache.loadAllSquareCovers(), isEmpty);
      expect(await cache.coverByKey('https://x/1.jpg'), isNull);
    },
  );
}
