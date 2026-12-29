// High-level cache operations over the Drift database.
//
// The database owns persistence; this class owns the repository operations the
// app and legacy JSON migrator share: cover upserts and orphan cleanup, artist
// and album upserts with ID promotion/collision merging, song/genre/credit
// writes without `INSERT OR REPLACE`, artist-logo refreshes, and recents.

import 'dart:io';
import 'dart:math' as math;

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:nixietube/core/models/models.dart'
    show AlbumRef, ArtistRef, RatingStatus, ReleaseKind, Thumbnail, Track;
import 'package:nixietube/database/database.dart';
import 'package:nixietube/sys/lastfm.dart' show cleanInfoTitle;

/// One cached artist-logo address and the source that found it.
typedef ArtistLogoUrl = ({String url, String source});

/// A cached logo entry with its fetched timestamp and candidate URLs.
typedef ArtistLogoEntry = ({int fetchedAt, List<ArtistLogoUrl> urls});

/// Parsed dimensions and squareness for a cover URL.
typedef CoverMetadata = ({int? width, int? height, bool isSquare});

/// Cached panel enrichment for one track: fuller artists, album, explicit flag.
typedef TrackMetaEntry = ({
  List<ArtistRef> artists,
  AlbumRef? album,
  bool explicit,
});

/// Cached track facts loaded back from SQLite.
typedef StoredTrackFacts = ({
  List<String> genres,
  String album,
  String label,
  String released,
  String about,
  String? aboutSource,
  String? releaseSource,
  int fetchedAt,
});

/// Cached album facts loaded back from SQLite.
typedef StoredAlbumFacts = ({
  List<String> genres,
  String about,
  String? aboutSource,
  String title,
  String releaseDate,
  String country,
  String label,
  String primaryType,
  String? releaseSource,
  int fetchedAt,
});

/// Prefix for locally synthesized artist identifiers when no channel id is
/// known yet. Promoted to a real `UC…` id via [LocalCache.mergeOrPromoteArtistId].
const syntheticArtistIdPrefix = 'local:artist:';

/// Prefix for locally synthesized album identifiers when no browse id is known
/// yet. Promoted to a real `MPRE…` id via [LocalCache.mergeOrPromoteAlbumId].
const syntheticAlbumIdPrefix = 'local:album:';

final RegExp _whitespaceRe = RegExp(r'\s+');
final RegExp _googleResizeRe = RegExp(r'=[^/]+$');
final RegExp _googleWidthHeightRe = RegExp(r'=w(\d+)-h(\d+)(?:\D|$)');
final RegExp _googleSquareSizeRe = RegExp(r'=s(\d+)(?:\D|$)');

/// Collapses internal whitespace, trims, and casefolds [value] in Dart so
/// Unicode keys normalize consistently alongside SQLite's `COLLATE NOCASE`.
String normalizeEntityKey(String value) =>
    value.trim().replaceAll(_whitespaceRe, ' ').toLowerCase();

/// Deterministic genre key after Unicode casefolding.
String normalizeGenreKey(String name) => normalizeEntityKey(name);

/// Deterministic synthetic artist id for an unlinked artist credit.
String syntheticArtistId(String name) =>
    '$syntheticArtistIdPrefix${normalizeEntityKey(name)}';

/// Deterministic synthetic album id for an unlinked release reference.
String syntheticAlbumId({required String title, String artist = ''}) =>
    '$syntheticAlbumIdPrefix${normalizeEntityKey(artist)}|'
    '${normalizeEntityKey(title)}';

/// True when [id] is a locally synthesized placeholder id rather than a
/// YouTube Music browse/channel id.
bool isSyntheticId(String id) =>
    id.startsWith(syntheticArtistIdPrefix) ||
    id.startsWith(syntheticAlbumIdPrefix);

/// Canonical deduplication key for a cover art [url].
///
/// Google image hosts (`googleusercontent.com`, `ggpht.com`) serve multiple
/// sizes of the same asset by appending `=w544-h544-l90-rj` or `=s120-…`.
/// Stripping that suffix collapses all renditions of one cover onto a single
/// `cover_art` row while preserving the best representative URL.
String canonicalCoverKey(String url) {
  final trimmed = url.trim();
  if (trimmed.isEmpty) return '';
  final parsed = Uri.tryParse(trimmed);
  if (parsed == null || !parsed.hasScheme || parsed.host.isEmpty) {
    return trimmed;
  }
  final host = parsed.host.toLowerCase();
  final clean = parsed.removeFragment().toString();
  if (_isGoogleImageHost(host)) {
    return clean.replaceFirst(_googleResizeRe, '');
  }

  return clean;
}

/// Infers cover dimensions and whether the artwork is square from explicit
/// dimensions or Google's `=w{W}-h{H}` / `=s{N}` URL parameters.
CoverMetadata inferCoverMetadata(
  String url, {
  int? width,
  int? height,
  bool? isSquare,
}) {
  var resolvedWidth = width != null && width > 0 ? width : null;
  var resolvedHeight = height != null && height > 0 ? height : null;

  if (resolvedWidth == null || resolvedHeight == null) {
    final whMatch = _googleWidthHeightRe.firstMatch(url);
    if (whMatch != null) {
      resolvedWidth ??= int.tryParse(whMatch.group(1) ?? '');
      resolvedHeight ??= int.tryParse(whMatch.group(2) ?? '');
    } else {
      final sizeMatch = _googleSquareSizeRe.firstMatch(url);
      if (sizeMatch != null) {
        final side = int.tryParse(sizeMatch.group(1) ?? '');
        resolvedWidth ??= side;
        resolvedHeight ??= side;
      }
    }
  }

  final validWidth = resolvedWidth != null && resolvedWidth > 0
      ? resolvedWidth
      : null;
  final validHeight = resolvedHeight != null && resolvedHeight > 0
      ? resolvedHeight
      : null;
  final square =
      isSquare ??
      (validWidth != null && validHeight != null && validWidth == validHeight);

  return (width: validWidth, height: validHeight, isSquare: square);
}

bool _isGoogleImageHost(String host) =>
    host == 'googleusercontent.com' ||
    host.endsWith('.googleusercontent.com') ||
    host == 'ggpht.com' ||
    host.endsWith('.ggpht.com');

/// Opens and owns the app's local metadata database.
class LocalCache {
  /// Creates a cache handle around the database.
  LocalCache(this._db);

  final LocalDatabase _db;

  /// The underlying database, for repository tests and advanced queries.
  LocalDatabase get database => _db;

  /// Opens the app database, creating it when needed.
  static Future<LocalCache> open({String? path}) async {
    final DatabaseConnection connection;
    if (path != null) {
      connection = DatabaseConnection(
        NativeDatabase(File(path)),
        closeStreamsSynchronously: true,
      );
    } else {
      final opened = await LocalDatabase.open();

      return LocalCache(opened);
    }

    return LocalCache(LocalDatabase(connection));
  }

  /// Opens an in-memory database synchronously for tests and default providers.
  factory LocalCache.inMemory() => LocalCache(LocalDatabase.inMemory());

  /// Opens an in-memory database for tests.
  static Future<LocalCache> openInMemory() async => LocalCache.inMemory();

  /// Closes the database.
  Future<void> close() => _db.close();

  /// Inserts or updates a cover by its canonical key. Returns the cover id.
  Future<int> upsertCover({
    required String canonicalKey,
    required String url,
    int? width,
    int? height,
    required bool isSquare,
    int? updatedAt,
  }) async {
    final timestamp = updatedAt ?? _now;
    final existing = await coverByKey(canonicalKey);
    if (existing != null) {
      final update = _db.update(_db.coverArt)
        ..where((cover) => cover.canonicalKey.equals(canonicalKey));
      await update.write(
        CoverArtCompanion(
          url: Value(url),
          width: Value(width),
          height: Value(height),
          isSquare: Value(isSquare ? 1 : 0),
          updatedAt: Value(timestamp),
        ),
      );

      return existing.coverId;
    }

    await _db
        .into(_db.coverArt)
        .insert(
          CoverArtCompanion.insert(
            canonicalKey: canonicalKey,
            url: url,
            width: Value(width),
            height: Value(height),
            isSquare: isSquare ? 1 : 0,
            updatedAt: timestamp,
          ),
        );
    final inserted = await coverByKey(canonicalKey);
    if (inserted == null) {
      throw StateError('Cover $canonicalKey was not written');
    }

    return inserted.coverId;
  }

  /// Inserts or updates a cover from a raw [url], deduplicating by
  /// [canonicalCoverKey] and keeping the higher-resolution representative URL
  /// when an existing entry already carries larger known dimensions.
  Future<int?> upsertCoverUrl(
    String url, {
    int? width,
    int? height,
    bool? isSquare,
    int? updatedAt,
  }) async {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return null;
    final key = canonicalCoverKey(trimmed);
    if (key.isEmpty) return null;

    final meta = inferCoverMetadata(
      trimmed,
      width: width,
      height: height,
      isSquare: isSquare,
    );
    final existing = await coverByKey(key);
    if (existing != null) {
      final existingArea = _pixelArea(existing.width, existing.height);
      final incomingArea = _pixelArea(meta.width, meta.height);
      final keepExistingUrl = existingArea > incomingArea;

      return upsertCover(
        canonicalKey: key,
        url: keepExistingUrl ? existing.url : trimmed,
        width: keepExistingUrl
            ? existing.width
            : (meta.width ?? existing.width),
        height: keepExistingUrl
            ? existing.height
            : (meta.height ?? existing.height),
        isSquare: existing.isSquare == 1 || meta.isSquare,
        updatedAt: updatedAt,
      );
    }

    return upsertCover(
      canonicalKey: key,
      url: trimmed,
      width: meta.width,
      height: meta.height,
      isSquare: meta.isSquare,
      updatedAt: updatedAt,
    );
  }

