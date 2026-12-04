// Unit tests for the JSON helpers: small bodies decode (and parse) inline,
// large ones offload to a worker isolate with identical results.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nixietube/core/innertube/json.dart';

/// Fixture sizes: rows in the large body, how many times a title repeats to
/// push the encoded body over the isolate threshold, the slack added on top
/// of that threshold, and the row count the worker has to read back.
const _largeRowCount = 4000;
const _titleRepeats = 4;
const _overThresholdSlackBytes = 64;
const _parsedRowCount = 7;

void main() {
  group('decodeJsonResponse', () {
    test('small payload decodes inline', () async {
      const body = '{"a": 1, "b": [true, "x"]}';
      expect(body.length, lessThan(isolateJsonThreshold));
      final decoded = await decodeJsonResponse(body);
      expect(decoded, {
        'a': 1,
        'b': [true, 'x'],
      });
    });

    test('large payload decodes on isolate identically', () async {
      final items = List.generate(
        _largeRowCount,
        (i) => {'id': 'v$i', 'title': 'Song number $i' * _titleRepeats},
      );
      final body = jsonEncode({'items': items});
      expect(body.length, greaterThanOrEqualTo(isolateJsonThreshold));
      final decoded = await decodeJsonResponse(body);
      expect(decoded['items'], hasLength(_largeRowCount));
      expect(decoded['items'][3999]['id'], 'v3999');
      expect(decoded['items'][0]['title'], contains('Song number 0'));
    });
  });

  group('decodeJsonParsed', () {
    /// A parse the way the client uses one: a top-level function, so the
    /// closure carries no state into the worker.
    int countRows(dynamic json) => (json as Map)['rows'] as int;

    test('small payload parses inline', () async {
      const body = '{"rows": 3}';
      expect(body.length, lessThan(isolateJsonThreshold));
      expect(await decodeJsonParsed(body, countRows), 3);
    });

    test('large payload parses on the worker', () async {
      // A shelf-shaped body over the isolate threshold: the parse itself has
      // to cross, so this fails loudly if the tear-off is not sendable.
      final big = jsonEncode({
        'rows': _parsedRowCount,
        'filler': 'x' * (isolateJsonThreshold + _overThresholdSlackBytes),
      });
      expect(big.length, greaterThan(isolateJsonThreshold));
      expect(await decodeJsonParsed(big, countRows), _parsedRowCount);
    });
  });
}
