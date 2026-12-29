// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'database.dart';

// ignore_for_file: type=lint
class CoverArt extends Table with TableInfo<CoverArt, CoverArtData> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  CoverArt(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _coverIdMeta = const VerificationMeta(
    'coverId',
  );
  late final GeneratedColumn<int> coverId = GeneratedColumn<int>(
    'cover_id',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    $customConstraints: 'PRIMARY KEY',
  );
  static const VerificationMeta _canonicalKeyMeta = const VerificationMeta(
    'canonicalKey',
  );
  late final GeneratedColumn<String> canonicalKey = GeneratedColumn<String>(
    'canonical_key',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL UNIQUE',
  );
  static const VerificationMeta _urlMeta = const VerificationMeta('url');
  late final GeneratedColumn<String> url = GeneratedColumn<String>(
    'url',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _widthMeta = const VerificationMeta('width');
  late final GeneratedColumn<int> width = GeneratedColumn<int>(
    'width',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    $customConstraints: '',
  );
  static const VerificationMeta _heightMeta = const VerificationMeta('height');
  late final GeneratedColumn<int> height = GeneratedColumn<int>(
    'height',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    $customConstraints: '',
  );
  static const VerificationMeta _isSquareMeta = const VerificationMeta(
    'isSquare',
  );
  late final GeneratedColumn<int> isSquare = GeneratedColumn<int>(
    'is_square',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL CHECK (is_square IN (0, 1))',
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  late final GeneratedColumn<int> updatedAt = GeneratedColumn<int>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  @override
  List<GeneratedColumn> get $columns => [
    coverId,
    canonicalKey,
    url,
    width,
    height,
    isSquare,
    updatedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'cover_art';
  @override
  VerificationContext validateIntegrity(
    Insertable<CoverArtData> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('cover_id')) {
      context.handle(
        _coverIdMeta,
        coverId.isAcceptableOrUnknown(data['cover_id']!, _coverIdMeta),
      );
    }
    if (data.containsKey('canonical_key')) {
      context.handle(
        _canonicalKeyMeta,
        canonicalKey.isAcceptableOrUnknown(
          data['canonical_key']!,
          _canonicalKeyMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_canonicalKeyMeta);
    }
    if (data.containsKey('url')) {
      context.handle(
        _urlMeta,
        url.isAcceptableOrUnknown(data['url']!, _urlMeta),
      );
    } else if (isInserting) {
      context.missing(_urlMeta);
    }
    if (data.containsKey('width')) {
      context.handle(
        _widthMeta,
        width.isAcceptableOrUnknown(data['width']!, _widthMeta),
      );
    }
    if (data.containsKey('height')) {
      context.handle(
        _heightMeta,
        height.isAcceptableOrUnknown(data['height']!, _heightMeta),
      );
    }
    if (data.containsKey('is_square')) {
      context.handle(
        _isSquareMeta,
        isSquare.isAcceptableOrUnknown(data['is_square']!, _isSquareMeta),
      );
    } else if (isInserting) {
      context.missing(_isSquareMeta);
    }
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {coverId};
  @override
  CoverArtData map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return CoverArtData(
      coverId: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}cover_id'],
      )!,
      canonicalKey: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}canonical_key'],
      )!,
      url: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}url'],
      )!,
      width: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}width'],
      ),
      height: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}height'],
      ),
      isSquare: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}is_square'],
      )!,
      updatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}updated_at'],
      )!,
    );
  }

  @override
  CoverArt createAlias(String alias) {
    return CoverArt(attachedDatabase, alias);
  }

  @override
  bool get isStrict => true;
  @override
  bool get dontWriteConstraints => true;
}

class CoverArtData extends DataClass implements Insertable<CoverArtData> {
  final int coverId;
  final String canonicalKey;
  final String url;
  final int? width;
  final int? height;
  final int isSquare;
  final int updatedAt;
  const CoverArtData({
    required this.coverId,
    required this.canonicalKey,
    required this.url,
    this.width,
    this.height,
    required this.isSquare,
    required this.updatedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['cover_id'] = Variable<int>(coverId);
    map['canonical_key'] = Variable<String>(canonicalKey);
    map['url'] = Variable<String>(url);
    if (!nullToAbsent || width != null) {
      map['width'] = Variable<int>(width);
    }
    if (!nullToAbsent || height != null) {
      map['height'] = Variable<int>(height);
    }
    map['is_square'] = Variable<int>(isSquare);
    map['updated_at'] = Variable<int>(updatedAt);
    return map;
  }

  CoverArtCompanion toCompanion(bool nullToAbsent) {
    return CoverArtCompanion(
      coverId: Value(coverId),
      canonicalKey: Value(canonicalKey),
      url: Value(url),
      width: width == null && nullToAbsent
          ? const Value.absent()
          : Value(width),
      height: height == null && nullToAbsent
          ? const Value.absent()
          : Value(height),
      isSquare: Value(isSquare),
      updatedAt: Value(updatedAt),
    );
  }

  factory CoverArtData.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return CoverArtData(
      coverId: serializer.fromJson<int>(json['cover_id']),
      canonicalKey: serializer.fromJson<String>(json['canonical_key']),
      url: serializer.fromJson<String>(json['url']),
      width: serializer.fromJson<int?>(json['width']),
      height: serializer.fromJson<int?>(json['height']),
      isSquare: serializer.fromJson<int>(json['is_square']),
      updatedAt: serializer.fromJson<int>(json['updated_at']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'cover_id': serializer.toJson<int>(coverId),
      'canonical_key': serializer.toJson<String>(canonicalKey),
      'url': serializer.toJson<String>(url),
      'width': serializer.toJson<int?>(width),
      'height': serializer.toJson<int?>(height),
      'is_square': serializer.toJson<int>(isSquare),
      'updated_at': serializer.toJson<int>(updatedAt),
    };
  }

  CoverArtData copyWith({
    int? coverId,
    String? canonicalKey,
    String? url,
    Value<int?> width = const Value.absent(),
    Value<int?> height = const Value.absent(),
    int? isSquare,
    int? updatedAt,
  }) => CoverArtData(
    coverId: coverId ?? this.coverId,
    canonicalKey: canonicalKey ?? this.canonicalKey,
    url: url ?? this.url,
    width: width.present ? width.value : this.width,
    height: height.present ? height.value : this.height,
    isSquare: isSquare ?? this.isSquare,
    updatedAt: updatedAt ?? this.updatedAt,
  );
  CoverArtData copyWithCompanion(CoverArtCompanion data) {
    return CoverArtData(
      coverId: data.coverId.present ? data.coverId.value : this.coverId,
      canonicalKey: data.canonicalKey.present
          ? data.canonicalKey.value
          : this.canonicalKey,
      url: data.url.present ? data.url.value : this.url,
      width: data.width.present ? data.width.value : this.width,
      height: data.height.present ? data.height.value : this.height,
      isSquare: data.isSquare.present ? data.isSquare.value : this.isSquare,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('CoverArtData(')
          ..write('coverId: $coverId, ')
          ..write('canonicalKey: $canonicalKey, ')
          ..write('url: $url, ')
          ..write('width: $width, ')
          ..write('height: $height, ')
          ..write('isSquare: $isSquare, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    coverId,
    canonicalKey,
    url,
    width,
    height,
    isSquare,
    updatedAt,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is CoverArtData &&
          other.coverId == this.coverId &&
          other.canonicalKey == this.canonicalKey &&
          other.url == this.url &&
          other.width == this.width &&
          other.height == this.height &&
          other.isSquare == this.isSquare &&
          other.updatedAt == this.updatedAt);
}

class CoverArtCompanion extends UpdateCompanion<CoverArtData> {
  final Value<int> coverId;
  final Value<String> canonicalKey;
  final Value<String> url;
  final Value<int?> width;
  final Value<int?> height;
  final Value<int> isSquare;
  final Value<int> updatedAt;
  const CoverArtCompanion({
    this.coverId = const Value.absent(),
    this.canonicalKey = const Value.absent(),
    this.url = const Value.absent(),
    this.width = const Value.absent(),
    this.height = const Value.absent(),
    this.isSquare = const Value.absent(),
    this.updatedAt = const Value.absent(),
  });
  CoverArtCompanion.insert({
    this.coverId = const Value.absent(),
    required String canonicalKey,
    required String url,
    this.width = const Value.absent(),
    this.height = const Value.absent(),
    required int isSquare,
    required int updatedAt,
  }) : canonicalKey = Value(canonicalKey),
       url = Value(url),
       isSquare = Value(isSquare),
       updatedAt = Value(updatedAt);
  static Insertable<CoverArtData> custom({
    Expression<int>? coverId,
    Expression<String>? canonicalKey,
    Expression<String>? url,
    Expression<int>? width,
    Expression<int>? height,
    Expression<int>? isSquare,
    Expression<int>? updatedAt,
  }) {
    return RawValuesInsertable({
      if (coverId != null) 'cover_id': coverId,
      if (canonicalKey != null) 'canonical_key': canonicalKey,
      if (url != null) 'url': url,
      if (width != null) 'width': width,
      if (height != null) 'height': height,
      if (isSquare != null) 'is_square': isSquare,
      if (updatedAt != null) 'updated_at': updatedAt,
    });
  }

  CoverArtCompanion copyWith({
    Value<int>? coverId,
    Value<String>? canonicalKey,
    Value<String>? url,
    Value<int?>? width,
    Value<int?>? height,
    Value<int>? isSquare,
    Value<int>? updatedAt,
  }) {
    return CoverArtCompanion(
      coverId: coverId ?? this.coverId,
      canonicalKey: canonicalKey ?? this.canonicalKey,
      url: url ?? this.url,
      width: width ?? this.width,
      height: height ?? this.height,
      isSquare: isSquare ?? this.isSquare,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (coverId.present) {
      map['cover_id'] = Variable<int>(coverId.value);
    }
    if (canonicalKey.present) {
      map['canonical_key'] = Variable<String>(canonicalKey.value);
    }
    if (url.present) {
      map['url'] = Variable<String>(url.value);
    }
    if (width.present) {
      map['width'] = Variable<int>(width.value);
    }
    if (height.present) {
      map['height'] = Variable<int>(height.value);
    }
    if (isSquare.present) {
      map['is_square'] = Variable<int>(isSquare.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<int>(updatedAt.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('CoverArtCompanion(')
          ..write('coverId: $coverId, ')
          ..write('canonicalKey: $canonicalKey, ')
          ..write('url: $url, ')
          ..write('width: $width, ')
          ..write('height: $height, ')
          ..write('isSquare: $isSquare, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }
}

class Artists extends Table with TableInfo<Artists, Artist> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  Artists(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _artistIdMeta = const VerificationMeta(
    'artistId',
  );
  late final GeneratedColumn<String> artistId = GeneratedColumn<String>(
    'artist_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'PRIMARY KEY',
  );
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _descriptionMeta = const VerificationMeta(
    'description',
  );
  late final GeneratedColumn<String> description = GeneratedColumn<String>(
    'description',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    $customConstraints: '',
  );
  static const VerificationMeta _aboutMeta = const VerificationMeta('about');
  late final GeneratedColumn<String> about = GeneratedColumn<String>(
    'about',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    $customConstraints: '',
  );
  static const VerificationMeta _aboutSourceMeta = const VerificationMeta(
    'aboutSource',
  );
  late final GeneratedColumn<String> aboutSource = GeneratedColumn<String>(
    'about_source',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    $customConstraints: '',
  );
  static const VerificationMeta _aboutUpdatedAtMeta = const VerificationMeta(
    'aboutUpdatedAt',
  );
  late final GeneratedColumn<int> aboutUpdatedAt = GeneratedColumn<int>(
    'about_updated_at',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    $customConstraints: '',
  );
  static const VerificationMeta _avatarCoverArtIdMeta = const VerificationMeta(
    'avatarCoverArtId',
  );
  late final GeneratedColumn<int> avatarCoverArtId = GeneratedColumn<int>(
    'avatar_cover_art_id',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    $customConstraints: 'REFERENCES cover_art(cover_id) ON DELETE RESTRICT',
  );
  static const VerificationMeta _bannerCoverArtIdMeta = const VerificationMeta(
    'bannerCoverArtId',
  );
  late final GeneratedColumn<int> bannerCoverArtId = GeneratedColumn<int>(
    'banner_cover_art_id',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    $customConstraints: 'REFERENCES cover_art(cover_id) ON DELETE RESTRICT',
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  late final GeneratedColumn<int> updatedAt = GeneratedColumn<int>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  @override
  List<GeneratedColumn> get $columns => [
    artistId,
    name,
    description,
    about,
    aboutSource,
    aboutUpdatedAt,
    avatarCoverArtId,
    bannerCoverArtId,
    updatedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'artists';
  @override
  VerificationContext validateIntegrity(
    Insertable<Artist> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('artist_id')) {
      context.handle(
        _artistIdMeta,
        artistId.isAcceptableOrUnknown(data['artist_id']!, _artistIdMeta),
      );
    } else if (isInserting) {
      context.missing(_artistIdMeta);
    }
    if (data.containsKey('name')) {
      context.handle(
        _nameMeta,
        name.isAcceptableOrUnknown(data['name']!, _nameMeta),
      );
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('description')) {
      context.handle(
        _descriptionMeta,
        description.isAcceptableOrUnknown(
          data['description']!,
          _descriptionMeta,
        ),
      );
    }
    if (data.containsKey('about')) {
      context.handle(
        _aboutMeta,
        about.isAcceptableOrUnknown(data['about']!, _aboutMeta),
      );
    }
    if (data.containsKey('about_source')) {
      context.handle(
        _aboutSourceMeta,
        aboutSource.isAcceptableOrUnknown(
          data['about_source']!,
          _aboutSourceMeta,
        ),
      );
    }
    if (data.containsKey('about_updated_at')) {
      context.handle(
        _aboutUpdatedAtMeta,
        aboutUpdatedAt.isAcceptableOrUnknown(
          data['about_updated_at']!,
          _aboutUpdatedAtMeta,
        ),
      );
    }
    if (data.containsKey('avatar_cover_art_id')) {
      context.handle(
        _avatarCoverArtIdMeta,
        avatarCoverArtId.isAcceptableOrUnknown(
          data['avatar_cover_art_id']!,
          _avatarCoverArtIdMeta,
        ),
      );
    }
    if (data.containsKey('banner_cover_art_id')) {
      context.handle(
        _bannerCoverArtIdMeta,
        bannerCoverArtId.isAcceptableOrUnknown(
          data['banner_cover_art_id']!,
          _bannerCoverArtIdMeta,
        ),
      );
    }
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {artistId};
  @override
  Artist map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return Artist(
      artistId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}artist_id'],
      )!,
      name: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}name'],
      )!,
      description: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}description'],
      ),
      about: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}about'],
      ),
      aboutSource: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}about_source'],
      ),
      aboutUpdatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}about_updated_at'],
      ),
      avatarCoverArtId: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}avatar_cover_art_id'],
      ),
      bannerCoverArtId: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}banner_cover_art_id'],
      ),
      updatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}updated_at'],
      )!,
    );
  }

  @override
  Artists createAlias(String alias) {
    return Artists(attachedDatabase, alias);
  }

  @override
  bool get isStrict => true;
  @override
  bool get dontWriteConstraints => true;
}

class Artist extends DataClass implements Insertable<Artist> {
  final String artistId;
  final String name;
  final String? description;
  final String? about;
  final String? aboutSource;
  final int? aboutUpdatedAt;
  final int? avatarCoverArtId;
  final int? bannerCoverArtId;
  final int updatedAt;
  const Artist({
    required this.artistId,
    required this.name,
    this.description,
    this.about,
    this.aboutSource,
    this.aboutUpdatedAt,
    this.avatarCoverArtId,
    this.bannerCoverArtId,
    required this.updatedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['artist_id'] = Variable<String>(artistId);
    map['name'] = Variable<String>(name);
    if (!nullToAbsent || description != null) {
      map['description'] = Variable<String>(description);
    }
    if (!nullToAbsent || about != null) {
      map['about'] = Variable<String>(about);
    }
    if (!nullToAbsent || aboutSource != null) {
      map['about_source'] = Variable<String>(aboutSource);
    }
    if (!nullToAbsent || aboutUpdatedAt != null) {
      map['about_updated_at'] = Variable<int>(aboutUpdatedAt);
    }
    if (!nullToAbsent || avatarCoverArtId != null) {
      map['avatar_cover_art_id'] = Variable<int>(avatarCoverArtId);
    }
    if (!nullToAbsent || bannerCoverArtId != null) {
      map['banner_cover_art_id'] = Variable<int>(bannerCoverArtId);
    }
    map['updated_at'] = Variable<int>(updatedAt);
    return map;
  }

  ArtistsCompanion toCompanion(bool nullToAbsent) {
    return ArtistsCompanion(
      artistId: Value(artistId),
      name: Value(name),
      description: description == null && nullToAbsent
          ? const Value.absent()
          : Value(description),
      about: about == null && nullToAbsent
          ? const Value.absent()
          : Value(about),
      aboutSource: aboutSource == null && nullToAbsent
          ? const Value.absent()
          : Value(aboutSource),
      aboutUpdatedAt: aboutUpdatedAt == null && nullToAbsent
          ? const Value.absent()
          : Value(aboutUpdatedAt),
      avatarCoverArtId: avatarCoverArtId == null && nullToAbsent
          ? const Value.absent()
          : Value(avatarCoverArtId),
      bannerCoverArtId: bannerCoverArtId == null && nullToAbsent
          ? const Value.absent()
          : Value(bannerCoverArtId),
      updatedAt: Value(updatedAt),
    );
  }

  factory Artist.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return Artist(
      artistId: serializer.fromJson<String>(json['artist_id']),
      name: serializer.fromJson<String>(json['name']),
      description: serializer.fromJson<String?>(json['description']),
      about: serializer.fromJson<String?>(json['about']),
      aboutSource: serializer.fromJson<String?>(json['about_source']),
      aboutUpdatedAt: serializer.fromJson<int?>(json['about_updated_at']),
      avatarCoverArtId: serializer.fromJson<int?>(json['avatar_cover_art_id']),
      bannerCoverArtId: serializer.fromJson<int?>(json['banner_cover_art_id']),
      updatedAt: serializer.fromJson<int>(json['updated_at']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'artist_id': serializer.toJson<String>(artistId),
      'name': serializer.toJson<String>(name),
      'description': serializer.toJson<String?>(description),
      'about': serializer.toJson<String?>(about),
      'about_source': serializer.toJson<String?>(aboutSource),
      'about_updated_at': serializer.toJson<int?>(aboutUpdatedAt),
      'avatar_cover_art_id': serializer.toJson<int?>(avatarCoverArtId),
      'banner_cover_art_id': serializer.toJson<int?>(bannerCoverArtId),
      'updated_at': serializer.toJson<int>(updatedAt),
    };
  }

  Artist copyWith({
    String? artistId,
    String? name,
    Value<String?> description = const Value.absent(),
    Value<String?> about = const Value.absent(),
    Value<String?> aboutSource = const Value.absent(),
    Value<int?> aboutUpdatedAt = const Value.absent(),
    Value<int?> avatarCoverArtId = const Value.absent(),
    Value<int?> bannerCoverArtId = const Value.absent(),
    int? updatedAt,
  }) => Artist(
    artistId: artistId ?? this.artistId,
    name: name ?? this.name,
    description: description.present ? description.value : this.description,
    about: about.present ? about.value : this.about,
    aboutSource: aboutSource.present ? aboutSource.value : this.aboutSource,
    aboutUpdatedAt: aboutUpdatedAt.present
        ? aboutUpdatedAt.value
        : this.aboutUpdatedAt,
    avatarCoverArtId: avatarCoverArtId.present
        ? avatarCoverArtId.value
        : this.avatarCoverArtId,
    bannerCoverArtId: bannerCoverArtId.present
        ? bannerCoverArtId.value
        : this.bannerCoverArtId,
    updatedAt: updatedAt ?? this.updatedAt,
  );
  Artist copyWithCompanion(ArtistsCompanion data) {
    return Artist(
      artistId: data.artistId.present ? data.artistId.value : this.artistId,
      name: data.name.present ? data.name.value : this.name,
      description: data.description.present
          ? data.description.value
          : this.description,
      about: data.about.present ? data.about.value : this.about,
      aboutSource: data.aboutSource.present
          ? data.aboutSource.value
          : this.aboutSource,
      aboutUpdatedAt: data.aboutUpdatedAt.present
          ? data.aboutUpdatedAt.value
          : this.aboutUpdatedAt,
      avatarCoverArtId: data.avatarCoverArtId.present
          ? data.avatarCoverArtId.value
          : this.avatarCoverArtId,
      bannerCoverArtId: data.bannerCoverArtId.present
          ? data.bannerCoverArtId.value
          : this.bannerCoverArtId,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('Artist(')
          ..write('artistId: $artistId, ')
          ..write('name: $name, ')
          ..write('description: $description, ')
          ..write('about: $about, ')
          ..write('aboutSource: $aboutSource, ')
          ..write('aboutUpdatedAt: $aboutUpdatedAt, ')
          ..write('avatarCoverArtId: $avatarCoverArtId, ')
          ..write('bannerCoverArtId: $bannerCoverArtId, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    artistId,
    name,
    description,
    about,
    aboutSource,
    aboutUpdatedAt,
    avatarCoverArtId,
    bannerCoverArtId,
    updatedAt,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is Artist &&
          other.artistId == this.artistId &&
          other.name == this.name &&
          other.description == this.description &&
          other.about == this.about &&
          other.aboutSource == this.aboutSource &&
          other.aboutUpdatedAt == this.aboutUpdatedAt &&
          other.avatarCoverArtId == this.avatarCoverArtId &&
          other.bannerCoverArtId == this.bannerCoverArtId &&
          other.updatedAt == this.updatedAt);
}

class ArtistsCompanion extends UpdateCompanion<Artist> {
  final Value<String> artistId;
  final Value<String> name;
  final Value<String?> description;
  final Value<String?> about;
  final Value<String?> aboutSource;
  final Value<int?> aboutUpdatedAt;
  final Value<int?> avatarCoverArtId;
  final Value<int?> bannerCoverArtId;
  final Value<int> updatedAt;
  final Value<int> rowid;
  const ArtistsCompanion({
    this.artistId = const Value.absent(),
    this.name = const Value.absent(),
    this.description = const Value.absent(),
    this.about = const Value.absent(),
    this.aboutSource = const Value.absent(),
    this.aboutUpdatedAt = const Value.absent(),
    this.avatarCoverArtId = const Value.absent(),
    this.bannerCoverArtId = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  ArtistsCompanion.insert({
    required String artistId,
    required String name,
    this.description = const Value.absent(),
    this.about = const Value.absent(),
    this.aboutSource = const Value.absent(),
    this.aboutUpdatedAt = const Value.absent(),
    this.avatarCoverArtId = const Value.absent(),
    this.bannerCoverArtId = const Value.absent(),
    required int updatedAt,
    this.rowid = const Value.absent(),
  }) : artistId = Value(artistId),
       name = Value(name),
       updatedAt = Value(updatedAt);
  static Insertable<Artist> custom({
    Expression<String>? artistId,
    Expression<String>? name,
    Expression<String>? description,
    Expression<String>? about,
    Expression<String>? aboutSource,
    Expression<int>? aboutUpdatedAt,
    Expression<int>? avatarCoverArtId,
    Expression<int>? bannerCoverArtId,
    Expression<int>? updatedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (artistId != null) 'artist_id': artistId,
      if (name != null) 'name': name,
      if (description != null) 'description': description,
      if (about != null) 'about': about,
      if (aboutSource != null) 'about_source': aboutSource,
      if (aboutUpdatedAt != null) 'about_updated_at': aboutUpdatedAt,
      if (avatarCoverArtId != null) 'avatar_cover_art_id': avatarCoverArtId,
      if (bannerCoverArtId != null) 'banner_cover_art_id': bannerCoverArtId,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  ArtistsCompanion copyWith({
    Value<String>? artistId,
    Value<String>? name,
    Value<String?>? description,
    Value<String?>? about,
    Value<String?>? aboutSource,
    Value<int?>? aboutUpdatedAt,
    Value<int?>? avatarCoverArtId,
    Value<int?>? bannerCoverArtId,
    Value<int>? updatedAt,
    Value<int>? rowid,
  }) {
    return ArtistsCompanion(
      artistId: artistId ?? this.artistId,
      name: name ?? this.name,
      description: description ?? this.description,
      about: about ?? this.about,
      aboutSource: aboutSource ?? this.aboutSource,
      aboutUpdatedAt: aboutUpdatedAt ?? this.aboutUpdatedAt,
      avatarCoverArtId: avatarCoverArtId ?? this.avatarCoverArtId,
      bannerCoverArtId: bannerCoverArtId ?? this.bannerCoverArtId,
      updatedAt: updatedAt ?? this.updatedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (artistId.present) {
      map['artist_id'] = Variable<String>(artistId.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (description.present) {
      map['description'] = Variable<String>(description.value);
    }
    if (about.present) {
      map['about'] = Variable<String>(about.value);
    }
    if (aboutSource.present) {
      map['about_source'] = Variable<String>(aboutSource.value);
    }
    if (aboutUpdatedAt.present) {
      map['about_updated_at'] = Variable<int>(aboutUpdatedAt.value);
    }
    if (avatarCoverArtId.present) {
      map['avatar_cover_art_id'] = Variable<int>(avatarCoverArtId.value);
    }
    if (bannerCoverArtId.present) {
      map['banner_cover_art_id'] = Variable<int>(bannerCoverArtId.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<int>(updatedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ArtistsCompanion(')
          ..write('artistId: $artistId, ')
          ..write('name: $name, ')
          ..write('description: $description, ')
          ..write('about: $about, ')
          ..write('aboutSource: $aboutSource, ')
          ..write('aboutUpdatedAt: $aboutUpdatedAt, ')
          ..write('avatarCoverArtId: $avatarCoverArtId, ')
          ..write('bannerCoverArtId: $bannerCoverArtId, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class Albums extends Table with TableInfo<Albums, Album> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  Albums(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _albumIdMeta = const VerificationMeta(
    'albumId',
  );
  late final GeneratedColumn<String> albumId = GeneratedColumn<String>(
    'album_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'PRIMARY KEY',
  );
  static const VerificationMeta _titleMeta = const VerificationMeta('title');
  late final GeneratedColumn<String> title = GeneratedColumn<String>(
    'title',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _releaseYearMeta = const VerificationMeta(
    'releaseYear',
  );
  late final GeneratedColumn<int> releaseYear = GeneratedColumn<int>(
    'release_year',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    $customConstraints: '',
  );
  static const VerificationMeta _releaseDateMeta = const VerificationMeta(
    'releaseDate',
  );
  late final GeneratedColumn<String> releaseDate = GeneratedColumn<String>(
    'release_date',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    $customConstraints: '',
  );
  static const VerificationMeta _countryMeta = const VerificationMeta(
    'country',
  );
  late final GeneratedColumn<String> country = GeneratedColumn<String>(
    'country',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    $customConstraints: '',
  );
  static const VerificationMeta _kindMeta = const VerificationMeta('kind');
  late final GeneratedColumn<String> kind = GeneratedColumn<String>(
    'kind',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    $customConstraints: '',
  );
  static const VerificationMeta _labelMeta = const VerificationMeta('label');
  late final GeneratedColumn<String> label = GeneratedColumn<String>(
    'label',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    $customConstraints: '',
  );
  static const VerificationMeta _aboutMeta = const VerificationMeta('about');
  late final GeneratedColumn<String> about = GeneratedColumn<String>(
    'about',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    $customConstraints: '',
  );
  static const VerificationMeta _aboutSourceMeta = const VerificationMeta(
    'aboutSource',
  );
  late final GeneratedColumn<String> aboutSource = GeneratedColumn<String>(
    'about_source',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    $customConstraints: '',
  );
  static const VerificationMeta _aboutUpdatedAtMeta = const VerificationMeta(
    'aboutUpdatedAt',
  );
  late final GeneratedColumn<int> aboutUpdatedAt = GeneratedColumn<int>(
    'about_updated_at',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    $customConstraints: '',
  );
  static const VerificationMeta _releaseSourceMeta = const VerificationMeta(
    'releaseSource',
  );
  late final GeneratedColumn<String> releaseSource = GeneratedColumn<String>(
    'release_source',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    $customConstraints: '',
  );
  static const VerificationMeta _factsUpdatedAtMeta = const VerificationMeta(
    'factsUpdatedAt',
  );
  late final GeneratedColumn<int> factsUpdatedAt = GeneratedColumn<int>(
    'facts_updated_at',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    $customConstraints: '',
  );
  static const VerificationMeta _coverArtIdMeta = const VerificationMeta(
    'coverArtId',
  );
  late final GeneratedColumn<int> coverArtId = GeneratedColumn<int>(
    'cover_art_id',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    $customConstraints: 'REFERENCES cover_art(cover_id) ON DELETE RESTRICT',
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  late final GeneratedColumn<int> updatedAt = GeneratedColumn<int>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  @override
  List<GeneratedColumn> get $columns => [
    albumId,
    title,
    releaseYear,
    releaseDate,
    country,
    kind,
    label,
    about,
    aboutSource,
    aboutUpdatedAt,
    releaseSource,
    factsUpdatedAt,
    coverArtId,
    updatedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'albums';
  @override
  VerificationContext validateIntegrity(
    Insertable<Album> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('album_id')) {
      context.handle(
        _albumIdMeta,
        albumId.isAcceptableOrUnknown(data['album_id']!, _albumIdMeta),
      );
    } else if (isInserting) {
      context.missing(_albumIdMeta);
    }
    if (data.containsKey('title')) {
      context.handle(
        _titleMeta,
        title.isAcceptableOrUnknown(data['title']!, _titleMeta),
      );
    } else if (isInserting) {
      context.missing(_titleMeta);
    }
    if (data.containsKey('release_year')) {
      context.handle(
        _releaseYearMeta,
        releaseYear.isAcceptableOrUnknown(
          data['release_year']!,
          _releaseYearMeta,
        ),
      );
    }
    if (data.containsKey('release_date')) {
      context.handle(
        _releaseDateMeta,
        releaseDate.isAcceptableOrUnknown(
          data['release_date']!,
          _releaseDateMeta,
        ),
      );
    }
    if (data.containsKey('country')) {
      context.handle(
        _countryMeta,
        country.isAcceptableOrUnknown(data['country']!, _countryMeta),
      );
    }
    if (data.containsKey('kind')) {
      context.handle(
        _kindMeta,
        kind.isAcceptableOrUnknown(data['kind']!, _kindMeta),
      );
    }
    if (data.containsKey('label')) {
      context.handle(
        _labelMeta,
        label.isAcceptableOrUnknown(data['label']!, _labelMeta),
      );
    }
    if (data.containsKey('about')) {
      context.handle(
        _aboutMeta,
        about.isAcceptableOrUnknown(data['about']!, _aboutMeta),
      );
    }
    if (data.containsKey('about_source')) {
      context.handle(
        _aboutSourceMeta,
        aboutSource.isAcceptableOrUnknown(
          data['about_source']!,
          _aboutSourceMeta,
        ),
      );
    }
    if (data.containsKey('about_updated_at')) {
      context.handle(
        _aboutUpdatedAtMeta,
        aboutUpdatedAt.isAcceptableOrUnknown(
          data['about_updated_at']!,
          _aboutUpdatedAtMeta,
        ),
      );
    }
    if (data.containsKey('release_source')) {
      context.handle(
        _releaseSourceMeta,
        releaseSource.isAcceptableOrUnknown(
          data['release_source']!,
          _releaseSourceMeta,
        ),
      );
    }
    if (data.containsKey('facts_updated_at')) {
      context.handle(
        _factsUpdatedAtMeta,
        factsUpdatedAt.isAcceptableOrUnknown(
          data['facts_updated_at']!,
          _factsUpdatedAtMeta,
        ),
      );
    }
    if (data.containsKey('cover_art_id')) {
      context.handle(
        _coverArtIdMeta,
        coverArtId.isAcceptableOrUnknown(
          data['cover_art_id']!,
          _coverArtIdMeta,
        ),
      );
    }
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {albumId};
  @override
  Album map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return Album(
      albumId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}album_id'],
      )!,
      title: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}title'],
      )!,
      releaseYear: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}release_year'],
      ),
      releaseDate: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}release_date'],
      ),
      country: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}country'],
      ),
      kind: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}kind'],
      ),
      label: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}label'],
      ),
      about: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}about'],
      ),
      aboutSource: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}about_source'],
      ),
      aboutUpdatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}about_updated_at'],
      ),
      releaseSource: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}release_source'],
      ),
      factsUpdatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}facts_updated_at'],
      ),
      coverArtId: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}cover_art_id'],
      ),
      updatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}updated_at'],
      )!,
    );
  }

  @override
  Albums createAlias(String alias) {
    return Albums(attachedDatabase, alias);
  }

  @override
  bool get isStrict => true;
  @override
  bool get dontWriteConstraints => true;
}

