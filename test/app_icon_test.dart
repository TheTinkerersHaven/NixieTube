// The launcher icon's hue buckets: the manifest declares one icon per
// bucket, and the accent colour has to land in the closest one.

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nixietube/sys/app_icon.dart';
import 'package:nixietube/sys/platform_features.dart';

// Hue angles in degrees: the two ends of the wheel, the 45° step per
// bucket, the M3 baseline purple, and the bucket that purple lands in.
const _barelyRedDeg = 20.0;
const _justPastRedDeg = 25.0;
const _bucketStepDeg = 45.0;
const _violetEdgeDeg = 350.0;
const _violetCornerDeg = 340.0;
const _lastDegreeDeg = 359.0;
const _fullTurnDeg = 360.0;
const _baselinePurpleDeg = 258.0;
const _baselinePurpleBucket = 6;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('appIconBucketFor', () {
    test('red is the first bucket', () {
      expect(appIconBucketFor(0), 0);
      expect(appIconBucketFor(_barelyRedDeg), 0);
    });

    test('each 45° step moves one bucket', () {
      for (var bucket = 0; bucket < appIconBuckets; bucket++) {
        expect(appIconBucketFor(bucket * _bucketStepDeg), bucket);
      }
    });

    test('wraps around the wheel', () {
      // 350° is nearer red than violet.
      expect(appIconBucketFor(_violetEdgeDeg), 0);
      expect(appIconBucketFor(_violetCornerDeg), 0);
      expect(appIconBucketFor(_lastDegreeDeg), 0);
      expect(appIconBucketFor(_fullTurnDeg), 0);
    });

    test('picks the nearest, not the lower', () {
      // 25° is closer to 45° (amber) than to 0° (red).
      expect(appIconBucketFor(_justPastRedDeg), 1);
    });

    test('a real accent lands somewhere sane', () {
      // The M3 baseline purple: 258°.
      expect(appIconBucketFor(_baselinePurpleDeg), _baselinePurpleBucket);
      expect(appIconAliasFor(_baselinePurpleBucket), 'IconHue6');
    });
  });

  test('no accent leaves a non-Android icon alone', () async {
    // Nothing to switch to, and no platform channel in a test either.
    await syncLauncherIcon(null);
    await syncLauncherIcon(const Color(0xFF6750A4));
  });

  test('no accent selects the red bucket on Android', () async {
    debugHostOverride = AppPlatform.android;
    addTearDown(() => debugHostOverride = null);
    final calls = <MethodCall>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = MethodChannel('nixietube/app_icon');
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);

      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    await syncLauncherIcon(null);

    expect(calls, hasLength(1));
    expect(calls.single.method, 'setIcon');
    expect(calls.single.arguments, {'alias': 'IconHue0'});
  });
}
