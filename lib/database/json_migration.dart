// Legacy JSON-to-SQLite migration system.
//
// Moves persisted metadata out of the pre-Drift JSON caches (and the even
// older `home.*` properties inside `config.properties`) into [LocalCache]:
//   - `<config>/localRecents.json`  (+ `home.localRecents`)
//   - `<config>/trackMeta.json`     (+ `home.trackMeta`)
//   - `<config>/playCounts.json`    (+ `home.playCounts`)
//   - `<config>/artistAvatars.json` (+ `home.artistAvatars`)
//   - `<cache>/square-covers.json`  (+ `square-covers.json.log`)
//   - `<config>/artist-logos.json`
//   - `<config>/metadata-facts.json`
//
// Playback resumption files (`playback-session.json`, `playback-queue.json`),
// per-download audio/lyrics sidecars, and `config.properties` settings are
// intentionally untouched: Android's native resumption service and the audio
// cache still own them directly.
//
// Each legacy source runs in its own SQLite transaction so a corrupted file
// never blocks the rest, re-runs are idempotent, and source files are cleaned
// up only after their transaction commits.

import 'dart:convert' show jsonDecode;
import 'dart:io' show File;

import 'package:nixietube/core/models/models.dart'
    show AlbumRef, ArtistRef, ReleaseKind, Thumbnail, Track;
import 'package:nixietube/database/database.dart'
    hide ArtistLogo, ArtistLogoUrl;
import 'package:nixietube/database/local_cache.dart';
import 'package:nixietube/sys/artist_logo.dart'
    show ArtistLogoSource, artistLogoCacheName;
import 'package:nixietube/sys/facts.dart' show factsCacheName;
import 'package:nixietube/sys/lastfm.dart' show cleanInfoTitle;
import 'package:nixietube/sys/log.dart' show TaggedLog;
import 'package:nixietube/sys/sys_config.dart' show SysConfig;

const _log = TaggedLog('db.migration');

/// Threshold separating Unix timestamps in seconds from epoch milliseconds.
const int _epochSecondsCeiling = 100000000000;

/// Earliest plausible four-digit release year accepted during import.
const int _minReleaseYear = 1000;

/// Latest plausible four-digit release year accepted during import.
const int _maxReleaseYear = 2999;

/// Minimum segments in a `metadata-facts.json` key (`kind|artist|title`).
const int _minFactsKeyParts = 3;

final RegExp _fourDigitYearRe = RegExp(r'(?:^|\D)(\d{4})(?:\D|$)');
final RegExp _exactFourDigitYearRe = RegExp(r'^\d{4}$');

/// One legacy JSON cache source migrated into SQLite.
enum LegacyJsonSource {
  /// Locally played recent tracks (`localRecents.json` / `home.localRecents`).
  localRecents,

  /// Enriched track credits and albums (`trackMeta.json` / `home.trackMeta`).
  trackMeta,

  /// Local play counts (`playCounts.json` / `home.playCounts`).
  playCounts,

  /// Cached channel avatars (`artistAvatars.json` / `home.artistAvatars`).
  artistAvatars,

  /// Resolved square covers (`square-covers.json` and `.log`).
  squareCovers,

  /// Artist wordmark candidates and misses (`artist-logos.json`).
  artistLogos,

  /// Keyless track and album facts (`metadata-facts.json`).
  metadataFacts,
}

/// Outcome of migrating one [LegacyJsonSource].
enum JsonMigrationStatus {
  /// Data was read and committed into SQLite.
  migrated,

  /// Neither a legacy file nor a legacy config property was present.
  absent,

  /// The source existed and parsed cleanly, but held zero importable entries.
  empty,

  /// Reading, parsing, or committing failed; source files were preserved.
  failed,
}

/// Post-commit disposal policy for migrated legacy files and config keys.
enum JsonMigrationCleanup {
  /// Delete migrated JSON files and remove migrated `home.*` config keys.
  delete,

  /// Rename migrated JSON files to `<path>.migrated` and drop legacy keys.
  archive,

  /// Leave all source files and config keys untouched on disk.
  keep,
}

/// Per-source summary returned inside a [JsonMigrationReport].
class JsonSourceMigrationResult {
  /// Creates an immutable source migration result.
  const JsonSourceMigrationResult({
    required this.source,
    required this.status,
    this.importedCount = 0,
    this.skippedCount = 0,
    this.cleanedUp = false,
    this.error,
  });

  /// Which legacy cache source this result describes.
  final LegacyJsonSource source;

  /// Outcome of processing [source].
  final JsonMigrationStatus status;

  /// Number of valid records imported (or already matched) in SQLite.
  final int importedCount;

  /// Number of malformed or unimportable entries skipped inside the source.
  final int skippedCount;

  /// True when legacy files or config properties were removed or archived.
  final bool cleanedUp;

  /// Failure description when [status] is [JsonMigrationStatus.failed].
  final String? error;
}

/// Summary of one full [JsonCacheMigrator.migrate] run.
class JsonMigrationReport {
  /// Creates an immutable migration report from per-source [results].
  const JsonMigrationReport(this.results);

  /// Outcome for every [LegacyJsonSource], in execution order.
  final List<JsonSourceMigrationResult> results;

  /// True when at least one legacy source existed on disk or in settings.
  bool get hasWork =>
      results.any((r) => r.status != JsonMigrationStatus.absent);

  /// True when any source failed to migrate.
  bool get hasFailures =>
      results.any((r) => r.status == JsonMigrationStatus.failed);

  /// Total valid records imported across all sources.
  int get totalImported => results.fold(0, (sum, r) => sum + r.importedCount);

  /// Total malformed individual entries skipped across all sources.
  int get totalSkipped => results.fold(0, (sum, r) => sum + r.skippedCount);

  /// Lookup helper for one [source]'s result.
  JsonSourceMigrationResult resultFor(LegacyJsonSource source) =>
      results.firstWhere((r) => r.source == source);
}