  /// Reads a cover by canonical key, or null when it is not stored.
  Future<CoverArtData?> coverByKey(String canonicalKey) async {
    return (_db.select(_db.coverArt)
          ..where((cover) => cover.canonicalKey.equals(canonicalKey)))
        .getSingleOrNull();
  }

  /// Deletes covers that no song, album or artist references.
  ///
  /// The foreign keys are RESTRICT, so this only removes rows that are
  /// genuinely unreferenced; a wrong predicate fails instead of detaching a
  /// cover still in use.
  Future<void> deleteOrphanCovers() async {
    await _db.customStatement('''
      DELETE FROM cover_art
      WHERE NOT EXISTS (
        SELECT 1 FROM songs
        WHERE cover_art_id = cover_art.cover_id
           OR square_cover_art_id = cover_art.cover_id
      )
      AND NOT EXISTS (
        SELECT 1 FROM albums WHERE cover_art_id = cover_art.cover_id
      )
      AND NOT EXISTS (
        SELECT 1 FROM artists
        WHERE avatar_cover_art_id = cover_art.cover_id
           OR banner_cover_art_id = cover_art.cover_id
      )
    ''');
  }

  /// Ensures a genre row exists using Dart Unicode casefolding and SQLite's
  /// `COLLATE NOCASE` uniqueness, returning its `genre_id` (or null for blank).
  Future<String?> upsertGenre(String name) async {
    final cleaned = name.trim().replaceAll(_whitespaceRe, ' ');
    if (cleaned.isEmpty) return null;
    final genreId = normalizeGenreKey(cleaned);

    final byId = await (_db.select(
      _db.genres,
    )..where((g) => g.genreId.equals(genreId))).getSingleOrNull();
    if (byId != null) return byId.genreId;

    final byName = await (_db.select(
      _db.genres,
    )..where((g) => g.name.equals(cleaned))).getSingleOrNull();
    if (byName != null) return byName.genreId;

    await _db
        .into(_db.genres)
        .insert(GenresCompanion.insert(genreId: genreId, name: cleaned));

    return genreId;
  }

  /// Reads one artist by primary key, or null when absent.
  Future<Artist?> artistById(String artistId) {
    return (_db.select(
      _db.artists,
    )..where((a) => a.artistId.equals(artistId))).getSingleOrNull();
  }

  /// Finds an artist whose normalized name matches [name], preferring a real
  /// YouTube channel id over a synthesized local placeholder.
  Future<Artist?> findArtistByName(String name) async {
    final target = normalizeEntityKey(name);
    if (target.isEmpty) return null;
    final rows = await _db.select(_db.artists).get();
    Artist? syntheticMatch;
    for (final row in rows) {
      if (normalizeEntityKey(row.name) != target) continue;
      if (!isSyntheticId(row.artistId)) return row;
      syntheticMatch ??= row;
    }

    return syntheticMatch;
  }

  /// Inserts or updates an artist without using `INSERT OR REPLACE`.
  ///
  /// When [onlyFillMissing] is true, existing non-empty values are kept and
  /// `about` is updated only when missing or when [aboutUpdatedAt] is newer.
  Future<void> upsertArtist({
    required String artistId,
    String? name,
    String? description,
    String? about,
    String? aboutSource,
    int? aboutUpdatedAt,
    int? avatarCoverArtId,
    int? bannerCoverArtId,
    int? updatedAt,
    bool onlyFillMissing = false,
  }) async {
    final timestamp = updatedAt ?? _now;
    final cleanName = name?.trim();
    final cleanDescription = _nonEmptyOrNull(description);
    final cleanAbout = _nonEmptyOrNull(about);
    final cleanAboutSource = cleanAbout == null
        ? null
        : _nonEmptyOrNull(aboutSource);

    final existing = await artistById(artistId);
    if (existing == null) {
      await _db
          .into(_db.artists)
          .insert(
            ArtistsCompanion.insert(
              artistId: artistId,
              name: cleanName ?? '',
              description: Value(cleanDescription),
              about: Value(cleanAbout),
              aboutSource: Value(cleanAboutSource),
              aboutUpdatedAt: Value(cleanAbout == null ? null : aboutUpdatedAt),
              avatarCoverArtId: Value(avatarCoverArtId),
              bannerCoverArtId: Value(bannerCoverArtId),
              updatedAt: timestamp,
            ),
          );

      return;
    }

    final nextName = _pickText(
      existing.name,
      cleanName,
      onlyFillMissing: onlyFillMissing,
    );
    final nextDescription = _pickNullableText(
      existing.description,
      cleanDescription,
      onlyFillMissing: onlyFillMissing,
    );
    final takeAbout = _shouldTakeAbout(
      existingAbout: existing.about,
      existingUpdatedAt: existing.aboutUpdatedAt,
      incomingAbout: cleanAbout,
      incomingUpdatedAt: aboutUpdatedAt,
      onlyFillMissing: onlyFillMissing,
    );
    final nextAvatar = _pickNullableInt(
      existing.avatarCoverArtId,
      avatarCoverArtId,
      onlyFillMissing: onlyFillMissing,
    );
    final nextBanner = _pickNullableInt(
      existing.bannerCoverArtId,
      bannerCoverArtId,
      onlyFillMissing: onlyFillMissing,
    );

    final update = _db.update(_db.artists)
      ..where((a) => a.artistId.equals(artistId));
    await update.write(
      ArtistsCompanion(
        name: Value(nextName),
        description: Value(nextDescription),
        about: takeAbout ? Value(cleanAbout) : const Value.absent(),
        aboutSource: takeAbout ? Value(cleanAboutSource) : const Value.absent(),
        aboutUpdatedAt: takeAbout
            ? Value(aboutUpdatedAt)
            : const Value.absent(),
        avatarCoverArtId: Value(nextAvatar),
        bannerCoverArtId: Value(nextBanner),
        updatedAt: Value(math.max(existing.updatedAt, timestamp)),
      ),
    );
  }

  /// Promotes [fromArtistId] to [toArtistId] via `ON UPDATE CASCADE`, or
  /// merges [fromArtistId] into [toArtistId] when the destination row already
  /// exists (deduplicating and renumbering bridge tables via delete+reinsert).
  Future<void> mergeOrPromoteArtistId({
    required String fromArtistId,
    required String toArtistId,
  }) async {
    if (fromArtistId == toArtistId) return;
    await _db.transaction(() async {
      final source = await artistById(fromArtistId);
      if (source == null) return;
      final target = await artistById(toArtistId);
      if (target == null) {
        await _db.customStatement(
          'UPDATE artists SET artist_id = ? WHERE artist_id = ?',
          [toArtistId, fromArtistId],
        );

        return;
      }

      await upsertArtist(
        artistId: toArtistId,
        name: source.name,
        description: source.description,
        about: source.about,
        aboutSource: source.aboutSource,
        aboutUpdatedAt: source.aboutUpdatedAt,
        avatarCoverArtId: source.avatarCoverArtId,
        bannerCoverArtId: source.bannerCoverArtId,
        updatedAt: source.updatedAt,
        onlyFillMissing: true,
      );

      final songLinks = await (_db.select(
        _db.songArtists,
      )..where((sa) => sa.artistId.equals(fromArtistId))).get();
      final affectedVideos = {for (final link in songLinks) link.videoId};
      for (final videoId in affectedVideos) {
        final current = await songArtistIds(videoId);
        final rewritten = _dedupeIds([
          for (final id in current)
            if (id == fromArtistId) toArtistId else id,
        ]);
        await replaceSongArtists(videoId, rewritten);
      }

      final albumLinks = await (_db.select(
        _db.albumArtists,
      )..where((aa) => aa.artistId.equals(fromArtistId))).get();
      final affectedAlbums = {for (final link in albumLinks) link.albumId};
      for (final albumId in affectedAlbums) {
        final current = await albumArtistIds(albumId);
        final rewritten = _dedupeIds([
          for (final id in current)
            if (id == fromArtistId) toArtistId else id,
        ]);
        await replaceAlbumArtists(albumId, rewritten);
      }

      await (_db.delete(
        _db.artists,
      )..where((a) => a.artistId.equals(fromArtistId))).go();
      await deleteOrphanCovers();
    });
  }

  /// Reads one album by primary key, or null when absent.
  Future<Album?> albumById(String albumId) {
    return (_db.select(
      _db.albums,
    )..where((a) => a.albumId.equals(albumId))).getSingleOrNull();
  }

  /// Finds an album whose normalized title matches [title]. When [artistId] is
  /// supplied, prefers an album already linked to that artist (directly or via
  /// one of its songs), and always prefers real browse ids over synthetic ones.
  Future<Album?> findAlbumByTitle(String title, {String? artistId}) async {
    final target = normalizeEntityKey(title);
    if (target.isEmpty) return null;
    final rows = await _db.select(_db.albums).get();
    final matches = [
      for (final row in rows)
        if (normalizeEntityKey(row.title) == target) row,
    ];
    if (matches.isEmpty) return null;

    if (artistId != null && artistId.isNotEmpty) {
      final linkedAlbums = await _albumIdsForArtist(artistId);
      Album? linkedSynthetic;
      for (final row in matches) {
        if (!linkedAlbums.contains(row.albumId)) continue;
        if (!isSyntheticId(row.albumId)) return row;
        linkedSynthetic ??= row;
      }
      if (linkedSynthetic != null) return linkedSynthetic;
    }

    // Without an artist link match, only fall back when unambiguous or real.
    if (matches.length == 1) return matches.first;
    for (final row in matches) {
      if (!isSyntheticId(row.albumId)) return row;
    }

    return matches.first;
  }

