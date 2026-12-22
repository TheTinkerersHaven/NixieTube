// Android updates use the APK published for the device's ABI, not the
// desktop AppImage. The platform channel and HTTP client are mocked here.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nixietube/sys/platform_features.dart';
import 'package:nixietube/sys/updater.dart';

import 'mock_dio.dart';

const _arm64Url = 'https://example.com/NixieTube-9.9.9-arm64-v8a.apk';
const _appImageUrl = 'https://example.com/NixieTube-9.9.9-x86_64.AppImage';

const _apkByteP = 0x50;
const _apkByteK = 0x4b;
const _apkByte3 = 0x03;
const _apkByte4 = 0x04;
const _apkHeader = [_apkByteP, _apkByteK, _apkByte3, _apkByte4];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Android checks select the APK for the device ABI', () async {
    debugHostOverride = AppPlatform.android;
    addTearDown(() => debugHostOverride = null);
    const channel = MethodChannel('nixietube/updater');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'supportedAbis') return ['arm64-v8a'];

      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final dio = mockDio(
      (_) async => (
        200,
        jsonEncode({
          'tag_name': 'v9.9.9',
          'assets': [
            {
              'name': 'NixieTube-9.9.9-x86_64.AppImage',
              'browser_download_url': _appImageUrl,
            },
            {
              'name': 'NixieTube-9.9.9-arm64-v8a.apk',
              'browser_download_url': _arm64Url,
            },
          ],
        }),
      ),
    );

    final info = await Updater(dio: dio).checkForUpdates();

    expect(info, isNotNull);
    expect(info?.downloadUrl, _arm64Url);
    expect(info?.kind, UpdateAssetKind.apk);
  });

  test('an unmatched ABI never selects another architecture', () async {
    final dio = mockDio(
      (_) async => (
        200,
        jsonEncode({
          'tag_name': 'v9.9.9',
          'assets': [
            {
              'name': 'NixieTube-9.9.9-x86_64.AppImage',
              'browser_download_url': _appImageUrl,
            },
            {
              'name': 'NixieTube-9.9.9-arm64-v8a.apk',
              'browser_download_url': _arm64Url,
            },
          ],
        }),
      ),
    );
    final updater = Updater(
      dio: dio,
      platform: AppPlatform.android,
      androidAbis: const ['x86_64'],
    );

    final info = await updater.checkForUpdates();

    expect(info, isNull);
  });

  test('a downloaded APK is handed to the Android installer', () async {
    final directory = Directory.systemTemp.createTempSync('nt-android-update');
    addTearDown(() => directory.deleteSync(recursive: true));
    const channel = MethodChannel('nixietube/updater');
    final calls = <MethodCall>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);

      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final updater = Updater(
      platform: AppPlatform.android,
      updateDirectoryPath: directory.path,
      download: (url, path) async {
        await File(path).writeAsBytes(_apkHeader, flush: true);
      },
    );

    final result = await updater.applyUpdate(
      const UpdateInfo(
        version: '9.9.9',
        downloadUrl: _arm64Url,
        kind: UpdateAssetKind.apk,
      ),
    );

    expect(result, '${directory.path}/nixietube-update.apk');
    expect(calls, hasLength(1));
    expect(calls.single.method, 'installApk');
    expect(calls.single.arguments, {'path': result});
    expect(File('${directory.path}/nixietube-update.apk').existsSync(), isTrue);
    expect(
      File('${directory.path}/nixietube-update.apk.part.$pid').existsSync(),
      isFalse,
    );
  });

  test('a payload that is not an APK never reaches the installer', () async {
    final directory = Directory.systemTemp.createTempSync('nt-android-update');
    addTearDown(() => directory.deleteSync(recursive: true));
    var installerCalls = 0;
    final updater = Updater(
      platform: AppPlatform.android,
      updateDirectoryPath: directory.path,
      download: (url, path) async {
        await File(path).writeAsBytes(const <int>[0], flush: true);
      },
      installApk: (path) async {
        installerCalls++;

        return true;
      },
    );

    final result = await updater.applyUpdate(
      const UpdateInfo(
        version: '9.9.9',
        downloadUrl: _arm64Url,
        kind: UpdateAssetKind.apk,
      ),
    );

    expect(result, isNull);
    expect(installerCalls, 0);
    expect(
      File('${directory.path}/nixietube-update.apk').existsSync(),
      isFalse,
    );
  });
}