/// Migrates legacy JSON caches and old `config.properties` cache entries into
/// the Drift-backed [LocalCache].
class JsonCacheMigrator {
  /// Creates a migrator targeting [cache] from [configDirPath] and
  /// [cacheDirPath].
  ///
  /// Pass [config] to also read and clear the oldest `home.*` cache properties
  /// from `config.properties`. [cleanup] controls whether source files are
  /// deleted, archived, or kept after each source's SQLite transaction commits.
  JsonCacheMigrator({
    required this.cache,
    required this.configDirPath,
    required this.cacheDirPath,
    this.config,
    this.cleanup = JsonMigrationCleanup.delete,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  /// Target SQLite cache.
  final LocalCache cache;

  /// Directory holding `config.properties` and the config-dir JSON caches.
  final String configDirPath;

  /// Directory holding `square-covers.json` and `square-covers.json.log`.
  final String cacheDirPath;

  /// Optional settings handle for migrating and clearing legacy `home.*` keys.
  final SysConfig? config;

  /// What to do with source files after each SQLite transaction commits.
  final JsonMigrationCleanup cleanup;

  final DateTime Function() _now;

  static const _legacyConfigKeys = <LegacyJsonSource, String>{
    LegacyJsonSource.localRecents: 'home.localRecents',
    LegacyJsonSource.trackMeta: 'home.trackMeta',
    LegacyJsonSource.playCounts: 'home.playCounts',
    LegacyJsonSource.artistAvatars: 'home.artistAvatars',
  };

  /// Fast check for whether any legacy JSON cache file or legacy settings key
  /// still exists and needs migration.
  bool hasPendingLegacyData() {
    for (final file in _allLegacyFiles()) {
      if (file.existsSync()) return true;
    }
    final sysConfig = config;
    if (sysConfig != null) {
      for (final key in _legacyConfigKeys.values) {
        if (sysConfig.get(key).isNotEmpty) return true;
      }
    }

    return false;
  }

  /// Runs every legacy cache migration in dependency order and returns a
  /// structured [JsonMigrationReport].
  Future<JsonMigrationReport> migrate() async {
    final migratedAt = _now().toUtc().millisecondsSinceEpoch;
    final results = <JsonSourceMigrationResult>[
      await _migrateLocalRecents(migratedAt),
      await _migrateTrackMeta(migratedAt),
      await _migratePlayCounts(migratedAt),
      await _migrateArtistAvatars(migratedAt),
      await _migrateSquareCovers(migratedAt),
      await _migrateArtistLogos(),
      await _migrateMetadataFacts(migratedAt),
    ];

    final report = JsonMigrationReport(results);
    if (report.hasWork) {
      _log.i(
        'JSON migration finished: ${report.totalImported} imported, '
        '${report.totalSkipped} skipped'
        '${report.hasFailures ? ', with failures' : ''}',
      );
    }

    return report;
  }

  List<File> _allLegacyFiles() => [
    _configFile('localRecents'),
    _configFile('trackMeta'),
    _configFile('playCounts'),
    _configFile('artistAvatars'),
    _squareCoversSnapshotFile(),
    _squareCoversLogFile(),
    _configFile(artistLogoCacheName),
    _configFile(factsCacheName),
  ];

  File _configFile(String name) => File('$configDirPath/$name.json');

  File _squareCoversSnapshotFile() => File('$cacheDirPath/square-covers.json');

  File _squareCoversLogFile() => File('$cacheDirPath/square-covers.json.log');

  /// Reads raw JSON for a config-dir cache, falling back to its legacy
  /// `config.properties` key when the file is absent.
  ({String? raw, File file, String? legacyKey, bool hasSource})
  _readConfigSource(LegacyJsonSource source, String fileName) {
    final file = _configFile(fileName);
    final legacyKey = _legacyConfigKeys[source];
    final fileExists = file.existsSync();
    final legacyRaw = legacyKey == null ? '' : (config?.get(legacyKey) ?? '');
    if (!fileExists && legacyRaw.isEmpty) {
      return (raw: null, file: file, legacyKey: legacyKey, hasSource: false);
    }
    if (fileExists) {
      final raw = file.readAsStringSync();

      return (raw: raw, file: file, legacyKey: legacyKey, hasSource: true);
    }

    return (raw: legacyRaw, file: file, legacyKey: legacyKey, hasSource: true);
  }

  Future<JsonSourceMigrationResult> _migrateLocalRecents(int migratedAt) async {
    const source = LegacyJsonSource.localRecents;
    try {
      final input = _readConfigSource(source, 'localRecents');
      if (!input.hasSource) {
        return const JsonSourceMigrationResult(
          source: source,
          status: JsonMigrationStatus.absent,
        );
      }
      final raw = input.raw ?? '';
      if (raw.trim().isEmpty) {
        final cleaned = _cleanupSource(
          [input.file],
          legacyConfigKey: input.legacyKey,
        );

        return JsonSourceMigrationResult(
          source: source,
          status: JsonMigrationStatus.empty,
          cleanedUp: cleaned,
        );
      }

      final decoded = jsonDecode(raw);
      if (decoded is! List) {
        throw const FormatException('localRecents must be a JSON array');
      }

      final tracks = <Track>[];
      final seenVideos = <String>{};
      var skipped = 0;
      for (final item in decoded) {
        final track = _decodeTrack(item);
        if (track == null || track.videoId.isEmpty) {
          skipped++;
          continue;
        }
        if (!seenVideos.add(track.videoId)) continue;
        tracks.add(track);
      }

      if (tracks.isNotEmpty) {
        await cache.database.transaction(() async {
          for (final track in tracks) {
            await _importTrack(track, migratedAt);
          }
          final recents = <Recent>[
            for (var index = 0; index < tracks.length; index++)
              Recent(
                videoId: tracks[index].videoId,
                playedAt: migratedAt,
                seq: tracks.length - index,
              ),
          ];
          await cache.mergeRecents(recents);
        });
      }

      final cleaned = _cleanupSource(
        [input.file],
        legacyConfigKey: input.legacyKey,
      );

      return JsonSourceMigrationResult(
        source: source,
        status: tracks.isEmpty
            ? JsonMigrationStatus.empty
            : JsonMigrationStatus.migrated,
        importedCount: tracks.length,
        skippedCount: skipped,
        cleanedUp: cleaned,
      );
    } on Object catch (error) {
      _log.w('Failed migrating localRecents: $error');

      return JsonSourceMigrationResult(
        source: source,
        status: JsonMigrationStatus.failed,
        error: '$error',
      );
    }
  }

  Future<void> _importTrack(Track track, int migratedAt) async {
    final coverIds = await _upsertTrackCovers(track.thumbnails, migratedAt);
    final artistIds = await _resolveArtists(
      track.artists,
      fallbackArtistId: track.artistId,
      migratedAt: migratedAt,
    );
    final primaryArtistName = track.artists.isNotEmpty
        ? track.artists.first.name
        : '';
    final albumId = await _resolveAlbum(
      track.album,
      primaryArtistName: primaryArtistName,
      primaryArtistIds: artistIds.isEmpty ? const [] : [artistIds.first],
      migratedAt: migratedAt,
    );

    final releaseYear = _parseYear(track.album?.year);
    await cache.upsertSong(
      videoId: track.videoId,
      title: track.title,
      durationMs: track.durationSec > 0 ? track.durationSec * 1000 : null,
      releaseYear: releaseYear,
      remoteLikeCount: track.likeCount >= 0 ? track.likeCount : null,
      remoteLikeCountAt: track.likeCount >= 0 ? migratedAt : null,
      rating: track.rating.name,
      explicit: track.explicit,
      coverArtId: coverIds.coverId,
      squareCoverArtId: coverIds.squareCoverId,
      albumId: albumId,
      updatedAt: migratedAt,
      onlyFillMissing: true,
    );

    if (artistIds.isNotEmpty) {
      await _setSongArtistsIfBetter(track.videoId, artistIds);
    }
  }

  Future<({int? coverId, int? squareCoverId})> _upsertTrackCovers(
    List<Thumbnail> thumbnails,
    int migratedAt,
  ) async {
    Thumbnail? bestSquare;
    Thumbnail? largest;
    for (final thumb in thumbnails) {
      if (thumb.url.trim().isEmpty) continue;
      if (largest == null || thumb.width >= largest.width) largest = thumb;
      if (thumb.isSquare &&
          (bestSquare == null || thumb.width >= bestSquare.width)) {
        bestSquare = thumb;
      }
    }

    int? squareCoverId;
    if (bestSquare != null) {
      squareCoverId = await cache.upsertCoverUrl(
        bestSquare.url,
        width: bestSquare.width > 0 ? bestSquare.width : null,
        height: bestSquare.height > 0 ? bestSquare.height : null,
        isSquare: true,
        updatedAt: migratedAt,
      );
    }

    final display = bestSquare ?? largest;
    int? coverId;
    if (display != null) {
      coverId = identical(display, bestSquare)
          ? squareCoverId
          : await cache.upsertCoverUrl(
              display.url,
              width: display.width > 0 ? display.width : null,
              height: display.height > 0 ? display.height : null,
              isSquare: display.isSquare,
              updatedAt: migratedAt,
            );
    }

    return (coverId: coverId, squareCoverId: squareCoverId);
  }

  Future<JsonSourceMigrationResult> _migrateTrackMeta(int migratedAt) async {
    const source = LegacyJsonSource.trackMeta;
    try {
      final input = _readConfigSource(source, 'trackMeta');
      if (!input.hasSource) {
        return const JsonSourceMigrationResult(
          source: source,
          status: JsonMigrationStatus.absent,
        );
      }
      final raw = input.raw ?? '';
      if (raw.trim().isEmpty) {
        final cleaned = _cleanupSource(
          [input.file],
          legacyConfigKey: input.legacyKey,
        );

        return JsonSourceMigrationResult(
          source: source,
          status: JsonMigrationStatus.empty,
          cleanedUp: cleaned,
        );
      }

      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        throw const FormatException('trackMeta must be a JSON object');
      }

      final parsed = <String, _LegacyTrackMeta>{};
      var skipped = 0;
      decoded.forEach((key, value) {
        if (key is! String || key.trim().isEmpty) {
          skipped++;

          return;
        }
        final meta = _parseLegacyTrackMeta(value);
        if (meta == null) {
          skipped++;

          return;
        }
        parsed[key.trim()] = meta;
      });

      if (parsed.isNotEmpty) {
        await cache.database.transaction(() async {
          for (final entry in parsed.entries) {
            final videoId = entry.key;
            final meta = entry.value;
            final artistIds = await _resolveArtists(
              meta.artists,
              migratedAt: migratedAt,
            );
            final primaryArtistName = meta.artists.isNotEmpty
                ? meta.artists.first.name
                : '';
            final albumId = await _resolveAlbum(
              meta.album,
              primaryArtistName: primaryArtistName,
              primaryArtistIds: artistIds.isEmpty
                  ? const []
                  : [artistIds.first],
              migratedAt: migratedAt,
            );

            await cache.upsertSong(
              videoId: videoId,
              releaseYear: _parseYear(meta.album?.year),
              explicit: meta.explicit,
              albumId: albumId,
              enrichedAt: migratedAt,
              updatedAt: migratedAt,
              onlyFillMissing: true,
            );

            if (artistIds.isNotEmpty) {
              await _setSongArtistsIfBetter(videoId, artistIds);
            }
          }
        });
      }

      final cleaned = _cleanupSource(
        [input.file],
        legacyConfigKey: input.legacyKey,
      );

      return JsonSourceMigrationResult(
        source: source,
        status: parsed.isEmpty
            ? JsonMigrationStatus.empty
            : JsonMigrationStatus.migrated,
        importedCount: parsed.length,
        skippedCount: skipped,
        cleanedUp: cleaned,
      );
    } on Object catch (error) {
      _log.w('Failed migrating trackMeta: $error');

      return JsonSourceMigrationResult(
        source: source,
        status: JsonMigrationStatus.failed,
        error: '$error',
      );
    }
  }

  Future<JsonSourceMigrationResult> _migratePlayCounts(int migratedAt) async {
    const source = LegacyJsonSource.playCounts;
    try {
      final input = _readConfigSource(source, 'playCounts');
      if (!input.hasSource) {
        return const JsonSourceMigrationResult(
          source: source,
          status: JsonMigrationStatus.absent,
        );
      }
      final raw = input.raw ?? '';
      if (raw.trim().isEmpty) {
        final cleaned = _cleanupSource(
          [input.file],
          legacyConfigKey: input.legacyKey,
        );

        return JsonSourceMigrationResult(
          source: source,
          status: JsonMigrationStatus.empty,
          cleanedUp: cleaned,
        );
      }

      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        throw const FormatException('playCounts must be a JSON object');
      }

      final counts = <String, int>{};
      var skipped = 0;
      decoded.forEach((key, value) {
        if (key is String &&
            key.trim().isNotEmpty &&
            value is int &&
            value > 0) {
          counts[key.trim()] = value;
        } else {
          skipped++;
        }
      });

      if (counts.isNotEmpty) {
        await cache.database.transaction(() async {
          for (final entry in counts.entries) {
            await cache.upsertSong(
              videoId: entry.key,
              playCount: entry.value,
              updatedAt: migratedAt,
              onlyFillMissing: true,
            );
          }
        });
      }

      final cleaned = _cleanupSource(
        [input.file],
        legacyConfigKey: input.legacyKey,
      );

      return JsonSourceMigrationResult(
        source: source,
        status: counts.isEmpty
            ? JsonMigrationStatus.empty
            : JsonMigrationStatus.migrated,
        importedCount: counts.length,
        skippedCount: skipped,
        cleanedUp: cleaned,
      );
    } on Object catch (error) {
      _log.w('Failed migrating playCounts: $error');

      return JsonSourceMigrationResult(
        source: source,
        status: JsonMigrationStatus.failed,
        error: '$error',
      );
    }
  }

