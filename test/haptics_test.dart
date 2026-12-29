// Haptics: the app's typed events on the Android bridge, the
// `ui.haptics` switch and its persistence, and the gate AppState keeps in
// sync with the stored setting.

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nixietube/sys/haptics.dart';
import 'package:nixietube/sys/sys_config.dart';

import 'fakes.dart';

/// The bridge MainActivity maps onto Android's action-oriented
/// HapticFeedbackConstants.
const _hapticChannel = MethodChannel('nixietube/haptics');

/// Flush the platform-channel replies queued by a haptic call.
Future<void> _settle() => Future<void>.delayed(Duration.zero);

/// Number of wrappers the wrapper test invokes.
const _callbackRuns = 9;

/// The wrapper test's callback runs once more when the last one is called
/// with haptics off: the control still works, only the feedback is silent.
const _runsWithDisabledCallback = _callbackRuns + 1;

/// Number of verbs the bridge test invokes.
const _effectCount = 15;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<MethodCall> calls;

  setUp(() {
    calls = [];
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    Haptics.enabled = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_hapticChannel, (call) async {
          calls.add(call);

          return null;
        });
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    Haptics.enabled = true;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_hapticChannel, null);
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
  });

  test('each verb reaches the Android bridge with its effect', () async {
    Haptics.tap();
    Haptics.toggle(true);
    Haptics.toggle(false);
    Haptics.select();
    Haptics.frequentTick();
    Haptics.longPress();
    Haptics.contextClick();
    Haptics.gestureStart();
    Haptics.gestureEnd();
    Haptics.thresholdActivate();
    Haptics.thresholdDeactivate();
    Haptics.dragStart();
    Haptics.confirm();
    Haptics.reject();
    Haptics.subtle();
    await _settle();

    expect(calls, hasLength(_effectCount));
    expect(calls.map((c) => c.method), everyElement('perform'));
    expect(calls.map((c) => c.arguments), [
      'tap',
      'toggleOn',
      'toggleOff',
      'select',
      'frequentTick',
      'longPress',
      'contextClick',
      'gestureStart',
      'gestureEnd',
      'thresholdActivate',
      'thresholdDeactivate',
      'dragStart',
      'confirm',
      'reject',
      'subtle',
    ]);
  });

  test('the switch silences every verb and the drag feedback', () async {
    Haptics.enabled = false;
    Haptics.tap();
    Haptics.select();
    Haptics.confirm();
    Haptics.tapThen(() {})?.call();
    Haptics.toggleThen((_) {})?.call(true);
    await _settle();

    expect(calls, isEmpty);
    expect(Haptics.dragFeedback, M3EHapticFeedback.none);

    Haptics.enabled = true;
    expect(Haptics.dragFeedback, M3EHapticFeedback.light);
  });

  test('the drag configs are the bookend-free tracker shapes', () {
    expect(Haptics.dragFeedback, M3EHapticFeedback.light);
    expect(Haptics.continuousDrag.enableContinuousDrag, isTrue);
    expect(Haptics.continuousDrag.vibrateOnLowerBookend, isFalse);
    expect(Haptics.continuousDrag.vibrateOnUpperBookend, isFalse);
    expect(Haptics.discreteDrag.enableContinuousDrag, isFalse);
    expect(Haptics.discreteDrag.vibrateOnLowerBookend, isFalse);
    expect(Haptics.discreteDrag.vibrateOnUpperBookend, isFalse);
  });

  test('wrappers fire the haptic first and keep null null', () async {
    var ran = 0;
    final tap = Haptics.tapThen(() => ran++);
    final select = Haptics.selectThen(() => ran++);
    final confirm = Haptics.confirmThen(() => ran++);
    final reject = Haptics.rejectThen(() => ran++);
    final longPress = Haptics.longPressThen(() => ran++);
    final contextClick = Haptics.contextClickThen(() => ran++);
    final toggle = Haptics.toggleThen((on) {
      expect(on, isTrue);
      ran++;
    });
    final index = Haptics.selectIndexThen((i) {
      expect(i, 2);
      ran++;
    });
    final nullableToggle = Haptics.toggleNullableThen((on) {
      expect(on, isFalse);
      ran++;
    });

    tap?.call();
    select?.call();
    confirm?.call();
    reject?.call();
    longPress?.call();
    contextClick?.call();
    toggle?.call(true);
    index?.call(2);
    nullableToggle?.call(false);
    await _settle();

    expect(ran, _callbackRuns);
    expect(calls.map((c) => c.arguments), [
      'tap',
      'select',
      'confirm',
      'reject',
      'longPress',
      'contextClick',
      'toggleOn',
      'select',
      'toggleOff',
    ]);
    expect(Haptics.tapThen(null), isNull);
    expect(Haptics.selectThen(null), isNull);
    expect(Haptics.confirmThen(null), isNull);
    expect(Haptics.rejectThen(null), isNull);
    expect(Haptics.longPressThen(null), isNull);
    expect(Haptics.contextClickThen(null), isNull);
    expect(Haptics.toggleThen(null), isNull);
    expect(Haptics.selectIndexThen(null), isNull);
    expect(Haptics.toggleNullableThen(null), isNull);

    Haptics.enabled = false;
    tap?.call();
    expect(ran, _runsWithDisabledCallback);
  });

  test('other hosts fall back to Flutter HapticFeedback', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    final platformCalls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          platformCalls.add(call);

          return null;
        });

    Haptics.tap();
    Haptics.gestureStart();
    Haptics.gestureEnd();
    Haptics.thresholdDeactivate();
    Haptics.select();
    Haptics.frequentTick();
    Haptics.toggle(true);
    Haptics.toggle(false);
    Haptics.subtle();
    Haptics.longPress();
    Haptics.contextClick();
    Haptics.thresholdActivate();
    Haptics.dragStart();
    Haptics.confirm();
    Haptics.reject();
    await _settle();

    expect(
      platformCalls.map((c) => c.method),
      everyElement('HapticFeedback.vibrate'),
    );
    expect(platformCalls.map((c) => c.arguments), [
      'HapticFeedbackType.lightImpact',
      'HapticFeedbackType.lightImpact',
      'HapticFeedbackType.lightImpact',
      'HapticFeedbackType.lightImpact',
      'HapticFeedbackType.selectionClick',
      'HapticFeedbackType.selectionClick',
      'HapticFeedbackType.selectionClick',
      'HapticFeedbackType.selectionClick',
      'HapticFeedbackType.selectionClick',
      null,
      'HapticFeedbackType.mediumImpact',
      'HapticFeedbackType.mediumImpact',
      'HapticFeedbackType.mediumImpact',
      'HapticFeedbackType.successNotification',
      'HapticFeedbackType.errorNotification',
    ]);
  });

  test('ui.haptics defaults on and persists', () {
    final dir = Directory.systemTemp.createTempSync('nt-haptics-config');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = '${dir.path}/config.properties';

    final config = SysConfig(configPath: path);
    expect(config.haptics, isTrue);

    config.haptics = false;
    expect(SysConfig(configPath: path).haptics, isFalse);

    SysConfig(configPath: path).haptics = true;
    expect(SysConfig(configPath: path).haptics, isTrue);
  });

  test('AppState mirrors the stored switch into the gate', () async {
    final dir = Directory.systemTemp.createTempSync('nt-haptics-state');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = '${dir.path}/config.properties';
    SysConfig(configPath: path).haptics = false;
    Haptics.enabled = true;

    final state = await bootAppState(
      tube: FakeTube(),
      configPath: path,
    );
    expect(state.config.haptics, isFalse);
    expect(Haptics.enabled, isFalse);

    state.config.haptics = true;
    state.refreshConfig();
    expect(Haptics.enabled, isTrue);

    state.config.haptics = false;
    state.refreshConfig();
    expect(Haptics.enabled, isFalse);
  });
}