  /// Inserts or updates an album without using `INSERT OR REPLACE`.
  Future<void> upsertAlbum({
    required String albumId,
    String? title,
    int? releaseYear,
    String? releaseDate,
    String? country,
    String? kind,
    String? label,
    String? about,
    String? aboutSource,
    int? aboutUpdatedAt,
    String? releaseSource,
    int? factsUpdatedAt,
    int? coverArtId,
    int? updatedAt,
    bool onlyFillMissing = false,
  }) async {
    final timestamp = updatedAt ?? _now;
    final cleanTitle = title?.trim();
    final cleanReleaseDate = _nonEmptyOrNull(releaseDate);
    final cleanCountry = _nonEmptyOrNull(country);
    final cleanKind = _nonEmptyOrNull(kind);
    final cleanLabel = _nonEmptyOrNull(label);
    final cleanAbout = _nonEmptyOrNull(about);
    final cleanAboutSource = cleanAbout == null
        ? null
        : _nonEmptyOrNull(aboutSource);
    final cleanReleaseSource = _nonEmptyOrNull(releaseSource);

    final existing = await albumById(albumId);
    if (existing == null) {
      await _db
          .into(_db.albums)
          .insert(
            AlbumsCompanion.insert(
              albumId: albumId,
              title: cleanTitle ?? '',
              releaseYear: Value(releaseYear),
              releaseDate: Value(cleanReleaseDate),
              country: Value(cleanCountry),
              kind: Value(cleanKind),
              label: Value(cleanLabel),
              about: Value(cleanAbout),
              aboutSource: Value(cleanAboutSource),
              aboutUpdatedAt: Value(cleanAbout == null ? null : aboutUpdatedAt),
              releaseSource: Value(cleanReleaseSource),
              factsUpdatedAt: Value(factsUpdatedAt),
              coverArtId: Value(coverArtId),
              updatedAt: timestamp,
            ),
          );

      return;
    }

    final nextTitle = _pickText(
      existing.title,
      cleanTitle,
      onlyFillMissing: onlyFillMissing,
    );
    final nextYear = _pickNullableInt(
      existing.releaseYear,
      releaseYear,
      onlyFillMissing: onlyFillMissing,
    );
    final nextReleaseDate = _pickNullableText(
      existing.releaseDate,
      cleanReleaseDate,
      onlyFillMissing: onlyFillMissing,
    );
    final nextCountry = _pickNullableText(
      existing.country,
      cleanCountry,
      onlyFillMissing: onlyFillMissing,
    );
    final nextKind = _pickNullableText(
      existing.kind,
      cleanKind,
      onlyFillMissing: onlyFillMissing,
    );
    final nextLabel = _pickNullableText(
      existing.label,
      cleanLabel,
      onlyFillMissing: onlyFillMissing,
    );
    final takeAbout = _shouldTakeAbout(
      existingAbout: existing.about,
      existingUpdatedAt: existing.aboutUpdatedAt,
      incomingAbout: cleanAbout,
      incomingUpdatedAt: aboutUpdatedAt,
      onlyFillMissing: onlyFillMissing,
    );
    final nextReleaseSource = _pickNullableText(
      existing.releaseSource,
      cleanReleaseSource,
      onlyFillMissing: onlyFillMissing,
    );
    final nextFactsUpdatedAt = _pickMaxNullableInt(
      existing.factsUpdatedAt,
      factsUpdatedAt,
    );
    final nextCover = _pickNullableInt(
      existing.coverArtId,
      coverArtId,
      onlyFillMissing: onlyFillMissing,
    );

    final update = _db.update(_db.albums)
      ..where((a) => a.albumId.equals(albumId));
    await update.write(
      AlbumsCompanion(
        title: Value(nextTitle),
        releaseYear: Value(nextYear),
        releaseDate: Value(nextReleaseDate),
        country: Value(nextCountry),
        kind: Value(nextKind),
        label: Value(nextLabel),
        about: takeAbout ? Value(cleanAbout) : const Value.absent(),
        aboutSource: takeAbout ? Value(cleanAboutSource) : const Value.absent(),
        aboutUpdatedAt: takeAbout
            ? Value(aboutUpdatedAt)
            : const Value.absent(),
        releaseSource: Value(nextReleaseSource),
        factsUpdatedAt: Value(nextFactsUpdatedAt),
        coverArtId: Value(nextCover),
        updatedAt: Value(math.max(existing.updatedAt, timestamp)),
      ),
    );
  }

  /// Promotes [fromAlbumId] to [toAlbumId] via `ON UPDATE CASCADE`, or merges
  /// [fromAlbumId] into [toAlbumId] when the destination row already exists.
  ///
  /// Resolves `(album_id, disc_number, track_number)` collisions on `songs`
  /// before repointing rows, and renumbers bridge tables by delete+reinsert.
  Future<void> mergeOrPromoteAlbumId({
    required String fromAlbumId,
    required String toAlbumId,
  }) async {
    if (fromAlbumId == toAlbumId) return;
    await _db.transaction(() async {
      final source = await albumById(fromAlbumId);
      if (source == null) return;
      final target = await albumById(toAlbumId);
      if (target == null) {
        await _db.customStatement(
          'UPDATE albums SET album_id = ? WHERE album_id = ?',
          [toAlbumId, fromAlbumId],
        );

        return;
      }

      await upsertAlbum(
        albumId: toAlbumId,
        title: source.title,
        releaseYear: source.releaseYear,
        releaseDate: source.releaseDate,
        country: source.country,
        kind: source.kind,
        label: source.label,
        about: source.about,
        aboutSource: source.aboutSource,
        aboutUpdatedAt: source.aboutUpdatedAt,
        releaseSource: source.releaseSource,
        factsUpdatedAt: source.factsUpdatedAt,
        coverArtId: source.coverArtId,
        updatedAt: source.updatedAt,
        onlyFillMissing: true,
      );

      final targetSongs = await (_db.select(
        _db.songs,
      )..where((s) => s.albumId.equals(toAlbumId))).get();
      final occupiedSlots = <(int, int)>{
        for (final song in targetSongs)
          if (song.trackNumber case final trackNumber?)
            (song.discNumber, trackNumber),
      };

      final sourceSongs = await (_db.select(
        _db.songs,
      )..where((s) => s.albumId.equals(fromAlbumId))).get();
      for (final song in sourceSongs) {
        final trackNumber = song.trackNumber;
        final collides =
            trackNumber != null &&
            occupiedSlots.contains((song.discNumber, trackNumber));
        if (trackNumber != null && !collides) {
          occupiedSlots.add((song.discNumber, trackNumber));
        }
        final songUpdate = _db.update(_db.songs)
          ..where((s) => s.videoId.equals(song.videoId));
        await songUpdate.write(
          SongsCompanion(
            albumId: Value(toAlbumId),
            trackNumber: collides ? const Value(null) : const Value.absent(),
          ),
        );
      }

      final mergedArtists = _dedupeIds([
        ...await albumArtistIds(toAlbumId),
        ...await albumArtistIds(fromAlbumId),
      ]);
      if (mergedArtists.isNotEmpty) {
        await replaceAlbumArtists(toAlbumId, mergedArtists);
      }

      final mergedGenres = _dedupeIds([
        ...await _albumGenreIds(toAlbumId),
        ...await _albumGenreIds(fromAlbumId),
      ]);
      if (mergedGenres.isNotEmpty) {
        await _replaceAlbumGenreIds(toAlbumId, mergedGenres);
      }

      await (_db.delete(
        _db.albums,
      )..where((a) => a.albumId.equals(fromAlbumId))).go();
      await deleteOrphanCovers();
    });
  }

  /// Reads one song by video id, or null when absent.
  Future<Song?> songById(String videoId) {
    return (_db.select(
      _db.songs,
    )..where((s) => s.videoId.equals(videoId))).getSingleOrNull();
  }

