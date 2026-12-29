// The Last.fm service owns its status and publishes it; the settings card
// listens to the service directly, so there is no mirror provider to test.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nixietube/sys/lastfm.dart';
import 'package:nixietube/sys/sys_config.dart';

void main() {
  test('the service owns its status and notifies when it changes', () {
    final dir = Directory.systemTemp.createTempSync('nt-lfm-status-test');
    addTearDown(() => dir.deleteSync(recursive: true));
    final config = SysConfig(configPath: '${dir.path}/config.properties');
    final service = LastFmService(config: config);
    addTearDown(service.dispose);

    final statuses = <String>[];
    service.addListener(() => statuses.add(service.status));

    // Scrobbling starts disabled; the constructor publishes that without
    // notifying for the initial value.
    expect(service.status, 'disabled');
    expect(statuses, isEmpty);

    config.lastfmEnabled = true;
    config.lastfmSessionKey = 'newsk';
    config.lastfmUsername = 'bob';
    service.refreshStatus();

    expect(service.status, 'signed in as bob');
    expect(statuses, ['signed in as bob']);

    service.logout();

    expect(service.status, 'signed out');
    expect(statuses, ['signed in as bob', 'signed out']);
  });
}
