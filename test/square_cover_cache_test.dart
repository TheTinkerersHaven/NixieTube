// The square-cover cache is written as an append log plus a snapshot.
//
// A scroll resolves one cover at a time, so re-encoding the whole map every
// couple of seconds to persist two of them meant a full file write per few
// covers. Each resolution appends one line instead; the snapshot is written
// when the log is compacted (or on quit), and the lines replay over it.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:nixietube/core/innertube/inner_tube.dart';

void main() {
  late Directory dir;
  late String path;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('nt-cover-log');
    path = '${dir.path}/square-covers.json';
  });

  tearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  test('a resolved cover is appended, not rewritten', () async {
    final tube = InnerTube(squareCoversPath: path);
    addTearDown(tube.close);
    tube.noteSquareCover('v1', 'https://x/1.jpg');
    tube.noteSquareCover('v2', 'https://x/2.jpg');

    final log = File('$path.log');
    expect(log.existsSync(), isTrue);
    expect(log.readAsLinesSync(), [
      jsonEncode(['v1', 'https://x/1.jpg']),
      jsonEncode(['v2', 'https://x/2.jpg']),
    ]);
    // Nothing was re-encoded: the snapshot does not exist until compaction.
    expect(File(path).existsSync(), isFalse);

    await tube.flushSquareCovers();
    final snapshot = jsonDecode(File(path).readAsStringSync()) as Map;
    expect(snapshot, {'v1': 'https://x/1.jpg', 'v2': 'https://x/2.jpg'});
    // The snapshot holds every line now, so the log starts over.
    expect(log.readAsStringSync(), isEmpty);
  });

  test('an uncompacted log is read back over the snapshot', () async {
    File(path).writeAsStringSync(
      jsonEncode({'old': 'https://x/old.jpg', 'v1': 'https://x/stale.jpg'}),
    );
    File(
      '$path.log',
    ).writeAsStringSync('${jsonEncode(['v1', 'https://x/1.jpg'])}\n');

    final tube = InnerTube(squareCoversPath: path);
    addTearDown(tube.close);
    // The snapshot's own entries survive...
    expect(tube.cachedSquareCover('old'), 'https://x/old.jpg');
    // ...and a line logged after it wins, because it is newer.
    expect(tube.cachedSquareCover('v1'), 'https://x/1.jpg');
  });

  test('a torn last line is skipped, not fatal', () async {
    File(path).writeAsStringSync(jsonEncode({'v1': 'https://x/1.jpg'}));
    File('$path.log').writeAsStringSync(
      '${jsonEncode(['v2', 'https://x/2.jpg'])}\n{"v3": "trunc',
    );

    final tube = InnerTube(squareCoversPath: path);
    addTearDown(tube.close);
    expect(tube.cachedSquareCover('v1'), 'https://x/1.jpg');
    expect(tube.cachedSquareCover('v2'), 'https://x/2.jpg');
    expect(tube.cachedSquareCover('v3'), isNull);
  });

  test('clearing the covers drops the log too', () async {
    final tube = InnerTube(squareCoversPath: path);
    addTearDown(tube.close);
    tube.noteSquareCover('v1', 'https://x/1.jpg');
    await tube.flushSquareCovers();
    tube.noteSquareCover('v2', 'https://x/2.jpg');

    tube.clearSquareCovers();
    expect(File(path).existsSync(), isFalse);
    expect(File('$path.log').existsSync(), isFalse);
    expect(tube.cachedSquareCover('v2'), isNull);
  });
}