  /// Inserts or updates a song without using `INSERT OR REPLACE`.
  ///
  /// When [preserveHigherPlayCount] is true, an existing local `play_count` is
  /// never lowered by a smaller incoming count. When [onlyFillMissing] is true,
  /// richer existing metadata is kept and `explicit` is OR-ed in.
  Future<void> upsertSong({
    required String videoId,
    String? title,
    int? durationMs,
    int? releaseYear,
    String? releaseDate,
    int? playCount,
    int? remotePlayCount,
    int? remotePlayCountAt,
    int? remoteLikeCount,
    int? remoteLikeCountAt,
    String? rating,
    bool? explicit,
    int? coverArtId,
    int? squareCoverArtId,
    String? albumId,
    int? enrichedAt,
    String? about,
    String? aboutSource,
    int? aboutUpdatedAt,
    String? releaseSource,
    int? factsUpdatedAt,
    int? discNumber,
    int? trackNumber,
    int? updatedAt,
    bool onlyFillMissing = false,
    bool preserveHigherPlayCount = true,
  }) async {
    final timestamp = updatedAt ?? _now;
    final cleanTitle = title?.trim();
    final cleanReleaseDate = _nonEmptyOrNull(releaseDate);
    final validDuration = durationMs != null && durationMs >= 0
        ? durationMs
        : null;
    final validPlayCount = playCount != null && playCount >= 0
        ? playCount
        : null;
    final validRemotePlay = remotePlayCount != null && remotePlayCount >= 0
        ? remotePlayCount
        : null;
    final validRemoteLike = remoteLikeCount != null && remoteLikeCount >= 0
        ? remoteLikeCount
        : null;
    final validRating = _validRatingOrNull(rating);
    final cleanAbout = _nonEmptyOrNull(about);
    final cleanAboutSource = cleanAbout == null
        ? null
        : _nonEmptyOrNull(aboutSource);
    final cleanReleaseSource = _nonEmptyOrNull(releaseSource);
    final validDisc = discNumber != null && discNumber > 0 ? discNumber : null;
    final validTrack = trackNumber != null && trackNumber > 0
        ? trackNumber
        : null;

    final existing = await songById(videoId);
    if (existing == null) {
      await _db
          .into(_db.songs)
          .insert(
            SongsCompanion.insert(
              videoId: videoId,
              title: cleanTitle ?? '',
              durationMs: Value(validDuration),
              releaseYear: Value(releaseYear),
              releaseDate: Value(cleanReleaseDate),
              playCount: Value(validPlayCount ?? 0),
              remotePlayCount: Value(validRemotePlay),
              remotePlayCountAt: Value(
                validRemotePlay == null ? null : remotePlayCountAt,
              ),
              remoteLikeCount: Value(validRemoteLike),
              remoteLikeCountAt: Value(
                validRemoteLike == null ? null : remoteLikeCountAt,
              ),
              rating: Value(validRating ?? 'unknown'),
              explicit: Value(explicit == true ? 1 : 0),
              coverArtId: Value(coverArtId),
              squareCoverArtId: Value(squareCoverArtId),
              albumId: Value(albumId),
              enrichedAt: Value(enrichedAt),
              about: Value(cleanAbout),
              aboutSource: Value(cleanAboutSource),
              aboutUpdatedAt: Value(cleanAbout == null ? null : aboutUpdatedAt),
              releaseSource: Value(cleanReleaseSource),
              factsUpdatedAt: Value(factsUpdatedAt),
              discNumber: Value(validDisc ?? 1),
              trackNumber: Value(validTrack),
              updatedAt: timestamp,
            ),
          );

      return;
    }

    final nextTitle = _pickText(
      existing.title,
      cleanTitle,
      onlyFillMissing: onlyFillMissing,
    );
    final nextDuration = _pickNullableInt(
      existing.durationMs,
      validDuration,
      onlyFillMissing: onlyFillMissing,
    );
    final nextYear = _pickNullableInt(
      existing.releaseYear,
      releaseYear,
      onlyFillMissing: onlyFillMissing,
    );
    final nextReleaseDate = _pickNullableText(
      existing.releaseDate,
      cleanReleaseDate,
      onlyFillMissing: onlyFillMissing,
    );
    final nextPlayCount = validPlayCount == null
        ? existing.playCount
        : preserveHigherPlayCount
        ? math.max(existing.playCount, validPlayCount)
        : validPlayCount;
    final nextRemotePlay = _pickNullableInt(
      existing.remotePlayCount,
      validRemotePlay,
      onlyFillMissing: onlyFillMissing,
    );
    final nextRemotePlayAt = _pickNullableInt(
      existing.remotePlayCountAt,
      validRemotePlay == null ? null : remotePlayCountAt,
      onlyFillMissing: onlyFillMissing,
    );
    final nextRemoteLike = _pickNullableInt(
      existing.remoteLikeCount,
      validRemoteLike,
      onlyFillMissing: onlyFillMissing,
    );
    final nextRemoteLikeAt = _pickNullableInt(
      existing.remoteLikeCountAt,
      validRemoteLike == null ? null : remoteLikeCountAt,
      onlyFillMissing: onlyFillMissing,
    );
    final nextRating = _pickRating(
      existing.rating,
      validRating,
      onlyFillMissing: onlyFillMissing,
    );
    final nextExplicit = explicit == null
        ? existing.explicit
        : onlyFillMissing
        ? (existing.explicit == 1 || explicit ? 1 : 0)
        : (explicit ? 1 : 0);
    final nextCover = _pickNullableInt(
      existing.coverArtId,
      coverArtId,
      onlyFillMissing: onlyFillMissing,
    );
    final nextSquareCover = _pickNullableInt(
      existing.squareCoverArtId,
      squareCoverArtId,
      onlyFillMissing: onlyFillMissing,
    );
    final nextAlbumId = _pickAlbumId(
      existing.albumId,
      albumId,
      onlyFillMissing: onlyFillMissing,
    );
    final nextEnrichedAt = _pickMaxNullableInt(existing.enrichedAt, enrichedAt);
    final takeAbout = _shouldTakeAbout(
      existingAbout: existing.about,
      existingUpdatedAt: existing.aboutUpdatedAt,
      incomingAbout: cleanAbout,
      incomingUpdatedAt: aboutUpdatedAt,
      onlyFillMissing: onlyFillMissing,
    );
    final nextReleaseSource = _pickNullableText(
      existing.releaseSource,
      cleanReleaseSource,
      onlyFillMissing: onlyFillMissing,
    );
    final nextFactsUpdatedAt = _pickMaxNullableInt(
      existing.factsUpdatedAt,
      factsUpdatedAt,
    );

    final update = _db.update(_db.songs)
      ..where((s) => s.videoId.equals(videoId));
    await update.write(
      SongsCompanion(
        title: Value(nextTitle),
        durationMs: Value(nextDuration),
        releaseYear: Value(nextYear),
        releaseDate: Value(nextReleaseDate),
        playCount: Value(nextPlayCount),
        remotePlayCount: Value(nextRemotePlay),
        remotePlayCountAt: Value(nextRemotePlayAt),
        remoteLikeCount: Value(nextRemoteLike),
        remoteLikeCountAt: Value(nextRemoteLikeAt),
        rating: Value(nextRating),
        explicit: Value(nextExplicit),
        coverArtId: Value(nextCover),
        squareCoverArtId: Value(nextSquareCover),
        albumId: Value(nextAlbumId),
        enrichedAt: Value(nextEnrichedAt),
        about: takeAbout ? Value(cleanAbout) : const Value.absent(),
        aboutSource: takeAbout ? Value(cleanAboutSource) : const Value.absent(),
        aboutUpdatedAt: takeAbout
            ? Value(aboutUpdatedAt)
            : const Value.absent(),
        releaseSource: Value(nextReleaseSource),
        factsUpdatedAt: Value(nextFactsUpdatedAt),
        discNumber: validDisc == null || onlyFillMissing
            ? const Value.absent()
            : Value(validDisc),
        trackNumber:
            validTrack == null ||
                (onlyFillMissing && existing.trackNumber != null)
            ? const Value.absent()
            : Value(validTrack),
        updatedAt: Value(math.max(existing.updatedAt, timestamp)),
      ),
    );
  }

  /// Replaces a song's ordered artist links by delete+reinsert, deduplicating
  /// [artistIds] while preserving their first-seen order.
  Future<void> replaceSongArtists(
    String videoId,
    List<String> artistIds,
  ) async {
    final ordered = _dedupeIds(artistIds);
    await (_db.delete(
      _db.songArtists,
    )..where((sa) => sa.videoId.equals(videoId))).go();
    for (var position = 0; position < ordered.length; position++) {
      await _db
          .into(_db.songArtists)
          .insert(
            SongArtistsCompanion.insert(
              videoId: videoId,
              position: position,
              artistId: ordered[position],
            ),
          );
    }
  }

  /// Replaces an album's ordered artist links by delete+reinsert, deduplicating
  /// [artistIds] while preserving their first-seen order.
  Future<void> replaceAlbumArtists(
    String albumId,
    List<String> artistIds,
  ) async {
    final ordered = _dedupeIds(artistIds);
    await (_db.delete(
      _db.albumArtists,
    )..where((aa) => aa.albumId.equals(albumId))).go();
    for (var position = 0; position < ordered.length; position++) {
      await _db
          .into(_db.albumArtists)
          .insert(
            AlbumArtistsCompanion.insert(
              albumId: albumId,
              position: position,
              artistId: ordered[position],
            ),
          );
    }
  }

  /// Upserts [genreNames] and replaces a song's ordered genre links by
  /// delete+reinsert.
  Future<void> replaceSongGenres(
    String videoId,
    List<String> genreNames,
  ) async {
    final genreIds = <String>[];
    for (final name in genreNames) {
      final genreId = await upsertGenre(name);
      if (genreId != null) genreIds.add(genreId);
    }
    final ordered = _dedupeIds(genreIds);
    await (_db.delete(
      _db.songGenres,
    )..where((sg) => sg.videoId.equals(videoId))).go();
    for (var position = 0; position < ordered.length; position++) {
      await _db
          .into(_db.songGenres)
          .insert(
            SongGenresCompanion.insert(
              videoId: videoId,
              genreId: ordered[position],
              position: position,
            ),
          );
    }
  }

  /// Upserts [genreNames] and replaces an album's ordered genre links by
  /// delete+reinsert.
  Future<void> replaceAlbumGenres(
    String albumId,
    List<String> genreNames,
  ) async {
    final genreIds = <String>[];
    for (final name in genreNames) {
      final genreId = await upsertGenre(name);
      if (genreId != null) genreIds.add(genreId);
    }
    await _replaceAlbumGenreIds(albumId, _dedupeIds(genreIds));
  }