class Album extends DataClass implements Insertable<Album> {
  final String albumId;
  final String title;
  final int? releaseYear;
  final String? releaseDate;
  final String? country;
  final String? kind;
  final String? label;
  final String? about;
  final String? aboutSource;
  final int? aboutUpdatedAt;
  final String? releaseSource;
  final int? factsUpdatedAt;
  final int? coverArtId;
  final int updatedAt;
  const Album({
    required this.albumId,
    required this.title,
    this.releaseYear,
    this.releaseDate,
    this.country,
    this.kind,
    this.label,
    this.about,
    this.aboutSource,
    this.aboutUpdatedAt,
    this.releaseSource,
    this.factsUpdatedAt,
    this.coverArtId,
    required this.updatedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['album_id'] = Variable<String>(albumId);
    map['title'] = Variable<String>(title);
    if (!nullToAbsent || releaseYear != null) {
      map['release_year'] = Variable<int>(releaseYear);
    }
    if (!nullToAbsent || releaseDate != null) {
      map['release_date'] = Variable<String>(releaseDate);
    }
    if (!nullToAbsent || country != null) {
      map['country'] = Variable<String>(country);
    }
    if (!nullToAbsent || kind != null) {
      map['kind'] = Variable<String>(kind);
    }
    if (!nullToAbsent || label != null) {
      map['label'] = Variable<String>(label);
    }
    if (!nullToAbsent || about != null) {
      map['about'] = Variable<String>(about);
    }
    if (!nullToAbsent || aboutSource != null) {
      map['about_source'] = Variable<String>(aboutSource);
    }
    if (!nullToAbsent || aboutUpdatedAt != null) {
      map['about_updated_at'] = Variable<int>(aboutUpdatedAt);
    }
    if (!nullToAbsent || releaseSource != null) {
      map['release_source'] = Variable<String>(releaseSource);
    }
    if (!nullToAbsent || factsUpdatedAt != null) {
      map['facts_updated_at'] = Variable<int>(factsUpdatedAt);
    }
    if (!nullToAbsent || coverArtId != null) {
      map['cover_art_id'] = Variable<int>(coverArtId);
    }
    map['updated_at'] = Variable<int>(updatedAt);
    return map;
  }

  AlbumsCompanion toCompanion(bool nullToAbsent) {
    return AlbumsCompanion(
      albumId: Value(albumId),
      title: Value(title),
      releaseYear: releaseYear == null && nullToAbsent
          ? const Value.absent()
          : Value(releaseYear),
      releaseDate: releaseDate == null && nullToAbsent
          ? const Value.absent()
          : Value(releaseDate),
      country: country == null && nullToAbsent
          ? const Value.absent()
          : Value(country),
      kind: kind == null && nullToAbsent ? const Value.absent() : Value(kind),
      label: label == null && nullToAbsent
          ? const Value.absent()
          : Value(label),
      about: about == null && nullToAbsent
          ? const Value.absent()
          : Value(about),
      aboutSource: aboutSource == null && nullToAbsent
          ? const Value.absent()
          : Value(aboutSource),
      aboutUpdatedAt: aboutUpdatedAt == null && nullToAbsent
          ? const Value.absent()
          : Value(aboutUpdatedAt),
      releaseSource: releaseSource == null && nullToAbsent
          ? const Value.absent()
          : Value(releaseSource),
      factsUpdatedAt: factsUpdatedAt == null && nullToAbsent
          ? const Value.absent()
          : Value(factsUpdatedAt),
      coverArtId: coverArtId == null && nullToAbsent
          ? const Value.absent()
          : Value(coverArtId),
      updatedAt: Value(updatedAt),
    );
  }

  factory Album.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return Album(
      albumId: serializer.fromJson<String>(json['album_id']),
      title: serializer.fromJson<String>(json['title']),
      releaseYear: serializer.fromJson<int?>(json['release_year']),
      releaseDate: serializer.fromJson<String?>(json['release_date']),
      country: serializer.fromJson<String?>(json['country']),
      kind: serializer.fromJson<String?>(json['kind']),
      label: serializer.fromJson<String?>(json['label']),
      about: serializer.fromJson<String?>(json['about']),
      aboutSource: serializer.fromJson<String?>(json['about_source']),
      aboutUpdatedAt: serializer.fromJson<int?>(json['about_updated_at']),
      releaseSource: serializer.fromJson<String?>(json['release_source']),
      factsUpdatedAt: serializer.fromJson<int?>(json['facts_updated_at']),
      coverArtId: serializer.fromJson<int?>(json['cover_art_id']),
      updatedAt: serializer.fromJson<int>(json['updated_at']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'album_id': serializer.toJson<String>(albumId),
      'title': serializer.toJson<String>(title),
      'release_year': serializer.toJson<int?>(releaseYear),
      'release_date': serializer.toJson<String?>(releaseDate),
      'country': serializer.toJson<String?>(country),
      'kind': serializer.toJson<String?>(kind),
      'label': serializer.toJson<String?>(label),
      'about': serializer.toJson<String?>(about),
      'about_source': serializer.toJson<String?>(aboutSource),
      'about_updated_at': serializer.toJson<int?>(aboutUpdatedAt),
      'release_source': serializer.toJson<String?>(releaseSource),
      'facts_updated_at': serializer.toJson<int?>(factsUpdatedAt),
      'cover_art_id': serializer.toJson<int?>(coverArtId),
      'updated_at': serializer.toJson<int>(updatedAt),
    };
  }

  Album copyWith({
    String? albumId,
    String? title,
    Value<int?> releaseYear = const Value.absent(),
    Value<String?> releaseDate = const Value.absent(),
    Value<String?> country = const Value.absent(),
    Value<String?> kind = const Value.absent(),
    Value<String?> label = const Value.absent(),
    Value<String?> about = const Value.absent(),
    Value<String?> aboutSource = const Value.absent(),
    Value<int?> aboutUpdatedAt = const Value.absent(),
    Value<String?> releaseSource = const Value.absent(),
    Value<int?> factsUpdatedAt = const Value.absent(),
    Value<int?> coverArtId = const Value.absent(),
    int? updatedAt,
  }) => Album(
    albumId: albumId ?? this.albumId,
    title: title ?? this.title,
    releaseYear: releaseYear.present ? releaseYear.value : this.releaseYear,
    releaseDate: releaseDate.present ? releaseDate.value : this.releaseDate,
    country: country.present ? country.value : this.country,
    kind: kind.present ? kind.value : this.kind,
    label: label.present ? label.value : this.label,
    about: about.present ? about.value : this.about,
    aboutSource: aboutSource.present ? aboutSource.value : this.aboutSource,
    aboutUpdatedAt: aboutUpdatedAt.present
        ? aboutUpdatedAt.value
        : this.aboutUpdatedAt,
    releaseSource: releaseSource.present
        ? releaseSource.value
        : this.releaseSource,
    factsUpdatedAt: factsUpdatedAt.present
        ? factsUpdatedAt.value
        : this.factsUpdatedAt,
    coverArtId: coverArtId.present ? coverArtId.value : this.coverArtId,
    updatedAt: updatedAt ?? this.updatedAt,
  );
  Album copyWithCompanion(AlbumsCompanion data) {
    return Album(
      albumId: data.albumId.present ? data.albumId.value : this.albumId,
      title: data.title.present ? data.title.value : this.title,
      releaseYear: data.releaseYear.present
          ? data.releaseYear.value
          : this.releaseYear,
      releaseDate: data.releaseDate.present
          ? data.releaseDate.value
          : this.releaseDate,
      country: data.country.present ? data.country.value : this.country,
      kind: data.kind.present ? data.kind.value : this.kind,
      label: data.label.present ? data.label.value : this.label,
      about: data.about.present ? data.about.value : this.about,
      aboutSource: data.aboutSource.present
          ? data.aboutSource.value
          : this.aboutSource,
      aboutUpdatedAt: data.aboutUpdatedAt.present
          ? data.aboutUpdatedAt.value
          : this.aboutUpdatedAt,
      releaseSource: data.releaseSource.present
          ? data.releaseSource.value
          : this.releaseSource,
      factsUpdatedAt: data.factsUpdatedAt.present
          ? data.factsUpdatedAt.value
          : this.factsUpdatedAt,
      coverArtId: data.coverArtId.present
          ? data.coverArtId.value
          : this.coverArtId,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('Album(')
          ..write('albumId: $albumId, ')
          ..write('title: $title, ')
          ..write('releaseYear: $releaseYear, ')
          ..write('releaseDate: $releaseDate, ')
          ..write('country: $country, ')
          ..write('kind: $kind, ')
          ..write('label: $label, ')
          ..write('about: $about, ')
          ..write('aboutSource: $aboutSource, ')
          ..write('aboutUpdatedAt: $aboutUpdatedAt, ')
          ..write('releaseSource: $releaseSource, ')
          ..write('factsUpdatedAt: $factsUpdatedAt, ')
          ..write('coverArtId: $coverArtId, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    albumId,
    title,
    releaseYear,
    releaseDate,
    country,
    kind,
    label,
    about,
    aboutSource,
    aboutUpdatedAt,
    releaseSource,
    factsUpdatedAt,
    coverArtId,
    updatedAt,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is Album &&
          other.albumId == this.albumId &&
          other.title == this.title &&
          other.releaseYear == this.releaseYear &&
          other.releaseDate == this.releaseDate &&
          other.country == this.country &&
          other.kind == this.kind &&
          other.label == this.label &&
          other.about == this.about &&
          other.aboutSource == this.aboutSource &&
          other.aboutUpdatedAt == this.aboutUpdatedAt &&
          other.releaseSource == this.releaseSource &&
          other.factsUpdatedAt == this.factsUpdatedAt &&
          other.coverArtId == this.coverArtId &&
          other.updatedAt == this.updatedAt);
}

class AlbumsCompanion extends UpdateCompanion<Album> {
  final Value<String> albumId;
  final Value<String> title;
  final Value<int?> releaseYear;
  final Value<String?> releaseDate;
  final Value<String?> country;
  final Value<String?> kind;
  final Value<String?> label;
  final Value<String?> about;
  final Value<String?> aboutSource;
  final Value<int?> aboutUpdatedAt;
  final Value<String?> releaseSource;
  final Value<int?> factsUpdatedAt;
  final Value<int?> coverArtId;
  final Value<int> updatedAt;
  final Value<int> rowid;
  const AlbumsCompanion({
    this.albumId = const Value.absent(),
    this.title = const Value.absent(),
    this.releaseYear = const Value.absent(),
    this.releaseDate = const Value.absent(),
    this.country = const Value.absent(),
    this.kind = const Value.absent(),
    this.label = const Value.absent(),
    this.about = const Value.absent(),
    this.aboutSource = const Value.absent(),
    this.aboutUpdatedAt = const Value.absent(),
    this.releaseSource = const Value.absent(),
    this.factsUpdatedAt = const Value.absent(),
    this.coverArtId = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  AlbumsCompanion.insert({
    required String albumId,
    required String title,
    this.releaseYear = const Value.absent(),
    this.releaseDate = const Value.absent(),
    this.country = const Value.absent(),
    this.kind = const Value.absent(),
    this.label = const Value.absent(),
    this.about = const Value.absent(),
    this.aboutSource = const Value.absent(),
    this.aboutUpdatedAt = const Value.absent(),
    this.releaseSource = const Value.absent(),
    this.factsUpdatedAt = const Value.absent(),
    this.coverArtId = const Value.absent(),
    required int updatedAt,
    this.rowid = const Value.absent(),
  }) : albumId = Value(albumId),
       title = Value(title),
       updatedAt = Value(updatedAt);
  static Insertable<Album> custom({
    Expression<String>? albumId,
    Expression<String>? title,
    Expression<int>? releaseYear,
    Expression<String>? releaseDate,
    Expression<String>? country,
    Expression<String>? kind,
    Expression<String>? label,
    Expression<String>? about,
    Expression<String>? aboutSource,
    Expression<int>? aboutUpdatedAt,
    Expression<String>? releaseSource,
    Expression<int>? factsUpdatedAt,
    Expression<int>? coverArtId,
    Expression<int>? updatedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (albumId != null) 'album_id': albumId,
      if (title != null) 'title': title,
      if (releaseYear != null) 'release_year': releaseYear,
      if (releaseDate != null) 'release_date': releaseDate,
      if (country != null) 'country': country,
      if (kind != null) 'kind': kind,
      if (label != null) 'label': label,
      if (about != null) 'about': about,
      if (aboutSource != null) 'about_source': aboutSource,
      if (aboutUpdatedAt != null) 'about_updated_at': aboutUpdatedAt,
      if (releaseSource != null) 'release_source': releaseSource,
      if (factsUpdatedAt != null) 'facts_updated_at': factsUpdatedAt,
      if (coverArtId != null) 'cover_art_id': coverArtId,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  AlbumsCompanion copyWith({
    Value<String>? albumId,
    Value<String>? title,
    Value<int?>? releaseYear,
    Value<String?>? releaseDate,
    Value<String?>? country,
    Value<String?>? kind,
    Value<String?>? label,
    Value<String?>? about,
    Value<String?>? aboutSource,
    Value<int?>? aboutUpdatedAt,
    Value<String?>? releaseSource,
    Value<int?>? factsUpdatedAt,
    Value<int?>? coverArtId,
    Value<int>? updatedAt,
    Value<int>? rowid,
  }) {
    return AlbumsCompanion(
      albumId: albumId ?? this.albumId,
      title: title ?? this.title,
      releaseYear: releaseYear ?? this.releaseYear,
      releaseDate: releaseDate ?? this.releaseDate,
      country: country ?? this.country,
      kind: kind ?? this.kind,
      label: label ?? this.label,
      about: about ?? this.about,
      aboutSource: aboutSource ?? this.aboutSource,
      aboutUpdatedAt: aboutUpdatedAt ?? this.aboutUpdatedAt,
      releaseSource: releaseSource ?? this.releaseSource,
      factsUpdatedAt: factsUpdatedAt ?? this.factsUpdatedAt,
      coverArtId: coverArtId ?? this.coverArtId,
      updatedAt: updatedAt ?? this.updatedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (albumId.present) {
      map['album_id'] = Variable<String>(albumId.value);
    }
    if (title.present) {
      map['title'] = Variable<String>(title.value);
    }
    if (releaseYear.present) {
      map['release_year'] = Variable<int>(releaseYear.value);
    }
    if (releaseDate.present) {
      map['release_date'] = Variable<String>(releaseDate.value);
    }
    if (country.present) {
      map['country'] = Variable<String>(country.value);
    }
    if (kind.present) {
      map['kind'] = Variable<String>(kind.value);
    }
    if (label.present) {
      map['label'] = Variable<String>(label.value);
    }
    if (about.present) {
      map['about'] = Variable<String>(about.value);
    }
    if (aboutSource.present) {
      map['about_source'] = Variable<String>(aboutSource.value);
    }
    if (aboutUpdatedAt.present) {
      map['about_updated_at'] = Variable<int>(aboutUpdatedAt.value);
    }
    if (releaseSource.present) {
      map['release_source'] = Variable<String>(releaseSource.value);
    }
    if (factsUpdatedAt.present) {
      map['facts_updated_at'] = Variable<int>(factsUpdatedAt.value);
    }
    if (coverArtId.present) {
      map['cover_art_id'] = Variable<int>(coverArtId.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<int>(updatedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('AlbumsCompanion(')
          ..write('albumId: $albumId, ')
          ..write('title: $title, ')
          ..write('releaseYear: $releaseYear, ')
          ..write('releaseDate: $releaseDate, ')
          ..write('country: $country, ')
          ..write('kind: $kind, ')
          ..write('label: $label, ')
          ..write('about: $about, ')
          ..write('aboutSource: $aboutSource, ')
          ..write('aboutUpdatedAt: $aboutUpdatedAt, ')
          ..write('releaseSource: $releaseSource, ')
          ..write('factsUpdatedAt: $factsUpdatedAt, ')
          ..write('coverArtId: $coverArtId, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class Songs extends Table with TableInfo<Songs, Song> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  Songs(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _videoIdMeta = const VerificationMeta(
    'videoId',
  );
  late final GeneratedColumn<String> videoId = GeneratedColumn<String>(
    'video_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'PRIMARY KEY',
  );
  static const VerificationMeta _titleMeta = const VerificationMeta('title');
  late final GeneratedColumn<String> title = GeneratedColumn<String>(
    'title',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _durationMsMeta = const VerificationMeta(
    'durationMs',
  );
  late final GeneratedColumn<int> durationMs = GeneratedColumn<int>(
    'duration_ms',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    $customConstraints: 'CHECK (duration_ms IS NULL OR duration_ms >= 0)',
  );
  static const VerificationMeta _releaseYearMeta = const VerificationMeta(
    'releaseYear',
  );
  late final GeneratedColumn<int> releaseYear = GeneratedColumn<int>(
    'release_year',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    $customConstraints: '',
  );
  static const VerificationMeta _releaseDateMeta = const VerificationMeta(
    'releaseDate',
  );
  late final GeneratedColumn<String> releaseDate = GeneratedColumn<String>(
    'release_date',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    $customConstraints: '',
  );
  static const VerificationMeta _playCountMeta = const VerificationMeta(
    'playCount',
  );
  late final GeneratedColumn<int> playCount = GeneratedColumn<int>(
    'play_count',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    $customConstraints: 'NOT NULL DEFAULT 0 CHECK (play_count >= 0)',
    defaultValue: const CustomExpression('0'),
  );
  static const VerificationMeta _remotePlayCountMeta = const VerificationMeta(
    'remotePlayCount',
  );
  late final GeneratedColumn<int> remotePlayCount = GeneratedColumn<int>(
    'remote_play_count',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    $customConstraints:
        'CHECK (remote_play_count IS NULL OR remote_play_count >= 0)',
  );
  static const VerificationMeta _remotePlayCountAtMeta = const VerificationMeta(
    'remotePlayCountAt',
  );
  late final GeneratedColumn<int> remotePlayCountAt = GeneratedColumn<int>(
    'remote_play_count_at',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    $customConstraints: '',
  );
  static const VerificationMeta _remoteLikeCountMeta = const VerificationMeta(
    'remoteLikeCount',
  );
  late final GeneratedColumn<int> remoteLikeCount = GeneratedColumn<int>(
    'remote_like_count',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    $customConstraints:
        'CHECK (remote_like_count IS NULL OR remote_like_count >= 0)',
  );
  static const VerificationMeta _remoteLikeCountAtMeta = const VerificationMeta(
    'remoteLikeCountAt',
  );
  late final GeneratedColumn<int> remoteLikeCountAt = GeneratedColumn<int>(
    'remote_like_count_at',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    $customConstraints: '',
  );
  static const VerificationMeta _ratingMeta = const VerificationMeta('rating');
  late final GeneratedColumn<String> rating = GeneratedColumn<String>(
    'rating',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    $customConstraints: 'NOT NULL DEFAULT \'unknown\' CHECK (rating IN (\'like\', \'dislike\', \'indifferent\', \'unknown\'))',
    defaultValue: const CustomExpression('\'unknown\''),
  );
  static const VerificationMeta _explicitMeta = const VerificationMeta(
    'explicit',
  );
  late final GeneratedColumn<int> explicit = GeneratedColumn<int>(
    'explicit',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    $customConstraints: 'NOT NULL DEFAULT 0 CHECK (explicit IN (0, 1))',
    defaultValue: const CustomExpression('0'),
  );
  static const VerificationMeta _coverArtIdMeta = const VerificationMeta(
    'coverArtId',
  );
  late final GeneratedColumn<int> coverArtId = GeneratedColumn<int>(
    'cover_art_id',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    $customConstraints: 'REFERENCES cover_art(cover_id) ON DELETE RESTRICT',
  );
  static const VerificationMeta _squareCoverArtIdMeta = const VerificationMeta(
    'squareCoverArtId',
  );
  late final GeneratedColumn<int> squareCoverArtId = GeneratedColumn<int>(
    'square_cover_art_id',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    $customConstraints: 'REFERENCES cover_art(cover_id) ON DELETE RESTRICT',
  );
  static const VerificationMeta _albumIdMeta = const VerificationMeta(
    'albumId',
  );
  late final GeneratedColumn<String> albumId = GeneratedColumn<String>(
    'album_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    $customConstraints:
        'REFERENCES albums(album_id) ON UPDATE CASCADE ON DELETE SET NULL',
  );
  static const VerificationMeta _enrichedAtMeta = const VerificationMeta(
    'enrichedAt',
  );
  late final GeneratedColumn<int> enrichedAt = GeneratedColumn<int>(
    'enriched_at',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    $customConstraints: '',
  );
  static const VerificationMeta _aboutMeta = const VerificationMeta('about');
  late final GeneratedColumn<String> about = GeneratedColumn<String>(
    'about',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    $customConstraints: '',
  );
  static const VerificationMeta _aboutSourceMeta = const VerificationMeta(
    'aboutSource',
  );
  late final GeneratedColumn<String> aboutSource = GeneratedColumn<String>(
    'about_source',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    $customConstraints: '',
  );
  static const VerificationMeta _aboutUpdatedAtMeta = const VerificationMeta(
    'aboutUpdatedAt',
  );
  late final GeneratedColumn<int> aboutUpdatedAt = GeneratedColumn<int>(
    'about_updated_at',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    $customConstraints: '',
  );
  static const VerificationMeta _releaseSourceMeta = const VerificationMeta(
    'releaseSource',
  );
  late final GeneratedColumn<String> releaseSource = GeneratedColumn<String>(
    'release_source',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    $customConstraints: '',
  );
  static const VerificationMeta _factsUpdatedAtMeta = const VerificationMeta(
    'factsUpdatedAt',
  );
  late final GeneratedColumn<int> factsUpdatedAt = GeneratedColumn<int>(
    'facts_updated_at',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    $customConstraints: '',
  );
  static const VerificationMeta _discNumberMeta = const VerificationMeta(
    'discNumber',
  );
  late final GeneratedColumn<int> discNumber = GeneratedColumn<int>(
    'disc_number',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    $customConstraints: 'NOT NULL DEFAULT 1 CHECK (disc_number > 0)',
    defaultValue: const CustomExpression('1'),
  );
  static const VerificationMeta _trackNumberMeta = const VerificationMeta(
    'trackNumber',
  );
  late final GeneratedColumn<int> trackNumber = GeneratedColumn<int>(
    'track_number',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    $customConstraints: 'CHECK (track_number IS NULL OR track_number > 0)',
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  late final GeneratedColumn<int> updatedAt = GeneratedColumn<int>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  @override
  List<GeneratedColumn> get $columns => [
    videoId,
    title,
    durationMs,
    releaseYear,
    releaseDate,
    playCount,
    remotePlayCount,
    remotePlayCountAt,
    remoteLikeCount,
    remoteLikeCountAt,
    rating,
    explicit,
    coverArtId,
    squareCoverArtId,
    albumId,
    enrichedAt,
    about,
    aboutSource,
    aboutUpdatedAt,
    releaseSource,
    factsUpdatedAt,
    discNumber,
    trackNumber,
    updatedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'songs';
  @override
  VerificationContext validateIntegrity(
    Insertable<Song> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('video_id')) {
      context.handle(
        _videoIdMeta,
        videoId.isAcceptableOrUnknown(data['video_id']!, _videoIdMeta),
      );
    } else if (isInserting) {
      context.missing(_videoIdMeta);
    }
    if (data.containsKey('title')) {
      context.handle(
        _titleMeta,
        title.isAcceptableOrUnknown(data['title']!, _titleMeta),
      );
    } else if (isInserting) {
      context.missing(_titleMeta);
    }
    if (data.containsKey('duration_ms')) {
      context.handle(
        _durationMsMeta,
        durationMs.isAcceptableOrUnknown(data['duration_ms']!, _durationMsMeta),
      );
    }
    if (data.containsKey('release_year')) {
      context.handle(
        _releaseYearMeta,
        releaseYear.isAcceptableOrUnknown(
          data['release_year']!,
          _releaseYearMeta,
        ),
      );
    }
    if (data.containsKey('release_date')) {
      context.handle(
        _releaseDateMeta,
        releaseDate.isAcceptableOrUnknown(
          data['release_date']!,
          _releaseDateMeta,
        ),
      );
    }
    if (data.containsKey('play_count')) {
      context.handle(
        _playCountMeta,
        playCount.isAcceptableOrUnknown(data['play_count']!, _playCountMeta),
      );
    }
    if (data.containsKey('remote_play_count')) {
      context.handle(
        _remotePlayCountMeta,
        remotePlayCount.isAcceptableOrUnknown(
          data['remote_play_count']!,
          _remotePlayCountMeta,
        ),
      );
    }
    if (data.containsKey('remote_play_count_at')) {
      context.handle(
        _remotePlayCountAtMeta,
        remotePlayCountAt.isAcceptableOrUnknown(
          data['remote_play_count_at']!,
          _remotePlayCountAtMeta,
        ),
      );
    }
    if (data.containsKey('remote_like_count')) {
      context.handle(
        _remoteLikeCountMeta,
        remoteLikeCount.isAcceptableOrUnknown(
          data['remote_like_count']!,
          _remoteLikeCountMeta,
        ),
      );
    }
    if (data.containsKey('remote_like_count_at')) {
      context.handle(
        _remoteLikeCountAtMeta,
        remoteLikeCountAt.isAcceptableOrUnknown(
          data['remote_like_count_at']!,
          _remoteLikeCountAtMeta,
        ),
      );
    }
    if (data.containsKey('rating')) {
      context.handle(
        _ratingMeta,
        rating.isAcceptableOrUnknown(data['rating']!, _ratingMeta),
      );
    }
    if (data.containsKey('explicit')) {
      context.handle(
        _explicitMeta,
        explicit.isAcceptableOrUnknown(data['explicit']!, _explicitMeta),
      );
    }
    if (data.containsKey('cover_art_id')) {
      context.handle(
        _coverArtIdMeta,
        coverArtId.isAcceptableOrUnknown(
          data['cover_art_id']!,
          _coverArtIdMeta,
        ),
      );
    }
    if (data.containsKey('square_cover_art_id')) {
      context.handle(
        _squareCoverArtIdMeta,
        squareCoverArtId.isAcceptableOrUnknown(
          data['square_cover_art_id']!,
          _squareCoverArtIdMeta,
        ),
      );
    }
    if (data.containsKey('album_id')) {
      context.handle(
        _albumIdMeta,
        albumId.isAcceptableOrUnknown(data['album_id']!, _albumIdMeta),
      );
    }
    if (data.containsKey('enriched_at')) {
      context.handle(
        _enrichedAtMeta,
        enrichedAt.isAcceptableOrUnknown(data['enriched_at']!, _enrichedAtMeta),
      );
    }
    if (data.containsKey('about')) {
      context.handle(
        _aboutMeta,
        about.isAcceptableOrUnknown(data['about']!, _aboutMeta),
      );
    }
    if (data.containsKey('about_source')) {
      context.handle(
        _aboutSourceMeta,
        aboutSource.isAcceptableOrUnknown(
          data['about_source']!,
          _aboutSourceMeta,
        ),
      );
    }
    if (data.containsKey('about_updated_at')) {
      context.handle(
        _aboutUpdatedAtMeta,
        aboutUpdatedAt.isAcceptableOrUnknown(
          data['about_updated_at']!,
          _aboutUpdatedAtMeta,
        ),
      );
    }
    if (data.containsKey('release_source')) {
      context.handle(
        _releaseSourceMeta,
        releaseSource.isAcceptableOrUnknown(
          data['release_source']!,
          _releaseSourceMeta,
        ),
      );
    }
    if (data.containsKey('facts_updated_at')) {
      context.handle(
        _factsUpdatedAtMeta,
        factsUpdatedAt.isAcceptableOrUnknown(
          data['facts_updated_at']!,
          _factsUpdatedAtMeta,
        ),
      );
    }
    if (data.containsKey('disc_number')) {
      context.handle(
        _discNumberMeta,
        discNumber.isAcceptableOrUnknown(data['disc_number']!, _discNumberMeta),
      );
    }
    if (data.containsKey('track_number')) {
      context.handle(
        _trackNumberMeta,
        trackNumber.isAcceptableOrUnknown(
          data['track_number']!,
          _trackNumberMeta,
        ),
      );
    }
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {videoId};
  @override
  List<Set<GeneratedColumn>> get uniqueKeys => [
    {albumId, discNumber, trackNumber},
  ];
  @override
  Song map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return Song(
      videoId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}video_id'],
      )!,
      title: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}title'],
      )!,
      durationMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}duration_ms'],
      ),
      releaseYear: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}release_year'],
      ),
      releaseDate: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}release_date'],
      ),
      playCount: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}play_count'],
      )!,
      remotePlayCount: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}remote_play_count'],
      ),
      remotePlayCountAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}remote_play_count_at'],
      ),
      remoteLikeCount: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}remote_like_count'],
      ),
      remoteLikeCountAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}remote_like_count_at'],
      ),
      rating: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}rating'],
      )!,
      explicit: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}explicit'],
      )!,
      coverArtId: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}cover_art_id'],
      ),
      squareCoverArtId: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}square_cover_art_id'],
      ),
      albumId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}album_id'],
      ),
      enrichedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}enriched_at'],
      ),
      about: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}about'],
      ),
      aboutSource: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}about_source'],
      ),
      aboutUpdatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}about_updated_at'],
      ),
      releaseSource: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}release_source'],
      ),
      factsUpdatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}facts_updated_at'],
      ),
      discNumber: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}disc_number'],
      )!,
      trackNumber: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}track_number'],
      ),
      updatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}updated_at'],
      )!,
    );
  }

  @override
  Songs createAlias(String alias) {
    return Songs(attachedDatabase, alias);
  }

  @override
  bool get isStrict => true;
  @override
  List<String> get customConstraints => const [
    'UNIQUE (album_id, disc_number, track_number)',
  ];
  @override
  bool get dontWriteConstraints => true;
}

