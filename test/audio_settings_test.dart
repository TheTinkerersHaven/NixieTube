// The two Playback sliders: the cache size cap and how many queue rows
// are downloaded ahead. Both are plain settings, so a sandboxed
// SysConfig over a temp directory is enough — no audio, no network.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:nixietube/core/player/loudness.dart' show NormalizationLevel;
import 'package:nixietube/sys/sys_config.dart';

/// A cache size picked off the slider, and the step 700 snaps down to.
const _pickedCacheMb = 2048;
const _snappedCacheMb = 512;

/// A trim and a download-ahead count picked off their sliders, and a
/// count past the ceiling.
const _pickedAttenuationDb = 12;
const _pickedDownloadAhead = 7;
const _pastMaxDownloadAhead = 99;

void main() {
  late Directory dir;
  late SysConfig config;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('nt-audio-settings');
    config = SysConfig(configPath: '${dir.path}/config.properties');
    addTearDown(() => dir.deleteSync(recursive: true));
  });

  group('cache size', () {
    test('defaults to half a gigabyte, a slider step', () {
      expect(config.audioCacheMb, defaultAudioCacheMb);
      expect(audioCacheMbSteps, contains(config.audioCacheMb));
    });

    test('a picked step survives a reload', () {
      config.audioCacheMb = _pickedCacheMb;

      final reloaded = SysConfig(configPath: '${dir.path}/config.properties');
      expect(reloaded.audioCacheMb, _pickedCacheMb);
    });

    test('a value between steps snaps to the nearest one', () {
      config.set('audio.cacheMb', '700');

      expect(config.audioCacheMb, _snappedCacheMb);
    });

    test('junk falls back to the default', () {
      config.set('audio.cacheMb', 'big');

      expect(config.audioCacheMb, defaultAudioCacheMb);
    });
  });

  group('output trim', () {
    test('defaults to untouched and unnormalised', () {
      expect(config.audioAttenuationDb, 0);
      expect(config.loudnessNormalization, isFalse);
    });

    test('a picked step survives a reload', () {
      config.audioAttenuationDb = _pickedAttenuationDb;

      final reloaded = SysConfig(configPath: '${dir.path}/config.properties');
      expect(reloaded.audioAttenuationDb, _pickedAttenuationDb);
    });

    test('a value that is not a step reads as untouched', () {
      // The slider has to have a position, and half a step is not one.
      config.set('audio.attenuationDb', '7');
      expect(config.audioAttenuationDb, 0);

      config.set('audio.attenuationDb', 'loud');
      expect(config.audioAttenuationDb, 0);
    });

    test('the normalization toggle survives a reload', () {
      config.loudnessNormalization = true;

      final reloaded = SysConfig(configPath: '${dir.path}/config.properties');
      expect(reloaded.loudnessNormalization, isTrue);
    });

    test('normalization level defaults to Loud and survives a reload', () {
      expect(config.normalizationLevel, NormalizationLevel.loud);

      config.normalizationLevel = NormalizationLevel.normal;
      var reloaded = SysConfig(configPath: '${dir.path}/config.properties');
      expect(reloaded.normalizationLevel, NormalizationLevel.normal);

      config.normalizationLevel = NormalizationLevel.quiet;
      reloaded = SysConfig(configPath: '${dir.path}/config.properties');
      expect(reloaded.normalizationLevel, NormalizationLevel.quiet);

      config.set('audio.normalizationLevel', 'bogus');
      expect(config.normalizationLevel, NormalizationLevel.loud);
    });
  });

  group('download ahead', () {
    test('defaults to three rows', () {
      expect(config.audioDownloadAhead, defaultAudioDownloadAhead);
    });

    test('a picked count survives a reload', () {
      config.audioDownloadAhead = _pickedDownloadAhead;

      final reloaded = SysConfig(configPath: '${dir.path}/config.properties');
      expect(reloaded.audioDownloadAhead, _pickedDownloadAhead);
    });

    test('is held between one row and the slider ceiling', () {
      config.audioDownloadAhead = 0;
      expect(config.audioDownloadAhead, 1);

      config.audioDownloadAhead = _pastMaxDownloadAhead;
      expect(config.audioDownloadAhead, maxAudioDownloadAhead);

      config.set('audio.downloadAhead', 'lots');
      expect(config.audioDownloadAhead, defaultAudioDownloadAhead);
    });
  });
}