  /// Returns the ordered artist ids credited on [videoId].
  Future<List<String>> songArtistIds(String videoId) async {
    final rows =
        await (_db.select(_db.songArtists)
              ..where((sa) => sa.videoId.equals(videoId))
              ..orderBy([(sa) => OrderingTerm.asc(sa.position)]))
            .get();

    return [for (final row in rows) row.artistId];
  }

  /// Returns the ordered artist ids credited on [albumId].
  Future<List<String>> albumArtistIds(String albumId) async {
    final rows =
        await (_db.select(_db.albumArtists)
              ..where((aa) => aa.albumId.equals(albumId))
              ..orderBy([(aa) => OrderingTerm.asc(aa.position)]))
            .get();

    return [for (final row in rows) row.artistId];
  }

  /// Returns the ordered genre display names attached to [videoId].
  Future<List<String>> songGenreNames(String videoId) async {
    final links =
        await (_db.select(_db.songGenres)
              ..where((sg) => sg.videoId.equals(videoId))
              ..orderBy([(sg) => OrderingTerm.asc(sg.position)]))
            .get();
    final names = <String>[];
    for (final link in links) {
      final genre = await (_db.select(
        _db.genres,
      )..where((g) => g.genreId.equals(link.genreId))).getSingleOrNull();
      if (genre != null) names.add(genre.name);
    }

    return names;
  }

  /// Returns the ordered genre display names attached to [albumId].
  Future<List<String>> albumGenreNames(String albumId) async {
    final links =
        await (_db.select(_db.albumGenres)
              ..where((ag) => ag.albumId.equals(albumId))
              ..orderBy([(ag) => OrderingTerm.asc(ag.position)]))
            .get();
    final names = <String>[];
    for (final link in links) {
      final genre = await (_db.select(
        _db.genres,
      )..where((g) => g.genreId.equals(link.genreId))).getSingleOrNull();
      if (genre != null) names.add(genre.name);
    }

    return names;
  }

  /// Replaces the whole recent-list cache. [entries] must already be ordered
  /// most-recent-first and deduplicated by video id by the caller.
  Future<void> replaceRecents(List<Recent> entries) async {
    await _db.transaction(() async {
      await _db.delete(_db.recents).go();
      for (final entry in entries) {
        await _db
            .into(_db.recents)
            .insert(
              RecentsCompanion.insert(
                videoId: entry.videoId,
                playedAt: entry.playedAt,
                seq: entry.seq,
              ),
            );
      }
    });
  }

  /// Inserts missing [entries] into `recents` without overwriting newer
  /// recents that already exist in SQLite.
  Future<void> mergeRecents(List<Recent> entries) async {
    if (entries.isEmpty) return;
    final existing = await _db.select(_db.recents).get();
    if (existing.isEmpty) {
      final seen = <String>{};
      for (final entry in entries) {
        if (!seen.add(entry.videoId)) continue;
        await _db
            .into(_db.recents)
            .insert(
              RecentsCompanion.insert(
                videoId: entry.videoId,
                playedAt: entry.playedAt,
                seq: entry.seq,
              ),
            );
      }

      return;
    }

    final known = {for (final row in existing) row.videoId};
    for (final entry in entries) {
      if (!known.add(entry.videoId)) continue;
      await _db
          .into(_db.recents)
          .insert(
            RecentsCompanion.insert(
              videoId: entry.videoId,
              // Place migrated entries behind already-recorded live recents.
              playedAt: 0,
              seq: entry.seq,
            ),
          );
    }
  }

  /// Loads the recent list, most recent first.
  Future<List<Recent>> loadRecents() async {
    return (_db.select(_db.recents)..orderBy([
          (t) => OrderingTerm.asc(t.playedAt),
          (t) => OrderingTerm.asc(t.seq),
        ]))
        .get()
        .then((rows) => rows.reversed.toList());
  }

  /// Stores an artist-logo answer. A completed lookup always replaces the old
  /// candidates, including a miss, so a stale hit cannot survive a new one.
  Future<void> saveArtistLogo(
    String artistKey, {
    required int fetchedAt,
    required List<ArtistLogoUrl> urls,
  }) async {
    await _db.transaction(() async {
      await _db
          .into(_db.artistLogos)
          .insertOnConflictUpdate(
            ArtistLogosCompanion.insert(
              artistKey: artistKey,
              fetchedAt: fetchedAt,
            ),
          );
      await (_db.delete(
        _db.artistLogoUrls,
      )..where((url) => url.artistKey.equals(artistKey))).go();
      for (var index = 0; index < urls.length; index++) {
        final url = urls[index];
        await _db
            .into(_db.artistLogoUrls)
            .insert(
              ArtistLogoUrlsCompanion.insert(
                artistKey: artistKey,
                position: index,
                url: url.url,
                source: url.source,
              ),
            );
      }
    });
  }

  /// Loads an artist logo entry, or null when the key was never resolved. An
  /// entry with zero URLs is a cached miss.
  Future<ArtistLogoEntry?> loadArtistLogo(String artistKey) async {
    final logo = await (_db.select(
      _db.artistLogos,
    )..where((entry) => entry.artistKey.equals(artistKey))).getSingleOrNull();
    if (logo == null) return null;

    final urls =
        await (_db.select(_db.artistLogoUrls)
              ..where((url) => url.artistKey.equals(artistKey))
              ..orderBy([(t) => OrderingTerm.asc(t.position)]))
            .get()
            .then(
              (rows) => [
                for (final row in rows) (url: row.url, source: row.source),
              ],
            );

    return (fetchedAt: logo.fetchedAt, urls: urls);
  }

  /// Removes every cached logo candidate and metadata row for [artistKey].
  Future<void> clearArtistLogo(String artistKey) async {
    await _db.transaction(() async {
      await (_db.delete(
        _db.artistLogoUrls,
      )..where((url) => url.artistKey.equals(artistKey))).go();
      await (_db.delete(
        _db.artistLogos,
      )..where((entry) => entry.artistKey.equals(artistKey))).go();
    });
  }

  // ---------------------------------------------------------------------------
  // Square covers (InnerTube)
  // ---------------------------------------------------------------------------

  /// Loads persisted square cover URLs keyed by video id, newest first.
  Future<Map<String, String>> loadAllSquareCovers({
    int limit = _defaultSquareCoverLimit,
  }) async {
    final rows = await _db
        .customSelect(
          '''
          SELECT s.video_id, c.url
          FROM songs s
          JOIN cover_art c ON c.cover_id = s.square_cover_art_id
          ORDER BY s.updated_at DESC
          LIMIT ?
          ''',
          variables: [Variable<int>(limit)],
          readsFrom: {_db.songs, _db.coverArt},
        )
        .get();

    return {
      for (final row in rows)
        row.read<String>('video_id'): row.read<String>('url'),
    };
  }

  /// Stores one resolved square cover for [videoId].
  Future<void> saveSquareCover(String videoId, String url) async {
    final cleanVideoId = videoId.trim();
    final cleanUrl = url.trim();
    if (cleanVideoId.isEmpty || cleanUrl.isEmpty) return;
    await _db.transaction(() async {
      final coverId = await upsertCoverUrl(cleanUrl, isSquare: true);
      if (coverId == null) return;
      await upsertSong(
        videoId: cleanVideoId,
        squareCoverArtId: coverId,
      );
    });
  }

  /// Clears every square-cover link on `songs` and removes orphaned covers.
  Future<void> clearSquareCovers() async {
    await _db.transaction(() async {
      await _db.customStatement(
        'UPDATE songs SET square_cover_art_id = NULL '
        'WHERE square_cover_art_id IS NOT NULL',
      );
      await deleteOrphanCovers();
    });
  }

  // ---------------------------------------------------------------------------
  // AppState caches (recents, play counts, track enrichment, artist avatars)
  // ---------------------------------------------------------------------------

  /// Loads the locally played recent tracks hydrated as [Track]s, newest first.
  Future<List<Track>> loadLocalRecents({
    int limit = _defaultLocalRecentsLimit,
  }) async {
    final recentRows = (await loadRecents()).take(limit).toList();
    final tracks = <Track>[];
    for (final recent in recentRows) {
      final song = await songById(recent.videoId);
      if (song == null) continue;
      tracks.add(await _hydrateTrack(song));
    }

    return tracks;
  }

  /// Persists the ordered [tracks] (most recent first) and replaces `recents`.
  Future<void> saveLocalRecents(List<Track> tracks) async {
    final now = _now;
    final seen = <String>{};
    final ordered = <Track>[
      for (final track in tracks)
        if (track.videoId.isNotEmpty && seen.add(track.videoId)) track,
    ];
    await _db.transaction(() async {
      for (final track in ordered) {
        await _persistTrackEntity(track, timestamp: now);
      }
      await _db.delete(_db.recents).go();
      for (var index = 0; index < ordered.length; index++) {
        await _db
            .into(_db.recents)
            .insert(
              RecentsCompanion.insert(
                videoId: ordered[index].videoId,
                playedAt: now,
                seq: ordered.length - index,
              ),
            );
      }
    });
  }

  /// Loads local play counts (`play_count > 0`), highest first.
  Future<Map<String, int>> loadPlayCounts({
    int limit = _defaultPlayCountsLimit,
  }) async {
    final rows =
        await (_db.select(_db.songs)
              ..where((s) => s.playCount.isBiggerThanValue(0))
              ..orderBy([
                (s) => OrderingTerm.desc(s.playCount),
                (s) => OrderingTerm.desc(s.updatedAt),
              ])
              ..limit(limit))
            .get();

    return {for (final row in rows) row.videoId: row.playCount};
  }