class Song extends DataClass implements Insertable<Song> {
  final String videoId;
  final String title;
  final int? durationMs;
  final int? releaseYear;
  final String? releaseDate;
  final int playCount;
  final int? remotePlayCount;
  final int? remotePlayCountAt;
  final int? remoteLikeCount;
  final int? remoteLikeCountAt;
  final String rating;
  final int explicit;
  final int? coverArtId;
  final int? squareCoverArtId;
  final String? albumId;
  final int? enrichedAt;
  final String? about;
  final String? aboutSource;
  final int? aboutUpdatedAt;
  final String? releaseSource;
  final int? factsUpdatedAt;
  final int discNumber;
  final int? trackNumber;
  final int updatedAt;
  const Song({
    required this.videoId,
    required this.title,
    this.durationMs,
    this.releaseYear,
    this.releaseDate,
    required this.playCount,
    this.remotePlayCount,
    this.remotePlayCountAt,
    this.remoteLikeCount,
    this.remoteLikeCountAt,
    required this.rating,
    required this.explicit,
    this.coverArtId,
    this.squareCoverArtId,
    this.albumId,
    this.enrichedAt,
    this.about,
    this.aboutSource,
    this.aboutUpdatedAt,
    this.releaseSource,
    this.factsUpdatedAt,
    required this.discNumber,
    this.trackNumber,
    required this.updatedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['video_id'] = Variable<String>(videoId);
    map['title'] = Variable<String>(title);
    if (!nullToAbsent || durationMs != null) {
      map['duration_ms'] = Variable<int>(durationMs);
    }
    if (!nullToAbsent || releaseYear != null) {
      map['release_year'] = Variable<int>(releaseYear);
    }
    if (!nullToAbsent || releaseDate != null) {
      map['release_date'] = Variable<String>(releaseDate);
    }
    map['play_count'] = Variable<int>(playCount);
    if (!nullToAbsent || remotePlayCount != null) {
      map['remote_play_count'] = Variable<int>(remotePlayCount);
    }
    if (!nullToAbsent || remotePlayCountAt != null) {
      map['remote_play_count_at'] = Variable<int>(remotePlayCountAt);
    }
    if (!nullToAbsent || remoteLikeCount != null) {
      map['remote_like_count'] = Variable<int>(remoteLikeCount);
    }
    if (!nullToAbsent || remoteLikeCountAt != null) {
      map['remote_like_count_at'] = Variable<int>(remoteLikeCountAt);
    }
    map['rating'] = Variable<String>(rating);
    map['explicit'] = Variable<int>(explicit);
    if (!nullToAbsent || coverArtId != null) {
      map['cover_art_id'] = Variable<int>(coverArtId);
    }
    if (!nullToAbsent || squareCoverArtId != null) {
      map['square_cover_art_id'] = Variable<int>(squareCoverArtId);
    }
    if (!nullToAbsent || albumId != null) {
      map['album_id'] = Variable<String>(albumId);
    }
    if (!nullToAbsent || enrichedAt != null) {
      map['enriched_at'] = Variable<int>(enrichedAt);
    }
    if (!nullToAbsent || about != null) {
      map['about'] = Variable<String>(about);
    }
    if (!nullToAbsent || aboutSource != null) {
      map['about_source'] = Variable<String>(aboutSource);
    }
    if (!nullToAbsent || aboutUpdatedAt != null) {
      map['about_updated_at'] = Variable<int>(aboutUpdatedAt);
    }
    if (!nullToAbsent || releaseSource != null) {
      map['release_source'] = Variable<String>(releaseSource);
    }
    if (!nullToAbsent || factsUpdatedAt != null) {
      map['facts_updated_at'] = Variable<int>(factsUpdatedAt);
    }
    map['disc_number'] = Variable<int>(discNumber);
    if (!nullToAbsent || trackNumber != null) {
      map['track_number'] = Variable<int>(trackNumber);
    }
    map['updated_at'] = Variable<int>(updatedAt);
    return map;
  }

  SongsCompanion toCompanion(bool nullToAbsent) {
    return SongsCompanion(
      videoId: Value(videoId),
      title: Value(title),
      durationMs: durationMs == null && nullToAbsent
          ? const Value.absent()
          : Value(durationMs),
      releaseYear: releaseYear == null && nullToAbsent
          ? const Value.absent()
          : Value(releaseYear),
      releaseDate: releaseDate == null && nullToAbsent
          ? const Value.absent()
          : Value(releaseDate),
      playCount: Value(playCount),
      remotePlayCount: remotePlayCount == null && nullToAbsent
          ? const Value.absent()
          : Value(remotePlayCount),
      remotePlayCountAt: remotePlayCountAt == null && nullToAbsent
          ? const Value.absent()
          : Value(remotePlayCountAt),
      remoteLikeCount: remoteLikeCount == null && nullToAbsent
          ? const Value.absent()
          : Value(remoteLikeCount),
      remoteLikeCountAt: remoteLikeCountAt == null && nullToAbsent
          ? const Value.absent()
          : Value(remoteLikeCountAt),
      rating: Value(rating),
      explicit: Value(explicit),
      coverArtId: coverArtId == null && nullToAbsent
          ? const Value.absent()
          : Value(coverArtId),
      squareCoverArtId: squareCoverArtId == null && nullToAbsent
          ? const Value.absent()
          : Value(squareCoverArtId),
      albumId: albumId == null && nullToAbsent
          ? const Value.absent()
          : Value(albumId),
      enrichedAt: enrichedAt == null && nullToAbsent
          ? const Value.absent()
          : Value(enrichedAt),
      about: about == null && nullToAbsent
          ? const Value.absent()
          : Value(about),
      aboutSource: aboutSource == null && nullToAbsent
          ? const Value.absent()
          : Value(aboutSource),
      aboutUpdatedAt: aboutUpdatedAt == null && nullToAbsent
          ? const Value.absent()
          : Value(aboutUpdatedAt),
      releaseSource: releaseSource == null && nullToAbsent
          ? const Value.absent()
          : Value(releaseSource),
      factsUpdatedAt: factsUpdatedAt == null && nullToAbsent
          ? const Value.absent()
          : Value(factsUpdatedAt),
      discNumber: Value(discNumber),
      trackNumber: trackNumber == null && nullToAbsent
          ? const Value.absent()
          : Value(trackNumber),
      updatedAt: Value(updatedAt),
    );
  }

  factory Song.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return Song(
      videoId: serializer.fromJson<String>(json['video_id']),
      title: serializer.fromJson<String>(json['title']),
      durationMs: serializer.fromJson<int?>(json['duration_ms']),
      releaseYear: serializer.fromJson<int?>(json['release_year']),
      releaseDate: serializer.fromJson<String?>(json['release_date']),
      playCount: serializer.fromJson<int>(json['play_count']),
      remotePlayCount: serializer.fromJson<int?>(json['remote_play_count']),
      remotePlayCountAt: serializer.fromJson<int?>(
        json['remote_play_count_at'],
      ),
      remoteLikeCount: serializer.fromJson<int?>(json['remote_like_count']),
      remoteLikeCountAt: serializer.fromJson<int?>(
        json['remote_like_count_at'],
      ),
      rating: serializer.fromJson<String>(json['rating']),
      explicit: serializer.fromJson<int>(json['explicit']),
      coverArtId: serializer.fromJson<int?>(json['cover_art_id']),
      squareCoverArtId: serializer.fromJson<int?>(json['square_cover_art_id']),
      albumId: serializer.fromJson<String?>(json['album_id']),
      enrichedAt: serializer.fromJson<int?>(json['enriched_at']),
      about: serializer.fromJson<String?>(json['about']),
      aboutSource: serializer.fromJson<String?>(json['about_source']),
      aboutUpdatedAt: serializer.fromJson<int?>(json['about_updated_at']),
      releaseSource: serializer.fromJson<String?>(json['release_source']),
      factsUpdatedAt: serializer.fromJson<int?>(json['facts_updated_at']),
      discNumber: serializer.fromJson<int>(json['disc_number']),
      trackNumber: serializer.fromJson<int?>(json['track_number']),
      updatedAt: serializer.fromJson<int>(json['updated_at']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'video_id': serializer.toJson<String>(videoId),
      'title': serializer.toJson<String>(title),
      'duration_ms': serializer.toJson<int?>(durationMs),
      'release_year': serializer.toJson<int?>(releaseYear),
      'release_date': serializer.toJson<String?>(releaseDate),
      'play_count': serializer.toJson<int>(playCount),
      'remote_play_count': serializer.toJson<int?>(remotePlayCount),
      'remote_play_count_at': serializer.toJson<int?>(remotePlayCountAt),
      'remote_like_count': serializer.toJson<int?>(remoteLikeCount),
      'remote_like_count_at': serializer.toJson<int?>(remoteLikeCountAt),
      'rating': serializer.toJson<String>(rating),
      'explicit': serializer.toJson<int>(explicit),
      'cover_art_id': serializer.toJson<int?>(coverArtId),
      'square_cover_art_id': serializer.toJson<int?>(squareCoverArtId),
      'album_id': serializer.toJson<String?>(albumId),
      'enriched_at': serializer.toJson<int?>(enrichedAt),
      'about': serializer.toJson<String?>(about),
      'about_source': serializer.toJson<String?>(aboutSource),
      'about_updated_at': serializer.toJson<int?>(aboutUpdatedAt),
      'release_source': serializer.toJson<String?>(releaseSource),
      'facts_updated_at': serializer.toJson<int?>(factsUpdatedAt),
      'disc_number': serializer.toJson<int>(discNumber),
      'track_number': serializer.toJson<int?>(trackNumber),
      'updated_at': serializer.toJson<int>(updatedAt),
    };
  }

  Song copyWith({
    String? videoId,
    String? title,
    Value<int?> durationMs = const Value.absent(),
    Value<int?> releaseYear = const Value.absent(),
    Value<String?> releaseDate = const Value.absent(),
    int? playCount,
    Value<int?> remotePlayCount = const Value.absent(),
    Value<int?> remotePlayCountAt = const Value.absent(),
    Value<int?> remoteLikeCount = const Value.absent(),
    Value<int?> remoteLikeCountAt = const Value.absent(),
    String? rating,
    int? explicit,
    Value<int?> coverArtId = const Value.absent(),
    Value<int?> squareCoverArtId = const Value.absent(),
    Value<String?> albumId = const Value.absent(),
    Value<int?> enrichedAt = const Value.absent(),
    Value<String?> about = const Value.absent(),
    Value<String?> aboutSource = const Value.absent(),
    Value<int?> aboutUpdatedAt = const Value.absent(),
    Value<String?> releaseSource = const Value.absent(),
    Value<int?> factsUpdatedAt = const Value.absent(),
    int? discNumber,
    Value<int?> trackNumber = const Value.absent(),
    int? updatedAt,
  }) => Song(
    videoId: videoId ?? this.videoId,
    title: title ?? this.title,
    durationMs: durationMs.present ? durationMs.value : this.durationMs,
    releaseYear: releaseYear.present ? releaseYear.value : this.releaseYear,
    releaseDate: releaseDate.present ? releaseDate.value : this.releaseDate,
    playCount: playCount ?? this.playCount,
    remotePlayCount: remotePlayCount.present
        ? remotePlayCount.value
        : this.remotePlayCount,
    remotePlayCountAt: remotePlayCountAt.present
        ? remotePlayCountAt.value
        : this.remotePlayCountAt,
    remoteLikeCount: remoteLikeCount.present
        ? remoteLikeCount.value
        : this.remoteLikeCount,
    remoteLikeCountAt: remoteLikeCountAt.present
        ? remoteLikeCountAt.value
        : this.remoteLikeCountAt,
    rating: rating ?? this.rating,
    explicit: explicit ?? this.explicit,
    coverArtId: coverArtId.present ? coverArtId.value : this.coverArtId,
    squareCoverArtId: squareCoverArtId.present
        ? squareCoverArtId.value
        : this.squareCoverArtId,
    albumId: albumId.present ? albumId.value : this.albumId,
    enrichedAt: enrichedAt.present ? enrichedAt.value : this.enrichedAt,
    about: about.present ? about.value : this.about,
    aboutSource: aboutSource.present ? aboutSource.value : this.aboutSource,
    aboutUpdatedAt: aboutUpdatedAt.present
        ? aboutUpdatedAt.value
        : this.aboutUpdatedAt,
    releaseSource: releaseSource.present
        ? releaseSource.value
        : this.releaseSource,
    factsUpdatedAt: factsUpdatedAt.present
        ? factsUpdatedAt.value
        : this.factsUpdatedAt,
    discNumber: discNumber ?? this.discNumber,
    trackNumber: trackNumber.present ? trackNumber.value : this.trackNumber,
    updatedAt: updatedAt ?? this.updatedAt,
  );
  Song copyWithCompanion(SongsCompanion data) {
    return Song(
      videoId: data.videoId.present ? data.videoId.value : this.videoId,
      title: data.title.present ? data.title.value : this.title,
      durationMs: data.durationMs.present
          ? data.durationMs.value
          : this.durationMs,
      releaseYear: data.releaseYear.present
          ? data.releaseYear.value
          : this.releaseYear,
      releaseDate: data.releaseDate.present
          ? data.releaseDate.value
          : this.releaseDate,
      playCount: data.playCount.present ? data.playCount.value : this.playCount,
      remotePlayCount: data.remotePlayCount.present
          ? data.remotePlayCount.value
          : this.remotePlayCount,
      remotePlayCountAt: data.remotePlayCountAt.present
          ? data.remotePlayCountAt.value
          : this.remotePlayCountAt,
      remoteLikeCount: data.remoteLikeCount.present
          ? data.remoteLikeCount.value
          : this.remoteLikeCount,
      remoteLikeCountAt: data.remoteLikeCountAt.present
          ? data.remoteLikeCountAt.value
          : this.remoteLikeCountAt,
      rating: data.rating.present ? data.rating.value : this.rating,
      explicit: data.explicit.present ? data.explicit.value : this.explicit,
      coverArtId: data.coverArtId.present
          ? data.coverArtId.value
          : this.coverArtId,
      squareCoverArtId: data.squareCoverArtId.present
          ? data.squareCoverArtId.value
          : this.squareCoverArtId,
      albumId: data.albumId.present ? data.albumId.value : this.albumId,
      enrichedAt: data.enrichedAt.present
          ? data.enrichedAt.value
          : this.enrichedAt,
      about: data.about.present ? data.about.value : this.about,
      aboutSource: data.aboutSource.present
          ? data.aboutSource.value
          : this.aboutSource,
      aboutUpdatedAt: data.aboutUpdatedAt.present
          ? data.aboutUpdatedAt.value
          : this.aboutUpdatedAt,
      releaseSource: data.releaseSource.present
          ? data.releaseSource.value
          : this.releaseSource,
      factsUpdatedAt: data.factsUpdatedAt.present
          ? data.factsUpdatedAt.value
          : this.factsUpdatedAt,
      discNumber: data.discNumber.present
          ? data.discNumber.value
          : this.discNumber,
      trackNumber: data.trackNumber.present
          ? data.trackNumber.value
          : this.trackNumber,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('Song(')
          ..write('videoId: $videoId, ')
          ..write('title: $title, ')
          ..write('durationMs: $durationMs, ')
          ..write('releaseYear: $releaseYear, ')
          ..write('releaseDate: $releaseDate, ')
          ..write('playCount: $playCount, ')
          ..write('remotePlayCount: $remotePlayCount, ')
          ..write('remotePlayCountAt: $remotePlayCountAt, ')
          ..write('remoteLikeCount: $remoteLikeCount, ')
          ..write('remoteLikeCountAt: $remoteLikeCountAt, ')
          ..write('rating: $rating, ')
          ..write('explicit: $explicit, ')
          ..write('coverArtId: $coverArtId, ')
          ..write('squareCoverArtId: $squareCoverArtId, ')
          ..write('albumId: $albumId, ')
          ..write('enrichedAt: $enrichedAt, ')
          ..write('about: $about, ')
          ..write('aboutSource: $aboutSource, ')
          ..write('aboutUpdatedAt: $aboutUpdatedAt, ')
          ..write('releaseSource: $releaseSource, ')
          ..write('factsUpdatedAt: $factsUpdatedAt, ')
          ..write('discNumber: $discNumber, ')
          ..write('trackNumber: $trackNumber, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hashAll([
    videoId,
    title,
    durationMs,
    releaseYear,
    releaseDate,
    playCount,
    remotePlayCount,
    remotePlayCountAt,
    remoteLikeCount,
    remoteLikeCountAt,
    rating,
    explicit,
    coverArtId,
    squareCoverArtId,
    albumId,
    enrichedAt,
    about,
    aboutSource,
    aboutUpdatedAt,
    releaseSource,
    factsUpdatedAt,
    discNumber,
    trackNumber,
    updatedAt,
  ]);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is Song &&
          other.videoId == this.videoId &&
          other.title == this.title &&
          other.durationMs == this.durationMs &&
          other.releaseYear == this.releaseYear &&
          other.releaseDate == this.releaseDate &&
          other.playCount == this.playCount &&
          other.remotePlayCount == this.remotePlayCount &&
          other.remotePlayCountAt == this.remotePlayCountAt &&
          other.remoteLikeCount == this.remoteLikeCount &&
          other.remoteLikeCountAt == this.remoteLikeCountAt &&
          other.rating == this.rating &&
          other.explicit == this.explicit &&
          other.coverArtId == this.coverArtId &&
          other.squareCoverArtId == this.squareCoverArtId &&
          other.albumId == this.albumId &&
          other.enrichedAt == this.enrichedAt &&
          other.about == this.about &&
          other.aboutSource == this.aboutSource &&
          other.aboutUpdatedAt == this.aboutUpdatedAt &&
          other.releaseSource == this.releaseSource &&
          other.factsUpdatedAt == this.factsUpdatedAt &&
          other.discNumber == this.discNumber &&
          other.trackNumber == this.trackNumber &&
          other.updatedAt == this.updatedAt);
}

class SongsCompanion extends UpdateCompanion<Song> {
  final Value<String> videoId;
  final Value<String> title;
  final Value<int?> durationMs;
  final Value<int?> releaseYear;
  final Value<String?> releaseDate;
  final Value<int> playCount;
  final Value<int?> remotePlayCount;
  final Value<int?> remotePlayCountAt;
  final Value<int?> remoteLikeCount;
  final Value<int?> remoteLikeCountAt;
  final Value<String> rating;
  final Value<int> explicit;
  final Value<int?> coverArtId;
  final Value<int?> squareCoverArtId;
  final Value<String?> albumId;
  final Value<int?> enrichedAt;
  final Value<String?> about;
  final Value<String?> aboutSource;
  final Value<int?> aboutUpdatedAt;
  final Value<String?> releaseSource;
  final Value<int?> factsUpdatedAt;
  final Value<int> discNumber;
  final Value<int?> trackNumber;
  final Value<int> updatedAt;
  final Value<int> rowid;
  const SongsCompanion({
    this.videoId = const Value.absent(),
    this.title = const Value.absent(),
    this.durationMs = const Value.absent(),
    this.releaseYear = const Value.absent(),
    this.releaseDate = const Value.absent(),
    this.playCount = const Value.absent(),
    this.remotePlayCount = const Value.absent(),
    this.remotePlayCountAt = const Value.absent(),
    this.remoteLikeCount = const Value.absent(),
    this.remoteLikeCountAt = const Value.absent(),
    this.rating = const Value.absent(),
    this.explicit = const Value.absent(),
    this.coverArtId = const Value.absent(),
    this.squareCoverArtId = const Value.absent(),
    this.albumId = const Value.absent(),
    this.enrichedAt = const Value.absent(),
    this.about = const Value.absent(),
    this.aboutSource = const Value.absent(),
    this.aboutUpdatedAt = const Value.absent(),
    this.releaseSource = const Value.absent(),
    this.factsUpdatedAt = const Value.absent(),
    this.discNumber = const Value.absent(),
    this.trackNumber = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  SongsCompanion.insert({
    required String videoId,
    required String title,
    this.durationMs = const Value.absent(),
    this.releaseYear = const Value.absent(),
    this.releaseDate = const Value.absent(),
    this.playCount = const Value.absent(),
    this.remotePlayCount = const Value.absent(),
    this.remotePlayCountAt = const Value.absent(),
    this.remoteLikeCount = const Value.absent(),
    this.remoteLikeCountAt = const Value.absent(),
    this.rating = const Value.absent(),
    this.explicit = const Value.absent(),
    this.coverArtId = const Value.absent(),
    this.squareCoverArtId = const Value.absent(),
    this.albumId = const Value.absent(),
    this.enrichedAt = const Value.absent(),
    this.about = const Value.absent(),
    this.aboutSource = const Value.absent(),
    this.aboutUpdatedAt = const Value.absent(),
    this.releaseSource = const Value.absent(),
    this.factsUpdatedAt = const Value.absent(),
    this.discNumber = const Value.absent(),
    this.trackNumber = const Value.absent(),
    required int updatedAt,
    this.rowid = const Value.absent(),
  }) : videoId = Value(videoId),
       title = Value(title),
       updatedAt = Value(updatedAt);
  static Insertable<Song> custom({
    Expression<String>? videoId,
    Expression<String>? title,
    Expression<int>? durationMs,
    Expression<int>? releaseYear,
    Expression<String>? releaseDate,
    Expression<int>? playCount,
    Expression<int>? remotePlayCount,
    Expression<int>? remotePlayCountAt,
    Expression<int>? remoteLikeCount,
    Expression<int>? remoteLikeCountAt,
    Expression<String>? rating,
    Expression<int>? explicit,
    Expression<int>? coverArtId,
    Expression<int>? squareCoverArtId,
    Expression<String>? albumId,
    Expression<int>? enrichedAt,
    Expression<String>? about,
    Expression<String>? aboutSource,
    Expression<int>? aboutUpdatedAt,
    Expression<String>? releaseSource,
    Expression<int>? factsUpdatedAt,
    Expression<int>? discNumber,
    Expression<int>? trackNumber,
    Expression<int>? updatedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (videoId != null) 'video_id': videoId,
      if (title != null) 'title': title,
      if (durationMs != null) 'duration_ms': durationMs,
      if (releaseYear != null) 'release_year': releaseYear,
      if (releaseDate != null) 'release_date': releaseDate,
      if (playCount != null) 'play_count': playCount,
      if (remotePlayCount != null) 'remote_play_count': remotePlayCount,
      if (remotePlayCountAt != null) 'remote_play_count_at': remotePlayCountAt,
      if (remoteLikeCount != null) 'remote_like_count': remoteLikeCount,
      if (remoteLikeCountAt != null) 'remote_like_count_at': remoteLikeCountAt,
      if (rating != null) 'rating': rating,
      if (explicit != null) 'explicit': explicit,
      if (coverArtId != null) 'cover_art_id': coverArtId,
      if (squareCoverArtId != null) 'square_cover_art_id': squareCoverArtId,
      if (albumId != null) 'album_id': albumId,
      if (enrichedAt != null) 'enriched_at': enrichedAt,
      if (about != null) 'about': about,
      if (aboutSource != null) 'about_source': aboutSource,
      if (aboutUpdatedAt != null) 'about_updated_at': aboutUpdatedAt,
      if (releaseSource != null) 'release_source': releaseSource,
      if (factsUpdatedAt != null) 'facts_updated_at': factsUpdatedAt,
      if (discNumber != null) 'disc_number': discNumber,
      if (trackNumber != null) 'track_number': trackNumber,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  SongsCompanion copyWith({
    Value<String>? videoId,
    Value<String>? title,
    Value<int?>? durationMs,
    Value<int?>? releaseYear,
    Value<String?>? releaseDate,
    Value<int>? playCount,
    Value<int?>? remotePlayCount,
    Value<int?>? remotePlayCountAt,
    Value<int?>? remoteLikeCount,
    Value<int?>? remoteLikeCountAt,
    Value<String>? rating,
    Value<int>? explicit,
    Value<int?>? coverArtId,
    Value<int?>? squareCoverArtId,
    Value<String?>? albumId,
    Value<int?>? enrichedAt,
    Value<String?>? about,
    Value<String?>? aboutSource,
    Value<int?>? aboutUpdatedAt,
    Value<String?>? releaseSource,
    Value<int?>? factsUpdatedAt,
    Value<int>? discNumber,
    Value<int?>? trackNumber,
    Value<int>? updatedAt,
    Value<int>? rowid,
  }) {
    return SongsCompanion(
      videoId: videoId ?? this.videoId,
      title: title ?? this.title,
      durationMs: durationMs ?? this.durationMs,
      releaseYear: releaseYear ?? this.releaseYear,
      releaseDate: releaseDate ?? this.releaseDate,
      playCount: playCount ?? this.playCount,
      remotePlayCount: remotePlayCount ?? this.remotePlayCount,
      remotePlayCountAt: remotePlayCountAt ?? this.remotePlayCountAt,
      remoteLikeCount: remoteLikeCount ?? this.remoteLikeCount,
      remoteLikeCountAt: remoteLikeCountAt ?? this.remoteLikeCountAt,
      rating: rating ?? this.rating,
      explicit: explicit ?? this.explicit,
      coverArtId: coverArtId ?? this.coverArtId,
      squareCoverArtId: squareCoverArtId ?? this.squareCoverArtId,
      albumId: albumId ?? this.albumId,
      enrichedAt: enrichedAt ?? this.enrichedAt,
      about: about ?? this.about,
      aboutSource: aboutSource ?? this.aboutSource,
      aboutUpdatedAt: aboutUpdatedAt ?? this.aboutUpdatedAt,
      releaseSource: releaseSource ?? this.releaseSource,
      factsUpdatedAt: factsUpdatedAt ?? this.factsUpdatedAt,
      discNumber: discNumber ?? this.discNumber,
      trackNumber: trackNumber ?? this.trackNumber,
      updatedAt: updatedAt ?? this.updatedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (videoId.present) {
      map['video_id'] = Variable<String>(videoId.value);
    }
    if (title.present) {
      map['title'] = Variable<String>(title.value);
    }
    if (durationMs.present) {
      map['duration_ms'] = Variable<int>(durationMs.value);
    }
    if (releaseYear.present) {
      map['release_year'] = Variable<int>(releaseYear.value);
    }
    if (releaseDate.present) {
      map['release_date'] = Variable<String>(releaseDate.value);
    }
    if (playCount.present) {
      map['play_count'] = Variable<int>(playCount.value);
    }
    if (remotePlayCount.present) {
      map['remote_play_count'] = Variable<int>(remotePlayCount.value);
    }
    if (remotePlayCountAt.present) {
      map['remote_play_count_at'] = Variable<int>(remotePlayCountAt.value);
    }
    if (remoteLikeCount.present) {
      map['remote_like_count'] = Variable<int>(remoteLikeCount.value);
    }
    if (remoteLikeCountAt.present) {
      map['remote_like_count_at'] = Variable<int>(remoteLikeCountAt.value);
    }
    if (rating.present) {
      map['rating'] = Variable<String>(rating.value);
    }
    if (explicit.present) {
      map['explicit'] = Variable<int>(explicit.value);
    }
    if (coverArtId.present) {
      map['cover_art_id'] = Variable<int>(coverArtId.value);
    }
    if (squareCoverArtId.present) {
      map['square_cover_art_id'] = Variable<int>(squareCoverArtId.value);
    }
    if (albumId.present) {
      map['album_id'] = Variable<String>(albumId.value);
    }
    if (enrichedAt.present) {
      map['enriched_at'] = Variable<int>(enrichedAt.value);
    }
    if (about.present) {
      map['about'] = Variable<String>(about.value);
    }
    if (aboutSource.present) {
      map['about_source'] = Variable<String>(aboutSource.value);
    }
    if (aboutUpdatedAt.present) {
      map['about_updated_at'] = Variable<int>(aboutUpdatedAt.value);
    }
    if (releaseSource.present) {
      map['release_source'] = Variable<String>(releaseSource.value);
    }
    if (factsUpdatedAt.present) {
      map['facts_updated_at'] = Variable<int>(factsUpdatedAt.value);
    }
    if (discNumber.present) {
      map['disc_number'] = Variable<int>(discNumber.value);
    }
    if (trackNumber.present) {
      map['track_number'] = Variable<int>(trackNumber.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<int>(updatedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('SongsCompanion(')
          ..write('videoId: $videoId, ')
          ..write('title: $title, ')
          ..write('durationMs: $durationMs, ')
          ..write('releaseYear: $releaseYear, ')
          ..write('releaseDate: $releaseDate, ')
          ..write('playCount: $playCount, ')
          ..write('remotePlayCount: $remotePlayCount, ')
          ..write('remotePlayCountAt: $remotePlayCountAt, ')
          ..write('remoteLikeCount: $remoteLikeCount, ')
          ..write('remoteLikeCountAt: $remoteLikeCountAt, ')
          ..write('rating: $rating, ')
          ..write('explicit: $explicit, ')
          ..write('coverArtId: $coverArtId, ')
          ..write('squareCoverArtId: $squareCoverArtId, ')
          ..write('albumId: $albumId, ')
          ..write('enrichedAt: $enrichedAt, ')
          ..write('about: $about, ')
          ..write('aboutSource: $aboutSource, ')
          ..write('aboutUpdatedAt: $aboutUpdatedAt, ')
          ..write('releaseSource: $releaseSource, ')
          ..write('factsUpdatedAt: $factsUpdatedAt, ')
          ..write('discNumber: $discNumber, ')
          ..write('trackNumber: $trackNumber, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class SongArtists extends Table with TableInfo<SongArtists, SongArtist> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  SongArtists(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _videoIdMeta = const VerificationMeta(
    'videoId',
  );
  late final GeneratedColumn<String> videoId = GeneratedColumn<String>(
    'video_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL REFERENCES songs(video_id) ON DELETE CASCADE',
  );
  static const VerificationMeta _positionMeta = const VerificationMeta(
    'position',
  );
  late final GeneratedColumn<int> position = GeneratedColumn<int>(
    'position',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL CHECK (position >= 0)',
  );
  static const VerificationMeta _artistIdMeta = const VerificationMeta(
    'artistId',
  );
  late final GeneratedColumn<String> artistId = GeneratedColumn<String>(
    'artist_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL REFERENCES artists(artist_id) ON UPDATE CASCADE ON DELETE RESTRICT',
  );
  @override
  List<GeneratedColumn> get $columns => [videoId, position, artistId];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'song_artists';
  @override
  VerificationContext validateIntegrity(
    Insertable<SongArtist> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('video_id')) {
      context.handle(
        _videoIdMeta,
        videoId.isAcceptableOrUnknown(data['video_id']!, _videoIdMeta),
      );
    } else if (isInserting) {
      context.missing(_videoIdMeta);
    }
    if (data.containsKey('position')) {
      context.handle(
        _positionMeta,
        position.isAcceptableOrUnknown(data['position']!, _positionMeta),
      );
    } else if (isInserting) {
      context.missing(_positionMeta);
    }
    if (data.containsKey('artist_id')) {
      context.handle(
        _artistIdMeta,
        artistId.isAcceptableOrUnknown(data['artist_id']!, _artistIdMeta),
      );
    } else if (isInserting) {
      context.missing(_artistIdMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {videoId, position};
  @override
  List<Set<GeneratedColumn>> get uniqueKeys => [
    {videoId, artistId},
  ];
  @override
  SongArtist map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return SongArtist(
      videoId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}video_id'],
      )!,
      position: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}position'],
      )!,
      artistId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}artist_id'],
      )!,
    );
  }

  @override
  SongArtists createAlias(String alias) {
    return SongArtists(attachedDatabase, alias);
  }

  @override
  bool get isStrict => true;
  @override
  List<String> get customConstraints => const [
    'PRIMARY KEY (video_id, position)',
    'UNIQUE (video_id, artist_id)',
  ];
  @override
  bool get dontWriteConstraints => true;
}

class SongArtist extends DataClass implements Insertable<SongArtist> {
  final String videoId;
  final int position;
  final String artistId;
  const SongArtist({
    required this.videoId,
    required this.position,
    required this.artistId,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['video_id'] = Variable<String>(videoId);
    map['position'] = Variable<int>(position);
    map['artist_id'] = Variable<String>(artistId);
    return map;
  }

  SongArtistsCompanion toCompanion(bool nullToAbsent) {
    return SongArtistsCompanion(
      videoId: Value(videoId),
      position: Value(position),
      artistId: Value(artistId),
    );
  }

  factory SongArtist.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return SongArtist(
      videoId: serializer.fromJson<String>(json['video_id']),
      position: serializer.fromJson<int>(json['position']),
      artistId: serializer.fromJson<String>(json['artist_id']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'video_id': serializer.toJson<String>(videoId),
      'position': serializer.toJson<int>(position),
      'artist_id': serializer.toJson<String>(artistId),
    };
  }

  SongArtist copyWith({String? videoId, int? position, String? artistId}) =>
      SongArtist(
        videoId: videoId ?? this.videoId,
        position: position ?? this.position,
        artistId: artistId ?? this.artistId,
      );
  SongArtist copyWithCompanion(SongArtistsCompanion data) {
    return SongArtist(
      videoId: data.videoId.present ? data.videoId.value : this.videoId,
      position: data.position.present ? data.position.value : this.position,
      artistId: data.artistId.present ? data.artistId.value : this.artistId,
    );
  }

  @override
  String toString() {
    return (StringBuffer('SongArtist(')
          ..write('videoId: $videoId, ')
          ..write('position: $position, ')
          ..write('artistId: $artistId')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(videoId, position, artistId);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SongArtist &&
          other.videoId == this.videoId &&
          other.position == this.position &&
          other.artistId == this.artistId);
}

class SongArtistsCompanion extends UpdateCompanion<SongArtist> {
  final Value<String> videoId;
  final Value<int> position;
  final Value<String> artistId;
  final Value<int> rowid;
  const SongArtistsCompanion({
    this.videoId = const Value.absent(),
    this.position = const Value.absent(),
    this.artistId = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  SongArtistsCompanion.insert({
    required String videoId,
    required int position,
    required String artistId,
    this.rowid = const Value.absent(),
  }) : videoId = Value(videoId),
       position = Value(position),
       artistId = Value(artistId);
  static Insertable<SongArtist> custom({
    Expression<String>? videoId,
    Expression<int>? position,
    Expression<String>? artistId,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (videoId != null) 'video_id': videoId,
      if (position != null) 'position': position,
      if (artistId != null) 'artist_id': artistId,
      if (rowid != null) 'rowid': rowid,
    });
  }

  SongArtistsCompanion copyWith({
    Value<String>? videoId,
    Value<int>? position,
    Value<String>? artistId,
    Value<int>? rowid,
  }) {
    return SongArtistsCompanion(
      videoId: videoId ?? this.videoId,
      position: position ?? this.position,
      artistId: artistId ?? this.artistId,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (videoId.present) {
      map['video_id'] = Variable<String>(videoId.value);
    }
    if (position.present) {
      map['position'] = Variable<int>(position.value);
    }
    if (artistId.present) {
      map['artist_id'] = Variable<String>(artistId.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('SongArtistsCompanion(')
          ..write('videoId: $videoId, ')
          ..write('position: $position, ')
          ..write('artistId: $artistId, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class AlbumArtists extends Table with TableInfo<AlbumArtists, AlbumArtist> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  AlbumArtists(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _albumIdMeta = const VerificationMeta(
    'albumId',
  );
  late final GeneratedColumn<String> albumId = GeneratedColumn<String>(
    'album_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL REFERENCES albums(album_id) ON UPDATE CASCADE ON DELETE CASCADE',
  );
  static const VerificationMeta _positionMeta = const VerificationMeta(
    'position',
  );
  late final GeneratedColumn<int> position = GeneratedColumn<int>(
    'position',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL CHECK (position >= 0)',
  );
  static const VerificationMeta _artistIdMeta = const VerificationMeta(
    'artistId',
  );
  late final GeneratedColumn<String> artistId = GeneratedColumn<String>(
    'artist_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL REFERENCES artists(artist_id) ON UPDATE CASCADE ON DELETE RESTRICT',
  );
  @override
  List<GeneratedColumn> get $columns => [albumId, position, artistId];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'album_artists';
  @override
  VerificationContext validateIntegrity(
    Insertable<AlbumArtist> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('album_id')) {
      context.handle(
        _albumIdMeta,
        albumId.isAcceptableOrUnknown(data['album_id']!, _albumIdMeta),
      );
    } else if (isInserting) {
      context.missing(_albumIdMeta);
    }
    if (data.containsKey('position')) {
      context.handle(
        _positionMeta,
        position.isAcceptableOrUnknown(data['position']!, _positionMeta),
      );
    } else if (isInserting) {
      context.missing(_positionMeta);
    }
    if (data.containsKey('artist_id')) {
      context.handle(
        _artistIdMeta,
        artistId.isAcceptableOrUnknown(data['artist_id']!, _artistIdMeta),
      );
    } else if (isInserting) {
      context.missing(_artistIdMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {albumId, position};
  @override
  List<Set<GeneratedColumn>> get uniqueKeys => [
    {albumId, artistId},
  ];
  @override
  AlbumArtist map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return AlbumArtist(
      albumId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}album_id'],
      )!,
      position: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}position'],
      )!,
      artistId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}artist_id'],
      )!,
    );
  }

  @override
  AlbumArtists createAlias(String alias) {
    return AlbumArtists(attachedDatabase, alias);
  }

  @override
  bool get isStrict => true;
  @override
  List<String> get customConstraints => const [
    'PRIMARY KEY (album_id, position)',
    'UNIQUE (album_id, artist_id)',
  ];
  @override
  bool get dontWriteConstraints => true;
}

class AlbumArtist extends DataClass implements Insertable<AlbumArtist> {
  final String albumId;
  final int position;
  final String artistId;
  const AlbumArtist({
    required this.albumId,
    required this.position,
    required this.artistId,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['album_id'] = Variable<String>(albumId);
    map['position'] = Variable<int>(position);
    map['artist_id'] = Variable<String>(artistId);
    return map;
  }

  AlbumArtistsCompanion toCompanion(bool nullToAbsent) {
    return AlbumArtistsCompanion(
      albumId: Value(albumId),
      position: Value(position),
      artistId: Value(artistId),
    );
  }

  factory AlbumArtist.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return AlbumArtist(
      albumId: serializer.fromJson<String>(json['album_id']),
      position: serializer.fromJson<int>(json['position']),
      artistId: serializer.fromJson<String>(json['artist_id']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'album_id': serializer.toJson<String>(albumId),
      'position': serializer.toJson<int>(position),
      'artist_id': serializer.toJson<String>(artistId),
    };
  }

  AlbumArtist copyWith({String? albumId, int? position, String? artistId}) =>
      AlbumArtist(
        albumId: albumId ?? this.albumId,
        position: position ?? this.position,
        artistId: artistId ?? this.artistId,
      );
  AlbumArtist copyWithCompanion(AlbumArtistsCompanion data) {
    return AlbumArtist(
      albumId: data.albumId.present ? data.albumId.value : this.albumId,
      position: data.position.present ? data.position.value : this.position,
      artistId: data.artistId.present ? data.artistId.value : this.artistId,
    );
  }

  @override
  String toString() {
    return (StringBuffer('AlbumArtist(')
          ..write('albumId: $albumId, ')
          ..write('position: $position, ')
          ..write('artistId: $artistId')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(albumId, position, artistId);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is AlbumArtist &&
          other.albumId == this.albumId &&
          other.position == this.position &&
          other.artistId == this.artistId);
}

class AlbumArtistsCompanion extends UpdateCompanion<AlbumArtist> {
  final Value<String> albumId;
  final Value<int> position;
  final Value<String> artistId;
  final Value<int> rowid;
  const AlbumArtistsCompanion({
    this.albumId = const Value.absent(),
    this.position = const Value.absent(),
    this.artistId = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  AlbumArtistsCompanion.insert({
    required String albumId,
    required int position,
    required String artistId,
    this.rowid = const Value.absent(),
  }) : albumId = Value(albumId),
       position = Value(position),
       artistId = Value(artistId);
  static Insertable<AlbumArtist> custom({
    Expression<String>? albumId,
    Expression<int>? position,
    Expression<String>? artistId,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (albumId != null) 'album_id': albumId,
      if (position != null) 'position': position,
      if (artistId != null) 'artist_id': artistId,
      if (rowid != null) 'rowid': rowid,
    });
  }

  AlbumArtistsCompanion copyWith({
    Value<String>? albumId,
    Value<int>? position,
    Value<String>? artistId,
    Value<int>? rowid,
  }) {
    return AlbumArtistsCompanion(
      albumId: albumId ?? this.albumId,
      position: position ?? this.position,
      artistId: artistId ?? this.artistId,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (albumId.present) {
      map['album_id'] = Variable<String>(albumId.value);
    }
    if (position.present) {
      map['position'] = Variable<int>(position.value);
    }
    if (artistId.present) {
      map['artist_id'] = Variable<String>(artistId.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('AlbumArtistsCompanion(')
          ..write('albumId: $albumId, ')
          ..write('position: $position, ')
          ..write('artistId: $artistId, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class Genres extends Table with TableInfo<Genres, Genre> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  Genres(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _genreIdMeta = const VerificationMeta(
    'genreId',
  );
  late final GeneratedColumn<String> genreId = GeneratedColumn<String>(
    'genre_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'PRIMARY KEY',
  );
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL COLLATE NOCASE UNIQUE',
  );
  @override
  List<GeneratedColumn> get $columns => [genreId, name];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'genres';
  @override
  VerificationContext validateIntegrity(
    Insertable<Genre> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('genre_id')) {
      context.handle(
        _genreIdMeta,
        genreId.isAcceptableOrUnknown(data['genre_id']!, _genreIdMeta),
      );
    } else if (isInserting) {
      context.missing(_genreIdMeta);
    }
    if (data.containsKey('name')) {
      context.handle(
        _nameMeta,
        name.isAcceptableOrUnknown(data['name']!, _nameMeta),
      );
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {genreId};
  @override
  Genre map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return Genre(
      genreId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}genre_id'],
      )!,
      name: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}name'],
      )!,
    );
  }

  @override
  Genres createAlias(String alias) {
    return Genres(attachedDatabase, alias);
  }

  @override
  bool get isStrict => true;
  @override
  bool get dontWriteConstraints => true;
}

class Genre extends DataClass implements Insertable<Genre> {
  final String genreId;
  final String name;
  const Genre({required this.genreId, required this.name});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['genre_id'] = Variable<String>(genreId);
    map['name'] = Variable<String>(name);
    return map;
  }

  GenresCompanion toCompanion(bool nullToAbsent) {
    return GenresCompanion(genreId: Value(genreId), name: Value(name));
  }

  factory Genre.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return Genre(
      genreId: serializer.fromJson<String>(json['genre_id']),
      name: serializer.fromJson<String>(json['name']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'genre_id': serializer.toJson<String>(genreId),
      'name': serializer.toJson<String>(name),
    };
  }

  Genre copyWith({String? genreId, String? name}) =>
      Genre(genreId: genreId ?? this.genreId, name: name ?? this.name);
  Genre copyWithCompanion(GenresCompanion data) {
    return Genre(
      genreId: data.genreId.present ? data.genreId.value : this.genreId,
      name: data.name.present ? data.name.value : this.name,
    );
  }

  @override
  String toString() {
    return (StringBuffer('Genre(')
          ..write('genreId: $genreId, ')
          ..write('name: $name')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(genreId, name);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is Genre &&
          other.genreId == this.genreId &&
          other.name == this.name);
}

class GenresCompanion extends UpdateCompanion<Genre> {
  final Value<String> genreId;
  final Value<String> name;
  final Value<int> rowid;
  const GenresCompanion({
    this.genreId = const Value.absent(),
    this.name = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  GenresCompanion.insert({
    required String genreId,
    required String name,
    this.rowid = const Value.absent(),
  }) : genreId = Value(genreId),
       name = Value(name);
  static Insertable<Genre> custom({
    Expression<String>? genreId,
    Expression<String>? name,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (genreId != null) 'genre_id': genreId,
      if (name != null) 'name': name,
      if (rowid != null) 'rowid': rowid,
    });
  }

  GenresCompanion copyWith({
    Value<String>? genreId,
    Value<String>? name,
    Value<int>? rowid,
  }) {
    return GenresCompanion(
      genreId: genreId ?? this.genreId,
      name: name ?? this.name,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (genreId.present) {
      map['genre_id'] = Variable<String>(genreId.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('GenresCompanion(')
          ..write('genreId: $genreId, ')
          ..write('name: $name, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class SongGenres extends Table with TableInfo<SongGenres, SongGenre> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  SongGenres(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _videoIdMeta = const VerificationMeta(
    'videoId',
  );
  late final GeneratedColumn<String> videoId = GeneratedColumn<String>(
    'video_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL REFERENCES songs(video_id) ON DELETE CASCADE',
  );
  static const VerificationMeta _genreIdMeta = const VerificationMeta(
    'genreId',
  );
  late final GeneratedColumn<String> genreId = GeneratedColumn<String>(
    'genre_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints:
        'NOT NULL REFERENCES genres(genre_id) ON DELETE RESTRICT',
  );
  static const VerificationMeta _positionMeta = const VerificationMeta(
    'position',
  );
  late final GeneratedColumn<int> position = GeneratedColumn<int>(
    'position',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL CHECK (position >= 0)',
  );
  @override
  List<GeneratedColumn> get $columns => [videoId, genreId, position];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'song_genres';
  @override
  VerificationContext validateIntegrity(
    Insertable<SongGenre> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('video_id')) {
      context.handle(
        _videoIdMeta,
        videoId.isAcceptableOrUnknown(data['video_id']!, _videoIdMeta),
      );
    } else if (isInserting) {
      context.missing(_videoIdMeta);
    }
    if (data.containsKey('genre_id')) {
      context.handle(
        _genreIdMeta,
        genreId.isAcceptableOrUnknown(data['genre_id']!, _genreIdMeta),
      );
    } else if (isInserting) {
      context.missing(_genreIdMeta);
    }
    if (data.containsKey('position')) {
      context.handle(
        _positionMeta,
        position.isAcceptableOrUnknown(data['position']!, _positionMeta),
      );
    } else if (isInserting) {
      context.missing(_positionMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {videoId, genreId};
  @override
  List<Set<GeneratedColumn>> get uniqueKeys => [
    {videoId, position},
  ];
  @override
  SongGenre map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return SongGenre(
      videoId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}video_id'],
      )!,
      genreId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}genre_id'],
      )!,
      position: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}position'],
      )!,
    );
  }

  @override
  SongGenres createAlias(String alias) {
    return SongGenres(attachedDatabase, alias);
  }

  @override
  bool get isStrict => true;
  @override
  List<String> get customConstraints => const [
    'PRIMARY KEY (video_id, genre_id)',
    'UNIQUE (video_id, position)',
  ];
  @override
  bool get dontWriteConstraints => true;
}

class SongGenre extends DataClass implements Insertable<SongGenre> {
  final String videoId;
  final String genreId;
  final int position;
  const SongGenre({
    required this.videoId,
    required this.genreId,
    required this.position,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['video_id'] = Variable<String>(videoId);
    map['genre_id'] = Variable<String>(genreId);
    map['position'] = Variable<int>(position);
    return map;
  }

  SongGenresCompanion toCompanion(bool nullToAbsent) {
    return SongGenresCompanion(
      videoId: Value(videoId),
      genreId: Value(genreId),
      position: Value(position),
    );
  }

  factory SongGenre.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return SongGenre(
      videoId: serializer.fromJson<String>(json['video_id']),
      genreId: serializer.fromJson<String>(json['genre_id']),
      position: serializer.fromJson<int>(json['position']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'video_id': serializer.toJson<String>(videoId),
      'genre_id': serializer.toJson<String>(genreId),
      'position': serializer.toJson<int>(position),
    };
  }

  SongGenre copyWith({String? videoId, String? genreId, int? position}) =>
      SongGenre(
        videoId: videoId ?? this.videoId,
        genreId: genreId ?? this.genreId,
        position: position ?? this.position,
      );
  SongGenre copyWithCompanion(SongGenresCompanion data) {
    return SongGenre(
      videoId: data.videoId.present ? data.videoId.value : this.videoId,
      genreId: data.genreId.present ? data.genreId.value : this.genreId,
      position: data.position.present ? data.position.value : this.position,
    );
  }

  @override
  String toString() {
    return (StringBuffer('SongGenre(')
          ..write('videoId: $videoId, ')
          ..write('genreId: $genreId, ')
          ..write('position: $position')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(videoId, genreId, position);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SongGenre &&
          other.videoId == this.videoId &&
          other.genreId == this.genreId &&
          other.position == this.position);
}

class SongGenresCompanion extends UpdateCompanion<SongGenre> {
  final Value<String> videoId;
  final Value<String> genreId;
  final Value<int> position;
  final Value<int> rowid;
  const SongGenresCompanion({
    this.videoId = const Value.absent(),
    this.genreId = const Value.absent(),
    this.position = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  SongGenresCompanion.insert({
    required String videoId,
    required String genreId,
    required int position,
    this.rowid = const Value.absent(),
  }) : videoId = Value(videoId),
       genreId = Value(genreId),
       position = Value(position);
  static Insertable<SongGenre> custom({
    Expression<String>? videoId,
    Expression<String>? genreId,
    Expression<int>? position,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (videoId != null) 'video_id': videoId,
      if (genreId != null) 'genre_id': genreId,
      if (position != null) 'position': position,
      if (rowid != null) 'rowid': rowid,
    });
  }

  SongGenresCompanion copyWith({
    Value<String>? videoId,
    Value<String>? genreId,
    Value<int>? position,
    Value<int>? rowid,
  }) {
    return SongGenresCompanion(
      videoId: videoId ?? this.videoId,
      genreId: genreId ?? this.genreId,
      position: position ?? this.position,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (videoId.present) {
      map['video_id'] = Variable<String>(videoId.value);
    }
    if (genreId.present) {
      map['genre_id'] = Variable<String>(genreId.value);
    }
    if (position.present) {
      map['position'] = Variable<int>(position.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('SongGenresCompanion(')
          ..write('videoId: $videoId, ')
          ..write('genreId: $genreId, ')
          ..write('position: $position, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class AlbumGenres extends Table with TableInfo<AlbumGenres, AlbumGenre> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  AlbumGenres(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _albumIdMeta = const VerificationMeta(
    'albumId',
  );
  late final GeneratedColumn<String> albumId = GeneratedColumn<String>(
    'album_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL REFERENCES albums(album_id) ON UPDATE CASCADE ON DELETE CASCADE',
  );
  static const VerificationMeta _genreIdMeta = const VerificationMeta(
    'genreId',
  );
  late final GeneratedColumn<String> genreId = GeneratedColumn<String>(
    'genre_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints:
        'NOT NULL REFERENCES genres(genre_id) ON DELETE RESTRICT',
  );
  static const VerificationMeta _positionMeta = const VerificationMeta(
    'position',
  );
  late final GeneratedColumn<int> position = GeneratedColumn<int>(
    'position',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL CHECK (position >= 0)',
  );
  @override
  List<GeneratedColumn> get $columns => [albumId, genreId, position];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'album_genres';
  @override
  VerificationContext validateIntegrity(
    Insertable<AlbumGenre> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('album_id')) {
      context.handle(
        _albumIdMeta,
        albumId.isAcceptableOrUnknown(data['album_id']!, _albumIdMeta),
      );
    } else if (isInserting) {
      context.missing(_albumIdMeta);
    }
    if (data.containsKey('genre_id')) {
      context.handle(
        _genreIdMeta,
        genreId.isAcceptableOrUnknown(data['genre_id']!, _genreIdMeta),
      );
    } else if (isInserting) {
      context.missing(_genreIdMeta);
    }
    if (data.containsKey('position')) {
      context.handle(
        _positionMeta,
        position.isAcceptableOrUnknown(data['position']!, _positionMeta),
      );
    } else if (isInserting) {
      context.missing(_positionMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {albumId, genreId};
  @override
  List<Set<GeneratedColumn>> get uniqueKeys => [
    {albumId, position},
  ];
  @override
  AlbumGenre map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return AlbumGenre(
      albumId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}album_id'],
      )!,
      genreId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}genre_id'],
      )!,
      position: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}position'],
      )!,
    );
  }

  @override
  AlbumGenres createAlias(String alias) {
    return AlbumGenres(attachedDatabase, alias);
  }

  @override
  bool get isStrict => true;
  @override
  List<String> get customConstraints => const [
    'PRIMARY KEY (album_id, genre_id)',
    'UNIQUE (album_id, position)',
  ];
  @override
  bool get dontWriteConstraints => true;
}

class AlbumGenre extends DataClass implements Insertable<AlbumGenre> {
  final String albumId;
  final String genreId;
  final int position;
  const AlbumGenre({
    required this.albumId,
    required this.genreId,
    required this.position,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['album_id'] = Variable<String>(albumId);
    map['genre_id'] = Variable<String>(genreId);
    map['position'] = Variable<int>(position);
    return map;
  }

  AlbumGenresCompanion toCompanion(bool nullToAbsent) {
    return AlbumGenresCompanion(
      albumId: Value(albumId),
      genreId: Value(genreId),
      position: Value(position),
    );
  }

  factory AlbumGenre.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return AlbumGenre(
      albumId: serializer.fromJson<String>(json['album_id']),
      genreId: serializer.fromJson<String>(json['genre_id']),
      position: serializer.fromJson<int>(json['position']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'album_id': serializer.toJson<String>(albumId),
      'genre_id': serializer.toJson<String>(genreId),
      'position': serializer.toJson<int>(position),
    };
  }

  AlbumGenre copyWith({String? albumId, String? genreId, int? position}) =>
      AlbumGenre(
        albumId: albumId ?? this.albumId,
        genreId: genreId ?? this.genreId,
        position: position ?? this.position,
      );
  AlbumGenre copyWithCompanion(AlbumGenresCompanion data) {
    return AlbumGenre(
      albumId: data.albumId.present ? data.albumId.value : this.albumId,
      genreId: data.genreId.present ? data.genreId.value : this.genreId,
      position: data.position.present ? data.position.value : this.position,
    );
  }

  @override
  String toString() {
    return (StringBuffer('AlbumGenre(')
          ..write('albumId: $albumId, ')
          ..write('genreId: $genreId, ')
          ..write('position: $position')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(albumId, genreId, position);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is AlbumGenre &&
          other.albumId == this.albumId &&
          other.genreId == this.genreId &&
          other.position == this.position);
}

class AlbumGenresCompanion extends UpdateCompanion<AlbumGenre> {
  final Value<String> albumId;
  final Value<String> genreId;
  final Value<int> position;
  final Value<int> rowid;
  const AlbumGenresCompanion({
    this.albumId = const Value.absent(),
    this.genreId = const Value.absent(),
    this.position = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  AlbumGenresCompanion.insert({
    required String albumId,
    required String genreId,
    required int position,
    this.rowid = const Value.absent(),
  }) : albumId = Value(albumId),
       genreId = Value(genreId),
       position = Value(position);
  static Insertable<AlbumGenre> custom({
    Expression<String>? albumId,
    Expression<String>? genreId,
    Expression<int>? position,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (albumId != null) 'album_id': albumId,
      if (genreId != null) 'genre_id': genreId,
      if (position != null) 'position': position,
      if (rowid != null) 'rowid': rowid,
    });
  }

  AlbumGenresCompanion copyWith({
    Value<String>? albumId,
    Value<String>? genreId,
    Value<int>? position,
    Value<int>? rowid,
  }) {
    return AlbumGenresCompanion(
      albumId: albumId ?? this.albumId,
      genreId: genreId ?? this.genreId,
      position: position ?? this.position,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (albumId.present) {
      map['album_id'] = Variable<String>(albumId.value);
    }
    if (genreId.present) {
      map['genre_id'] = Variable<String>(genreId.value);
    }
    if (position.present) {
      map['position'] = Variable<int>(position.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('AlbumGenresCompanion(')
          ..write('albumId: $albumId, ')
          ..write('genreId: $genreId, ')
          ..write('position: $position, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class ArtistLogos extends Table with TableInfo<ArtistLogos, ArtistLogo> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  ArtistLogos(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _artistKeyMeta = const VerificationMeta(
    'artistKey',
  );
  late final GeneratedColumn<String> artistKey = GeneratedColumn<String>(
    'artist_key',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'PRIMARY KEY',
  );
  static const VerificationMeta _fetchedAtMeta = const VerificationMeta(
    'fetchedAt',
  );
  late final GeneratedColumn<int> fetchedAt = GeneratedColumn<int>(
    'fetched_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  @override
  List<GeneratedColumn> get $columns => [artistKey, fetchedAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'artist_logos';
  @override
  VerificationContext validateIntegrity(
    Insertable<ArtistLogo> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('artist_key')) {
      context.handle(
        _artistKeyMeta,
        artistKey.isAcceptableOrUnknown(data['artist_key']!, _artistKeyMeta),
      );
    } else if (isInserting) {
      context.missing(_artistKeyMeta);
    }
    if (data.containsKey('fetched_at')) {
      context.handle(
        _fetchedAtMeta,
        fetchedAt.isAcceptableOrUnknown(data['fetched_at']!, _fetchedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_fetchedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {artistKey};
  @override
  ArtistLogo map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return ArtistLogo(
      artistKey: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}artist_key'],
      )!,
      fetchedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}fetched_at'],
      )!,
    );
  }

  @override
  ArtistLogos createAlias(String alias) {
    return ArtistLogos(attachedDatabase, alias);
  }

  @override
  bool get isStrict => true;
  @override
  bool get dontWriteConstraints => true;
}

class ArtistLogo extends DataClass implements Insertable<ArtistLogo> {
  final String artistKey;
  final int fetchedAt;
  const ArtistLogo({required this.artistKey, required this.fetchedAt});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['artist_key'] = Variable<String>(artistKey);
    map['fetched_at'] = Variable<int>(fetchedAt);
    return map;
  }

  ArtistLogosCompanion toCompanion(bool nullToAbsent) {
    return ArtistLogosCompanion(
      artistKey: Value(artistKey),
      fetchedAt: Value(fetchedAt),
    );
  }

  factory ArtistLogo.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return ArtistLogo(
      artistKey: serializer.fromJson<String>(json['artist_key']),
      fetchedAt: serializer.fromJson<int>(json['fetched_at']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'artist_key': serializer.toJson<String>(artistKey),
      'fetched_at': serializer.toJson<int>(fetchedAt),
    };
  }

  ArtistLogo copyWith({String? artistKey, int? fetchedAt}) => ArtistLogo(
    artistKey: artistKey ?? this.artistKey,
    fetchedAt: fetchedAt ?? this.fetchedAt,
  );
  ArtistLogo copyWithCompanion(ArtistLogosCompanion data) {
    return ArtistLogo(
      artistKey: data.artistKey.present ? data.artistKey.value : this.artistKey,
      fetchedAt: data.fetchedAt.present ? data.fetchedAt.value : this.fetchedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('ArtistLogo(')
          ..write('artistKey: $artistKey, ')
          ..write('fetchedAt: $fetchedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(artistKey, fetchedAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ArtistLogo &&
          other.artistKey == this.artistKey &&
          other.fetchedAt == this.fetchedAt);
}

class ArtistLogosCompanion extends UpdateCompanion<ArtistLogo> {
  final Value<String> artistKey;
  final Value<int> fetchedAt;
  final Value<int> rowid;
  const ArtistLogosCompanion({
    this.artistKey = const Value.absent(),
    this.fetchedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  ArtistLogosCompanion.insert({
    required String artistKey,
    required int fetchedAt,
    this.rowid = const Value.absent(),
  }) : artistKey = Value(artistKey),
       fetchedAt = Value(fetchedAt);
  static Insertable<ArtistLogo> custom({
    Expression<String>? artistKey,
    Expression<int>? fetchedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (artistKey != null) 'artist_key': artistKey,
      if (fetchedAt != null) 'fetched_at': fetchedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  ArtistLogosCompanion copyWith({
    Value<String>? artistKey,
    Value<int>? fetchedAt,
    Value<int>? rowid,
  }) {
    return ArtistLogosCompanion(
      artistKey: artistKey ?? this.artistKey,
      fetchedAt: fetchedAt ?? this.fetchedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (artistKey.present) {
      map['artist_key'] = Variable<String>(artistKey.value);
    }
    if (fetchedAt.present) {
      map['fetched_at'] = Variable<int>(fetchedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ArtistLogosCompanion(')
          ..write('artistKey: $artistKey, ')
          ..write('fetchedAt: $fetchedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class ArtistLogoUrls extends Table
    with TableInfo<ArtistLogoUrls, ArtistLogoUrl> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  ArtistLogoUrls(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _artistKeyMeta = const VerificationMeta(
    'artistKey',
  );
  late final GeneratedColumn<String> artistKey = GeneratedColumn<String>(
    'artist_key',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints:
        'NOT NULL REFERENCES artist_logos(artist_key) ON DELETE CASCADE',
  );
  static const VerificationMeta _positionMeta = const VerificationMeta(
    'position',
  );
  late final GeneratedColumn<int> position = GeneratedColumn<int>(
    'position',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL CHECK (position >= 0)',
  );
  static const VerificationMeta _urlMeta = const VerificationMeta('url');
  late final GeneratedColumn<String> url = GeneratedColumn<String>(
    'url',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _sourceMeta = const VerificationMeta('source');
  late final GeneratedColumn<String> source = GeneratedColumn<String>(
    'source',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  @override
  List<GeneratedColumn> get $columns => [artistKey, position, url, source];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'artist_logo_urls';
  @override
  VerificationContext validateIntegrity(
    Insertable<ArtistLogoUrl> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('artist_key')) {
      context.handle(
        _artistKeyMeta,
        artistKey.isAcceptableOrUnknown(data['artist_key']!, _artistKeyMeta),
      );
    } else if (isInserting) {
      context.missing(_artistKeyMeta);
    }
    if (data.containsKey('position')) {
      context.handle(
        _positionMeta,
        position.isAcceptableOrUnknown(data['position']!, _positionMeta),
      );
    } else if (isInserting) {
      context.missing(_positionMeta);
    }
    if (data.containsKey('url')) {
      context.handle(
        _urlMeta,
        url.isAcceptableOrUnknown(data['url']!, _urlMeta),
      );
    } else if (isInserting) {
      context.missing(_urlMeta);
    }
    if (data.containsKey('source')) {
      context.handle(
        _sourceMeta,
        source.isAcceptableOrUnknown(data['source']!, _sourceMeta),
      );
    } else if (isInserting) {
      context.missing(_sourceMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {artistKey, position};
  @override
  List<Set<GeneratedColumn>> get uniqueKeys => [
    {artistKey, url},
  ];
  @override
  ArtistLogoUrl map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return ArtistLogoUrl(
      artistKey: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}artist_key'],
      )!,
      position: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}position'],
      )!,
      url: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}url'],
      )!,
      source: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}source'],
      )!,
    );
  }

  @override
  ArtistLogoUrls createAlias(String alias) {
    return ArtistLogoUrls(attachedDatabase, alias);
  }

  @override
  bool get isStrict => true;
  @override
  List<String> get customConstraints => const [
    'PRIMARY KEY (artist_key, position)',
    'UNIQUE (artist_key, url)',
  ];
  @override
  bool get dontWriteConstraints => true;
}

class ArtistLogoUrl extends DataClass implements Insertable<ArtistLogoUrl> {
  final String artistKey;
  final int position;
  final String url;
  final String source;
  const ArtistLogoUrl({
    required this.artistKey,
    required this.position,
    required this.url,
    required this.source,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['artist_key'] = Variable<String>(artistKey);
    map['position'] = Variable<int>(position);
    map['url'] = Variable<String>(url);
    map['source'] = Variable<String>(source);
    return map;
  }

  ArtistLogoUrlsCompanion toCompanion(bool nullToAbsent) {
    return ArtistLogoUrlsCompanion(
      artistKey: Value(artistKey),
      position: Value(position),
      url: Value(url),
      source: Value(source),
    );
  }

  factory ArtistLogoUrl.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return ArtistLogoUrl(
      artistKey: serializer.fromJson<String>(json['artist_key']),
      position: serializer.fromJson<int>(json['position']),
      url: serializer.fromJson<String>(json['url']),
      source: serializer.fromJson<String>(json['source']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'artist_key': serializer.toJson<String>(artistKey),
      'position': serializer.toJson<int>(position),
      'url': serializer.toJson<String>(url),
      'source': serializer.toJson<String>(source),
    };
  }

  ArtistLogoUrl copyWith({
    String? artistKey,
    int? position,
    String? url,
    String? source,
  }) => ArtistLogoUrl(
    artistKey: artistKey ?? this.artistKey,
    position: position ?? this.position,
    url: url ?? this.url,
    source: source ?? this.source,
  );
  ArtistLogoUrl copyWithCompanion(ArtistLogoUrlsCompanion data) {
    return ArtistLogoUrl(
      artistKey: data.artistKey.present ? data.artistKey.value : this.artistKey,
      position: data.position.present ? data.position.value : this.position,
      url: data.url.present ? data.url.value : this.url,
      source: data.source.present ? data.source.value : this.source,
    );
  }

  @override
  String toString() {
    return (StringBuffer('ArtistLogoUrl(')
          ..write('artistKey: $artistKey, ')
          ..write('position: $position, ')
          ..write('url: $url, ')
          ..write('source: $source')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(artistKey, position, url, source);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ArtistLogoUrl &&
          other.artistKey == this.artistKey &&
          other.position == this.position &&
          other.url == this.url &&
          other.source == this.source);
}

class ArtistLogoUrlsCompanion extends UpdateCompanion<ArtistLogoUrl> {
  final Value<String> artistKey;
  final Value<int> position;
  final Value<String> url;
  final Value<String> source;
  final Value<int> rowid;
  const ArtistLogoUrlsCompanion({
    this.artistKey = const Value.absent(),
    this.position = const Value.absent(),
    this.url = const Value.absent(),
    this.source = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  ArtistLogoUrlsCompanion.insert({
    required String artistKey,
    required int position,
    required String url,
    required String source,
    this.rowid = const Value.absent(),
  }) : artistKey = Value(artistKey),
       position = Value(position),
       url = Value(url),
       source = Value(source);
  static Insertable<ArtistLogoUrl> custom({
    Expression<String>? artistKey,
    Expression<int>? position,
    Expression<String>? url,
    Expression<String>? source,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (artistKey != null) 'artist_key': artistKey,
      if (position != null) 'position': position,
      if (url != null) 'url': url,
      if (source != null) 'source': source,
      if (rowid != null) 'rowid': rowid,
    });
  }

  ArtistLogoUrlsCompanion copyWith({
    Value<String>? artistKey,
    Value<int>? position,
    Value<String>? url,
    Value<String>? source,
    Value<int>? rowid,
  }) {
    return ArtistLogoUrlsCompanion(
      artistKey: artistKey ?? this.artistKey,
      position: position ?? this.position,
      url: url ?? this.url,
      source: source ?? this.source,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (artistKey.present) {
      map['artist_key'] = Variable<String>(artistKey.value);
    }
    if (position.present) {
      map['position'] = Variable<int>(position.value);
    }
    if (url.present) {
      map['url'] = Variable<String>(url.value);
    }
    if (source.present) {
      map['source'] = Variable<String>(source.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ArtistLogoUrlsCompanion(')
          ..write('artistKey: $artistKey, ')
          ..write('position: $position, ')
          ..write('url: $url, ')
          ..write('source: $source, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class Recents extends Table with TableInfo<Recents, Recent> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  Recents(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _videoIdMeta = const VerificationMeta(
    'videoId',
  );
  late final GeneratedColumn<String> videoId = GeneratedColumn<String>(
    'video_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints:
        'PRIMARY KEY REFERENCES songs(video_id) ON DELETE CASCADE',
  );
  static const VerificationMeta _playedAtMeta = const VerificationMeta(
    'playedAt',
  );
  late final GeneratedColumn<int> playedAt = GeneratedColumn<int>(
    'played_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _seqMeta = const VerificationMeta('seq');
  late final GeneratedColumn<int> seq = GeneratedColumn<int>(
    'seq',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL CHECK (seq > 0)',
  );
  @override
  List<GeneratedColumn> get $columns => [videoId, playedAt, seq];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'recents';
  @override
  VerificationContext validateIntegrity(
    Insertable<Recent> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('video_id')) {
      context.handle(
        _videoIdMeta,
        videoId.isAcceptableOrUnknown(data['video_id']!, _videoIdMeta),
      );
    } else if (isInserting) {
      context.missing(_videoIdMeta);
    }
    if (data.containsKey('played_at')) {
      context.handle(
        _playedAtMeta,
        playedAt.isAcceptableOrUnknown(data['played_at']!, _playedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_playedAtMeta);
    }
    if (data.containsKey('seq')) {
      context.handle(
        _seqMeta,
        seq.isAcceptableOrUnknown(data['seq']!, _seqMeta),
      );
    } else if (isInserting) {
      context.missing(_seqMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {videoId};
  @override
  Recent map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return Recent(
      videoId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}video_id'],
      )!,
      playedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}played_at'],
      )!,
      seq: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}seq'],
      )!,
    );
  }

  @override
  Recents createAlias(String alias) {
    return Recents(attachedDatabase, alias);
  }

  @override
  bool get isStrict => true;
  @override
  bool get dontWriteConstraints => true;
}

class Recent extends DataClass implements Insertable<Recent> {
  final String videoId;
  final int playedAt;
  final int seq;
  const Recent({
    required this.videoId,
    required this.playedAt,
    required this.seq,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['video_id'] = Variable<String>(videoId);
    map['played_at'] = Variable<int>(playedAt);
    map['seq'] = Variable<int>(seq);
    return map;
  }

  RecentsCompanion toCompanion(bool nullToAbsent) {
    return RecentsCompanion(
      videoId: Value(videoId),
      playedAt: Value(playedAt),
      seq: Value(seq),
    );
  }

  factory Recent.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return Recent(
      videoId: serializer.fromJson<String>(json['video_id']),
      playedAt: serializer.fromJson<int>(json['played_at']),
      seq: serializer.fromJson<int>(json['seq']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'video_id': serializer.toJson<String>(videoId),
      'played_at': serializer.toJson<int>(playedAt),
      'seq': serializer.toJson<int>(seq),
    };
  }

  Recent copyWith({String? videoId, int? playedAt, int? seq}) => Recent(
    videoId: videoId ?? this.videoId,
    playedAt: playedAt ?? this.playedAt,
    seq: seq ?? this.seq,
  );
  Recent copyWithCompanion(RecentsCompanion data) {
    return Recent(
      videoId: data.videoId.present ? data.videoId.value : this.videoId,
      playedAt: data.playedAt.present ? data.playedAt.value : this.playedAt,
      seq: data.seq.present ? data.seq.value : this.seq,
    );
  }

  @override
  String toString() {
    return (StringBuffer('Recent(')
          ..write('videoId: $videoId, ')
          ..write('playedAt: $playedAt, ')
          ..write('seq: $seq')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(videoId, playedAt, seq);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is Recent &&
          other.videoId == this.videoId &&
          other.playedAt == this.playedAt &&
          other.seq == this.seq);
}

class RecentsCompanion extends UpdateCompanion<Recent> {
  final Value<String> videoId;
  final Value<int> playedAt;
  final Value<int> seq;
  final Value<int> rowid;
  const RecentsCompanion({
    this.videoId = const Value.absent(),
    this.playedAt = const Value.absent(),
    this.seq = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  RecentsCompanion.insert({
    required String videoId,
    required int playedAt,
    required int seq,
    this.rowid = const Value.absent(),
  }) : videoId = Value(videoId),
       playedAt = Value(playedAt),
       seq = Value(seq);
  static Insertable<Recent> custom({
    Expression<String>? videoId,
    Expression<int>? playedAt,
    Expression<int>? seq,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (videoId != null) 'video_id': videoId,
      if (playedAt != null) 'played_at': playedAt,
      if (seq != null) 'seq': seq,
      if (rowid != null) 'rowid': rowid,
    });
  }

  RecentsCompanion copyWith({
    Value<String>? videoId,
    Value<int>? playedAt,
    Value<int>? seq,
    Value<int>? rowid,
  }) {
    return RecentsCompanion(
      videoId: videoId ?? this.videoId,
      playedAt: playedAt ?? this.playedAt,
      seq: seq ?? this.seq,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (videoId.present) {
      map['video_id'] = Variable<String>(videoId.value);
    }
    if (playedAt.present) {
      map['played_at'] = Variable<int>(playedAt.value);
    }
    if (seq.present) {
      map['seq'] = Variable<int>(seq.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('RecentsCompanion(')
          ..write('videoId: $videoId, ')
          ..write('playedAt: $playedAt, ')
          ..write('seq: $seq, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

abstract class _$LocalDatabase extends GeneratedDatabase {
  _$LocalDatabase(QueryExecutor e) : super(e);
  $LocalDatabaseManager get managers => $LocalDatabaseManager(this);
  late final CoverArt coverArt = CoverArt(this);
  late final Artists artists = Artists(this);
  late final Albums albums = Albums(this);
  late final Songs songs = Songs(this);
  late final SongArtists songArtists = SongArtists(this);
  late final AlbumArtists albumArtists = AlbumArtists(this);
  late final Genres genres = Genres(this);
  late final SongGenres songGenres = SongGenres(this);
  late final AlbumGenres albumGenres = AlbumGenres(this);
  late final ArtistLogos artistLogos = ArtistLogos(this);
  late final ArtistLogoUrls artistLogoUrls = ArtistLogoUrls(this);
  late final Recents recents = Recents(this);
  late final Index songArtistsArtistId = Index(
    'song_artists_artist_id',
    'CREATE INDEX song_artists_artist_id ON song_artists (artist_id)',
  );
  late final Index albumArtistsArtistId = Index(
    'album_artists_artist_id',
    'CREATE INDEX album_artists_artist_id ON album_artists (artist_id)',
  );
  late final Index songGenresGenreId = Index(
    'song_genres_genre_id',
    'CREATE INDEX song_genres_genre_id ON song_genres (genre_id)',
  );
  late final Index albumGenresGenreId = Index(
    'album_genres_genre_id',
    'CREATE INDEX album_genres_genre_id ON album_genres (genre_id)',
  );
  late final Index songsCoverArtId = Index(
    'songs_cover_art_id',
    'CREATE INDEX songs_cover_art_id ON songs (cover_art_id)',
  );
  late final Index songsSquareCoverArtId = Index(
    'songs_square_cover_art_id',
    'CREATE INDEX songs_square_cover_art_id ON songs (square_cover_art_id)',
  );
  late final Index albumsCoverArtId = Index(
    'albums_cover_art_id',
    'CREATE INDEX albums_cover_art_id ON albums (cover_art_id)',
  );
  late final Index artistsAvatarCoverArtId = Index(
    'artists_avatar_cover_art_id',
    'CREATE INDEX artists_avatar_cover_art_id ON artists (avatar_cover_art_id)',
  );
  late final Index artistsBannerCoverArtId = Index(
    'artists_banner_cover_art_id',
    'CREATE INDEX artists_banner_cover_art_id ON artists (banner_cover_art_id)',
  );
  late final Index recentsRecent = Index(
    'recents_recent',
    'CREATE INDEX recents_recent ON recents (played_at DESC, seq DESC)',
  );
  @override
  Iterable<TableInfo<Table, Object?>> get allTables =>
      allSchemaEntities.whereType<TableInfo<Table, Object?>>();
  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => [
    coverArt,
    artists,
    albums,
    songs,
    songArtists,
    albumArtists,
    genres,
    songGenres,
    albumGenres,
    artistLogos,
    artistLogoUrls,
    recents,
    songArtistsArtistId,
    albumArtistsArtistId,
    songGenresGenreId,
    albumGenresGenreId,
    songsCoverArtId,
    songsSquareCoverArtId,
    albumsCoverArtId,
    artistsAvatarCoverArtId,
    artistsBannerCoverArtId,
    recentsRecent,
  ];
  @override
  StreamQueryUpdateRules get streamUpdateRules => const StreamQueryUpdateRules([
    WritePropagation(
      on: TableUpdateQuery.onTableName(
        'albums',
        limitUpdateKind: UpdateKind.delete,
      ),
      result: [TableUpdate('songs', kind: UpdateKind.update)],
    ),
    WritePropagation(
      on: TableUpdateQuery.onTableName(
        'albums',
        limitUpdateKind: UpdateKind.update,
      ),
      result: [TableUpdate('songs', kind: UpdateKind.update)],
    ),
    WritePropagation(
      on: TableUpdateQuery.onTableName(
        'songs',
        limitUpdateKind: UpdateKind.delete,
      ),
      result: [TableUpdate('song_artists', kind: UpdateKind.delete)],
    ),
    WritePropagation(
      on: TableUpdateQuery.onTableName(
        'artists',
        limitUpdateKind: UpdateKind.update,
      ),
      result: [TableUpdate('song_artists', kind: UpdateKind.update)],
    ),
    WritePropagation(
      on: TableUpdateQuery.onTableName(
        'albums',
        limitUpdateKind: UpdateKind.delete,
      ),
      result: [TableUpdate('album_artists', kind: UpdateKind.delete)],
    ),
    WritePropagation(
      on: TableUpdateQuery.onTableName(
        'albums',
        limitUpdateKind: UpdateKind.update,
      ),
      result: [TableUpdate('album_artists', kind: UpdateKind.update)],
    ),
    WritePropagation(
      on: TableUpdateQuery.onTableName(
        'artists',
        limitUpdateKind: UpdateKind.update,
      ),
      result: [TableUpdate('album_artists', kind: UpdateKind.update)],
    ),
    WritePropagation(
      on: TableUpdateQuery.onTableName(
        'songs',
        limitUpdateKind: UpdateKind.delete,
      ),
      result: [TableUpdate('song_genres', kind: UpdateKind.delete)],
    ),
    WritePropagation(
      on: TableUpdateQuery.onTableName(
        'albums',
        limitUpdateKind: UpdateKind.delete,
      ),
      result: [TableUpdate('album_genres', kind: UpdateKind.delete)],
    ),
    WritePropagation(
      on: TableUpdateQuery.onTableName(
        'albums',
        limitUpdateKind: UpdateKind.update,
      ),
      result: [TableUpdate('album_genres', kind: UpdateKind.update)],
    ),
    WritePropagation(
      on: TableUpdateQuery.onTableName(
        'artist_logos',
        limitUpdateKind: UpdateKind.delete,
      ),
      result: [TableUpdate('artist_logo_urls', kind: UpdateKind.delete)],
    ),
    WritePropagation(
      on: TableUpdateQuery.onTableName(
        'songs',
        limitUpdateKind: UpdateKind.delete,
      ),
      result: [TableUpdate('recents', kind: UpdateKind.delete)],
    ),
  ]);
}

typedef $CoverArtCreateCompanionBuilder = CoverArtCompanion Function({
  Value<int> coverId,
  required String canonicalKey,
  required String url,
  Value<int?> width,
  Value<int?> height,
  required int isSquare,
  required int updatedAt,
});
typedef $CoverArtUpdateCompanionBuilder = CoverArtCompanion Function({
  Value<int> coverId,
  Value<String> canonicalKey,
  Value<String> url,
  Value<int?> width,
  Value<int?> height,
  Value<int> isSquare,
  Value<int> updatedAt,
});

final class $CoverArtReferences
    extends BaseReferences<_$LocalDatabase, CoverArt, CoverArtData> {
  $CoverArtReferences(super.$_db, super.$_table, super.$_typedResult);

  static MultiTypedResultKey<Albums, List<Album>> _albumsRefsTable(
    _$LocalDatabase db,
  ) => MultiTypedResultKey.fromTable(
    db.albums,
    aliasName: 'cover_art__cover_id__albums__cover_art_id',
  );

  $AlbumsProcessedTableManager get albumsRefs {
    final manager = $AlbumsTableManager($_db, $_db.albums).filter(
      (f) => f.coverArtId.coverId.sqlEquals($_itemColumn<int>('cover_id')!),
    );

    final cache = $_typedResult.readTableOrNull(_albumsRefsTable($_db));
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }
}

class $CoverArtFilterComposer extends Composer<_$LocalDatabase, CoverArt> {
  $CoverArtFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get coverId => $composableBuilder(
    column: $table.coverId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get canonicalKey => $composableBuilder(
    column: $table.canonicalKey,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get url => $composableBuilder(
    column: $table.url,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get width => $composableBuilder(
    column: $table.width,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get height => $composableBuilder(
    column: $table.height,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get isSquare => $composableBuilder(
    column: $table.isSquare,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnFilters(column),
  );

  Expression<bool> albumsRefs(
    Expression<bool> Function($AlbumsFilterComposer f) f,
  ) {
    final $AlbumsFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.coverId,
      referencedTable: $db.albums,
      getReferencedColumn: (t) => t.coverArtId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $AlbumsFilterComposer(
            $db: $db,
            $table: $db.albums,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $CoverArtOrderingComposer extends Composer<_$LocalDatabase, CoverArt> {
  $CoverArtOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get coverId => $composableBuilder(
    column: $table.coverId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get canonicalKey => $composableBuilder(
    column: $table.canonicalKey,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get url => $composableBuilder(
    column: $table.url,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get width => $composableBuilder(
    column: $table.width,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get height => $composableBuilder(
    column: $table.height,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get isSquare => $composableBuilder(
    column: $table.isSquare,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $CoverArtAnnotationComposer extends Composer<_$LocalDatabase, CoverArt> {
  $CoverArtAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get coverId =>
      $composableBuilder(column: $table.coverId, builder: (column) => column);

  GeneratedColumn<String> get canonicalKey => $composableBuilder(
    column: $table.canonicalKey,
    builder: (column) => column,
  );

  GeneratedColumn<String> get url =>
      $composableBuilder(column: $table.url, builder: (column) => column);

  GeneratedColumn<int> get width =>
      $composableBuilder(column: $table.width, builder: (column) => column);

  GeneratedColumn<int> get height =>
      $composableBuilder(column: $table.height, builder: (column) => column);

  GeneratedColumn<int> get isSquare =>
      $composableBuilder(column: $table.isSquare, builder: (column) => column);

  GeneratedColumn<int> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);

  Expression<T> albumsRefs<T extends Object>(
    Expression<T> Function($AlbumsAnnotationComposer a) f,
  ) {
    final $AlbumsAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.coverId,
      referencedTable: $db.albums,
      getReferencedColumn: (t) => t.coverArtId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $AlbumsAnnotationComposer(
            $db: $db,
            $table: $db.albums,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $CoverArtTableManager
    extends
        RootTableManager<
          _$LocalDatabase,
          CoverArt,
          CoverArtData,
          $CoverArtFilterComposer,
          $CoverArtOrderingComposer,
          $CoverArtAnnotationComposer,
          $CoverArtCreateCompanionBuilder,
          $CoverArtUpdateCompanionBuilder,
          (CoverArtData, $CoverArtReferences),
          CoverArtData,
          PrefetchHooks Function({bool albumsRefs})
        > {
  $CoverArtTableManager(_$LocalDatabase db, CoverArt table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $CoverArtFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $CoverArtOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $CoverArtAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> coverId = const Value.absent(),
                Value<String> canonicalKey = const Value.absent(),
                Value<String> url = const Value.absent(),
                Value<int?> width = const Value.absent(),
                Value<int?> height = const Value.absent(),
                Value<int> isSquare = const Value.absent(),
                Value<int> updatedAt = const Value.absent(),
              }) => CoverArtCompanion(
                coverId: coverId,
                canonicalKey: canonicalKey,
                url: url,
                width: width,
                height: height,
                isSquare: isSquare,
                updatedAt: updatedAt,
              ),
          createCompanionCallback:
              ({
                Value<int> coverId = const Value.absent(),
                required String canonicalKey,
                required String url,
                Value<int?> width = const Value.absent(),
                Value<int?> height = const Value.absent(),
                required int isSquare,
                required int updatedAt,
              }) => CoverArtCompanion.insert(
                coverId: coverId,
                canonicalKey: canonicalKey,
                url: url,
                width: width,
                height: height,
                isSquare: isSquare,
                updatedAt: updatedAt,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<CoverArt, CoverArtData>(table),
                  $CoverArtReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({albumsRefs = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [if (albumsRefs) db.albums],
              addJoins: null,
              getPrefetchedDataCallback: (items) async {
                return [
                  if (albumsRefs)
                    await $_getPrefetchedDataByColumns<
                      CoverArtData,
                      CoverArt,
                      Album,
                      Albums
                    >(
                      currentTable: table,
                      referencedTable: $CoverArtReferences._albumsRefsTable(db),
                      managerFromTypedResult: (p0) =>
                          $CoverArtReferences(db, table, p0).albumsRefs,
                      currentColumn: 'cover_id',
                      referencedColumn: 'cover_art_id',
                      typedResults: items,
                    ),
                ];
              },
            );
          },
        ),
      );
}

typedef $CoverArtProcessedTableManager =
    ProcessedTableManager<
      _$LocalDatabase,
      CoverArt,
      CoverArtData,
      $CoverArtFilterComposer,
      $CoverArtOrderingComposer,
      $CoverArtAnnotationComposer,
      $CoverArtCreateCompanionBuilder,
      $CoverArtUpdateCompanionBuilder,
      (CoverArtData, $CoverArtReferences),
      CoverArtData,
      PrefetchHooks Function({bool albumsRefs})
    >;
typedef $ArtistsCreateCompanionBuilder = ArtistsCompanion Function({
  required String artistId,
  required String name,
  Value<String?> description,
  Value<String?> about,
  Value<String?> aboutSource,
  Value<int?> aboutUpdatedAt,
  Value<int?> avatarCoverArtId,
  Value<int?> bannerCoverArtId,
  required int updatedAt,
  Value<int> rowid,
});
typedef $ArtistsUpdateCompanionBuilder = ArtistsCompanion Function({
  Value<String> artistId,
  Value<String> name,
  Value<String?> description,
  Value<String?> about,
  Value<String?> aboutSource,
  Value<int?> aboutUpdatedAt,
  Value<int?> avatarCoverArtId,
  Value<int?> bannerCoverArtId,
  Value<int> updatedAt,
  Value<int> rowid,
});

final class $ArtistsReferences
    extends BaseReferences<_$LocalDatabase, Artists, Artist> {
  $ArtistsReferences(super.$_db, super.$_table, super.$_typedResult);

  static CoverArt _avatarCoverArtIdTable(_$LocalDatabase db) => db.coverArt
      .createAlias('artists__avatar_cover_art_id__cover_art__cover_id');

  $CoverArtProcessedTableManager? get avatarCoverArtId {
    final $_column = $_itemColumn<int>('avatar_cover_art_id');
    if ($_column == null) return null;
    final manager = $CoverArtTableManager(
      $_db,
      $_db.coverArt,
    ).filter((f) => f.coverId.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_avatarCoverArtIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }

  static CoverArt _bannerCoverArtIdTable(_$LocalDatabase db) => db.coverArt
      .createAlias('artists__banner_cover_art_id__cover_art__cover_id');

  $CoverArtProcessedTableManager? get bannerCoverArtId {
    final $_column = $_itemColumn<int>('banner_cover_art_id');
    if ($_column == null) return null;
    final manager = $CoverArtTableManager(
      $_db,
      $_db.coverArt,
    ).filter((f) => f.coverId.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_bannerCoverArtIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }

  static MultiTypedResultKey<SongArtists, List<SongArtist>>
  _songArtistsRefsTable(_$LocalDatabase db) => MultiTypedResultKey.fromTable(
    db.songArtists,
    aliasName: 'artists__artist_id__song_artists__artist_id',
  );

  $SongArtistsProcessedTableManager get songArtistsRefs {
    final manager = $SongArtistsTableManager($_db, $_db.songArtists).filter(
      (f) => f.artistId.artistId.sqlEquals($_itemColumn<String>('artist_id')!),
    );

    final cache = $_typedResult.readTableOrNull(_songArtistsRefsTable($_db));
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }

  static MultiTypedResultKey<AlbumArtists, List<AlbumArtist>>
  _albumArtistsRefsTable(_$LocalDatabase db) => MultiTypedResultKey.fromTable(
    db.albumArtists,
    aliasName: 'artists__artist_id__album_artists__artist_id',
  );

  $AlbumArtistsProcessedTableManager get albumArtistsRefs {
    final manager = $AlbumArtistsTableManager($_db, $_db.albumArtists).filter(
      (f) => f.artistId.artistId.sqlEquals($_itemColumn<String>('artist_id')!),
    );

    final cache = $_typedResult.readTableOrNull(_albumArtistsRefsTable($_db));
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }
}

class $ArtistsFilterComposer extends Composer<_$LocalDatabase, Artists> {
  $ArtistsFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get artistId => $composableBuilder(
    column: $table.artistId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get description => $composableBuilder(
    column: $table.description,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get about => $composableBuilder(
    column: $table.about,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get aboutSource => $composableBuilder(
    column: $table.aboutSource,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get aboutUpdatedAt => $composableBuilder(
    column: $table.aboutUpdatedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnFilters(column),
  );

  $CoverArtFilterComposer get avatarCoverArtId {
    final $CoverArtFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.avatarCoverArtId,
      referencedTable: $db.coverArt,
      getReferencedColumn: (t) => t.coverId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $CoverArtFilterComposer(
            $db: $db,
            $table: $db.coverArt,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  $CoverArtFilterComposer get bannerCoverArtId {
    final $CoverArtFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.bannerCoverArtId,
      referencedTable: $db.coverArt,
      getReferencedColumn: (t) => t.coverId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $CoverArtFilterComposer(
            $db: $db,
            $table: $db.coverArt,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  Expression<bool> songArtistsRefs(
    Expression<bool> Function($SongArtistsFilterComposer f) f,
  ) {
    final $SongArtistsFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.artistId,
      referencedTable: $db.songArtists,
      getReferencedColumn: (t) => t.artistId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $SongArtistsFilterComposer(
            $db: $db,
            $table: $db.songArtists,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<bool> albumArtistsRefs(
    Expression<bool> Function($AlbumArtistsFilterComposer f) f,
  ) {
    final $AlbumArtistsFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.artistId,
      referencedTable: $db.albumArtists,
      getReferencedColumn: (t) => t.artistId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $AlbumArtistsFilterComposer(
            $db: $db,
            $table: $db.albumArtists,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $ArtistsOrderingComposer extends Composer<_$LocalDatabase, Artists> {
  $ArtistsOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get artistId => $composableBuilder(
    column: $table.artistId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get description => $composableBuilder(
    column: $table.description,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get about => $composableBuilder(
    column: $table.about,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get aboutSource => $composableBuilder(
    column: $table.aboutSource,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get aboutUpdatedAt => $composableBuilder(
    column: $table.aboutUpdatedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnOrderings(column),
  );

  $CoverArtOrderingComposer get avatarCoverArtId {
    final $CoverArtOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.avatarCoverArtId,
      referencedTable: $db.coverArt,
      getReferencedColumn: (t) => t.coverId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $CoverArtOrderingComposer(
            $db: $db,
            $table: $db.coverArt,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  $CoverArtOrderingComposer get bannerCoverArtId {
    final $CoverArtOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.bannerCoverArtId,
      referencedTable: $db.coverArt,
      getReferencedColumn: (t) => t.coverId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $CoverArtOrderingComposer(
            $db: $db,
            $table: $db.coverArt,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $ArtistsAnnotationComposer extends Composer<_$LocalDatabase, Artists> {
  $ArtistsAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get artistId =>
      $composableBuilder(column: $table.artistId, builder: (column) => column);

  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<String> get description => $composableBuilder(
    column: $table.description,
    builder: (column) => column,
  );

  GeneratedColumn<String> get about =>
      $composableBuilder(column: $table.about, builder: (column) => column);

  GeneratedColumn<String> get aboutSource => $composableBuilder(
    column: $table.aboutSource,
    builder: (column) => column,
  );

  GeneratedColumn<int> get aboutUpdatedAt => $composableBuilder(
    column: $table.aboutUpdatedAt,
    builder: (column) => column,
  );

  GeneratedColumn<int> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);

  $CoverArtAnnotationComposer get avatarCoverArtId {
    final $CoverArtAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.avatarCoverArtId,
      referencedTable: $db.coverArt,
      getReferencedColumn: (t) => t.coverId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $CoverArtAnnotationComposer(
            $db: $db,
            $table: $db.coverArt,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  $CoverArtAnnotationComposer get bannerCoverArtId {
    final $CoverArtAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.bannerCoverArtId,
      referencedTable: $db.coverArt,
      getReferencedColumn: (t) => t.coverId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $CoverArtAnnotationComposer(
            $db: $db,
            $table: $db.coverArt,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  Expression<T> songArtistsRefs<T extends Object>(
    Expression<T> Function($SongArtistsAnnotationComposer a) f,
  ) {
    final $SongArtistsAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.artistId,
      referencedTable: $db.songArtists,
      getReferencedColumn: (t) => t.artistId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $SongArtistsAnnotationComposer(
            $db: $db,
            $table: $db.songArtists,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<T> albumArtistsRefs<T extends Object>(
    Expression<T> Function($AlbumArtistsAnnotationComposer a) f,
  ) {
    final $AlbumArtistsAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.artistId,
      referencedTable: $db.albumArtists,
      getReferencedColumn: (t) => t.artistId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $AlbumArtistsAnnotationComposer(
            $db: $db,
            $table: $db.albumArtists,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $ArtistsTableManager
    extends
        RootTableManager<
          _$LocalDatabase,
          Artists,
          Artist,
          $ArtistsFilterComposer,
          $ArtistsOrderingComposer,
          $ArtistsAnnotationComposer,
          $ArtistsCreateCompanionBuilder,
          $ArtistsUpdateCompanionBuilder,
          (Artist, $ArtistsReferences),
          Artist,
          PrefetchHooks Function({
            bool avatarCoverArtId,
            bool bannerCoverArtId,
            bool songArtistsRefs,
            bool albumArtistsRefs,
          })
        > {
  $ArtistsTableManager(_$LocalDatabase db, Artists table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $ArtistsFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $ArtistsOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $ArtistsAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> artistId = const Value.absent(),
                Value<String> name = const Value.absent(),
                Value<String?> description = const Value.absent(),
                Value<String?> about = const Value.absent(),
                Value<String?> aboutSource = const Value.absent(),
                Value<int?> aboutUpdatedAt = const Value.absent(),
                Value<int?> avatarCoverArtId = const Value.absent(),
                Value<int?> bannerCoverArtId = const Value.absent(),
                Value<int> updatedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => ArtistsCompanion(
                artistId: artistId,
                name: name,
                description: description,
                about: about,
                aboutSource: aboutSource,
                aboutUpdatedAt: aboutUpdatedAt,
                avatarCoverArtId: avatarCoverArtId,
                bannerCoverArtId: bannerCoverArtId,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String artistId,
                required String name,
                Value<String?> description = const Value.absent(),
                Value<String?> about = const Value.absent(),
                Value<String?> aboutSource = const Value.absent(),
                Value<int?> aboutUpdatedAt = const Value.absent(),
                Value<int?> avatarCoverArtId = const Value.absent(),
                Value<int?> bannerCoverArtId = const Value.absent(),
                required int updatedAt,
                Value<int> rowid = const Value.absent(),
              }) => ArtistsCompanion.insert(
                artistId: artistId,
                name: name,
                description: description,
                about: about,
                aboutSource: aboutSource,
                aboutUpdatedAt: aboutUpdatedAt,
                avatarCoverArtId: avatarCoverArtId,
                bannerCoverArtId: bannerCoverArtId,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<Artists, Artist>(table),
                  $ArtistsReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback:
              ({
                avatarCoverArtId = false,
                bannerCoverArtId = false,
                songArtistsRefs = false,
                albumArtistsRefs = false,
              }) {
                return PrefetchHooks(
                  db: db,
                  explicitlyWatchedTables: [
                    if (songArtistsRefs) db.songArtists,
                    if (albumArtistsRefs) db.albumArtists,
                  ],
                  addJoins:
                      <
                        T extends TableManagerState<
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic
                        >
                      >(state) {
                        if (avatarCoverArtId) {
                          state = state.withJoin(
                            currentTable: table,
                            currentColumn: table.avatarCoverArtId,
                            referencedTable: $ArtistsReferences
                                ._avatarCoverArtIdTable(db),
                            referencedColumn: $ArtistsReferences
                                ._avatarCoverArtIdTable(db)
                                .coverId,
                          ) as T;
                        }
                        if (bannerCoverArtId) {
                          state = state.withJoin(
                            currentTable: table,
                            currentColumn: table.bannerCoverArtId,
                            referencedTable: $ArtistsReferences
                                ._bannerCoverArtIdTable(db),
                            referencedColumn: $ArtistsReferences
                                ._bannerCoverArtIdTable(db)
                                .coverId,
                          ) as T;
                        }

                        return state;
                      },
                  getPrefetchedDataCallback: (items) async {
                    return [
                      if (songArtistsRefs)
                        await $_getPrefetchedDataByColumns<
                          Artist,
                          Artists,
                          SongArtist,
                          SongArtists
                        >(
                          currentTable: table,
                          referencedTable: $ArtistsReferences
                              ._songArtistsRefsTable(db),
                          managerFromTypedResult: (p0) =>
                              $ArtistsReferences(db, table, p0).songArtistsRefs,
                          currentColumn: 'artist_id',
                          referencedColumn: 'artist_id',
                          typedResults: items,
                        ),
                      if (albumArtistsRefs)
                        await $_getPrefetchedDataByColumns<
                          Artist,
                          Artists,
                          AlbumArtist,
                          AlbumArtists
                        >(
                          currentTable: table,
                          referencedTable: $ArtistsReferences
                              ._albumArtistsRefsTable(db),
                          managerFromTypedResult: (p0) => $ArtistsReferences(
                            db,
                            table,
                            p0,
                          ).albumArtistsRefs,
                          currentColumn: 'artist_id',
                          referencedColumn: 'artist_id',
                          typedResults: items,
                        ),
                    ];
                  },
                );
              },
        ),
      );
}

typedef $ArtistsProcessedTableManager =
    ProcessedTableManager<
      _$LocalDatabase,
      Artists,
      Artist,
      $ArtistsFilterComposer,
      $ArtistsOrderingComposer,
      $ArtistsAnnotationComposer,
      $ArtistsCreateCompanionBuilder,
      $ArtistsUpdateCompanionBuilder,
      (Artist, $ArtistsReferences),
      Artist,
      PrefetchHooks Function({
        bool avatarCoverArtId,
        bool bannerCoverArtId,
        bool songArtistsRefs,
        bool albumArtistsRefs,
      })
    >;
typedef $AlbumsCreateCompanionBuilder = AlbumsCompanion Function({
  required String albumId,
  required String title,
  Value<int?> releaseYear,
  Value<String?> releaseDate,
  Value<String?> country,
  Value<String?> kind,
  Value<String?> label,
  Value<String?> about,
  Value<String?> aboutSource,
  Value<int?> aboutUpdatedAt,
  Value<String?> releaseSource,
  Value<int?> factsUpdatedAt,
  Value<int?> coverArtId,
  required int updatedAt,
  Value<int> rowid,
});
typedef $AlbumsUpdateCompanionBuilder = AlbumsCompanion Function({
  Value<String> albumId,
  Value<String> title,
  Value<int?> releaseYear,
  Value<String?> releaseDate,
  Value<String?> country,
  Value<String?> kind,
  Value<String?> label,
  Value<String?> about,
  Value<String?> aboutSource,
  Value<int?> aboutUpdatedAt,
  Value<String?> releaseSource,
  Value<int?> factsUpdatedAt,
  Value<int?> coverArtId,
  Value<int> updatedAt,
  Value<int> rowid,
});

final class $AlbumsReferences
    extends BaseReferences<_$LocalDatabase, Albums, Album> {
  $AlbumsReferences(super.$_db, super.$_table, super.$_typedResult);

  static CoverArt _coverArtIdTable(_$LocalDatabase db) =>
      db.coverArt.createAlias('albums__cover_art_id__cover_art__cover_id');

  $CoverArtProcessedTableManager? get coverArtId {
    final $_column = $_itemColumn<int>('cover_art_id');
    if ($_column == null) return null;
    final manager = $CoverArtTableManager(
      $_db,
      $_db.coverArt,
    ).filter((f) => f.coverId.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_coverArtIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }

  static MultiTypedResultKey<Songs, List<Song>> _songsRefsTable(
    _$LocalDatabase db,
  ) => MultiTypedResultKey.fromTable(
    db.songs,
    aliasName: 'albums__album_id__songs__album_id',
  );

  $SongsProcessedTableManager get songsRefs {
    final manager = $SongsTableManager($_db, $_db.songs).filter(
      (f) => f.albumId.albumId.sqlEquals($_itemColumn<String>('album_id')!),
    );

    final cache = $_typedResult.readTableOrNull(_songsRefsTable($_db));
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }

  static MultiTypedResultKey<AlbumArtists, List<AlbumArtist>>
  _albumArtistsRefsTable(_$LocalDatabase db) => MultiTypedResultKey.fromTable(
    db.albumArtists,
    aliasName: 'albums__album_id__album_artists__album_id',
  );

  $AlbumArtistsProcessedTableManager get albumArtistsRefs {
    final manager = $AlbumArtistsTableManager($_db, $_db.albumArtists).filter(
      (f) => f.albumId.albumId.sqlEquals($_itemColumn<String>('album_id')!),
    );

    final cache = $_typedResult.readTableOrNull(_albumArtistsRefsTable($_db));
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }

  static MultiTypedResultKey<AlbumGenres, List<AlbumGenre>>
  _albumGenresRefsTable(_$LocalDatabase db) => MultiTypedResultKey.fromTable(
    db.albumGenres,
    aliasName: 'albums__album_id__album_genres__album_id',
  );

  $AlbumGenresProcessedTableManager get albumGenresRefs {
    final manager = $AlbumGenresTableManager($_db, $_db.albumGenres).filter(
      (f) => f.albumId.albumId.sqlEquals($_itemColumn<String>('album_id')!),
    );

    final cache = $_typedResult.readTableOrNull(_albumGenresRefsTable($_db));
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }
}

class $AlbumsFilterComposer extends Composer<_$LocalDatabase, Albums> {
  $AlbumsFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get albumId => $composableBuilder(
    column: $table.albumId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get title => $composableBuilder(
    column: $table.title,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get releaseYear => $composableBuilder(
    column: $table.releaseYear,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get releaseDate => $composableBuilder(
    column: $table.releaseDate,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get country => $composableBuilder(
    column: $table.country,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get kind => $composableBuilder(
    column: $table.kind,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get label => $composableBuilder(
    column: $table.label,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get about => $composableBuilder(
    column: $table.about,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get aboutSource => $composableBuilder(
    column: $table.aboutSource,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get aboutUpdatedAt => $composableBuilder(
    column: $table.aboutUpdatedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get releaseSource => $composableBuilder(
    column: $table.releaseSource,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get factsUpdatedAt => $composableBuilder(
    column: $table.factsUpdatedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnFilters(column),
  );

  $CoverArtFilterComposer get coverArtId {
    final $CoverArtFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.coverArtId,
      referencedTable: $db.coverArt,
      getReferencedColumn: (t) => t.coverId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $CoverArtFilterComposer(
            $db: $db,
            $table: $db.coverArt,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  Expression<bool> songsRefs(
    Expression<bool> Function($SongsFilterComposer f) f,
  ) {
    final $SongsFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.albumId,
      referencedTable: $db.songs,
      getReferencedColumn: (t) => t.albumId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $SongsFilterComposer(
            $db: $db,
            $table: $db.songs,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<bool> albumArtistsRefs(
    Expression<bool> Function($AlbumArtistsFilterComposer f) f,
  ) {
    final $AlbumArtistsFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.albumId,
      referencedTable: $db.albumArtists,
      getReferencedColumn: (t) => t.albumId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $AlbumArtistsFilterComposer(
            $db: $db,
            $table: $db.albumArtists,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<bool> albumGenresRefs(
    Expression<bool> Function($AlbumGenresFilterComposer f) f,
  ) {
    final $AlbumGenresFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.albumId,
      referencedTable: $db.albumGenres,
      getReferencedColumn: (t) => t.albumId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $AlbumGenresFilterComposer(
            $db: $db,
            $table: $db.albumGenres,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $AlbumsOrderingComposer extends Composer<_$LocalDatabase, Albums> {
  $AlbumsOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get albumId => $composableBuilder(
    column: $table.albumId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get title => $composableBuilder(
    column: $table.title,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get releaseYear => $composableBuilder(
    column: $table.releaseYear,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get releaseDate => $composableBuilder(
    column: $table.releaseDate,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get country => $composableBuilder(
    column: $table.country,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get kind => $composableBuilder(
    column: $table.kind,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get label => $composableBuilder(
    column: $table.label,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get about => $composableBuilder(
    column: $table.about,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get aboutSource => $composableBuilder(
    column: $table.aboutSource,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get aboutUpdatedAt => $composableBuilder(
    column: $table.aboutUpdatedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get releaseSource => $composableBuilder(
    column: $table.releaseSource,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get factsUpdatedAt => $composableBuilder(
    column: $table.factsUpdatedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnOrderings(column),
  );

  $CoverArtOrderingComposer get coverArtId {
    final $CoverArtOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.coverArtId,
      referencedTable: $db.coverArt,
      getReferencedColumn: (t) => t.coverId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $CoverArtOrderingComposer(
            $db: $db,
            $table: $db.coverArt,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $AlbumsAnnotationComposer extends Composer<_$LocalDatabase, Albums> {
  $AlbumsAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get albumId =>
      $composableBuilder(column: $table.albumId, builder: (column) => column);

  GeneratedColumn<String> get title =>
      $composableBuilder(column: $table.title, builder: (column) => column);

  GeneratedColumn<int> get releaseYear => $composableBuilder(
    column: $table.releaseYear,
    builder: (column) => column,
  );

  GeneratedColumn<String> get releaseDate => $composableBuilder(
    column: $table.releaseDate,
    builder: (column) => column,
  );

  GeneratedColumn<String> get country =>
      $composableBuilder(column: $table.country, builder: (column) => column);

  GeneratedColumn<String> get kind =>
      $composableBuilder(column: $table.kind, builder: (column) => column);

  GeneratedColumn<String> get label =>
      $composableBuilder(column: $table.label, builder: (column) => column);

  GeneratedColumn<String> get about =>
      $composableBuilder(column: $table.about, builder: (column) => column);

  GeneratedColumn<String> get aboutSource => $composableBuilder(
    column: $table.aboutSource,
    builder: (column) => column,
  );

  GeneratedColumn<int> get aboutUpdatedAt => $composableBuilder(
    column: $table.aboutUpdatedAt,
    builder: (column) => column,
  );

  GeneratedColumn<String> get releaseSource => $composableBuilder(
    column: $table.releaseSource,
    builder: (column) => column,
  );

  GeneratedColumn<int> get factsUpdatedAt => $composableBuilder(
    column: $table.factsUpdatedAt,
    builder: (column) => column,
  );

  GeneratedColumn<int> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);

  $CoverArtAnnotationComposer get coverArtId {
    final $CoverArtAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.coverArtId,
      referencedTable: $db.coverArt,
      getReferencedColumn: (t) => t.coverId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $CoverArtAnnotationComposer(
            $db: $db,
            $table: $db.coverArt,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  Expression<T> songsRefs<T extends Object>(
    Expression<T> Function($SongsAnnotationComposer a) f,
  ) {
    final $SongsAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.albumId,
      referencedTable: $db.songs,
      getReferencedColumn: (t) => t.albumId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $SongsAnnotationComposer(
            $db: $db,
            $table: $db.songs,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<T> albumArtistsRefs<T extends Object>(
    Expression<T> Function($AlbumArtistsAnnotationComposer a) f,
  ) {
    final $AlbumArtistsAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.albumId,
      referencedTable: $db.albumArtists,
      getReferencedColumn: (t) => t.albumId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $AlbumArtistsAnnotationComposer(
            $db: $db,
            $table: $db.albumArtists,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<T> albumGenresRefs<T extends Object>(
    Expression<T> Function($AlbumGenresAnnotationComposer a) f,
  ) {
    final $AlbumGenresAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.albumId,
      referencedTable: $db.albumGenres,
      getReferencedColumn: (t) => t.albumId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $AlbumGenresAnnotationComposer(
            $db: $db,
            $table: $db.albumGenres,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $AlbumsTableManager
    extends
        RootTableManager<
          _$LocalDatabase,
          Albums,
          Album,
          $AlbumsFilterComposer,
          $AlbumsOrderingComposer,
          $AlbumsAnnotationComposer,
          $AlbumsCreateCompanionBuilder,
          $AlbumsUpdateCompanionBuilder,
          (Album, $AlbumsReferences),
          Album,
          PrefetchHooks Function({
            bool coverArtId,
            bool songsRefs,
            bool albumArtistsRefs,
            bool albumGenresRefs,
          })
        > {
  $AlbumsTableManager(_$LocalDatabase db, Albums table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $AlbumsFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $AlbumsOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $AlbumsAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> albumId = const Value.absent(),
                Value<String> title = const Value.absent(),
                Value<int?> releaseYear = const Value.absent(),
                Value<String?> releaseDate = const Value.absent(),
                Value<String?> country = const Value.absent(),
                Value<String?> kind = const Value.absent(),
                Value<String?> label = const Value.absent(),
                Value<String?> about = const Value.absent(),
                Value<String?> aboutSource = const Value.absent(),
                Value<int?> aboutUpdatedAt = const Value.absent(),
                Value<String?> releaseSource = const Value.absent(),
                Value<int?> factsUpdatedAt = const Value.absent(),
                Value<int?> coverArtId = const Value.absent(),
                Value<int> updatedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => AlbumsCompanion(
                albumId: albumId,
                title: title,
                releaseYear: releaseYear,
                releaseDate: releaseDate,
                country: country,
                kind: kind,
                label: label,
                about: about,
                aboutSource: aboutSource,
                aboutUpdatedAt: aboutUpdatedAt,
                releaseSource: releaseSource,
                factsUpdatedAt: factsUpdatedAt,
                coverArtId: coverArtId,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String albumId,
                required String title,
                Value<int?> releaseYear = const Value.absent(),
                Value<String?> releaseDate = const Value.absent(),
                Value<String?> country = const Value.absent(),
                Value<String?> kind = const Value.absent(),
                Value<String?> label = const Value.absent(),
                Value<String?> about = const Value.absent(),
                Value<String?> aboutSource = const Value.absent(),
                Value<int?> aboutUpdatedAt = const Value.absent(),
                Value<String?> releaseSource = const Value.absent(),
                Value<int?> factsUpdatedAt = const Value.absent(),
                Value<int?> coverArtId = const Value.absent(),
                required int updatedAt,
                Value<int> rowid = const Value.absent(),
              }) => AlbumsCompanion.insert(
                albumId: albumId,
                title: title,
                releaseYear: releaseYear,
                releaseDate: releaseDate,
                country: country,
                kind: kind,
                label: label,
                about: about,
                aboutSource: aboutSource,
                aboutUpdatedAt: aboutUpdatedAt,
                releaseSource: releaseSource,
                factsUpdatedAt: factsUpdatedAt,
                coverArtId: coverArtId,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<Albums, Album>(table),
                  $AlbumsReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback:
              ({
                coverArtId = false,
                songsRefs = false,
                albumArtistsRefs = false,
                albumGenresRefs = false,
              }) {
                return PrefetchHooks(
                  db: db,
                  explicitlyWatchedTables: [
                    if (songsRefs) db.songs,
                    if (albumArtistsRefs) db.albumArtists,
                    if (albumGenresRefs) db.albumGenres,
                  ],
                  addJoins:
                      <
                        T extends TableManagerState<
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic
                        >
                      >(state) {
                        if (coverArtId) {
                          state = state.withJoin(
                            currentTable: table,
                            currentColumn: table.coverArtId,
                            referencedTable: $AlbumsReferences._coverArtIdTable(
                              db,
                            ),
                            referencedColumn: $AlbumsReferences
                                ._coverArtIdTable(db)
                                .coverId,
                          ) as T;
                        }

                        return state;
                      },
                  getPrefetchedDataCallback: (items) async {
                    return [
                      if (songsRefs)
                        await $_getPrefetchedDataByColumns<
                          Album,
                          Albums,
                          Song,
                          Songs
                        >(
                          currentTable: table,
                          referencedTable: $AlbumsReferences._songsRefsTable(
                            db,
                          ),
                          managerFromTypedResult: (p0) =>
                              $AlbumsReferences(db, table, p0).songsRefs,
                          currentColumn: 'album_id',
                          referencedColumn: 'album_id',
                          typedResults: items,
                        ),
                      if (albumArtistsRefs)
                        await $_getPrefetchedDataByColumns<
                          Album,
                          Albums,
                          AlbumArtist,
                          AlbumArtists
                        >(
                          currentTable: table,
                          referencedTable: $AlbumsReferences
                              ._albumArtistsRefsTable(db),
                          managerFromTypedResult: (p0) =>
                              $AlbumsReferences(db, table, p0).albumArtistsRefs,
                          currentColumn: 'album_id',
                          referencedColumn: 'album_id',
                          typedResults: items,
                        ),
                      if (albumGenresRefs)
                        await $_getPrefetchedDataByColumns<
                          Album,
                          Albums,
                          AlbumGenre,
                          AlbumGenres
                        >(
                          currentTable: table,
                          referencedTable: $AlbumsReferences
                              ._albumGenresRefsTable(db),
                          managerFromTypedResult: (p0) =>
                              $AlbumsReferences(db, table, p0).albumGenresRefs,
                          currentColumn: 'album_id',
                          referencedColumn: 'album_id',
                          typedResults: items,
                        ),
                    ];
                  },
                );
              },
        ),
      );
}

typedef $AlbumsProcessedTableManager =
    ProcessedTableManager<
      _$LocalDatabase,
      Albums,
      Album,
      $AlbumsFilterComposer,
      $AlbumsOrderingComposer,
      $AlbumsAnnotationComposer,
      $AlbumsCreateCompanionBuilder,
      $AlbumsUpdateCompanionBuilder,
      (Album, $AlbumsReferences),
      Album,
      PrefetchHooks Function({
        bool coverArtId,
        bool songsRefs,
        bool albumArtistsRefs,
        bool albumGenresRefs,
      })
    >;
typedef $SongsCreateCompanionBuilder = SongsCompanion Function({
  required String videoId,
  required String title,
  Value<int?> durationMs,
  Value<int?> releaseYear,
  Value<String?> releaseDate,
  Value<int> playCount,
  Value<int?> remotePlayCount,
  Value<int?> remotePlayCountAt,
  Value<int?> remoteLikeCount,
  Value<int?> remoteLikeCountAt,
  Value<String> rating,
  Value<int> explicit,
  Value<int?> coverArtId,
  Value<int?> squareCoverArtId,
  Value<String?> albumId,
  Value<int?> enrichedAt,
  Value<String?> about,
  Value<String?> aboutSource,
  Value<int?> aboutUpdatedAt,
  Value<String?> releaseSource,
  Value<int?> factsUpdatedAt,
  Value<int> discNumber,
  Value<int?> trackNumber,
  required int updatedAt,
  Value<int> rowid,
});
typedef $SongsUpdateCompanionBuilder = SongsCompanion Function({
  Value<String> videoId,
  Value<String> title,
  Value<int?> durationMs,
  Value<int?> releaseYear,
  Value<String?> releaseDate,
  Value<int> playCount,
  Value<int?> remotePlayCount,
  Value<int?> remotePlayCountAt,
  Value<int?> remoteLikeCount,
  Value<int?> remoteLikeCountAt,
  Value<String> rating,
  Value<int> explicit,
  Value<int?> coverArtId,
  Value<int?> squareCoverArtId,
  Value<String?> albumId,
  Value<int?> enrichedAt,
  Value<String?> about,
  Value<String?> aboutSource,
  Value<int?> aboutUpdatedAt,
  Value<String?> releaseSource,
  Value<int?> factsUpdatedAt,
  Value<int> discNumber,
  Value<int?> trackNumber,
  Value<int> updatedAt,
  Value<int> rowid,
});

final class $SongsReferences
    extends BaseReferences<_$LocalDatabase, Songs, Song> {
  $SongsReferences(super.$_db, super.$_table, super.$_typedResult);

  static CoverArt _coverArtIdTable(_$LocalDatabase db) =>
      db.coverArt.createAlias('songs__cover_art_id__cover_art__cover_id');

  $CoverArtProcessedTableManager? get coverArtId {
    final $_column = $_itemColumn<int>('cover_art_id');
    if ($_column == null) return null;
    final manager = $CoverArtTableManager(
      $_db,
      $_db.coverArt,
    ).filter((f) => f.coverId.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_coverArtIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }

  static CoverArt _squareCoverArtIdTable(_$LocalDatabase db) => db.coverArt
      .createAlias('songs__square_cover_art_id__cover_art__cover_id');

  $CoverArtProcessedTableManager? get squareCoverArtId {
    final $_column = $_itemColumn<int>('square_cover_art_id');
    if ($_column == null) return null;
    final manager = $CoverArtTableManager(
      $_db,
      $_db.coverArt,
    ).filter((f) => f.coverId.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_squareCoverArtIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }

  static Albums _albumIdTable(_$LocalDatabase db) =>
      db.albums.createAlias('songs__album_id__albums__album_id');

  $AlbumsProcessedTableManager? get albumId {
    final $_column = $_itemColumn<String>('album_id');
    if ($_column == null) return null;
    final manager = $AlbumsTableManager(
      $_db,
      $_db.albums,
    ).filter((f) => f.albumId.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_albumIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }

  static MultiTypedResultKey<SongArtists, List<SongArtist>>
  _songArtistsRefsTable(_$LocalDatabase db) => MultiTypedResultKey.fromTable(
    db.songArtists,
    aliasName: 'songs__video_id__song_artists__video_id',
  );

  $SongArtistsProcessedTableManager get songArtistsRefs {
    final manager = $SongArtistsTableManager($_db, $_db.songArtists).filter(
      (f) => f.videoId.videoId.sqlEquals($_itemColumn<String>('video_id')!),
    );

    final cache = $_typedResult.readTableOrNull(_songArtistsRefsTable($_db));
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }

  static MultiTypedResultKey<SongGenres, List<SongGenre>> _songGenresRefsTable(
    _$LocalDatabase db,
  ) => MultiTypedResultKey.fromTable(
    db.songGenres,
    aliasName: 'songs__video_id__song_genres__video_id',
  );

  $SongGenresProcessedTableManager get songGenresRefs {
    final manager = $SongGenresTableManager($_db, $_db.songGenres).filter(
      (f) => f.videoId.videoId.sqlEquals($_itemColumn<String>('video_id')!),
    );

    final cache = $_typedResult.readTableOrNull(_songGenresRefsTable($_db));
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }

  static MultiTypedResultKey<Recents, List<Recent>> _recentsRefsTable(
    _$LocalDatabase db,
  ) => MultiTypedResultKey.fromTable(
    db.recents,
    aliasName: 'songs__video_id__recents__video_id',
  );

  $RecentsProcessedTableManager get recentsRefs {
    final manager = $RecentsTableManager($_db, $_db.recents).filter(
      (f) => f.videoId.videoId.sqlEquals($_itemColumn<String>('video_id')!),
    );

    final cache = $_typedResult.readTableOrNull(_recentsRefsTable($_db));
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }
}

class $SongsFilterComposer extends Composer<_$LocalDatabase, Songs> {
  $SongsFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get videoId => $composableBuilder(
    column: $table.videoId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get title => $composableBuilder(
    column: $table.title,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get durationMs => $composableBuilder(
    column: $table.durationMs,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get releaseYear => $composableBuilder(
    column: $table.releaseYear,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get releaseDate => $composableBuilder(
    column: $table.releaseDate,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get playCount => $composableBuilder(
    column: $table.playCount,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get remotePlayCount => $composableBuilder(
    column: $table.remotePlayCount,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get remotePlayCountAt => $composableBuilder(
    column: $table.remotePlayCountAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get remoteLikeCount => $composableBuilder(
    column: $table.remoteLikeCount,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get remoteLikeCountAt => $composableBuilder(
    column: $table.remoteLikeCountAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get rating => $composableBuilder(
    column: $table.rating,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get explicit => $composableBuilder(
    column: $table.explicit,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get enrichedAt => $composableBuilder(
    column: $table.enrichedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get about => $composableBuilder(
    column: $table.about,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get aboutSource => $composableBuilder(
    column: $table.aboutSource,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get aboutUpdatedAt => $composableBuilder(
    column: $table.aboutUpdatedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get releaseSource => $composableBuilder(
    column: $table.releaseSource,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get factsUpdatedAt => $composableBuilder(
    column: $table.factsUpdatedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get discNumber => $composableBuilder(
    column: $table.discNumber,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get trackNumber => $composableBuilder(
    column: $table.trackNumber,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnFilters(column),
  );

  $CoverArtFilterComposer get coverArtId {
    final $CoverArtFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.coverArtId,
      referencedTable: $db.coverArt,
      getReferencedColumn: (t) => t.coverId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $CoverArtFilterComposer(
            $db: $db,
            $table: $db.coverArt,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  $CoverArtFilterComposer get squareCoverArtId {
    final $CoverArtFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.squareCoverArtId,
      referencedTable: $db.coverArt,
      getReferencedColumn: (t) => t.coverId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $CoverArtFilterComposer(
            $db: $db,
            $table: $db.coverArt,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  $AlbumsFilterComposer get albumId {
    final $AlbumsFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.albumId,
      referencedTable: $db.albums,
      getReferencedColumn: (t) => t.albumId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $AlbumsFilterComposer(
            $db: $db,
            $table: $db.albums,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  Expression<bool> songArtistsRefs(
    Expression<bool> Function($SongArtistsFilterComposer f) f,
  ) {
    final $SongArtistsFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.videoId,
      referencedTable: $db.songArtists,
      getReferencedColumn: (t) => t.videoId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $SongArtistsFilterComposer(
            $db: $db,
            $table: $db.songArtists,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<bool> songGenresRefs(
    Expression<bool> Function($SongGenresFilterComposer f) f,
  ) {
    final $SongGenresFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.videoId,
      referencedTable: $db.songGenres,
      getReferencedColumn: (t) => t.videoId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $SongGenresFilterComposer(
            $db: $db,
            $table: $db.songGenres,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<bool> recentsRefs(
    Expression<bool> Function($RecentsFilterComposer f) f,
  ) {
    final $RecentsFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.videoId,
      referencedTable: $db.recents,
      getReferencedColumn: (t) => t.videoId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $RecentsFilterComposer(
            $db: $db,
            $table: $db.recents,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $SongsOrderingComposer extends Composer<_$LocalDatabase, Songs> {
  $SongsOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get videoId => $composableBuilder(
    column: $table.videoId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get title => $composableBuilder(
    column: $table.title,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get durationMs => $composableBuilder(
    column: $table.durationMs,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get releaseYear => $composableBuilder(
    column: $table.releaseYear,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get releaseDate => $composableBuilder(
    column: $table.releaseDate,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get playCount => $composableBuilder(
    column: $table.playCount,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get remotePlayCount => $composableBuilder(
    column: $table.remotePlayCount,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get remotePlayCountAt => $composableBuilder(
    column: $table.remotePlayCountAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get remoteLikeCount => $composableBuilder(
    column: $table.remoteLikeCount,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get remoteLikeCountAt => $composableBuilder(
    column: $table.remoteLikeCountAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get rating => $composableBuilder(
    column: $table.rating,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get explicit => $composableBuilder(
    column: $table.explicit,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get enrichedAt => $composableBuilder(
    column: $table.enrichedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get about => $composableBuilder(
    column: $table.about,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get aboutSource => $composableBuilder(
    column: $table.aboutSource,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get aboutUpdatedAt => $composableBuilder(
    column: $table.aboutUpdatedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get releaseSource => $composableBuilder(
    column: $table.releaseSource,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get factsUpdatedAt => $composableBuilder(
    column: $table.factsUpdatedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get discNumber => $composableBuilder(
    column: $table.discNumber,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get trackNumber => $composableBuilder(
    column: $table.trackNumber,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnOrderings(column),
  );

  $CoverArtOrderingComposer get coverArtId {
    final $CoverArtOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.coverArtId,
      referencedTable: $db.coverArt,
      getReferencedColumn: (t) => t.coverId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $CoverArtOrderingComposer(
            $db: $db,
            $table: $db.coverArt,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  $CoverArtOrderingComposer get squareCoverArtId {
    final $CoverArtOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.squareCoverArtId,
      referencedTable: $db.coverArt,
      getReferencedColumn: (t) => t.coverId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $CoverArtOrderingComposer(
            $db: $db,
            $table: $db.coverArt,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  $AlbumsOrderingComposer get albumId {
    final $AlbumsOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.albumId,
      referencedTable: $db.albums,
      getReferencedColumn: (t) => t.albumId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $AlbumsOrderingComposer(
            $db: $db,
            $table: $db.albums,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $SongsAnnotationComposer extends Composer<_$LocalDatabase, Songs> {
  $SongsAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get videoId =>
      $composableBuilder(column: $table.videoId, builder: (column) => column);

  GeneratedColumn<String> get title =>
      $composableBuilder(column: $table.title, builder: (column) => column);

  GeneratedColumn<int> get durationMs => $composableBuilder(
    column: $table.durationMs,
    builder: (column) => column,
  );

  GeneratedColumn<int> get releaseYear => $composableBuilder(
    column: $table.releaseYear,
    builder: (column) => column,
  );

  GeneratedColumn<String> get releaseDate => $composableBuilder(
    column: $table.releaseDate,
    builder: (column) => column,
  );

  GeneratedColumn<int> get playCount =>
      $composableBuilder(column: $table.playCount, builder: (column) => column);

  GeneratedColumn<int> get remotePlayCount => $composableBuilder(
    column: $table.remotePlayCount,
    builder: (column) => column,
  );

  GeneratedColumn<int> get remotePlayCountAt => $composableBuilder(
    column: $table.remotePlayCountAt,
    builder: (column) => column,
  );

  GeneratedColumn<int> get remoteLikeCount => $composableBuilder(
    column: $table.remoteLikeCount,
    builder: (column) => column,
  );

  GeneratedColumn<int> get remoteLikeCountAt => $composableBuilder(
    column: $table.remoteLikeCountAt,
    builder: (column) => column,
  );

  GeneratedColumn<String> get rating =>
      $composableBuilder(column: $table.rating, builder: (column) => column);

  GeneratedColumn<int> get explicit =>
      $composableBuilder(column: $table.explicit, builder: (column) => column);

  GeneratedColumn<int> get enrichedAt => $composableBuilder(
    column: $table.enrichedAt,
    builder: (column) => column,
  );

  GeneratedColumn<String> get about =>
      $composableBuilder(column: $table.about, builder: (column) => column);

  GeneratedColumn<String> get aboutSource => $composableBuilder(
    column: $table.aboutSource,
    builder: (column) => column,
  );

  GeneratedColumn<int> get aboutUpdatedAt => $composableBuilder(
    column: $table.aboutUpdatedAt,
    builder: (column) => column,
  );

  GeneratedColumn<String> get releaseSource => $composableBuilder(
    column: $table.releaseSource,
    builder: (column) => column,
  );

  GeneratedColumn<int> get factsUpdatedAt => $composableBuilder(
    column: $table.factsUpdatedAt,
    builder: (column) => column,
  );

  GeneratedColumn<int> get discNumber => $composableBuilder(
    column: $table.discNumber,
    builder: (column) => column,
  );

  GeneratedColumn<int> get trackNumber => $composableBuilder(
    column: $table.trackNumber,
    builder: (column) => column,
  );

  GeneratedColumn<int> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);

  $CoverArtAnnotationComposer get coverArtId {
    final $CoverArtAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.coverArtId,
      referencedTable: $db.coverArt,
      getReferencedColumn: (t) => t.coverId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $CoverArtAnnotationComposer(
            $db: $db,
            $table: $db.coverArt,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  $CoverArtAnnotationComposer get squareCoverArtId {
    final $CoverArtAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.squareCoverArtId,
      referencedTable: $db.coverArt,
      getReferencedColumn: (t) => t.coverId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $CoverArtAnnotationComposer(
            $db: $db,
            $table: $db.coverArt,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  $AlbumsAnnotationComposer get albumId {
    final $AlbumsAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.albumId,
      referencedTable: $db.albums,
      getReferencedColumn: (t) => t.albumId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $AlbumsAnnotationComposer(
            $db: $db,
            $table: $db.albums,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  Expression<T> songArtistsRefs<T extends Object>(
    Expression<T> Function($SongArtistsAnnotationComposer a) f,
  ) {
    final $SongArtistsAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.videoId,
      referencedTable: $db.songArtists,
      getReferencedColumn: (t) => t.videoId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $SongArtistsAnnotationComposer(
            $db: $db,
            $table: $db.songArtists,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<T> songGenresRefs<T extends Object>(
    Expression<T> Function($SongGenresAnnotationComposer a) f,
  ) {
    final $SongGenresAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.videoId,
      referencedTable: $db.songGenres,
      getReferencedColumn: (t) => t.videoId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $SongGenresAnnotationComposer(
            $db: $db,
            $table: $db.songGenres,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<T> recentsRefs<T extends Object>(
    Expression<T> Function($RecentsAnnotationComposer a) f,
  ) {
    final $RecentsAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.videoId,
      referencedTable: $db.recents,
      getReferencedColumn: (t) => t.videoId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $RecentsAnnotationComposer(
            $db: $db,
            $table: $db.recents,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $SongsTableManager
    extends
        RootTableManager<
          _$LocalDatabase,
          Songs,
          Song,
          $SongsFilterComposer,
          $SongsOrderingComposer,
          $SongsAnnotationComposer,
          $SongsCreateCompanionBuilder,
          $SongsUpdateCompanionBuilder,
          (Song, $SongsReferences),
          Song,
          PrefetchHooks Function({
            bool coverArtId,
            bool squareCoverArtId,
            bool albumId,
            bool songArtistsRefs,
            bool songGenresRefs,
            bool recentsRefs,
          })
        > {
  $SongsTableManager(_$LocalDatabase db, Songs table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $SongsFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $SongsOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $SongsAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> videoId = const Value.absent(),
                Value<String> title = const Value.absent(),
                Value<int?> durationMs = const Value.absent(),
                Value<int?> releaseYear = const Value.absent(),
                Value<String?> releaseDate = const Value.absent(),
                Value<int> playCount = const Value.absent(),
                Value<int?> remotePlayCount = const Value.absent(),
                Value<int?> remotePlayCountAt = const Value.absent(),
                Value<int?> remoteLikeCount = const Value.absent(),
                Value<int?> remoteLikeCountAt = const Value.absent(),
                Value<String> rating = const Value.absent(),
                Value<int> explicit = const Value.absent(),
                Value<int?> coverArtId = const Value.absent(),
                Value<int?> squareCoverArtId = const Value.absent(),
                Value<String?> albumId = const Value.absent(),
                Value<int?> enrichedAt = const Value.absent(),
                Value<String?> about = const Value.absent(),
                Value<String?> aboutSource = const Value.absent(),
                Value<int?> aboutUpdatedAt = const Value.absent(),
                Value<String?> releaseSource = const Value.absent(),
                Value<int?> factsUpdatedAt = const Value.absent(),
                Value<int> discNumber = const Value.absent(),
                Value<int?> trackNumber = const Value.absent(),
                Value<int> updatedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => SongsCompanion(
                videoId: videoId,
                title: title,
                durationMs: durationMs,
                releaseYear: releaseYear,
                releaseDate: releaseDate,
                playCount: playCount,
                remotePlayCount: remotePlayCount,
                remotePlayCountAt: remotePlayCountAt,
                remoteLikeCount: remoteLikeCount,
                remoteLikeCountAt: remoteLikeCountAt,
                rating: rating,
                explicit: explicit,
                coverArtId: coverArtId,
                squareCoverArtId: squareCoverArtId,
                albumId: albumId,
                enrichedAt: enrichedAt,
                about: about,
                aboutSource: aboutSource,
                aboutUpdatedAt: aboutUpdatedAt,
                releaseSource: releaseSource,
                factsUpdatedAt: factsUpdatedAt,
                discNumber: discNumber,
                trackNumber: trackNumber,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String videoId,
                required String title,
                Value<int?> durationMs = const Value.absent(),
                Value<int?> releaseYear = const Value.absent(),
                Value<String?> releaseDate = const Value.absent(),
                Value<int> playCount = const Value.absent(),
                Value<int?> remotePlayCount = const Value.absent(),
                Value<int?> remotePlayCountAt = const Value.absent(),
                Value<int?> remoteLikeCount = const Value.absent(),
                Value<int?> remoteLikeCountAt = const Value.absent(),
                Value<String> rating = const Value.absent(),
                Value<int> explicit = const Value.absent(),
                Value<int?> coverArtId = const Value.absent(),
                Value<int?> squareCoverArtId = const Value.absent(),
                Value<String?> albumId = const Value.absent(),
                Value<int?> enrichedAt = const Value.absent(),
                Value<String?> about = const Value.absent(),
                Value<String?> aboutSource = const Value.absent(),
                Value<int?> aboutUpdatedAt = const Value.absent(),
                Value<String?> releaseSource = const Value.absent(),
                Value<int?> factsUpdatedAt = const Value.absent(),
                Value<int> discNumber = const Value.absent(),
                Value<int?> trackNumber = const Value.absent(),
                required int updatedAt,
                Value<int> rowid = const Value.absent(),
              }) => SongsCompanion.insert(
                videoId: videoId,
                title: title,
                durationMs: durationMs,
                releaseYear: releaseYear,
                releaseDate: releaseDate,
                playCount: playCount,
                remotePlayCount: remotePlayCount,
                remotePlayCountAt: remotePlayCountAt,
                remoteLikeCount: remoteLikeCount,
                remoteLikeCountAt: remoteLikeCountAt,
                rating: rating,
                explicit: explicit,
                coverArtId: coverArtId,
                squareCoverArtId: squareCoverArtId,
                albumId: albumId,
                enrichedAt: enrichedAt,
                about: about,
                aboutSource: aboutSource,
                aboutUpdatedAt: aboutUpdatedAt,
                releaseSource: releaseSource,
                factsUpdatedAt: factsUpdatedAt,
                discNumber: discNumber,
                trackNumber: trackNumber,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<Songs, Song>(table),
                  $SongsReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback:
              ({
                coverArtId = false,
                squareCoverArtId = false,
                albumId = false,
                songArtistsRefs = false,
                songGenresRefs = false,
                recentsRefs = false,
              }) {
                return PrefetchHooks(
                  db: db,
                  explicitlyWatchedTables: [
                    if (songArtistsRefs) db.songArtists,
                    if (songGenresRefs) db.songGenres,
                    if (recentsRefs) db.recents,
                  ],
                  addJoins:
                      <
                        T extends TableManagerState<
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic
                        >
                      >(state) {
                        if (coverArtId) {
                          state = state.withJoin(
                            currentTable: table,
                            currentColumn: table.coverArtId,
                            referencedTable: $SongsReferences._coverArtIdTable(
                              db,
                            ),
                            referencedColumn: $SongsReferences
                                ._coverArtIdTable(db)
                                .coverId,
                          ) as T;
                        }
                        if (squareCoverArtId) {
                          state = state.withJoin(
                            currentTable: table,
                            currentColumn: table.squareCoverArtId,
                            referencedTable: $SongsReferences
                                ._squareCoverArtIdTable(db),
                            referencedColumn: $SongsReferences
                                ._squareCoverArtIdTable(db)
                                .coverId,
                          ) as T;
                        }
                        if (albumId) {
                          state = state.withJoin(
                            currentTable: table,
                            currentColumn: table.albumId,
                            referencedTable: $SongsReferences._albumIdTable(db),
                            referencedColumn: $SongsReferences
                                ._albumIdTable(db)
                                .albumId,
                          ) as T;
                        }

                        return state;
                      },
                  getPrefetchedDataCallback: (items) async {
                    return [
                      if (songArtistsRefs)
                        await $_getPrefetchedDataByColumns<
                          Song,
                          Songs,
                          SongArtist,
                          SongArtists
                        >(
                          currentTable: table,
                          referencedTable: $SongsReferences
                              ._songArtistsRefsTable(db),
                          managerFromTypedResult: (p0) =>
                              $SongsReferences(db, table, p0).songArtistsRefs,
                          currentColumn: 'video_id',
                          referencedColumn: 'video_id',
                          typedResults: items,
                        ),
                      if (songGenresRefs)
                        await $_getPrefetchedDataByColumns<
                          Song,
                          Songs,
                          SongGenre,
                          SongGenres
                        >(
                          currentTable: table,
                          referencedTable: $SongsReferences
                              ._songGenresRefsTable(db),
                          managerFromTypedResult: (p0) =>
                              $SongsReferences(db, table, p0).songGenresRefs,
                          currentColumn: 'video_id',
                          referencedColumn: 'video_id',
                          typedResults: items,
                        ),
                      if (recentsRefs)
                        await $_getPrefetchedDataByColumns<
                          Song,
                          Songs,
                          Recent,
                          Recents
                        >(
                          currentTable: table,
                          referencedTable: $SongsReferences._recentsRefsTable(
                            db,
                          ),
                          managerFromTypedResult: (p0) =>
                              $SongsReferences(db, table, p0).recentsRefs,
                          currentColumn: 'video_id',
                          referencedColumn: 'video_id',
                          typedResults: items,
                        ),
                    ];
                  },
                );
              },
        ),
      );
}

typedef $SongsProcessedTableManager =
    ProcessedTableManager<
      _$LocalDatabase,
      Songs,
      Song,
      $SongsFilterComposer,
      $SongsOrderingComposer,
      $SongsAnnotationComposer,
      $SongsCreateCompanionBuilder,
      $SongsUpdateCompanionBuilder,
      (Song, $SongsReferences),
      Song,
      PrefetchHooks Function({
        bool coverArtId,
        bool squareCoverArtId,
        bool albumId,
        bool songArtistsRefs,
        bool songGenresRefs,
        bool recentsRefs,
      })
    >;
typedef $SongArtistsCreateCompanionBuilder = SongArtistsCompanion Function({
  required String videoId,
  required int position,
  required String artistId,
  Value<int> rowid,
});
typedef $SongArtistsUpdateCompanionBuilder = SongArtistsCompanion Function({
  Value<String> videoId,
  Value<int> position,
  Value<String> artistId,
  Value<int> rowid,
});

final class $SongArtistsReferences
    extends BaseReferences<_$LocalDatabase, SongArtists, SongArtist> {
  $SongArtistsReferences(super.$_db, super.$_table, super.$_typedResult);

  static Songs _videoIdTable(_$LocalDatabase db) =>
      db.songs.createAlias('song_artists__video_id__songs__video_id');

  $SongsProcessedTableManager get videoId {
    final $_column = $_itemColumn<String>('video_id')!;

    final manager = $SongsTableManager(
      $_db,
      $_db.songs,
    ).filter((f) => f.videoId.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_videoIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }

  static Artists _artistIdTable(_$LocalDatabase db) =>
      db.artists.createAlias('song_artists__artist_id__artists__artist_id');

  $ArtistsProcessedTableManager get artistId {
    final $_column = $_itemColumn<String>('artist_id')!;

    final manager = $ArtistsTableManager(
      $_db,
      $_db.artists,
    ).filter((f) => f.artistId.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_artistIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }
}

class $SongArtistsFilterComposer
    extends Composer<_$LocalDatabase, SongArtists> {
  $SongArtistsFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get position => $composableBuilder(
    column: $table.position,
    builder: (column) => ColumnFilters(column),
  );

  $SongsFilterComposer get videoId {
    final $SongsFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.videoId,
      referencedTable: $db.songs,
      getReferencedColumn: (t) => t.videoId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $SongsFilterComposer(
            $db: $db,
            $table: $db.songs,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  $ArtistsFilterComposer get artistId {
    final $ArtistsFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.artistId,
      referencedTable: $db.artists,
      getReferencedColumn: (t) => t.artistId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $ArtistsFilterComposer(
            $db: $db,
            $table: $db.artists,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $SongArtistsOrderingComposer
    extends Composer<_$LocalDatabase, SongArtists> {
  $SongArtistsOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get position => $composableBuilder(
    column: $table.position,
    builder: (column) => ColumnOrderings(column),
  );

  $SongsOrderingComposer get videoId {
    final $SongsOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.videoId,
      referencedTable: $db.songs,
      getReferencedColumn: (t) => t.videoId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $SongsOrderingComposer(
            $db: $db,
            $table: $db.songs,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  $ArtistsOrderingComposer get artistId {
    final $ArtistsOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.artistId,
      referencedTable: $db.artists,
      getReferencedColumn: (t) => t.artistId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $ArtistsOrderingComposer(
            $db: $db,
            $table: $db.artists,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $SongArtistsAnnotationComposer
    extends Composer<_$LocalDatabase, SongArtists> {
  $SongArtistsAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get position =>
      $composableBuilder(column: $table.position, builder: (column) => column);

  $SongsAnnotationComposer get videoId {
    final $SongsAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.videoId,
      referencedTable: $db.songs,
      getReferencedColumn: (t) => t.videoId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $SongsAnnotationComposer(
            $db: $db,
            $table: $db.songs,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  $ArtistsAnnotationComposer get artistId {
    final $ArtistsAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.artistId,
      referencedTable: $db.artists,
      getReferencedColumn: (t) => t.artistId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $ArtistsAnnotationComposer(
            $db: $db,
            $table: $db.artists,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $SongArtistsTableManager
    extends
        RootTableManager<
          _$LocalDatabase,
          SongArtists,
          SongArtist,
          $SongArtistsFilterComposer,
          $SongArtistsOrderingComposer,
          $SongArtistsAnnotationComposer,
          $SongArtistsCreateCompanionBuilder,
          $SongArtistsUpdateCompanionBuilder,
          (SongArtist, $SongArtistsReferences),
          SongArtist,
          PrefetchHooks Function({bool videoId, bool artistId})
        > {
  $SongArtistsTableManager(_$LocalDatabase db, SongArtists table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $SongArtistsFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $SongArtistsOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $SongArtistsAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> videoId = const Value.absent(),
                Value<int> position = const Value.absent(),
                Value<String> artistId = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => SongArtistsCompanion(
                videoId: videoId,
                position: position,
                artistId: artistId,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String videoId,
                required int position,
                required String artistId,
                Value<int> rowid = const Value.absent(),
              }) => SongArtistsCompanion.insert(
                videoId: videoId,
                position: position,
                artistId: artistId,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<SongArtists, SongArtist>(table),
                  $SongArtistsReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({videoId = false, artistId = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (videoId) {
                      state = state.withJoin(
                        currentTable: table,
                        currentColumn: table.videoId,
                        referencedTable: $SongArtistsReferences._videoIdTable(
                          db,
                        ),
                        referencedColumn: $SongArtistsReferences
                            ._videoIdTable(db)
                            .videoId,
                      ) as T;
                    }
                    if (artistId) {
                      state = state.withJoin(
                        currentTable: table,
                        currentColumn: table.artistId,
                        referencedTable: $SongArtistsReferences._artistIdTable(
                          db,
                        ),
                        referencedColumn: $SongArtistsReferences
                            ._artistIdTable(db)
                            .artistId,
                      ) as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $SongArtistsProcessedTableManager =
    ProcessedTableManager<
      _$LocalDatabase,
      SongArtists,
      SongArtist,
      $SongArtistsFilterComposer,
      $SongArtistsOrderingComposer,
      $SongArtistsAnnotationComposer,
      $SongArtistsCreateCompanionBuilder,
      $SongArtistsUpdateCompanionBuilder,
      (SongArtist, $SongArtistsReferences),
      SongArtist,
      PrefetchHooks Function({bool videoId, bool artistId})
    >;
typedef $AlbumArtistsCreateCompanionBuilder = AlbumArtistsCompanion Function({
  required String albumId,
  required int position,
  required String artistId,
  Value<int> rowid,
});
typedef $AlbumArtistsUpdateCompanionBuilder = AlbumArtistsCompanion Function({
  Value<String> albumId,
  Value<int> position,
  Value<String> artistId,
  Value<int> rowid,
});

final class $AlbumArtistsReferences
    extends BaseReferences<_$LocalDatabase, AlbumArtists, AlbumArtist> {
  $AlbumArtistsReferences(super.$_db, super.$_table, super.$_typedResult);

  static Albums _albumIdTable(_$LocalDatabase db) =>
      db.albums.createAlias('album_artists__album_id__albums__album_id');

  $AlbumsProcessedTableManager get albumId {
    final $_column = $_itemColumn<String>('album_id')!;

    final manager = $AlbumsTableManager(
      $_db,
      $_db.albums,
    ).filter((f) => f.albumId.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_albumIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }

  static Artists _artistIdTable(_$LocalDatabase db) =>
      db.artists.createAlias('album_artists__artist_id__artists__artist_id');

  $ArtistsProcessedTableManager get artistId {
    final $_column = $_itemColumn<String>('artist_id')!;

    final manager = $ArtistsTableManager(
      $_db,
      $_db.artists,
    ).filter((f) => f.artistId.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_artistIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }
}

class $AlbumArtistsFilterComposer
    extends Composer<_$LocalDatabase, AlbumArtists> {
  $AlbumArtistsFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get position => $composableBuilder(
    column: $table.position,
    builder: (column) => ColumnFilters(column),
  );

  $AlbumsFilterComposer get albumId {
    final $AlbumsFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.albumId,
      referencedTable: $db.albums,
      getReferencedColumn: (t) => t.albumId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $AlbumsFilterComposer(
            $db: $db,
            $table: $db.albums,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  $ArtistsFilterComposer get artistId {
    final $ArtistsFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.artistId,
      referencedTable: $db.artists,
      getReferencedColumn: (t) => t.artistId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $ArtistsFilterComposer(
            $db: $db,
            $table: $db.artists,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $AlbumArtistsOrderingComposer
    extends Composer<_$LocalDatabase, AlbumArtists> {
  $AlbumArtistsOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get position => $composableBuilder(
    column: $table.position,
    builder: (column) => ColumnOrderings(column),
  );

  $AlbumsOrderingComposer get albumId {
    final $AlbumsOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.albumId,
      referencedTable: $db.albums,
      getReferencedColumn: (t) => t.albumId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $AlbumsOrderingComposer(
            $db: $db,
            $table: $db.albums,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  $ArtistsOrderingComposer get artistId {
    final $ArtistsOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.artistId,
      referencedTable: $db.artists,
      getReferencedColumn: (t) => t.artistId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $ArtistsOrderingComposer(
            $db: $db,
            $table: $db.artists,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $AlbumArtistsAnnotationComposer
    extends Composer<_$LocalDatabase, AlbumArtists> {
  $AlbumArtistsAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get position =>
      $composableBuilder(column: $table.position, builder: (column) => column);

  $AlbumsAnnotationComposer get albumId {
    final $AlbumsAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.albumId,
      referencedTable: $db.albums,
      getReferencedColumn: (t) => t.albumId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $AlbumsAnnotationComposer(
            $db: $db,
            $table: $db.albums,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  $ArtistsAnnotationComposer get artistId {
    final $ArtistsAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.artistId,
      referencedTable: $db.artists,
      getReferencedColumn: (t) => t.artistId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $ArtistsAnnotationComposer(
            $db: $db,
            $table: $db.artists,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $AlbumArtistsTableManager
    extends
        RootTableManager<
          _$LocalDatabase,
          AlbumArtists,
          AlbumArtist,
          $AlbumArtistsFilterComposer,
          $AlbumArtistsOrderingComposer,
          $AlbumArtistsAnnotationComposer,
          $AlbumArtistsCreateCompanionBuilder,
          $AlbumArtistsUpdateCompanionBuilder,
          (AlbumArtist, $AlbumArtistsReferences),
          AlbumArtist,
          PrefetchHooks Function({bool albumId, bool artistId})
        > {
  $AlbumArtistsTableManager(_$LocalDatabase db, AlbumArtists table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $AlbumArtistsFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $AlbumArtistsOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $AlbumArtistsAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> albumId = const Value.absent(),
                Value<int> position = const Value.absent(),
                Value<String> artistId = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => AlbumArtistsCompanion(
                albumId: albumId,
                position: position,
                artistId: artistId,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String albumId,
                required int position,
                required String artistId,
                Value<int> rowid = const Value.absent(),
              }) => AlbumArtistsCompanion.insert(
                albumId: albumId,
                position: position,
                artistId: artistId,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<AlbumArtists, AlbumArtist>(table),
                  $AlbumArtistsReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({albumId = false, artistId = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (albumId) {
                      state = state.withJoin(
                        currentTable: table,
                        currentColumn: table.albumId,
                        referencedTable: $AlbumArtistsReferences._albumIdTable(
                          db,
                        ),
                        referencedColumn: $AlbumArtistsReferences
                            ._albumIdTable(db)
                            .albumId,
                      ) as T;
                    }
                    if (artistId) {
                      state = state.withJoin(
                        currentTable: table,
                        currentColumn: table.artistId,
                        referencedTable: $AlbumArtistsReferences._artistIdTable(
                          db,
                        ),
                        referencedColumn: $AlbumArtistsReferences
                            ._artistIdTable(db)
                            .artistId,
                      ) as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $AlbumArtistsProcessedTableManager =
    ProcessedTableManager<
      _$LocalDatabase,
      AlbumArtists,
      AlbumArtist,
      $AlbumArtistsFilterComposer,
      $AlbumArtistsOrderingComposer,
      $AlbumArtistsAnnotationComposer,
      $AlbumArtistsCreateCompanionBuilder,
      $AlbumArtistsUpdateCompanionBuilder,
      (AlbumArtist, $AlbumArtistsReferences),
      AlbumArtist,
      PrefetchHooks Function({bool albumId, bool artistId})
    >;
typedef $GenresCreateCompanionBuilder = GenresCompanion Function({
  required String genreId,
  required String name,
  Value<int> rowid,
});
typedef $GenresUpdateCompanionBuilder = GenresCompanion Function({
  Value<String> genreId,
  Value<String> name,
  Value<int> rowid,
});

final class $GenresReferences
    extends BaseReferences<_$LocalDatabase, Genres, Genre> {
  $GenresReferences(super.$_db, super.$_table, super.$_typedResult);

  static MultiTypedResultKey<SongGenres, List<SongGenre>> _songGenresRefsTable(
    _$LocalDatabase db,
  ) => MultiTypedResultKey.fromTable(
    db.songGenres,
    aliasName: 'genres__genre_id__song_genres__genre_id',
  );

  $SongGenresProcessedTableManager get songGenresRefs {
    final manager = $SongGenresTableManager($_db, $_db.songGenres).filter(
      (f) => f.genreId.genreId.sqlEquals($_itemColumn<String>('genre_id')!),
    );

    final cache = $_typedResult.readTableOrNull(_songGenresRefsTable($_db));
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }

  static MultiTypedResultKey<AlbumGenres, List<AlbumGenre>>
  _albumGenresRefsTable(_$LocalDatabase db) => MultiTypedResultKey.fromTable(
    db.albumGenres,
    aliasName: 'genres__genre_id__album_genres__genre_id',
  );

  $AlbumGenresProcessedTableManager get albumGenresRefs {
    final manager = $AlbumGenresTableManager($_db, $_db.albumGenres).filter(
      (f) => f.genreId.genreId.sqlEquals($_itemColumn<String>('genre_id')!),
    );

    final cache = $_typedResult.readTableOrNull(_albumGenresRefsTable($_db));
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }
}

class $GenresFilterComposer extends Composer<_$LocalDatabase, Genres> {
  $GenresFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get genreId => $composableBuilder(
    column: $table.genreId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnFilters(column),
  );

  Expression<bool> songGenresRefs(
    Expression<bool> Function($SongGenresFilterComposer f) f,
  ) {
    final $SongGenresFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.genreId,
      referencedTable: $db.songGenres,
      getReferencedColumn: (t) => t.genreId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $SongGenresFilterComposer(
            $db: $db,
            $table: $db.songGenres,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<bool> albumGenresRefs(
    Expression<bool> Function($AlbumGenresFilterComposer f) f,
  ) {
    final $AlbumGenresFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.genreId,
      referencedTable: $db.albumGenres,
      getReferencedColumn: (t) => t.genreId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $AlbumGenresFilterComposer(
            $db: $db,
            $table: $db.albumGenres,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $GenresOrderingComposer extends Composer<_$LocalDatabase, Genres> {
  $GenresOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get genreId => $composableBuilder(
    column: $table.genreId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnOrderings(column),
  );
}

class $GenresAnnotationComposer extends Composer<_$LocalDatabase, Genres> {
  $GenresAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get genreId =>
      $composableBuilder(column: $table.genreId, builder: (column) => column);

  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  Expression<T> songGenresRefs<T extends Object>(
    Expression<T> Function($SongGenresAnnotationComposer a) f,
  ) {
    final $SongGenresAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.genreId,
      referencedTable: $db.songGenres,
      getReferencedColumn: (t) => t.genreId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $SongGenresAnnotationComposer(
            $db: $db,
            $table: $db.songGenres,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<T> albumGenresRefs<T extends Object>(
    Expression<T> Function($AlbumGenresAnnotationComposer a) f,
  ) {
    final $AlbumGenresAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.genreId,
      referencedTable: $db.albumGenres,
      getReferencedColumn: (t) => t.genreId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $AlbumGenresAnnotationComposer(
            $db: $db,
            $table: $db.albumGenres,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $GenresTableManager
    extends
        RootTableManager<
          _$LocalDatabase,
          Genres,
          Genre,
          $GenresFilterComposer,
          $GenresOrderingComposer,
          $GenresAnnotationComposer,
          $GenresCreateCompanionBuilder,
          $GenresUpdateCompanionBuilder,
          (Genre, $GenresReferences),
          Genre,
          PrefetchHooks Function({bool songGenresRefs, bool albumGenresRefs})
        > {
  $GenresTableManager(_$LocalDatabase db, Genres table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $GenresFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $GenresOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $GenresAnnotationComposer($db: db, $table: table),
          updateCompanionCallback: ({
            Value<String> genreId = const Value.absent(),
            Value<String> name = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) => GenresCompanion(genreId: genreId, name: name, rowid: rowid),
          createCompanionCallback:
              ({
                required String genreId,
                required String name,
                Value<int> rowid = const Value.absent(),
              }) => GenresCompanion.insert(
                genreId: genreId,
                name: name,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<Genres, Genre>(table),
                  $GenresReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback:
              ({songGenresRefs = false, albumGenresRefs = false}) {
                return PrefetchHooks(
                  db: db,
                  explicitlyWatchedTables: [
                    if (songGenresRefs) db.songGenres,
                    if (albumGenresRefs) db.albumGenres,
                  ],
                  addJoins: null,
                  getPrefetchedDataCallback: (items) async {
                    return [
                      if (songGenresRefs)
                        await $_getPrefetchedDataByColumns<
                          Genre,
                          Genres,
                          SongGenre,
                          SongGenres
                        >(
                          currentTable: table,
                          referencedTable: $GenresReferences
                              ._songGenresRefsTable(db),
                          managerFromTypedResult: (p0) =>
                              $GenresReferences(db, table, p0).songGenresRefs,
                          currentColumn: 'genre_id',
                          referencedColumn: 'genre_id',
                          typedResults: items,
                        ),
                      if (albumGenresRefs)
                        await $_getPrefetchedDataByColumns<
                          Genre,
                          Genres,
                          AlbumGenre,
                          AlbumGenres
                        >(
                          currentTable: table,
                          referencedTable: $GenresReferences
                              ._albumGenresRefsTable(db),
                          managerFromTypedResult: (p0) =>
                              $GenresReferences(db, table, p0).albumGenresRefs,
                          currentColumn: 'genre_id',
                          referencedColumn: 'genre_id',
                          typedResults: items,
                        ),
                    ];
                  },
                );
              },
        ),
      );
}

typedef $GenresProcessedTableManager =
    ProcessedTableManager<
      _$LocalDatabase,
      Genres,
      Genre,
      $GenresFilterComposer,
      $GenresOrderingComposer,
      $GenresAnnotationComposer,
      $GenresCreateCompanionBuilder,
      $GenresUpdateCompanionBuilder,
      (Genre, $GenresReferences),
      Genre,
      PrefetchHooks Function({bool songGenresRefs, bool albumGenresRefs})
    >;
typedef $SongGenresCreateCompanionBuilder = SongGenresCompanion Function({
  required String videoId,
  required String genreId,
  required int position,
  Value<int> rowid,
});
typedef $SongGenresUpdateCompanionBuilder = SongGenresCompanion Function({
  Value<String> videoId,
  Value<String> genreId,
  Value<int> position,
  Value<int> rowid,
});

final class $SongGenresReferences
    extends BaseReferences<_$LocalDatabase, SongGenres, SongGenre> {
  $SongGenresReferences(super.$_db, super.$_table, super.$_typedResult);

  static Songs _videoIdTable(_$LocalDatabase db) =>
      db.songs.createAlias('song_genres__video_id__songs__video_id');

  $SongsProcessedTableManager get videoId {
    final $_column = $_itemColumn<String>('video_id')!;

    final manager = $SongsTableManager(
      $_db,
      $_db.songs,
    ).filter((f) => f.videoId.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_videoIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }

  static Genres _genreIdTable(_$LocalDatabase db) =>
      db.genres.createAlias('song_genres__genre_id__genres__genre_id');

  $GenresProcessedTableManager get genreId {
    final $_column = $_itemColumn<String>('genre_id')!;

    final manager = $GenresTableManager(
      $_db,
      $_db.genres,
    ).filter((f) => f.genreId.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_genreIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }
}

class $SongGenresFilterComposer extends Composer<_$LocalDatabase, SongGenres> {
  $SongGenresFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get position => $composableBuilder(
    column: $table.position,
    builder: (column) => ColumnFilters(column),
  );

  $SongsFilterComposer get videoId {
    final $SongsFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.videoId,
      referencedTable: $db.songs,
      getReferencedColumn: (t) => t.videoId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $SongsFilterComposer(
            $db: $db,
            $table: $db.songs,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  $GenresFilterComposer get genreId {
    final $GenresFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.genreId,
      referencedTable: $db.genres,
      getReferencedColumn: (t) => t.genreId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $GenresFilterComposer(
            $db: $db,
            $table: $db.genres,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $SongGenresOrderingComposer
    extends Composer<_$LocalDatabase, SongGenres> {
  $SongGenresOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get position => $composableBuilder(
    column: $table.position,
    builder: (column) => ColumnOrderings(column),
  );

  $SongsOrderingComposer get videoId {
    final $SongsOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.videoId,
      referencedTable: $db.songs,
      getReferencedColumn: (t) => t.videoId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $SongsOrderingComposer(
            $db: $db,
            $table: $db.songs,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  $GenresOrderingComposer get genreId {
    final $GenresOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.genreId,
      referencedTable: $db.genres,
      getReferencedColumn: (t) => t.genreId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $GenresOrderingComposer(
            $db: $db,
            $table: $db.genres,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $SongGenresAnnotationComposer
    extends Composer<_$LocalDatabase, SongGenres> {
  $SongGenresAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get position =>
      $composableBuilder(column: $table.position, builder: (column) => column);

  $SongsAnnotationComposer get videoId {
    final $SongsAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.videoId,
      referencedTable: $db.songs,
      getReferencedColumn: (t) => t.videoId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $SongsAnnotationComposer(
            $db: $db,
            $table: $db.songs,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  $GenresAnnotationComposer get genreId {
    final $GenresAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.genreId,
      referencedTable: $db.genres,
      getReferencedColumn: (t) => t.genreId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $GenresAnnotationComposer(
            $db: $db,
            $table: $db.genres,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $SongGenresTableManager
    extends
        RootTableManager<
          _$LocalDatabase,
          SongGenres,
          SongGenre,
          $SongGenresFilterComposer,
          $SongGenresOrderingComposer,
          $SongGenresAnnotationComposer,
          $SongGenresCreateCompanionBuilder,
          $SongGenresUpdateCompanionBuilder,
          (SongGenre, $SongGenresReferences),
          SongGenre,
          PrefetchHooks Function({bool videoId, bool genreId})
        > {
  $SongGenresTableManager(_$LocalDatabase db, SongGenres table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $SongGenresFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $SongGenresOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $SongGenresAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> videoId = const Value.absent(),
                Value<String> genreId = const Value.absent(),
                Value<int> position = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => SongGenresCompanion(
                videoId: videoId,
                genreId: genreId,
                position: position,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String videoId,
                required String genreId,
                required int position,
                Value<int> rowid = const Value.absent(),
              }) => SongGenresCompanion.insert(
                videoId: videoId,
                genreId: genreId,
                position: position,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<SongGenres, SongGenre>(table),
                  $SongGenresReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({videoId = false, genreId = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (videoId) {
                      state = state.withJoin(
                        currentTable: table,
                        currentColumn: table.videoId,
                        referencedTable: $SongGenresReferences._videoIdTable(
                          db,
                        ),
                        referencedColumn: $SongGenresReferences
                            ._videoIdTable(db)
                            .videoId,
                      ) as T;
                    }
                    if (genreId) {
                      state = state.withJoin(
                        currentTable: table,
                        currentColumn: table.genreId,
                        referencedTable: $SongGenresReferences._genreIdTable(
                          db,
                        ),
                        referencedColumn: $SongGenresReferences
                            ._genreIdTable(db)
                            .genreId,
                      ) as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $SongGenresProcessedTableManager =
    ProcessedTableManager<
      _$LocalDatabase,
      SongGenres,
      SongGenre,
      $SongGenresFilterComposer,
      $SongGenresOrderingComposer,
      $SongGenresAnnotationComposer,
      $SongGenresCreateCompanionBuilder,
      $SongGenresUpdateCompanionBuilder,
      (SongGenre, $SongGenresReferences),
      SongGenre,
      PrefetchHooks Function({bool videoId, bool genreId})
    >;
typedef $AlbumGenresCreateCompanionBuilder = AlbumGenresCompanion Function({
  required String albumId,
  required String genreId,
  required int position,
  Value<int> rowid,
});
typedef $AlbumGenresUpdateCompanionBuilder = AlbumGenresCompanion Function({
  Value<String> albumId,
  Value<String> genreId,
  Value<int> position,
  Value<int> rowid,
});

final class $AlbumGenresReferences
    extends BaseReferences<_$LocalDatabase, AlbumGenres, AlbumGenre> {
  $AlbumGenresReferences(super.$_db, super.$_table, super.$_typedResult);

  static Albums _albumIdTable(_$LocalDatabase db) =>
      db.albums.createAlias('album_genres__album_id__albums__album_id');

  $AlbumsProcessedTableManager get albumId {
    final $_column = $_itemColumn<String>('album_id')!;

    final manager = $AlbumsTableManager(
      $_db,
      $_db.albums,
    ).filter((f) => f.albumId.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_albumIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }

  static Genres _genreIdTable(_$LocalDatabase db) =>
      db.genres.createAlias('album_genres__genre_id__genres__genre_id');

  $GenresProcessedTableManager get genreId {
    final $_column = $_itemColumn<String>('genre_id')!;

    final manager = $GenresTableManager(
      $_db,
      $_db.genres,
    ).filter((f) => f.genreId.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_genreIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }
}

class $AlbumGenresFilterComposer
    extends Composer<_$LocalDatabase, AlbumGenres> {
  $AlbumGenresFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get position => $composableBuilder(
    column: $table.position,
    builder: (column) => ColumnFilters(column),
  );

  $AlbumsFilterComposer get albumId {
    final $AlbumsFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.albumId,
      referencedTable: $db.albums,
      getReferencedColumn: (t) => t.albumId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $AlbumsFilterComposer(
            $db: $db,
            $table: $db.albums,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  $GenresFilterComposer get genreId {
    final $GenresFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.genreId,
      referencedTable: $db.genres,
      getReferencedColumn: (t) => t.genreId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $GenresFilterComposer(
            $db: $db,
            $table: $db.genres,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $AlbumGenresOrderingComposer
    extends Composer<_$LocalDatabase, AlbumGenres> {
  $AlbumGenresOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get position => $composableBuilder(
    column: $table.position,
    builder: (column) => ColumnOrderings(column),
  );

  $AlbumsOrderingComposer get albumId {
    final $AlbumsOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.albumId,
      referencedTable: $db.albums,
      getReferencedColumn: (t) => t.albumId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $AlbumsOrderingComposer(
            $db: $db,
            $table: $db.albums,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  $GenresOrderingComposer get genreId {
    final $GenresOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.genreId,
      referencedTable: $db.genres,
      getReferencedColumn: (t) => t.genreId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $GenresOrderingComposer(
            $db: $db,
            $table: $db.genres,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $AlbumGenresAnnotationComposer
    extends Composer<_$LocalDatabase, AlbumGenres> {
  $AlbumGenresAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get position =>
      $composableBuilder(column: $table.position, builder: (column) => column);

  $AlbumsAnnotationComposer get albumId {
    final $AlbumsAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.albumId,
      referencedTable: $db.albums,
      getReferencedColumn: (t) => t.albumId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $AlbumsAnnotationComposer(
            $db: $db,
            $table: $db.albums,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  $GenresAnnotationComposer get genreId {
    final $GenresAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.genreId,
      referencedTable: $db.genres,
      getReferencedColumn: (t) => t.genreId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $GenresAnnotationComposer(
            $db: $db,
            $table: $db.genres,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $AlbumGenresTableManager
    extends
        RootTableManager<
          _$LocalDatabase,
          AlbumGenres,
          AlbumGenre,
          $AlbumGenresFilterComposer,
          $AlbumGenresOrderingComposer,
          $AlbumGenresAnnotationComposer,
          $AlbumGenresCreateCompanionBuilder,
          $AlbumGenresUpdateCompanionBuilder,
          (AlbumGenre, $AlbumGenresReferences),
          AlbumGenre,
          PrefetchHooks Function({bool albumId, bool genreId})
        > {
  $AlbumGenresTableManager(_$LocalDatabase db, AlbumGenres table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $AlbumGenresFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $AlbumGenresOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $AlbumGenresAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> albumId = const Value.absent(),
                Value<String> genreId = const Value.absent(),
                Value<int> position = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => AlbumGenresCompanion(
                albumId: albumId,
                genreId: genreId,
                position: position,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String albumId,
                required String genreId,
                required int position,
                Value<int> rowid = const Value.absent(),
              }) => AlbumGenresCompanion.insert(
                albumId: albumId,
                genreId: genreId,
                position: position,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<AlbumGenres, AlbumGenre>(table),
                  $AlbumGenresReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({albumId = false, genreId = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (albumId) {
                      state = state.withJoin(
                        currentTable: table,
                        currentColumn: table.albumId,
                        referencedTable: $AlbumGenresReferences._albumIdTable(
                          db,
                        ),
                        referencedColumn: $AlbumGenresReferences
                            ._albumIdTable(db)
                            .albumId,
                      ) as T;
                    }
                    if (genreId) {
                      state = state.withJoin(
                        currentTable: table,
                        currentColumn: table.genreId,
                        referencedTable: $AlbumGenresReferences._genreIdTable(
                          db,
                        ),
                        referencedColumn: $AlbumGenresReferences
                            ._genreIdTable(db)
                            .genreId,
                      ) as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $AlbumGenresProcessedTableManager =
    ProcessedTableManager<
      _$LocalDatabase,
      AlbumGenres,
      AlbumGenre,
      $AlbumGenresFilterComposer,
      $AlbumGenresOrderingComposer,
      $AlbumGenresAnnotationComposer,
      $AlbumGenresCreateCompanionBuilder,
      $AlbumGenresUpdateCompanionBuilder,
      (AlbumGenre, $AlbumGenresReferences),
      AlbumGenre,
      PrefetchHooks Function({bool albumId, bool genreId})
    >;
typedef $ArtistLogosCreateCompanionBuilder = ArtistLogosCompanion Function({
  required String artistKey,
  required int fetchedAt,
  Value<int> rowid,
});
typedef $ArtistLogosUpdateCompanionBuilder = ArtistLogosCompanion Function({
  Value<String> artistKey,
  Value<int> fetchedAt,
  Value<int> rowid,
});

final class $ArtistLogosReferences
    extends BaseReferences<_$LocalDatabase, ArtistLogos, ArtistLogo> {
  $ArtistLogosReferences(super.$_db, super.$_table, super.$_typedResult);

  static MultiTypedResultKey<ArtistLogoUrls, List<ArtistLogoUrl>>
  _artistLogoUrlsRefsTable(_$LocalDatabase db) => MultiTypedResultKey.fromTable(
    db.artistLogoUrls,
    aliasName: 'artist_logos__artist_key__artist_logo_urls__artist_key',
  );

  $ArtistLogoUrlsProcessedTableManager get artistLogoUrlsRefs {
    final manager = $ArtistLogoUrlsTableManager($_db, $_db.artistLogoUrls)
        .filter(
          (f) => f.artistKey.artistKey.sqlEquals(
            $_itemColumn<String>('artist_key')!,
          ),
        );

    final cache = $_typedResult.readTableOrNull(_artistLogoUrlsRefsTable($_db));
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }
}

class $ArtistLogosFilterComposer
    extends Composer<_$LocalDatabase, ArtistLogos> {
  $ArtistLogosFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get artistKey => $composableBuilder(
    column: $table.artistKey,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get fetchedAt => $composableBuilder(
    column: $table.fetchedAt,
    builder: (column) => ColumnFilters(column),
  );

  Expression<bool> artistLogoUrlsRefs(
    Expression<bool> Function($ArtistLogoUrlsFilterComposer f) f,
  ) {
    final $ArtistLogoUrlsFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.artistKey,
      referencedTable: $db.artistLogoUrls,
      getReferencedColumn: (t) => t.artistKey,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $ArtistLogoUrlsFilterComposer(
            $db: $db,
            $table: $db.artistLogoUrls,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $ArtistLogosOrderingComposer
    extends Composer<_$LocalDatabase, ArtistLogos> {
  $ArtistLogosOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get artistKey => $composableBuilder(
    column: $table.artistKey,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get fetchedAt => $composableBuilder(
    column: $table.fetchedAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $ArtistLogosAnnotationComposer
    extends Composer<_$LocalDatabase, ArtistLogos> {
  $ArtistLogosAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get artistKey =>
      $composableBuilder(column: $table.artistKey, builder: (column) => column);

  GeneratedColumn<int> get fetchedAt =>
      $composableBuilder(column: $table.fetchedAt, builder: (column) => column);

  Expression<T> artistLogoUrlsRefs<T extends Object>(
    Expression<T> Function($ArtistLogoUrlsAnnotationComposer a) f,
  ) {
    final $ArtistLogoUrlsAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.artistKey,
      referencedTable: $db.artistLogoUrls,
      getReferencedColumn: (t) => t.artistKey,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $ArtistLogoUrlsAnnotationComposer(
            $db: $db,
            $table: $db.artistLogoUrls,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $ArtistLogosTableManager
    extends
        RootTableManager<
          _$LocalDatabase,
          ArtistLogos,
          ArtistLogo,
          $ArtistLogosFilterComposer,
          $ArtistLogosOrderingComposer,
          $ArtistLogosAnnotationComposer,
          $ArtistLogosCreateCompanionBuilder,
          $ArtistLogosUpdateCompanionBuilder,
          (ArtistLogo, $ArtistLogosReferences),
          ArtistLogo,
          PrefetchHooks Function({bool artistLogoUrlsRefs})
        > {
  $ArtistLogosTableManager(_$LocalDatabase db, ArtistLogos table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $ArtistLogosFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $ArtistLogosOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $ArtistLogosAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> artistKey = const Value.absent(),
                Value<int> fetchedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => ArtistLogosCompanion(
                artistKey: artistKey,
                fetchedAt: fetchedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String artistKey,
                required int fetchedAt,
                Value<int> rowid = const Value.absent(),
              }) => ArtistLogosCompanion.insert(
                artistKey: artistKey,
                fetchedAt: fetchedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<ArtistLogos, ArtistLogo>(table),
                  $ArtistLogosReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({artistLogoUrlsRefs = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [
                if (artistLogoUrlsRefs) db.artistLogoUrls,
              ],
              addJoins: null,
              getPrefetchedDataCallback: (items) async {
                return [
                  if (artistLogoUrlsRefs)
                    await $_getPrefetchedDataByColumns<
                      ArtistLogo,
                      ArtistLogos,
                      ArtistLogoUrl,
                      ArtistLogoUrls
                    >(
                      currentTable: table,
                      referencedTable: $ArtistLogosReferences
                          ._artistLogoUrlsRefsTable(db),
                      managerFromTypedResult: (p0) => $ArtistLogosReferences(
                        db,
                        table,
                        p0,
                      ).artistLogoUrlsRefs,
                      currentColumn: 'artist_key',
                      referencedColumn: 'artist_key',
                      typedResults: items,
                    ),
                ];
              },
            );
          },
        ),
      );
}

typedef $ArtistLogosProcessedTableManager =
    ProcessedTableManager<
      _$LocalDatabase,
      ArtistLogos,
      ArtistLogo,
      $ArtistLogosFilterComposer,
      $ArtistLogosOrderingComposer,
      $ArtistLogosAnnotationComposer,
      $ArtistLogosCreateCompanionBuilder,
      $ArtistLogosUpdateCompanionBuilder,
      (ArtistLogo, $ArtistLogosReferences),
      ArtistLogo,
      PrefetchHooks Function({bool artistLogoUrlsRefs})
    >;
typedef $ArtistLogoUrlsCreateCompanionBuilder =
    ArtistLogoUrlsCompanion Function({
      required String artistKey,
      required int position,
      required String url,
      required String source,
      Value<int> rowid,
    });
typedef $ArtistLogoUrlsUpdateCompanionBuilder =
    ArtistLogoUrlsCompanion Function({
      Value<String> artistKey,
      Value<int> position,
      Value<String> url,
      Value<String> source,
      Value<int> rowid,
    });

final class $ArtistLogoUrlsReferences
    extends BaseReferences<_$LocalDatabase, ArtistLogoUrls, ArtistLogoUrl> {
  $ArtistLogoUrlsReferences(super.$_db, super.$_table, super.$_typedResult);

  static ArtistLogos _artistKeyTable(_$LocalDatabase db) => db.artistLogos
      .createAlias('artist_logo_urls__artist_key__artist_logos__artist_key');

  $ArtistLogosProcessedTableManager get artistKey {
    final $_column = $_itemColumn<String>('artist_key')!;

    final manager = $ArtistLogosTableManager(
      $_db,
      $_db.artistLogos,
    ).filter((f) => f.artistKey.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_artistKeyTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }
}

class $ArtistLogoUrlsFilterComposer
    extends Composer<_$LocalDatabase, ArtistLogoUrls> {
  $ArtistLogoUrlsFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get position => $composableBuilder(
    column: $table.position,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get url => $composableBuilder(
    column: $table.url,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get source => $composableBuilder(
    column: $table.source,
    builder: (column) => ColumnFilters(column),
  );

  $ArtistLogosFilterComposer get artistKey {
    final $ArtistLogosFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.artistKey,
      referencedTable: $db.artistLogos,
      getReferencedColumn: (t) => t.artistKey,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $ArtistLogosFilterComposer(
            $db: $db,
            $table: $db.artistLogos,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $ArtistLogoUrlsOrderingComposer
    extends Composer<_$LocalDatabase, ArtistLogoUrls> {
  $ArtistLogoUrlsOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get position => $composableBuilder(
    column: $table.position,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get url => $composableBuilder(
    column: $table.url,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get source => $composableBuilder(
    column: $table.source,
    builder: (column) => ColumnOrderings(column),
  );

  $ArtistLogosOrderingComposer get artistKey {
    final $ArtistLogosOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.artistKey,
      referencedTable: $db.artistLogos,
      getReferencedColumn: (t) => t.artistKey,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $ArtistLogosOrderingComposer(
            $db: $db,
            $table: $db.artistLogos,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $ArtistLogoUrlsAnnotationComposer
    extends Composer<_$LocalDatabase, ArtistLogoUrls> {
  $ArtistLogoUrlsAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get position =>
      $composableBuilder(column: $table.position, builder: (column) => column);

  GeneratedColumn<String> get url =>
      $composableBuilder(column: $table.url, builder: (column) => column);

  GeneratedColumn<String> get source =>
      $composableBuilder(column: $table.source, builder: (column) => column);

  $ArtistLogosAnnotationComposer get artistKey {
    final $ArtistLogosAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.artistKey,
      referencedTable: $db.artistLogos,
      getReferencedColumn: (t) => t.artistKey,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $ArtistLogosAnnotationComposer(
            $db: $db,
            $table: $db.artistLogos,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $ArtistLogoUrlsTableManager
    extends
        RootTableManager<
          _$LocalDatabase,
          ArtistLogoUrls,
          ArtistLogoUrl,
          $ArtistLogoUrlsFilterComposer,
          $ArtistLogoUrlsOrderingComposer,
          $ArtistLogoUrlsAnnotationComposer,
          $ArtistLogoUrlsCreateCompanionBuilder,
          $ArtistLogoUrlsUpdateCompanionBuilder,
          (ArtistLogoUrl, $ArtistLogoUrlsReferences),
          ArtistLogoUrl,
          PrefetchHooks Function({bool artistKey})
        > {
  $ArtistLogoUrlsTableManager(_$LocalDatabase db, ArtistLogoUrls table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $ArtistLogoUrlsFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $ArtistLogoUrlsOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $ArtistLogoUrlsAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> artistKey = const Value.absent(),
                Value<int> position = const Value.absent(),
                Value<String> url = const Value.absent(),
                Value<String> source = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => ArtistLogoUrlsCompanion(
                artistKey: artistKey,
                position: position,
                url: url,
                source: source,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String artistKey,
                required int position,
                required String url,
                required String source,
                Value<int> rowid = const Value.absent(),
              }) => ArtistLogoUrlsCompanion.insert(
                artistKey: artistKey,
                position: position,
                url: url,
                source: source,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<ArtistLogoUrls, ArtistLogoUrl>(table),
                  $ArtistLogoUrlsReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({artistKey = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (artistKey) {
                      state = state.withJoin(
                        currentTable: table,
                        currentColumn: table.artistKey,
                        referencedTable: $ArtistLogoUrlsReferences
                            ._artistKeyTable(db),
                        referencedColumn: $ArtistLogoUrlsReferences
                            ._artistKeyTable(db)
                            .artistKey,
                      ) as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $ArtistLogoUrlsProcessedTableManager =
    ProcessedTableManager<
      _$LocalDatabase,
      ArtistLogoUrls,
      ArtistLogoUrl,
      $ArtistLogoUrlsFilterComposer,
      $ArtistLogoUrlsOrderingComposer,
      $ArtistLogoUrlsAnnotationComposer,
      $ArtistLogoUrlsCreateCompanionBuilder,
      $ArtistLogoUrlsUpdateCompanionBuilder,
      (ArtistLogoUrl, $ArtistLogoUrlsReferences),
      ArtistLogoUrl,
      PrefetchHooks Function({bool artistKey})
    >;
typedef $RecentsCreateCompanionBuilder = RecentsCompanion Function({
  required String videoId,
  required int playedAt,
  required int seq,
  Value<int> rowid,
});
typedef $RecentsUpdateCompanionBuilder = RecentsCompanion Function({
  Value<String> videoId,
  Value<int> playedAt,
  Value<int> seq,
  Value<int> rowid,
});

final class $RecentsReferences
    extends BaseReferences<_$LocalDatabase, Recents, Recent> {
  $RecentsReferences(super.$_db, super.$_table, super.$_typedResult);

  static Songs _videoIdTable(_$LocalDatabase db) =>
      db.songs.createAlias('recents__video_id__songs__video_id');

  $SongsProcessedTableManager get videoId {
    final $_column = $_itemColumn<String>('video_id')!;

    final manager = $SongsTableManager(
      $_db,
      $_db.songs,
    ).filter((f) => f.videoId.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_videoIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }
}

class $RecentsFilterComposer extends Composer<_$LocalDatabase, Recents> {
  $RecentsFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get playedAt => $composableBuilder(
    column: $table.playedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get seq => $composableBuilder(
    column: $table.seq,
    builder: (column) => ColumnFilters(column),
  );

  $SongsFilterComposer get videoId {
    final $SongsFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.videoId,
      referencedTable: $db.songs,
      getReferencedColumn: (t) => t.videoId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $SongsFilterComposer(
            $db: $db,
            $table: $db.songs,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $RecentsOrderingComposer extends Composer<_$LocalDatabase, Recents> {
  $RecentsOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get playedAt => $composableBuilder(
    column: $table.playedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get seq => $composableBuilder(
    column: $table.seq,
    builder: (column) => ColumnOrderings(column),
  );

  $SongsOrderingComposer get videoId {
    final $SongsOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.videoId,
      referencedTable: $db.songs,
      getReferencedColumn: (t) => t.videoId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $SongsOrderingComposer(
            $db: $db,
            $table: $db.songs,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $RecentsAnnotationComposer extends Composer<_$LocalDatabase, Recents> {
  $RecentsAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get playedAt =>
      $composableBuilder(column: $table.playedAt, builder: (column) => column);

  GeneratedColumn<int> get seq =>
      $composableBuilder(column: $table.seq, builder: (column) => column);

  $SongsAnnotationComposer get videoId {
    final $SongsAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.videoId,
      referencedTable: $db.songs,
      getReferencedColumn: (t) => t.videoId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $SongsAnnotationComposer(
            $db: $db,
            $table: $db.songs,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $RecentsTableManager
    extends
        RootTableManager<
          _$LocalDatabase,
          Recents,
          Recent,
          $RecentsFilterComposer,
          $RecentsOrderingComposer,
          $RecentsAnnotationComposer,
          $RecentsCreateCompanionBuilder,
          $RecentsUpdateCompanionBuilder,
          (Recent, $RecentsReferences),
          Recent,
          PrefetchHooks Function({bool videoId})
        > {
  $RecentsTableManager(_$LocalDatabase db, Recents table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $RecentsFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $RecentsOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $RecentsAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> videoId = const Value.absent(),
                Value<int> playedAt = const Value.absent(),
                Value<int> seq = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => RecentsCompanion(
                videoId: videoId,
                playedAt: playedAt,
                seq: seq,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String videoId,
                required int playedAt,
                required int seq,
                Value<int> rowid = const Value.absent(),
              }) => RecentsCompanion.insert(
                videoId: videoId,
                playedAt: playedAt,
                seq: seq,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<Recents, Recent>(table),
                  $RecentsReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({videoId = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (videoId) {
                      state = state.withJoin(
                        currentTable: table,
                        currentColumn: table.videoId,
                        referencedTable: $RecentsReferences._videoIdTable(db),
                        referencedColumn: $RecentsReferences
                            ._videoIdTable(db)
                            .videoId,
                      ) as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $RecentsProcessedTableManager =
    ProcessedTableManager<
      _$LocalDatabase,
      Recents,
      Recent,
      $RecentsFilterComposer,
      $RecentsOrderingComposer,
      $RecentsAnnotationComposer,
      $RecentsCreateCompanionBuilder,
      $RecentsUpdateCompanionBuilder,
      (Recent, $RecentsReferences),
      Recent,
      PrefetchHooks Function({bool videoId})
    >;

class $LocalDatabaseManager {
  final _$LocalDatabase _db;
  $LocalDatabaseManager(this._db);
  $CoverArtTableManager get coverArt =>
      $CoverArtTableManager(_db, _db.coverArt);
  $ArtistsTableManager get artists => $ArtistsTableManager(_db, _db.artists);
  $AlbumsTableManager get albums => $AlbumsTableManager(_db, _db.albums);
  $SongsTableManager get songs => $SongsTableManager(_db, _db.songs);
  $SongArtistsTableManager get songArtists =>
      $SongArtistsTableManager(_db, _db.songArtists);
  $AlbumArtistsTableManager get albumArtists =>
      $AlbumArtistsTableManager(_db, _db.albumArtists);
  $GenresTableManager get genres => $GenresTableManager(_db, _db.genres);
  $SongGenresTableManager get songGenres =>
      $SongGenresTableManager(_db, _db.songGenres);
  $AlbumGenresTableManager get albumGenres =>
      $AlbumGenresTableManager(_db, _db.albumGenres);
  $ArtistLogosTableManager get artistLogos =>
      $ArtistLogosTableManager(_db, _db.artistLogos);
  $ArtistLogoUrlsTableManager get artistLogoUrls =>
      $ArtistLogoUrlsTableManager(_db, _db.artistLogoUrls);
  $RecentsTableManager get recents => $RecentsTableManager(_db, _db.recents);
}
