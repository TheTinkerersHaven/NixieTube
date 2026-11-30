// The launcher icon's hue buckets: the manifest declares one icon per
// bucket, and the accent colour has to land in the closest one.

import 'package:flutter/painting.dart' show Color;
import 'package:flutter_test/flutter_test.dart';
import 'package:nixietube/sys/app_icon.dart';

void main() {
  group('appIconBucketFor', () {
    test('red is the first bucket', () {
      expect(appIconBucketFor(0), 0);
      expect(appIconBucketFor(20), 0);
    });

    test('each 45° step moves one bucket', () {
      for (var bucket = 0; bucket < appIconBuckets; bucket++) {
        expect(appIconBucketFor(bucket * 45.0), bucket);
      }
    });

    test('wraps around the wheel', () {
      // 350° is nearer red than violet.
      expect(appIconBucketFor(350), 0);
      expect(appIconBucketFor(340), 0);
      expect(appIconBucketFor(359), 0);
      expect(appIconBucketFor(360), 0);
    });

    test('picks the nearest, not the lower', () {
      // 25° is closer to 45° (amber) than to 0° (red).
      expect(appIconBucketFor(25), 1);
    });

    test('a real accent lands somewhere sane', () {
      // The M3 baseline purple: 258°.
      expect(appIconBucketFor(258), 6);
      expect(appIconAliasFor(6), 'IconHue6');
    });
  });

  test('no accent leaves the icon alone', () async {
    // Nothing to switch to, and no platform channel in a test either.
    await syncLauncherIcon(null);
    await syncLauncherIcon(const Color(0xFF6750A4));
  });
}