  /// Persists local [counts] in one transaction, keeping the maximum count per
  /// video id so concurrent updates never lose a local play.
  Future<void> savePlayCounts(Map<String, int> counts) async {
    if (counts.isEmpty) return;
    final now = _now;
    await _db.transaction(() async {
      for (final entry in counts.entries) {
        final videoId = entry.key.trim();
        if (videoId.isEmpty || entry.value <= 0) continue;
        await upsertSong(
          videoId: videoId,
          playCount: entry.value,
          updatedAt: now,
          onlyFillMissing: true,
        );
      }
    });
  }

  /// Loads enriched track credits/albums (`enriched_at IS NOT NULL`).
  Future<Map<String, TrackMetaEntry>> loadTrackMeta({
    int limit = _defaultTrackMetaLimit,
  }) async {
    final rows =
        await (_db.select(_db.songs)
              ..where((s) => s.enrichedAt.isNotNull())
              ..orderBy([(s) => OrderingTerm.desc(s.enrichedAt)])
              ..limit(limit))
            .get();
    final out = <String, TrackMetaEntry>{};
    // Preserve oldest-to-newest insertion order so in-memory trimming matches.
    for (final song in rows.reversed) {
      final artists = await _hydrateSongArtists(song.videoId);
      final album = await _hydrateAlbumRef(song.albumId);
      if (artists.isEmpty && album == null && song.explicit == 0) continue;
      out[song.videoId] = (
        artists: artists,
        album: album,
        explicit: song.explicit == 1,
      );
    }

    return out;
  }

  /// Persists a batch of enriched [entries] (`artists`, `album`, `explicit`)
  /// and marks each song's `enriched_at`.
  Future<void> saveTrackMeta(Map<String, TrackMetaEntry> entries) async {
    if (entries.isEmpty) return;
    final now = _now;
    await _db.transaction(() async {
      for (final entry in entries.entries) {
        final videoId = entry.key.trim();
        if (videoId.isEmpty) continue;
        final meta = entry.value;
        final artistIds = await _resolveArtistRefs(meta.artists, now);
        final primaryArtistName = meta.artists.isNotEmpty
            ? meta.artists.first.name
            : '';
        final albumId = await _resolveAlbumRef(
          meta.album,
          primaryArtistName: primaryArtistName,
          primaryArtistIds: artistIds.isEmpty ? const [] : [artistIds.first],
          timestamp: now,
        );
        await upsertSong(
          videoId: videoId,
          releaseYear: _parseFourDigitYear(meta.album?.year),
          explicit: meta.explicit,
          albumId: albumId,
          enrichedAt: now,
          updatedAt: now,
          onlyFillMissing: true,
        );
        if (artistIds.isNotEmpty) {
          await replaceSongArtists(videoId, artistIds);
        }
      }
    });
  }

  /// Loads cached artist avatar URLs keyed by channel id.
  Future<Map<String, String>> loadArtistAvatars({
    int limit = _defaultArtistAvatarsLimit,
  }) async {
    final rows = await _db
        .customSelect(
          '''
          SELECT a.artist_id, c.url
          FROM artists a
          JOIN cover_art c ON c.cover_id = a.avatar_cover_art_id
          ORDER BY a.updated_at DESC
          LIMIT ?
          ''',
          variables: [Variable<int>(limit)],
          readsFrom: {_db.artists, _db.coverArt},
        )
        .get();

    return {
      for (final row in rows)
        row.read<String>('artist_id'): row.read<String>('url'),
    };
  }

  /// Persists non-empty artist avatar URLs in one transaction.
  Future<void> saveArtistAvatars(Map<String, String> avatars) async {
    if (avatars.isEmpty) return;
    final now = _now;
    await _db.transaction(() async {
      for (final entry in avatars.entries) {
        final channelId = entry.key.trim();
        final url = entry.value.trim();
        if (channelId.isEmpty || url.isEmpty) continue;
        final coverId = await upsertCoverUrl(url, updatedAt: now);
        if (coverId == null) continue;
        await upsertArtist(
          artistId: channelId,
          avatarCoverArtId: coverId,
          updatedAt: now,
        );
      }
    });
  }

  /// Loads persisted remote YouTube play/like counts, most recently updated
  /// first, so info panels reuse them across sessions without re-fetching.
  Future<({Map<String, int> plays, Map<String, int> likes})> loadRemoteCounts({
    int limit = _defaultRemoteCountsLimit,
  }) async {
    final rows =
        await (_db.select(_db.songs)
              ..where(
                (s) =>
                    s.remotePlayCount.isNotNull() |
                    s.remoteLikeCount.isNotNull(),
              )
              ..orderBy([(s) => OrderingTerm.desc(s.updatedAt)])
              ..limit(limit))
            .get();
    final plays = <String, int>{};
    final likes = <String, int>{};
    for (final row in rows) {
      final play = row.remotePlayCount;
      if (play != null && play > 0) plays[row.videoId] = play;
      final like = row.remoteLikeCount;
      if (like != null && like >= 0) likes[row.videoId] = like;
    }

    return (plays: plays, likes: likes);
  }

  /// Loads persisted remote YouTube play/like counts for one song, or null
  /// when none have been recorded.
  Future<({int? plays, int? likes})?> loadSongRemoteCounts(
    String videoId,
  ) async {
    final clean = videoId.trim();
    if (clean.isEmpty) return null;
    final song = await songById(clean);
    if (song == null) return null;
    if (song.remotePlayCount == null && song.remoteLikeCount == null) {
      return null;
    }

    return (plays: song.remotePlayCount, likes: song.remoteLikeCount);
  }

  /// Persists remote YouTube play/like counts separately from local plays and
  /// user ratings.
  Future<void> saveRemoteCounts(
    String videoId, {
    int? remotePlayCount,
    int? remoteLikeCount,
    int? at,
  }) async {
    final cleanVideoId = videoId.trim();
    if (cleanVideoId.isEmpty) return;
    if (remotePlayCount == null && remoteLikeCount == null) return;
    final timestamp = at ?? _now;
    await _db.transaction(() async {
      await upsertSong(
        videoId: cleanVideoId,
        remotePlayCount: remotePlayCount,
        remotePlayCountAt: remotePlayCount == null ? null : timestamp,
        remoteLikeCount: remoteLikeCount,
        remoteLikeCountAt: remoteLikeCount == null ? null : timestamp,
        updatedAt: timestamp,
      );
    });
  }

  // ---------------------------------------------------------------------------
  // Keyless info facts (FactsService)
  // ---------------------------------------------------------------------------

  /// Loads cached facts for one track, or null when facts were never stored
  /// for it in SQLite.
  Future<StoredTrackFacts?> loadTrackFacts({
    required String videoId,
    required String artistName,
    required String cleanTitle,
  }) async {
    Song? song;
    if (videoId.trim().isNotEmpty) {
      final candidate = await songById(videoId.trim());
      if (candidate?.factsUpdatedAt != null) song = candidate;
    }
    if (song == null) {
      final artist = await findArtistByName(artistName);
      if (artist != null) {
        song = await _findSongByArtistAndTitle(artist.artistId, cleanTitle);
      }
    }
    final fetchedAt = song?.factsUpdatedAt;
    if (song == null || fetchedAt == null) return null;

    final genres = await songGenreNames(song.videoId);
    final album = song.albumId == null
        ? null
        : await albumById(song.albumId ?? '');
    Artist? artist;
    final artistIds = await songArtistIds(song.videoId);
    if (artistIds.isNotEmpty) {
      artist = await artistById(artistIds.first);
    }
    artist ??= await findArtistByName(artistName);

    final released =
        song.releaseDate ??
        album?.releaseDate ??
        (song.releaseYear ?? album?.releaseYear)?.toString() ??
        '';
    final releaseSource = song.releaseSource ?? album?.releaseSource;

    return (
      genres: genres,
      album: album?.title ?? '',
      label: album?.label ?? '',
      released: released,
      about: artist?.about ?? '',
      aboutSource: artist?.aboutSource,
      releaseSource: releaseSource,
      fetchedAt: fetchedAt,
    );
  }