  Future<JsonSourceMigrationResult> _migrateArtistAvatars(
    int migratedAt,
  ) async {
    const source = LegacyJsonSource.artistAvatars;
    try {
      final input = _readConfigSource(source, 'artistAvatars');
      if (!input.hasSource) {
        return const JsonSourceMigrationResult(
          source: source,
          status: JsonMigrationStatus.absent,
        );
      }
      final raw = input.raw ?? '';
      if (raw.trim().isEmpty) {
        final cleaned = _cleanupSource(
          [input.file],
          legacyConfigKey: input.legacyKey,
        );

        return JsonSourceMigrationResult(
          source: source,
          status: JsonMigrationStatus.empty,
          cleanedUp: cleaned,
        );
      }

      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        throw const FormatException('artistAvatars must be a JSON object');
      }

      final avatars = <String, String>{};
      var skipped = 0;
      decoded.forEach((key, value) {
        if (key is! String || key.trim().isEmpty || value is! String) {
          skipped++;

          return;
        }
        final url = value.trim();
        // Empty strings were negative-cache entries ("looked, none found").
        if (url.isEmpty) return;
        avatars[key.trim()] = url;
      });

      if (avatars.isNotEmpty) {
        await cache.database.transaction(() async {
          for (final entry in avatars.entries) {
            final coverId = await cache.upsertCoverUrl(
              entry.value,
              updatedAt: migratedAt,
            );
            if (coverId == null) continue;
            await cache.upsertArtist(
              artistId: entry.key,
              avatarCoverArtId: coverId,
              updatedAt: migratedAt,
              onlyFillMissing: true,
            );
          }
        });
      }

      final cleaned = _cleanupSource(
        [input.file],
        legacyConfigKey: input.legacyKey,
      );

      return JsonSourceMigrationResult(
        source: source,
        status: avatars.isEmpty
            ? JsonMigrationStatus.empty
            : JsonMigrationStatus.migrated,
        importedCount: avatars.length,
        skippedCount: skipped,
        cleanedUp: cleaned,
      );
    } on Object catch (error) {
      _log.w('Failed migrating artistAvatars: $error');

      return JsonSourceMigrationResult(
        source: source,
        status: JsonMigrationStatus.failed,
        error: '$error',
      );
    }
  }

  Future<JsonSourceMigrationResult> _migrateSquareCovers(
    int migratedAt,
  ) async {
    const source = LegacyJsonSource.squareCovers;
    final snapshotFile = _squareCoversSnapshotFile();
    final logFile = _squareCoversLogFile();
    final hasSnapshot = snapshotFile.existsSync();
    final hasLog = logFile.existsSync();
    if (!hasSnapshot && !hasLog) {
      return const JsonSourceMigrationResult(
        source: source,
        status: JsonMigrationStatus.absent,
      );
    }

    try {
      final covers = <String, String>{};
      var skipped = 0;

      if (hasSnapshot) {
        final raw = snapshotFile.readAsStringSync();
        if (raw.trim().isNotEmpty) {
          final decoded = jsonDecode(raw);
          if (decoded is! Map) {
            throw const FormatException('square-covers.json must be an object');
          }
          decoded.forEach((key, value) {
            if (key is String &&
                value is String &&
                key.trim().isNotEmpty &&
                value.trim().isNotEmpty) {
              covers[key.trim()] = value.trim();
            } else {
              skipped++;
            }
          });
        }
      }

      if (hasLog) {
        for (final line in logFile.readAsLinesSync()) {
          if (line.trim().isEmpty) continue;
          final entry = _parseCoverLogLine(line);
          if (entry == null) {
            skipped++;
            continue;
          }
          covers[entry.$1] = entry.$2;
        }
      }

      if (covers.isNotEmpty) {
        await cache.database.transaction(() async {
          for (final entry in covers.entries) {
            final coverId = await cache.upsertCoverUrl(
              entry.value,
              isSquare: true,
              updatedAt: migratedAt,
            );
            if (coverId == null) continue;
            await cache.upsertSong(
              videoId: entry.key,
              squareCoverArtId: coverId,
              updatedAt: migratedAt,
              onlyFillMissing: true,
            );
          }
        });
      }

      final cleaned = _cleanupSource([snapshotFile, logFile]);

      return JsonSourceMigrationResult(
        source: source,
        status: covers.isEmpty
            ? JsonMigrationStatus.empty
            : JsonMigrationStatus.migrated,
        importedCount: covers.length,
        skippedCount: skipped,
        cleanedUp: cleaned,
      );
    } on Object catch (error) {
      _log.w('Failed migrating square-covers: $error');

      return JsonSourceMigrationResult(
        source: source,
        status: JsonMigrationStatus.failed,
        error: '$error',
      );
    }
  }

  Future<JsonSourceMigrationResult> _migrateArtistLogos() async {
    const source = LegacyJsonSource.artistLogos;
    final file = _configFile(artistLogoCacheName);
    if (!file.existsSync()) {
      return const JsonSourceMigrationResult(
        source: source,
        status: JsonMigrationStatus.absent,
      );
    }

    try {
      final raw = file.readAsStringSync();
      if (raw.trim().isEmpty) {
        final cleaned = _cleanupSource([file]);

        return JsonSourceMigrationResult(
          source: source,
          status: JsonMigrationStatus.empty,
          cleanedUp: cleaned,
        );
      }

      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        throw const FormatException('artist-logos.json must be a JSON object');
      }

      final entries = <String, ArtistLogoEntry>{};
      var skipped = 0;
      decoded.forEach((key, value) {
        if (key is! String || key.trim().isEmpty || value is! Map) {
          skipped++;

          return;
        }
        final at = value['at'];
        final rawUrls = value['urls'];
        if (at is! int || rawUrls is! List) {
          skipped++;

          return;
        }
        final urls = <ArtistLogoUrl>[];
        final seenUrls = <String>{};
        for (final item in rawUrls) {
          if (item is! Map) continue;
          final url = '${item['url'] ?? ''}'.trim();
          if (url.isEmpty || !seenUrls.add(url)) continue;
          urls.add((url: url, source: _logoSourceName(item['source'])));
        }
        entries[key.trim()] = (fetchedAt: _toEpochMs(at), urls: urls);
      });

      if (entries.isNotEmpty) {
        await cache.database.transaction(() async {
          for (final entry in entries.entries) {
            final existing = await cache.loadArtistLogo(entry.key);
            if (existing != null &&
                existing.fetchedAt >= entry.value.fetchedAt) {
              continue;
            }
            await cache.saveArtistLogo(
              entry.key,
              fetchedAt: entry.value.fetchedAt,
              urls: entry.value.urls,
            );
          }
        });
      }

      final cleaned = _cleanupSource([file]);

      return JsonSourceMigrationResult(
        source: source,
        status: entries.isEmpty
            ? JsonMigrationStatus.empty
            : JsonMigrationStatus.migrated,
        importedCount: entries.length,
        skippedCount: skipped,
        cleanedUp: cleaned,
      );
    } on Object catch (error) {
      _log.w('Failed migrating artist-logos: $error');

      return JsonSourceMigrationResult(
        source: source,
        status: JsonMigrationStatus.failed,
        error: '$error',
      );
    }
  }

  Future<JsonSourceMigrationResult> _migrateMetadataFacts(
    int migratedAt,
  ) async {
    const source = LegacyJsonSource.metadataFacts;
    final file = _configFile(factsCacheName);
    if (!file.existsSync()) {
      return const JsonSourceMigrationResult(
        source: source,
        status: JsonMigrationStatus.absent,
      );
    }

    try {
      final raw = file.readAsStringSync();
      if (raw.trim().isEmpty) {
        final cleaned = _cleanupSource([file]);

        return JsonSourceMigrationResult(
          source: source,
          status: JsonMigrationStatus.empty,
          cleanedUp: cleaned,
        );
      }

      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        throw const FormatException(
          'metadata-facts.json must be a JSON object',
        );
      }

      var imported = 0;
      var skipped = 0;

      await cache.database.transaction(() async {
        for (final entry in decoded.entries) {
          final key = '${entry.key}';
          final value = entry.value;
          if (value is! Map) {
            skipped++;
            continue;
          }
          final at = value['at'];
          final facts = value['facts'];
          if (at is! int || facts is! Map) {
            skipped++;
            continue;
          }
          final parts = key.split('|');
          if (parts.length < _minFactsKeyParts) {
            skipped++;
            continue;
          }
          final kind = parts[0];
          final artistKey = parts[1].trim();
          final subjectKey = parts.sublist(2).join('|').trim();
          if (artistKey.isEmpty || subjectKey.isEmpty) {
            skipped++;
            continue;
          }
          final fetchedAt = _toEpochMs(at);

          if (kind == 'track') {
            final handled = await _importTrackFacts(
              artistKey: artistKey,
              titleKey: subjectKey,
              facts: facts,
              fetchedAt: fetchedAt,
              migratedAt: migratedAt,
            );
            if (handled) {
              imported++;
            } else {
              skipped++;
            }
          } else if (kind == 'album') {
            final handled = await _importAlbumFacts(
              artistKey: artistKey,
              albumKey: subjectKey,
              facts: facts,
              fetchedAt: fetchedAt,
              migratedAt: migratedAt,
            );
            if (handled) {
              imported++;
            } else {
              skipped++;
            }
          } else {
            skipped++;
          }
        }
      });

      final cleaned = _cleanupSource([file]);

      return JsonSourceMigrationResult(
        source: source,
        status: imported == 0
            ? JsonMigrationStatus.empty
            : JsonMigrationStatus.migrated,
        importedCount: imported,
        skippedCount: skipped,
        cleanedUp: cleaned,
      );
    } on Object catch (error) {
      _log.w('Failed migrating metadata-facts: $error');

      return JsonSourceMigrationResult(
        source: source,
        status: JsonMigrationStatus.failed,
        error: '$error',
      );
    }
  }

  Future<bool> _importTrackFacts({
    required String artistKey,
    required String titleKey,
    required Map<dynamic, dynamic> facts,
    required int fetchedAt,
    required int migratedAt,
  }) async {
    final genres = _stringList(facts['genres']);
    final albumTitle = '${facts['album'] ?? ''}'.trim();
    final label = '${facts['label'] ?? ''}'.trim();
    final released = '${facts['released'] ?? ''}'.trim();
    final releaseYear = _parseYear(released);
    final about = '${facts['about'] ?? ''}'.trim();
    final aboutSource = _factsSourceOrNull(facts['aboutSource']);
    final releaseSource = _factsSourceOrNull(facts['releaseSource']);

    if (genres.isEmpty &&
        albumTitle.isEmpty &&
        label.isEmpty &&
        releaseYear == null &&
        about.isEmpty) {
      return false;
    }

    // TrackFacts.about holds artist biography prose, so it belongs on artists
    // rather than songs.about.
    final artistId = await _findOrCreateArtistForFacts(artistKey, migratedAt);
    if (about.isNotEmpty) {
      await cache.upsertArtist(
        artistId: artistId,
        about: about,
        aboutSource: aboutSource,
        aboutUpdatedAt: fetchedAt,
        updatedAt: migratedAt,
        onlyFillMissing: true,
      );
    }

    final matchedSongs = await _findSongsForFacts(
      artistId: artistId,
      titleKey: titleKey,
    );

    String? resolvedAlbumId;
    if (albumTitle.isNotEmpty) {
      final existingAlbum = await cache.findAlbumByTitle(
        albumTitle,
        artistId: artistId,
      );
      resolvedAlbumId =
          existingAlbum?.albumId ??
          syntheticAlbumId(title: albumTitle, artist: artistKey);
      await cache.upsertAlbum(
        albumId: resolvedAlbumId,
        title: albumTitle,
        releaseYear: releaseYear,
        releaseDate: released,
        label: label,
        releaseSource: releaseSource,
        updatedAt: migratedAt,
        onlyFillMissing: true,
      );
      if ((await cache.albumArtistIds(resolvedAlbumId)).isEmpty) {
        await cache.replaceAlbumArtists(resolvedAlbumId, [artistId]);
      }
    }

    for (final song in matchedSongs) {
      final targetAlbumId = song.albumId ?? resolvedAlbumId;
      await cache.upsertSong(
        videoId: song.videoId,
        releaseYear: releaseYear,
        releaseDate: released,
        releaseSource: releaseSource,
        factsUpdatedAt: fetchedAt,
        albumId: targetAlbumId,
        updatedAt: migratedAt,
        onlyFillMissing: true,
      );
      if (song.albumId case final existingAlbumId?) {
        if (label.isNotEmpty || releaseYear != null || released.isNotEmpty) {
          await cache.upsertAlbum(
            albumId: existingAlbumId,
            releaseYear: releaseYear,
            releaseDate: released,
            label: label,
            releaseSource: releaseSource,
            updatedAt: migratedAt,
            onlyFillMissing: true,
          );
        }
      }
      if (genres.isNotEmpty &&
          (await cache.songGenreNames(song.videoId)).isEmpty) {
        await cache.replaceSongGenres(song.videoId, genres);
      }
    }

    return true;
  }

  Future<bool> _importAlbumFacts({
    required String artistKey,
    required String albumKey,
    required Map<dynamic, dynamic> facts,
    required int fetchedAt,
    required int migratedAt,
  }) async {
    final genres = _stringList(facts['genres']);
    final about = '${facts['about'] ?? ''}'.trim();
    final aboutSource = _factsSourceOrNull(facts['aboutSource']);
    final releaseSource = _factsSourceOrNull(facts['releaseSource']);
    final rawRelease = facts['release'];
    final release = rawRelease is Map ? rawRelease : null;

    final releaseTitle = '${release?['title'] ?? ''}'.trim();
    final releaseDate = '${release?['date'] ?? ''}'.trim();
    final releaseYear = _parseYear(releaseDate);
    final country = '${release?['country'] ?? ''}'.trim();
    final label = '${release?['label'] ?? ''}'.trim();
    final kind = _releaseKindFromFacts(
      primaryType: '${release?['primaryType'] ?? ''}',
      secondaryTypes: _stringList(release?['secondaryTypes']),
    );

    if (genres.isEmpty &&
        about.isEmpty &&
        releaseTitle.isEmpty &&
        releaseYear == null &&
        label.isEmpty &&
        kind == null) {
      return false;
    }

    final artistId = await _findOrCreateArtistForFacts(artistKey, migratedAt);
    final albumTitle = releaseTitle.isNotEmpty ? releaseTitle : albumKey;
    final existingAlbum = await cache.findAlbumByTitle(
      albumTitle,
      artistId: artistId,
    );
    final albumId =
        existingAlbum?.albumId ??
        syntheticAlbumId(title: albumTitle, artist: artistKey);

    await cache.upsertAlbum(
      albumId: albumId,
      title: albumTitle,
      releaseYear: releaseYear,
      releaseDate: releaseDate,
      country: country,
      kind: kind,
      label: label,
      about: about,
      aboutSource: aboutSource,
      aboutUpdatedAt: about.isEmpty ? null : fetchedAt,
      releaseSource: releaseSource,
      factsUpdatedAt: fetchedAt,
      updatedAt: migratedAt,
      onlyFillMissing: true,
    );
    if ((await cache.albumArtistIds(albumId)).isEmpty) {
      await cache.replaceAlbumArtists(albumId, [artistId]);
    }
    if (genres.isNotEmpty && (await cache.albumGenreNames(albumId)).isEmpty) {
      await cache.replaceAlbumGenres(albumId, genres);
    }

    return true;
  }

  Future<String> _findOrCreateArtistForFacts(
    String artistName,
    int migratedAt,
  ) async {
    final existing = await cache.findArtistByName(artistName);
    if (existing != null) return existing.artistId;
    final id = syntheticArtistId(artistName);
    await cache.upsertArtist(
      artistId: id,
      name: artistName,
      updatedAt: migratedAt,
      onlyFillMissing: true,
    );

    return id;
  }

  Future<List<Song>> _findSongsForFacts({
    required String artistId,
    required String titleKey,
  }) async {
    final target = normalizeEntityKey(titleKey);
    if (target.isEmpty) return const [];
    final links = await (cache.database.select(
      cache.database.songArtists,
    )..where((sa) => sa.artistId.equals(artistId))).get();
    final matched = <Song>[];
    for (final link in links) {
      final song = await cache.songById(link.videoId);
      if (song == null || song.title.isEmpty) continue;
      final rawNorm = normalizeEntityKey(song.title);
      final cleanNorm = normalizeEntityKey(cleanInfoTitle(song.title));
      if (rawNorm == target || cleanNorm == target) {
        matched.add(song);
      }
    }

    return matched;
  }

  Future<List<String>> _resolveArtists(
    List<ArtistRef> artists, {
    String? fallbackArtistId,
    required int migratedAt,
  }) async {
    final ids = <String>[];
    for (final artist in artists) {
      final name = artist.name.trim();
      final browseId = artist.browseId?.trim();
      if ((browseId == null || browseId.isEmpty) && name.isEmpty) continue;

      final String resolvedId;
      if (browseId != null && browseId.isNotEmpty) {
        resolvedId = browseId;
        if (name.isNotEmpty) {
          final syntheticId = syntheticArtistId(name);
          if (await cache.artistById(syntheticId) != null) {
            await cache.mergeOrPromoteArtistId(
              fromArtistId: syntheticId,
              toArtistId: resolvedId,
            );
          }
        }
      } else {
        final existingByName = await cache.findArtistByName(name);
        resolvedId = existingByName?.artistId ?? syntheticArtistId(name);
      }

      await cache.upsertArtist(
        artistId: resolvedId,
        name: name,
        updatedAt: migratedAt,
        onlyFillMissing: true,
      );
      ids.add(resolvedId);
    }

    final fallback = fallbackArtistId?.trim();
    if (ids.isEmpty && fallback != null && fallback.isNotEmpty) {
      await cache.upsertArtist(
        artistId: fallback,
        updatedAt: migratedAt,
        onlyFillMissing: true,
      );
      ids.add(fallback);
    }

    return ids;
  }

  Future<String?> _resolveAlbum(
    AlbumRef? album, {
    required String primaryArtistName,
    required List<String> primaryArtistIds,
    required int migratedAt,
  }) async {
    if (album == null) return null;
    final title = album.name.trim();
    final browseId = album.browseId?.trim();
    if (title.isEmpty && (browseId == null || browseId.isEmpty)) return null;

    final String resolvedId;
    if (browseId != null && browseId.isNotEmpty) {
      resolvedId = browseId;
      if (title.isNotEmpty) {
        final candidateSyntheticIds = <String>{
          syntheticAlbumId(title: title, artist: primaryArtistName),
          syntheticAlbumId(title: title),
        };
        for (final syntheticId in candidateSyntheticIds) {
          if (await cache.albumById(syntheticId) != null) {
            await cache.mergeOrPromoteAlbumId(
              fromAlbumId: syntheticId,
              toAlbumId: resolvedId,
            );
          }
        }
      }
    } else {
      final existing = await cache.findAlbumByTitle(
        title,
        artistId: primaryArtistIds.isEmpty ? null : primaryArtistIds.first,
      );
      resolvedId =
          existing?.albumId ??
          syntheticAlbumId(title: title, artist: primaryArtistName);
    }

    await cache.upsertAlbum(
      albumId: resolvedId,
      title: title,
      releaseYear: _parseYear(album.year),
      kind: album.kind?.name,
      updatedAt: migratedAt,
      onlyFillMissing: true,
    );
    if (primaryArtistIds.isNotEmpty &&
        (await cache.albumArtistIds(resolvedId)).isEmpty) {
      await cache.replaceAlbumArtists(resolvedId, primaryArtistIds);
    }

    return resolvedId;
  }

  /// Replaces a song's artists only when currently empty or when [incomingIds]
  /// is strictly richer (more credited artists, or real channel ids replacing
  /// synthetic ones).
  Future<void> _setSongArtistsIfBetter(
    String videoId,
    List<String> incomingIds,
  ) async {
    final current = await cache.songArtistIds(videoId);
    if (current.isEmpty) {
      await cache.replaceSongArtists(videoId, incomingIds);

      return;
    }
    final currentRealCount = current.where((id) => !isSyntheticId(id)).length;
    final incomingRealCount = incomingIds
        .where((id) => !isSyntheticId(id))
        .length;
    final incomingIsRicher =
        incomingIds.length > current.length ||
        incomingRealCount > currentRealCount;
    if (incomingIsRicher) {
      await cache.replaceSongArtists(videoId, incomingIds);
    }
  }

  bool _cleanupSource(List<File> files, {String? legacyConfigKey}) {
    if (cleanup == JsonMigrationCleanup.keep) return false;
    var touched = false;
    for (final file in files) {
      if (!file.existsSync()) continue;
      try {
        if (cleanup == JsonMigrationCleanup.delete) {
          file.deleteSync();
        } else {
          final archived = File('${file.path}.migrated');
          if (archived.existsSync()) archived.deleteSync();
          file.renameSync(archived.path);
        }
        touched = true;
      } on Object catch (error) {
        _log.w('Could not clean up ${file.path}: $error');
      }
    }
    final sysConfig = config;
    if (legacyConfigKey != null &&
        sysConfig != null &&
        sysConfig.get(legacyConfigKey).isNotEmpty) {
      sysConfig.remove(legacyConfigKey);
      touched = true;
    }

    return touched;
  }

  static Track? _decodeTrack(Object? item) {
    if (item is! Map) return null;
    try {
      return Track.fromJson(item.map((k, v) => MapEntry('$k', v)));
    } on Object catch (_) {
      return null;
    }
  }

  static _LegacyTrackMeta? _parseLegacyTrackMeta(Object? value) {
    if (value is! Map) return null;
    try {
      final artists = <ArtistRef>[];
      final rawArtists = value['a'];
      if (rawArtists is List) {
        for (final row in rawArtists) {
          if (row is List && row.isNotEmpty && row[0] is String) {
            final name = (row[0] as String).trim();
            if (name.isEmpty) continue;
            final browseId = row.length > 1 && row[1] is String
                ? (row[1] as String).trim()
                : null;
            artists.add(
              ArtistRef(
                name,
                browseId: browseId == null || browseId.isEmpty
                    ? null
                    : browseId,
              ),
            );
          }
        }
      }

      AlbumRef? album;
      final rawAlbum = value['al'];
      if (rawAlbum is List && rawAlbum.isNotEmpty && rawAlbum[0] is String) {
        final name = (rawAlbum[0] as String).trim();
        if (name.isNotEmpty) {
          String? browseId;
          ReleaseKind? kind;
          var year = '';
          // `_TrackMeta.toJson()` omitted null optional elements with `?`, so
          // parse trailing slots defensively by value shape as well as order.
          for (var i = 1; i < rawAlbum.length; i++) {
            final slot = rawAlbum[i];
            if (slot is! String) continue;
            final trimmed = slot.trim();
            if (trimmed.isEmpty) continue;
            final matchedKind = _releaseKindByName(trimmed);
            if (matchedKind != null && kind == null) {
              kind = matchedKind;
            } else if (_exactFourDigitYearRe.hasMatch(trimmed) &&
                year.isEmpty) {
              year = trimmed;
            } else {
              browseId ??= trimmed;
            }
          }
          album = AlbumRef(
            name,
            browseId: browseId,
            kind: kind,
            year: year,
          );
        }
      }

      final explicit = value['e'] == 1;
      if (artists.isEmpty && album == null && !explicit) return null;

      return _LegacyTrackMeta(
        artists: artists,
        album: album,
        explicit: explicit,
      );
    } on Object catch (_) {
      return null;
    }
  }

  static (String, String)? _parseCoverLogLine(String line) {
    try {
      final decoded = jsonDecode(line);
      if (decoded is List && decoded.length == 2) {
        final videoId = decoded[0];
        final url = decoded[1];
        if (videoId is String &&
            url is String &&
            videoId.trim().isNotEmpty &&
            url.trim().isNotEmpty) {
          return (videoId.trim(), url.trim());
        }
      }
    } on Object catch (_) {}

    return null;
  }

  static String _logoSourceName(Object? value) {
    final name = '${value ?? ''}'.trim();
    for (final source in ArtistLogoSource.values) {
      if (source.name == name) return source.name;
    }

    return ArtistLogoSource.theAudioDb.name;
  }

  static String? _factsSourceOrNull(Object? value) {
    final name = '${value ?? ''}'.trim();
    if (name.isEmpty || name == 'none') return null;

    return name;
  }

  static List<String> _stringList(Object? value) {
    if (value is! List) return const [];
    final out = <String>[];
    for (final item in value) {
      final text = '$item'.trim();
      if (text.isNotEmpty) out.add(text);
    }

    return out;
  }

  static ReleaseKind? _releaseKindByName(String value) {
    for (final kind in ReleaseKind.values) {
      if (kind.name == value) return kind;
    }

    return null;
  }

  static String? _releaseKindFromFacts({
    required String primaryType,
    required List<String> secondaryTypes,
  }) {
    for (final secondary in secondaryTypes) {
      if (secondary.trim().toLowerCase() == 'compilation') {
        return ReleaseKind.compilation.name;
      }
    }
    switch (primaryType.trim().toLowerCase()) {
      case 'album':
        return ReleaseKind.album.name;
      case 'ep':
        return ReleaseKind.ep.name;
      case 'single':
        return ReleaseKind.single.name;
      case 'compilation':
        return ReleaseKind.compilation.name;
      default:
        return null;
    }
  }

  static int? _parseYear(String? value) {
    if (value == null || value.isEmpty) return null;
    final match = _fourDigitYearRe.firstMatch(value);
    if (match == null) return null;
    final year = int.tryParse(match.group(1) ?? '');
    if (year == null || year < _minReleaseYear || year > _maxReleaseYear) {
      return null;
    }

    return year;
  }

  static int _toEpochMs(int raw) =>
      raw < _epochSecondsCeiling ? raw * 1000 : raw;
}

class _LegacyTrackMeta {
  const _LegacyTrackMeta({
    this.artists = const [],
    this.album,
    this.explicit = false,
  });

  final List<ArtistRef> artists;
  final AlbumRef? album;
  final bool explicit;
}
