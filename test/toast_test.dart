// App-level news on a phone is the system's own toast: the channel call that
// asks for it, and the hosts that are never asked because they have none.

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nixietube/sys/platform_features.dart';
import 'package:nixietube/sys/toast.dart';

const _channel = MethodChannel('nixietube/toast');

void main() {
  tearDown(() => debugHostOverride = null);

  test('the toast is asked for on Android', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    debugHostOverride = AppPlatform.android;
    final calls = <MethodCall>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_channel, (call) async {
      calls.add(call);

      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));

    expect(await showSystemToast('Saved to your library'), isTrue);
    expect(calls.single.method, 'show');
    expect(calls.single.arguments, {'text': 'Saved to your library'});
    expect(messagesAsToasts(AppPlatform.android), isTrue);
  });

  test('a host with no toasts is not asked at all', () async {
    debugHostOverride = AppPlatform.linux;
    var calls = 0;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_channel, (call) async {
      calls++;

      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));

    expect(await showSystemToast('anything'), isFalse);
    expect(calls, 0);
    expect(messagesAsToasts(AppPlatform.linux), isFalse);
  });
}