  /// Stores resolved track facts across `artists`, `albums`, `songs`, and
  /// `song_genres` in one transaction.
  Future<void> saveTrackFacts({
    required Track track,
    required String artistName,
    required List<String> genres,
    required String album,
    required String label,
    required String released,
    required String about,
    required String? aboutSource,
    required String? releaseSource,
    required int fetchedAt,
  }) async {
    final videoId = track.videoId.trim();
    if (videoId.isEmpty) return;
    final releaseYear = _parseFourDigitYear(released);
    await _db.transaction(() async {
      final artistRefs = track.artists.isNotEmpty
          ? track.artists
          : [ArtistRef(artistName)];
      final artistIds = await _resolveArtistRefs(artistRefs, fetchedAt);
      final primaryArtistId = artistIds.isNotEmpty
          ? artistIds.first
          : await _findOrCreateArtistByName(artistName, fetchedAt);

      if (about.trim().isNotEmpty) {
        await upsertArtist(
          artistId: primaryArtistId,
          name: artistName,
          about: about,
          aboutSource: aboutSource,
          aboutUpdatedAt: fetchedAt,
          updatedAt: fetchedAt,
        );
      }

      String? albumId;
      final cleanAlbum = album.trim();
      if (cleanAlbum.isNotEmpty || track.album != null) {
        final effectiveTitle = cleanAlbum.isNotEmpty
            ? cleanAlbum
            : (track.album?.name ?? '');
        final browseId = track.album?.browseId?.trim();
        if (browseId != null && browseId.isNotEmpty) {
          albumId = browseId;
        } else {
          final existingAlbum = await findAlbumByTitle(
            effectiveTitle,
            artistId: primaryArtistId,
          );
          albumId =
              existingAlbum?.albumId ??
              syntheticAlbumId(title: effectiveTitle, artist: artistName);
        }
        await upsertAlbum(
          albumId: albumId,
          title: effectiveTitle,
          releaseYear: releaseYear,
          releaseDate: released,
          label: label,
          releaseSource: releaseSource,
          updatedAt: fetchedAt,
        );
        if ((await albumArtistIds(albumId)).isEmpty) {
          await replaceAlbumArtists(albumId, [primaryArtistId]);
        }
      }

      await upsertSong(
        videoId: videoId,
        title: track.title,
        durationMs: track.durationSec > 0 ? track.durationSec * 1000 : null,
        releaseYear: releaseYear,
        releaseDate: released,
        releaseSource: releaseSource,
        factsUpdatedAt: fetchedAt,
        albumId: albumId,
        updatedAt: fetchedAt,
      );
      if (artistIds.isNotEmpty && (await songArtistIds(videoId)).isEmpty) {
        await replaceSongArtists(videoId, artistIds);
      }
      if (genres.isNotEmpty) {
        await replaceSongGenres(videoId, genres);
      }
    });
  }

  /// Loads cached facts for an album by [artistName] and [albumTitle], or null
  /// when facts were never stored for it in SQLite.
  Future<StoredAlbumFacts?> loadAlbumFacts({
    required String artistName,
    required String albumTitle,
  }) async {
    final artist = await findArtistByName(artistName);
    var album = await findAlbumByTitle(
      albumTitle,
      artistId: artist?.artistId,
    );
    if (album == null) {
      final cleaned = cleanInfoTitle(albumTitle);
      if (cleaned.isNotEmpty &&
          normalizeEntityKey(cleaned) != normalizeEntityKey(albumTitle)) {
        album = await findAlbumByTitle(cleaned, artistId: artist?.artistId);
      }
    }
    final fetchedAt = album?.factsUpdatedAt;
    if (album == null || fetchedAt == null) return null;

    final genres = await albumGenreNames(album.albumId);
    final releaseDate =
        album.releaseDate ?? album.releaseYear?.toString() ?? '';

    return (
      genres: genres,
      about: album.about ?? '',
      aboutSource: album.aboutSource,
      title: album.title,
      releaseDate: releaseDate,
      country: album.country ?? '',
      label: album.label ?? '',
      primaryType: _primaryTypeLabel(album.kind),
      releaseSource: album.releaseSource,
      fetchedAt: fetchedAt,
    );
  }

  /// Stores resolved album facts across `artists`, `albums`, and `album_genres`
  /// in one transaction.
  Future<void> saveAlbumFacts({
    required String artistName,
    required String albumTitle,
    required List<String> genres,
    required String about,
    required String? aboutSource,
    required String? releaseTitle,
    required String? releaseDate,
    required String? country,
    required String? label,
    required String? kind,
    required String? releaseSource,
    required int fetchedAt,
  }) async {
    final cleanTitle = (releaseTitle != null && releaseTitle.trim().isNotEmpty)
        ? releaseTitle.trim()
        : albumTitle.trim();
    if (cleanTitle.isEmpty) return;
    final releaseYear = _parseFourDigitYear(releaseDate);

    await _db.transaction(() async {
      final artistId = await _findOrCreateArtistByName(artistName, fetchedAt);
      final existing =
          await findAlbumByTitle(albumTitle, artistId: artistId) ??
          await findAlbumByTitle(cleanTitle, artistId: artistId);
      final albumId =
          existing?.albumId ??
          syntheticAlbumId(title: cleanTitle, artist: artistName);

      await upsertAlbum(
        albumId: albumId,
        title: cleanTitle,
        releaseYear: releaseYear,
        releaseDate: releaseDate,
        country: country,
        kind: kind,
        label: label,
        about: about,
        aboutSource: aboutSource,
        aboutUpdatedAt: about.trim().isEmpty ? null : fetchedAt,
        releaseSource: releaseSource,
        factsUpdatedAt: fetchedAt,
        updatedAt: fetchedAt,
      );
      if ((await albumArtistIds(albumId)).isEmpty) {
        await replaceAlbumArtists(albumId, [artistId]);
      }
      if (genres.isNotEmpty) {
        await replaceAlbumGenres(albumId, genres);
      }
    });
  }

  Future<Track> _hydrateTrack(Song song) async {
    final artists = await _hydrateSongArtists(song.videoId);
    final album = await _hydrateAlbumRef(song.albumId);
    final thumbnails = await _hydrateSongThumbnails(song);
    final firstBrowseId = artists.isNotEmpty ? artists.first.browseId : null;

    return Track(
      videoId: song.videoId,
      title: song.title,
      artists: artists,
      album: album,
      durationSec: (song.durationMs ?? 0) ~/ 1000,
      thumbnails: thumbnails,
      artistId: firstBrowseId,
      rating: _ratingStatusFromDb(song.rating),
      likeCount: song.remoteLikeCount ?? -1,
      explicit: song.explicit == 1,
    );
  }

  Future<List<ArtistRef>> _hydrateSongArtists(String videoId) async {
    final ids = await songArtistIds(videoId);
    final out = <ArtistRef>[];
    for (final id in ids) {
      final artist = await artistById(id);
      if (artist == null) continue;
      if (artist.name.isEmpty && isSyntheticId(artist.artistId)) continue;
      out.add(
        ArtistRef(
          artist.name,
          browseId: isSyntheticId(artist.artistId) ? null : artist.artistId,
        ),
      );
    }

    return out;
  }

  Future<AlbumRef?> _hydrateAlbumRef(String? albumId) async {
    if (albumId == null || albumId.isEmpty) return null;
    final album = await albumById(albumId);
    if (album == null || album.title.isEmpty) return null;

    return AlbumRef(
      album.title,
      browseId: isSyntheticId(album.albumId) ? null : album.albumId,
      kind: _releaseKindFromDb(album.kind),
      year: album.releaseYear?.toString() ?? '',
    );
  }

  Future<List<Thumbnail>> _hydrateSongThumbnails(Song song) async {
    final ids = <int>[
      ?song.coverArtId,
      if (song.squareCoverArtId case final id?)
        if (id != song.coverArtId) id,
    ];
    final thumbs = <Thumbnail>[];
    for (final id in ids) {
      final cover = await (_db.select(
        _db.coverArt,
      )..where((c) => c.coverId.equals(id))).getSingleOrNull();
      if (cover == null) continue;
      thumbs.add(
        Thumbnail(
          cover.url,
          width: cover.width ?? 0,
          height: cover.height ?? 0,
        ),
      );
    }

    return thumbs;
  }

  Future<void> _persistTrackEntity(
    Track track, {
    required int timestamp,
  }) async {
    Thumbnail? bestSquare;
    Thumbnail? largest;
    for (final thumb in track.thumbnails) {
      if (thumb.url.trim().isEmpty) continue;
      if (largest == null || thumb.width >= largest.width) largest = thumb;
      if (thumb.isSquare &&
          (bestSquare == null || thumb.width >= bestSquare.width)) {
        bestSquare = thumb;
      }
    }
    int? squareCoverId;
    if (bestSquare != null) {
      squareCoverId = await upsertCoverUrl(
        bestSquare.url,
        width: bestSquare.width > 0 ? bestSquare.width : null,
        height: bestSquare.height > 0 ? bestSquare.height : null,
        isSquare: true,
        updatedAt: timestamp,
      );
    }
    final display = bestSquare ?? largest;
    final coverId = display == null
        ? null
        : identical(display, bestSquare)
        ? squareCoverId
        : await upsertCoverUrl(
            display.url,
            width: display.width > 0 ? display.width : null,
            height: display.height > 0 ? display.height : null,
            isSquare: display.isSquare,
            updatedAt: timestamp,
          );

    final artistIds = await _resolveArtistRefs(
      track.artists,
      timestamp,
      fallbackArtistId: track.artistId,
    );
    final primaryArtistName = track.artists.isNotEmpty
        ? track.artists.first.name
        : '';
    final albumId = await _resolveAlbumRef(
      track.album,
      primaryArtistName: primaryArtistName,
      primaryArtistIds: artistIds.isEmpty ? const [] : [artistIds.first],
      timestamp: timestamp,
    );

    await upsertSong(
      videoId: track.videoId,
      title: track.title,
      durationMs: track.durationSec > 0 ? track.durationSec * 1000 : null,
      releaseYear: _parseFourDigitYear(track.album?.year),
      remoteLikeCount: track.likeCount >= 0 ? track.likeCount : null,
      remoteLikeCountAt: track.likeCount >= 0 ? timestamp : null,
      rating: track.rating.name,
      explicit: track.explicit,
      coverArtId: coverId,
      squareCoverArtId: squareCoverId,
      albumId: albumId,
      updatedAt: timestamp,
      onlyFillMissing: true,
    );
    if (artistIds.isNotEmpty && (await songArtistIds(track.videoId)).isEmpty) {
      await replaceSongArtists(track.videoId, artistIds);
    }
  }

