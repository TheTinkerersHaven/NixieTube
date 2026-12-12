// Unit tests for the JSON helpers: small bodies decode (and parse) inline,
// large ones offload to a worker isolate with identical results.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nixietube/core/innertube/json.dart';

/// Fixture sizes: rows in the large body, how many times a title repeats to
/// push the encoded body over the isolate threshold, and the slack added on
/// top of that threshold.
const _largeRowCount = 4000;
const _titleRepeats = 4;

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
}