  Future<List<String>> _resolveArtistRefs(
    List<ArtistRef> artists,
    int timestamp, {
    String? fallbackArtistId,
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
          if (await artistById(syntheticId) != null) {
            await mergeOrPromoteArtistId(
              fromArtistId: syntheticId,
              toArtistId: resolvedId,
            );
          }
        }
      } else {
        final existing = await findArtistByName(name);
        resolvedId = existing?.artistId ?? syntheticArtistId(name);
      }
      await upsertArtist(
        artistId: resolvedId,
        name: name,
        updatedAt: timestamp,
        onlyFillMissing: true,
      );
      ids.add(resolvedId);
    }

    final fallback = fallbackArtistId?.trim();
    if (ids.isEmpty && fallback != null && fallback.isNotEmpty) {
      await upsertArtist(
        artistId: fallback,
        updatedAt: timestamp,
        onlyFillMissing: true,
      );
      ids.add(fallback);
    }

    return ids;
  }

  Future<String?> _resolveAlbumRef(
    AlbumRef? album, {
    required String primaryArtistName,
    required List<String> primaryArtistIds,
    required int timestamp,
  }) async {
    if (album == null) return null;
    final title = album.name.trim();
    final browseId = album.browseId?.trim();
    if (title.isEmpty && (browseId == null || browseId.isEmpty)) return null;

    final String resolvedId;
    if (browseId != null && browseId.isNotEmpty) {
      resolvedId = browseId;
      if (title.isNotEmpty) {
        for (final syntheticId in {
          syntheticAlbumId(title: title, artist: primaryArtistName),
          syntheticAlbumId(title: title),
        }) {
          if (await albumById(syntheticId) != null) {
            await mergeOrPromoteAlbumId(
              fromAlbumId: syntheticId,
              toAlbumId: resolvedId,
            );
          }
        }
      }
    } else {
      final existing = await findAlbumByTitle(
        title,
        artistId: primaryArtistIds.isEmpty ? null : primaryArtistIds.first,
      );
      resolvedId =
          existing?.albumId ??
          syntheticAlbumId(title: title, artist: primaryArtistName);
    }

    await upsertAlbum(
      albumId: resolvedId,
      title: title,
      releaseYear: _parseFourDigitYear(album.year),
      kind: album.kind?.name,
      updatedAt: timestamp,
      onlyFillMissing: true,
    );
    if (primaryArtistIds.isNotEmpty &&
        (await albumArtistIds(resolvedId)).isEmpty) {
      await replaceAlbumArtists(resolvedId, primaryArtistIds);
    }

    return resolvedId;
  }

  Future<String> _findOrCreateArtistByName(
    String artistName,
    int timestamp,
  ) async {
    final existing = await findArtistByName(artistName);
    if (existing != null) return existing.artistId;
    final id = syntheticArtistId(artistName);
    await upsertArtist(
      artistId: id,
      name: artistName,
      updatedAt: timestamp,
      onlyFillMissing: true,
    );

    return id;
  }

  Future<Song?> _findSongByArtistAndTitle(
    String artistId,
    String cleanTitle,
  ) async {
    final target = normalizeEntityKey(cleanTitle);
    if (target.isEmpty) return null;
    final links = await (_db.select(
      _db.songArtists,
    )..where((sa) => sa.artistId.equals(artistId))).get();
    for (final link in links) {
      final song = await songById(link.videoId);
      if (song == null || song.factsUpdatedAt == null) continue;
      if (normalizeEntityKey(song.title) == target ||
          normalizeEntityKey(cleanInfoTitle(song.title)) == target) {
        return song;
      }
    }

    return null;
  }

  Future<Set<String>> _albumIdsForArtist(String artistId) async {
    final direct = await (_db.select(
      _db.albumArtists,
    )..where((aa) => aa.artistId.equals(artistId))).get();
    final ids = <String>{for (final link in direct) link.albumId};

    final songLinks = await (_db.select(
      _db.songArtists,
    )..where((sa) => sa.artistId.equals(artistId))).get();
    for (final link in songLinks) {
      final song = await songById(link.videoId);
      final albumId = song?.albumId;
      if (albumId != null) ids.add(albumId);
    }

    return ids;
  }

  Future<List<String>> _albumGenreIds(String albumId) async {
    final rows =
        await (_db.select(_db.albumGenres)
              ..where((ag) => ag.albumId.equals(albumId))
              ..orderBy([(ag) => OrderingTerm.asc(ag.position)]))
            .get();

    return [for (final row in rows) row.genreId];
  }

  Future<void> _replaceAlbumGenreIds(
    String albumId,
    List<String> genreIds,
  ) async {
    await (_db.delete(
      _db.albumGenres,
    )..where((ag) => ag.albumId.equals(albumId))).go();
    for (var position = 0; position < genreIds.length; position++) {
      await _db
          .into(_db.albumGenres)
          .insert(
            AlbumGenresCompanion.insert(
              albumId: albumId,
              genreId: genreIds[position],
              position: position,
            ),
          );
    }
  }

  static const int _defaultSquareCoverLimit = 2000;
  static const int _defaultLocalRecentsLimit = 30;
  static const int _defaultPlayCountsLimit = 300;
  static const int _defaultTrackMetaLimit = 500;
  static const int _defaultArtistAvatarsLimit = 300;
  static const int _defaultRemoteCountsLimit = 500;
  static const int _minYear = 1000;
  static const int _maxYear = 2999;

  static final RegExp _yearRe = RegExp(r'(?:^|\D)(\d{4})(?:\D|$)');

  static int get _now => DateTime.now().toUtc().millisecondsSinceEpoch;

  static int? _pickMaxNullableInt(int? existing, int? incoming) {
    if (incoming == null) return existing;
    if (existing == null) return incoming;

    return math.max(existing, incoming);
  }

  static int? _parseFourDigitYear(String? value) {
    if (value == null || value.isEmpty) return null;
    final match = _yearRe.firstMatch(value);
    if (match == null) return null;
    final year = int.tryParse(match.group(1) ?? '');
    if (year == null || year < _minYear || year > _maxYear) return null;

    return year;
  }

  static RatingStatus _ratingStatusFromDb(String value) {
    for (final status in RatingStatus.values) {
      if (status.name == value) return status;
    }

    return RatingStatus.unknown;
  }

  static ReleaseKind? _releaseKindFromDb(String? value) {
    if (value == null || value.isEmpty) return null;
    for (final kind in ReleaseKind.values) {
      if (kind.name == value) return kind;
    }

    return null;
  }

  static String _primaryTypeLabel(String? kind) {
    final parsed = _releaseKindFromDb(kind);

    return parsed?.label ?? '';
  }

  static int _pixelArea(int? width, int? height) {
    if (width == null || height == null || width <= 0 || height <= 0) return 0;

    return width * height;
  }

  static String? _nonEmptyOrNull(String? value) {
    final trimmed = value?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;

    return trimmed;
  }

  static String _pickText(
    String existing,
    String? incoming, {
    required bool onlyFillMissing,
  }) {
    if (incoming == null || incoming.isEmpty) return existing;
    if (onlyFillMissing && existing.isNotEmpty) return existing;

    return incoming;
  }

  static String? _pickNullableText(
    String? existing,
    String? incoming, {
    required bool onlyFillMissing,
  }) {
    if (incoming == null || incoming.isEmpty) return existing;
    if (onlyFillMissing && existing != null && existing.isNotEmpty) {
      return existing;
    }

    return incoming;
  }

  static int? _pickNullableInt(
    int? existing,
    int? incoming, {
    required bool onlyFillMissing,
  }) {
    if (incoming == null) return existing;
    if (onlyFillMissing && existing != null) return existing;

    return incoming;
  }

  static String _pickRating(
    String existing,
    String? incoming, {
    required bool onlyFillMissing,
  }) {
    if (incoming == null) return existing;
    if (onlyFillMissing && existing != 'unknown') return existing;
    if (incoming == 'unknown' && existing != 'unknown') return existing;

    return incoming;
  }

  static String? _pickAlbumId(
    String? existing,
    String? incoming, {
    required bool onlyFillMissing,
  }) {
    if (incoming == null || incoming.isEmpty) return existing;
    if (existing == null || existing.isEmpty) return incoming;
    if (!onlyFillMissing) return incoming;
    // Always allow upgrading a local placeholder album id to a real browse id.
    if (isSyntheticId(existing) && !isSyntheticId(incoming)) return incoming;

    return existing;
  }

  static bool _shouldTakeAbout({
    required String? existingAbout,
    required int? existingUpdatedAt,
    required String? incomingAbout,
    required int? incomingUpdatedAt,
    required bool onlyFillMissing,
  }) {
    if (incomingAbout == null || incomingAbout.isEmpty) return false;
    if (existingAbout == null || existingAbout.isEmpty) return true;
    if (!onlyFillMissing) return true;
    if (incomingUpdatedAt == null) return false;

    return existingUpdatedAt == null || incomingUpdatedAt > existingUpdatedAt;
  }

  static String? _validRatingOrNull(String? rating) {
    switch (rating) {
      case 'like':
      case 'dislike':
      case 'indifferent':
      case 'unknown':
        return rating;
      default:
        return null;
    }
  }

  static List<String> _dedupeIds(List<String> ids) {
    final seen = <String>{};
    final out = <String>[];
    for (final id in ids) {
      if (id.isEmpty || !seen.add(id)) continue;
      out.add(id);
    }

    return out;
  }
}
