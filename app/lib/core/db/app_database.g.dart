// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'app_database.dart';

// ignore_for_file: type=lint
class $CharacterCardsTable extends CharacterCards
    with TableInfo<$CharacterCardsTable, CharacterCard> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $CharacterCardsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
      'id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
      'name', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _dataMeta = const VerificationMeta('data');
  @override
  late final GeneratedColumn<String> data = GeneratedColumn<String>(
      'data', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: false,
      defaultValue: const Constant('{}'));
  static const VerificationMeta _novelIdMeta =
      const VerificationMeta('novelId');
  @override
  late final GeneratedColumn<String> novelId = GeneratedColumn<String>(
      'novel_id', aliasedName, true,
      type: DriftSqlType.string, requiredDuringInsert: false);
  static const VerificationMeta _currentRevisionIdMeta =
      const VerificationMeta('currentRevisionId');
  @override
  late final GeneratedColumn<String> currentRevisionId =
      GeneratedColumn<String>('current_revision_id', aliasedName, true,
          type: DriftSqlType.string, requiredDuringInsert: false);
  static const VerificationMeta _createdAtMeta =
      const VerificationMeta('createdAt');
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
      'created_at', aliasedName, false,
      type: DriftSqlType.dateTime,
      requiredDuringInsert: false,
      defaultValue: currentDateAndTime);
  @override
  List<GeneratedColumn> get $columns =>
      [id, name, data, novelId, currentRevisionId, createdAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'character_cards';
  @override
  VerificationContext validateIntegrity(Insertable<CharacterCard> instance,
      {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('name')) {
      context.handle(
          _nameMeta, name.isAcceptableOrUnknown(data['name']!, _nameMeta));
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('data')) {
      context.handle(
          _dataMeta, this.data.isAcceptableOrUnknown(data['data']!, _dataMeta));
    }
    if (data.containsKey('novel_id')) {
      context.handle(_novelIdMeta,
          novelId.isAcceptableOrUnknown(data['novel_id']!, _novelIdMeta));
    }
    if (data.containsKey('current_revision_id')) {
      context.handle(
          _currentRevisionIdMeta,
          currentRevisionId.isAcceptableOrUnknown(
              data['current_revision_id']!, _currentRevisionIdMeta));
    }
    if (data.containsKey('created_at')) {
      context.handle(_createdAtMeta,
          createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta));
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  CharacterCard map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return CharacterCard(
      id: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      name: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}name'])!,
      data: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}data'])!,
      novelId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}novel_id']),
      currentRevisionId: attachedDatabase.typeMapping.read(
          DriftSqlType.string, data['${effectivePrefix}current_revision_id']),
      createdAt: attachedDatabase.typeMapping
          .read(DriftSqlType.dateTime, data['${effectivePrefix}created_at'])!,
    );
  }

  @override
  $CharacterCardsTable createAlias(String alias) {
    return $CharacterCardsTable(attachedDatabase, alias);
  }
}

class CharacterCard extends DataClass implements Insertable<CharacterCard> {
  final String id;
  final String name;
  final String data;
  final String? novelId;

  /// Current immutable revision; data is its legacy read projection.
  final String? currentRevisionId;
  final DateTime createdAt;
  const CharacterCard(
      {required this.id,
      required this.name,
      required this.data,
      this.novelId,
      this.currentRevisionId,
      required this.createdAt});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['name'] = Variable<String>(name);
    map['data'] = Variable<String>(data);
    if (!nullToAbsent || novelId != null) {
      map['novel_id'] = Variable<String>(novelId);
    }
    if (!nullToAbsent || currentRevisionId != null) {
      map['current_revision_id'] = Variable<String>(currentRevisionId);
    }
    map['created_at'] = Variable<DateTime>(createdAt);
    return map;
  }

  CharacterCardsCompanion toCompanion(bool nullToAbsent) {
    return CharacterCardsCompanion(
      id: Value(id),
      name: Value(name),
      data: Value(data),
      novelId: novelId == null && nullToAbsent
          ? const Value.absent()
          : Value(novelId),
      currentRevisionId: currentRevisionId == null && nullToAbsent
          ? const Value.absent()
          : Value(currentRevisionId),
      createdAt: Value(createdAt),
    );
  }

  factory CharacterCard.fromJson(Map<String, dynamic> json,
      {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return CharacterCard(
      id: serializer.fromJson<String>(json['id']),
      name: serializer.fromJson<String>(json['name']),
      data: serializer.fromJson<String>(json['data']),
      novelId: serializer.fromJson<String?>(json['novelId']),
      currentRevisionId:
          serializer.fromJson<String?>(json['currentRevisionId']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'name': serializer.toJson<String>(name),
      'data': serializer.toJson<String>(data),
      'novelId': serializer.toJson<String?>(novelId),
      'currentRevisionId': serializer.toJson<String?>(currentRevisionId),
      'createdAt': serializer.toJson<DateTime>(createdAt),
    };
  }

  CharacterCard copyWith(
          {String? id,
          String? name,
          String? data,
          Value<String?> novelId = const Value.absent(),
          Value<String?> currentRevisionId = const Value.absent(),
          DateTime? createdAt}) =>
      CharacterCard(
        id: id ?? this.id,
        name: name ?? this.name,
        data: data ?? this.data,
        novelId: novelId.present ? novelId.value : this.novelId,
        currentRevisionId: currentRevisionId.present
            ? currentRevisionId.value
            : this.currentRevisionId,
        createdAt: createdAt ?? this.createdAt,
      );
  CharacterCard copyWithCompanion(CharacterCardsCompanion data) {
    return CharacterCard(
      id: data.id.present ? data.id.value : this.id,
      name: data.name.present ? data.name.value : this.name,
      data: data.data.present ? data.data.value : this.data,
      novelId: data.novelId.present ? data.novelId.value : this.novelId,
      currentRevisionId: data.currentRevisionId.present
          ? data.currentRevisionId.value
          : this.currentRevisionId,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('CharacterCard(')
          ..write('id: $id, ')
          ..write('name: $name, ')
          ..write('data: $data, ')
          ..write('novelId: $novelId, ')
          ..write('currentRevisionId: $currentRevisionId, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(id, name, data, novelId, currentRevisionId, createdAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is CharacterCard &&
          other.id == this.id &&
          other.name == this.name &&
          other.data == this.data &&
          other.novelId == this.novelId &&
          other.currentRevisionId == this.currentRevisionId &&
          other.createdAt == this.createdAt);
}

class CharacterCardsCompanion extends UpdateCompanion<CharacterCard> {
  final Value<String> id;
  final Value<String> name;
  final Value<String> data;
  final Value<String?> novelId;
  final Value<String?> currentRevisionId;
  final Value<DateTime> createdAt;
  final Value<int> rowid;
  const CharacterCardsCompanion({
    this.id = const Value.absent(),
    this.name = const Value.absent(),
    this.data = const Value.absent(),
    this.novelId = const Value.absent(),
    this.currentRevisionId = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  CharacterCardsCompanion.insert({
    required String id,
    required String name,
    this.data = const Value.absent(),
    this.novelId = const Value.absent(),
    this.currentRevisionId = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.rowid = const Value.absent(),
  })  : id = Value(id),
        name = Value(name);
  static Insertable<CharacterCard> custom({
    Expression<String>? id,
    Expression<String>? name,
    Expression<String>? data,
    Expression<String>? novelId,
    Expression<String>? currentRevisionId,
    Expression<DateTime>? createdAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (name != null) 'name': name,
      if (data != null) 'data': data,
      if (novelId != null) 'novel_id': novelId,
      if (currentRevisionId != null) 'current_revision_id': currentRevisionId,
      if (createdAt != null) 'created_at': createdAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  CharacterCardsCompanion copyWith(
      {Value<String>? id,
      Value<String>? name,
      Value<String>? data,
      Value<String?>? novelId,
      Value<String?>? currentRevisionId,
      Value<DateTime>? createdAt,
      Value<int>? rowid}) {
    return CharacterCardsCompanion(
      id: id ?? this.id,
      name: name ?? this.name,
      data: data ?? this.data,
      novelId: novelId ?? this.novelId,
      currentRevisionId: currentRevisionId ?? this.currentRevisionId,
      createdAt: createdAt ?? this.createdAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (data.present) {
      map['data'] = Variable<String>(data.value);
    }
    if (novelId.present) {
      map['novel_id'] = Variable<String>(novelId.value);
    }
    if (currentRevisionId.present) {
      map['current_revision_id'] = Variable<String>(currentRevisionId.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('CharacterCardsCompanion(')
          ..write('id: $id, ')
          ..write('name: $name, ')
          ..write('data: $data, ')
          ..write('novelId: $novelId, ')
          ..write('currentRevisionId: $currentRevisionId, ')
          ..write('createdAt: $createdAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $CardArchivesTable extends CardArchives
    with TableInfo<$CardArchivesTable, CardArchive> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $CardArchivesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
      'id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _fingerprintMeta =
      const VerificationMeta('fingerprint');
  @override
  late final GeneratedColumn<String> fingerprint = GeneratedColumn<String>(
      'fingerprint', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _sourceNameMeta =
      const VerificationMeta('sourceName');
  @override
  late final GeneratedColumn<String> sourceName = GeneratedColumn<String>(
      'source_name', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _formatMeta = const VerificationMeta('format');
  @override
  late final GeneratedColumn<String> format = GeneratedColumn<String>(
      'format', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _originalPathMeta =
      const VerificationMeta('originalPath');
  @override
  late final GeneratedColumn<String> originalPath = GeneratedColumn<String>(
      'original_path', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _rawJsonMeta =
      const VerificationMeta('rawJson');
  @override
  late final GeneratedColumn<String> rawJson = GeneratedColumn<String>(
      'raw_json', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _parserVersionMeta =
      const VerificationMeta('parserVersion');
  @override
  late final GeneratedColumn<String> parserVersion = GeneratedColumn<String>(
      'parser_version', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _compatibilityMeta =
      const VerificationMeta('compatibility');
  @override
  late final GeneratedColumn<String> compatibility = GeneratedColumn<String>(
      'compatibility', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _createdAtMeta =
      const VerificationMeta('createdAt');
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
      'created_at', aliasedName, false,
      type: DriftSqlType.dateTime,
      requiredDuringInsert: false,
      defaultValue: currentDateAndTime);
  @override
  List<GeneratedColumn> get $columns => [
        id,
        fingerprint,
        sourceName,
        format,
        originalPath,
        rawJson,
        parserVersion,
        compatibility,
        createdAt
      ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'card_archives';
  @override
  VerificationContext validateIntegrity(Insertable<CardArchive> instance,
      {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('fingerprint')) {
      context.handle(
          _fingerprintMeta,
          fingerprint.isAcceptableOrUnknown(
              data['fingerprint']!, _fingerprintMeta));
    } else if (isInserting) {
      context.missing(_fingerprintMeta);
    }
    if (data.containsKey('source_name')) {
      context.handle(
          _sourceNameMeta,
          sourceName.isAcceptableOrUnknown(
              data['source_name']!, _sourceNameMeta));
    } else if (isInserting) {
      context.missing(_sourceNameMeta);
    }
    if (data.containsKey('format')) {
      context.handle(_formatMeta,
          format.isAcceptableOrUnknown(data['format']!, _formatMeta));
    } else if (isInserting) {
      context.missing(_formatMeta);
    }
    if (data.containsKey('original_path')) {
      context.handle(
          _originalPathMeta,
          originalPath.isAcceptableOrUnknown(
              data['original_path']!, _originalPathMeta));
    } else if (isInserting) {
      context.missing(_originalPathMeta);
    }
    if (data.containsKey('raw_json')) {
      context.handle(_rawJsonMeta,
          rawJson.isAcceptableOrUnknown(data['raw_json']!, _rawJsonMeta));
    } else if (isInserting) {
      context.missing(_rawJsonMeta);
    }
    if (data.containsKey('parser_version')) {
      context.handle(
          _parserVersionMeta,
          parserVersion.isAcceptableOrUnknown(
              data['parser_version']!, _parserVersionMeta));
    } else if (isInserting) {
      context.missing(_parserVersionMeta);
    }
    if (data.containsKey('compatibility')) {
      context.handle(
          _compatibilityMeta,
          compatibility.isAcceptableOrUnknown(
              data['compatibility']!, _compatibilityMeta));
    } else if (isInserting) {
      context.missing(_compatibilityMeta);
    }
    if (data.containsKey('created_at')) {
      context.handle(_createdAtMeta,
          createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta));
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  CardArchive map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return CardArchive(
      id: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      fingerprint: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}fingerprint'])!,
      sourceName: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}source_name'])!,
      format: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}format'])!,
      originalPath: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}original_path'])!,
      rawJson: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}raw_json'])!,
      parserVersion: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}parser_version'])!,
      compatibility: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}compatibility'])!,
      createdAt: attachedDatabase.typeMapping
          .read(DriftSqlType.dateTime, data['${effectivePrefix}created_at'])!,
    );
  }

  @override
  $CardArchivesTable createAlias(String alias) {
    return $CardArchivesTable(attachedDatabase, alias);
  }
}

class CardArchive extends DataClass implements Insertable<CardArchive> {
  final String id;
  final String fingerprint;
  final String sourceName;
  final String format;
  final String originalPath;
  final String rawJson;
  final String parserVersion;
  final String compatibility;
  final DateTime createdAt;
  const CardArchive(
      {required this.id,
      required this.fingerprint,
      required this.sourceName,
      required this.format,
      required this.originalPath,
      required this.rawJson,
      required this.parserVersion,
      required this.compatibility,
      required this.createdAt});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['fingerprint'] = Variable<String>(fingerprint);
    map['source_name'] = Variable<String>(sourceName);
    map['format'] = Variable<String>(format);
    map['original_path'] = Variable<String>(originalPath);
    map['raw_json'] = Variable<String>(rawJson);
    map['parser_version'] = Variable<String>(parserVersion);
    map['compatibility'] = Variable<String>(compatibility);
    map['created_at'] = Variable<DateTime>(createdAt);
    return map;
  }

  CardArchivesCompanion toCompanion(bool nullToAbsent) {
    return CardArchivesCompanion(
      id: Value(id),
      fingerprint: Value(fingerprint),
      sourceName: Value(sourceName),
      format: Value(format),
      originalPath: Value(originalPath),
      rawJson: Value(rawJson),
      parserVersion: Value(parserVersion),
      compatibility: Value(compatibility),
      createdAt: Value(createdAt),
    );
  }

  factory CardArchive.fromJson(Map<String, dynamic> json,
      {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return CardArchive(
      id: serializer.fromJson<String>(json['id']),
      fingerprint: serializer.fromJson<String>(json['fingerprint']),
      sourceName: serializer.fromJson<String>(json['sourceName']),
      format: serializer.fromJson<String>(json['format']),
      originalPath: serializer.fromJson<String>(json['originalPath']),
      rawJson: serializer.fromJson<String>(json['rawJson']),
      parserVersion: serializer.fromJson<String>(json['parserVersion']),
      compatibility: serializer.fromJson<String>(json['compatibility']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'fingerprint': serializer.toJson<String>(fingerprint),
      'sourceName': serializer.toJson<String>(sourceName),
      'format': serializer.toJson<String>(format),
      'originalPath': serializer.toJson<String>(originalPath),
      'rawJson': serializer.toJson<String>(rawJson),
      'parserVersion': serializer.toJson<String>(parserVersion),
      'compatibility': serializer.toJson<String>(compatibility),
      'createdAt': serializer.toJson<DateTime>(createdAt),
    };
  }

  CardArchive copyWith(
          {String? id,
          String? fingerprint,
          String? sourceName,
          String? format,
          String? originalPath,
          String? rawJson,
          String? parserVersion,
          String? compatibility,
          DateTime? createdAt}) =>
      CardArchive(
        id: id ?? this.id,
        fingerprint: fingerprint ?? this.fingerprint,
        sourceName: sourceName ?? this.sourceName,
        format: format ?? this.format,
        originalPath: originalPath ?? this.originalPath,
        rawJson: rawJson ?? this.rawJson,
        parserVersion: parserVersion ?? this.parserVersion,
        compatibility: compatibility ?? this.compatibility,
        createdAt: createdAt ?? this.createdAt,
      );
  CardArchive copyWithCompanion(CardArchivesCompanion data) {
    return CardArchive(
      id: data.id.present ? data.id.value : this.id,
      fingerprint:
          data.fingerprint.present ? data.fingerprint.value : this.fingerprint,
      sourceName:
          data.sourceName.present ? data.sourceName.value : this.sourceName,
      format: data.format.present ? data.format.value : this.format,
      originalPath: data.originalPath.present
          ? data.originalPath.value
          : this.originalPath,
      rawJson: data.rawJson.present ? data.rawJson.value : this.rawJson,
      parserVersion: data.parserVersion.present
          ? data.parserVersion.value
          : this.parserVersion,
      compatibility: data.compatibility.present
          ? data.compatibility.value
          : this.compatibility,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('CardArchive(')
          ..write('id: $id, ')
          ..write('fingerprint: $fingerprint, ')
          ..write('sourceName: $sourceName, ')
          ..write('format: $format, ')
          ..write('originalPath: $originalPath, ')
          ..write('rawJson: $rawJson, ')
          ..write('parserVersion: $parserVersion, ')
          ..write('compatibility: $compatibility, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, fingerprint, sourceName, format,
      originalPath, rawJson, parserVersion, compatibility, createdAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is CardArchive &&
          other.id == this.id &&
          other.fingerprint == this.fingerprint &&
          other.sourceName == this.sourceName &&
          other.format == this.format &&
          other.originalPath == this.originalPath &&
          other.rawJson == this.rawJson &&
          other.parserVersion == this.parserVersion &&
          other.compatibility == this.compatibility &&
          other.createdAt == this.createdAt);
}

class CardArchivesCompanion extends UpdateCompanion<CardArchive> {
  final Value<String> id;
  final Value<String> fingerprint;
  final Value<String> sourceName;
  final Value<String> format;
  final Value<String> originalPath;
  final Value<String> rawJson;
  final Value<String> parserVersion;
  final Value<String> compatibility;
  final Value<DateTime> createdAt;
  final Value<int> rowid;
  const CardArchivesCompanion({
    this.id = const Value.absent(),
    this.fingerprint = const Value.absent(),
    this.sourceName = const Value.absent(),
    this.format = const Value.absent(),
    this.originalPath = const Value.absent(),
    this.rawJson = const Value.absent(),
    this.parserVersion = const Value.absent(),
    this.compatibility = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  CardArchivesCompanion.insert({
    required String id,
    required String fingerprint,
    required String sourceName,
    required String format,
    required String originalPath,
    required String rawJson,
    required String parserVersion,
    required String compatibility,
    this.createdAt = const Value.absent(),
    this.rowid = const Value.absent(),
  })  : id = Value(id),
        fingerprint = Value(fingerprint),
        sourceName = Value(sourceName),
        format = Value(format),
        originalPath = Value(originalPath),
        rawJson = Value(rawJson),
        parserVersion = Value(parserVersion),
        compatibility = Value(compatibility);
  static Insertable<CardArchive> custom({
    Expression<String>? id,
    Expression<String>? fingerprint,
    Expression<String>? sourceName,
    Expression<String>? format,
    Expression<String>? originalPath,
    Expression<String>? rawJson,
    Expression<String>? parserVersion,
    Expression<String>? compatibility,
    Expression<DateTime>? createdAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (fingerprint != null) 'fingerprint': fingerprint,
      if (sourceName != null) 'source_name': sourceName,
      if (format != null) 'format': format,
      if (originalPath != null) 'original_path': originalPath,
      if (rawJson != null) 'raw_json': rawJson,
      if (parserVersion != null) 'parser_version': parserVersion,
      if (compatibility != null) 'compatibility': compatibility,
      if (createdAt != null) 'created_at': createdAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  CardArchivesCompanion copyWith(
      {Value<String>? id,
      Value<String>? fingerprint,
      Value<String>? sourceName,
      Value<String>? format,
      Value<String>? originalPath,
      Value<String>? rawJson,
      Value<String>? parserVersion,
      Value<String>? compatibility,
      Value<DateTime>? createdAt,
      Value<int>? rowid}) {
    return CardArchivesCompanion(
      id: id ?? this.id,
      fingerprint: fingerprint ?? this.fingerprint,
      sourceName: sourceName ?? this.sourceName,
      format: format ?? this.format,
      originalPath: originalPath ?? this.originalPath,
      rawJson: rawJson ?? this.rawJson,
      parserVersion: parserVersion ?? this.parserVersion,
      compatibility: compatibility ?? this.compatibility,
      createdAt: createdAt ?? this.createdAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (fingerprint.present) {
      map['fingerprint'] = Variable<String>(fingerprint.value);
    }
    if (sourceName.present) {
      map['source_name'] = Variable<String>(sourceName.value);
    }
    if (format.present) {
      map['format'] = Variable<String>(format.value);
    }
    if (originalPath.present) {
      map['original_path'] = Variable<String>(originalPath.value);
    }
    if (rawJson.present) {
      map['raw_json'] = Variable<String>(rawJson.value);
    }
    if (parserVersion.present) {
      map['parser_version'] = Variable<String>(parserVersion.value);
    }
    if (compatibility.present) {
      map['compatibility'] = Variable<String>(compatibility.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('CardArchivesCompanion(')
          ..write('id: $id, ')
          ..write('fingerprint: $fingerprint, ')
          ..write('sourceName: $sourceName, ')
          ..write('format: $format, ')
          ..write('originalPath: $originalPath, ')
          ..write('rawJson: $rawJson, ')
          ..write('parserVersion: $parserVersion, ')
          ..write('compatibility: $compatibility, ')
          ..write('createdAt: $createdAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $CardRevisionsTable extends CardRevisions
    with TableInfo<$CardRevisionsTable, CardRevision> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $CardRevisionsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
      'id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _cardIdMeta = const VerificationMeta('cardId');
  @override
  late final GeneratedColumn<String> cardId = GeneratedColumn<String>(
      'card_id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _archiveIdMeta =
      const VerificationMeta('archiveId');
  @override
  late final GeneratedColumn<String> archiveId = GeneratedColumn<String>(
      'archive_id', aliasedName, true,
      type: DriftSqlType.string, requiredDuringInsert: false);
  static const VerificationMeta _characterBookWorldbookIdMeta =
      const VerificationMeta('characterBookWorldbookId');
  @override
  late final GeneratedColumn<String> characterBookWorldbookId =
      GeneratedColumn<String>('character_book_worldbook_id', aliasedName, true,
          type: DriftSqlType.string, requiredDuringInsert: false);
  static const VerificationMeta _dataMeta = const VerificationMeta('data');
  @override
  late final GeneratedColumn<String> data = GeneratedColumn<String>(
      'data', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _sourceStatusMeta =
      const VerificationMeta('sourceStatus');
  @override
  late final GeneratedColumn<String> sourceStatus = GeneratedColumn<String>(
      'source_status', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _createdAtMeta =
      const VerificationMeta('createdAt');
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
      'created_at', aliasedName, false,
      type: DriftSqlType.dateTime,
      requiredDuringInsert: false,
      defaultValue: currentDateAndTime);
  @override
  List<GeneratedColumn> get $columns => [
        id,
        cardId,
        archiveId,
        characterBookWorldbookId,
        data,
        sourceStatus,
        createdAt
      ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'card_revisions';
  @override
  VerificationContext validateIntegrity(Insertable<CardRevision> instance,
      {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('card_id')) {
      context.handle(_cardIdMeta,
          cardId.isAcceptableOrUnknown(data['card_id']!, _cardIdMeta));
    } else if (isInserting) {
      context.missing(_cardIdMeta);
    }
    if (data.containsKey('archive_id')) {
      context.handle(_archiveIdMeta,
          archiveId.isAcceptableOrUnknown(data['archive_id']!, _archiveIdMeta));
    }
    if (data.containsKey('character_book_worldbook_id')) {
      context.handle(
          _characterBookWorldbookIdMeta,
          characterBookWorldbookId.isAcceptableOrUnknown(
              data['character_book_worldbook_id']!,
              _characterBookWorldbookIdMeta));
    }
    if (data.containsKey('data')) {
      context.handle(
          _dataMeta, this.data.isAcceptableOrUnknown(data['data']!, _dataMeta));
    } else if (isInserting) {
      context.missing(_dataMeta);
    }
    if (data.containsKey('source_status')) {
      context.handle(
          _sourceStatusMeta,
          sourceStatus.isAcceptableOrUnknown(
              data['source_status']!, _sourceStatusMeta));
    } else if (isInserting) {
      context.missing(_sourceStatusMeta);
    }
    if (data.containsKey('created_at')) {
      context.handle(_createdAtMeta,
          createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta));
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  CardRevision map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return CardRevision(
      id: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      cardId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}card_id'])!,
      archiveId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}archive_id']),
      characterBookWorldbookId: attachedDatabase.typeMapping.read(
          DriftSqlType.string,
          data['${effectivePrefix}character_book_worldbook_id']),
      data: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}data'])!,
      sourceStatus: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}source_status'])!,
      createdAt: attachedDatabase.typeMapping
          .read(DriftSqlType.dateTime, data['${effectivePrefix}created_at'])!,
    );
  }

  @override
  $CardRevisionsTable createAlias(String alias) {
    return $CardRevisionsTable(attachedDatabase, alias);
  }
}

class CardRevision extends DataClass implements Insertable<CardRevision> {
  final String id;
  final String cardId;
  final String? archiveId;
  final String? characterBookWorldbookId;
  final String data;
  final String sourceStatus;
  final DateTime createdAt;
  const CardRevision(
      {required this.id,
      required this.cardId,
      this.archiveId,
      this.characterBookWorldbookId,
      required this.data,
      required this.sourceStatus,
      required this.createdAt});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['card_id'] = Variable<String>(cardId);
    if (!nullToAbsent || archiveId != null) {
      map['archive_id'] = Variable<String>(archiveId);
    }
    if (!nullToAbsent || characterBookWorldbookId != null) {
      map['character_book_worldbook_id'] =
          Variable<String>(characterBookWorldbookId);
    }
    map['data'] = Variable<String>(data);
    map['source_status'] = Variable<String>(sourceStatus);
    map['created_at'] = Variable<DateTime>(createdAt);
    return map;
  }

  CardRevisionsCompanion toCompanion(bool nullToAbsent) {
    return CardRevisionsCompanion(
      id: Value(id),
      cardId: Value(cardId),
      archiveId: archiveId == null && nullToAbsent
          ? const Value.absent()
          : Value(archiveId),
      characterBookWorldbookId: characterBookWorldbookId == null && nullToAbsent
          ? const Value.absent()
          : Value(characterBookWorldbookId),
      data: Value(data),
      sourceStatus: Value(sourceStatus),
      createdAt: Value(createdAt),
    );
  }

  factory CardRevision.fromJson(Map<String, dynamic> json,
      {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return CardRevision(
      id: serializer.fromJson<String>(json['id']),
      cardId: serializer.fromJson<String>(json['cardId']),
      archiveId: serializer.fromJson<String?>(json['archiveId']),
      characterBookWorldbookId:
          serializer.fromJson<String?>(json['characterBookWorldbookId']),
      data: serializer.fromJson<String>(json['data']),
      sourceStatus: serializer.fromJson<String>(json['sourceStatus']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'cardId': serializer.toJson<String>(cardId),
      'archiveId': serializer.toJson<String?>(archiveId),
      'characterBookWorldbookId':
          serializer.toJson<String?>(characterBookWorldbookId),
      'data': serializer.toJson<String>(data),
      'sourceStatus': serializer.toJson<String>(sourceStatus),
      'createdAt': serializer.toJson<DateTime>(createdAt),
    };
  }

  CardRevision copyWith(
          {String? id,
          String? cardId,
          Value<String?> archiveId = const Value.absent(),
          Value<String?> characterBookWorldbookId = const Value.absent(),
          String? data,
          String? sourceStatus,
          DateTime? createdAt}) =>
      CardRevision(
        id: id ?? this.id,
        cardId: cardId ?? this.cardId,
        archiveId: archiveId.present ? archiveId.value : this.archiveId,
        characterBookWorldbookId: characterBookWorldbookId.present
            ? characterBookWorldbookId.value
            : this.characterBookWorldbookId,
        data: data ?? this.data,
        sourceStatus: sourceStatus ?? this.sourceStatus,
        createdAt: createdAt ?? this.createdAt,
      );
  CardRevision copyWithCompanion(CardRevisionsCompanion data) {
    return CardRevision(
      id: data.id.present ? data.id.value : this.id,
      cardId: data.cardId.present ? data.cardId.value : this.cardId,
      archiveId: data.archiveId.present ? data.archiveId.value : this.archiveId,
      characterBookWorldbookId: data.characterBookWorldbookId.present
          ? data.characterBookWorldbookId.value
          : this.characterBookWorldbookId,
      data: data.data.present ? data.data.value : this.data,
      sourceStatus: data.sourceStatus.present
          ? data.sourceStatus.value
          : this.sourceStatus,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('CardRevision(')
          ..write('id: $id, ')
          ..write('cardId: $cardId, ')
          ..write('archiveId: $archiveId, ')
          ..write('characterBookWorldbookId: $characterBookWorldbookId, ')
          ..write('data: $data, ')
          ..write('sourceStatus: $sourceStatus, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, cardId, archiveId,
      characterBookWorldbookId, data, sourceStatus, createdAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is CardRevision &&
          other.id == this.id &&
          other.cardId == this.cardId &&
          other.archiveId == this.archiveId &&
          other.characterBookWorldbookId == this.characterBookWorldbookId &&
          other.data == this.data &&
          other.sourceStatus == this.sourceStatus &&
          other.createdAt == this.createdAt);
}

class CardRevisionsCompanion extends UpdateCompanion<CardRevision> {
  final Value<String> id;
  final Value<String> cardId;
  final Value<String?> archiveId;
  final Value<String?> characterBookWorldbookId;
  final Value<String> data;
  final Value<String> sourceStatus;
  final Value<DateTime> createdAt;
  final Value<int> rowid;
  const CardRevisionsCompanion({
    this.id = const Value.absent(),
    this.cardId = const Value.absent(),
    this.archiveId = const Value.absent(),
    this.characterBookWorldbookId = const Value.absent(),
    this.data = const Value.absent(),
    this.sourceStatus = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  CardRevisionsCompanion.insert({
    required String id,
    required String cardId,
    this.archiveId = const Value.absent(),
    this.characterBookWorldbookId = const Value.absent(),
    required String data,
    required String sourceStatus,
    this.createdAt = const Value.absent(),
    this.rowid = const Value.absent(),
  })  : id = Value(id),
        cardId = Value(cardId),
        data = Value(data),
        sourceStatus = Value(sourceStatus);
  static Insertable<CardRevision> custom({
    Expression<String>? id,
    Expression<String>? cardId,
    Expression<String>? archiveId,
    Expression<String>? characterBookWorldbookId,
    Expression<String>? data,
    Expression<String>? sourceStatus,
    Expression<DateTime>? createdAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (cardId != null) 'card_id': cardId,
      if (archiveId != null) 'archive_id': archiveId,
      if (characterBookWorldbookId != null)
        'character_book_worldbook_id': characterBookWorldbookId,
      if (data != null) 'data': data,
      if (sourceStatus != null) 'source_status': sourceStatus,
      if (createdAt != null) 'created_at': createdAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  CardRevisionsCompanion copyWith(
      {Value<String>? id,
      Value<String>? cardId,
      Value<String?>? archiveId,
      Value<String?>? characterBookWorldbookId,
      Value<String>? data,
      Value<String>? sourceStatus,
      Value<DateTime>? createdAt,
      Value<int>? rowid}) {
    return CardRevisionsCompanion(
      id: id ?? this.id,
      cardId: cardId ?? this.cardId,
      archiveId: archiveId ?? this.archiveId,
      characterBookWorldbookId:
          characterBookWorldbookId ?? this.characterBookWorldbookId,
      data: data ?? this.data,
      sourceStatus: sourceStatus ?? this.sourceStatus,
      createdAt: createdAt ?? this.createdAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (cardId.present) {
      map['card_id'] = Variable<String>(cardId.value);
    }
    if (archiveId.present) {
      map['archive_id'] = Variable<String>(archiveId.value);
    }
    if (characterBookWorldbookId.present) {
      map['character_book_worldbook_id'] =
          Variable<String>(characterBookWorldbookId.value);
    }
    if (data.present) {
      map['data'] = Variable<String>(data.value);
    }
    if (sourceStatus.present) {
      map['source_status'] = Variable<String>(sourceStatus.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('CardRevisionsCompanion(')
          ..write('id: $id, ')
          ..write('cardId: $cardId, ')
          ..write('archiveId: $archiveId, ')
          ..write('characterBookWorldbookId: $characterBookWorldbookId, ')
          ..write('data: $data, ')
          ..write('sourceStatus: $sourceStatus, ')
          ..write('createdAt: $createdAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $CardFileOperationsTable extends CardFileOperations
    with TableInfo<$CardFileOperationsTable, CardFileOperation> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $CardFileOperationsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
      'id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _fingerprintMeta =
      const VerificationMeta('fingerprint');
  @override
  late final GeneratedColumn<String> fingerprint = GeneratedColumn<String>(
      'fingerprint', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _requestKeyMeta =
      const VerificationMeta('requestKey');
  @override
  late final GeneratedColumn<String> requestKey = GeneratedColumn<String>(
      'request_key', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _kindMeta = const VerificationMeta('kind');
  @override
  late final GeneratedColumn<String> kind = GeneratedColumn<String>(
      'kind', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _stateMeta = const VerificationMeta('state');
  @override
  late final GeneratedColumn<String> state = GeneratedColumn<String>(
      'state', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _cardIdMeta = const VerificationMeta('cardId');
  @override
  late final GeneratedColumn<String> cardId = GeneratedColumn<String>(
      'card_id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _revisionIdMeta =
      const VerificationMeta('revisionId');
  @override
  late final GeneratedColumn<String> revisionId = GeneratedColumn<String>(
      'revision_id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _archiveIdMeta =
      const VerificationMeta('archiveId');
  @override
  late final GeneratedColumn<String> archiveId = GeneratedColumn<String>(
      'archive_id', aliasedName, true,
      type: DriftSqlType.string, requiredDuringInsert: false);
  static const VerificationMeta _pathsMeta = const VerificationMeta('paths');
  @override
  late final GeneratedColumn<String> paths = GeneratedColumn<String>(
      'paths', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _originPathsMeta =
      const VerificationMeta('originPaths');
  @override
  late final GeneratedColumn<String> originPaths = GeneratedColumn<String>(
      'origin_paths', aliasedName, true,
      type: DriftSqlType.string, requiredDuringInsert: false);
  static const VerificationMeta _scopeMeta = const VerificationMeta('scope');
  @override
  late final GeneratedColumn<String> scope = GeneratedColumn<String>(
      'scope', aliasedName, true,
      type: DriftSqlType.string, requiredDuringInsert: false);
  static const VerificationMeta _createdAtMeta =
      const VerificationMeta('createdAt');
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
      'created_at', aliasedName, false,
      type: DriftSqlType.dateTime,
      requiredDuringInsert: false,
      defaultValue: currentDateAndTime);
  @override
  List<GeneratedColumn> get $columns => [
        id,
        fingerprint,
        requestKey,
        kind,
        state,
        cardId,
        revisionId,
        archiveId,
        paths,
        originPaths,
        scope,
        createdAt
      ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'card_file_operations';
  @override
  VerificationContext validateIntegrity(Insertable<CardFileOperation> instance,
      {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('fingerprint')) {
      context.handle(
          _fingerprintMeta,
          fingerprint.isAcceptableOrUnknown(
              data['fingerprint']!, _fingerprintMeta));
    } else if (isInserting) {
      context.missing(_fingerprintMeta);
    }
    if (data.containsKey('request_key')) {
      context.handle(
          _requestKeyMeta,
          requestKey.isAcceptableOrUnknown(
              data['request_key']!, _requestKeyMeta));
    } else if (isInserting) {
      context.missing(_requestKeyMeta);
    }
    if (data.containsKey('kind')) {
      context.handle(
          _kindMeta, kind.isAcceptableOrUnknown(data['kind']!, _kindMeta));
    } else if (isInserting) {
      context.missing(_kindMeta);
    }
    if (data.containsKey('state')) {
      context.handle(
          _stateMeta, state.isAcceptableOrUnknown(data['state']!, _stateMeta));
    } else if (isInserting) {
      context.missing(_stateMeta);
    }
    if (data.containsKey('card_id')) {
      context.handle(_cardIdMeta,
          cardId.isAcceptableOrUnknown(data['card_id']!, _cardIdMeta));
    } else if (isInserting) {
      context.missing(_cardIdMeta);
    }
    if (data.containsKey('revision_id')) {
      context.handle(
          _revisionIdMeta,
          revisionId.isAcceptableOrUnknown(
              data['revision_id']!, _revisionIdMeta));
    } else if (isInserting) {
      context.missing(_revisionIdMeta);
    }
    if (data.containsKey('archive_id')) {
      context.handle(_archiveIdMeta,
          archiveId.isAcceptableOrUnknown(data['archive_id']!, _archiveIdMeta));
    }
    if (data.containsKey('paths')) {
      context.handle(
          _pathsMeta, paths.isAcceptableOrUnknown(data['paths']!, _pathsMeta));
    } else if (isInserting) {
      context.missing(_pathsMeta);
    }
    if (data.containsKey('origin_paths')) {
      context.handle(
          _originPathsMeta,
          originPaths.isAcceptableOrUnknown(
              data['origin_paths']!, _originPathsMeta));
    }
    if (data.containsKey('scope')) {
      context.handle(
          _scopeMeta, scope.isAcceptableOrUnknown(data['scope']!, _scopeMeta));
    }
    if (data.containsKey('created_at')) {
      context.handle(_createdAtMeta,
          createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta));
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  CardFileOperation map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return CardFileOperation(
      id: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      fingerprint: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}fingerprint'])!,
      requestKey: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}request_key'])!,
      kind: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}kind'])!,
      state: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}state'])!,
      cardId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}card_id'])!,
      revisionId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}revision_id'])!,
      archiveId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}archive_id']),
      paths: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}paths'])!,
      originPaths: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}origin_paths']),
      scope: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}scope']),
      createdAt: attachedDatabase.typeMapping
          .read(DriftSqlType.dateTime, data['${effectivePrefix}created_at'])!,
    );
  }

  @override
  $CardFileOperationsTable createAlias(String alias) {
    return $CardFileOperationsTable(attachedDatabase, alias);
  }
}

class CardFileOperation extends DataClass
    implements Insertable<CardFileOperation> {
  final String id;
  final String fingerprint;
  final String requestKey;
  final String kind;
  final String state;
  final String cardId;
  final String revisionId;
  final String? archiveId;
  final String paths;

  /// Original foreign paths are provenance, never local cleanup authority.
  final String? originPaths;
  final String? scope;
  final DateTime createdAt;
  const CardFileOperation(
      {required this.id,
      required this.fingerprint,
      required this.requestKey,
      required this.kind,
      required this.state,
      required this.cardId,
      required this.revisionId,
      this.archiveId,
      required this.paths,
      this.originPaths,
      this.scope,
      required this.createdAt});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['fingerprint'] = Variable<String>(fingerprint);
    map['request_key'] = Variable<String>(requestKey);
    map['kind'] = Variable<String>(kind);
    map['state'] = Variable<String>(state);
    map['card_id'] = Variable<String>(cardId);
    map['revision_id'] = Variable<String>(revisionId);
    if (!nullToAbsent || archiveId != null) {
      map['archive_id'] = Variable<String>(archiveId);
    }
    map['paths'] = Variable<String>(paths);
    if (!nullToAbsent || originPaths != null) {
      map['origin_paths'] = Variable<String>(originPaths);
    }
    if (!nullToAbsent || scope != null) {
      map['scope'] = Variable<String>(scope);
    }
    map['created_at'] = Variable<DateTime>(createdAt);
    return map;
  }

  CardFileOperationsCompanion toCompanion(bool nullToAbsent) {
    return CardFileOperationsCompanion(
      id: Value(id),
      fingerprint: Value(fingerprint),
      requestKey: Value(requestKey),
      kind: Value(kind),
      state: Value(state),
      cardId: Value(cardId),
      revisionId: Value(revisionId),
      archiveId: archiveId == null && nullToAbsent
          ? const Value.absent()
          : Value(archiveId),
      paths: Value(paths),
      originPaths: originPaths == null && nullToAbsent
          ? const Value.absent()
          : Value(originPaths),
      scope:
          scope == null && nullToAbsent ? const Value.absent() : Value(scope),
      createdAt: Value(createdAt),
    );
  }

  factory CardFileOperation.fromJson(Map<String, dynamic> json,
      {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return CardFileOperation(
      id: serializer.fromJson<String>(json['id']),
      fingerprint: serializer.fromJson<String>(json['fingerprint']),
      requestKey: serializer.fromJson<String>(json['requestKey']),
      kind: serializer.fromJson<String>(json['kind']),
      state: serializer.fromJson<String>(json['state']),
      cardId: serializer.fromJson<String>(json['cardId']),
      revisionId: serializer.fromJson<String>(json['revisionId']),
      archiveId: serializer.fromJson<String?>(json['archiveId']),
      paths: serializer.fromJson<String>(json['paths']),
      originPaths: serializer.fromJson<String?>(json['originPaths']),
      scope: serializer.fromJson<String?>(json['scope']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'fingerprint': serializer.toJson<String>(fingerprint),
      'requestKey': serializer.toJson<String>(requestKey),
      'kind': serializer.toJson<String>(kind),
      'state': serializer.toJson<String>(state),
      'cardId': serializer.toJson<String>(cardId),
      'revisionId': serializer.toJson<String>(revisionId),
      'archiveId': serializer.toJson<String?>(archiveId),
      'paths': serializer.toJson<String>(paths),
      'originPaths': serializer.toJson<String?>(originPaths),
      'scope': serializer.toJson<String?>(scope),
      'createdAt': serializer.toJson<DateTime>(createdAt),
    };
  }

  CardFileOperation copyWith(
          {String? id,
          String? fingerprint,
          String? requestKey,
          String? kind,
          String? state,
          String? cardId,
          String? revisionId,
          Value<String?> archiveId = const Value.absent(),
          String? paths,
          Value<String?> originPaths = const Value.absent(),
          Value<String?> scope = const Value.absent(),
          DateTime? createdAt}) =>
      CardFileOperation(
        id: id ?? this.id,
        fingerprint: fingerprint ?? this.fingerprint,
        requestKey: requestKey ?? this.requestKey,
        kind: kind ?? this.kind,
        state: state ?? this.state,
        cardId: cardId ?? this.cardId,
        revisionId: revisionId ?? this.revisionId,
        archiveId: archiveId.present ? archiveId.value : this.archiveId,
        paths: paths ?? this.paths,
        originPaths: originPaths.present ? originPaths.value : this.originPaths,
        scope: scope.present ? scope.value : this.scope,
        createdAt: createdAt ?? this.createdAt,
      );
  CardFileOperation copyWithCompanion(CardFileOperationsCompanion data) {
    return CardFileOperation(
      id: data.id.present ? data.id.value : this.id,
      fingerprint:
          data.fingerprint.present ? data.fingerprint.value : this.fingerprint,
      requestKey:
          data.requestKey.present ? data.requestKey.value : this.requestKey,
      kind: data.kind.present ? data.kind.value : this.kind,
      state: data.state.present ? data.state.value : this.state,
      cardId: data.cardId.present ? data.cardId.value : this.cardId,
      revisionId:
          data.revisionId.present ? data.revisionId.value : this.revisionId,
      archiveId: data.archiveId.present ? data.archiveId.value : this.archiveId,
      paths: data.paths.present ? data.paths.value : this.paths,
      originPaths:
          data.originPaths.present ? data.originPaths.value : this.originPaths,
      scope: data.scope.present ? data.scope.value : this.scope,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('CardFileOperation(')
          ..write('id: $id, ')
          ..write('fingerprint: $fingerprint, ')
          ..write('requestKey: $requestKey, ')
          ..write('kind: $kind, ')
          ..write('state: $state, ')
          ..write('cardId: $cardId, ')
          ..write('revisionId: $revisionId, ')
          ..write('archiveId: $archiveId, ')
          ..write('paths: $paths, ')
          ..write('originPaths: $originPaths, ')
          ..write('scope: $scope, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, fingerprint, requestKey, kind, state,
      cardId, revisionId, archiveId, paths, originPaths, scope, createdAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is CardFileOperation &&
          other.id == this.id &&
          other.fingerprint == this.fingerprint &&
          other.requestKey == this.requestKey &&
          other.kind == this.kind &&
          other.state == this.state &&
          other.cardId == this.cardId &&
          other.revisionId == this.revisionId &&
          other.archiveId == this.archiveId &&
          other.paths == this.paths &&
          other.originPaths == this.originPaths &&
          other.scope == this.scope &&
          other.createdAt == this.createdAt);
}

class CardFileOperationsCompanion extends UpdateCompanion<CardFileOperation> {
  final Value<String> id;
  final Value<String> fingerprint;
  final Value<String> requestKey;
  final Value<String> kind;
  final Value<String> state;
  final Value<String> cardId;
  final Value<String> revisionId;
  final Value<String?> archiveId;
  final Value<String> paths;
  final Value<String?> originPaths;
  final Value<String?> scope;
  final Value<DateTime> createdAt;
  final Value<int> rowid;
  const CardFileOperationsCompanion({
    this.id = const Value.absent(),
    this.fingerprint = const Value.absent(),
    this.requestKey = const Value.absent(),
    this.kind = const Value.absent(),
    this.state = const Value.absent(),
    this.cardId = const Value.absent(),
    this.revisionId = const Value.absent(),
    this.archiveId = const Value.absent(),
    this.paths = const Value.absent(),
    this.originPaths = const Value.absent(),
    this.scope = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  CardFileOperationsCompanion.insert({
    required String id,
    required String fingerprint,
    required String requestKey,
    required String kind,
    required String state,
    required String cardId,
    required String revisionId,
    this.archiveId = const Value.absent(),
    required String paths,
    this.originPaths = const Value.absent(),
    this.scope = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.rowid = const Value.absent(),
  })  : id = Value(id),
        fingerprint = Value(fingerprint),
        requestKey = Value(requestKey),
        kind = Value(kind),
        state = Value(state),
        cardId = Value(cardId),
        revisionId = Value(revisionId),
        paths = Value(paths);
  static Insertable<CardFileOperation> custom({
    Expression<String>? id,
    Expression<String>? fingerprint,
    Expression<String>? requestKey,
    Expression<String>? kind,
    Expression<String>? state,
    Expression<String>? cardId,
    Expression<String>? revisionId,
    Expression<String>? archiveId,
    Expression<String>? paths,
    Expression<String>? originPaths,
    Expression<String>? scope,
    Expression<DateTime>? createdAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (fingerprint != null) 'fingerprint': fingerprint,
      if (requestKey != null) 'request_key': requestKey,
      if (kind != null) 'kind': kind,
      if (state != null) 'state': state,
      if (cardId != null) 'card_id': cardId,
      if (revisionId != null) 'revision_id': revisionId,
      if (archiveId != null) 'archive_id': archiveId,
      if (paths != null) 'paths': paths,
      if (originPaths != null) 'origin_paths': originPaths,
      if (scope != null) 'scope': scope,
      if (createdAt != null) 'created_at': createdAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  CardFileOperationsCompanion copyWith(
      {Value<String>? id,
      Value<String>? fingerprint,
      Value<String>? requestKey,
      Value<String>? kind,
      Value<String>? state,
      Value<String>? cardId,
      Value<String>? revisionId,
      Value<String?>? archiveId,
      Value<String>? paths,
      Value<String?>? originPaths,
      Value<String?>? scope,
      Value<DateTime>? createdAt,
      Value<int>? rowid}) {
    return CardFileOperationsCompanion(
      id: id ?? this.id,
      fingerprint: fingerprint ?? this.fingerprint,
      requestKey: requestKey ?? this.requestKey,
      kind: kind ?? this.kind,
      state: state ?? this.state,
      cardId: cardId ?? this.cardId,
      revisionId: revisionId ?? this.revisionId,
      archiveId: archiveId ?? this.archiveId,
      paths: paths ?? this.paths,
      originPaths: originPaths ?? this.originPaths,
      scope: scope ?? this.scope,
      createdAt: createdAt ?? this.createdAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (fingerprint.present) {
      map['fingerprint'] = Variable<String>(fingerprint.value);
    }
    if (requestKey.present) {
      map['request_key'] = Variable<String>(requestKey.value);
    }
    if (kind.present) {
      map['kind'] = Variable<String>(kind.value);
    }
    if (state.present) {
      map['state'] = Variable<String>(state.value);
    }
    if (cardId.present) {
      map['card_id'] = Variable<String>(cardId.value);
    }
    if (revisionId.present) {
      map['revision_id'] = Variable<String>(revisionId.value);
    }
    if (archiveId.present) {
      map['archive_id'] = Variable<String>(archiveId.value);
    }
    if (paths.present) {
      map['paths'] = Variable<String>(paths.value);
    }
    if (originPaths.present) {
      map['origin_paths'] = Variable<String>(originPaths.value);
    }
    if (scope.present) {
      map['scope'] = Variable<String>(scope.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('CardFileOperationsCompanion(')
          ..write('id: $id, ')
          ..write('fingerprint: $fingerprint, ')
          ..write('requestKey: $requestKey, ')
          ..write('kind: $kind, ')
          ..write('state: $state, ')
          ..write('cardId: $cardId, ')
          ..write('revisionId: $revisionId, ')
          ..write('archiveId: $archiveId, ')
          ..write('paths: $paths, ')
          ..write('originPaths: $originPaths, ')
          ..write('scope: $scope, ')
          ..write('createdAt: $createdAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $BackupRestoreOperationsTable extends BackupRestoreOperations
    with TableInfo<$BackupRestoreOperationsTable, BackupRestoreOperation> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $BackupRestoreOperationsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
      'id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _fingerprintMeta =
      const VerificationMeta('fingerprint');
  @override
  late final GeneratedColumn<String> fingerprint = GeneratedColumn<String>(
      'fingerprint', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _stateMeta = const VerificationMeta('state');
  @override
  late final GeneratedColumn<String> state = GeneratedColumn<String>(
      'state', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _resourcesMeta =
      const VerificationMeta('resources');
  @override
  late final GeneratedColumn<String> resources = GeneratedColumn<String>(
      'resources', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _createdAtMeta =
      const VerificationMeta('createdAt');
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
      'created_at', aliasedName, false,
      type: DriftSqlType.dateTime,
      requiredDuringInsert: false,
      defaultValue: currentDateAndTime);
  @override
  List<GeneratedColumn> get $columns =>
      [id, fingerprint, state, resources, createdAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'backup_restore_operations';
  @override
  VerificationContext validateIntegrity(
      Insertable<BackupRestoreOperation> instance,
      {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('fingerprint')) {
      context.handle(
          _fingerprintMeta,
          fingerprint.isAcceptableOrUnknown(
              data['fingerprint']!, _fingerprintMeta));
    } else if (isInserting) {
      context.missing(_fingerprintMeta);
    }
    if (data.containsKey('state')) {
      context.handle(
          _stateMeta, state.isAcceptableOrUnknown(data['state']!, _stateMeta));
    } else if (isInserting) {
      context.missing(_stateMeta);
    }
    if (data.containsKey('resources')) {
      context.handle(_resourcesMeta,
          resources.isAcceptableOrUnknown(data['resources']!, _resourcesMeta));
    } else if (isInserting) {
      context.missing(_resourcesMeta);
    }
    if (data.containsKey('created_at')) {
      context.handle(_createdAtMeta,
          createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta));
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  BackupRestoreOperation map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return BackupRestoreOperation(
      id: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      fingerprint: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}fingerprint'])!,
      state: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}state'])!,
      resources: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}resources'])!,
      createdAt: attachedDatabase.typeMapping
          .read(DriftSqlType.dateTime, data['${effectivePrefix}created_at'])!,
    );
  }

  @override
  $BackupRestoreOperationsTable createAlias(String alias) {
    return $BackupRestoreOperationsTable(attachedDatabase, alias);
  }
}

class BackupRestoreOperation extends DataClass
    implements Insertable<BackupRestoreOperation> {
  final String id;
  final String fingerprint;
  final String state;
  final String resources;
  final DateTime createdAt;
  const BackupRestoreOperation(
      {required this.id,
      required this.fingerprint,
      required this.state,
      required this.resources,
      required this.createdAt});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['fingerprint'] = Variable<String>(fingerprint);
    map['state'] = Variable<String>(state);
    map['resources'] = Variable<String>(resources);
    map['created_at'] = Variable<DateTime>(createdAt);
    return map;
  }

  BackupRestoreOperationsCompanion toCompanion(bool nullToAbsent) {
    return BackupRestoreOperationsCompanion(
      id: Value(id),
      fingerprint: Value(fingerprint),
      state: Value(state),
      resources: Value(resources),
      createdAt: Value(createdAt),
    );
  }

  factory BackupRestoreOperation.fromJson(Map<String, dynamic> json,
      {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return BackupRestoreOperation(
      id: serializer.fromJson<String>(json['id']),
      fingerprint: serializer.fromJson<String>(json['fingerprint']),
      state: serializer.fromJson<String>(json['state']),
      resources: serializer.fromJson<String>(json['resources']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'fingerprint': serializer.toJson<String>(fingerprint),
      'state': serializer.toJson<String>(state),
      'resources': serializer.toJson<String>(resources),
      'createdAt': serializer.toJson<DateTime>(createdAt),
    };
  }

  BackupRestoreOperation copyWith(
          {String? id,
          String? fingerprint,
          String? state,
          String? resources,
          DateTime? createdAt}) =>
      BackupRestoreOperation(
        id: id ?? this.id,
        fingerprint: fingerprint ?? this.fingerprint,
        state: state ?? this.state,
        resources: resources ?? this.resources,
        createdAt: createdAt ?? this.createdAt,
      );
  BackupRestoreOperation copyWithCompanion(
      BackupRestoreOperationsCompanion data) {
    return BackupRestoreOperation(
      id: data.id.present ? data.id.value : this.id,
      fingerprint:
          data.fingerprint.present ? data.fingerprint.value : this.fingerprint,
      state: data.state.present ? data.state.value : this.state,
      resources: data.resources.present ? data.resources.value : this.resources,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('BackupRestoreOperation(')
          ..write('id: $id, ')
          ..write('fingerprint: $fingerprint, ')
          ..write('state: $state, ')
          ..write('resources: $resources, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, fingerprint, state, resources, createdAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is BackupRestoreOperation &&
          other.id == this.id &&
          other.fingerprint == this.fingerprint &&
          other.state == this.state &&
          other.resources == this.resources &&
          other.createdAt == this.createdAt);
}

class BackupRestoreOperationsCompanion
    extends UpdateCompanion<BackupRestoreOperation> {
  final Value<String> id;
  final Value<String> fingerprint;
  final Value<String> state;
  final Value<String> resources;
  final Value<DateTime> createdAt;
  final Value<int> rowid;
  const BackupRestoreOperationsCompanion({
    this.id = const Value.absent(),
    this.fingerprint = const Value.absent(),
    this.state = const Value.absent(),
    this.resources = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  BackupRestoreOperationsCompanion.insert({
    required String id,
    required String fingerprint,
    required String state,
    required String resources,
    this.createdAt = const Value.absent(),
    this.rowid = const Value.absent(),
  })  : id = Value(id),
        fingerprint = Value(fingerprint),
        state = Value(state),
        resources = Value(resources);
  static Insertable<BackupRestoreOperation> custom({
    Expression<String>? id,
    Expression<String>? fingerprint,
    Expression<String>? state,
    Expression<String>? resources,
    Expression<DateTime>? createdAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (fingerprint != null) 'fingerprint': fingerprint,
      if (state != null) 'state': state,
      if (resources != null) 'resources': resources,
      if (createdAt != null) 'created_at': createdAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  BackupRestoreOperationsCompanion copyWith(
      {Value<String>? id,
      Value<String>? fingerprint,
      Value<String>? state,
      Value<String>? resources,
      Value<DateTime>? createdAt,
      Value<int>? rowid}) {
    return BackupRestoreOperationsCompanion(
      id: id ?? this.id,
      fingerprint: fingerprint ?? this.fingerprint,
      state: state ?? this.state,
      resources: resources ?? this.resources,
      createdAt: createdAt ?? this.createdAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (fingerprint.present) {
      map['fingerprint'] = Variable<String>(fingerprint.value);
    }
    if (state.present) {
      map['state'] = Variable<String>(state.value);
    }
    if (resources.present) {
      map['resources'] = Variable<String>(resources.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('BackupRestoreOperationsCompanion(')
          ..write('id: $id, ')
          ..write('fingerprint: $fingerprint, ')
          ..write('state: $state, ')
          ..write('resources: $resources, ')
          ..write('createdAt: $createdAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $ConversationsTable extends Conversations
    with TableInfo<$ConversationsTable, Conversation> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ConversationsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
      'id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
      'name', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: false,
      defaultValue: const Constant(''));
  static const VerificationMeta _novelIdMeta =
      const VerificationMeta('novelId');
  @override
  late final GeneratedColumn<String> novelId = GeneratedColumn<String>(
      'novel_id', aliasedName, true,
      type: DriftSqlType.string, requiredDuringInsert: false);
  static const VerificationMeta _modeMeta = const VerificationMeta('mode');
  @override
  late final GeneratedColumn<String> mode = GeneratedColumn<String>(
      'mode', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: false,
      defaultValue: const Constant('single'));
  static const VerificationMeta _memberIdsMeta =
      const VerificationMeta('memberIds');
  @override
  late final GeneratedColumn<String> memberIds = GeneratedColumn<String>(
      'member_ids', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: false,
      defaultValue: const Constant('[]'));
  static const VerificationMeta _speakerStrategyMeta =
      const VerificationMeta('speakerStrategy');
  @override
  late final GeneratedColumn<String> speakerStrategy = GeneratedColumn<String>(
      'speaker_strategy', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: false,
      defaultValue: const Constant('manual'));
  static const VerificationMeta _autoContinueMeta =
      const VerificationMeta('autoContinue');
  @override
  late final GeneratedColumn<bool> autoContinue = GeneratedColumn<bool>(
      'auto_continue', aliasedName, false,
      type: DriftSqlType.bool,
      requiredDuringInsert: false,
      defaultConstraints: GeneratedColumn.constraintIsAlways(
          'CHECK ("auto_continue" IN (0, 1))'),
      defaultValue: const Constant(false));
  static const VerificationMeta _rotationIndexMeta =
      const VerificationMeta('rotationIndex');
  @override
  late final GeneratedColumn<int> rotationIndex = GeneratedColumn<int>(
      'rotation_index', aliasedName, false,
      type: DriftSqlType.int,
      requiredDuringInsert: false,
      defaultValue: const Constant(0));
  static const VerificationMeta _modelOverrideMeta =
      const VerificationMeta('modelOverride');
  @override
  late final GeneratedColumn<String> modelOverride = GeneratedColumn<String>(
      'model_override', aliasedName, true,
      type: DriftSqlType.string, requiredDuringInsert: false);
  static const VerificationMeta _paramsMeta = const VerificationMeta('params');
  @override
  late final GeneratedColumn<String> params = GeneratedColumn<String>(
      'params', aliasedName, true,
      type: DriftSqlType.string, requiredDuringInsert: false);
  static const VerificationMeta _memoryMeta = const VerificationMeta('memory');
  @override
  late final GeneratedColumn<String> memory = GeneratedColumn<String>(
      'memory', aliasedName, true,
      type: DriftSqlType.string, requiredDuringInsert: false);
  static const VerificationMeta _worldbookMeta =
      const VerificationMeta('worldbook');
  @override
  late final GeneratedColumn<String> worldbook = GeneratedColumn<String>(
      'worldbook', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: false,
      defaultValue: const Constant('[]'));
  static const VerificationMeta _worldbookStateMeta =
      const VerificationMeta('worldbookState');
  @override
  late final GeneratedColumn<String> worldbookState = GeneratedColumn<String>(
      'worldbook_state', aliasedName, true,
      type: DriftSqlType.string, requiredDuringInsert: false);
  static const VerificationMeta _worldbookIdsMeta =
      const VerificationMeta('worldbookIds');
  @override
  late final GeneratedColumn<String> worldbookIds = GeneratedColumn<String>(
      'worldbook_ids', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: false,
      defaultValue: const Constant('[]'));
  static const VerificationMeta _worldbookSourcePolicyMeta =
      const VerificationMeta('worldbookSourcePolicy');
  @override
  late final GeneratedColumn<String> worldbookSourcePolicy =
      GeneratedColumn<String>('worldbook_source_policy', aliasedName, true,
          type: DriftSqlType.string, requiredDuringInsert: false);
  static const VerificationMeta _gameEngineConfigMeta =
      const VerificationMeta('gameEngineConfig');
  @override
  late final GeneratedColumn<String> gameEngineConfig = GeneratedColumn<String>(
      'game_engine_config', aliasedName, true,
      type: DriftSqlType.string, requiredDuringInsert: false);
  static const VerificationMeta _actorStateMeta =
      const VerificationMeta('actorState');
  @override
  late final GeneratedColumn<String> actorState = GeneratedColumn<String>(
      'actor_state', aliasedName, true,
      type: DriftSqlType.string, requiredDuringInsert: false);
  static const VerificationMeta _storyLinesMeta =
      const VerificationMeta('storyLines');
  @override
  late final GeneratedColumn<String> storyLines = GeneratedColumn<String>(
      'story_lines', aliasedName, true,
      type: DriftSqlType.string, requiredDuringInsert: false);
  static const VerificationMeta _creationRecordMeta =
      const VerificationMeta('creationRecord');
  @override
  late final GeneratedColumn<String> creationRecord = GeneratedColumn<String>(
      'creation_record', aliasedName, true,
      type: DriftSqlType.string, requiredDuringInsert: false);
  static const VerificationMeta _memberRevisionsMeta =
      const VerificationMeta('memberRevisions');
  @override
  late final GeneratedColumn<String> memberRevisions = GeneratedColumn<String>(
      'member_revisions', aliasedName, true,
      type: DriftSqlType.string, requiredDuringInsert: false);
  static const VerificationMeta _memoryScopeMeta =
      const VerificationMeta('memoryScope');
  @override
  late final GeneratedColumn<String> memoryScope = GeneratedColumn<String>(
      'memory_scope', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: false,
      defaultValue: const Constant('legacy'));
  static const VerificationMeta _createdAtMeta =
      const VerificationMeta('createdAt');
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
      'created_at', aliasedName, false,
      type: DriftSqlType.dateTime,
      requiredDuringInsert: false,
      defaultValue: currentDateAndTime);
  static const VerificationMeta _strictModelOverridesMeta =
      const VerificationMeta('strictModelOverrides');
  @override
  late final GeneratedColumn<String> strictModelOverrides =
      GeneratedColumn<String>('strict_model_overrides', aliasedName, true,
          type: DriftSqlType.string, requiredDuringInsert: false);
  static const VerificationMeta _isolationModeMeta =
      const VerificationMeta('isolationMode');
  @override
  late final GeneratedColumn<String> isolationMode = GeneratedColumn<String>(
      'isolation_mode', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: false,
      defaultValue: const Constant('legacy'));
  static const VerificationMeta _isolationDecisionMeta =
      const VerificationMeta('isolationDecision');
  @override
  late final GeneratedColumn<String> isolationDecision =
      GeneratedColumn<String>('isolation_decision', aliasedName, false,
          type: DriftSqlType.string,
          requiredDuringInsert: false,
          defaultValue: const Constant('pending'));
  static const VerificationMeta _isolationRevisionMeta =
      const VerificationMeta('isolationRevision');
  @override
  late final GeneratedColumn<int> isolationRevision = GeneratedColumn<int>(
      'isolation_revision', aliasedName, false,
      type: DriftSqlType.int,
      requiredDuringInsert: false,
      defaultValue: const Constant(0));
  static const VerificationMeta _isolationPendingLinesMeta =
      const VerificationMeta('isolationPendingLines');
  @override
  late final GeneratedColumn<String> isolationPendingLines =
      GeneratedColumn<String>('isolation_pending_lines', aliasedName, false,
          type: DriftSqlType.string,
          requiredDuringInsert: false,
          defaultValue: const Constant('[]'));
  static const VerificationMeta _isolationRestorePendingLinesMeta =
      const VerificationMeta('isolationRestorePendingLines');
  @override
  late final GeneratedColumn<String> isolationRestorePendingLines =
      GeneratedColumn<String>(
          'isolation_restore_pending_lines', aliasedName, false,
          type: DriftSqlType.string,
          requiredDuringInsert: false,
          defaultValue: const Constant('[]'));
  static const VerificationMeta _isolationBootstrapLinesMeta =
      const VerificationMeta('isolationBootstrapLines');
  @override
  late final GeneratedColumn<String> isolationBootstrapLines =
      GeneratedColumn<String>('isolation_bootstrap_lines', aliasedName, false,
          type: DriftSqlType.string,
          requiredDuringInsert: false,
          defaultValue: const Constant('[]'));
  static const VerificationMeta _archivedLegacyMemoryMeta =
      const VerificationMeta('archivedLegacyMemory');
  @override
  late final GeneratedColumn<String> archivedLegacyMemory =
      GeneratedColumn<String>('archived_legacy_memory', aliasedName, true,
          type: DriftSqlType.string, requiredDuringInsert: false);
  static const VerificationMeta _isolationRecoveryBindingsMeta =
      const VerificationMeta('isolationRecoveryBindings');
  @override
  late final GeneratedColumn<String> isolationRecoveryBindings =
      GeneratedColumn<String>('isolation_recovery_bindings', aliasedName, true,
          type: DriftSqlType.string, requiredDuringInsert: false);
  @override
  List<GeneratedColumn> get $columns => [
        id,
        name,
        novelId,
        mode,
        memberIds,
        speakerStrategy,
        autoContinue,
        rotationIndex,
        modelOverride,
        params,
        memory,
        worldbook,
        worldbookState,
        worldbookIds,
        worldbookSourcePolicy,
        gameEngineConfig,
        actorState,
        storyLines,
        creationRecord,
        memberRevisions,
        memoryScope,
        createdAt,
        strictModelOverrides,
        isolationMode,
        isolationDecision,
        isolationRevision,
        isolationPendingLines,
        isolationRestorePendingLines,
        isolationBootstrapLines,
        archivedLegacyMemory,
        isolationRecoveryBindings
      ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'conversations';
  @override
  VerificationContext validateIntegrity(Insertable<Conversation> instance,
      {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('name')) {
      context.handle(
          _nameMeta, name.isAcceptableOrUnknown(data['name']!, _nameMeta));
    }
    if (data.containsKey('novel_id')) {
      context.handle(_novelIdMeta,
          novelId.isAcceptableOrUnknown(data['novel_id']!, _novelIdMeta));
    }
    if (data.containsKey('mode')) {
      context.handle(
          _modeMeta, mode.isAcceptableOrUnknown(data['mode']!, _modeMeta));
    }
    if (data.containsKey('member_ids')) {
      context.handle(_memberIdsMeta,
          memberIds.isAcceptableOrUnknown(data['member_ids']!, _memberIdsMeta));
    }
    if (data.containsKey('speaker_strategy')) {
      context.handle(
          _speakerStrategyMeta,
          speakerStrategy.isAcceptableOrUnknown(
              data['speaker_strategy']!, _speakerStrategyMeta));
    }
    if (data.containsKey('auto_continue')) {
      context.handle(
          _autoContinueMeta,
          autoContinue.isAcceptableOrUnknown(
              data['auto_continue']!, _autoContinueMeta));
    }
    if (data.containsKey('rotation_index')) {
      context.handle(
          _rotationIndexMeta,
          rotationIndex.isAcceptableOrUnknown(
              data['rotation_index']!, _rotationIndexMeta));
    }
    if (data.containsKey('model_override')) {
      context.handle(
          _modelOverrideMeta,
          modelOverride.isAcceptableOrUnknown(
              data['model_override']!, _modelOverrideMeta));
    }
    if (data.containsKey('params')) {
      context.handle(_paramsMeta,
          params.isAcceptableOrUnknown(data['params']!, _paramsMeta));
    }
    if (data.containsKey('memory')) {
      context.handle(_memoryMeta,
          memory.isAcceptableOrUnknown(data['memory']!, _memoryMeta));
    }
    if (data.containsKey('worldbook')) {
      context.handle(_worldbookMeta,
          worldbook.isAcceptableOrUnknown(data['worldbook']!, _worldbookMeta));
    }
    if (data.containsKey('worldbook_state')) {
      context.handle(
          _worldbookStateMeta,
          worldbookState.isAcceptableOrUnknown(
              data['worldbook_state']!, _worldbookStateMeta));
    }
    if (data.containsKey('worldbook_ids')) {
      context.handle(
          _worldbookIdsMeta,
          worldbookIds.isAcceptableOrUnknown(
              data['worldbook_ids']!, _worldbookIdsMeta));
    }
    if (data.containsKey('worldbook_source_policy')) {
      context.handle(
          _worldbookSourcePolicyMeta,
          worldbookSourcePolicy.isAcceptableOrUnknown(
              data['worldbook_source_policy']!, _worldbookSourcePolicyMeta));
    }
    if (data.containsKey('game_engine_config')) {
      context.handle(
          _gameEngineConfigMeta,
          gameEngineConfig.isAcceptableOrUnknown(
              data['game_engine_config']!, _gameEngineConfigMeta));
    }
    if (data.containsKey('actor_state')) {
      context.handle(
          _actorStateMeta,
          actorState.isAcceptableOrUnknown(
              data['actor_state']!, _actorStateMeta));
    }
    if (data.containsKey('story_lines')) {
      context.handle(
          _storyLinesMeta,
          storyLines.isAcceptableOrUnknown(
              data['story_lines']!, _storyLinesMeta));
    }
    if (data.containsKey('creation_record')) {
      context.handle(
          _creationRecordMeta,
          creationRecord.isAcceptableOrUnknown(
              data['creation_record']!, _creationRecordMeta));
    }
    if (data.containsKey('member_revisions')) {
      context.handle(
          _memberRevisionsMeta,
          memberRevisions.isAcceptableOrUnknown(
              data['member_revisions']!, _memberRevisionsMeta));
    }
    if (data.containsKey('memory_scope')) {
      context.handle(
          _memoryScopeMeta,
          memoryScope.isAcceptableOrUnknown(
              data['memory_scope']!, _memoryScopeMeta));
    }
    if (data.containsKey('created_at')) {
      context.handle(_createdAtMeta,
          createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta));
    }
    if (data.containsKey('strict_model_overrides')) {
      context.handle(
          _strictModelOverridesMeta,
          strictModelOverrides.isAcceptableOrUnknown(
              data['strict_model_overrides']!, _strictModelOverridesMeta));
    }
    if (data.containsKey('isolation_mode')) {
      context.handle(
          _isolationModeMeta,
          isolationMode.isAcceptableOrUnknown(
              data['isolation_mode']!, _isolationModeMeta));
    }
    if (data.containsKey('isolation_decision')) {
      context.handle(
          _isolationDecisionMeta,
          isolationDecision.isAcceptableOrUnknown(
              data['isolation_decision']!, _isolationDecisionMeta));
    }
    if (data.containsKey('isolation_revision')) {
      context.handle(
          _isolationRevisionMeta,
          isolationRevision.isAcceptableOrUnknown(
              data['isolation_revision']!, _isolationRevisionMeta));
    }
    if (data.containsKey('isolation_pending_lines')) {
      context.handle(
          _isolationPendingLinesMeta,
          isolationPendingLines.isAcceptableOrUnknown(
              data['isolation_pending_lines']!, _isolationPendingLinesMeta));
    }
    if (data.containsKey('isolation_restore_pending_lines')) {
      context.handle(
          _isolationRestorePendingLinesMeta,
          isolationRestorePendingLines.isAcceptableOrUnknown(
              data['isolation_restore_pending_lines']!,
              _isolationRestorePendingLinesMeta));
    }
    if (data.containsKey('isolation_bootstrap_lines')) {
      context.handle(
          _isolationBootstrapLinesMeta,
          isolationBootstrapLines.isAcceptableOrUnknown(
              data['isolation_bootstrap_lines']!,
              _isolationBootstrapLinesMeta));
    }
    if (data.containsKey('archived_legacy_memory')) {
      context.handle(
          _archivedLegacyMemoryMeta,
          archivedLegacyMemory.isAcceptableOrUnknown(
              data['archived_legacy_memory']!, _archivedLegacyMemoryMeta));
    }
    if (data.containsKey('isolation_recovery_bindings')) {
      context.handle(
          _isolationRecoveryBindingsMeta,
          isolationRecoveryBindings.isAcceptableOrUnknown(
              data['isolation_recovery_bindings']!,
              _isolationRecoveryBindingsMeta));
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  Conversation map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return Conversation(
      id: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      name: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}name'])!,
      novelId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}novel_id']),
      mode: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}mode'])!,
      memberIds: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}member_ids'])!,
      speakerStrategy: attachedDatabase.typeMapping.read(
          DriftSqlType.string, data['${effectivePrefix}speaker_strategy'])!,
      autoContinue: attachedDatabase.typeMapping
          .read(DriftSqlType.bool, data['${effectivePrefix}auto_continue'])!,
      rotationIndex: attachedDatabase.typeMapping
          .read(DriftSqlType.int, data['${effectivePrefix}rotation_index'])!,
      modelOverride: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}model_override']),
      params: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}params']),
      memory: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}memory']),
      worldbook: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}worldbook'])!,
      worldbookState: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}worldbook_state']),
      worldbookIds: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}worldbook_ids'])!,
      worldbookSourcePolicy: attachedDatabase.typeMapping.read(
          DriftSqlType.string,
          data['${effectivePrefix}worldbook_source_policy']),
      gameEngineConfig: attachedDatabase.typeMapping.read(
          DriftSqlType.string, data['${effectivePrefix}game_engine_config']),
      actorState: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}actor_state']),
      storyLines: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}story_lines']),
      creationRecord: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}creation_record']),
      memberRevisions: attachedDatabase.typeMapping.read(
          DriftSqlType.string, data['${effectivePrefix}member_revisions']),
      memoryScope: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}memory_scope'])!,
      createdAt: attachedDatabase.typeMapping
          .read(DriftSqlType.dateTime, data['${effectivePrefix}created_at'])!,
      strictModelOverrides: attachedDatabase.typeMapping.read(
          DriftSqlType.string,
          data['${effectivePrefix}strict_model_overrides']),
      isolationMode: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}isolation_mode'])!,
      isolationDecision: attachedDatabase.typeMapping.read(
          DriftSqlType.string, data['${effectivePrefix}isolation_decision'])!,
      isolationRevision: attachedDatabase.typeMapping.read(
          DriftSqlType.int, data['${effectivePrefix}isolation_revision'])!,
      isolationPendingLines: attachedDatabase.typeMapping.read(
          DriftSqlType.string,
          data['${effectivePrefix}isolation_pending_lines'])!,
      isolationRestorePendingLines: attachedDatabase.typeMapping.read(
          DriftSqlType.string,
          data['${effectivePrefix}isolation_restore_pending_lines'])!,
      isolationBootstrapLines: attachedDatabase.typeMapping.read(
          DriftSqlType.string,
          data['${effectivePrefix}isolation_bootstrap_lines'])!,
      archivedLegacyMemory: attachedDatabase.typeMapping.read(
          DriftSqlType.string,
          data['${effectivePrefix}archived_legacy_memory']),
      isolationRecoveryBindings: attachedDatabase.typeMapping.read(
          DriftSqlType.string,
          data['${effectivePrefix}isolation_recovery_bindings']),
    );
  }

  @override
  $ConversationsTable createAlias(String alias) {
    return $ConversationsTable(attachedDatabase, alias);
  }
}

class Conversation extends DataClass implements Insertable<Conversation> {
  final String id;
  final String name;
  final String? novelId;
  final String mode;
  final String memberIds;
  final String speakerStrategy;
  final bool autoContinue;
  final int rotationIndex;
  final String? modelOverride;
  final String? params;
  final String? memory;
  final String worldbook;
  final String? worldbookState;
  final String worldbookIds;
  final String? worldbookSourcePolicy;
  final String? gameEngineConfig;
  final String? actorState;
  final String? storyLines;
  final String? creationRecord;
  final String? memberRevisions;
  final String memoryScope;
  final DateTime createdAt;
  final String? strictModelOverrides;
  final String isolationMode;
  final String isolationDecision;
  final int isolationRevision;
  final String isolationPendingLines;
  final String isolationRestorePendingLines;
  final String isolationBootstrapLines;
  final String? archivedLegacyMemory;
  final String? isolationRecoveryBindings;
  const Conversation(
      {required this.id,
      required this.name,
      this.novelId,
      required this.mode,
      required this.memberIds,
      required this.speakerStrategy,
      required this.autoContinue,
      required this.rotationIndex,
      this.modelOverride,
      this.params,
      this.memory,
      required this.worldbook,
      this.worldbookState,
      required this.worldbookIds,
      this.worldbookSourcePolicy,
      this.gameEngineConfig,
      this.actorState,
      this.storyLines,
      this.creationRecord,
      this.memberRevisions,
      required this.memoryScope,
      required this.createdAt,
      this.strictModelOverrides,
      required this.isolationMode,
      required this.isolationDecision,
      required this.isolationRevision,
      required this.isolationPendingLines,
      required this.isolationRestorePendingLines,
      required this.isolationBootstrapLines,
      this.archivedLegacyMemory,
      this.isolationRecoveryBindings});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['name'] = Variable<String>(name);
    if (!nullToAbsent || novelId != null) {
      map['novel_id'] = Variable<String>(novelId);
    }
    map['mode'] = Variable<String>(mode);
    map['member_ids'] = Variable<String>(memberIds);
    map['speaker_strategy'] = Variable<String>(speakerStrategy);
    map['auto_continue'] = Variable<bool>(autoContinue);
    map['rotation_index'] = Variable<int>(rotationIndex);
    if (!nullToAbsent || modelOverride != null) {
      map['model_override'] = Variable<String>(modelOverride);
    }
    if (!nullToAbsent || params != null) {
      map['params'] = Variable<String>(params);
    }
    if (!nullToAbsent || memory != null) {
      map['memory'] = Variable<String>(memory);
    }
    map['worldbook'] = Variable<String>(worldbook);
    if (!nullToAbsent || worldbookState != null) {
      map['worldbook_state'] = Variable<String>(worldbookState);
    }
    map['worldbook_ids'] = Variable<String>(worldbookIds);
    if (!nullToAbsent || worldbookSourcePolicy != null) {
      map['worldbook_source_policy'] = Variable<String>(worldbookSourcePolicy);
    }
    if (!nullToAbsent || gameEngineConfig != null) {
      map['game_engine_config'] = Variable<String>(gameEngineConfig);
    }
    if (!nullToAbsent || actorState != null) {
      map['actor_state'] = Variable<String>(actorState);
    }
    if (!nullToAbsent || storyLines != null) {
      map['story_lines'] = Variable<String>(storyLines);
    }
    if (!nullToAbsent || creationRecord != null) {
      map['creation_record'] = Variable<String>(creationRecord);
    }
    if (!nullToAbsent || memberRevisions != null) {
      map['member_revisions'] = Variable<String>(memberRevisions);
    }
    map['memory_scope'] = Variable<String>(memoryScope);
    map['created_at'] = Variable<DateTime>(createdAt);
    if (!nullToAbsent || strictModelOverrides != null) {
      map['strict_model_overrides'] = Variable<String>(strictModelOverrides);
    }
    map['isolation_mode'] = Variable<String>(isolationMode);
    map['isolation_decision'] = Variable<String>(isolationDecision);
    map['isolation_revision'] = Variable<int>(isolationRevision);
    map['isolation_pending_lines'] = Variable<String>(isolationPendingLines);
    map['isolation_restore_pending_lines'] =
        Variable<String>(isolationRestorePendingLines);
    map['isolation_bootstrap_lines'] =
        Variable<String>(isolationBootstrapLines);
    if (!nullToAbsent || archivedLegacyMemory != null) {
      map['archived_legacy_memory'] = Variable<String>(archivedLegacyMemory);
    }
    if (!nullToAbsent || isolationRecoveryBindings != null) {
      map['isolation_recovery_bindings'] =
          Variable<String>(isolationRecoveryBindings);
    }
    return map;
  }

  ConversationsCompanion toCompanion(bool nullToAbsent) {
    return ConversationsCompanion(
      id: Value(id),
      name: Value(name),
      novelId: novelId == null && nullToAbsent
          ? const Value.absent()
          : Value(novelId),
      mode: Value(mode),
      memberIds: Value(memberIds),
      speakerStrategy: Value(speakerStrategy),
      autoContinue: Value(autoContinue),
      rotationIndex: Value(rotationIndex),
      modelOverride: modelOverride == null && nullToAbsent
          ? const Value.absent()
          : Value(modelOverride),
      params:
          params == null && nullToAbsent ? const Value.absent() : Value(params),
      memory:
          memory == null && nullToAbsent ? const Value.absent() : Value(memory),
      worldbook: Value(worldbook),
      worldbookState: worldbookState == null && nullToAbsent
          ? const Value.absent()
          : Value(worldbookState),
      worldbookIds: Value(worldbookIds),
      worldbookSourcePolicy: worldbookSourcePolicy == null && nullToAbsent
          ? const Value.absent()
          : Value(worldbookSourcePolicy),
      gameEngineConfig: gameEngineConfig == null && nullToAbsent
          ? const Value.absent()
          : Value(gameEngineConfig),
      actorState: actorState == null && nullToAbsent
          ? const Value.absent()
          : Value(actorState),
      storyLines: storyLines == null && nullToAbsent
          ? const Value.absent()
          : Value(storyLines),
      creationRecord: creationRecord == null && nullToAbsent
          ? const Value.absent()
          : Value(creationRecord),
      memberRevisions: memberRevisions == null && nullToAbsent
          ? const Value.absent()
          : Value(memberRevisions),
      memoryScope: Value(memoryScope),
      createdAt: Value(createdAt),
      strictModelOverrides: strictModelOverrides == null && nullToAbsent
          ? const Value.absent()
          : Value(strictModelOverrides),
      isolationMode: Value(isolationMode),
      isolationDecision: Value(isolationDecision),
      isolationRevision: Value(isolationRevision),
      isolationPendingLines: Value(isolationPendingLines),
      isolationRestorePendingLines: Value(isolationRestorePendingLines),
      isolationBootstrapLines: Value(isolationBootstrapLines),
      archivedLegacyMemory: archivedLegacyMemory == null && nullToAbsent
          ? const Value.absent()
          : Value(archivedLegacyMemory),
      isolationRecoveryBindings:
          isolationRecoveryBindings == null && nullToAbsent
              ? const Value.absent()
              : Value(isolationRecoveryBindings),
    );
  }

  factory Conversation.fromJson(Map<String, dynamic> json,
      {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return Conversation(
      id: serializer.fromJson<String>(json['id']),
      name: serializer.fromJson<String>(json['name']),
      novelId: serializer.fromJson<String?>(json['novelId']),
      mode: serializer.fromJson<String>(json['mode']),
      memberIds: serializer.fromJson<String>(json['memberIds']),
      speakerStrategy: serializer.fromJson<String>(json['speakerStrategy']),
      autoContinue: serializer.fromJson<bool>(json['autoContinue']),
      rotationIndex: serializer.fromJson<int>(json['rotationIndex']),
      modelOverride: serializer.fromJson<String?>(json['modelOverride']),
      params: serializer.fromJson<String?>(json['params']),
      memory: serializer.fromJson<String?>(json['memory']),
      worldbook: serializer.fromJson<String>(json['worldbook']),
      worldbookState: serializer.fromJson<String?>(json['worldbookState']),
      worldbookIds: serializer.fromJson<String>(json['worldbookIds']),
      worldbookSourcePolicy:
          serializer.fromJson<String?>(json['worldbookSourcePolicy']),
      gameEngineConfig: serializer.fromJson<String?>(json['gameEngineConfig']),
      actorState: serializer.fromJson<String?>(json['actorState']),
      storyLines: serializer.fromJson<String?>(json['storyLines']),
      creationRecord: serializer.fromJson<String?>(json['creationRecord']),
      memberRevisions: serializer.fromJson<String?>(json['memberRevisions']),
      memoryScope: serializer.fromJson<String>(json['memoryScope']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
      strictModelOverrides:
          serializer.fromJson<String?>(json['strictModelOverrides']),
      isolationMode: serializer.fromJson<String>(json['isolationMode']),
      isolationDecision: serializer.fromJson<String>(json['isolationDecision']),
      isolationRevision: serializer.fromJson<int>(json['isolationRevision']),
      isolationPendingLines:
          serializer.fromJson<String>(json['isolationPendingLines']),
      isolationRestorePendingLines:
          serializer.fromJson<String>(json['isolationRestorePendingLines']),
      isolationBootstrapLines:
          serializer.fromJson<String>(json['isolationBootstrapLines']),
      archivedLegacyMemory:
          serializer.fromJson<String?>(json['archivedLegacyMemory']),
      isolationRecoveryBindings:
          serializer.fromJson<String?>(json['isolationRecoveryBindings']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'name': serializer.toJson<String>(name),
      'novelId': serializer.toJson<String?>(novelId),
      'mode': serializer.toJson<String>(mode),
      'memberIds': serializer.toJson<String>(memberIds),
      'speakerStrategy': serializer.toJson<String>(speakerStrategy),
      'autoContinue': serializer.toJson<bool>(autoContinue),
      'rotationIndex': serializer.toJson<int>(rotationIndex),
      'modelOverride': serializer.toJson<String?>(modelOverride),
      'params': serializer.toJson<String?>(params),
      'memory': serializer.toJson<String?>(memory),
      'worldbook': serializer.toJson<String>(worldbook),
      'worldbookState': serializer.toJson<String?>(worldbookState),
      'worldbookIds': serializer.toJson<String>(worldbookIds),
      'worldbookSourcePolicy':
          serializer.toJson<String?>(worldbookSourcePolicy),
      'gameEngineConfig': serializer.toJson<String?>(gameEngineConfig),
      'actorState': serializer.toJson<String?>(actorState),
      'storyLines': serializer.toJson<String?>(storyLines),
      'creationRecord': serializer.toJson<String?>(creationRecord),
      'memberRevisions': serializer.toJson<String?>(memberRevisions),
      'memoryScope': serializer.toJson<String>(memoryScope),
      'createdAt': serializer.toJson<DateTime>(createdAt),
      'strictModelOverrides': serializer.toJson<String?>(strictModelOverrides),
      'isolationMode': serializer.toJson<String>(isolationMode),
      'isolationDecision': serializer.toJson<String>(isolationDecision),
      'isolationRevision': serializer.toJson<int>(isolationRevision),
      'isolationPendingLines': serializer.toJson<String>(isolationPendingLines),
      'isolationRestorePendingLines':
          serializer.toJson<String>(isolationRestorePendingLines),
      'isolationBootstrapLines':
          serializer.toJson<String>(isolationBootstrapLines),
      'archivedLegacyMemory': serializer.toJson<String?>(archivedLegacyMemory),
      'isolationRecoveryBindings':
          serializer.toJson<String?>(isolationRecoveryBindings),
    };
  }

  Conversation copyWith(
          {String? id,
          String? name,
          Value<String?> novelId = const Value.absent(),
          String? mode,
          String? memberIds,
          String? speakerStrategy,
          bool? autoContinue,
          int? rotationIndex,
          Value<String?> modelOverride = const Value.absent(),
          Value<String?> params = const Value.absent(),
          Value<String?> memory = const Value.absent(),
          String? worldbook,
          Value<String?> worldbookState = const Value.absent(),
          String? worldbookIds,
          Value<String?> worldbookSourcePolicy = const Value.absent(),
          Value<String?> gameEngineConfig = const Value.absent(),
          Value<String?> actorState = const Value.absent(),
          Value<String?> storyLines = const Value.absent(),
          Value<String?> creationRecord = const Value.absent(),
          Value<String?> memberRevisions = const Value.absent(),
          String? memoryScope,
          DateTime? createdAt,
          Value<String?> strictModelOverrides = const Value.absent(),
          String? isolationMode,
          String? isolationDecision,
          int? isolationRevision,
          String? isolationPendingLines,
          String? isolationRestorePendingLines,
          String? isolationBootstrapLines,
          Value<String?> archivedLegacyMemory = const Value.absent(),
          Value<String?> isolationRecoveryBindings = const Value.absent()}) =>
      Conversation(
        id: id ?? this.id,
        name: name ?? this.name,
        novelId: novelId.present ? novelId.value : this.novelId,
        mode: mode ?? this.mode,
        memberIds: memberIds ?? this.memberIds,
        speakerStrategy: speakerStrategy ?? this.speakerStrategy,
        autoContinue: autoContinue ?? this.autoContinue,
        rotationIndex: rotationIndex ?? this.rotationIndex,
        modelOverride:
            modelOverride.present ? modelOverride.value : this.modelOverride,
        params: params.present ? params.value : this.params,
        memory: memory.present ? memory.value : this.memory,
        worldbook: worldbook ?? this.worldbook,
        worldbookState:
            worldbookState.present ? worldbookState.value : this.worldbookState,
        worldbookIds: worldbookIds ?? this.worldbookIds,
        worldbookSourcePolicy: worldbookSourcePolicy.present
            ? worldbookSourcePolicy.value
            : this.worldbookSourcePolicy,
        gameEngineConfig: gameEngineConfig.present
            ? gameEngineConfig.value
            : this.gameEngineConfig,
        actorState: actorState.present ? actorState.value : this.actorState,
        storyLines: storyLines.present ? storyLines.value : this.storyLines,
        creationRecord:
            creationRecord.present ? creationRecord.value : this.creationRecord,
        memberRevisions: memberRevisions.present
            ? memberRevisions.value
            : this.memberRevisions,
        memoryScope: memoryScope ?? this.memoryScope,
        createdAt: createdAt ?? this.createdAt,
        strictModelOverrides: strictModelOverrides.present
            ? strictModelOverrides.value
            : this.strictModelOverrides,
        isolationMode: isolationMode ?? this.isolationMode,
        isolationDecision: isolationDecision ?? this.isolationDecision,
        isolationRevision: isolationRevision ?? this.isolationRevision,
        isolationPendingLines:
            isolationPendingLines ?? this.isolationPendingLines,
        isolationRestorePendingLines:
            isolationRestorePendingLines ?? this.isolationRestorePendingLines,
        isolationBootstrapLines:
            isolationBootstrapLines ?? this.isolationBootstrapLines,
        archivedLegacyMemory: archivedLegacyMemory.present
            ? archivedLegacyMemory.value
            : this.archivedLegacyMemory,
        isolationRecoveryBindings: isolationRecoveryBindings.present
            ? isolationRecoveryBindings.value
            : this.isolationRecoveryBindings,
      );
  Conversation copyWithCompanion(ConversationsCompanion data) {
    return Conversation(
      id: data.id.present ? data.id.value : this.id,
      name: data.name.present ? data.name.value : this.name,
      novelId: data.novelId.present ? data.novelId.value : this.novelId,
      mode: data.mode.present ? data.mode.value : this.mode,
      memberIds: data.memberIds.present ? data.memberIds.value : this.memberIds,
      speakerStrategy: data.speakerStrategy.present
          ? data.speakerStrategy.value
          : this.speakerStrategy,
      autoContinue: data.autoContinue.present
          ? data.autoContinue.value
          : this.autoContinue,
      rotationIndex: data.rotationIndex.present
          ? data.rotationIndex.value
          : this.rotationIndex,
      modelOverride: data.modelOverride.present
          ? data.modelOverride.value
          : this.modelOverride,
      params: data.params.present ? data.params.value : this.params,
      memory: data.memory.present ? data.memory.value : this.memory,
      worldbook: data.worldbook.present ? data.worldbook.value : this.worldbook,
      worldbookState: data.worldbookState.present
          ? data.worldbookState.value
          : this.worldbookState,
      worldbookIds: data.worldbookIds.present
          ? data.worldbookIds.value
          : this.worldbookIds,
      worldbookSourcePolicy: data.worldbookSourcePolicy.present
          ? data.worldbookSourcePolicy.value
          : this.worldbookSourcePolicy,
      gameEngineConfig: data.gameEngineConfig.present
          ? data.gameEngineConfig.value
          : this.gameEngineConfig,
      actorState:
          data.actorState.present ? data.actorState.value : this.actorState,
      storyLines:
          data.storyLines.present ? data.storyLines.value : this.storyLines,
      creationRecord: data.creationRecord.present
          ? data.creationRecord.value
          : this.creationRecord,
      memberRevisions: data.memberRevisions.present
          ? data.memberRevisions.value
          : this.memberRevisions,
      memoryScope:
          data.memoryScope.present ? data.memoryScope.value : this.memoryScope,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      strictModelOverrides: data.strictModelOverrides.present
          ? data.strictModelOverrides.value
          : this.strictModelOverrides,
      isolationMode: data.isolationMode.present
          ? data.isolationMode.value
          : this.isolationMode,
      isolationDecision: data.isolationDecision.present
          ? data.isolationDecision.value
          : this.isolationDecision,
      isolationRevision: data.isolationRevision.present
          ? data.isolationRevision.value
          : this.isolationRevision,
      isolationPendingLines: data.isolationPendingLines.present
          ? data.isolationPendingLines.value
          : this.isolationPendingLines,
      isolationRestorePendingLines: data.isolationRestorePendingLines.present
          ? data.isolationRestorePendingLines.value
          : this.isolationRestorePendingLines,
      isolationBootstrapLines: data.isolationBootstrapLines.present
          ? data.isolationBootstrapLines.value
          : this.isolationBootstrapLines,
      archivedLegacyMemory: data.archivedLegacyMemory.present
          ? data.archivedLegacyMemory.value
          : this.archivedLegacyMemory,
      isolationRecoveryBindings: data.isolationRecoveryBindings.present
          ? data.isolationRecoveryBindings.value
          : this.isolationRecoveryBindings,
    );
  }

  @override
  String toString() {
    return (StringBuffer('Conversation(')
          ..write('id: $id, ')
          ..write('name: $name, ')
          ..write('novelId: $novelId, ')
          ..write('mode: $mode, ')
          ..write('memberIds: $memberIds, ')
          ..write('speakerStrategy: $speakerStrategy, ')
          ..write('autoContinue: $autoContinue, ')
          ..write('rotationIndex: $rotationIndex, ')
          ..write('modelOverride: $modelOverride, ')
          ..write('params: $params, ')
          ..write('memory: $memory, ')
          ..write('worldbook: $worldbook, ')
          ..write('worldbookState: $worldbookState, ')
          ..write('worldbookIds: $worldbookIds, ')
          ..write('worldbookSourcePolicy: $worldbookSourcePolicy, ')
          ..write('gameEngineConfig: $gameEngineConfig, ')
          ..write('actorState: $actorState, ')
          ..write('storyLines: $storyLines, ')
          ..write('creationRecord: $creationRecord, ')
          ..write('memberRevisions: $memberRevisions, ')
          ..write('memoryScope: $memoryScope, ')
          ..write('createdAt: $createdAt, ')
          ..write('strictModelOverrides: $strictModelOverrides, ')
          ..write('isolationMode: $isolationMode, ')
          ..write('isolationDecision: $isolationDecision, ')
          ..write('isolationRevision: $isolationRevision, ')
          ..write('isolationPendingLines: $isolationPendingLines, ')
          ..write(
              'isolationRestorePendingLines: $isolationRestorePendingLines, ')
          ..write('isolationBootstrapLines: $isolationBootstrapLines, ')
          ..write('archivedLegacyMemory: $archivedLegacyMemory, ')
          ..write('isolationRecoveryBindings: $isolationRecoveryBindings')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hashAll([
        id,
        name,
        novelId,
        mode,
        memberIds,
        speakerStrategy,
        autoContinue,
        rotationIndex,
        modelOverride,
        params,
        memory,
        worldbook,
        worldbookState,
        worldbookIds,
        worldbookSourcePolicy,
        gameEngineConfig,
        actorState,
        storyLines,
        creationRecord,
        memberRevisions,
        memoryScope,
        createdAt,
        strictModelOverrides,
        isolationMode,
        isolationDecision,
        isolationRevision,
        isolationPendingLines,
        isolationRestorePendingLines,
        isolationBootstrapLines,
        archivedLegacyMemory,
        isolationRecoveryBindings
      ]);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is Conversation &&
          other.id == this.id &&
          other.name == this.name &&
          other.novelId == this.novelId &&
          other.mode == this.mode &&
          other.memberIds == this.memberIds &&
          other.speakerStrategy == this.speakerStrategy &&
          other.autoContinue == this.autoContinue &&
          other.rotationIndex == this.rotationIndex &&
          other.modelOverride == this.modelOverride &&
          other.params == this.params &&
          other.memory == this.memory &&
          other.worldbook == this.worldbook &&
          other.worldbookState == this.worldbookState &&
          other.worldbookIds == this.worldbookIds &&
          other.worldbookSourcePolicy == this.worldbookSourcePolicy &&
          other.gameEngineConfig == this.gameEngineConfig &&
          other.actorState == this.actorState &&
          other.storyLines == this.storyLines &&
          other.creationRecord == this.creationRecord &&
          other.memberRevisions == this.memberRevisions &&
          other.memoryScope == this.memoryScope &&
          other.createdAt == this.createdAt &&
          other.strictModelOverrides == this.strictModelOverrides &&
          other.isolationMode == this.isolationMode &&
          other.isolationDecision == this.isolationDecision &&
          other.isolationRevision == this.isolationRevision &&
          other.isolationPendingLines == this.isolationPendingLines &&
          other.isolationRestorePendingLines ==
              this.isolationRestorePendingLines &&
          other.isolationBootstrapLines == this.isolationBootstrapLines &&
          other.archivedLegacyMemory == this.archivedLegacyMemory &&
          other.isolationRecoveryBindings == this.isolationRecoveryBindings);
}

class ConversationsCompanion extends UpdateCompanion<Conversation> {
  final Value<String> id;
  final Value<String> name;
  final Value<String?> novelId;
  final Value<String> mode;
  final Value<String> memberIds;
  final Value<String> speakerStrategy;
  final Value<bool> autoContinue;
  final Value<int> rotationIndex;
  final Value<String?> modelOverride;
  final Value<String?> params;
  final Value<String?> memory;
  final Value<String> worldbook;
  final Value<String?> worldbookState;
  final Value<String> worldbookIds;
  final Value<String?> worldbookSourcePolicy;
  final Value<String?> gameEngineConfig;
  final Value<String?> actorState;
  final Value<String?> storyLines;
  final Value<String?> creationRecord;
  final Value<String?> memberRevisions;
  final Value<String> memoryScope;
  final Value<DateTime> createdAt;
  final Value<String?> strictModelOverrides;
  final Value<String> isolationMode;
  final Value<String> isolationDecision;
  final Value<int> isolationRevision;
  final Value<String> isolationPendingLines;
  final Value<String> isolationRestorePendingLines;
  final Value<String> isolationBootstrapLines;
  final Value<String?> archivedLegacyMemory;
  final Value<String?> isolationRecoveryBindings;
  final Value<int> rowid;
  const ConversationsCompanion({
    this.id = const Value.absent(),
    this.name = const Value.absent(),
    this.novelId = const Value.absent(),
    this.mode = const Value.absent(),
    this.memberIds = const Value.absent(),
    this.speakerStrategy = const Value.absent(),
    this.autoContinue = const Value.absent(),
    this.rotationIndex = const Value.absent(),
    this.modelOverride = const Value.absent(),
    this.params = const Value.absent(),
    this.memory = const Value.absent(),
    this.worldbook = const Value.absent(),
    this.worldbookState = const Value.absent(),
    this.worldbookIds = const Value.absent(),
    this.worldbookSourcePolicy = const Value.absent(),
    this.gameEngineConfig = const Value.absent(),
    this.actorState = const Value.absent(),
    this.storyLines = const Value.absent(),
    this.creationRecord = const Value.absent(),
    this.memberRevisions = const Value.absent(),
    this.memoryScope = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.strictModelOverrides = const Value.absent(),
    this.isolationMode = const Value.absent(),
    this.isolationDecision = const Value.absent(),
    this.isolationRevision = const Value.absent(),
    this.isolationPendingLines = const Value.absent(),
    this.isolationRestorePendingLines = const Value.absent(),
    this.isolationBootstrapLines = const Value.absent(),
    this.archivedLegacyMemory = const Value.absent(),
    this.isolationRecoveryBindings = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  ConversationsCompanion.insert({
    required String id,
    this.name = const Value.absent(),
    this.novelId = const Value.absent(),
    this.mode = const Value.absent(),
    this.memberIds = const Value.absent(),
    this.speakerStrategy = const Value.absent(),
    this.autoContinue = const Value.absent(),
    this.rotationIndex = const Value.absent(),
    this.modelOverride = const Value.absent(),
    this.params = const Value.absent(),
    this.memory = const Value.absent(),
    this.worldbook = const Value.absent(),
    this.worldbookState = const Value.absent(),
    this.worldbookIds = const Value.absent(),
    this.worldbookSourcePolicy = const Value.absent(),
    this.gameEngineConfig = const Value.absent(),
    this.actorState = const Value.absent(),
    this.storyLines = const Value.absent(),
    this.creationRecord = const Value.absent(),
    this.memberRevisions = const Value.absent(),
    this.memoryScope = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.strictModelOverrides = const Value.absent(),
    this.isolationMode = const Value.absent(),
    this.isolationDecision = const Value.absent(),
    this.isolationRevision = const Value.absent(),
    this.isolationPendingLines = const Value.absent(),
    this.isolationRestorePendingLines = const Value.absent(),
    this.isolationBootstrapLines = const Value.absent(),
    this.archivedLegacyMemory = const Value.absent(),
    this.isolationRecoveryBindings = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id);
  static Insertable<Conversation> custom({
    Expression<String>? id,
    Expression<String>? name,
    Expression<String>? novelId,
    Expression<String>? mode,
    Expression<String>? memberIds,
    Expression<String>? speakerStrategy,
    Expression<bool>? autoContinue,
    Expression<int>? rotationIndex,
    Expression<String>? modelOverride,
    Expression<String>? params,
    Expression<String>? memory,
    Expression<String>? worldbook,
    Expression<String>? worldbookState,
    Expression<String>? worldbookIds,
    Expression<String>? worldbookSourcePolicy,
    Expression<String>? gameEngineConfig,
    Expression<String>? actorState,
    Expression<String>? storyLines,
    Expression<String>? creationRecord,
    Expression<String>? memberRevisions,
    Expression<String>? memoryScope,
    Expression<DateTime>? createdAt,
    Expression<String>? strictModelOverrides,
    Expression<String>? isolationMode,
    Expression<String>? isolationDecision,
    Expression<int>? isolationRevision,
    Expression<String>? isolationPendingLines,
    Expression<String>? isolationRestorePendingLines,
    Expression<String>? isolationBootstrapLines,
    Expression<String>? archivedLegacyMemory,
    Expression<String>? isolationRecoveryBindings,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (name != null) 'name': name,
      if (novelId != null) 'novel_id': novelId,
      if (mode != null) 'mode': mode,
      if (memberIds != null) 'member_ids': memberIds,
      if (speakerStrategy != null) 'speaker_strategy': speakerStrategy,
      if (autoContinue != null) 'auto_continue': autoContinue,
      if (rotationIndex != null) 'rotation_index': rotationIndex,
      if (modelOverride != null) 'model_override': modelOverride,
      if (params != null) 'params': params,
      if (memory != null) 'memory': memory,
      if (worldbook != null) 'worldbook': worldbook,
      if (worldbookState != null) 'worldbook_state': worldbookState,
      if (worldbookIds != null) 'worldbook_ids': worldbookIds,
      if (worldbookSourcePolicy != null)
        'worldbook_source_policy': worldbookSourcePolicy,
      if (gameEngineConfig != null) 'game_engine_config': gameEngineConfig,
      if (actorState != null) 'actor_state': actorState,
      if (storyLines != null) 'story_lines': storyLines,
      if (creationRecord != null) 'creation_record': creationRecord,
      if (memberRevisions != null) 'member_revisions': memberRevisions,
      if (memoryScope != null) 'memory_scope': memoryScope,
      if (createdAt != null) 'created_at': createdAt,
      if (strictModelOverrides != null)
        'strict_model_overrides': strictModelOverrides,
      if (isolationMode != null) 'isolation_mode': isolationMode,
      if (isolationDecision != null) 'isolation_decision': isolationDecision,
      if (isolationRevision != null) 'isolation_revision': isolationRevision,
      if (isolationPendingLines != null)
        'isolation_pending_lines': isolationPendingLines,
      if (isolationRestorePendingLines != null)
        'isolation_restore_pending_lines': isolationRestorePendingLines,
      if (isolationBootstrapLines != null)
        'isolation_bootstrap_lines': isolationBootstrapLines,
      if (archivedLegacyMemory != null)
        'archived_legacy_memory': archivedLegacyMemory,
      if (isolationRecoveryBindings != null)
        'isolation_recovery_bindings': isolationRecoveryBindings,
      if (rowid != null) 'rowid': rowid,
    });
  }

  ConversationsCompanion copyWith(
      {Value<String>? id,
      Value<String>? name,
      Value<String?>? novelId,
      Value<String>? mode,
      Value<String>? memberIds,
      Value<String>? speakerStrategy,
      Value<bool>? autoContinue,
      Value<int>? rotationIndex,
      Value<String?>? modelOverride,
      Value<String?>? params,
      Value<String?>? memory,
      Value<String>? worldbook,
      Value<String?>? worldbookState,
      Value<String>? worldbookIds,
      Value<String?>? worldbookSourcePolicy,
      Value<String?>? gameEngineConfig,
      Value<String?>? actorState,
      Value<String?>? storyLines,
      Value<String?>? creationRecord,
      Value<String?>? memberRevisions,
      Value<String>? memoryScope,
      Value<DateTime>? createdAt,
      Value<String?>? strictModelOverrides,
      Value<String>? isolationMode,
      Value<String>? isolationDecision,
      Value<int>? isolationRevision,
      Value<String>? isolationPendingLines,
      Value<String>? isolationRestorePendingLines,
      Value<String>? isolationBootstrapLines,
      Value<String?>? archivedLegacyMemory,
      Value<String?>? isolationRecoveryBindings,
      Value<int>? rowid}) {
    return ConversationsCompanion(
      id: id ?? this.id,
      name: name ?? this.name,
      novelId: novelId ?? this.novelId,
      mode: mode ?? this.mode,
      memberIds: memberIds ?? this.memberIds,
      speakerStrategy: speakerStrategy ?? this.speakerStrategy,
      autoContinue: autoContinue ?? this.autoContinue,
      rotationIndex: rotationIndex ?? this.rotationIndex,
      modelOverride: modelOverride ?? this.modelOverride,
      params: params ?? this.params,
      memory: memory ?? this.memory,
      worldbook: worldbook ?? this.worldbook,
      worldbookState: worldbookState ?? this.worldbookState,
      worldbookIds: worldbookIds ?? this.worldbookIds,
      worldbookSourcePolicy:
          worldbookSourcePolicy ?? this.worldbookSourcePolicy,
      gameEngineConfig: gameEngineConfig ?? this.gameEngineConfig,
      actorState: actorState ?? this.actorState,
      storyLines: storyLines ?? this.storyLines,
      creationRecord: creationRecord ?? this.creationRecord,
      memberRevisions: memberRevisions ?? this.memberRevisions,
      memoryScope: memoryScope ?? this.memoryScope,
      createdAt: createdAt ?? this.createdAt,
      strictModelOverrides: strictModelOverrides ?? this.strictModelOverrides,
      isolationMode: isolationMode ?? this.isolationMode,
      isolationDecision: isolationDecision ?? this.isolationDecision,
      isolationRevision: isolationRevision ?? this.isolationRevision,
      isolationPendingLines:
          isolationPendingLines ?? this.isolationPendingLines,
      isolationRestorePendingLines:
          isolationRestorePendingLines ?? this.isolationRestorePendingLines,
      isolationBootstrapLines:
          isolationBootstrapLines ?? this.isolationBootstrapLines,
      archivedLegacyMemory: archivedLegacyMemory ?? this.archivedLegacyMemory,
      isolationRecoveryBindings:
          isolationRecoveryBindings ?? this.isolationRecoveryBindings,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (novelId.present) {
      map['novel_id'] = Variable<String>(novelId.value);
    }
    if (mode.present) {
      map['mode'] = Variable<String>(mode.value);
    }
    if (memberIds.present) {
      map['member_ids'] = Variable<String>(memberIds.value);
    }
    if (speakerStrategy.present) {
      map['speaker_strategy'] = Variable<String>(speakerStrategy.value);
    }
    if (autoContinue.present) {
      map['auto_continue'] = Variable<bool>(autoContinue.value);
    }
    if (rotationIndex.present) {
      map['rotation_index'] = Variable<int>(rotationIndex.value);
    }
    if (modelOverride.present) {
      map['model_override'] = Variable<String>(modelOverride.value);
    }
    if (params.present) {
      map['params'] = Variable<String>(params.value);
    }
    if (memory.present) {
      map['memory'] = Variable<String>(memory.value);
    }
    if (worldbook.present) {
      map['worldbook'] = Variable<String>(worldbook.value);
    }
    if (worldbookState.present) {
      map['worldbook_state'] = Variable<String>(worldbookState.value);
    }
    if (worldbookIds.present) {
      map['worldbook_ids'] = Variable<String>(worldbookIds.value);
    }
    if (worldbookSourcePolicy.present) {
      map['worldbook_source_policy'] =
          Variable<String>(worldbookSourcePolicy.value);
    }
    if (gameEngineConfig.present) {
      map['game_engine_config'] = Variable<String>(gameEngineConfig.value);
    }
    if (actorState.present) {
      map['actor_state'] = Variable<String>(actorState.value);
    }
    if (storyLines.present) {
      map['story_lines'] = Variable<String>(storyLines.value);
    }
    if (creationRecord.present) {
      map['creation_record'] = Variable<String>(creationRecord.value);
    }
    if (memberRevisions.present) {
      map['member_revisions'] = Variable<String>(memberRevisions.value);
    }
    if (memoryScope.present) {
      map['memory_scope'] = Variable<String>(memoryScope.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (strictModelOverrides.present) {
      map['strict_model_overrides'] =
          Variable<String>(strictModelOverrides.value);
    }
    if (isolationMode.present) {
      map['isolation_mode'] = Variable<String>(isolationMode.value);
    }
    if (isolationDecision.present) {
      map['isolation_decision'] = Variable<String>(isolationDecision.value);
    }
    if (isolationRevision.present) {
      map['isolation_revision'] = Variable<int>(isolationRevision.value);
    }
    if (isolationPendingLines.present) {
      map['isolation_pending_lines'] =
          Variable<String>(isolationPendingLines.value);
    }
    if (isolationRestorePendingLines.present) {
      map['isolation_restore_pending_lines'] =
          Variable<String>(isolationRestorePendingLines.value);
    }
    if (isolationBootstrapLines.present) {
      map['isolation_bootstrap_lines'] =
          Variable<String>(isolationBootstrapLines.value);
    }
    if (archivedLegacyMemory.present) {
      map['archived_legacy_memory'] =
          Variable<String>(archivedLegacyMemory.value);
    }
    if (isolationRecoveryBindings.present) {
      map['isolation_recovery_bindings'] =
          Variable<String>(isolationRecoveryBindings.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ConversationsCompanion(')
          ..write('id: $id, ')
          ..write('name: $name, ')
          ..write('novelId: $novelId, ')
          ..write('mode: $mode, ')
          ..write('memberIds: $memberIds, ')
          ..write('speakerStrategy: $speakerStrategy, ')
          ..write('autoContinue: $autoContinue, ')
          ..write('rotationIndex: $rotationIndex, ')
          ..write('modelOverride: $modelOverride, ')
          ..write('params: $params, ')
          ..write('memory: $memory, ')
          ..write('worldbook: $worldbook, ')
          ..write('worldbookState: $worldbookState, ')
          ..write('worldbookIds: $worldbookIds, ')
          ..write('worldbookSourcePolicy: $worldbookSourcePolicy, ')
          ..write('gameEngineConfig: $gameEngineConfig, ')
          ..write('actorState: $actorState, ')
          ..write('storyLines: $storyLines, ')
          ..write('creationRecord: $creationRecord, ')
          ..write('memberRevisions: $memberRevisions, ')
          ..write('memoryScope: $memoryScope, ')
          ..write('createdAt: $createdAt, ')
          ..write('strictModelOverrides: $strictModelOverrides, ')
          ..write('isolationMode: $isolationMode, ')
          ..write('isolationDecision: $isolationDecision, ')
          ..write('isolationRevision: $isolationRevision, ')
          ..write('isolationPendingLines: $isolationPendingLines, ')
          ..write(
              'isolationRestorePendingLines: $isolationRestorePendingLines, ')
          ..write('isolationBootstrapLines: $isolationBootstrapLines, ')
          ..write('archivedLegacyMemory: $archivedLegacyMemory, ')
          ..write('isolationRecoveryBindings: $isolationRecoveryBindings, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $MessagesTable extends Messages with TableInfo<$MessagesTable, Message> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $MessagesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
      'id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _sessionIdMeta =
      const VerificationMeta('sessionId');
  @override
  late final GeneratedColumn<String> sessionId = GeneratedColumn<String>(
      'session_id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _roleMeta = const VerificationMeta('role');
  @override
  late final GeneratedColumn<String> role = GeneratedColumn<String>(
      'role', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _characterIdMeta =
      const VerificationMeta('characterId');
  @override
  late final GeneratedColumn<String> characterId = GeneratedColumn<String>(
      'character_id', aliasedName, true,
      type: DriftSqlType.string, requiredDuringInsert: false);
  static const VerificationMeta _contentMeta =
      const VerificationMeta('content');
  @override
  late final GeneratedColumn<String> content = GeneratedColumn<String>(
      'content', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: false,
      defaultValue: const Constant(''));
  static const VerificationMeta _modelIdMeta =
      const VerificationMeta('modelId');
  @override
  late final GeneratedColumn<String> modelId = GeneratedColumn<String>(
      'model_id', aliasedName, true,
      type: DriftSqlType.string, requiredDuringInsert: false);
  static const VerificationMeta _provenanceMeta =
      const VerificationMeta('provenance');
  @override
  late final GeneratedColumn<String> provenance = GeneratedColumn<String>(
      'provenance', aliasedName, true,
      type: DriftSqlType.string, requiredDuringInsert: false);
  static const VerificationMeta _groupIdMeta =
      const VerificationMeta('groupId');
  @override
  late final GeneratedColumn<String> groupId = GeneratedColumn<String>(
      'group_id', aliasedName, true,
      type: DriftSqlType.string, requiredDuringInsert: false);
  static const VerificationMeta _versionMeta =
      const VerificationMeta('version');
  @override
  late final GeneratedColumn<int> version = GeneratedColumn<int>(
      'version', aliasedName, false,
      type: DriftSqlType.int,
      requiredDuringInsert: false,
      defaultValue: const Constant(0));
  static const VerificationMeta _isSelectedMeta =
      const VerificationMeta('isSelected');
  @override
  late final GeneratedColumn<bool> isSelected = GeneratedColumn<bool>(
      'is_selected', aliasedName, false,
      type: DriftSqlType.bool,
      requiredDuringInsert: false,
      defaultConstraints:
          GeneratedColumn.constraintIsAlways('CHECK ("is_selected" IN (0, 1))'),
      defaultValue: const Constant(true));
  static const VerificationMeta _variantMeta =
      const VerificationMeta('variant');
  @override
  late final GeneratedColumn<String> variant = GeneratedColumn<String>(
      'variant', aliasedName, true,
      type: DriftSqlType.string, requiredDuringInsert: false);
  static const VerificationMeta _storyLineIdMeta =
      const VerificationMeta('storyLineId');
  @override
  late final GeneratedColumn<String> storyLineId = GeneratedColumn<String>(
      'story_line_id', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: false,
      defaultValue: const Constant('main'));
  static const VerificationMeta _createdAtMeta =
      const VerificationMeta('createdAt');
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
      'created_at', aliasedName, false,
      type: DriftSqlType.dateTime,
      requiredDuringInsert: false,
      defaultValue: currentDateAndTime);
  static const VerificationMeta _visibilityMeta =
      const VerificationMeta('visibility');
  @override
  late final GeneratedColumn<String> visibility = GeneratedColumn<String>(
      'visibility', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: false,
      defaultValue: const Constant('public'));
  static const VerificationMeta _quarantineReasonMeta =
      const VerificationMeta('quarantineReason');
  @override
  late final GeneratedColumn<String> quarantineReason = GeneratedColumn<String>(
      'quarantine_reason', aliasedName, true,
      type: DriftSqlType.string, requiredDuringInsert: false);
  @override
  List<GeneratedColumn> get $columns => [
        id,
        sessionId,
        role,
        characterId,
        content,
        modelId,
        provenance,
        groupId,
        version,
        isSelected,
        variant,
        storyLineId,
        createdAt,
        visibility,
        quarantineReason
      ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'messages';
  @override
  VerificationContext validateIntegrity(Insertable<Message> instance,
      {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('session_id')) {
      context.handle(_sessionIdMeta,
          sessionId.isAcceptableOrUnknown(data['session_id']!, _sessionIdMeta));
    } else if (isInserting) {
      context.missing(_sessionIdMeta);
    }
    if (data.containsKey('role')) {
      context.handle(
          _roleMeta, role.isAcceptableOrUnknown(data['role']!, _roleMeta));
    } else if (isInserting) {
      context.missing(_roleMeta);
    }
    if (data.containsKey('character_id')) {
      context.handle(
          _characterIdMeta,
          characterId.isAcceptableOrUnknown(
              data['character_id']!, _characterIdMeta));
    }
    if (data.containsKey('content')) {
      context.handle(_contentMeta,
          content.isAcceptableOrUnknown(data['content']!, _contentMeta));
    }
    if (data.containsKey('model_id')) {
      context.handle(_modelIdMeta,
          modelId.isAcceptableOrUnknown(data['model_id']!, _modelIdMeta));
    }
    if (data.containsKey('provenance')) {
      context.handle(
          _provenanceMeta,
          provenance.isAcceptableOrUnknown(
              data['provenance']!, _provenanceMeta));
    }
    if (data.containsKey('group_id')) {
      context.handle(_groupIdMeta,
          groupId.isAcceptableOrUnknown(data['group_id']!, _groupIdMeta));
    }
    if (data.containsKey('version')) {
      context.handle(_versionMeta,
          version.isAcceptableOrUnknown(data['version']!, _versionMeta));
    }
    if (data.containsKey('is_selected')) {
      context.handle(
          _isSelectedMeta,
          isSelected.isAcceptableOrUnknown(
              data['is_selected']!, _isSelectedMeta));
    }
    if (data.containsKey('variant')) {
      context.handle(_variantMeta,
          variant.isAcceptableOrUnknown(data['variant']!, _variantMeta));
    }
    if (data.containsKey('story_line_id')) {
      context.handle(
          _storyLineIdMeta,
          storyLineId.isAcceptableOrUnknown(
              data['story_line_id']!, _storyLineIdMeta));
    }
    if (data.containsKey('created_at')) {
      context.handle(_createdAtMeta,
          createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta));
    }
    if (data.containsKey('visibility')) {
      context.handle(
          _visibilityMeta,
          visibility.isAcceptableOrUnknown(
              data['visibility']!, _visibilityMeta));
    }
    if (data.containsKey('quarantine_reason')) {
      context.handle(
          _quarantineReasonMeta,
          quarantineReason.isAcceptableOrUnknown(
              data['quarantine_reason']!, _quarantineReasonMeta));
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  List<Set<GeneratedColumn>> get uniqueKeys => [
        {groupId, version},
      ];
  @override
  Message map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return Message(
      id: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      sessionId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}session_id'])!,
      role: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}role'])!,
      characterId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}character_id']),
      content: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}content'])!,
      modelId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}model_id']),
      provenance: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}provenance']),
      groupId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}group_id']),
      version: attachedDatabase.typeMapping
          .read(DriftSqlType.int, data['${effectivePrefix}version'])!,
      isSelected: attachedDatabase.typeMapping
          .read(DriftSqlType.bool, data['${effectivePrefix}is_selected'])!,
      variant: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}variant']),
      storyLineId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}story_line_id'])!,
      createdAt: attachedDatabase.typeMapping
          .read(DriftSqlType.dateTime, data['${effectivePrefix}created_at'])!,
      visibility: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}visibility'])!,
      quarantineReason: attachedDatabase.typeMapping.read(
          DriftSqlType.string, data['${effectivePrefix}quarantine_reason']),
    );
  }

  @override
  $MessagesTable createAlias(String alias) {
    return $MessagesTable(attachedDatabase, alias);
  }
}

class Message extends DataClass implements Insertable<Message> {
  final String id;
  final String sessionId;
  final String role;
  final String? characterId;
  final String content;
  final String? modelId;
  final String? provenance;
  final String? groupId;
  final int version;
  final bool isSelected;
  final String? variant;
  final String storyLineId;
  final DateTime createdAt;
  final String visibility;
  final String? quarantineReason;
  const Message(
      {required this.id,
      required this.sessionId,
      required this.role,
      this.characterId,
      required this.content,
      this.modelId,
      this.provenance,
      this.groupId,
      required this.version,
      required this.isSelected,
      this.variant,
      required this.storyLineId,
      required this.createdAt,
      required this.visibility,
      this.quarantineReason});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['session_id'] = Variable<String>(sessionId);
    map['role'] = Variable<String>(role);
    if (!nullToAbsent || characterId != null) {
      map['character_id'] = Variable<String>(characterId);
    }
    map['content'] = Variable<String>(content);
    if (!nullToAbsent || modelId != null) {
      map['model_id'] = Variable<String>(modelId);
    }
    if (!nullToAbsent || provenance != null) {
      map['provenance'] = Variable<String>(provenance);
    }
    if (!nullToAbsent || groupId != null) {
      map['group_id'] = Variable<String>(groupId);
    }
    map['version'] = Variable<int>(version);
    map['is_selected'] = Variable<bool>(isSelected);
    if (!nullToAbsent || variant != null) {
      map['variant'] = Variable<String>(variant);
    }
    map['story_line_id'] = Variable<String>(storyLineId);
    map['created_at'] = Variable<DateTime>(createdAt);
    map['visibility'] = Variable<String>(visibility);
    if (!nullToAbsent || quarantineReason != null) {
      map['quarantine_reason'] = Variable<String>(quarantineReason);
    }
    return map;
  }

  MessagesCompanion toCompanion(bool nullToAbsent) {
    return MessagesCompanion(
      id: Value(id),
      sessionId: Value(sessionId),
      role: Value(role),
      characterId: characterId == null && nullToAbsent
          ? const Value.absent()
          : Value(characterId),
      content: Value(content),
      modelId: modelId == null && nullToAbsent
          ? const Value.absent()
          : Value(modelId),
      provenance: provenance == null && nullToAbsent
          ? const Value.absent()
          : Value(provenance),
      groupId: groupId == null && nullToAbsent
          ? const Value.absent()
          : Value(groupId),
      version: Value(version),
      isSelected: Value(isSelected),
      variant: variant == null && nullToAbsent
          ? const Value.absent()
          : Value(variant),
      storyLineId: Value(storyLineId),
      createdAt: Value(createdAt),
      visibility: Value(visibility),
      quarantineReason: quarantineReason == null && nullToAbsent
          ? const Value.absent()
          : Value(quarantineReason),
    );
  }

  factory Message.fromJson(Map<String, dynamic> json,
      {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return Message(
      id: serializer.fromJson<String>(json['id']),
      sessionId: serializer.fromJson<String>(json['sessionId']),
      role: serializer.fromJson<String>(json['role']),
      characterId: serializer.fromJson<String?>(json['characterId']),
      content: serializer.fromJson<String>(json['content']),
      modelId: serializer.fromJson<String?>(json['modelId']),
      provenance: serializer.fromJson<String?>(json['provenance']),
      groupId: serializer.fromJson<String?>(json['groupId']),
      version: serializer.fromJson<int>(json['version']),
      isSelected: serializer.fromJson<bool>(json['isSelected']),
      variant: serializer.fromJson<String?>(json['variant']),
      storyLineId: serializer.fromJson<String>(json['storyLineId']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
      visibility: serializer.fromJson<String>(json['visibility']),
      quarantineReason: serializer.fromJson<String?>(json['quarantineReason']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'sessionId': serializer.toJson<String>(sessionId),
      'role': serializer.toJson<String>(role),
      'characterId': serializer.toJson<String?>(characterId),
      'content': serializer.toJson<String>(content),
      'modelId': serializer.toJson<String?>(modelId),
      'provenance': serializer.toJson<String?>(provenance),
      'groupId': serializer.toJson<String?>(groupId),
      'version': serializer.toJson<int>(version),
      'isSelected': serializer.toJson<bool>(isSelected),
      'variant': serializer.toJson<String?>(variant),
      'storyLineId': serializer.toJson<String>(storyLineId),
      'createdAt': serializer.toJson<DateTime>(createdAt),
      'visibility': serializer.toJson<String>(visibility),
      'quarantineReason': serializer.toJson<String?>(quarantineReason),
    };
  }

  Message copyWith(
          {String? id,
          String? sessionId,
          String? role,
          Value<String?> characterId = const Value.absent(),
          String? content,
          Value<String?> modelId = const Value.absent(),
          Value<String?> provenance = const Value.absent(),
          Value<String?> groupId = const Value.absent(),
          int? version,
          bool? isSelected,
          Value<String?> variant = const Value.absent(),
          String? storyLineId,
          DateTime? createdAt,
          String? visibility,
          Value<String?> quarantineReason = const Value.absent()}) =>
      Message(
        id: id ?? this.id,
        sessionId: sessionId ?? this.sessionId,
        role: role ?? this.role,
        characterId: characterId.present ? characterId.value : this.characterId,
        content: content ?? this.content,
        modelId: modelId.present ? modelId.value : this.modelId,
        provenance: provenance.present ? provenance.value : this.provenance,
        groupId: groupId.present ? groupId.value : this.groupId,
        version: version ?? this.version,
        isSelected: isSelected ?? this.isSelected,
        variant: variant.present ? variant.value : this.variant,
        storyLineId: storyLineId ?? this.storyLineId,
        createdAt: createdAt ?? this.createdAt,
        visibility: visibility ?? this.visibility,
        quarantineReason: quarantineReason.present
            ? quarantineReason.value
            : this.quarantineReason,
      );
  Message copyWithCompanion(MessagesCompanion data) {
    return Message(
      id: data.id.present ? data.id.value : this.id,
      sessionId: data.sessionId.present ? data.sessionId.value : this.sessionId,
      role: data.role.present ? data.role.value : this.role,
      characterId:
          data.characterId.present ? data.characterId.value : this.characterId,
      content: data.content.present ? data.content.value : this.content,
      modelId: data.modelId.present ? data.modelId.value : this.modelId,
      provenance:
          data.provenance.present ? data.provenance.value : this.provenance,
      groupId: data.groupId.present ? data.groupId.value : this.groupId,
      version: data.version.present ? data.version.value : this.version,
      isSelected:
          data.isSelected.present ? data.isSelected.value : this.isSelected,
      variant: data.variant.present ? data.variant.value : this.variant,
      storyLineId:
          data.storyLineId.present ? data.storyLineId.value : this.storyLineId,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      visibility:
          data.visibility.present ? data.visibility.value : this.visibility,
      quarantineReason: data.quarantineReason.present
          ? data.quarantineReason.value
          : this.quarantineReason,
    );
  }

  @override
  String toString() {
    return (StringBuffer('Message(')
          ..write('id: $id, ')
          ..write('sessionId: $sessionId, ')
          ..write('role: $role, ')
          ..write('characterId: $characterId, ')
          ..write('content: $content, ')
          ..write('modelId: $modelId, ')
          ..write('provenance: $provenance, ')
          ..write('groupId: $groupId, ')
          ..write('version: $version, ')
          ..write('isSelected: $isSelected, ')
          ..write('variant: $variant, ')
          ..write('storyLineId: $storyLineId, ')
          ..write('createdAt: $createdAt, ')
          ..write('visibility: $visibility, ')
          ..write('quarantineReason: $quarantineReason')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
      id,
      sessionId,
      role,
      characterId,
      content,
      modelId,
      provenance,
      groupId,
      version,
      isSelected,
      variant,
      storyLineId,
      createdAt,
      visibility,
      quarantineReason);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is Message &&
          other.id == this.id &&
          other.sessionId == this.sessionId &&
          other.role == this.role &&
          other.characterId == this.characterId &&
          other.content == this.content &&
          other.modelId == this.modelId &&
          other.provenance == this.provenance &&
          other.groupId == this.groupId &&
          other.version == this.version &&
          other.isSelected == this.isSelected &&
          other.variant == this.variant &&
          other.storyLineId == this.storyLineId &&
          other.createdAt == this.createdAt &&
          other.visibility == this.visibility &&
          other.quarantineReason == this.quarantineReason);
}

class MessagesCompanion extends UpdateCompanion<Message> {
  final Value<String> id;
  final Value<String> sessionId;
  final Value<String> role;
  final Value<String?> characterId;
  final Value<String> content;
  final Value<String?> modelId;
  final Value<String?> provenance;
  final Value<String?> groupId;
  final Value<int> version;
  final Value<bool> isSelected;
  final Value<String?> variant;
  final Value<String> storyLineId;
  final Value<DateTime> createdAt;
  final Value<String> visibility;
  final Value<String?> quarantineReason;
  final Value<int> rowid;
  const MessagesCompanion({
    this.id = const Value.absent(),
    this.sessionId = const Value.absent(),
    this.role = const Value.absent(),
    this.characterId = const Value.absent(),
    this.content = const Value.absent(),
    this.modelId = const Value.absent(),
    this.provenance = const Value.absent(),
    this.groupId = const Value.absent(),
    this.version = const Value.absent(),
    this.isSelected = const Value.absent(),
    this.variant = const Value.absent(),
    this.storyLineId = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.visibility = const Value.absent(),
    this.quarantineReason = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  MessagesCompanion.insert({
    required String id,
    required String sessionId,
    required String role,
    this.characterId = const Value.absent(),
    this.content = const Value.absent(),
    this.modelId = const Value.absent(),
    this.provenance = const Value.absent(),
    this.groupId = const Value.absent(),
    this.version = const Value.absent(),
    this.isSelected = const Value.absent(),
    this.variant = const Value.absent(),
    this.storyLineId = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.visibility = const Value.absent(),
    this.quarantineReason = const Value.absent(),
    this.rowid = const Value.absent(),
  })  : id = Value(id),
        sessionId = Value(sessionId),
        role = Value(role);
  static Insertable<Message> custom({
    Expression<String>? id,
    Expression<String>? sessionId,
    Expression<String>? role,
    Expression<String>? characterId,
    Expression<String>? content,
    Expression<String>? modelId,
    Expression<String>? provenance,
    Expression<String>? groupId,
    Expression<int>? version,
    Expression<bool>? isSelected,
    Expression<String>? variant,
    Expression<String>? storyLineId,
    Expression<DateTime>? createdAt,
    Expression<String>? visibility,
    Expression<String>? quarantineReason,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (sessionId != null) 'session_id': sessionId,
      if (role != null) 'role': role,
      if (characterId != null) 'character_id': characterId,
      if (content != null) 'content': content,
      if (modelId != null) 'model_id': modelId,
      if (provenance != null) 'provenance': provenance,
      if (groupId != null) 'group_id': groupId,
      if (version != null) 'version': version,
      if (isSelected != null) 'is_selected': isSelected,
      if (variant != null) 'variant': variant,
      if (storyLineId != null) 'story_line_id': storyLineId,
      if (createdAt != null) 'created_at': createdAt,
      if (visibility != null) 'visibility': visibility,
      if (quarantineReason != null) 'quarantine_reason': quarantineReason,
      if (rowid != null) 'rowid': rowid,
    });
  }

  MessagesCompanion copyWith(
      {Value<String>? id,
      Value<String>? sessionId,
      Value<String>? role,
      Value<String?>? characterId,
      Value<String>? content,
      Value<String?>? modelId,
      Value<String?>? provenance,
      Value<String?>? groupId,
      Value<int>? version,
      Value<bool>? isSelected,
      Value<String?>? variant,
      Value<String>? storyLineId,
      Value<DateTime>? createdAt,
      Value<String>? visibility,
      Value<String?>? quarantineReason,
      Value<int>? rowid}) {
    return MessagesCompanion(
      id: id ?? this.id,
      sessionId: sessionId ?? this.sessionId,
      role: role ?? this.role,
      characterId: characterId ?? this.characterId,
      content: content ?? this.content,
      modelId: modelId ?? this.modelId,
      provenance: provenance ?? this.provenance,
      groupId: groupId ?? this.groupId,
      version: version ?? this.version,
      isSelected: isSelected ?? this.isSelected,
      variant: variant ?? this.variant,
      storyLineId: storyLineId ?? this.storyLineId,
      createdAt: createdAt ?? this.createdAt,
      visibility: visibility ?? this.visibility,
      quarantineReason: quarantineReason ?? this.quarantineReason,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (sessionId.present) {
      map['session_id'] = Variable<String>(sessionId.value);
    }
    if (role.present) {
      map['role'] = Variable<String>(role.value);
    }
    if (characterId.present) {
      map['character_id'] = Variable<String>(characterId.value);
    }
    if (content.present) {
      map['content'] = Variable<String>(content.value);
    }
    if (modelId.present) {
      map['model_id'] = Variable<String>(modelId.value);
    }
    if (provenance.present) {
      map['provenance'] = Variable<String>(provenance.value);
    }
    if (groupId.present) {
      map['group_id'] = Variable<String>(groupId.value);
    }
    if (version.present) {
      map['version'] = Variable<int>(version.value);
    }
    if (isSelected.present) {
      map['is_selected'] = Variable<bool>(isSelected.value);
    }
    if (variant.present) {
      map['variant'] = Variable<String>(variant.value);
    }
    if (storyLineId.present) {
      map['story_line_id'] = Variable<String>(storyLineId.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (visibility.present) {
      map['visibility'] = Variable<String>(visibility.value);
    }
    if (quarantineReason.present) {
      map['quarantine_reason'] = Variable<String>(quarantineReason.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('MessagesCompanion(')
          ..write('id: $id, ')
          ..write('sessionId: $sessionId, ')
          ..write('role: $role, ')
          ..write('characterId: $characterId, ')
          ..write('content: $content, ')
          ..write('modelId: $modelId, ')
          ..write('provenance: $provenance, ')
          ..write('groupId: $groupId, ')
          ..write('version: $version, ')
          ..write('isSelected: $isSelected, ')
          ..write('variant: $variant, ')
          ..write('storyLineId: $storyLineId, ')
          ..write('createdAt: $createdAt, ')
          ..write('visibility: $visibility, ')
          ..write('quarantineReason: $quarantineReason, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $QuarantineAuditsTable extends QuarantineAudits
    with TableInfo<$QuarantineAuditsTable, QuarantineAudit> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $QuarantineAuditsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
      'id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _sessionIdMeta =
      const VerificationMeta('sessionId');
  @override
  late final GeneratedColumn<String> sessionId = GeneratedColumn<String>(
      'session_id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _storyLineIdMeta =
      const VerificationMeta('storyLineId');
  @override
  late final GeneratedColumn<String> storyLineId = GeneratedColumn<String>(
      'story_line_id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _messageIdMeta =
      const VerificationMeta('messageId');
  @override
  late final GeneratedColumn<String> messageId = GeneratedColumn<String>(
      'message_id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _characterIdMeta =
      const VerificationMeta('characterId');
  @override
  late final GeneratedColumn<String> characterId = GeneratedColumn<String>(
      'character_id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _actionMeta = const VerificationMeta('action');
  @override
  late final GeneratedColumn<String> action = GeneratedColumn<String>(
      'action', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _reasonSummaryMeta =
      const VerificationMeta('reasonSummary');
  @override
  late final GeneratedColumn<String> reasonSummary = GeneratedColumn<String>(
      'reason_summary', aliasedName, true,
      type: DriftSqlType.string, requiredDuringInsert: false);
  static const VerificationMeta _effectiveHistoryRevisionBeforeMeta =
      const VerificationMeta('effectiveHistoryRevisionBefore');
  @override
  late final GeneratedColumn<int> effectiveHistoryRevisionBefore =
      GeneratedColumn<int>(
          'effective_history_revision_before', aliasedName, false,
          type: DriftSqlType.int, requiredDuringInsert: true);
  static const VerificationMeta _effectiveHistoryRevisionAfterMeta =
      const VerificationMeta('effectiveHistoryRevisionAfter');
  @override
  late final GeneratedColumn<int> effectiveHistoryRevisionAfter =
      GeneratedColumn<int>(
          'effective_history_revision_after', aliasedName, false,
          type: DriftSqlType.int, requiredDuringInsert: true);
  static const VerificationMeta _createdAtMeta =
      const VerificationMeta('createdAt');
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
      'created_at', aliasedName, false,
      type: DriftSqlType.dateTime,
      requiredDuringInsert: false,
      defaultValue: currentDateAndTime);
  @override
  List<GeneratedColumn> get $columns => [
        id,
        sessionId,
        storyLineId,
        messageId,
        characterId,
        action,
        reasonSummary,
        effectiveHistoryRevisionBefore,
        effectiveHistoryRevisionAfter,
        createdAt
      ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'quarantine_audits';
  @override
  VerificationContext validateIntegrity(Insertable<QuarantineAudit> instance,
      {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('session_id')) {
      context.handle(_sessionIdMeta,
          sessionId.isAcceptableOrUnknown(data['session_id']!, _sessionIdMeta));
    } else if (isInserting) {
      context.missing(_sessionIdMeta);
    }
    if (data.containsKey('story_line_id')) {
      context.handle(
          _storyLineIdMeta,
          storyLineId.isAcceptableOrUnknown(
              data['story_line_id']!, _storyLineIdMeta));
    } else if (isInserting) {
      context.missing(_storyLineIdMeta);
    }
    if (data.containsKey('message_id')) {
      context.handle(_messageIdMeta,
          messageId.isAcceptableOrUnknown(data['message_id']!, _messageIdMeta));
    } else if (isInserting) {
      context.missing(_messageIdMeta);
    }
    if (data.containsKey('character_id')) {
      context.handle(
          _characterIdMeta,
          characterId.isAcceptableOrUnknown(
              data['character_id']!, _characterIdMeta));
    } else if (isInserting) {
      context.missing(_characterIdMeta);
    }
    if (data.containsKey('action')) {
      context.handle(_actionMeta,
          action.isAcceptableOrUnknown(data['action']!, _actionMeta));
    } else if (isInserting) {
      context.missing(_actionMeta);
    }
    if (data.containsKey('reason_summary')) {
      context.handle(
          _reasonSummaryMeta,
          reasonSummary.isAcceptableOrUnknown(
              data['reason_summary']!, _reasonSummaryMeta));
    }
    if (data.containsKey('effective_history_revision_before')) {
      context.handle(
          _effectiveHistoryRevisionBeforeMeta,
          effectiveHistoryRevisionBefore.isAcceptableOrUnknown(
              data['effective_history_revision_before']!,
              _effectiveHistoryRevisionBeforeMeta));
    } else if (isInserting) {
      context.missing(_effectiveHistoryRevisionBeforeMeta);
    }
    if (data.containsKey('effective_history_revision_after')) {
      context.handle(
          _effectiveHistoryRevisionAfterMeta,
          effectiveHistoryRevisionAfter.isAcceptableOrUnknown(
              data['effective_history_revision_after']!,
              _effectiveHistoryRevisionAfterMeta));
    } else if (isInserting) {
      context.missing(_effectiveHistoryRevisionAfterMeta);
    }
    if (data.containsKey('created_at')) {
      context.handle(_createdAtMeta,
          createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta));
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  QuarantineAudit map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return QuarantineAudit(
      id: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      sessionId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}session_id'])!,
      storyLineId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}story_line_id'])!,
      messageId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}message_id'])!,
      characterId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}character_id'])!,
      action: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}action'])!,
      reasonSummary: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}reason_summary']),
      effectiveHistoryRevisionBefore: attachedDatabase.typeMapping.read(
          DriftSqlType.int,
          data['${effectivePrefix}effective_history_revision_before'])!,
      effectiveHistoryRevisionAfter: attachedDatabase.typeMapping.read(
          DriftSqlType.int,
          data['${effectivePrefix}effective_history_revision_after'])!,
      createdAt: attachedDatabase.typeMapping
          .read(DriftSqlType.dateTime, data['${effectivePrefix}created_at'])!,
    );
  }

  @override
  $QuarantineAuditsTable createAlias(String alias) {
    return $QuarantineAuditsTable(attachedDatabase, alias);
  }
}

class QuarantineAudit extends DataClass implements Insertable<QuarantineAudit> {
  final String id;
  final String sessionId;
  final String storyLineId;
  final String messageId;
  final String characterId;
  final String action;
  final String? reasonSummary;
  final int effectiveHistoryRevisionBefore;
  final int effectiveHistoryRevisionAfter;
  final DateTime createdAt;
  const QuarantineAudit(
      {required this.id,
      required this.sessionId,
      required this.storyLineId,
      required this.messageId,
      required this.characterId,
      required this.action,
      this.reasonSummary,
      required this.effectiveHistoryRevisionBefore,
      required this.effectiveHistoryRevisionAfter,
      required this.createdAt});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['session_id'] = Variable<String>(sessionId);
    map['story_line_id'] = Variable<String>(storyLineId);
    map['message_id'] = Variable<String>(messageId);
    map['character_id'] = Variable<String>(characterId);
    map['action'] = Variable<String>(action);
    if (!nullToAbsent || reasonSummary != null) {
      map['reason_summary'] = Variable<String>(reasonSummary);
    }
    map['effective_history_revision_before'] =
        Variable<int>(effectiveHistoryRevisionBefore);
    map['effective_history_revision_after'] =
        Variable<int>(effectiveHistoryRevisionAfter);
    map['created_at'] = Variable<DateTime>(createdAt);
    return map;
  }

  QuarantineAuditsCompanion toCompanion(bool nullToAbsent) {
    return QuarantineAuditsCompanion(
      id: Value(id),
      sessionId: Value(sessionId),
      storyLineId: Value(storyLineId),
      messageId: Value(messageId),
      characterId: Value(characterId),
      action: Value(action),
      reasonSummary: reasonSummary == null && nullToAbsent
          ? const Value.absent()
          : Value(reasonSummary),
      effectiveHistoryRevisionBefore: Value(effectiveHistoryRevisionBefore),
      effectiveHistoryRevisionAfter: Value(effectiveHistoryRevisionAfter),
      createdAt: Value(createdAt),
    );
  }

  factory QuarantineAudit.fromJson(Map<String, dynamic> json,
      {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return QuarantineAudit(
      id: serializer.fromJson<String>(json['id']),
      sessionId: serializer.fromJson<String>(json['sessionId']),
      storyLineId: serializer.fromJson<String>(json['storyLineId']),
      messageId: serializer.fromJson<String>(json['messageId']),
      characterId: serializer.fromJson<String>(json['characterId']),
      action: serializer.fromJson<String>(json['action']),
      reasonSummary: serializer.fromJson<String?>(json['reasonSummary']),
      effectiveHistoryRevisionBefore:
          serializer.fromJson<int>(json['effectiveHistoryRevisionBefore']),
      effectiveHistoryRevisionAfter:
          serializer.fromJson<int>(json['effectiveHistoryRevisionAfter']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'sessionId': serializer.toJson<String>(sessionId),
      'storyLineId': serializer.toJson<String>(storyLineId),
      'messageId': serializer.toJson<String>(messageId),
      'characterId': serializer.toJson<String>(characterId),
      'action': serializer.toJson<String>(action),
      'reasonSummary': serializer.toJson<String?>(reasonSummary),
      'effectiveHistoryRevisionBefore':
          serializer.toJson<int>(effectiveHistoryRevisionBefore),
      'effectiveHistoryRevisionAfter':
          serializer.toJson<int>(effectiveHistoryRevisionAfter),
      'createdAt': serializer.toJson<DateTime>(createdAt),
    };
  }

  QuarantineAudit copyWith(
          {String? id,
          String? sessionId,
          String? storyLineId,
          String? messageId,
          String? characterId,
          String? action,
          Value<String?> reasonSummary = const Value.absent(),
          int? effectiveHistoryRevisionBefore,
          int? effectiveHistoryRevisionAfter,
          DateTime? createdAt}) =>
      QuarantineAudit(
        id: id ?? this.id,
        sessionId: sessionId ?? this.sessionId,
        storyLineId: storyLineId ?? this.storyLineId,
        messageId: messageId ?? this.messageId,
        characterId: characterId ?? this.characterId,
        action: action ?? this.action,
        reasonSummary:
            reasonSummary.present ? reasonSummary.value : this.reasonSummary,
        effectiveHistoryRevisionBefore: effectiveHistoryRevisionBefore ??
            this.effectiveHistoryRevisionBefore,
        effectiveHistoryRevisionAfter:
            effectiveHistoryRevisionAfter ?? this.effectiveHistoryRevisionAfter,
        createdAt: createdAt ?? this.createdAt,
      );
  QuarantineAudit copyWithCompanion(QuarantineAuditsCompanion data) {
    return QuarantineAudit(
      id: data.id.present ? data.id.value : this.id,
      sessionId: data.sessionId.present ? data.sessionId.value : this.sessionId,
      storyLineId:
          data.storyLineId.present ? data.storyLineId.value : this.storyLineId,
      messageId: data.messageId.present ? data.messageId.value : this.messageId,
      characterId:
          data.characterId.present ? data.characterId.value : this.characterId,
      action: data.action.present ? data.action.value : this.action,
      reasonSummary: data.reasonSummary.present
          ? data.reasonSummary.value
          : this.reasonSummary,
      effectiveHistoryRevisionBefore:
          data.effectiveHistoryRevisionBefore.present
              ? data.effectiveHistoryRevisionBefore.value
              : this.effectiveHistoryRevisionBefore,
      effectiveHistoryRevisionAfter: data.effectiveHistoryRevisionAfter.present
          ? data.effectiveHistoryRevisionAfter.value
          : this.effectiveHistoryRevisionAfter,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('QuarantineAudit(')
          ..write('id: $id, ')
          ..write('sessionId: $sessionId, ')
          ..write('storyLineId: $storyLineId, ')
          ..write('messageId: $messageId, ')
          ..write('characterId: $characterId, ')
          ..write('action: $action, ')
          ..write('reasonSummary: $reasonSummary, ')
          ..write(
              'effectiveHistoryRevisionBefore: $effectiveHistoryRevisionBefore, ')
          ..write(
              'effectiveHistoryRevisionAfter: $effectiveHistoryRevisionAfter, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
      id,
      sessionId,
      storyLineId,
      messageId,
      characterId,
      action,
      reasonSummary,
      effectiveHistoryRevisionBefore,
      effectiveHistoryRevisionAfter,
      createdAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is QuarantineAudit &&
          other.id == this.id &&
          other.sessionId == this.sessionId &&
          other.storyLineId == this.storyLineId &&
          other.messageId == this.messageId &&
          other.characterId == this.characterId &&
          other.action == this.action &&
          other.reasonSummary == this.reasonSummary &&
          other.effectiveHistoryRevisionBefore ==
              this.effectiveHistoryRevisionBefore &&
          other.effectiveHistoryRevisionAfter ==
              this.effectiveHistoryRevisionAfter &&
          other.createdAt == this.createdAt);
}

class QuarantineAuditsCompanion extends UpdateCompanion<QuarantineAudit> {
  final Value<String> id;
  final Value<String> sessionId;
  final Value<String> storyLineId;
  final Value<String> messageId;
  final Value<String> characterId;
  final Value<String> action;
  final Value<String?> reasonSummary;
  final Value<int> effectiveHistoryRevisionBefore;
  final Value<int> effectiveHistoryRevisionAfter;
  final Value<DateTime> createdAt;
  final Value<int> rowid;
  const QuarantineAuditsCompanion({
    this.id = const Value.absent(),
    this.sessionId = const Value.absent(),
    this.storyLineId = const Value.absent(),
    this.messageId = const Value.absent(),
    this.characterId = const Value.absent(),
    this.action = const Value.absent(),
    this.reasonSummary = const Value.absent(),
    this.effectiveHistoryRevisionBefore = const Value.absent(),
    this.effectiveHistoryRevisionAfter = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  QuarantineAuditsCompanion.insert({
    required String id,
    required String sessionId,
    required String storyLineId,
    required String messageId,
    required String characterId,
    required String action,
    this.reasonSummary = const Value.absent(),
    required int effectiveHistoryRevisionBefore,
    required int effectiveHistoryRevisionAfter,
    this.createdAt = const Value.absent(),
    this.rowid = const Value.absent(),
  })  : id = Value(id),
        sessionId = Value(sessionId),
        storyLineId = Value(storyLineId),
        messageId = Value(messageId),
        characterId = Value(characterId),
        action = Value(action),
        effectiveHistoryRevisionBefore = Value(effectiveHistoryRevisionBefore),
        effectiveHistoryRevisionAfter = Value(effectiveHistoryRevisionAfter);
  static Insertable<QuarantineAudit> custom({
    Expression<String>? id,
    Expression<String>? sessionId,
    Expression<String>? storyLineId,
    Expression<String>? messageId,
    Expression<String>? characterId,
    Expression<String>? action,
    Expression<String>? reasonSummary,
    Expression<int>? effectiveHistoryRevisionBefore,
    Expression<int>? effectiveHistoryRevisionAfter,
    Expression<DateTime>? createdAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (sessionId != null) 'session_id': sessionId,
      if (storyLineId != null) 'story_line_id': storyLineId,
      if (messageId != null) 'message_id': messageId,
      if (characterId != null) 'character_id': characterId,
      if (action != null) 'action': action,
      if (reasonSummary != null) 'reason_summary': reasonSummary,
      if (effectiveHistoryRevisionBefore != null)
        'effective_history_revision_before': effectiveHistoryRevisionBefore,
      if (effectiveHistoryRevisionAfter != null)
        'effective_history_revision_after': effectiveHistoryRevisionAfter,
      if (createdAt != null) 'created_at': createdAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  QuarantineAuditsCompanion copyWith(
      {Value<String>? id,
      Value<String>? sessionId,
      Value<String>? storyLineId,
      Value<String>? messageId,
      Value<String>? characterId,
      Value<String>? action,
      Value<String?>? reasonSummary,
      Value<int>? effectiveHistoryRevisionBefore,
      Value<int>? effectiveHistoryRevisionAfter,
      Value<DateTime>? createdAt,
      Value<int>? rowid}) {
    return QuarantineAuditsCompanion(
      id: id ?? this.id,
      sessionId: sessionId ?? this.sessionId,
      storyLineId: storyLineId ?? this.storyLineId,
      messageId: messageId ?? this.messageId,
      characterId: characterId ?? this.characterId,
      action: action ?? this.action,
      reasonSummary: reasonSummary ?? this.reasonSummary,
      effectiveHistoryRevisionBefore:
          effectiveHistoryRevisionBefore ?? this.effectiveHistoryRevisionBefore,
      effectiveHistoryRevisionAfter:
          effectiveHistoryRevisionAfter ?? this.effectiveHistoryRevisionAfter,
      createdAt: createdAt ?? this.createdAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (sessionId.present) {
      map['session_id'] = Variable<String>(sessionId.value);
    }
    if (storyLineId.present) {
      map['story_line_id'] = Variable<String>(storyLineId.value);
    }
    if (messageId.present) {
      map['message_id'] = Variable<String>(messageId.value);
    }
    if (characterId.present) {
      map['character_id'] = Variable<String>(characterId.value);
    }
    if (action.present) {
      map['action'] = Variable<String>(action.value);
    }
    if (reasonSummary.present) {
      map['reason_summary'] = Variable<String>(reasonSummary.value);
    }
    if (effectiveHistoryRevisionBefore.present) {
      map['effective_history_revision_before'] =
          Variable<int>(effectiveHistoryRevisionBefore.value);
    }
    if (effectiveHistoryRevisionAfter.present) {
      map['effective_history_revision_after'] =
          Variable<int>(effectiveHistoryRevisionAfter.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('QuarantineAuditsCompanion(')
          ..write('id: $id, ')
          ..write('sessionId: $sessionId, ')
          ..write('storyLineId: $storyLineId, ')
          ..write('messageId: $messageId, ')
          ..write('characterId: $characterId, ')
          ..write('action: $action, ')
          ..write('reasonSummary: $reasonSummary, ')
          ..write(
              'effectiveHistoryRevisionBefore: $effectiveHistoryRevisionBefore, ')
          ..write(
              'effectiveHistoryRevisionAfter: $effectiveHistoryRevisionAfter, ')
          ..write('createdAt: $createdAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $MemoriesTable extends Memories with TableInfo<$MemoriesTable, Memory> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $MemoriesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
      'id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _sessionIdMeta =
      const VerificationMeta('sessionId');
  @override
  late final GeneratedColumn<String> sessionId = GeneratedColumn<String>(
      'session_id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _characterIdMeta =
      const VerificationMeta('characterId');
  @override
  late final GeneratedColumn<String> characterId = GeneratedColumn<String>(
      'character_id', aliasedName, true,
      type: DriftSqlType.string, requiredDuringInsert: false);
  static const VerificationMeta _contentMeta =
      const VerificationMeta('content');
  @override
  late final GeneratedColumn<String> content = GeneratedColumn<String>(
      'content', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: false,
      defaultValue: const Constant(''));
  static const VerificationMeta _embeddingMeta =
      const VerificationMeta('embedding');
  @override
  late final GeneratedColumn<String> embedding = GeneratedColumn<String>(
      'embedding', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: false,
      defaultValue: const Constant('[]'));
  static const VerificationMeta _importanceMeta =
      const VerificationMeta('importance');
  @override
  late final GeneratedColumn<double> importance = GeneratedColumn<double>(
      'importance', aliasedName, false,
      type: DriftSqlType.double,
      requiredDuringInsert: false,
      defaultValue: const Constant(0.0));
  static const VerificationMeta _importanceDimsMeta =
      const VerificationMeta('importanceDims');
  @override
  late final GeneratedColumn<String> importanceDims = GeneratedColumn<String>(
      'importance_dims', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: false,
      defaultValue: const Constant('{}'));
  static const VerificationMeta _prevIdMeta = const VerificationMeta('prevId');
  @override
  late final GeneratedColumn<String> prevId = GeneratedColumn<String>(
      'prev_id', aliasedName, true,
      type: DriftSqlType.string, requiredDuringInsert: false);
  static const VerificationMeta _isSupersededMeta =
      const VerificationMeta('isSuperseded');
  @override
  late final GeneratedColumn<bool> isSuperseded = GeneratedColumn<bool>(
      'is_superseded', aliasedName, false,
      type: DriftSqlType.bool,
      requiredDuringInsert: false,
      defaultConstraints: GeneratedColumn.constraintIsAlways(
          'CHECK ("is_superseded" IN (0, 1))'),
      defaultValue: const Constant(false));
  static const VerificationMeta _storyLineIdMeta =
      const VerificationMeta('storyLineId');
  @override
  late final GeneratedColumn<String> storyLineId = GeneratedColumn<String>(
      'story_line_id', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: false,
      defaultValue: const Constant('main'));
  static const VerificationMeta _visibilityMeta =
      const VerificationMeta('visibility');
  @override
  late final GeneratedColumn<String> visibility = GeneratedColumn<String>(
      'visibility', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: false,
      defaultValue: const Constant('legacy_unclassified'));
  static const VerificationMeta _sourceMessageIdMeta =
      const VerificationMeta('sourceMessageId');
  @override
  late final GeneratedColumn<String> sourceMessageId = GeneratedColumn<String>(
      'source_message_id', aliasedName, true,
      type: DriftSqlType.string, requiredDuringInsert: false);
  static const VerificationMeta _effectiveHistoryRevisionMeta =
      const VerificationMeta('effectiveHistoryRevision');
  @override
  late final GeneratedColumn<int> effectiveHistoryRevision =
      GeneratedColumn<int>('effective_history_revision', aliasedName, false,
          type: DriftSqlType.int,
          requiredDuringInsert: false,
          defaultValue: const Constant(0));
  static const VerificationMeta _effectiveHistoryDigestMeta =
      const VerificationMeta('effectiveHistoryDigest');
  @override
  late final GeneratedColumn<String> effectiveHistoryDigest =
      GeneratedColumn<String>('effective_history_digest', aliasedName, false,
          type: DriftSqlType.string,
          requiredDuringInsert: false,
          defaultValue: const Constant(''));
  static const VerificationMeta _createdAtMeta =
      const VerificationMeta('createdAt');
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
      'created_at', aliasedName, false,
      type: DriftSqlType.dateTime,
      requiredDuringInsert: false,
      defaultValue: currentDateAndTime);
  @override
  List<GeneratedColumn> get $columns => [
        id,
        sessionId,
        characterId,
        content,
        embedding,
        importance,
        importanceDims,
        prevId,
        isSuperseded,
        storyLineId,
        visibility,
        sourceMessageId,
        effectiveHistoryRevision,
        effectiveHistoryDigest,
        createdAt
      ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'memories';
  @override
  VerificationContext validateIntegrity(Insertable<Memory> instance,
      {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('session_id')) {
      context.handle(_sessionIdMeta,
          sessionId.isAcceptableOrUnknown(data['session_id']!, _sessionIdMeta));
    } else if (isInserting) {
      context.missing(_sessionIdMeta);
    }
    if (data.containsKey('character_id')) {
      context.handle(
          _characterIdMeta,
          characterId.isAcceptableOrUnknown(
              data['character_id']!, _characterIdMeta));
    }
    if (data.containsKey('content')) {
      context.handle(_contentMeta,
          content.isAcceptableOrUnknown(data['content']!, _contentMeta));
    }
    if (data.containsKey('embedding')) {
      context.handle(_embeddingMeta,
          embedding.isAcceptableOrUnknown(data['embedding']!, _embeddingMeta));
    }
    if (data.containsKey('importance')) {
      context.handle(
          _importanceMeta,
          importance.isAcceptableOrUnknown(
              data['importance']!, _importanceMeta));
    }
    if (data.containsKey('importance_dims')) {
      context.handle(
          _importanceDimsMeta,
          importanceDims.isAcceptableOrUnknown(
              data['importance_dims']!, _importanceDimsMeta));
    }
    if (data.containsKey('prev_id')) {
      context.handle(_prevIdMeta,
          prevId.isAcceptableOrUnknown(data['prev_id']!, _prevIdMeta));
    }
    if (data.containsKey('is_superseded')) {
      context.handle(
          _isSupersededMeta,
          isSuperseded.isAcceptableOrUnknown(
              data['is_superseded']!, _isSupersededMeta));
    }
    if (data.containsKey('story_line_id')) {
      context.handle(
          _storyLineIdMeta,
          storyLineId.isAcceptableOrUnknown(
              data['story_line_id']!, _storyLineIdMeta));
    }
    if (data.containsKey('visibility')) {
      context.handle(
          _visibilityMeta,
          visibility.isAcceptableOrUnknown(
              data['visibility']!, _visibilityMeta));
    }
    if (data.containsKey('source_message_id')) {
      context.handle(
          _sourceMessageIdMeta,
          sourceMessageId.isAcceptableOrUnknown(
              data['source_message_id']!, _sourceMessageIdMeta));
    }
    if (data.containsKey('effective_history_revision')) {
      context.handle(
          _effectiveHistoryRevisionMeta,
          effectiveHistoryRevision.isAcceptableOrUnknown(
              data['effective_history_revision']!,
              _effectiveHistoryRevisionMeta));
    }
    if (data.containsKey('effective_history_digest')) {
      context.handle(
          _effectiveHistoryDigestMeta,
          effectiveHistoryDigest.isAcceptableOrUnknown(
              data['effective_history_digest']!, _effectiveHistoryDigestMeta));
    }
    if (data.containsKey('created_at')) {
      context.handle(_createdAtMeta,
          createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta));
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  Memory map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return Memory(
      id: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      sessionId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}session_id'])!,
      characterId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}character_id']),
      content: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}content'])!,
      embedding: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}embedding'])!,
      importance: attachedDatabase.typeMapping
          .read(DriftSqlType.double, data['${effectivePrefix}importance'])!,
      importanceDims: attachedDatabase.typeMapping.read(
          DriftSqlType.string, data['${effectivePrefix}importance_dims'])!,
      prevId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}prev_id']),
      isSuperseded: attachedDatabase.typeMapping
          .read(DriftSqlType.bool, data['${effectivePrefix}is_superseded'])!,
      storyLineId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}story_line_id'])!,
      visibility: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}visibility'])!,
      sourceMessageId: attachedDatabase.typeMapping.read(
          DriftSqlType.string, data['${effectivePrefix}source_message_id']),
      effectiveHistoryRevision: attachedDatabase.typeMapping.read(
          DriftSqlType.int,
          data['${effectivePrefix}effective_history_revision'])!,
      effectiveHistoryDigest: attachedDatabase.typeMapping.read(
          DriftSqlType.string,
          data['${effectivePrefix}effective_history_digest'])!,
      createdAt: attachedDatabase.typeMapping
          .read(DriftSqlType.dateTime, data['${effectivePrefix}created_at'])!,
    );
  }

  @override
  $MemoriesTable createAlias(String alias) {
    return $MemoriesTable(attachedDatabase, alias);
  }
}

class Memory extends DataClass implements Insertable<Memory> {
  final String id;
  final String sessionId;
  final String? characterId;
  final String content;
  final String embedding;
  final double importance;
  final String importanceDims;
  final String? prevId;
  final bool isSuperseded;
  final String storyLineId;
  final String visibility;
  final String? sourceMessageId;
  final int effectiveHistoryRevision;
  final String effectiveHistoryDigest;
  final DateTime createdAt;
  const Memory(
      {required this.id,
      required this.sessionId,
      this.characterId,
      required this.content,
      required this.embedding,
      required this.importance,
      required this.importanceDims,
      this.prevId,
      required this.isSuperseded,
      required this.storyLineId,
      required this.visibility,
      this.sourceMessageId,
      required this.effectiveHistoryRevision,
      required this.effectiveHistoryDigest,
      required this.createdAt});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['session_id'] = Variable<String>(sessionId);
    if (!nullToAbsent || characterId != null) {
      map['character_id'] = Variable<String>(characterId);
    }
    map['content'] = Variable<String>(content);
    map['embedding'] = Variable<String>(embedding);
    map['importance'] = Variable<double>(importance);
    map['importance_dims'] = Variable<String>(importanceDims);
    if (!nullToAbsent || prevId != null) {
      map['prev_id'] = Variable<String>(prevId);
    }
    map['is_superseded'] = Variable<bool>(isSuperseded);
    map['story_line_id'] = Variable<String>(storyLineId);
    map['visibility'] = Variable<String>(visibility);
    if (!nullToAbsent || sourceMessageId != null) {
      map['source_message_id'] = Variable<String>(sourceMessageId);
    }
    map['effective_history_revision'] = Variable<int>(effectiveHistoryRevision);
    map['effective_history_digest'] = Variable<String>(effectiveHistoryDigest);
    map['created_at'] = Variable<DateTime>(createdAt);
    return map;
  }

  MemoriesCompanion toCompanion(bool nullToAbsent) {
    return MemoriesCompanion(
      id: Value(id),
      sessionId: Value(sessionId),
      characterId: characterId == null && nullToAbsent
          ? const Value.absent()
          : Value(characterId),
      content: Value(content),
      embedding: Value(embedding),
      importance: Value(importance),
      importanceDims: Value(importanceDims),
      prevId:
          prevId == null && nullToAbsent ? const Value.absent() : Value(prevId),
      isSuperseded: Value(isSuperseded),
      storyLineId: Value(storyLineId),
      visibility: Value(visibility),
      sourceMessageId: sourceMessageId == null && nullToAbsent
          ? const Value.absent()
          : Value(sourceMessageId),
      effectiveHistoryRevision: Value(effectiveHistoryRevision),
      effectiveHistoryDigest: Value(effectiveHistoryDigest),
      createdAt: Value(createdAt),
    );
  }

  factory Memory.fromJson(Map<String, dynamic> json,
      {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return Memory(
      id: serializer.fromJson<String>(json['id']),
      sessionId: serializer.fromJson<String>(json['sessionId']),
      characterId: serializer.fromJson<String?>(json['characterId']),
      content: serializer.fromJson<String>(json['content']),
      embedding: serializer.fromJson<String>(json['embedding']),
      importance: serializer.fromJson<double>(json['importance']),
      importanceDims: serializer.fromJson<String>(json['importanceDims']),
      prevId: serializer.fromJson<String?>(json['prevId']),
      isSuperseded: serializer.fromJson<bool>(json['isSuperseded']),
      storyLineId: serializer.fromJson<String>(json['storyLineId']),
      visibility: serializer.fromJson<String>(json['visibility']),
      sourceMessageId: serializer.fromJson<String?>(json['sourceMessageId']),
      effectiveHistoryRevision:
          serializer.fromJson<int>(json['effectiveHistoryRevision']),
      effectiveHistoryDigest:
          serializer.fromJson<String>(json['effectiveHistoryDigest']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'sessionId': serializer.toJson<String>(sessionId),
      'characterId': serializer.toJson<String?>(characterId),
      'content': serializer.toJson<String>(content),
      'embedding': serializer.toJson<String>(embedding),
      'importance': serializer.toJson<double>(importance),
      'importanceDims': serializer.toJson<String>(importanceDims),
      'prevId': serializer.toJson<String?>(prevId),
      'isSuperseded': serializer.toJson<bool>(isSuperseded),
      'storyLineId': serializer.toJson<String>(storyLineId),
      'visibility': serializer.toJson<String>(visibility),
      'sourceMessageId': serializer.toJson<String?>(sourceMessageId),
      'effectiveHistoryRevision':
          serializer.toJson<int>(effectiveHistoryRevision),
      'effectiveHistoryDigest':
          serializer.toJson<String>(effectiveHistoryDigest),
      'createdAt': serializer.toJson<DateTime>(createdAt),
    };
  }

  Memory copyWith(
          {String? id,
          String? sessionId,
          Value<String?> characterId = const Value.absent(),
          String? content,
          String? embedding,
          double? importance,
          String? importanceDims,
          Value<String?> prevId = const Value.absent(),
          bool? isSuperseded,
          String? storyLineId,
          String? visibility,
          Value<String?> sourceMessageId = const Value.absent(),
          int? effectiveHistoryRevision,
          String? effectiveHistoryDigest,
          DateTime? createdAt}) =>
      Memory(
        id: id ?? this.id,
        sessionId: sessionId ?? this.sessionId,
        characterId: characterId.present ? characterId.value : this.characterId,
        content: content ?? this.content,
        embedding: embedding ?? this.embedding,
        importance: importance ?? this.importance,
        importanceDims: importanceDims ?? this.importanceDims,
        prevId: prevId.present ? prevId.value : this.prevId,
        isSuperseded: isSuperseded ?? this.isSuperseded,
        storyLineId: storyLineId ?? this.storyLineId,
        visibility: visibility ?? this.visibility,
        sourceMessageId: sourceMessageId.present
            ? sourceMessageId.value
            : this.sourceMessageId,
        effectiveHistoryRevision:
            effectiveHistoryRevision ?? this.effectiveHistoryRevision,
        effectiveHistoryDigest:
            effectiveHistoryDigest ?? this.effectiveHistoryDigest,
        createdAt: createdAt ?? this.createdAt,
      );
  Memory copyWithCompanion(MemoriesCompanion data) {
    return Memory(
      id: data.id.present ? data.id.value : this.id,
      sessionId: data.sessionId.present ? data.sessionId.value : this.sessionId,
      characterId:
          data.characterId.present ? data.characterId.value : this.characterId,
      content: data.content.present ? data.content.value : this.content,
      embedding: data.embedding.present ? data.embedding.value : this.embedding,
      importance:
          data.importance.present ? data.importance.value : this.importance,
      importanceDims: data.importanceDims.present
          ? data.importanceDims.value
          : this.importanceDims,
      prevId: data.prevId.present ? data.prevId.value : this.prevId,
      isSuperseded: data.isSuperseded.present
          ? data.isSuperseded.value
          : this.isSuperseded,
      storyLineId:
          data.storyLineId.present ? data.storyLineId.value : this.storyLineId,
      visibility:
          data.visibility.present ? data.visibility.value : this.visibility,
      sourceMessageId: data.sourceMessageId.present
          ? data.sourceMessageId.value
          : this.sourceMessageId,
      effectiveHistoryRevision: data.effectiveHistoryRevision.present
          ? data.effectiveHistoryRevision.value
          : this.effectiveHistoryRevision,
      effectiveHistoryDigest: data.effectiveHistoryDigest.present
          ? data.effectiveHistoryDigest.value
          : this.effectiveHistoryDigest,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('Memory(')
          ..write('id: $id, ')
          ..write('sessionId: $sessionId, ')
          ..write('characterId: $characterId, ')
          ..write('content: $content, ')
          ..write('embedding: $embedding, ')
          ..write('importance: $importance, ')
          ..write('importanceDims: $importanceDims, ')
          ..write('prevId: $prevId, ')
          ..write('isSuperseded: $isSuperseded, ')
          ..write('storyLineId: $storyLineId, ')
          ..write('visibility: $visibility, ')
          ..write('sourceMessageId: $sourceMessageId, ')
          ..write('effectiveHistoryRevision: $effectiveHistoryRevision, ')
          ..write('effectiveHistoryDigest: $effectiveHistoryDigest, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
      id,
      sessionId,
      characterId,
      content,
      embedding,
      importance,
      importanceDims,
      prevId,
      isSuperseded,
      storyLineId,
      visibility,
      sourceMessageId,
      effectiveHistoryRevision,
      effectiveHistoryDigest,
      createdAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is Memory &&
          other.id == this.id &&
          other.sessionId == this.sessionId &&
          other.characterId == this.characterId &&
          other.content == this.content &&
          other.embedding == this.embedding &&
          other.importance == this.importance &&
          other.importanceDims == this.importanceDims &&
          other.prevId == this.prevId &&
          other.isSuperseded == this.isSuperseded &&
          other.storyLineId == this.storyLineId &&
          other.visibility == this.visibility &&
          other.sourceMessageId == this.sourceMessageId &&
          other.effectiveHistoryRevision == this.effectiveHistoryRevision &&
          other.effectiveHistoryDigest == this.effectiveHistoryDigest &&
          other.createdAt == this.createdAt);
}

class MemoriesCompanion extends UpdateCompanion<Memory> {
  final Value<String> id;
  final Value<String> sessionId;
  final Value<String?> characterId;
  final Value<String> content;
  final Value<String> embedding;
  final Value<double> importance;
  final Value<String> importanceDims;
  final Value<String?> prevId;
  final Value<bool> isSuperseded;
  final Value<String> storyLineId;
  final Value<String> visibility;
  final Value<String?> sourceMessageId;
  final Value<int> effectiveHistoryRevision;
  final Value<String> effectiveHistoryDigest;
  final Value<DateTime> createdAt;
  final Value<int> rowid;
  const MemoriesCompanion({
    this.id = const Value.absent(),
    this.sessionId = const Value.absent(),
    this.characterId = const Value.absent(),
    this.content = const Value.absent(),
    this.embedding = const Value.absent(),
    this.importance = const Value.absent(),
    this.importanceDims = const Value.absent(),
    this.prevId = const Value.absent(),
    this.isSuperseded = const Value.absent(),
    this.storyLineId = const Value.absent(),
    this.visibility = const Value.absent(),
    this.sourceMessageId = const Value.absent(),
    this.effectiveHistoryRevision = const Value.absent(),
    this.effectiveHistoryDigest = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  MemoriesCompanion.insert({
    required String id,
    required String sessionId,
    this.characterId = const Value.absent(),
    this.content = const Value.absent(),
    this.embedding = const Value.absent(),
    this.importance = const Value.absent(),
    this.importanceDims = const Value.absent(),
    this.prevId = const Value.absent(),
    this.isSuperseded = const Value.absent(),
    this.storyLineId = const Value.absent(),
    this.visibility = const Value.absent(),
    this.sourceMessageId = const Value.absent(),
    this.effectiveHistoryRevision = const Value.absent(),
    this.effectiveHistoryDigest = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.rowid = const Value.absent(),
  })  : id = Value(id),
        sessionId = Value(sessionId);
  static Insertable<Memory> custom({
    Expression<String>? id,
    Expression<String>? sessionId,
    Expression<String>? characterId,
    Expression<String>? content,
    Expression<String>? embedding,
    Expression<double>? importance,
    Expression<String>? importanceDims,
    Expression<String>? prevId,
    Expression<bool>? isSuperseded,
    Expression<String>? storyLineId,
    Expression<String>? visibility,
    Expression<String>? sourceMessageId,
    Expression<int>? effectiveHistoryRevision,
    Expression<String>? effectiveHistoryDigest,
    Expression<DateTime>? createdAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (sessionId != null) 'session_id': sessionId,
      if (characterId != null) 'character_id': characterId,
      if (content != null) 'content': content,
      if (embedding != null) 'embedding': embedding,
      if (importance != null) 'importance': importance,
      if (importanceDims != null) 'importance_dims': importanceDims,
      if (prevId != null) 'prev_id': prevId,
      if (isSuperseded != null) 'is_superseded': isSuperseded,
      if (storyLineId != null) 'story_line_id': storyLineId,
      if (visibility != null) 'visibility': visibility,
      if (sourceMessageId != null) 'source_message_id': sourceMessageId,
      if (effectiveHistoryRevision != null)
        'effective_history_revision': effectiveHistoryRevision,
      if (effectiveHistoryDigest != null)
        'effective_history_digest': effectiveHistoryDigest,
      if (createdAt != null) 'created_at': createdAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  MemoriesCompanion copyWith(
      {Value<String>? id,
      Value<String>? sessionId,
      Value<String?>? characterId,
      Value<String>? content,
      Value<String>? embedding,
      Value<double>? importance,
      Value<String>? importanceDims,
      Value<String?>? prevId,
      Value<bool>? isSuperseded,
      Value<String>? storyLineId,
      Value<String>? visibility,
      Value<String?>? sourceMessageId,
      Value<int>? effectiveHistoryRevision,
      Value<String>? effectiveHistoryDigest,
      Value<DateTime>? createdAt,
      Value<int>? rowid}) {
    return MemoriesCompanion(
      id: id ?? this.id,
      sessionId: sessionId ?? this.sessionId,
      characterId: characterId ?? this.characterId,
      content: content ?? this.content,
      embedding: embedding ?? this.embedding,
      importance: importance ?? this.importance,
      importanceDims: importanceDims ?? this.importanceDims,
      prevId: prevId ?? this.prevId,
      isSuperseded: isSuperseded ?? this.isSuperseded,
      storyLineId: storyLineId ?? this.storyLineId,
      visibility: visibility ?? this.visibility,
      sourceMessageId: sourceMessageId ?? this.sourceMessageId,
      effectiveHistoryRevision:
          effectiveHistoryRevision ?? this.effectiveHistoryRevision,
      effectiveHistoryDigest:
          effectiveHistoryDigest ?? this.effectiveHistoryDigest,
      createdAt: createdAt ?? this.createdAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (sessionId.present) {
      map['session_id'] = Variable<String>(sessionId.value);
    }
    if (characterId.present) {
      map['character_id'] = Variable<String>(characterId.value);
    }
    if (content.present) {
      map['content'] = Variable<String>(content.value);
    }
    if (embedding.present) {
      map['embedding'] = Variable<String>(embedding.value);
    }
    if (importance.present) {
      map['importance'] = Variable<double>(importance.value);
    }
    if (importanceDims.present) {
      map['importance_dims'] = Variable<String>(importanceDims.value);
    }
    if (prevId.present) {
      map['prev_id'] = Variable<String>(prevId.value);
    }
    if (isSuperseded.present) {
      map['is_superseded'] = Variable<bool>(isSuperseded.value);
    }
    if (storyLineId.present) {
      map['story_line_id'] = Variable<String>(storyLineId.value);
    }
    if (visibility.present) {
      map['visibility'] = Variable<String>(visibility.value);
    }
    if (sourceMessageId.present) {
      map['source_message_id'] = Variable<String>(sourceMessageId.value);
    }
    if (effectiveHistoryRevision.present) {
      map['effective_history_revision'] =
          Variable<int>(effectiveHistoryRevision.value);
    }
    if (effectiveHistoryDigest.present) {
      map['effective_history_digest'] =
          Variable<String>(effectiveHistoryDigest.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('MemoriesCompanion(')
          ..write('id: $id, ')
          ..write('sessionId: $sessionId, ')
          ..write('characterId: $characterId, ')
          ..write('content: $content, ')
          ..write('embedding: $embedding, ')
          ..write('importance: $importance, ')
          ..write('importanceDims: $importanceDims, ')
          ..write('prevId: $prevId, ')
          ..write('isSuperseded: $isSuperseded, ')
          ..write('storyLineId: $storyLineId, ')
          ..write('visibility: $visibility, ')
          ..write('sourceMessageId: $sourceMessageId, ')
          ..write('effectiveHistoryRevision: $effectiveHistoryRevision, ')
          ..write('effectiveHistoryDigest: $effectiveHistoryDigest, ')
          ..write('createdAt: $createdAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $UsageStatsTable extends UsageStats
    with TableInfo<$UsageStatsTable, UsageStat> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $UsageStatsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
      'id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _modelMeta = const VerificationMeta('model');
  @override
  late final GeneratedColumn<String> model = GeneratedColumn<String>(
      'model', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _promptTokensMeta =
      const VerificationMeta('promptTokens');
  @override
  late final GeneratedColumn<int> promptTokens = GeneratedColumn<int>(
      'prompt_tokens', aliasedName, false,
      type: DriftSqlType.int,
      requiredDuringInsert: false,
      defaultValue: const Constant(0));
  static const VerificationMeta _cachedTokensMeta =
      const VerificationMeta('cachedTokens');
  @override
  late final GeneratedColumn<int> cachedTokens = GeneratedColumn<int>(
      'cached_tokens', aliasedName, false,
      type: DriftSqlType.int,
      requiredDuringInsert: false,
      defaultValue: const Constant(0));
  static const VerificationMeta _completionTokensMeta =
      const VerificationMeta('completionTokens');
  @override
  late final GeneratedColumn<int> completionTokens = GeneratedColumn<int>(
      'completion_tokens', aliasedName, false,
      type: DriftSqlType.int,
      requiredDuringInsert: false,
      defaultValue: const Constant(0));
  static const VerificationMeta _createdAtMeta =
      const VerificationMeta('createdAt');
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
      'created_at', aliasedName, false,
      type: DriftSqlType.dateTime,
      requiredDuringInsert: false,
      defaultValue: currentDateAndTime);
  @override
  List<GeneratedColumn> get $columns =>
      [id, model, promptTokens, cachedTokens, completionTokens, createdAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'usage_stats';
  @override
  VerificationContext validateIntegrity(Insertable<UsageStat> instance,
      {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('model')) {
      context.handle(
          _modelMeta, model.isAcceptableOrUnknown(data['model']!, _modelMeta));
    } else if (isInserting) {
      context.missing(_modelMeta);
    }
    if (data.containsKey('prompt_tokens')) {
      context.handle(
          _promptTokensMeta,
          promptTokens.isAcceptableOrUnknown(
              data['prompt_tokens']!, _promptTokensMeta));
    }
    if (data.containsKey('cached_tokens')) {
      context.handle(
          _cachedTokensMeta,
          cachedTokens.isAcceptableOrUnknown(
              data['cached_tokens']!, _cachedTokensMeta));
    }
    if (data.containsKey('completion_tokens')) {
      context.handle(
          _completionTokensMeta,
          completionTokens.isAcceptableOrUnknown(
              data['completion_tokens']!, _completionTokensMeta));
    }
    if (data.containsKey('created_at')) {
      context.handle(_createdAtMeta,
          createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta));
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  UsageStat map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return UsageStat(
      id: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      model: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}model'])!,
      promptTokens: attachedDatabase.typeMapping
          .read(DriftSqlType.int, data['${effectivePrefix}prompt_tokens'])!,
      cachedTokens: attachedDatabase.typeMapping
          .read(DriftSqlType.int, data['${effectivePrefix}cached_tokens'])!,
      completionTokens: attachedDatabase.typeMapping
          .read(DriftSqlType.int, data['${effectivePrefix}completion_tokens'])!,
      createdAt: attachedDatabase.typeMapping
          .read(DriftSqlType.dateTime, data['${effectivePrefix}created_at'])!,
    );
  }

  @override
  $UsageStatsTable createAlias(String alias) {
    return $UsageStatsTable(attachedDatabase, alias);
  }
}

class UsageStat extends DataClass implements Insertable<UsageStat> {
  final String id;
  final String model;
  final int promptTokens;
  final int cachedTokens;
  final int completionTokens;
  final DateTime createdAt;
  const UsageStat(
      {required this.id,
      required this.model,
      required this.promptTokens,
      required this.cachedTokens,
      required this.completionTokens,
      required this.createdAt});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['model'] = Variable<String>(model);
    map['prompt_tokens'] = Variable<int>(promptTokens);
    map['cached_tokens'] = Variable<int>(cachedTokens);
    map['completion_tokens'] = Variable<int>(completionTokens);
    map['created_at'] = Variable<DateTime>(createdAt);
    return map;
  }

  UsageStatsCompanion toCompanion(bool nullToAbsent) {
    return UsageStatsCompanion(
      id: Value(id),
      model: Value(model),
      promptTokens: Value(promptTokens),
      cachedTokens: Value(cachedTokens),
      completionTokens: Value(completionTokens),
      createdAt: Value(createdAt),
    );
  }

  factory UsageStat.fromJson(Map<String, dynamic> json,
      {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return UsageStat(
      id: serializer.fromJson<String>(json['id']),
      model: serializer.fromJson<String>(json['model']),
      promptTokens: serializer.fromJson<int>(json['promptTokens']),
      cachedTokens: serializer.fromJson<int>(json['cachedTokens']),
      completionTokens: serializer.fromJson<int>(json['completionTokens']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'model': serializer.toJson<String>(model),
      'promptTokens': serializer.toJson<int>(promptTokens),
      'cachedTokens': serializer.toJson<int>(cachedTokens),
      'completionTokens': serializer.toJson<int>(completionTokens),
      'createdAt': serializer.toJson<DateTime>(createdAt),
    };
  }

  UsageStat copyWith(
          {String? id,
          String? model,
          int? promptTokens,
          int? cachedTokens,
          int? completionTokens,
          DateTime? createdAt}) =>
      UsageStat(
        id: id ?? this.id,
        model: model ?? this.model,
        promptTokens: promptTokens ?? this.promptTokens,
        cachedTokens: cachedTokens ?? this.cachedTokens,
        completionTokens: completionTokens ?? this.completionTokens,
        createdAt: createdAt ?? this.createdAt,
      );
  UsageStat copyWithCompanion(UsageStatsCompanion data) {
    return UsageStat(
      id: data.id.present ? data.id.value : this.id,
      model: data.model.present ? data.model.value : this.model,
      promptTokens: data.promptTokens.present
          ? data.promptTokens.value
          : this.promptTokens,
      cachedTokens: data.cachedTokens.present
          ? data.cachedTokens.value
          : this.cachedTokens,
      completionTokens: data.completionTokens.present
          ? data.completionTokens.value
          : this.completionTokens,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('UsageStat(')
          ..write('id: $id, ')
          ..write('model: $model, ')
          ..write('promptTokens: $promptTokens, ')
          ..write('cachedTokens: $cachedTokens, ')
          ..write('completionTokens: $completionTokens, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
      id, model, promptTokens, cachedTokens, completionTokens, createdAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is UsageStat &&
          other.id == this.id &&
          other.model == this.model &&
          other.promptTokens == this.promptTokens &&
          other.cachedTokens == this.cachedTokens &&
          other.completionTokens == this.completionTokens &&
          other.createdAt == this.createdAt);
}

class UsageStatsCompanion extends UpdateCompanion<UsageStat> {
  final Value<String> id;
  final Value<String> model;
  final Value<int> promptTokens;
  final Value<int> cachedTokens;
  final Value<int> completionTokens;
  final Value<DateTime> createdAt;
  final Value<int> rowid;
  const UsageStatsCompanion({
    this.id = const Value.absent(),
    this.model = const Value.absent(),
    this.promptTokens = const Value.absent(),
    this.cachedTokens = const Value.absent(),
    this.completionTokens = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  UsageStatsCompanion.insert({
    required String id,
    required String model,
    this.promptTokens = const Value.absent(),
    this.cachedTokens = const Value.absent(),
    this.completionTokens = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.rowid = const Value.absent(),
  })  : id = Value(id),
        model = Value(model);
  static Insertable<UsageStat> custom({
    Expression<String>? id,
    Expression<String>? model,
    Expression<int>? promptTokens,
    Expression<int>? cachedTokens,
    Expression<int>? completionTokens,
    Expression<DateTime>? createdAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (model != null) 'model': model,
      if (promptTokens != null) 'prompt_tokens': promptTokens,
      if (cachedTokens != null) 'cached_tokens': cachedTokens,
      if (completionTokens != null) 'completion_tokens': completionTokens,
      if (createdAt != null) 'created_at': createdAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  UsageStatsCompanion copyWith(
      {Value<String>? id,
      Value<String>? model,
      Value<int>? promptTokens,
      Value<int>? cachedTokens,
      Value<int>? completionTokens,
      Value<DateTime>? createdAt,
      Value<int>? rowid}) {
    return UsageStatsCompanion(
      id: id ?? this.id,
      model: model ?? this.model,
      promptTokens: promptTokens ?? this.promptTokens,
      cachedTokens: cachedTokens ?? this.cachedTokens,
      completionTokens: completionTokens ?? this.completionTokens,
      createdAt: createdAt ?? this.createdAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (model.present) {
      map['model'] = Variable<String>(model.value);
    }
    if (promptTokens.present) {
      map['prompt_tokens'] = Variable<int>(promptTokens.value);
    }
    if (cachedTokens.present) {
      map['cached_tokens'] = Variable<int>(cachedTokens.value);
    }
    if (completionTokens.present) {
      map['completion_tokens'] = Variable<int>(completionTokens.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('UsageStatsCompanion(')
          ..write('id: $id, ')
          ..write('model: $model, ')
          ..write('promptTokens: $promptTokens, ')
          ..write('cachedTokens: $cachedTokens, ')
          ..write('completionTokens: $completionTokens, ')
          ..write('createdAt: $createdAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $WorldbooksTable extends Worldbooks
    with TableInfo<$WorldbooksTable, Worldbook> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $WorldbooksTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
      'id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
      'name', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _descriptionMeta =
      const VerificationMeta('description');
  @override
  late final GeneratedColumn<String> description = GeneratedColumn<String>(
      'description', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: false,
      defaultValue: const Constant(''));
  static const VerificationMeta _entriesMeta =
      const VerificationMeta('entries');
  @override
  late final GeneratedColumn<String> entries = GeneratedColumn<String>(
      'entries', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: false,
      defaultValue: const Constant('[]'));
  static const VerificationMeta _loadModeMeta =
      const VerificationMeta('loadMode');
  @override
  late final GeneratedColumn<String> loadMode = GeneratedColumn<String>(
      'load_mode', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: false,
      defaultValue: const Constant('auto'));
  static const VerificationMeta _recursiveScanningMeta =
      const VerificationMeta('recursiveScanning');
  @override
  late final GeneratedColumn<int> recursiveScanning = GeneratedColumn<int>(
      'recursive_scanning', aliasedName, true,
      type: DriftSqlType.int, requiredDuringInsert: false);
  static const VerificationMeta _novelIdMeta =
      const VerificationMeta('novelId');
  @override
  late final GeneratedColumn<String> novelId = GeneratedColumn<String>(
      'novel_id', aliasedName, true,
      type: DriftSqlType.string, requiredDuringInsert: false);
  static const VerificationMeta _createdAtMeta =
      const VerificationMeta('createdAt');
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
      'created_at', aliasedName, false,
      type: DriftSqlType.dateTime,
      requiredDuringInsert: false,
      defaultValue: currentDateAndTime);
  @override
  List<GeneratedColumn> get $columns => [
        id,
        name,
        description,
        entries,
        loadMode,
        recursiveScanning,
        novelId,
        createdAt
      ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'worldbooks';
  @override
  VerificationContext validateIntegrity(Insertable<Worldbook> instance,
      {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('name')) {
      context.handle(
          _nameMeta, name.isAcceptableOrUnknown(data['name']!, _nameMeta));
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('description')) {
      context.handle(
          _descriptionMeta,
          description.isAcceptableOrUnknown(
              data['description']!, _descriptionMeta));
    }
    if (data.containsKey('entries')) {
      context.handle(_entriesMeta,
          entries.isAcceptableOrUnknown(data['entries']!, _entriesMeta));
    }
    if (data.containsKey('load_mode')) {
      context.handle(_loadModeMeta,
          loadMode.isAcceptableOrUnknown(data['load_mode']!, _loadModeMeta));
    }
    if (data.containsKey('recursive_scanning')) {
      context.handle(
          _recursiveScanningMeta,
          recursiveScanning.isAcceptableOrUnknown(
              data['recursive_scanning']!, _recursiveScanningMeta));
    }
    if (data.containsKey('novel_id')) {
      context.handle(_novelIdMeta,
          novelId.isAcceptableOrUnknown(data['novel_id']!, _novelIdMeta));
    }
    if (data.containsKey('created_at')) {
      context.handle(_createdAtMeta,
          createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta));
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  Worldbook map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return Worldbook(
      id: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      name: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}name'])!,
      description: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}description'])!,
      entries: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}entries'])!,
      loadMode: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}load_mode'])!,
      recursiveScanning: attachedDatabase.typeMapping
          .read(DriftSqlType.int, data['${effectivePrefix}recursive_scanning']),
      novelId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}novel_id']),
      createdAt: attachedDatabase.typeMapping
          .read(DriftSqlType.dateTime, data['${effectivePrefix}created_at'])!,
    );
  }

  @override
  $WorldbooksTable createAlias(String alias) {
    return $WorldbooksTable(attachedDatabase, alias);
  }
}

class Worldbook extends DataClass implements Insertable<Worldbook> {
  final String id;
  final String name;
  final String description;
  final String entries;
  final String loadMode;
  final int? recursiveScanning;
  final String? novelId;
  final DateTime createdAt;
  const Worldbook(
      {required this.id,
      required this.name,
      required this.description,
      required this.entries,
      required this.loadMode,
      this.recursiveScanning,
      this.novelId,
      required this.createdAt});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['name'] = Variable<String>(name);
    map['description'] = Variable<String>(description);
    map['entries'] = Variable<String>(entries);
    map['load_mode'] = Variable<String>(loadMode);
    if (!nullToAbsent || recursiveScanning != null) {
      map['recursive_scanning'] = Variable<int>(recursiveScanning);
    }
    if (!nullToAbsent || novelId != null) {
      map['novel_id'] = Variable<String>(novelId);
    }
    map['created_at'] = Variable<DateTime>(createdAt);
    return map;
  }

  WorldbooksCompanion toCompanion(bool nullToAbsent) {
    return WorldbooksCompanion(
      id: Value(id),
      name: Value(name),
      description: Value(description),
      entries: Value(entries),
      loadMode: Value(loadMode),
      recursiveScanning: recursiveScanning == null && nullToAbsent
          ? const Value.absent()
          : Value(recursiveScanning),
      novelId: novelId == null && nullToAbsent
          ? const Value.absent()
          : Value(novelId),
      createdAt: Value(createdAt),
    );
  }

  factory Worldbook.fromJson(Map<String, dynamic> json,
      {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return Worldbook(
      id: serializer.fromJson<String>(json['id']),
      name: serializer.fromJson<String>(json['name']),
      description: serializer.fromJson<String>(json['description']),
      entries: serializer.fromJson<String>(json['entries']),
      loadMode: serializer.fromJson<String>(json['loadMode']),
      recursiveScanning: serializer.fromJson<int?>(json['recursiveScanning']),
      novelId: serializer.fromJson<String?>(json['novelId']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'name': serializer.toJson<String>(name),
      'description': serializer.toJson<String>(description),
      'entries': serializer.toJson<String>(entries),
      'loadMode': serializer.toJson<String>(loadMode),
      'recursiveScanning': serializer.toJson<int?>(recursiveScanning),
      'novelId': serializer.toJson<String?>(novelId),
      'createdAt': serializer.toJson<DateTime>(createdAt),
    };
  }

  Worldbook copyWith(
          {String? id,
          String? name,
          String? description,
          String? entries,
          String? loadMode,
          Value<int?> recursiveScanning = const Value.absent(),
          Value<String?> novelId = const Value.absent(),
          DateTime? createdAt}) =>
      Worldbook(
        id: id ?? this.id,
        name: name ?? this.name,
        description: description ?? this.description,
        entries: entries ?? this.entries,
        loadMode: loadMode ?? this.loadMode,
        recursiveScanning: recursiveScanning.present
            ? recursiveScanning.value
            : this.recursiveScanning,
        novelId: novelId.present ? novelId.value : this.novelId,
        createdAt: createdAt ?? this.createdAt,
      );
  Worldbook copyWithCompanion(WorldbooksCompanion data) {
    return Worldbook(
      id: data.id.present ? data.id.value : this.id,
      name: data.name.present ? data.name.value : this.name,
      description:
          data.description.present ? data.description.value : this.description,
      entries: data.entries.present ? data.entries.value : this.entries,
      loadMode: data.loadMode.present ? data.loadMode.value : this.loadMode,
      recursiveScanning: data.recursiveScanning.present
          ? data.recursiveScanning.value
          : this.recursiveScanning,
      novelId: data.novelId.present ? data.novelId.value : this.novelId,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('Worldbook(')
          ..write('id: $id, ')
          ..write('name: $name, ')
          ..write('description: $description, ')
          ..write('entries: $entries, ')
          ..write('loadMode: $loadMode, ')
          ..write('recursiveScanning: $recursiveScanning, ')
          ..write('novelId: $novelId, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, name, description, entries, loadMode,
      recursiveScanning, novelId, createdAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is Worldbook &&
          other.id == this.id &&
          other.name == this.name &&
          other.description == this.description &&
          other.entries == this.entries &&
          other.loadMode == this.loadMode &&
          other.recursiveScanning == this.recursiveScanning &&
          other.novelId == this.novelId &&
          other.createdAt == this.createdAt);
}

class WorldbooksCompanion extends UpdateCompanion<Worldbook> {
  final Value<String> id;
  final Value<String> name;
  final Value<String> description;
  final Value<String> entries;
  final Value<String> loadMode;
  final Value<int?> recursiveScanning;
  final Value<String?> novelId;
  final Value<DateTime> createdAt;
  final Value<int> rowid;
  const WorldbooksCompanion({
    this.id = const Value.absent(),
    this.name = const Value.absent(),
    this.description = const Value.absent(),
    this.entries = const Value.absent(),
    this.loadMode = const Value.absent(),
    this.recursiveScanning = const Value.absent(),
    this.novelId = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  WorldbooksCompanion.insert({
    required String id,
    required String name,
    this.description = const Value.absent(),
    this.entries = const Value.absent(),
    this.loadMode = const Value.absent(),
    this.recursiveScanning = const Value.absent(),
    this.novelId = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.rowid = const Value.absent(),
  })  : id = Value(id),
        name = Value(name);
  static Insertable<Worldbook> custom({
    Expression<String>? id,
    Expression<String>? name,
    Expression<String>? description,
    Expression<String>? entries,
    Expression<String>? loadMode,
    Expression<int>? recursiveScanning,
    Expression<String>? novelId,
    Expression<DateTime>? createdAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (name != null) 'name': name,
      if (description != null) 'description': description,
      if (entries != null) 'entries': entries,
      if (loadMode != null) 'load_mode': loadMode,
      if (recursiveScanning != null) 'recursive_scanning': recursiveScanning,
      if (novelId != null) 'novel_id': novelId,
      if (createdAt != null) 'created_at': createdAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  WorldbooksCompanion copyWith(
      {Value<String>? id,
      Value<String>? name,
      Value<String>? description,
      Value<String>? entries,
      Value<String>? loadMode,
      Value<int?>? recursiveScanning,
      Value<String?>? novelId,
      Value<DateTime>? createdAt,
      Value<int>? rowid}) {
    return WorldbooksCompanion(
      id: id ?? this.id,
      name: name ?? this.name,
      description: description ?? this.description,
      entries: entries ?? this.entries,
      loadMode: loadMode ?? this.loadMode,
      recursiveScanning: recursiveScanning ?? this.recursiveScanning,
      novelId: novelId ?? this.novelId,
      createdAt: createdAt ?? this.createdAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (description.present) {
      map['description'] = Variable<String>(description.value);
    }
    if (entries.present) {
      map['entries'] = Variable<String>(entries.value);
    }
    if (loadMode.present) {
      map['load_mode'] = Variable<String>(loadMode.value);
    }
    if (recursiveScanning.present) {
      map['recursive_scanning'] = Variable<int>(recursiveScanning.value);
    }
    if (novelId.present) {
      map['novel_id'] = Variable<String>(novelId.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('WorldbooksCompanion(')
          ..write('id: $id, ')
          ..write('name: $name, ')
          ..write('description: $description, ')
          ..write('entries: $entries, ')
          ..write('loadMode: $loadMode, ')
          ..write('recursiveScanning: $recursiveScanning, ')
          ..write('novelId: $novelId, ')
          ..write('createdAt: $createdAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $ActorStateTemplatesTable extends ActorStateTemplates
    with TableInfo<$ActorStateTemplatesTable, ActorStateTemplate> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ActorStateTemplatesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
      'id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
      'name', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _descriptionMeta =
      const VerificationMeta('description');
  @override
  late final GeneratedColumn<String> description = GeneratedColumn<String>(
      'description', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: false,
      defaultValue: const Constant(''));
  static const VerificationMeta _systemJsonMeta =
      const VerificationMeta('systemJson');
  @override
  late final GeneratedColumn<String> systemJson = GeneratedColumn<String>(
      'system_json', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: false,
      defaultValue: const Constant('{}'));
  static const VerificationMeta _createdAtMeta =
      const VerificationMeta('createdAt');
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
      'created_at', aliasedName, false,
      type: DriftSqlType.dateTime,
      requiredDuringInsert: false,
      defaultValue: currentDateAndTime);
  @override
  List<GeneratedColumn> get $columns =>
      [id, name, description, systemJson, createdAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'actor_state_templates';
  @override
  VerificationContext validateIntegrity(Insertable<ActorStateTemplate> instance,
      {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('name')) {
      context.handle(
          _nameMeta, name.isAcceptableOrUnknown(data['name']!, _nameMeta));
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('description')) {
      context.handle(
          _descriptionMeta,
          description.isAcceptableOrUnknown(
              data['description']!, _descriptionMeta));
    }
    if (data.containsKey('system_json')) {
      context.handle(
          _systemJsonMeta,
          systemJson.isAcceptableOrUnknown(
              data['system_json']!, _systemJsonMeta));
    }
    if (data.containsKey('created_at')) {
      context.handle(_createdAtMeta,
          createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta));
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  ActorStateTemplate map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return ActorStateTemplate(
      id: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      name: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}name'])!,
      description: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}description'])!,
      systemJson: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}system_json'])!,
      createdAt: attachedDatabase.typeMapping
          .read(DriftSqlType.dateTime, data['${effectivePrefix}created_at'])!,
    );
  }

  @override
  $ActorStateTemplatesTable createAlias(String alias) {
    return $ActorStateTemplatesTable(attachedDatabase, alias);
  }
}

class ActorStateTemplate extends DataClass
    implements Insertable<ActorStateTemplate> {
  final String id;
  final String name;
  final String description;
  final String systemJson;
  final DateTime createdAt;
  const ActorStateTemplate(
      {required this.id,
      required this.name,
      required this.description,
      required this.systemJson,
      required this.createdAt});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['name'] = Variable<String>(name);
    map['description'] = Variable<String>(description);
    map['system_json'] = Variable<String>(systemJson);
    map['created_at'] = Variable<DateTime>(createdAt);
    return map;
  }

  ActorStateTemplatesCompanion toCompanion(bool nullToAbsent) {
    return ActorStateTemplatesCompanion(
      id: Value(id),
      name: Value(name),
      description: Value(description),
      systemJson: Value(systemJson),
      createdAt: Value(createdAt),
    );
  }

  factory ActorStateTemplate.fromJson(Map<String, dynamic> json,
      {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return ActorStateTemplate(
      id: serializer.fromJson<String>(json['id']),
      name: serializer.fromJson<String>(json['name']),
      description: serializer.fromJson<String>(json['description']),
      systemJson: serializer.fromJson<String>(json['systemJson']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'name': serializer.toJson<String>(name),
      'description': serializer.toJson<String>(description),
      'systemJson': serializer.toJson<String>(systemJson),
      'createdAt': serializer.toJson<DateTime>(createdAt),
    };
  }

  ActorStateTemplate copyWith(
          {String? id,
          String? name,
          String? description,
          String? systemJson,
          DateTime? createdAt}) =>
      ActorStateTemplate(
        id: id ?? this.id,
        name: name ?? this.name,
        description: description ?? this.description,
        systemJson: systemJson ?? this.systemJson,
        createdAt: createdAt ?? this.createdAt,
      );
  ActorStateTemplate copyWithCompanion(ActorStateTemplatesCompanion data) {
    return ActorStateTemplate(
      id: data.id.present ? data.id.value : this.id,
      name: data.name.present ? data.name.value : this.name,
      description:
          data.description.present ? data.description.value : this.description,
      systemJson:
          data.systemJson.present ? data.systemJson.value : this.systemJson,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('ActorStateTemplate(')
          ..write('id: $id, ')
          ..write('name: $name, ')
          ..write('description: $description, ')
          ..write('systemJson: $systemJson, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, name, description, systemJson, createdAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ActorStateTemplate &&
          other.id == this.id &&
          other.name == this.name &&
          other.description == this.description &&
          other.systemJson == this.systemJson &&
          other.createdAt == this.createdAt);
}

class ActorStateTemplatesCompanion extends UpdateCompanion<ActorStateTemplate> {
  final Value<String> id;
  final Value<String> name;
  final Value<String> description;
  final Value<String> systemJson;
  final Value<DateTime> createdAt;
  final Value<int> rowid;
  const ActorStateTemplatesCompanion({
    this.id = const Value.absent(),
    this.name = const Value.absent(),
    this.description = const Value.absent(),
    this.systemJson = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  ActorStateTemplatesCompanion.insert({
    required String id,
    required String name,
    this.description = const Value.absent(),
    this.systemJson = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.rowid = const Value.absent(),
  })  : id = Value(id),
        name = Value(name);
  static Insertable<ActorStateTemplate> custom({
    Expression<String>? id,
    Expression<String>? name,
    Expression<String>? description,
    Expression<String>? systemJson,
    Expression<DateTime>? createdAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (name != null) 'name': name,
      if (description != null) 'description': description,
      if (systemJson != null) 'system_json': systemJson,
      if (createdAt != null) 'created_at': createdAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  ActorStateTemplatesCompanion copyWith(
      {Value<String>? id,
      Value<String>? name,
      Value<String>? description,
      Value<String>? systemJson,
      Value<DateTime>? createdAt,
      Value<int>? rowid}) {
    return ActorStateTemplatesCompanion(
      id: id ?? this.id,
      name: name ?? this.name,
      description: description ?? this.description,
      systemJson: systemJson ?? this.systemJson,
      createdAt: createdAt ?? this.createdAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (description.present) {
      map['description'] = Variable<String>(description.value);
    }
    if (systemJson.present) {
      map['system_json'] = Variable<String>(systemJson.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ActorStateTemplatesCompanion(')
          ..write('id: $id, ')
          ..write('name: $name, ')
          ..write('description: $description, ')
          ..write('systemJson: $systemJson, ')
          ..write('createdAt: $createdAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $ScenariosTable extends Scenarios
    with TableInfo<$ScenariosTable, Scenario> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ScenariosTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
      'id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
      'name', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _descriptionMeta =
      const VerificationMeta('description');
  @override
  late final GeneratedColumn<String> description = GeneratedColumn<String>(
      'description', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: false,
      defaultValue: const Constant(''));
  static const VerificationMeta _coverMeta = const VerificationMeta('cover');
  @override
  late final GeneratedColumn<String> cover = GeneratedColumn<String>(
      'cover', aliasedName, true,
      type: DriftSqlType.string, requiredDuringInsert: false);
  static const VerificationMeta _dataMeta = const VerificationMeta('data');
  @override
  late final GeneratedColumn<String> data = GeneratedColumn<String>(
      'data', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: false,
      defaultValue: const Constant('{}'));
  static const VerificationMeta _createdAtMeta =
      const VerificationMeta('createdAt');
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
      'created_at', aliasedName, false,
      type: DriftSqlType.dateTime,
      requiredDuringInsert: false,
      defaultValue: currentDateAndTime);
  static const VerificationMeta _kindMeta = const VerificationMeta('kind');
  @override
  late final GeneratedColumn<String> kind = GeneratedColumn<String>(
      'kind', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: false,
      defaultValue: const Constant('book'));
  @override
  List<GeneratedColumn> get $columns =>
      [id, name, description, cover, data, createdAt, kind];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'scenarios';
  @override
  VerificationContext validateIntegrity(Insertable<Scenario> instance,
      {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('name')) {
      context.handle(
          _nameMeta, name.isAcceptableOrUnknown(data['name']!, _nameMeta));
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('description')) {
      context.handle(
          _descriptionMeta,
          description.isAcceptableOrUnknown(
              data['description']!, _descriptionMeta));
    }
    if (data.containsKey('cover')) {
      context.handle(
          _coverMeta, cover.isAcceptableOrUnknown(data['cover']!, _coverMeta));
    }
    if (data.containsKey('data')) {
      context.handle(
          _dataMeta, this.data.isAcceptableOrUnknown(data['data']!, _dataMeta));
    }
    if (data.containsKey('created_at')) {
      context.handle(_createdAtMeta,
          createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta));
    }
    if (data.containsKey('kind')) {
      context.handle(
          _kindMeta, kind.isAcceptableOrUnknown(data['kind']!, _kindMeta));
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  Scenario map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return Scenario(
      id: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      name: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}name'])!,
      description: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}description'])!,
      cover: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}cover']),
      data: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}data'])!,
      createdAt: attachedDatabase.typeMapping
          .read(DriftSqlType.dateTime, data['${effectivePrefix}created_at'])!,
      kind: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}kind'])!,
    );
  }

  @override
  $ScenariosTable createAlias(String alias) {
    return $ScenariosTable(attachedDatabase, alias);
  }
}

class Scenario extends DataClass implements Insertable<Scenario> {
  final String id;
  final String name;
  final String description;
  final String? cover;
  final String data;
  final DateTime createdAt;
  final String kind;
  const Scenario(
      {required this.id,
      required this.name,
      required this.description,
      this.cover,
      required this.data,
      required this.createdAt,
      required this.kind});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['name'] = Variable<String>(name);
    map['description'] = Variable<String>(description);
    if (!nullToAbsent || cover != null) {
      map['cover'] = Variable<String>(cover);
    }
    map['data'] = Variable<String>(data);
    map['created_at'] = Variable<DateTime>(createdAt);
    map['kind'] = Variable<String>(kind);
    return map;
  }

  ScenariosCompanion toCompanion(bool nullToAbsent) {
    return ScenariosCompanion(
      id: Value(id),
      name: Value(name),
      description: Value(description),
      cover:
          cover == null && nullToAbsent ? const Value.absent() : Value(cover),
      data: Value(data),
      createdAt: Value(createdAt),
      kind: Value(kind),
    );
  }

  factory Scenario.fromJson(Map<String, dynamic> json,
      {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return Scenario(
      id: serializer.fromJson<String>(json['id']),
      name: serializer.fromJson<String>(json['name']),
      description: serializer.fromJson<String>(json['description']),
      cover: serializer.fromJson<String?>(json['cover']),
      data: serializer.fromJson<String>(json['data']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
      kind: serializer.fromJson<String>(json['kind']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'name': serializer.toJson<String>(name),
      'description': serializer.toJson<String>(description),
      'cover': serializer.toJson<String?>(cover),
      'data': serializer.toJson<String>(data),
      'createdAt': serializer.toJson<DateTime>(createdAt),
      'kind': serializer.toJson<String>(kind),
    };
  }

  Scenario copyWith(
          {String? id,
          String? name,
          String? description,
          Value<String?> cover = const Value.absent(),
          String? data,
          DateTime? createdAt,
          String? kind}) =>
      Scenario(
        id: id ?? this.id,
        name: name ?? this.name,
        description: description ?? this.description,
        cover: cover.present ? cover.value : this.cover,
        data: data ?? this.data,
        createdAt: createdAt ?? this.createdAt,
        kind: kind ?? this.kind,
      );
  Scenario copyWithCompanion(ScenariosCompanion data) {
    return Scenario(
      id: data.id.present ? data.id.value : this.id,
      name: data.name.present ? data.name.value : this.name,
      description:
          data.description.present ? data.description.value : this.description,
      cover: data.cover.present ? data.cover.value : this.cover,
      data: data.data.present ? data.data.value : this.data,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      kind: data.kind.present ? data.kind.value : this.kind,
    );
  }

  @override
  String toString() {
    return (StringBuffer('Scenario(')
          ..write('id: $id, ')
          ..write('name: $name, ')
          ..write('description: $description, ')
          ..write('cover: $cover, ')
          ..write('data: $data, ')
          ..write('createdAt: $createdAt, ')
          ..write('kind: $kind')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(id, name, description, cover, data, createdAt, kind);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is Scenario &&
          other.id == this.id &&
          other.name == this.name &&
          other.description == this.description &&
          other.cover == this.cover &&
          other.data == this.data &&
          other.createdAt == this.createdAt &&
          other.kind == this.kind);
}

class ScenariosCompanion extends UpdateCompanion<Scenario> {
  final Value<String> id;
  final Value<String> name;
  final Value<String> description;
  final Value<String?> cover;
  final Value<String> data;
  final Value<DateTime> createdAt;
  final Value<String> kind;
  final Value<int> rowid;
  const ScenariosCompanion({
    this.id = const Value.absent(),
    this.name = const Value.absent(),
    this.description = const Value.absent(),
    this.cover = const Value.absent(),
    this.data = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.kind = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  ScenariosCompanion.insert({
    required String id,
    required String name,
    this.description = const Value.absent(),
    this.cover = const Value.absent(),
    this.data = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.kind = const Value.absent(),
    this.rowid = const Value.absent(),
  })  : id = Value(id),
        name = Value(name);
  static Insertable<Scenario> custom({
    Expression<String>? id,
    Expression<String>? name,
    Expression<String>? description,
    Expression<String>? cover,
    Expression<String>? data,
    Expression<DateTime>? createdAt,
    Expression<String>? kind,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (name != null) 'name': name,
      if (description != null) 'description': description,
      if (cover != null) 'cover': cover,
      if (data != null) 'data': data,
      if (createdAt != null) 'created_at': createdAt,
      if (kind != null) 'kind': kind,
      if (rowid != null) 'rowid': rowid,
    });
  }

  ScenariosCompanion copyWith(
      {Value<String>? id,
      Value<String>? name,
      Value<String>? description,
      Value<String?>? cover,
      Value<String>? data,
      Value<DateTime>? createdAt,
      Value<String>? kind,
      Value<int>? rowid}) {
    return ScenariosCompanion(
      id: id ?? this.id,
      name: name ?? this.name,
      description: description ?? this.description,
      cover: cover ?? this.cover,
      data: data ?? this.data,
      createdAt: createdAt ?? this.createdAt,
      kind: kind ?? this.kind,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (description.present) {
      map['description'] = Variable<String>(description.value);
    }
    if (cover.present) {
      map['cover'] = Variable<String>(cover.value);
    }
    if (data.present) {
      map['data'] = Variable<String>(data.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (kind.present) {
      map['kind'] = Variable<String>(kind.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ScenariosCompanion(')
          ..write('id: $id, ')
          ..write('name: $name, ')
          ..write('description: $description, ')
          ..write('cover: $cover, ')
          ..write('data: $data, ')
          ..write('createdAt: $createdAt, ')
          ..write('kind: $kind, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $ManuscriptChaptersTable extends ManuscriptChapters
    with TableInfo<$ManuscriptChaptersTable, ManuscriptChapter> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ManuscriptChaptersTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
      'id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _novelIdMeta =
      const VerificationMeta('novelId');
  @override
  late final GeneratedColumn<String> novelId = GeneratedColumn<String>(
      'novel_id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _volumeMeta = const VerificationMeta('volume');
  @override
  late final GeneratedColumn<String> volume = GeneratedColumn<String>(
      'volume', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: false,
      defaultValue: const Constant(''));
  static const VerificationMeta _titleMeta = const VerificationMeta('title');
  @override
  late final GeneratedColumn<String> title = GeneratedColumn<String>(
      'title', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _contentMeta =
      const VerificationMeta('content');
  @override
  late final GeneratedColumn<String> content = GeneratedColumn<String>(
      'content', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: false,
      defaultValue: const Constant(''));
  static const VerificationMeta _summaryMeta =
      const VerificationMeta('summary');
  @override
  late final GeneratedColumn<String> summary = GeneratedColumn<String>(
      'summary', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: false,
      defaultValue: const Constant(''));
  static const VerificationMeta _confirmedMeta =
      const VerificationMeta('confirmed');
  @override
  late final GeneratedColumn<bool> confirmed = GeneratedColumn<bool>(
      'confirmed', aliasedName, false,
      type: DriftSqlType.bool,
      requiredDuringInsert: false,
      defaultConstraints:
          GeneratedColumn.constraintIsAlways('CHECK ("confirmed" IN (0, 1))'),
      defaultValue: const Constant(false));
  static const VerificationMeta _revisionMeta =
      const VerificationMeta('revision');
  @override
  late final GeneratedColumn<int> revision = GeneratedColumn<int>(
      'revision', aliasedName, false,
      type: DriftSqlType.int,
      requiredDuringInsert: false,
      defaultValue: const Constant(0));
  static const VerificationMeta _sortMeta = const VerificationMeta('sort');
  @override
  late final GeneratedColumn<int> sort = GeneratedColumn<int>(
      'sort', aliasedName, false,
      type: DriftSqlType.int,
      requiredDuringInsert: false,
      defaultValue: const Constant(0));
  static const VerificationMeta _createdAtMeta =
      const VerificationMeta('createdAt');
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
      'created_at', aliasedName, false,
      type: DriftSqlType.dateTime,
      requiredDuringInsert: false,
      defaultValue: currentDateAndTime);
  static const VerificationMeta _updatedAtMeta =
      const VerificationMeta('updatedAt');
  @override
  late final GeneratedColumn<DateTime> updatedAt = GeneratedColumn<DateTime>(
      'updated_at', aliasedName, false,
      type: DriftSqlType.dateTime,
      requiredDuringInsert: false,
      defaultValue: currentDateAndTime);
  @override
  List<GeneratedColumn> get $columns => [
        id,
        novelId,
        volume,
        title,
        content,
        summary,
        confirmed,
        revision,
        sort,
        createdAt,
        updatedAt
      ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'manuscript_chapters';
  @override
  VerificationContext validateIntegrity(Insertable<ManuscriptChapter> instance,
      {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('novel_id')) {
      context.handle(_novelIdMeta,
          novelId.isAcceptableOrUnknown(data['novel_id']!, _novelIdMeta));
    } else if (isInserting) {
      context.missing(_novelIdMeta);
    }
    if (data.containsKey('volume')) {
      context.handle(_volumeMeta,
          volume.isAcceptableOrUnknown(data['volume']!, _volumeMeta));
    }
    if (data.containsKey('title')) {
      context.handle(
          _titleMeta, title.isAcceptableOrUnknown(data['title']!, _titleMeta));
    } else if (isInserting) {
      context.missing(_titleMeta);
    }
    if (data.containsKey('content')) {
      context.handle(_contentMeta,
          content.isAcceptableOrUnknown(data['content']!, _contentMeta));
    }
    if (data.containsKey('summary')) {
      context.handle(_summaryMeta,
          summary.isAcceptableOrUnknown(data['summary']!, _summaryMeta));
    }
    if (data.containsKey('confirmed')) {
      context.handle(_confirmedMeta,
          confirmed.isAcceptableOrUnknown(data['confirmed']!, _confirmedMeta));
    }
    if (data.containsKey('revision')) {
      context.handle(_revisionMeta,
          revision.isAcceptableOrUnknown(data['revision']!, _revisionMeta));
    }
    if (data.containsKey('sort')) {
      context.handle(
          _sortMeta, sort.isAcceptableOrUnknown(data['sort']!, _sortMeta));
    }
    if (data.containsKey('created_at')) {
      context.handle(_createdAtMeta,
          createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta));
    }
    if (data.containsKey('updated_at')) {
      context.handle(_updatedAtMeta,
          updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta));
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  ManuscriptChapter map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return ManuscriptChapter(
      id: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      novelId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}novel_id'])!,
      volume: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}volume'])!,
      title: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}title'])!,
      content: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}content'])!,
      summary: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}summary'])!,
      confirmed: attachedDatabase.typeMapping
          .read(DriftSqlType.bool, data['${effectivePrefix}confirmed'])!,
      revision: attachedDatabase.typeMapping
          .read(DriftSqlType.int, data['${effectivePrefix}revision'])!,
      sort: attachedDatabase.typeMapping
          .read(DriftSqlType.int, data['${effectivePrefix}sort'])!,
      createdAt: attachedDatabase.typeMapping
          .read(DriftSqlType.dateTime, data['${effectivePrefix}created_at'])!,
      updatedAt: attachedDatabase.typeMapping
          .read(DriftSqlType.dateTime, data['${effectivePrefix}updated_at'])!,
    );
  }

  @override
  $ManuscriptChaptersTable createAlias(String alias) {
    return $ManuscriptChaptersTable(attachedDatabase, alias);
  }
}

class ManuscriptChapter extends DataClass
    implements Insertable<ManuscriptChapter> {
  final String id;
  final String novelId;
  final String volume;
  final String title;
  final String content;
  final String summary;
  final bool confirmed;
  final int revision;
  final int sort;
  final DateTime createdAt;
  final DateTime updatedAt;
  const ManuscriptChapter(
      {required this.id,
      required this.novelId,
      required this.volume,
      required this.title,
      required this.content,
      required this.summary,
      required this.confirmed,
      required this.revision,
      required this.sort,
      required this.createdAt,
      required this.updatedAt});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['novel_id'] = Variable<String>(novelId);
    map['volume'] = Variable<String>(volume);
    map['title'] = Variable<String>(title);
    map['content'] = Variable<String>(content);
    map['summary'] = Variable<String>(summary);
    map['confirmed'] = Variable<bool>(confirmed);
    map['revision'] = Variable<int>(revision);
    map['sort'] = Variable<int>(sort);
    map['created_at'] = Variable<DateTime>(createdAt);
    map['updated_at'] = Variable<DateTime>(updatedAt);
    return map;
  }

  ManuscriptChaptersCompanion toCompanion(bool nullToAbsent) {
    return ManuscriptChaptersCompanion(
      id: Value(id),
      novelId: Value(novelId),
      volume: Value(volume),
      title: Value(title),
      content: Value(content),
      summary: Value(summary),
      confirmed: Value(confirmed),
      revision: Value(revision),
      sort: Value(sort),
      createdAt: Value(createdAt),
      updatedAt: Value(updatedAt),
    );
  }

  factory ManuscriptChapter.fromJson(Map<String, dynamic> json,
      {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return ManuscriptChapter(
      id: serializer.fromJson<String>(json['id']),
      novelId: serializer.fromJson<String>(json['novelId']),
      volume: serializer.fromJson<String>(json['volume']),
      title: serializer.fromJson<String>(json['title']),
      content: serializer.fromJson<String>(json['content']),
      summary: serializer.fromJson<String>(json['summary']),
      confirmed: serializer.fromJson<bool>(json['confirmed']),
      revision: serializer.fromJson<int>(json['revision']),
      sort: serializer.fromJson<int>(json['sort']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
      updatedAt: serializer.fromJson<DateTime>(json['updatedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'novelId': serializer.toJson<String>(novelId),
      'volume': serializer.toJson<String>(volume),
      'title': serializer.toJson<String>(title),
      'content': serializer.toJson<String>(content),
      'summary': serializer.toJson<String>(summary),
      'confirmed': serializer.toJson<bool>(confirmed),
      'revision': serializer.toJson<int>(revision),
      'sort': serializer.toJson<int>(sort),
      'createdAt': serializer.toJson<DateTime>(createdAt),
      'updatedAt': serializer.toJson<DateTime>(updatedAt),
    };
  }

  ManuscriptChapter copyWith(
          {String? id,
          String? novelId,
          String? volume,
          String? title,
          String? content,
          String? summary,
          bool? confirmed,
          int? revision,
          int? sort,
          DateTime? createdAt,
          DateTime? updatedAt}) =>
      ManuscriptChapter(
        id: id ?? this.id,
        novelId: novelId ?? this.novelId,
        volume: volume ?? this.volume,
        title: title ?? this.title,
        content: content ?? this.content,
        summary: summary ?? this.summary,
        confirmed: confirmed ?? this.confirmed,
        revision: revision ?? this.revision,
        sort: sort ?? this.sort,
        createdAt: createdAt ?? this.createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
      );
  ManuscriptChapter copyWithCompanion(ManuscriptChaptersCompanion data) {
    return ManuscriptChapter(
      id: data.id.present ? data.id.value : this.id,
      novelId: data.novelId.present ? data.novelId.value : this.novelId,
      volume: data.volume.present ? data.volume.value : this.volume,
      title: data.title.present ? data.title.value : this.title,
      content: data.content.present ? data.content.value : this.content,
      summary: data.summary.present ? data.summary.value : this.summary,
      confirmed: data.confirmed.present ? data.confirmed.value : this.confirmed,
      revision: data.revision.present ? data.revision.value : this.revision,
      sort: data.sort.present ? data.sort.value : this.sort,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('ManuscriptChapter(')
          ..write('id: $id, ')
          ..write('novelId: $novelId, ')
          ..write('volume: $volume, ')
          ..write('title: $title, ')
          ..write('content: $content, ')
          ..write('summary: $summary, ')
          ..write('confirmed: $confirmed, ')
          ..write('revision: $revision, ')
          ..write('sort: $sort, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, novelId, volume, title, content, summary,
      confirmed, revision, sort, createdAt, updatedAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ManuscriptChapter &&
          other.id == this.id &&
          other.novelId == this.novelId &&
          other.volume == this.volume &&
          other.title == this.title &&
          other.content == this.content &&
          other.summary == this.summary &&
          other.confirmed == this.confirmed &&
          other.revision == this.revision &&
          other.sort == this.sort &&
          other.createdAt == this.createdAt &&
          other.updatedAt == this.updatedAt);
}

class ManuscriptChaptersCompanion extends UpdateCompanion<ManuscriptChapter> {
  final Value<String> id;
  final Value<String> novelId;
  final Value<String> volume;
  final Value<String> title;
  final Value<String> content;
  final Value<String> summary;
  final Value<bool> confirmed;
  final Value<int> revision;
  final Value<int> sort;
  final Value<DateTime> createdAt;
  final Value<DateTime> updatedAt;
  final Value<int> rowid;
  const ManuscriptChaptersCompanion({
    this.id = const Value.absent(),
    this.novelId = const Value.absent(),
    this.volume = const Value.absent(),
    this.title = const Value.absent(),
    this.content = const Value.absent(),
    this.summary = const Value.absent(),
    this.confirmed = const Value.absent(),
    this.revision = const Value.absent(),
    this.sort = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  ManuscriptChaptersCompanion.insert({
    required String id,
    required String novelId,
    this.volume = const Value.absent(),
    required String title,
    this.content = const Value.absent(),
    this.summary = const Value.absent(),
    this.confirmed = const Value.absent(),
    this.revision = const Value.absent(),
    this.sort = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  })  : id = Value(id),
        novelId = Value(novelId),
        title = Value(title);
  static Insertable<ManuscriptChapter> custom({
    Expression<String>? id,
    Expression<String>? novelId,
    Expression<String>? volume,
    Expression<String>? title,
    Expression<String>? content,
    Expression<String>? summary,
    Expression<bool>? confirmed,
    Expression<int>? revision,
    Expression<int>? sort,
    Expression<DateTime>? createdAt,
    Expression<DateTime>? updatedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (novelId != null) 'novel_id': novelId,
      if (volume != null) 'volume': volume,
      if (title != null) 'title': title,
      if (content != null) 'content': content,
      if (summary != null) 'summary': summary,
      if (confirmed != null) 'confirmed': confirmed,
      if (revision != null) 'revision': revision,
      if (sort != null) 'sort': sort,
      if (createdAt != null) 'created_at': createdAt,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  ManuscriptChaptersCompanion copyWith(
      {Value<String>? id,
      Value<String>? novelId,
      Value<String>? volume,
      Value<String>? title,
      Value<String>? content,
      Value<String>? summary,
      Value<bool>? confirmed,
      Value<int>? revision,
      Value<int>? sort,
      Value<DateTime>? createdAt,
      Value<DateTime>? updatedAt,
      Value<int>? rowid}) {
    return ManuscriptChaptersCompanion(
      id: id ?? this.id,
      novelId: novelId ?? this.novelId,
      volume: volume ?? this.volume,
      title: title ?? this.title,
      content: content ?? this.content,
      summary: summary ?? this.summary,
      confirmed: confirmed ?? this.confirmed,
      revision: revision ?? this.revision,
      sort: sort ?? this.sort,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (novelId.present) {
      map['novel_id'] = Variable<String>(novelId.value);
    }
    if (volume.present) {
      map['volume'] = Variable<String>(volume.value);
    }
    if (title.present) {
      map['title'] = Variable<String>(title.value);
    }
    if (content.present) {
      map['content'] = Variable<String>(content.value);
    }
    if (summary.present) {
      map['summary'] = Variable<String>(summary.value);
    }
    if (confirmed.present) {
      map['confirmed'] = Variable<bool>(confirmed.value);
    }
    if (revision.present) {
      map['revision'] = Variable<int>(revision.value);
    }
    if (sort.present) {
      map['sort'] = Variable<int>(sort.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<DateTime>(updatedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ManuscriptChaptersCompanion(')
          ..write('id: $id, ')
          ..write('novelId: $novelId, ')
          ..write('volume: $volume, ')
          ..write('title: $title, ')
          ..write('content: $content, ')
          ..write('summary: $summary, ')
          ..write('confirmed: $confirmed, ')
          ..write('revision: $revision, ')
          ..write('sort: $sort, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $DeletedChapterSourcesTable extends DeletedChapterSources
    with TableInfo<$DeletedChapterSourcesTable, DeletedChapterSource> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $DeletedChapterSourcesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
      'id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _novelIdMeta =
      const VerificationMeta('novelId');
  @override
  late final GeneratedColumn<String> novelId = GeneratedColumn<String>(
      'novel_id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _revisionMeta =
      const VerificationMeta('revision');
  @override
  late final GeneratedColumn<int> revision = GeneratedColumn<int>(
      'revision', aliasedName, false,
      type: DriftSqlType.int, requiredDuringInsert: true);
  static const VerificationMeta _titleMeta = const VerificationMeta('title');
  @override
  late final GeneratedColumn<String> title = GeneratedColumn<String>(
      'title', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _contentMeta =
      const VerificationMeta('content');
  @override
  late final GeneratedColumn<String> content = GeneratedColumn<String>(
      'content', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _summaryMeta =
      const VerificationMeta('summary');
  @override
  late final GeneratedColumn<String> summary = GeneratedColumn<String>(
      'summary', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _fingerprintMeta =
      const VerificationMeta('fingerprint');
  @override
  late final GeneratedColumn<String> fingerprint = GeneratedColumn<String>(
      'fingerprint', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _deletedAtMeta =
      const VerificationMeta('deletedAt');
  @override
  late final GeneratedColumn<DateTime> deletedAt = GeneratedColumn<DateTime>(
      'deleted_at', aliasedName, false,
      type: DriftSqlType.dateTime, requiredDuringInsert: true);
  @override
  List<GeneratedColumn> get $columns =>
      [id, novelId, revision, title, content, summary, fingerprint, deletedAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'deleted_chapter_sources';
  @override
  VerificationContext validateIntegrity(
      Insertable<DeletedChapterSource> instance,
      {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('novel_id')) {
      context.handle(_novelIdMeta,
          novelId.isAcceptableOrUnknown(data['novel_id']!, _novelIdMeta));
    } else if (isInserting) {
      context.missing(_novelIdMeta);
    }
    if (data.containsKey('revision')) {
      context.handle(_revisionMeta,
          revision.isAcceptableOrUnknown(data['revision']!, _revisionMeta));
    } else if (isInserting) {
      context.missing(_revisionMeta);
    }
    if (data.containsKey('title')) {
      context.handle(
          _titleMeta, title.isAcceptableOrUnknown(data['title']!, _titleMeta));
    } else if (isInserting) {
      context.missing(_titleMeta);
    }
    if (data.containsKey('content')) {
      context.handle(_contentMeta,
          content.isAcceptableOrUnknown(data['content']!, _contentMeta));
    } else if (isInserting) {
      context.missing(_contentMeta);
    }
    if (data.containsKey('summary')) {
      context.handle(_summaryMeta,
          summary.isAcceptableOrUnknown(data['summary']!, _summaryMeta));
    } else if (isInserting) {
      context.missing(_summaryMeta);
    }
    if (data.containsKey('fingerprint')) {
      context.handle(
          _fingerprintMeta,
          fingerprint.isAcceptableOrUnknown(
              data['fingerprint']!, _fingerprintMeta));
    } else if (isInserting) {
      context.missing(_fingerprintMeta);
    }
    if (data.containsKey('deleted_at')) {
      context.handle(_deletedAtMeta,
          deletedAt.isAcceptableOrUnknown(data['deleted_at']!, _deletedAtMeta));
    } else if (isInserting) {
      context.missing(_deletedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  DeletedChapterSource map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return DeletedChapterSource(
      id: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      novelId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}novel_id'])!,
      revision: attachedDatabase.typeMapping
          .read(DriftSqlType.int, data['${effectivePrefix}revision'])!,
      title: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}title'])!,
      content: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}content'])!,
      summary: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}summary'])!,
      fingerprint: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}fingerprint'])!,
      deletedAt: attachedDatabase.typeMapping
          .read(DriftSqlType.dateTime, data['${effectivePrefix}deleted_at'])!,
    );
  }

  @override
  $DeletedChapterSourcesTable createAlias(String alias) {
    return $DeletedChapterSourcesTable(attachedDatabase, alias);
  }
}

class DeletedChapterSource extends DataClass
    implements Insertable<DeletedChapterSource> {
  final String id;
  final String novelId;
  final int revision;
  final String title;
  final String content;
  final String summary;
  final String fingerprint;
  final DateTime deletedAt;
  const DeletedChapterSource(
      {required this.id,
      required this.novelId,
      required this.revision,
      required this.title,
      required this.content,
      required this.summary,
      required this.fingerprint,
      required this.deletedAt});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['novel_id'] = Variable<String>(novelId);
    map['revision'] = Variable<int>(revision);
    map['title'] = Variable<String>(title);
    map['content'] = Variable<String>(content);
    map['summary'] = Variable<String>(summary);
    map['fingerprint'] = Variable<String>(fingerprint);
    map['deleted_at'] = Variable<DateTime>(deletedAt);
    return map;
  }

  DeletedChapterSourcesCompanion toCompanion(bool nullToAbsent) {
    return DeletedChapterSourcesCompanion(
      id: Value(id),
      novelId: Value(novelId),
      revision: Value(revision),
      title: Value(title),
      content: Value(content),
      summary: Value(summary),
      fingerprint: Value(fingerprint),
      deletedAt: Value(deletedAt),
    );
  }

  factory DeletedChapterSource.fromJson(Map<String, dynamic> json,
      {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return DeletedChapterSource(
      id: serializer.fromJson<String>(json['id']),
      novelId: serializer.fromJson<String>(json['novelId']),
      revision: serializer.fromJson<int>(json['revision']),
      title: serializer.fromJson<String>(json['title']),
      content: serializer.fromJson<String>(json['content']),
      summary: serializer.fromJson<String>(json['summary']),
      fingerprint: serializer.fromJson<String>(json['fingerprint']),
      deletedAt: serializer.fromJson<DateTime>(json['deletedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'novelId': serializer.toJson<String>(novelId),
      'revision': serializer.toJson<int>(revision),
      'title': serializer.toJson<String>(title),
      'content': serializer.toJson<String>(content),
      'summary': serializer.toJson<String>(summary),
      'fingerprint': serializer.toJson<String>(fingerprint),
      'deletedAt': serializer.toJson<DateTime>(deletedAt),
    };
  }

  DeletedChapterSource copyWith(
          {String? id,
          String? novelId,
          int? revision,
          String? title,
          String? content,
          String? summary,
          String? fingerprint,
          DateTime? deletedAt}) =>
      DeletedChapterSource(
        id: id ?? this.id,
        novelId: novelId ?? this.novelId,
        revision: revision ?? this.revision,
        title: title ?? this.title,
        content: content ?? this.content,
        summary: summary ?? this.summary,
        fingerprint: fingerprint ?? this.fingerprint,
        deletedAt: deletedAt ?? this.deletedAt,
      );
  DeletedChapterSource copyWithCompanion(DeletedChapterSourcesCompanion data) {
    return DeletedChapterSource(
      id: data.id.present ? data.id.value : this.id,
      novelId: data.novelId.present ? data.novelId.value : this.novelId,
      revision: data.revision.present ? data.revision.value : this.revision,
      title: data.title.present ? data.title.value : this.title,
      content: data.content.present ? data.content.value : this.content,
      summary: data.summary.present ? data.summary.value : this.summary,
      fingerprint:
          data.fingerprint.present ? data.fingerprint.value : this.fingerprint,
      deletedAt: data.deletedAt.present ? data.deletedAt.value : this.deletedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('DeletedChapterSource(')
          ..write('id: $id, ')
          ..write('novelId: $novelId, ')
          ..write('revision: $revision, ')
          ..write('title: $title, ')
          ..write('content: $content, ')
          ..write('summary: $summary, ')
          ..write('fingerprint: $fingerprint, ')
          ..write('deletedAt: $deletedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
      id, novelId, revision, title, content, summary, fingerprint, deletedAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is DeletedChapterSource &&
          other.id == this.id &&
          other.novelId == this.novelId &&
          other.revision == this.revision &&
          other.title == this.title &&
          other.content == this.content &&
          other.summary == this.summary &&
          other.fingerprint == this.fingerprint &&
          other.deletedAt == this.deletedAt);
}

class DeletedChapterSourcesCompanion
    extends UpdateCompanion<DeletedChapterSource> {
  final Value<String> id;
  final Value<String> novelId;
  final Value<int> revision;
  final Value<String> title;
  final Value<String> content;
  final Value<String> summary;
  final Value<String> fingerprint;
  final Value<DateTime> deletedAt;
  final Value<int> rowid;
  const DeletedChapterSourcesCompanion({
    this.id = const Value.absent(),
    this.novelId = const Value.absent(),
    this.revision = const Value.absent(),
    this.title = const Value.absent(),
    this.content = const Value.absent(),
    this.summary = const Value.absent(),
    this.fingerprint = const Value.absent(),
    this.deletedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  DeletedChapterSourcesCompanion.insert({
    required String id,
    required String novelId,
    required int revision,
    required String title,
    required String content,
    required String summary,
    required String fingerprint,
    required DateTime deletedAt,
    this.rowid = const Value.absent(),
  })  : id = Value(id),
        novelId = Value(novelId),
        revision = Value(revision),
        title = Value(title),
        content = Value(content),
        summary = Value(summary),
        fingerprint = Value(fingerprint),
        deletedAt = Value(deletedAt);
  static Insertable<DeletedChapterSource> custom({
    Expression<String>? id,
    Expression<String>? novelId,
    Expression<int>? revision,
    Expression<String>? title,
    Expression<String>? content,
    Expression<String>? summary,
    Expression<String>? fingerprint,
    Expression<DateTime>? deletedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (novelId != null) 'novel_id': novelId,
      if (revision != null) 'revision': revision,
      if (title != null) 'title': title,
      if (content != null) 'content': content,
      if (summary != null) 'summary': summary,
      if (fingerprint != null) 'fingerprint': fingerprint,
      if (deletedAt != null) 'deleted_at': deletedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  DeletedChapterSourcesCompanion copyWith(
      {Value<String>? id,
      Value<String>? novelId,
      Value<int>? revision,
      Value<String>? title,
      Value<String>? content,
      Value<String>? summary,
      Value<String>? fingerprint,
      Value<DateTime>? deletedAt,
      Value<int>? rowid}) {
    return DeletedChapterSourcesCompanion(
      id: id ?? this.id,
      novelId: novelId ?? this.novelId,
      revision: revision ?? this.revision,
      title: title ?? this.title,
      content: content ?? this.content,
      summary: summary ?? this.summary,
      fingerprint: fingerprint ?? this.fingerprint,
      deletedAt: deletedAt ?? this.deletedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (novelId.present) {
      map['novel_id'] = Variable<String>(novelId.value);
    }
    if (revision.present) {
      map['revision'] = Variable<int>(revision.value);
    }
    if (title.present) {
      map['title'] = Variable<String>(title.value);
    }
    if (content.present) {
      map['content'] = Variable<String>(content.value);
    }
    if (summary.present) {
      map['summary'] = Variable<String>(summary.value);
    }
    if (fingerprint.present) {
      map['fingerprint'] = Variable<String>(fingerprint.value);
    }
    if (deletedAt.present) {
      map['deleted_at'] = Variable<DateTime>(deletedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('DeletedChapterSourcesCompanion(')
          ..write('id: $id, ')
          ..write('novelId: $novelId, ')
          ..write('revision: $revision, ')
          ..write('title: $title, ')
          ..write('content: $content, ')
          ..write('summary: $summary, ')
          ..write('fingerprint: $fingerprint, ')
          ..write('deletedAt: $deletedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $WritingDraftsTable extends WritingDrafts
    with TableInfo<$WritingDraftsTable, WritingDraft> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $WritingDraftsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
      'id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _novelIdMeta =
      const VerificationMeta('novelId');
  @override
  late final GeneratedColumn<String> novelId = GeneratedColumn<String>(
      'novel_id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _chapterIdMeta =
      const VerificationMeta('chapterId');
  @override
  late final GeneratedColumn<String> chapterId = GeneratedColumn<String>(
      'chapter_id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _versionMeta =
      const VerificationMeta('version');
  @override
  late final GeneratedColumn<int> version = GeneratedColumn<int>(
      'version', aliasedName, false,
      type: DriftSqlType.int, requiredDuringInsert: true);
  static const VerificationMeta _baseRevisionMeta =
      const VerificationMeta('baseRevision');
  @override
  late final GeneratedColumn<int> baseRevision = GeneratedColumn<int>(
      'base_revision', aliasedName, false,
      type: DriftSqlType.int, requiredDuringInsert: true);
  static const VerificationMeta _titleMeta = const VerificationMeta('title');
  @override
  late final GeneratedColumn<String> title = GeneratedColumn<String>(
      'title', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _contentMeta =
      const VerificationMeta('content');
  @override
  late final GeneratedColumn<String> content = GeneratedColumn<String>(
      'content', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _committedRevisionMeta =
      const VerificationMeta('committedRevision');
  @override
  late final GeneratedColumn<int> committedRevision = GeneratedColumn<int>(
      'committed_revision', aliasedName, true,
      type: DriftSqlType.int, requiredDuringInsert: false);
  static const VerificationMeta _updatedAtMeta =
      const VerificationMeta('updatedAt');
  @override
  late final GeneratedColumn<DateTime> updatedAt = GeneratedColumn<DateTime>(
      'updated_at', aliasedName, false,
      type: DriftSqlType.dateTime,
      requiredDuringInsert: false,
      defaultValue: currentDateAndTime);
  @override
  List<GeneratedColumn> get $columns => [
        id,
        novelId,
        chapterId,
        version,
        baseRevision,
        title,
        content,
        committedRevision,
        updatedAt
      ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'writing_drafts';
  @override
  VerificationContext validateIntegrity(Insertable<WritingDraft> instance,
      {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('novel_id')) {
      context.handle(_novelIdMeta,
          novelId.isAcceptableOrUnknown(data['novel_id']!, _novelIdMeta));
    } else if (isInserting) {
      context.missing(_novelIdMeta);
    }
    if (data.containsKey('chapter_id')) {
      context.handle(_chapterIdMeta,
          chapterId.isAcceptableOrUnknown(data['chapter_id']!, _chapterIdMeta));
    } else if (isInserting) {
      context.missing(_chapterIdMeta);
    }
    if (data.containsKey('version')) {
      context.handle(_versionMeta,
          version.isAcceptableOrUnknown(data['version']!, _versionMeta));
    } else if (isInserting) {
      context.missing(_versionMeta);
    }
    if (data.containsKey('base_revision')) {
      context.handle(
          _baseRevisionMeta,
          baseRevision.isAcceptableOrUnknown(
              data['base_revision']!, _baseRevisionMeta));
    } else if (isInserting) {
      context.missing(_baseRevisionMeta);
    }
    if (data.containsKey('title')) {
      context.handle(
          _titleMeta, title.isAcceptableOrUnknown(data['title']!, _titleMeta));
    } else if (isInserting) {
      context.missing(_titleMeta);
    }
    if (data.containsKey('content')) {
      context.handle(_contentMeta,
          content.isAcceptableOrUnknown(data['content']!, _contentMeta));
    } else if (isInserting) {
      context.missing(_contentMeta);
    }
    if (data.containsKey('committed_revision')) {
      context.handle(
          _committedRevisionMeta,
          committedRevision.isAcceptableOrUnknown(
              data['committed_revision']!, _committedRevisionMeta));
    }
    if (data.containsKey('updated_at')) {
      context.handle(_updatedAtMeta,
          updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta));
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  WritingDraft map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return WritingDraft(
      id: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      novelId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}novel_id'])!,
      chapterId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}chapter_id'])!,
      version: attachedDatabase.typeMapping
          .read(DriftSqlType.int, data['${effectivePrefix}version'])!,
      baseRevision: attachedDatabase.typeMapping
          .read(DriftSqlType.int, data['${effectivePrefix}base_revision'])!,
      title: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}title'])!,
      content: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}content'])!,
      committedRevision: attachedDatabase.typeMapping
          .read(DriftSqlType.int, data['${effectivePrefix}committed_revision']),
      updatedAt: attachedDatabase.typeMapping
          .read(DriftSqlType.dateTime, data['${effectivePrefix}updated_at'])!,
    );
  }

  @override
  $WritingDraftsTable createAlias(String alias) {
    return $WritingDraftsTable(attachedDatabase, alias);
  }
}

class WritingDraft extends DataClass implements Insertable<WritingDraft> {
  final String id;
  final String novelId;
  final String chapterId;
  final int version;
  final int baseRevision;
  final String title;
  final String content;
  final int? committedRevision;
  final DateTime updatedAt;
  const WritingDraft(
      {required this.id,
      required this.novelId,
      required this.chapterId,
      required this.version,
      required this.baseRevision,
      required this.title,
      required this.content,
      this.committedRevision,
      required this.updatedAt});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['novel_id'] = Variable<String>(novelId);
    map['chapter_id'] = Variable<String>(chapterId);
    map['version'] = Variable<int>(version);
    map['base_revision'] = Variable<int>(baseRevision);
    map['title'] = Variable<String>(title);
    map['content'] = Variable<String>(content);
    if (!nullToAbsent || committedRevision != null) {
      map['committed_revision'] = Variable<int>(committedRevision);
    }
    map['updated_at'] = Variable<DateTime>(updatedAt);
    return map;
  }

  WritingDraftsCompanion toCompanion(bool nullToAbsent) {
    return WritingDraftsCompanion(
      id: Value(id),
      novelId: Value(novelId),
      chapterId: Value(chapterId),
      version: Value(version),
      baseRevision: Value(baseRevision),
      title: Value(title),
      content: Value(content),
      committedRevision: committedRevision == null && nullToAbsent
          ? const Value.absent()
          : Value(committedRevision),
      updatedAt: Value(updatedAt),
    );
  }

  factory WritingDraft.fromJson(Map<String, dynamic> json,
      {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return WritingDraft(
      id: serializer.fromJson<String>(json['id']),
      novelId: serializer.fromJson<String>(json['novelId']),
      chapterId: serializer.fromJson<String>(json['chapterId']),
      version: serializer.fromJson<int>(json['version']),
      baseRevision: serializer.fromJson<int>(json['baseRevision']),
      title: serializer.fromJson<String>(json['title']),
      content: serializer.fromJson<String>(json['content']),
      committedRevision: serializer.fromJson<int?>(json['committedRevision']),
      updatedAt: serializer.fromJson<DateTime>(json['updatedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'novelId': serializer.toJson<String>(novelId),
      'chapterId': serializer.toJson<String>(chapterId),
      'version': serializer.toJson<int>(version),
      'baseRevision': serializer.toJson<int>(baseRevision),
      'title': serializer.toJson<String>(title),
      'content': serializer.toJson<String>(content),
      'committedRevision': serializer.toJson<int?>(committedRevision),
      'updatedAt': serializer.toJson<DateTime>(updatedAt),
    };
  }

  WritingDraft copyWith(
          {String? id,
          String? novelId,
          String? chapterId,
          int? version,
          int? baseRevision,
          String? title,
          String? content,
          Value<int?> committedRevision = const Value.absent(),
          DateTime? updatedAt}) =>
      WritingDraft(
        id: id ?? this.id,
        novelId: novelId ?? this.novelId,
        chapterId: chapterId ?? this.chapterId,
        version: version ?? this.version,
        baseRevision: baseRevision ?? this.baseRevision,
        title: title ?? this.title,
        content: content ?? this.content,
        committedRevision: committedRevision.present
            ? committedRevision.value
            : this.committedRevision,
        updatedAt: updatedAt ?? this.updatedAt,
      );
  WritingDraft copyWithCompanion(WritingDraftsCompanion data) {
    return WritingDraft(
      id: data.id.present ? data.id.value : this.id,
      novelId: data.novelId.present ? data.novelId.value : this.novelId,
      chapterId: data.chapterId.present ? data.chapterId.value : this.chapterId,
      version: data.version.present ? data.version.value : this.version,
      baseRevision: data.baseRevision.present
          ? data.baseRevision.value
          : this.baseRevision,
      title: data.title.present ? data.title.value : this.title,
      content: data.content.present ? data.content.value : this.content,
      committedRevision: data.committedRevision.present
          ? data.committedRevision.value
          : this.committedRevision,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('WritingDraft(')
          ..write('id: $id, ')
          ..write('novelId: $novelId, ')
          ..write('chapterId: $chapterId, ')
          ..write('version: $version, ')
          ..write('baseRevision: $baseRevision, ')
          ..write('title: $title, ')
          ..write('content: $content, ')
          ..write('committedRevision: $committedRevision, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, novelId, chapterId, version, baseRevision,
      title, content, committedRevision, updatedAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is WritingDraft &&
          other.id == this.id &&
          other.novelId == this.novelId &&
          other.chapterId == this.chapterId &&
          other.version == this.version &&
          other.baseRevision == this.baseRevision &&
          other.title == this.title &&
          other.content == this.content &&
          other.committedRevision == this.committedRevision &&
          other.updatedAt == this.updatedAt);
}

class WritingDraftsCompanion extends UpdateCompanion<WritingDraft> {
  final Value<String> id;
  final Value<String> novelId;
  final Value<String> chapterId;
  final Value<int> version;
  final Value<int> baseRevision;
  final Value<String> title;
  final Value<String> content;
  final Value<int?> committedRevision;
  final Value<DateTime> updatedAt;
  final Value<int> rowid;
  const WritingDraftsCompanion({
    this.id = const Value.absent(),
    this.novelId = const Value.absent(),
    this.chapterId = const Value.absent(),
    this.version = const Value.absent(),
    this.baseRevision = const Value.absent(),
    this.title = const Value.absent(),
    this.content = const Value.absent(),
    this.committedRevision = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  WritingDraftsCompanion.insert({
    required String id,
    required String novelId,
    required String chapterId,
    required int version,
    required int baseRevision,
    required String title,
    required String content,
    this.committedRevision = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  })  : id = Value(id),
        novelId = Value(novelId),
        chapterId = Value(chapterId),
        version = Value(version),
        baseRevision = Value(baseRevision),
        title = Value(title),
        content = Value(content);
  static Insertable<WritingDraft> custom({
    Expression<String>? id,
    Expression<String>? novelId,
    Expression<String>? chapterId,
    Expression<int>? version,
    Expression<int>? baseRevision,
    Expression<String>? title,
    Expression<String>? content,
    Expression<int>? committedRevision,
    Expression<DateTime>? updatedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (novelId != null) 'novel_id': novelId,
      if (chapterId != null) 'chapter_id': chapterId,
      if (version != null) 'version': version,
      if (baseRevision != null) 'base_revision': baseRevision,
      if (title != null) 'title': title,
      if (content != null) 'content': content,
      if (committedRevision != null) 'committed_revision': committedRevision,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  WritingDraftsCompanion copyWith(
      {Value<String>? id,
      Value<String>? novelId,
      Value<String>? chapterId,
      Value<int>? version,
      Value<int>? baseRevision,
      Value<String>? title,
      Value<String>? content,
      Value<int?>? committedRevision,
      Value<DateTime>? updatedAt,
      Value<int>? rowid}) {
    return WritingDraftsCompanion(
      id: id ?? this.id,
      novelId: novelId ?? this.novelId,
      chapterId: chapterId ?? this.chapterId,
      version: version ?? this.version,
      baseRevision: baseRevision ?? this.baseRevision,
      title: title ?? this.title,
      content: content ?? this.content,
      committedRevision: committedRevision ?? this.committedRevision,
      updatedAt: updatedAt ?? this.updatedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (novelId.present) {
      map['novel_id'] = Variable<String>(novelId.value);
    }
    if (chapterId.present) {
      map['chapter_id'] = Variable<String>(chapterId.value);
    }
    if (version.present) {
      map['version'] = Variable<int>(version.value);
    }
    if (baseRevision.present) {
      map['base_revision'] = Variable<int>(baseRevision.value);
    }
    if (title.present) {
      map['title'] = Variable<String>(title.value);
    }
    if (content.present) {
      map['content'] = Variable<String>(content.value);
    }
    if (committedRevision.present) {
      map['committed_revision'] = Variable<int>(committedRevision.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<DateTime>(updatedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('WritingDraftsCompanion(')
          ..write('id: $id, ')
          ..write('novelId: $novelId, ')
          ..write('chapterId: $chapterId, ')
          ..write('version: $version, ')
          ..write('baseRevision: $baseRevision, ')
          ..write('title: $title, ')
          ..write('content: $content, ')
          ..write('committedRevision: $committedRevision, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $WritingWorkspacesTable extends WritingWorkspaces
    with TableInfo<$WritingWorkspacesTable, WritingWorkspace> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $WritingWorkspacesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _novelIdMeta =
      const VerificationMeta('novelId');
  @override
  late final GeneratedColumn<String> novelId = GeneratedColumn<String>(
      'novel_id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _chapterIdMeta =
      const VerificationMeta('chapterId');
  @override
  late final GeneratedColumn<String> chapterId = GeneratedColumn<String>(
      'chapter_id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _updatedAtMeta =
      const VerificationMeta('updatedAt');
  @override
  late final GeneratedColumn<DateTime> updatedAt = GeneratedColumn<DateTime>(
      'updated_at', aliasedName, false,
      type: DriftSqlType.dateTime,
      requiredDuringInsert: false,
      defaultValue: currentDateAndTime);
  @override
  List<GeneratedColumn> get $columns => [novelId, chapterId, updatedAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'writing_workspaces';
  @override
  VerificationContext validateIntegrity(Insertable<WritingWorkspace> instance,
      {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('novel_id')) {
      context.handle(_novelIdMeta,
          novelId.isAcceptableOrUnknown(data['novel_id']!, _novelIdMeta));
    } else if (isInserting) {
      context.missing(_novelIdMeta);
    }
    if (data.containsKey('chapter_id')) {
      context.handle(_chapterIdMeta,
          chapterId.isAcceptableOrUnknown(data['chapter_id']!, _chapterIdMeta));
    } else if (isInserting) {
      context.missing(_chapterIdMeta);
    }
    if (data.containsKey('updated_at')) {
      context.handle(_updatedAtMeta,
          updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta));
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {novelId};
  @override
  WritingWorkspace map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return WritingWorkspace(
      novelId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}novel_id'])!,
      chapterId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}chapter_id'])!,
      updatedAt: attachedDatabase.typeMapping
          .read(DriftSqlType.dateTime, data['${effectivePrefix}updated_at'])!,
    );
  }

  @override
  $WritingWorkspacesTable createAlias(String alias) {
    return $WritingWorkspacesTable(attachedDatabase, alias);
  }
}

class WritingWorkspace extends DataClass
    implements Insertable<WritingWorkspace> {
  final String novelId;
  final String chapterId;
  final DateTime updatedAt;
  const WritingWorkspace(
      {required this.novelId,
      required this.chapterId,
      required this.updatedAt});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['novel_id'] = Variable<String>(novelId);
    map['chapter_id'] = Variable<String>(chapterId);
    map['updated_at'] = Variable<DateTime>(updatedAt);
    return map;
  }

  WritingWorkspacesCompanion toCompanion(bool nullToAbsent) {
    return WritingWorkspacesCompanion(
      novelId: Value(novelId),
      chapterId: Value(chapterId),
      updatedAt: Value(updatedAt),
    );
  }

  factory WritingWorkspace.fromJson(Map<String, dynamic> json,
      {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return WritingWorkspace(
      novelId: serializer.fromJson<String>(json['novelId']),
      chapterId: serializer.fromJson<String>(json['chapterId']),
      updatedAt: serializer.fromJson<DateTime>(json['updatedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'novelId': serializer.toJson<String>(novelId),
      'chapterId': serializer.toJson<String>(chapterId),
      'updatedAt': serializer.toJson<DateTime>(updatedAt),
    };
  }

  WritingWorkspace copyWith(
          {String? novelId, String? chapterId, DateTime? updatedAt}) =>
      WritingWorkspace(
        novelId: novelId ?? this.novelId,
        chapterId: chapterId ?? this.chapterId,
        updatedAt: updatedAt ?? this.updatedAt,
      );
  WritingWorkspace copyWithCompanion(WritingWorkspacesCompanion data) {
    return WritingWorkspace(
      novelId: data.novelId.present ? data.novelId.value : this.novelId,
      chapterId: data.chapterId.present ? data.chapterId.value : this.chapterId,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('WritingWorkspace(')
          ..write('novelId: $novelId, ')
          ..write('chapterId: $chapterId, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(novelId, chapterId, updatedAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is WritingWorkspace &&
          other.novelId == this.novelId &&
          other.chapterId == this.chapterId &&
          other.updatedAt == this.updatedAt);
}

class WritingWorkspacesCompanion extends UpdateCompanion<WritingWorkspace> {
  final Value<String> novelId;
  final Value<String> chapterId;
  final Value<DateTime> updatedAt;
  final Value<int> rowid;
  const WritingWorkspacesCompanion({
    this.novelId = const Value.absent(),
    this.chapterId = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  WritingWorkspacesCompanion.insert({
    required String novelId,
    required String chapterId,
    this.updatedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  })  : novelId = Value(novelId),
        chapterId = Value(chapterId);
  static Insertable<WritingWorkspace> custom({
    Expression<String>? novelId,
    Expression<String>? chapterId,
    Expression<DateTime>? updatedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (novelId != null) 'novel_id': novelId,
      if (chapterId != null) 'chapter_id': chapterId,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  WritingWorkspacesCompanion copyWith(
      {Value<String>? novelId,
      Value<String>? chapterId,
      Value<DateTime>? updatedAt,
      Value<int>? rowid}) {
    return WritingWorkspacesCompanion(
      novelId: novelId ?? this.novelId,
      chapterId: chapterId ?? this.chapterId,
      updatedAt: updatedAt ?? this.updatedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (novelId.present) {
      map['novel_id'] = Variable<String>(novelId.value);
    }
    if (chapterId.present) {
      map['chapter_id'] = Variable<String>(chapterId.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<DateTime>(updatedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('WritingWorkspacesCompanion(')
          ..write('novelId: $novelId, ')
          ..write('chapterId: $chapterId, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $WritingCardSourcesTable extends WritingCardSources
    with TableInfo<$WritingCardSourcesTable, WritingCardSource> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $WritingCardSourcesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _cardIdMeta = const VerificationMeta('cardId');
  @override
  late final GeneratedColumn<String> cardId = GeneratedColumn<String>(
      'card_id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _novelIdMeta =
      const VerificationMeta('novelId');
  @override
  late final GeneratedColumn<String> novelId = GeneratedColumn<String>(
      'novel_id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _sourceCardIdMeta =
      const VerificationMeta('sourceCardId');
  @override
  late final GeneratedColumn<String> sourceCardId = GeneratedColumn<String>(
      'source_card_id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _sourceRevisionIdMeta =
      const VerificationMeta('sourceRevisionId');
  @override
  late final GeneratedColumn<String> sourceRevisionId = GeneratedColumn<String>(
      'source_revision_id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  @override
  List<GeneratedColumn> get $columns =>
      [cardId, novelId, sourceCardId, sourceRevisionId];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'writing_card_sources';
  @override
  VerificationContext validateIntegrity(Insertable<WritingCardSource> instance,
      {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('card_id')) {
      context.handle(_cardIdMeta,
          cardId.isAcceptableOrUnknown(data['card_id']!, _cardIdMeta));
    } else if (isInserting) {
      context.missing(_cardIdMeta);
    }
    if (data.containsKey('novel_id')) {
      context.handle(_novelIdMeta,
          novelId.isAcceptableOrUnknown(data['novel_id']!, _novelIdMeta));
    } else if (isInserting) {
      context.missing(_novelIdMeta);
    }
    if (data.containsKey('source_card_id')) {
      context.handle(
          _sourceCardIdMeta,
          sourceCardId.isAcceptableOrUnknown(
              data['source_card_id']!, _sourceCardIdMeta));
    } else if (isInserting) {
      context.missing(_sourceCardIdMeta);
    }
    if (data.containsKey('source_revision_id')) {
      context.handle(
          _sourceRevisionIdMeta,
          sourceRevisionId.isAcceptableOrUnknown(
              data['source_revision_id']!, _sourceRevisionIdMeta));
    } else if (isInserting) {
      context.missing(_sourceRevisionIdMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {cardId};
  @override
  WritingCardSource map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return WritingCardSource(
      cardId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}card_id'])!,
      novelId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}novel_id'])!,
      sourceCardId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}source_card_id'])!,
      sourceRevisionId: attachedDatabase.typeMapping.read(
          DriftSqlType.string, data['${effectivePrefix}source_revision_id'])!,
    );
  }

  @override
  $WritingCardSourcesTable createAlias(String alias) {
    return $WritingCardSourcesTable(attachedDatabase, alias);
  }
}

class WritingCardSource extends DataClass
    implements Insertable<WritingCardSource> {
  final String cardId;
  final String novelId;
  final String sourceCardId;
  final String sourceRevisionId;
  const WritingCardSource(
      {required this.cardId,
      required this.novelId,
      required this.sourceCardId,
      required this.sourceRevisionId});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['card_id'] = Variable<String>(cardId);
    map['novel_id'] = Variable<String>(novelId);
    map['source_card_id'] = Variable<String>(sourceCardId);
    map['source_revision_id'] = Variable<String>(sourceRevisionId);
    return map;
  }

  WritingCardSourcesCompanion toCompanion(bool nullToAbsent) {
    return WritingCardSourcesCompanion(
      cardId: Value(cardId),
      novelId: Value(novelId),
      sourceCardId: Value(sourceCardId),
      sourceRevisionId: Value(sourceRevisionId),
    );
  }

  factory WritingCardSource.fromJson(Map<String, dynamic> json,
      {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return WritingCardSource(
      cardId: serializer.fromJson<String>(json['cardId']),
      novelId: serializer.fromJson<String>(json['novelId']),
      sourceCardId: serializer.fromJson<String>(json['sourceCardId']),
      sourceRevisionId: serializer.fromJson<String>(json['sourceRevisionId']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'cardId': serializer.toJson<String>(cardId),
      'novelId': serializer.toJson<String>(novelId),
      'sourceCardId': serializer.toJson<String>(sourceCardId),
      'sourceRevisionId': serializer.toJson<String>(sourceRevisionId),
    };
  }

  WritingCardSource copyWith(
          {String? cardId,
          String? novelId,
          String? sourceCardId,
          String? sourceRevisionId}) =>
      WritingCardSource(
        cardId: cardId ?? this.cardId,
        novelId: novelId ?? this.novelId,
        sourceCardId: sourceCardId ?? this.sourceCardId,
        sourceRevisionId: sourceRevisionId ?? this.sourceRevisionId,
      );
  WritingCardSource copyWithCompanion(WritingCardSourcesCompanion data) {
    return WritingCardSource(
      cardId: data.cardId.present ? data.cardId.value : this.cardId,
      novelId: data.novelId.present ? data.novelId.value : this.novelId,
      sourceCardId: data.sourceCardId.present
          ? data.sourceCardId.value
          : this.sourceCardId,
      sourceRevisionId: data.sourceRevisionId.present
          ? data.sourceRevisionId.value
          : this.sourceRevisionId,
    );
  }

  @override
  String toString() {
    return (StringBuffer('WritingCardSource(')
          ..write('cardId: $cardId, ')
          ..write('novelId: $novelId, ')
          ..write('sourceCardId: $sourceCardId, ')
          ..write('sourceRevisionId: $sourceRevisionId')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(cardId, novelId, sourceCardId, sourceRevisionId);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is WritingCardSource &&
          other.cardId == this.cardId &&
          other.novelId == this.novelId &&
          other.sourceCardId == this.sourceCardId &&
          other.sourceRevisionId == this.sourceRevisionId);
}

class WritingCardSourcesCompanion extends UpdateCompanion<WritingCardSource> {
  final Value<String> cardId;
  final Value<String> novelId;
  final Value<String> sourceCardId;
  final Value<String> sourceRevisionId;
  final Value<int> rowid;
  const WritingCardSourcesCompanion({
    this.cardId = const Value.absent(),
    this.novelId = const Value.absent(),
    this.sourceCardId = const Value.absent(),
    this.sourceRevisionId = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  WritingCardSourcesCompanion.insert({
    required String cardId,
    required String novelId,
    required String sourceCardId,
    required String sourceRevisionId,
    this.rowid = const Value.absent(),
  })  : cardId = Value(cardId),
        novelId = Value(novelId),
        sourceCardId = Value(sourceCardId),
        sourceRevisionId = Value(sourceRevisionId);
  static Insertable<WritingCardSource> custom({
    Expression<String>? cardId,
    Expression<String>? novelId,
    Expression<String>? sourceCardId,
    Expression<String>? sourceRevisionId,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (cardId != null) 'card_id': cardId,
      if (novelId != null) 'novel_id': novelId,
      if (sourceCardId != null) 'source_card_id': sourceCardId,
      if (sourceRevisionId != null) 'source_revision_id': sourceRevisionId,
      if (rowid != null) 'rowid': rowid,
    });
  }

  WritingCardSourcesCompanion copyWith(
      {Value<String>? cardId,
      Value<String>? novelId,
      Value<String>? sourceCardId,
      Value<String>? sourceRevisionId,
      Value<int>? rowid}) {
    return WritingCardSourcesCompanion(
      cardId: cardId ?? this.cardId,
      novelId: novelId ?? this.novelId,
      sourceCardId: sourceCardId ?? this.sourceCardId,
      sourceRevisionId: sourceRevisionId ?? this.sourceRevisionId,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (cardId.present) {
      map['card_id'] = Variable<String>(cardId.value);
    }
    if (novelId.present) {
      map['novel_id'] = Variable<String>(novelId.value);
    }
    if (sourceCardId.present) {
      map['source_card_id'] = Variable<String>(sourceCardId.value);
    }
    if (sourceRevisionId.present) {
      map['source_revision_id'] = Variable<String>(sourceRevisionId.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('WritingCardSourcesCompanion(')
          ..write('cardId: $cardId, ')
          ..write('novelId: $novelId, ')
          ..write('sourceCardId: $sourceCardId, ')
          ..write('sourceRevisionId: $sourceRevisionId, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $WritingAgentSessionsTable extends WritingAgentSessions
    with TableInfo<$WritingAgentSessionsTable, WritingAgentSession> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $WritingAgentSessionsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
      'id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _novelIdMeta =
      const VerificationMeta('novelId');
  @override
  late final GeneratedColumn<String> novelId = GeneratedColumn<String>(
      'novel_id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _creationNameMeta =
      const VerificationMeta('creationName');
  @override
  late final GeneratedColumn<String> creationName = GeneratedColumn<String>(
      'creation_name', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
      'name', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _taskDraftMeta =
      const VerificationMeta('taskDraft');
  @override
  late final GeneratedColumn<String> taskDraft = GeneratedColumn<String>(
      'task_draft', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _selectionMeta =
      const VerificationMeta('selection');
  @override
  late final GeneratedColumn<String> selection = GeneratedColumn<String>(
      'selection', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _versionMeta =
      const VerificationMeta('version');
  @override
  late final GeneratedColumn<int> version = GeneratedColumn<int>(
      'version', aliasedName, false,
      type: DriftSqlType.int, requiredDuringInsert: true);
  static const VerificationMeta _createdAtMeta =
      const VerificationMeta('createdAt');
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
      'created_at', aliasedName, false,
      type: DriftSqlType.dateTime, requiredDuringInsert: true);
  static const VerificationMeta _updatedAtMeta =
      const VerificationMeta('updatedAt');
  @override
  late final GeneratedColumn<DateTime> updatedAt = GeneratedColumn<DateTime>(
      'updated_at', aliasedName, false,
      type: DriftSqlType.dateTime, requiredDuringInsert: true);
  @override
  List<GeneratedColumn> get $columns => [
        id,
        novelId,
        creationName,
        name,
        taskDraft,
        selection,
        version,
        createdAt,
        updatedAt
      ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'writing_agent_sessions';
  @override
  VerificationContext validateIntegrity(
      Insertable<WritingAgentSession> instance,
      {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('novel_id')) {
      context.handle(_novelIdMeta,
          novelId.isAcceptableOrUnknown(data['novel_id']!, _novelIdMeta));
    } else if (isInserting) {
      context.missing(_novelIdMeta);
    }
    if (data.containsKey('creation_name')) {
      context.handle(
          _creationNameMeta,
          creationName.isAcceptableOrUnknown(
              data['creation_name']!, _creationNameMeta));
    } else if (isInserting) {
      context.missing(_creationNameMeta);
    }
    if (data.containsKey('name')) {
      context.handle(
          _nameMeta, name.isAcceptableOrUnknown(data['name']!, _nameMeta));
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('task_draft')) {
      context.handle(_taskDraftMeta,
          taskDraft.isAcceptableOrUnknown(data['task_draft']!, _taskDraftMeta));
    } else if (isInserting) {
      context.missing(_taskDraftMeta);
    }
    if (data.containsKey('selection')) {
      context.handle(_selectionMeta,
          selection.isAcceptableOrUnknown(data['selection']!, _selectionMeta));
    } else if (isInserting) {
      context.missing(_selectionMeta);
    }
    if (data.containsKey('version')) {
      context.handle(_versionMeta,
          version.isAcceptableOrUnknown(data['version']!, _versionMeta));
    } else if (isInserting) {
      context.missing(_versionMeta);
    }
    if (data.containsKey('created_at')) {
      context.handle(_createdAtMeta,
          createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta));
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    if (data.containsKey('updated_at')) {
      context.handle(_updatedAtMeta,
          updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta));
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  WritingAgentSession map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return WritingAgentSession(
      id: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      novelId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}novel_id'])!,
      creationName: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}creation_name'])!,
      name: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}name'])!,
      taskDraft: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}task_draft'])!,
      selection: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}selection'])!,
      version: attachedDatabase.typeMapping
          .read(DriftSqlType.int, data['${effectivePrefix}version'])!,
      createdAt: attachedDatabase.typeMapping
          .read(DriftSqlType.dateTime, data['${effectivePrefix}created_at'])!,
      updatedAt: attachedDatabase.typeMapping
          .read(DriftSqlType.dateTime, data['${effectivePrefix}updated_at'])!,
    );
  }

  @override
  $WritingAgentSessionsTable createAlias(String alias) {
    return $WritingAgentSessionsTable(attachedDatabase, alias);
  }
}

class WritingAgentSession extends DataClass
    implements Insertable<WritingAgentSession> {
  final String id;
  final String novelId;
  final String creationName;
  final String name;
  final String taskDraft;
  final String selection;
  final int version;
  final DateTime createdAt;
  final DateTime updatedAt;
  const WritingAgentSession(
      {required this.id,
      required this.novelId,
      required this.creationName,
      required this.name,
      required this.taskDraft,
      required this.selection,
      required this.version,
      required this.createdAt,
      required this.updatedAt});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['novel_id'] = Variable<String>(novelId);
    map['creation_name'] = Variable<String>(creationName);
    map['name'] = Variable<String>(name);
    map['task_draft'] = Variable<String>(taskDraft);
    map['selection'] = Variable<String>(selection);
    map['version'] = Variable<int>(version);
    map['created_at'] = Variable<DateTime>(createdAt);
    map['updated_at'] = Variable<DateTime>(updatedAt);
    return map;
  }

  WritingAgentSessionsCompanion toCompanion(bool nullToAbsent) {
    return WritingAgentSessionsCompanion(
      id: Value(id),
      novelId: Value(novelId),
      creationName: Value(creationName),
      name: Value(name),
      taskDraft: Value(taskDraft),
      selection: Value(selection),
      version: Value(version),
      createdAt: Value(createdAt),
      updatedAt: Value(updatedAt),
    );
  }

  factory WritingAgentSession.fromJson(Map<String, dynamic> json,
      {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return WritingAgentSession(
      id: serializer.fromJson<String>(json['id']),
      novelId: serializer.fromJson<String>(json['novelId']),
      creationName: serializer.fromJson<String>(json['creationName']),
      name: serializer.fromJson<String>(json['name']),
      taskDraft: serializer.fromJson<String>(json['taskDraft']),
      selection: serializer.fromJson<String>(json['selection']),
      version: serializer.fromJson<int>(json['version']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
      updatedAt: serializer.fromJson<DateTime>(json['updatedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'novelId': serializer.toJson<String>(novelId),
      'creationName': serializer.toJson<String>(creationName),
      'name': serializer.toJson<String>(name),
      'taskDraft': serializer.toJson<String>(taskDraft),
      'selection': serializer.toJson<String>(selection),
      'version': serializer.toJson<int>(version),
      'createdAt': serializer.toJson<DateTime>(createdAt),
      'updatedAt': serializer.toJson<DateTime>(updatedAt),
    };
  }

  WritingAgentSession copyWith(
          {String? id,
          String? novelId,
          String? creationName,
          String? name,
          String? taskDraft,
          String? selection,
          int? version,
          DateTime? createdAt,
          DateTime? updatedAt}) =>
      WritingAgentSession(
        id: id ?? this.id,
        novelId: novelId ?? this.novelId,
        creationName: creationName ?? this.creationName,
        name: name ?? this.name,
        taskDraft: taskDraft ?? this.taskDraft,
        selection: selection ?? this.selection,
        version: version ?? this.version,
        createdAt: createdAt ?? this.createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
      );
  WritingAgentSession copyWithCompanion(WritingAgentSessionsCompanion data) {
    return WritingAgentSession(
      id: data.id.present ? data.id.value : this.id,
      novelId: data.novelId.present ? data.novelId.value : this.novelId,
      creationName: data.creationName.present
          ? data.creationName.value
          : this.creationName,
      name: data.name.present ? data.name.value : this.name,
      taskDraft: data.taskDraft.present ? data.taskDraft.value : this.taskDraft,
      selection: data.selection.present ? data.selection.value : this.selection,
      version: data.version.present ? data.version.value : this.version,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('WritingAgentSession(')
          ..write('id: $id, ')
          ..write('novelId: $novelId, ')
          ..write('creationName: $creationName, ')
          ..write('name: $name, ')
          ..write('taskDraft: $taskDraft, ')
          ..write('selection: $selection, ')
          ..write('version: $version, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, novelId, creationName, name, taskDraft,
      selection, version, createdAt, updatedAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is WritingAgentSession &&
          other.id == this.id &&
          other.novelId == this.novelId &&
          other.creationName == this.creationName &&
          other.name == this.name &&
          other.taskDraft == this.taskDraft &&
          other.selection == this.selection &&
          other.version == this.version &&
          other.createdAt == this.createdAt &&
          other.updatedAt == this.updatedAt);
}

class WritingAgentSessionsCompanion
    extends UpdateCompanion<WritingAgentSession> {
  final Value<String> id;
  final Value<String> novelId;
  final Value<String> creationName;
  final Value<String> name;
  final Value<String> taskDraft;
  final Value<String> selection;
  final Value<int> version;
  final Value<DateTime> createdAt;
  final Value<DateTime> updatedAt;
  final Value<int> rowid;
  const WritingAgentSessionsCompanion({
    this.id = const Value.absent(),
    this.novelId = const Value.absent(),
    this.creationName = const Value.absent(),
    this.name = const Value.absent(),
    this.taskDraft = const Value.absent(),
    this.selection = const Value.absent(),
    this.version = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  WritingAgentSessionsCompanion.insert({
    required String id,
    required String novelId,
    required String creationName,
    required String name,
    required String taskDraft,
    required String selection,
    required int version,
    required DateTime createdAt,
    required DateTime updatedAt,
    this.rowid = const Value.absent(),
  })  : id = Value(id),
        novelId = Value(novelId),
        creationName = Value(creationName),
        name = Value(name),
        taskDraft = Value(taskDraft),
        selection = Value(selection),
        version = Value(version),
        createdAt = Value(createdAt),
        updatedAt = Value(updatedAt);
  static Insertable<WritingAgentSession> custom({
    Expression<String>? id,
    Expression<String>? novelId,
    Expression<String>? creationName,
    Expression<String>? name,
    Expression<String>? taskDraft,
    Expression<String>? selection,
    Expression<int>? version,
    Expression<DateTime>? createdAt,
    Expression<DateTime>? updatedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (novelId != null) 'novel_id': novelId,
      if (creationName != null) 'creation_name': creationName,
      if (name != null) 'name': name,
      if (taskDraft != null) 'task_draft': taskDraft,
      if (selection != null) 'selection': selection,
      if (version != null) 'version': version,
      if (createdAt != null) 'created_at': createdAt,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  WritingAgentSessionsCompanion copyWith(
      {Value<String>? id,
      Value<String>? novelId,
      Value<String>? creationName,
      Value<String>? name,
      Value<String>? taskDraft,
      Value<String>? selection,
      Value<int>? version,
      Value<DateTime>? createdAt,
      Value<DateTime>? updatedAt,
      Value<int>? rowid}) {
    return WritingAgentSessionsCompanion(
      id: id ?? this.id,
      novelId: novelId ?? this.novelId,
      creationName: creationName ?? this.creationName,
      name: name ?? this.name,
      taskDraft: taskDraft ?? this.taskDraft,
      selection: selection ?? this.selection,
      version: version ?? this.version,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (novelId.present) {
      map['novel_id'] = Variable<String>(novelId.value);
    }
    if (creationName.present) {
      map['creation_name'] = Variable<String>(creationName.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (taskDraft.present) {
      map['task_draft'] = Variable<String>(taskDraft.value);
    }
    if (selection.present) {
      map['selection'] = Variable<String>(selection.value);
    }
    if (version.present) {
      map['version'] = Variable<int>(version.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<DateTime>(updatedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('WritingAgentSessionsCompanion(')
          ..write('id: $id, ')
          ..write('novelId: $novelId, ')
          ..write('creationName: $creationName, ')
          ..write('name: $name, ')
          ..write('taskDraft: $taskDraft, ')
          ..write('selection: $selection, ')
          ..write('version: $version, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $WritingAgentMessagesTable extends WritingAgentMessages
    with TableInfo<$WritingAgentMessagesTable, WritingAgentMessage> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $WritingAgentMessagesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
      'id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _novelIdMeta =
      const VerificationMeta('novelId');
  @override
  late final GeneratedColumn<String> novelId = GeneratedColumn<String>(
      'novel_id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _sessionIdMeta =
      const VerificationMeta('sessionId');
  @override
  late final GeneratedColumn<String> sessionId = GeneratedColumn<String>(
      'session_id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _sequenceMeta =
      const VerificationMeta('sequence');
  @override
  late final GeneratedColumn<int> sequence = GeneratedColumn<int>(
      'sequence', aliasedName, false,
      type: DriftSqlType.int, requiredDuringInsert: true);
  static const VerificationMeta _roleMeta = const VerificationMeta('role');
  @override
  late final GeneratedColumn<String> role = GeneratedColumn<String>(
      'role', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _contentMeta =
      const VerificationMeta('content');
  @override
  late final GeneratedColumn<String> content = GeneratedColumn<String>(
      'content', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _createdAtMeta =
      const VerificationMeta('createdAt');
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
      'created_at', aliasedName, false,
      type: DriftSqlType.dateTime, requiredDuringInsert: true);
  @override
  List<GeneratedColumn> get $columns =>
      [id, novelId, sessionId, sequence, role, content, createdAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'writing_agent_messages';
  @override
  VerificationContext validateIntegrity(
      Insertable<WritingAgentMessage> instance,
      {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('novel_id')) {
      context.handle(_novelIdMeta,
          novelId.isAcceptableOrUnknown(data['novel_id']!, _novelIdMeta));
    } else if (isInserting) {
      context.missing(_novelIdMeta);
    }
    if (data.containsKey('session_id')) {
      context.handle(_sessionIdMeta,
          sessionId.isAcceptableOrUnknown(data['session_id']!, _sessionIdMeta));
    } else if (isInserting) {
      context.missing(_sessionIdMeta);
    }
    if (data.containsKey('sequence')) {
      context.handle(_sequenceMeta,
          sequence.isAcceptableOrUnknown(data['sequence']!, _sequenceMeta));
    } else if (isInserting) {
      context.missing(_sequenceMeta);
    }
    if (data.containsKey('role')) {
      context.handle(
          _roleMeta, role.isAcceptableOrUnknown(data['role']!, _roleMeta));
    } else if (isInserting) {
      context.missing(_roleMeta);
    }
    if (data.containsKey('content')) {
      context.handle(_contentMeta,
          content.isAcceptableOrUnknown(data['content']!, _contentMeta));
    } else if (isInserting) {
      context.missing(_contentMeta);
    }
    if (data.containsKey('created_at')) {
      context.handle(_createdAtMeta,
          createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta));
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  List<Set<GeneratedColumn>> get uniqueKeys => [
        {sessionId, sequence},
      ];
  @override
  WritingAgentMessage map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return WritingAgentMessage(
      id: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      novelId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}novel_id'])!,
      sessionId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}session_id'])!,
      sequence: attachedDatabase.typeMapping
          .read(DriftSqlType.int, data['${effectivePrefix}sequence'])!,
      role: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}role'])!,
      content: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}content'])!,
      createdAt: attachedDatabase.typeMapping
          .read(DriftSqlType.dateTime, data['${effectivePrefix}created_at'])!,
    );
  }

  @override
  $WritingAgentMessagesTable createAlias(String alias) {
    return $WritingAgentMessagesTable(attachedDatabase, alias);
  }
}

class WritingAgentMessage extends DataClass
    implements Insertable<WritingAgentMessage> {
  final String id;
  final String novelId;
  final String sessionId;
  final int sequence;
  final String role;
  final String content;
  final DateTime createdAt;
  const WritingAgentMessage(
      {required this.id,
      required this.novelId,
      required this.sessionId,
      required this.sequence,
      required this.role,
      required this.content,
      required this.createdAt});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['novel_id'] = Variable<String>(novelId);
    map['session_id'] = Variable<String>(sessionId);
    map['sequence'] = Variable<int>(sequence);
    map['role'] = Variable<String>(role);
    map['content'] = Variable<String>(content);
    map['created_at'] = Variable<DateTime>(createdAt);
    return map;
  }

  WritingAgentMessagesCompanion toCompanion(bool nullToAbsent) {
    return WritingAgentMessagesCompanion(
      id: Value(id),
      novelId: Value(novelId),
      sessionId: Value(sessionId),
      sequence: Value(sequence),
      role: Value(role),
      content: Value(content),
      createdAt: Value(createdAt),
    );
  }

  factory WritingAgentMessage.fromJson(Map<String, dynamic> json,
      {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return WritingAgentMessage(
      id: serializer.fromJson<String>(json['id']),
      novelId: serializer.fromJson<String>(json['novelId']),
      sessionId: serializer.fromJson<String>(json['sessionId']),
      sequence: serializer.fromJson<int>(json['sequence']),
      role: serializer.fromJson<String>(json['role']),
      content: serializer.fromJson<String>(json['content']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'novelId': serializer.toJson<String>(novelId),
      'sessionId': serializer.toJson<String>(sessionId),
      'sequence': serializer.toJson<int>(sequence),
      'role': serializer.toJson<String>(role),
      'content': serializer.toJson<String>(content),
      'createdAt': serializer.toJson<DateTime>(createdAt),
    };
  }

  WritingAgentMessage copyWith(
          {String? id,
          String? novelId,
          String? sessionId,
          int? sequence,
          String? role,
          String? content,
          DateTime? createdAt}) =>
      WritingAgentMessage(
        id: id ?? this.id,
        novelId: novelId ?? this.novelId,
        sessionId: sessionId ?? this.sessionId,
        sequence: sequence ?? this.sequence,
        role: role ?? this.role,
        content: content ?? this.content,
        createdAt: createdAt ?? this.createdAt,
      );
  WritingAgentMessage copyWithCompanion(WritingAgentMessagesCompanion data) {
    return WritingAgentMessage(
      id: data.id.present ? data.id.value : this.id,
      novelId: data.novelId.present ? data.novelId.value : this.novelId,
      sessionId: data.sessionId.present ? data.sessionId.value : this.sessionId,
      sequence: data.sequence.present ? data.sequence.value : this.sequence,
      role: data.role.present ? data.role.value : this.role,
      content: data.content.present ? data.content.value : this.content,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('WritingAgentMessage(')
          ..write('id: $id, ')
          ..write('novelId: $novelId, ')
          ..write('sessionId: $sessionId, ')
          ..write('sequence: $sequence, ')
          ..write('role: $role, ')
          ..write('content: $content, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(id, novelId, sessionId, sequence, role, content, createdAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is WritingAgentMessage &&
          other.id == this.id &&
          other.novelId == this.novelId &&
          other.sessionId == this.sessionId &&
          other.sequence == this.sequence &&
          other.role == this.role &&
          other.content == this.content &&
          other.createdAt == this.createdAt);
}

class WritingAgentMessagesCompanion
    extends UpdateCompanion<WritingAgentMessage> {
  final Value<String> id;
  final Value<String> novelId;
  final Value<String> sessionId;
  final Value<int> sequence;
  final Value<String> role;
  final Value<String> content;
  final Value<DateTime> createdAt;
  final Value<int> rowid;
  const WritingAgentMessagesCompanion({
    this.id = const Value.absent(),
    this.novelId = const Value.absent(),
    this.sessionId = const Value.absent(),
    this.sequence = const Value.absent(),
    this.role = const Value.absent(),
    this.content = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  WritingAgentMessagesCompanion.insert({
    required String id,
    required String novelId,
    required String sessionId,
    required int sequence,
    required String role,
    required String content,
    required DateTime createdAt,
    this.rowid = const Value.absent(),
  })  : id = Value(id),
        novelId = Value(novelId),
        sessionId = Value(sessionId),
        sequence = Value(sequence),
        role = Value(role),
        content = Value(content),
        createdAt = Value(createdAt);
  static Insertable<WritingAgentMessage> custom({
    Expression<String>? id,
    Expression<String>? novelId,
    Expression<String>? sessionId,
    Expression<int>? sequence,
    Expression<String>? role,
    Expression<String>? content,
    Expression<DateTime>? createdAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (novelId != null) 'novel_id': novelId,
      if (sessionId != null) 'session_id': sessionId,
      if (sequence != null) 'sequence': sequence,
      if (role != null) 'role': role,
      if (content != null) 'content': content,
      if (createdAt != null) 'created_at': createdAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  WritingAgentMessagesCompanion copyWith(
      {Value<String>? id,
      Value<String>? novelId,
      Value<String>? sessionId,
      Value<int>? sequence,
      Value<String>? role,
      Value<String>? content,
      Value<DateTime>? createdAt,
      Value<int>? rowid}) {
    return WritingAgentMessagesCompanion(
      id: id ?? this.id,
      novelId: novelId ?? this.novelId,
      sessionId: sessionId ?? this.sessionId,
      sequence: sequence ?? this.sequence,
      role: role ?? this.role,
      content: content ?? this.content,
      createdAt: createdAt ?? this.createdAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (novelId.present) {
      map['novel_id'] = Variable<String>(novelId.value);
    }
    if (sessionId.present) {
      map['session_id'] = Variable<String>(sessionId.value);
    }
    if (sequence.present) {
      map['sequence'] = Variable<int>(sequence.value);
    }
    if (role.present) {
      map['role'] = Variable<String>(role.value);
    }
    if (content.present) {
      map['content'] = Variable<String>(content.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('WritingAgentMessagesCompanion(')
          ..write('id: $id, ')
          ..write('novelId: $novelId, ')
          ..write('sessionId: $sessionId, ')
          ..write('sequence: $sequence, ')
          ..write('role: $role, ')
          ..write('content: $content, ')
          ..write('createdAt: $createdAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $WritingAgentRequestsTable extends WritingAgentRequests
    with TableInfo<$WritingAgentRequestsTable, WritingAgentRequest> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $WritingAgentRequestsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
      'id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _novelIdMeta =
      const VerificationMeta('novelId');
  @override
  late final GeneratedColumn<String> novelId = GeneratedColumn<String>(
      'novel_id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _sessionIdMeta =
      const VerificationMeta('sessionId');
  @override
  late final GeneratedColumn<String> sessionId = GeneratedColumn<String>(
      'session_id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _snapshotMeta =
      const VerificationMeta('snapshot');
  @override
  late final GeneratedColumn<String> snapshot = GeneratedColumn<String>(
      'snapshot', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _statusMeta = const VerificationMeta('status');
  @override
  late final GeneratedColumn<String> status = GeneratedColumn<String>(
      'status', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _responseMeta =
      const VerificationMeta('response');
  @override
  late final GeneratedColumn<String> response = GeneratedColumn<String>(
      'response', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _createdAtMeta =
      const VerificationMeta('createdAt');
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
      'created_at', aliasedName, false,
      type: DriftSqlType.dateTime, requiredDuringInsert: true);
  @override
  List<GeneratedColumn> get $columns =>
      [id, novelId, sessionId, snapshot, status, response, createdAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'writing_agent_requests';
  @override
  VerificationContext validateIntegrity(
      Insertable<WritingAgentRequest> instance,
      {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('novel_id')) {
      context.handle(_novelIdMeta,
          novelId.isAcceptableOrUnknown(data['novel_id']!, _novelIdMeta));
    } else if (isInserting) {
      context.missing(_novelIdMeta);
    }
    if (data.containsKey('session_id')) {
      context.handle(_sessionIdMeta,
          sessionId.isAcceptableOrUnknown(data['session_id']!, _sessionIdMeta));
    } else if (isInserting) {
      context.missing(_sessionIdMeta);
    }
    if (data.containsKey('snapshot')) {
      context.handle(_snapshotMeta,
          snapshot.isAcceptableOrUnknown(data['snapshot']!, _snapshotMeta));
    } else if (isInserting) {
      context.missing(_snapshotMeta);
    }
    if (data.containsKey('status')) {
      context.handle(_statusMeta,
          status.isAcceptableOrUnknown(data['status']!, _statusMeta));
    } else if (isInserting) {
      context.missing(_statusMeta);
    }
    if (data.containsKey('response')) {
      context.handle(_responseMeta,
          response.isAcceptableOrUnknown(data['response']!, _responseMeta));
    } else if (isInserting) {
      context.missing(_responseMeta);
    }
    if (data.containsKey('created_at')) {
      context.handle(_createdAtMeta,
          createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta));
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  WritingAgentRequest map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return WritingAgentRequest(
      id: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      novelId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}novel_id'])!,
      sessionId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}session_id'])!,
      snapshot: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}snapshot'])!,
      status: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}status'])!,
      response: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}response'])!,
      createdAt: attachedDatabase.typeMapping
          .read(DriftSqlType.dateTime, data['${effectivePrefix}created_at'])!,
    );
  }

  @override
  $WritingAgentRequestsTable createAlias(String alias) {
    return $WritingAgentRequestsTable(attachedDatabase, alias);
  }
}

class WritingAgentRequest extends DataClass
    implements Insertable<WritingAgentRequest> {
  final String id;
  final String novelId;
  final String sessionId;
  final String snapshot;
  final String status;
  final String response;
  final DateTime createdAt;
  const WritingAgentRequest(
      {required this.id,
      required this.novelId,
      required this.sessionId,
      required this.snapshot,
      required this.status,
      required this.response,
      required this.createdAt});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['novel_id'] = Variable<String>(novelId);
    map['session_id'] = Variable<String>(sessionId);
    map['snapshot'] = Variable<String>(snapshot);
    map['status'] = Variable<String>(status);
    map['response'] = Variable<String>(response);
    map['created_at'] = Variable<DateTime>(createdAt);
    return map;
  }

  WritingAgentRequestsCompanion toCompanion(bool nullToAbsent) {
    return WritingAgentRequestsCompanion(
      id: Value(id),
      novelId: Value(novelId),
      sessionId: Value(sessionId),
      snapshot: Value(snapshot),
      status: Value(status),
      response: Value(response),
      createdAt: Value(createdAt),
    );
  }

  factory WritingAgentRequest.fromJson(Map<String, dynamic> json,
      {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return WritingAgentRequest(
      id: serializer.fromJson<String>(json['id']),
      novelId: serializer.fromJson<String>(json['novelId']),
      sessionId: serializer.fromJson<String>(json['sessionId']),
      snapshot: serializer.fromJson<String>(json['snapshot']),
      status: serializer.fromJson<String>(json['status']),
      response: serializer.fromJson<String>(json['response']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'novelId': serializer.toJson<String>(novelId),
      'sessionId': serializer.toJson<String>(sessionId),
      'snapshot': serializer.toJson<String>(snapshot),
      'status': serializer.toJson<String>(status),
      'response': serializer.toJson<String>(response),
      'createdAt': serializer.toJson<DateTime>(createdAt),
    };
  }

  WritingAgentRequest copyWith(
          {String? id,
          String? novelId,
          String? sessionId,
          String? snapshot,
          String? status,
          String? response,
          DateTime? createdAt}) =>
      WritingAgentRequest(
        id: id ?? this.id,
        novelId: novelId ?? this.novelId,
        sessionId: sessionId ?? this.sessionId,
        snapshot: snapshot ?? this.snapshot,
        status: status ?? this.status,
        response: response ?? this.response,
        createdAt: createdAt ?? this.createdAt,
      );
  WritingAgentRequest copyWithCompanion(WritingAgentRequestsCompanion data) {
    return WritingAgentRequest(
      id: data.id.present ? data.id.value : this.id,
      novelId: data.novelId.present ? data.novelId.value : this.novelId,
      sessionId: data.sessionId.present ? data.sessionId.value : this.sessionId,
      snapshot: data.snapshot.present ? data.snapshot.value : this.snapshot,
      status: data.status.present ? data.status.value : this.status,
      response: data.response.present ? data.response.value : this.response,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('WritingAgentRequest(')
          ..write('id: $id, ')
          ..write('novelId: $novelId, ')
          ..write('sessionId: $sessionId, ')
          ..write('snapshot: $snapshot, ')
          ..write('status: $status, ')
          ..write('response: $response, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
      id, novelId, sessionId, snapshot, status, response, createdAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is WritingAgentRequest &&
          other.id == this.id &&
          other.novelId == this.novelId &&
          other.sessionId == this.sessionId &&
          other.snapshot == this.snapshot &&
          other.status == this.status &&
          other.response == this.response &&
          other.createdAt == this.createdAt);
}

class WritingAgentRequestsCompanion
    extends UpdateCompanion<WritingAgentRequest> {
  final Value<String> id;
  final Value<String> novelId;
  final Value<String> sessionId;
  final Value<String> snapshot;
  final Value<String> status;
  final Value<String> response;
  final Value<DateTime> createdAt;
  final Value<int> rowid;
  const WritingAgentRequestsCompanion({
    this.id = const Value.absent(),
    this.novelId = const Value.absent(),
    this.sessionId = const Value.absent(),
    this.snapshot = const Value.absent(),
    this.status = const Value.absent(),
    this.response = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  WritingAgentRequestsCompanion.insert({
    required String id,
    required String novelId,
    required String sessionId,
    required String snapshot,
    required String status,
    required String response,
    required DateTime createdAt,
    this.rowid = const Value.absent(),
  })  : id = Value(id),
        novelId = Value(novelId),
        sessionId = Value(sessionId),
        snapshot = Value(snapshot),
        status = Value(status),
        response = Value(response),
        createdAt = Value(createdAt);
  static Insertable<WritingAgentRequest> custom({
    Expression<String>? id,
    Expression<String>? novelId,
    Expression<String>? sessionId,
    Expression<String>? snapshot,
    Expression<String>? status,
    Expression<String>? response,
    Expression<DateTime>? createdAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (novelId != null) 'novel_id': novelId,
      if (sessionId != null) 'session_id': sessionId,
      if (snapshot != null) 'snapshot': snapshot,
      if (status != null) 'status': status,
      if (response != null) 'response': response,
      if (createdAt != null) 'created_at': createdAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  WritingAgentRequestsCompanion copyWith(
      {Value<String>? id,
      Value<String>? novelId,
      Value<String>? sessionId,
      Value<String>? snapshot,
      Value<String>? status,
      Value<String>? response,
      Value<DateTime>? createdAt,
      Value<int>? rowid}) {
    return WritingAgentRequestsCompanion(
      id: id ?? this.id,
      novelId: novelId ?? this.novelId,
      sessionId: sessionId ?? this.sessionId,
      snapshot: snapshot ?? this.snapshot,
      status: status ?? this.status,
      response: response ?? this.response,
      createdAt: createdAt ?? this.createdAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (novelId.present) {
      map['novel_id'] = Variable<String>(novelId.value);
    }
    if (sessionId.present) {
      map['session_id'] = Variable<String>(sessionId.value);
    }
    if (snapshot.present) {
      map['snapshot'] = Variable<String>(snapshot.value);
    }
    if (status.present) {
      map['status'] = Variable<String>(status.value);
    }
    if (response.present) {
      map['response'] = Variable<String>(response.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('WritingAgentRequestsCompanion(')
          ..write('id: $id, ')
          ..write('novelId: $novelId, ')
          ..write('sessionId: $sessionId, ')
          ..write('snapshot: $snapshot, ')
          ..write('status: $status, ')
          ..write('response: $response, ')
          ..write('createdAt: $createdAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $WritingAgentProposalsTable extends WritingAgentProposals
    with TableInfo<$WritingAgentProposalsTable, WritingAgentProposal> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $WritingAgentProposalsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
      'id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _novelIdMeta =
      const VerificationMeta('novelId');
  @override
  late final GeneratedColumn<String> novelId = GeneratedColumn<String>(
      'novel_id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _sessionIdMeta =
      const VerificationMeta('sessionId');
  @override
  late final GeneratedColumn<String> sessionId = GeneratedColumn<String>(
      'session_id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _requestIdMeta =
      const VerificationMeta('requestId');
  @override
  late final GeneratedColumn<String> requestId = GeneratedColumn<String>(
      'request_id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _payloadMeta =
      const VerificationMeta('payload');
  @override
  late final GeneratedColumn<String> payload = GeneratedColumn<String>(
      'payload', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _stateMeta = const VerificationMeta('state');
  @override
  late final GeneratedColumn<String> state = GeneratedColumn<String>(
      'state', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _receiptMeta =
      const VerificationMeta('receipt');
  @override
  late final GeneratedColumn<String> receipt = GeneratedColumn<String>(
      'receipt', aliasedName, true,
      type: DriftSqlType.string, requiredDuringInsert: false);
  @override
  List<GeneratedColumn> get $columns =>
      [id, novelId, sessionId, requestId, payload, state, receipt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'writing_agent_proposals';
  @override
  VerificationContext validateIntegrity(
      Insertable<WritingAgentProposal> instance,
      {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('novel_id')) {
      context.handle(_novelIdMeta,
          novelId.isAcceptableOrUnknown(data['novel_id']!, _novelIdMeta));
    } else if (isInserting) {
      context.missing(_novelIdMeta);
    }
    if (data.containsKey('session_id')) {
      context.handle(_sessionIdMeta,
          sessionId.isAcceptableOrUnknown(data['session_id']!, _sessionIdMeta));
    } else if (isInserting) {
      context.missing(_sessionIdMeta);
    }
    if (data.containsKey('request_id')) {
      context.handle(_requestIdMeta,
          requestId.isAcceptableOrUnknown(data['request_id']!, _requestIdMeta));
    } else if (isInserting) {
      context.missing(_requestIdMeta);
    }
    if (data.containsKey('payload')) {
      context.handle(_payloadMeta,
          payload.isAcceptableOrUnknown(data['payload']!, _payloadMeta));
    } else if (isInserting) {
      context.missing(_payloadMeta);
    }
    if (data.containsKey('state')) {
      context.handle(
          _stateMeta, state.isAcceptableOrUnknown(data['state']!, _stateMeta));
    } else if (isInserting) {
      context.missing(_stateMeta);
    }
    if (data.containsKey('receipt')) {
      context.handle(_receiptMeta,
          receipt.isAcceptableOrUnknown(data['receipt']!, _receiptMeta));
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  WritingAgentProposal map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return WritingAgentProposal(
      id: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      novelId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}novel_id'])!,
      sessionId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}session_id'])!,
      requestId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}request_id'])!,
      payload: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}payload'])!,
      state: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}state'])!,
      receipt: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}receipt']),
    );
  }

  @override
  $WritingAgentProposalsTable createAlias(String alias) {
    return $WritingAgentProposalsTable(attachedDatabase, alias);
  }
}

class WritingAgentProposal extends DataClass
    implements Insertable<WritingAgentProposal> {
  final String id;
  final String novelId;
  final String sessionId;
  final String requestId;
  final String payload;
  final String state;
  final String? receipt;
  const WritingAgentProposal(
      {required this.id,
      required this.novelId,
      required this.sessionId,
      required this.requestId,
      required this.payload,
      required this.state,
      this.receipt});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['novel_id'] = Variable<String>(novelId);
    map['session_id'] = Variable<String>(sessionId);
    map['request_id'] = Variable<String>(requestId);
    map['payload'] = Variable<String>(payload);
    map['state'] = Variable<String>(state);
    if (!nullToAbsent || receipt != null) {
      map['receipt'] = Variable<String>(receipt);
    }
    return map;
  }

  WritingAgentProposalsCompanion toCompanion(bool nullToAbsent) {
    return WritingAgentProposalsCompanion(
      id: Value(id),
      novelId: Value(novelId),
      sessionId: Value(sessionId),
      requestId: Value(requestId),
      payload: Value(payload),
      state: Value(state),
      receipt: receipt == null && nullToAbsent
          ? const Value.absent()
          : Value(receipt),
    );
  }

  factory WritingAgentProposal.fromJson(Map<String, dynamic> json,
      {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return WritingAgentProposal(
      id: serializer.fromJson<String>(json['id']),
      novelId: serializer.fromJson<String>(json['novelId']),
      sessionId: serializer.fromJson<String>(json['sessionId']),
      requestId: serializer.fromJson<String>(json['requestId']),
      payload: serializer.fromJson<String>(json['payload']),
      state: serializer.fromJson<String>(json['state']),
      receipt: serializer.fromJson<String?>(json['receipt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'novelId': serializer.toJson<String>(novelId),
      'sessionId': serializer.toJson<String>(sessionId),
      'requestId': serializer.toJson<String>(requestId),
      'payload': serializer.toJson<String>(payload),
      'state': serializer.toJson<String>(state),
      'receipt': serializer.toJson<String?>(receipt),
    };
  }

  WritingAgentProposal copyWith(
          {String? id,
          String? novelId,
          String? sessionId,
          String? requestId,
          String? payload,
          String? state,
          Value<String?> receipt = const Value.absent()}) =>
      WritingAgentProposal(
        id: id ?? this.id,
        novelId: novelId ?? this.novelId,
        sessionId: sessionId ?? this.sessionId,
        requestId: requestId ?? this.requestId,
        payload: payload ?? this.payload,
        state: state ?? this.state,
        receipt: receipt.present ? receipt.value : this.receipt,
      );
  WritingAgentProposal copyWithCompanion(WritingAgentProposalsCompanion data) {
    return WritingAgentProposal(
      id: data.id.present ? data.id.value : this.id,
      novelId: data.novelId.present ? data.novelId.value : this.novelId,
      sessionId: data.sessionId.present ? data.sessionId.value : this.sessionId,
      requestId: data.requestId.present ? data.requestId.value : this.requestId,
      payload: data.payload.present ? data.payload.value : this.payload,
      state: data.state.present ? data.state.value : this.state,
      receipt: data.receipt.present ? data.receipt.value : this.receipt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('WritingAgentProposal(')
          ..write('id: $id, ')
          ..write('novelId: $novelId, ')
          ..write('sessionId: $sessionId, ')
          ..write('requestId: $requestId, ')
          ..write('payload: $payload, ')
          ..write('state: $state, ')
          ..write('receipt: $receipt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(id, novelId, sessionId, requestId, payload, state, receipt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is WritingAgentProposal &&
          other.id == this.id &&
          other.novelId == this.novelId &&
          other.sessionId == this.sessionId &&
          other.requestId == this.requestId &&
          other.payload == this.payload &&
          other.state == this.state &&
          other.receipt == this.receipt);
}

class WritingAgentProposalsCompanion
    extends UpdateCompanion<WritingAgentProposal> {
  final Value<String> id;
  final Value<String> novelId;
  final Value<String> sessionId;
  final Value<String> requestId;
  final Value<String> payload;
  final Value<String> state;
  final Value<String?> receipt;
  final Value<int> rowid;
  const WritingAgentProposalsCompanion({
    this.id = const Value.absent(),
    this.novelId = const Value.absent(),
    this.sessionId = const Value.absent(),
    this.requestId = const Value.absent(),
    this.payload = const Value.absent(),
    this.state = const Value.absent(),
    this.receipt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  WritingAgentProposalsCompanion.insert({
    required String id,
    required String novelId,
    required String sessionId,
    required String requestId,
    required String payload,
    required String state,
    this.receipt = const Value.absent(),
    this.rowid = const Value.absent(),
  })  : id = Value(id),
        novelId = Value(novelId),
        sessionId = Value(sessionId),
        requestId = Value(requestId),
        payload = Value(payload),
        state = Value(state);
  static Insertable<WritingAgentProposal> custom({
    Expression<String>? id,
    Expression<String>? novelId,
    Expression<String>? sessionId,
    Expression<String>? requestId,
    Expression<String>? payload,
    Expression<String>? state,
    Expression<String>? receipt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (novelId != null) 'novel_id': novelId,
      if (sessionId != null) 'session_id': sessionId,
      if (requestId != null) 'request_id': requestId,
      if (payload != null) 'payload': payload,
      if (state != null) 'state': state,
      if (receipt != null) 'receipt': receipt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  WritingAgentProposalsCompanion copyWith(
      {Value<String>? id,
      Value<String>? novelId,
      Value<String>? sessionId,
      Value<String>? requestId,
      Value<String>? payload,
      Value<String>? state,
      Value<String?>? receipt,
      Value<int>? rowid}) {
    return WritingAgentProposalsCompanion(
      id: id ?? this.id,
      novelId: novelId ?? this.novelId,
      sessionId: sessionId ?? this.sessionId,
      requestId: requestId ?? this.requestId,
      payload: payload ?? this.payload,
      state: state ?? this.state,
      receipt: receipt ?? this.receipt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (novelId.present) {
      map['novel_id'] = Variable<String>(novelId.value);
    }
    if (sessionId.present) {
      map['session_id'] = Variable<String>(sessionId.value);
    }
    if (requestId.present) {
      map['request_id'] = Variable<String>(requestId.value);
    }
    if (payload.present) {
      map['payload'] = Variable<String>(payload.value);
    }
    if (state.present) {
      map['state'] = Variable<String>(state.value);
    }
    if (receipt.present) {
      map['receipt'] = Variable<String>(receipt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('WritingAgentProposalsCompanion(')
          ..write('id: $id, ')
          ..write('novelId: $novelId, ')
          ..write('sessionId: $sessionId, ')
          ..write('requestId: $requestId, ')
          ..write('payload: $payload, ')
          ..write('state: $state, ')
          ..write('receipt: $receipt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $GenerationWorldbookSnapshotsTable extends GenerationWorldbookSnapshots
    with
        TableInfo<$GenerationWorldbookSnapshotsTable,
            GenerationWorldbookSnapshot> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $GenerationWorldbookSnapshotsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
      'id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _operationIdMeta =
      const VerificationMeta('operationId');
  @override
  late final GeneratedColumn<String> operationId = GeneratedColumn<String>(
      'operation_id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _sessionIdMeta =
      const VerificationMeta('sessionId');
  @override
  late final GeneratedColumn<String> sessionId = GeneratedColumn<String>(
      'session_id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _storyLineIdMeta =
      const VerificationMeta('storyLineId');
  @override
  late final GeneratedColumn<String> storyLineId = GeneratedColumn<String>(
      'story_line_id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _novelIdMeta =
      const VerificationMeta('novelId');
  @override
  late final GeneratedColumn<String> novelId = GeneratedColumn<String>(
      'novel_id', aliasedName, true,
      type: DriftSqlType.string, requiredDuringInsert: false);
  static const VerificationMeta _operationKindMeta =
      const VerificationMeta('operationKind');
  @override
  late final GeneratedColumn<String> operationKind = GeneratedColumn<String>(
      'operation_kind', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _anchorTypeMeta =
      const VerificationMeta('anchorType');
  @override
  late final GeneratedColumn<String> anchorType = GeneratedColumn<String>(
      'anchor_type', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _anchorMessageIdMeta =
      const VerificationMeta('anchorMessageId');
  @override
  late final GeneratedColumn<String> anchorMessageId = GeneratedColumn<String>(
      'anchor_message_id', aliasedName, true,
      type: DriftSqlType.string, requiredDuringInsert: false);
  static const VerificationMeta _anchorVersionMeta =
      const VerificationMeta('anchorVersion');
  @override
  late final GeneratedColumn<int> anchorVersion = GeneratedColumn<int>(
      'anchor_version', aliasedName, true,
      type: DriftSqlType.int, requiredDuringInsert: false);
  static const VerificationMeta _sourceManifestMeta =
      const VerificationMeta('sourceManifest');
  @override
  late final GeneratedColumn<String> sourceManifest = GeneratedColumn<String>(
      'source_manifest', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _payloadJsonMeta =
      const VerificationMeta('payloadJson');
  @override
  late final GeneratedColumn<String> payloadJson = GeneratedColumn<String>(
      'payload_json', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _digestMeta = const VerificationMeta('digest');
  @override
  late final GeneratedColumn<String> digest = GeneratedColumn<String>(
      'digest', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _formatVersionMeta =
      const VerificationMeta('formatVersion');
  @override
  late final GeneratedColumn<int> formatVersion = GeneratedColumn<int>(
      'format_version', aliasedName, false,
      type: DriftSqlType.int, requiredDuringInsert: true);
  static const VerificationMeta _createdAtMeta =
      const VerificationMeta('createdAt');
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
      'created_at', aliasedName, false,
      type: DriftSqlType.dateTime,
      requiredDuringInsert: false,
      defaultValue: currentDateAndTime);
  @override
  List<GeneratedColumn> get $columns => [
        id,
        operationId,
        sessionId,
        storyLineId,
        novelId,
        operationKind,
        anchorType,
        anchorMessageId,
        anchorVersion,
        sourceManifest,
        payloadJson,
        digest,
        formatVersion,
        createdAt
      ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'generation_worldbook_snapshots';
  @override
  VerificationContext validateIntegrity(
      Insertable<GenerationWorldbookSnapshot> instance,
      {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('operation_id')) {
      context.handle(
          _operationIdMeta,
          operationId.isAcceptableOrUnknown(
              data['operation_id']!, _operationIdMeta));
    } else if (isInserting) {
      context.missing(_operationIdMeta);
    }
    if (data.containsKey('session_id')) {
      context.handle(_sessionIdMeta,
          sessionId.isAcceptableOrUnknown(data['session_id']!, _sessionIdMeta));
    } else if (isInserting) {
      context.missing(_sessionIdMeta);
    }
    if (data.containsKey('story_line_id')) {
      context.handle(
          _storyLineIdMeta,
          storyLineId.isAcceptableOrUnknown(
              data['story_line_id']!, _storyLineIdMeta));
    } else if (isInserting) {
      context.missing(_storyLineIdMeta);
    }
    if (data.containsKey('novel_id')) {
      context.handle(_novelIdMeta,
          novelId.isAcceptableOrUnknown(data['novel_id']!, _novelIdMeta));
    }
    if (data.containsKey('operation_kind')) {
      context.handle(
          _operationKindMeta,
          operationKind.isAcceptableOrUnknown(
              data['operation_kind']!, _operationKindMeta));
    } else if (isInserting) {
      context.missing(_operationKindMeta);
    }
    if (data.containsKey('anchor_type')) {
      context.handle(
          _anchorTypeMeta,
          anchorType.isAcceptableOrUnknown(
              data['anchor_type']!, _anchorTypeMeta));
    } else if (isInserting) {
      context.missing(_anchorTypeMeta);
    }
    if (data.containsKey('anchor_message_id')) {
      context.handle(
          _anchorMessageIdMeta,
          anchorMessageId.isAcceptableOrUnknown(
              data['anchor_message_id']!, _anchorMessageIdMeta));
    }
    if (data.containsKey('anchor_version')) {
      context.handle(
          _anchorVersionMeta,
          anchorVersion.isAcceptableOrUnknown(
              data['anchor_version']!, _anchorVersionMeta));
    }
    if (data.containsKey('source_manifest')) {
      context.handle(
          _sourceManifestMeta,
          sourceManifest.isAcceptableOrUnknown(
              data['source_manifest']!, _sourceManifestMeta));
    } else if (isInserting) {
      context.missing(_sourceManifestMeta);
    }
    if (data.containsKey('payload_json')) {
      context.handle(
          _payloadJsonMeta,
          payloadJson.isAcceptableOrUnknown(
              data['payload_json']!, _payloadJsonMeta));
    } else if (isInserting) {
      context.missing(_payloadJsonMeta);
    }
    if (data.containsKey('digest')) {
      context.handle(_digestMeta,
          digest.isAcceptableOrUnknown(data['digest']!, _digestMeta));
    } else if (isInserting) {
      context.missing(_digestMeta);
    }
    if (data.containsKey('format_version')) {
      context.handle(
          _formatVersionMeta,
          formatVersion.isAcceptableOrUnknown(
              data['format_version']!, _formatVersionMeta));
    } else if (isInserting) {
      context.missing(_formatVersionMeta);
    }
    if (data.containsKey('created_at')) {
      context.handle(_createdAtMeta,
          createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta));
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  List<Set<GeneratedColumn>> get uniqueKeys => [
        {operationId},
      ];
  @override
  GenerationWorldbookSnapshot map(Map<String, dynamic> data,
      {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return GenerationWorldbookSnapshot(
      id: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      operationId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}operation_id'])!,
      sessionId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}session_id'])!,
      storyLineId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}story_line_id'])!,
      novelId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}novel_id']),
      operationKind: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}operation_kind'])!,
      anchorType: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}anchor_type'])!,
      anchorMessageId: attachedDatabase.typeMapping.read(
          DriftSqlType.string, data['${effectivePrefix}anchor_message_id']),
      anchorVersion: attachedDatabase.typeMapping
          .read(DriftSqlType.int, data['${effectivePrefix}anchor_version']),
      sourceManifest: attachedDatabase.typeMapping.read(
          DriftSqlType.string, data['${effectivePrefix}source_manifest'])!,
      payloadJson: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}payload_json'])!,
      digest: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}digest'])!,
      formatVersion: attachedDatabase.typeMapping
          .read(DriftSqlType.int, data['${effectivePrefix}format_version'])!,
      createdAt: attachedDatabase.typeMapping
          .read(DriftSqlType.dateTime, data['${effectivePrefix}created_at'])!,
    );
  }

  @override
  $GenerationWorldbookSnapshotsTable createAlias(String alias) {
    return $GenerationWorldbookSnapshotsTable(attachedDatabase, alias);
  }
}

class GenerationWorldbookSnapshot extends DataClass
    implements Insertable<GenerationWorldbookSnapshot> {
  final String id;
  final String operationId;
  final String sessionId;
  final String storyLineId;
  final String? novelId;
  final String operationKind;
  final String anchorType;
  final String? anchorMessageId;
  final int? anchorVersion;
  final String sourceManifest;
  final String payloadJson;
  final String digest;
  final int formatVersion;
  final DateTime createdAt;
  const GenerationWorldbookSnapshot(
      {required this.id,
      required this.operationId,
      required this.sessionId,
      required this.storyLineId,
      this.novelId,
      required this.operationKind,
      required this.anchorType,
      this.anchorMessageId,
      this.anchorVersion,
      required this.sourceManifest,
      required this.payloadJson,
      required this.digest,
      required this.formatVersion,
      required this.createdAt});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['operation_id'] = Variable<String>(operationId);
    map['session_id'] = Variable<String>(sessionId);
    map['story_line_id'] = Variable<String>(storyLineId);
    if (!nullToAbsent || novelId != null) {
      map['novel_id'] = Variable<String>(novelId);
    }
    map['operation_kind'] = Variable<String>(operationKind);
    map['anchor_type'] = Variable<String>(anchorType);
    if (!nullToAbsent || anchorMessageId != null) {
      map['anchor_message_id'] = Variable<String>(anchorMessageId);
    }
    if (!nullToAbsent || anchorVersion != null) {
      map['anchor_version'] = Variable<int>(anchorVersion);
    }
    map['source_manifest'] = Variable<String>(sourceManifest);
    map['payload_json'] = Variable<String>(payloadJson);
    map['digest'] = Variable<String>(digest);
    map['format_version'] = Variable<int>(formatVersion);
    map['created_at'] = Variable<DateTime>(createdAt);
    return map;
  }

  GenerationWorldbookSnapshotsCompanion toCompanion(bool nullToAbsent) {
    return GenerationWorldbookSnapshotsCompanion(
      id: Value(id),
      operationId: Value(operationId),
      sessionId: Value(sessionId),
      storyLineId: Value(storyLineId),
      novelId: novelId == null && nullToAbsent
          ? const Value.absent()
          : Value(novelId),
      operationKind: Value(operationKind),
      anchorType: Value(anchorType),
      anchorMessageId: anchorMessageId == null && nullToAbsent
          ? const Value.absent()
          : Value(anchorMessageId),
      anchorVersion: anchorVersion == null && nullToAbsent
          ? const Value.absent()
          : Value(anchorVersion),
      sourceManifest: Value(sourceManifest),
      payloadJson: Value(payloadJson),
      digest: Value(digest),
      formatVersion: Value(formatVersion),
      createdAt: Value(createdAt),
    );
  }

  factory GenerationWorldbookSnapshot.fromJson(Map<String, dynamic> json,
      {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return GenerationWorldbookSnapshot(
      id: serializer.fromJson<String>(json['id']),
      operationId: serializer.fromJson<String>(json['operationId']),
      sessionId: serializer.fromJson<String>(json['sessionId']),
      storyLineId: serializer.fromJson<String>(json['storyLineId']),
      novelId: serializer.fromJson<String?>(json['novelId']),
      operationKind: serializer.fromJson<String>(json['operationKind']),
      anchorType: serializer.fromJson<String>(json['anchorType']),
      anchorMessageId: serializer.fromJson<String?>(json['anchorMessageId']),
      anchorVersion: serializer.fromJson<int?>(json['anchorVersion']),
      sourceManifest: serializer.fromJson<String>(json['sourceManifest']),
      payloadJson: serializer.fromJson<String>(json['payloadJson']),
      digest: serializer.fromJson<String>(json['digest']),
      formatVersion: serializer.fromJson<int>(json['formatVersion']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'operationId': serializer.toJson<String>(operationId),
      'sessionId': serializer.toJson<String>(sessionId),
      'storyLineId': serializer.toJson<String>(storyLineId),
      'novelId': serializer.toJson<String?>(novelId),
      'operationKind': serializer.toJson<String>(operationKind),
      'anchorType': serializer.toJson<String>(anchorType),
      'anchorMessageId': serializer.toJson<String?>(anchorMessageId),
      'anchorVersion': serializer.toJson<int?>(anchorVersion),
      'sourceManifest': serializer.toJson<String>(sourceManifest),
      'payloadJson': serializer.toJson<String>(payloadJson),
      'digest': serializer.toJson<String>(digest),
      'formatVersion': serializer.toJson<int>(formatVersion),
      'createdAt': serializer.toJson<DateTime>(createdAt),
    };
  }

  GenerationWorldbookSnapshot copyWith(
          {String? id,
          String? operationId,
          String? sessionId,
          String? storyLineId,
          Value<String?> novelId = const Value.absent(),
          String? operationKind,
          String? anchorType,
          Value<String?> anchorMessageId = const Value.absent(),
          Value<int?> anchorVersion = const Value.absent(),
          String? sourceManifest,
          String? payloadJson,
          String? digest,
          int? formatVersion,
          DateTime? createdAt}) =>
      GenerationWorldbookSnapshot(
        id: id ?? this.id,
        operationId: operationId ?? this.operationId,
        sessionId: sessionId ?? this.sessionId,
        storyLineId: storyLineId ?? this.storyLineId,
        novelId: novelId.present ? novelId.value : this.novelId,
        operationKind: operationKind ?? this.operationKind,
        anchorType: anchorType ?? this.anchorType,
        anchorMessageId: anchorMessageId.present
            ? anchorMessageId.value
            : this.anchorMessageId,
        anchorVersion:
            anchorVersion.present ? anchorVersion.value : this.anchorVersion,
        sourceManifest: sourceManifest ?? this.sourceManifest,
        payloadJson: payloadJson ?? this.payloadJson,
        digest: digest ?? this.digest,
        formatVersion: formatVersion ?? this.formatVersion,
        createdAt: createdAt ?? this.createdAt,
      );
  GenerationWorldbookSnapshot copyWithCompanion(
      GenerationWorldbookSnapshotsCompanion data) {
    return GenerationWorldbookSnapshot(
      id: data.id.present ? data.id.value : this.id,
      operationId:
          data.operationId.present ? data.operationId.value : this.operationId,
      sessionId: data.sessionId.present ? data.sessionId.value : this.sessionId,
      storyLineId:
          data.storyLineId.present ? data.storyLineId.value : this.storyLineId,
      novelId: data.novelId.present ? data.novelId.value : this.novelId,
      operationKind: data.operationKind.present
          ? data.operationKind.value
          : this.operationKind,
      anchorType:
          data.anchorType.present ? data.anchorType.value : this.anchorType,
      anchorMessageId: data.anchorMessageId.present
          ? data.anchorMessageId.value
          : this.anchorMessageId,
      anchorVersion: data.anchorVersion.present
          ? data.anchorVersion.value
          : this.anchorVersion,
      sourceManifest: data.sourceManifest.present
          ? data.sourceManifest.value
          : this.sourceManifest,
      payloadJson:
          data.payloadJson.present ? data.payloadJson.value : this.payloadJson,
      digest: data.digest.present ? data.digest.value : this.digest,
      formatVersion: data.formatVersion.present
          ? data.formatVersion.value
          : this.formatVersion,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('GenerationWorldbookSnapshot(')
          ..write('id: $id, ')
          ..write('operationId: $operationId, ')
          ..write('sessionId: $sessionId, ')
          ..write('storyLineId: $storyLineId, ')
          ..write('novelId: $novelId, ')
          ..write('operationKind: $operationKind, ')
          ..write('anchorType: $anchorType, ')
          ..write('anchorMessageId: $anchorMessageId, ')
          ..write('anchorVersion: $anchorVersion, ')
          ..write('sourceManifest: $sourceManifest, ')
          ..write('payloadJson: $payloadJson, ')
          ..write('digest: $digest, ')
          ..write('formatVersion: $formatVersion, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
      id,
      operationId,
      sessionId,
      storyLineId,
      novelId,
      operationKind,
      anchorType,
      anchorMessageId,
      anchorVersion,
      sourceManifest,
      payloadJson,
      digest,
      formatVersion,
      createdAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is GenerationWorldbookSnapshot &&
          other.id == this.id &&
          other.operationId == this.operationId &&
          other.sessionId == this.sessionId &&
          other.storyLineId == this.storyLineId &&
          other.novelId == this.novelId &&
          other.operationKind == this.operationKind &&
          other.anchorType == this.anchorType &&
          other.anchorMessageId == this.anchorMessageId &&
          other.anchorVersion == this.anchorVersion &&
          other.sourceManifest == this.sourceManifest &&
          other.payloadJson == this.payloadJson &&
          other.digest == this.digest &&
          other.formatVersion == this.formatVersion &&
          other.createdAt == this.createdAt);
}

class GenerationWorldbookSnapshotsCompanion
    extends UpdateCompanion<GenerationWorldbookSnapshot> {
  final Value<String> id;
  final Value<String> operationId;
  final Value<String> sessionId;
  final Value<String> storyLineId;
  final Value<String?> novelId;
  final Value<String> operationKind;
  final Value<String> anchorType;
  final Value<String?> anchorMessageId;
  final Value<int?> anchorVersion;
  final Value<String> sourceManifest;
  final Value<String> payloadJson;
  final Value<String> digest;
  final Value<int> formatVersion;
  final Value<DateTime> createdAt;
  final Value<int> rowid;
  const GenerationWorldbookSnapshotsCompanion({
    this.id = const Value.absent(),
    this.operationId = const Value.absent(),
    this.sessionId = const Value.absent(),
    this.storyLineId = const Value.absent(),
    this.novelId = const Value.absent(),
    this.operationKind = const Value.absent(),
    this.anchorType = const Value.absent(),
    this.anchorMessageId = const Value.absent(),
    this.anchorVersion = const Value.absent(),
    this.sourceManifest = const Value.absent(),
    this.payloadJson = const Value.absent(),
    this.digest = const Value.absent(),
    this.formatVersion = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  GenerationWorldbookSnapshotsCompanion.insert({
    required String id,
    required String operationId,
    required String sessionId,
    required String storyLineId,
    this.novelId = const Value.absent(),
    required String operationKind,
    required String anchorType,
    this.anchorMessageId = const Value.absent(),
    this.anchorVersion = const Value.absent(),
    required String sourceManifest,
    required String payloadJson,
    required String digest,
    required int formatVersion,
    this.createdAt = const Value.absent(),
    this.rowid = const Value.absent(),
  })  : id = Value(id),
        operationId = Value(operationId),
        sessionId = Value(sessionId),
        storyLineId = Value(storyLineId),
        operationKind = Value(operationKind),
        anchorType = Value(anchorType),
        sourceManifest = Value(sourceManifest),
        payloadJson = Value(payloadJson),
        digest = Value(digest),
        formatVersion = Value(formatVersion);
  static Insertable<GenerationWorldbookSnapshot> custom({
    Expression<String>? id,
    Expression<String>? operationId,
    Expression<String>? sessionId,
    Expression<String>? storyLineId,
    Expression<String>? novelId,
    Expression<String>? operationKind,
    Expression<String>? anchorType,
    Expression<String>? anchorMessageId,
    Expression<int>? anchorVersion,
    Expression<String>? sourceManifest,
    Expression<String>? payloadJson,
    Expression<String>? digest,
    Expression<int>? formatVersion,
    Expression<DateTime>? createdAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (operationId != null) 'operation_id': operationId,
      if (sessionId != null) 'session_id': sessionId,
      if (storyLineId != null) 'story_line_id': storyLineId,
      if (novelId != null) 'novel_id': novelId,
      if (operationKind != null) 'operation_kind': operationKind,
      if (anchorType != null) 'anchor_type': anchorType,
      if (anchorMessageId != null) 'anchor_message_id': anchorMessageId,
      if (anchorVersion != null) 'anchor_version': anchorVersion,
      if (sourceManifest != null) 'source_manifest': sourceManifest,
      if (payloadJson != null) 'payload_json': payloadJson,
      if (digest != null) 'digest': digest,
      if (formatVersion != null) 'format_version': formatVersion,
      if (createdAt != null) 'created_at': createdAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  GenerationWorldbookSnapshotsCompanion copyWith(
      {Value<String>? id,
      Value<String>? operationId,
      Value<String>? sessionId,
      Value<String>? storyLineId,
      Value<String?>? novelId,
      Value<String>? operationKind,
      Value<String>? anchorType,
      Value<String?>? anchorMessageId,
      Value<int?>? anchorVersion,
      Value<String>? sourceManifest,
      Value<String>? payloadJson,
      Value<String>? digest,
      Value<int>? formatVersion,
      Value<DateTime>? createdAt,
      Value<int>? rowid}) {
    return GenerationWorldbookSnapshotsCompanion(
      id: id ?? this.id,
      operationId: operationId ?? this.operationId,
      sessionId: sessionId ?? this.sessionId,
      storyLineId: storyLineId ?? this.storyLineId,
      novelId: novelId ?? this.novelId,
      operationKind: operationKind ?? this.operationKind,
      anchorType: anchorType ?? this.anchorType,
      anchorMessageId: anchorMessageId ?? this.anchorMessageId,
      anchorVersion: anchorVersion ?? this.anchorVersion,
      sourceManifest: sourceManifest ?? this.sourceManifest,
      payloadJson: payloadJson ?? this.payloadJson,
      digest: digest ?? this.digest,
      formatVersion: formatVersion ?? this.formatVersion,
      createdAt: createdAt ?? this.createdAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (operationId.present) {
      map['operation_id'] = Variable<String>(operationId.value);
    }
    if (sessionId.present) {
      map['session_id'] = Variable<String>(sessionId.value);
    }
    if (storyLineId.present) {
      map['story_line_id'] = Variable<String>(storyLineId.value);
    }
    if (novelId.present) {
      map['novel_id'] = Variable<String>(novelId.value);
    }
    if (operationKind.present) {
      map['operation_kind'] = Variable<String>(operationKind.value);
    }
    if (anchorType.present) {
      map['anchor_type'] = Variable<String>(anchorType.value);
    }
    if (anchorMessageId.present) {
      map['anchor_message_id'] = Variable<String>(anchorMessageId.value);
    }
    if (anchorVersion.present) {
      map['anchor_version'] = Variable<int>(anchorVersion.value);
    }
    if (sourceManifest.present) {
      map['source_manifest'] = Variable<String>(sourceManifest.value);
    }
    if (payloadJson.present) {
      map['payload_json'] = Variable<String>(payloadJson.value);
    }
    if (digest.present) {
      map['digest'] = Variable<String>(digest.value);
    }
    if (formatVersion.present) {
      map['format_version'] = Variable<int>(formatVersion.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('GenerationWorldbookSnapshotsCompanion(')
          ..write('id: $id, ')
          ..write('operationId: $operationId, ')
          ..write('sessionId: $sessionId, ')
          ..write('storyLineId: $storyLineId, ')
          ..write('novelId: $novelId, ')
          ..write('operationKind: $operationKind, ')
          ..write('anchorType: $anchorType, ')
          ..write('anchorMessageId: $anchorMessageId, ')
          ..write('anchorVersion: $anchorVersion, ')
          ..write('sourceManifest: $sourceManifest, ')
          ..write('payloadJson: $payloadJson, ')
          ..write('digest: $digest, ')
          ..write('formatVersion: $formatVersion, ')
          ..write('createdAt: $createdAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $CharacterAgentBindingsTable extends CharacterAgentBindings
    with TableInfo<$CharacterAgentBindingsTable, CharacterAgentBinding> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $CharacterAgentBindingsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _sessionIdMeta =
      const VerificationMeta('sessionId');
  @override
  late final GeneratedColumn<String> sessionId = GeneratedColumn<String>(
      'session_id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _storyLineIdMeta =
      const VerificationMeta('storyLineId');
  @override
  late final GeneratedColumn<String> storyLineId = GeneratedColumn<String>(
      'story_line_id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _characterIdMeta =
      const VerificationMeta('characterId');
  @override
  late final GeneratedColumn<String> characterId = GeneratedColumn<String>(
      'character_id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _cardRevisionIdMeta =
      const VerificationMeta('cardRevisionId');
  @override
  late final GeneratedColumn<String> cardRevisionId = GeneratedColumn<String>(
      'card_revision_id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _modelIdMeta =
      const VerificationMeta('modelId');
  @override
  late final GeneratedColumn<String> modelId = GeneratedColumn<String>(
      'model_id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _presetJsonMeta =
      const VerificationMeta('presetJson');
  @override
  late final GeneratedColumn<String> presetJson = GeneratedColumn<String>(
      'preset_json', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: false,
      defaultValue: const Constant('{}'));
  static const VerificationMeta _revisionMeta =
      const VerificationMeta('revision');
  @override
  late final GeneratedColumn<int> revision = GeneratedColumn<int>(
      'revision', aliasedName, false,
      type: DriftSqlType.int,
      requiredDuringInsert: false,
      defaultValue: const Constant(0));
  static const VerificationMeta _createdAtMeta =
      const VerificationMeta('createdAt');
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
      'created_at', aliasedName, false,
      type: DriftSqlType.dateTime, requiredDuringInsert: true);
  static const VerificationMeta _updatedAtMeta =
      const VerificationMeta('updatedAt');
  @override
  late final GeneratedColumn<DateTime> updatedAt = GeneratedColumn<DateTime>(
      'updated_at', aliasedName, false,
      type: DriftSqlType.dateTime, requiredDuringInsert: true);
  @override
  List<GeneratedColumn> get $columns => [
        sessionId,
        storyLineId,
        characterId,
        cardRevisionId,
        modelId,
        presetJson,
        revision,
        createdAt,
        updatedAt
      ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'character_agent_bindings';
  @override
  VerificationContext validateIntegrity(
      Insertable<CharacterAgentBinding> instance,
      {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('session_id')) {
      context.handle(_sessionIdMeta,
          sessionId.isAcceptableOrUnknown(data['session_id']!, _sessionIdMeta));
    } else if (isInserting) {
      context.missing(_sessionIdMeta);
    }
    if (data.containsKey('story_line_id')) {
      context.handle(
          _storyLineIdMeta,
          storyLineId.isAcceptableOrUnknown(
              data['story_line_id']!, _storyLineIdMeta));
    } else if (isInserting) {
      context.missing(_storyLineIdMeta);
    }
    if (data.containsKey('character_id')) {
      context.handle(
          _characterIdMeta,
          characterId.isAcceptableOrUnknown(
              data['character_id']!, _characterIdMeta));
    } else if (isInserting) {
      context.missing(_characterIdMeta);
    }
    if (data.containsKey('card_revision_id')) {
      context.handle(
          _cardRevisionIdMeta,
          cardRevisionId.isAcceptableOrUnknown(
              data['card_revision_id']!, _cardRevisionIdMeta));
    } else if (isInserting) {
      context.missing(_cardRevisionIdMeta);
    }
    if (data.containsKey('model_id')) {
      context.handle(_modelIdMeta,
          modelId.isAcceptableOrUnknown(data['model_id']!, _modelIdMeta));
    } else if (isInserting) {
      context.missing(_modelIdMeta);
    }
    if (data.containsKey('preset_json')) {
      context.handle(
          _presetJsonMeta,
          presetJson.isAcceptableOrUnknown(
              data['preset_json']!, _presetJsonMeta));
    }
    if (data.containsKey('revision')) {
      context.handle(_revisionMeta,
          revision.isAcceptableOrUnknown(data['revision']!, _revisionMeta));
    }
    if (data.containsKey('created_at')) {
      context.handle(_createdAtMeta,
          createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta));
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    if (data.containsKey('updated_at')) {
      context.handle(_updatedAtMeta,
          updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta));
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {sessionId, storyLineId, characterId};
  @override
  CharacterAgentBinding map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return CharacterAgentBinding(
      sessionId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}session_id'])!,
      storyLineId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}story_line_id'])!,
      characterId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}character_id'])!,
      cardRevisionId: attachedDatabase.typeMapping.read(
          DriftSqlType.string, data['${effectivePrefix}card_revision_id'])!,
      modelId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}model_id'])!,
      presetJson: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}preset_json'])!,
      revision: attachedDatabase.typeMapping
          .read(DriftSqlType.int, data['${effectivePrefix}revision'])!,
      createdAt: attachedDatabase.typeMapping
          .read(DriftSqlType.dateTime, data['${effectivePrefix}created_at'])!,
      updatedAt: attachedDatabase.typeMapping
          .read(DriftSqlType.dateTime, data['${effectivePrefix}updated_at'])!,
    );
  }

  @override
  $CharacterAgentBindingsTable createAlias(String alias) {
    return $CharacterAgentBindingsTable(attachedDatabase, alias);
  }
}

class CharacterAgentBinding extends DataClass
    implements Insertable<CharacterAgentBinding> {
  final String sessionId;
  final String storyLineId;
  final String characterId;
  final String cardRevisionId;
  final String modelId;
  final String presetJson;
  final int revision;
  final DateTime createdAt;
  final DateTime updatedAt;
  const CharacterAgentBinding(
      {required this.sessionId,
      required this.storyLineId,
      required this.characterId,
      required this.cardRevisionId,
      required this.modelId,
      required this.presetJson,
      required this.revision,
      required this.createdAt,
      required this.updatedAt});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['session_id'] = Variable<String>(sessionId);
    map['story_line_id'] = Variable<String>(storyLineId);
    map['character_id'] = Variable<String>(characterId);
    map['card_revision_id'] = Variable<String>(cardRevisionId);
    map['model_id'] = Variable<String>(modelId);
    map['preset_json'] = Variable<String>(presetJson);
    map['revision'] = Variable<int>(revision);
    map['created_at'] = Variable<DateTime>(createdAt);
    map['updated_at'] = Variable<DateTime>(updatedAt);
    return map;
  }

  CharacterAgentBindingsCompanion toCompanion(bool nullToAbsent) {
    return CharacterAgentBindingsCompanion(
      sessionId: Value(sessionId),
      storyLineId: Value(storyLineId),
      characterId: Value(characterId),
      cardRevisionId: Value(cardRevisionId),
      modelId: Value(modelId),
      presetJson: Value(presetJson),
      revision: Value(revision),
      createdAt: Value(createdAt),
      updatedAt: Value(updatedAt),
    );
  }

  factory CharacterAgentBinding.fromJson(Map<String, dynamic> json,
      {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return CharacterAgentBinding(
      sessionId: serializer.fromJson<String>(json['sessionId']),
      storyLineId: serializer.fromJson<String>(json['storyLineId']),
      characterId: serializer.fromJson<String>(json['characterId']),
      cardRevisionId: serializer.fromJson<String>(json['cardRevisionId']),
      modelId: serializer.fromJson<String>(json['modelId']),
      presetJson: serializer.fromJson<String>(json['presetJson']),
      revision: serializer.fromJson<int>(json['revision']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
      updatedAt: serializer.fromJson<DateTime>(json['updatedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'sessionId': serializer.toJson<String>(sessionId),
      'storyLineId': serializer.toJson<String>(storyLineId),
      'characterId': serializer.toJson<String>(characterId),
      'cardRevisionId': serializer.toJson<String>(cardRevisionId),
      'modelId': serializer.toJson<String>(modelId),
      'presetJson': serializer.toJson<String>(presetJson),
      'revision': serializer.toJson<int>(revision),
      'createdAt': serializer.toJson<DateTime>(createdAt),
      'updatedAt': serializer.toJson<DateTime>(updatedAt),
    };
  }

  CharacterAgentBinding copyWith(
          {String? sessionId,
          String? storyLineId,
          String? characterId,
          String? cardRevisionId,
          String? modelId,
          String? presetJson,
          int? revision,
          DateTime? createdAt,
          DateTime? updatedAt}) =>
      CharacterAgentBinding(
        sessionId: sessionId ?? this.sessionId,
        storyLineId: storyLineId ?? this.storyLineId,
        characterId: characterId ?? this.characterId,
        cardRevisionId: cardRevisionId ?? this.cardRevisionId,
        modelId: modelId ?? this.modelId,
        presetJson: presetJson ?? this.presetJson,
        revision: revision ?? this.revision,
        createdAt: createdAt ?? this.createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
      );
  CharacterAgentBinding copyWithCompanion(
      CharacterAgentBindingsCompanion data) {
    return CharacterAgentBinding(
      sessionId: data.sessionId.present ? data.sessionId.value : this.sessionId,
      storyLineId:
          data.storyLineId.present ? data.storyLineId.value : this.storyLineId,
      characterId:
          data.characterId.present ? data.characterId.value : this.characterId,
      cardRevisionId: data.cardRevisionId.present
          ? data.cardRevisionId.value
          : this.cardRevisionId,
      modelId: data.modelId.present ? data.modelId.value : this.modelId,
      presetJson:
          data.presetJson.present ? data.presetJson.value : this.presetJson,
      revision: data.revision.present ? data.revision.value : this.revision,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('CharacterAgentBinding(')
          ..write('sessionId: $sessionId, ')
          ..write('storyLineId: $storyLineId, ')
          ..write('characterId: $characterId, ')
          ..write('cardRevisionId: $cardRevisionId, ')
          ..write('modelId: $modelId, ')
          ..write('presetJson: $presetJson, ')
          ..write('revision: $revision, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(sessionId, storyLineId, characterId,
      cardRevisionId, modelId, presetJson, revision, createdAt, updatedAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is CharacterAgentBinding &&
          other.sessionId == this.sessionId &&
          other.storyLineId == this.storyLineId &&
          other.characterId == this.characterId &&
          other.cardRevisionId == this.cardRevisionId &&
          other.modelId == this.modelId &&
          other.presetJson == this.presetJson &&
          other.revision == this.revision &&
          other.createdAt == this.createdAt &&
          other.updatedAt == this.updatedAt);
}

class CharacterAgentBindingsCompanion
    extends UpdateCompanion<CharacterAgentBinding> {
  final Value<String> sessionId;
  final Value<String> storyLineId;
  final Value<String> characterId;
  final Value<String> cardRevisionId;
  final Value<String> modelId;
  final Value<String> presetJson;
  final Value<int> revision;
  final Value<DateTime> createdAt;
  final Value<DateTime> updatedAt;
  final Value<int> rowid;
  const CharacterAgentBindingsCompanion({
    this.sessionId = const Value.absent(),
    this.storyLineId = const Value.absent(),
    this.characterId = const Value.absent(),
    this.cardRevisionId = const Value.absent(),
    this.modelId = const Value.absent(),
    this.presetJson = const Value.absent(),
    this.revision = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  CharacterAgentBindingsCompanion.insert({
    required String sessionId,
    required String storyLineId,
    required String characterId,
    required String cardRevisionId,
    required String modelId,
    this.presetJson = const Value.absent(),
    this.revision = const Value.absent(),
    required DateTime createdAt,
    required DateTime updatedAt,
    this.rowid = const Value.absent(),
  })  : sessionId = Value(sessionId),
        storyLineId = Value(storyLineId),
        characterId = Value(characterId),
        cardRevisionId = Value(cardRevisionId),
        modelId = Value(modelId),
        createdAt = Value(createdAt),
        updatedAt = Value(updatedAt);
  static Insertable<CharacterAgentBinding> custom({
    Expression<String>? sessionId,
    Expression<String>? storyLineId,
    Expression<String>? characterId,
    Expression<String>? cardRevisionId,
    Expression<String>? modelId,
    Expression<String>? presetJson,
    Expression<int>? revision,
    Expression<DateTime>? createdAt,
    Expression<DateTime>? updatedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (sessionId != null) 'session_id': sessionId,
      if (storyLineId != null) 'story_line_id': storyLineId,
      if (characterId != null) 'character_id': characterId,
      if (cardRevisionId != null) 'card_revision_id': cardRevisionId,
      if (modelId != null) 'model_id': modelId,
      if (presetJson != null) 'preset_json': presetJson,
      if (revision != null) 'revision': revision,
      if (createdAt != null) 'created_at': createdAt,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  CharacterAgentBindingsCompanion copyWith(
      {Value<String>? sessionId,
      Value<String>? storyLineId,
      Value<String>? characterId,
      Value<String>? cardRevisionId,
      Value<String>? modelId,
      Value<String>? presetJson,
      Value<int>? revision,
      Value<DateTime>? createdAt,
      Value<DateTime>? updatedAt,
      Value<int>? rowid}) {
    return CharacterAgentBindingsCompanion(
      sessionId: sessionId ?? this.sessionId,
      storyLineId: storyLineId ?? this.storyLineId,
      characterId: characterId ?? this.characterId,
      cardRevisionId: cardRevisionId ?? this.cardRevisionId,
      modelId: modelId ?? this.modelId,
      presetJson: presetJson ?? this.presetJson,
      revision: revision ?? this.revision,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (sessionId.present) {
      map['session_id'] = Variable<String>(sessionId.value);
    }
    if (storyLineId.present) {
      map['story_line_id'] = Variable<String>(storyLineId.value);
    }
    if (characterId.present) {
      map['character_id'] = Variable<String>(characterId.value);
    }
    if (cardRevisionId.present) {
      map['card_revision_id'] = Variable<String>(cardRevisionId.value);
    }
    if (modelId.present) {
      map['model_id'] = Variable<String>(modelId.value);
    }
    if (presetJson.present) {
      map['preset_json'] = Variable<String>(presetJson.value);
    }
    if (revision.present) {
      map['revision'] = Variable<int>(revision.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<DateTime>(updatedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('CharacterAgentBindingsCompanion(')
          ..write('sessionId: $sessionId, ')
          ..write('storyLineId: $storyLineId, ')
          ..write('characterId: $characterId, ')
          ..write('cardRevisionId: $cardRevisionId, ')
          ..write('modelId: $modelId, ')
          ..write('presetJson: $presetJson, ')
          ..write('revision: $revision, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $CharacterAgentStatesTable extends CharacterAgentStates
    with TableInfo<$CharacterAgentStatesTable, CharacterAgentState> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $CharacterAgentStatesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _sessionIdMeta =
      const VerificationMeta('sessionId');
  @override
  late final GeneratedColumn<String> sessionId = GeneratedColumn<String>(
      'session_id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _storyLineIdMeta =
      const VerificationMeta('storyLineId');
  @override
  late final GeneratedColumn<String> storyLineId = GeneratedColumn<String>(
      'story_line_id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _characterIdMeta =
      const VerificationMeta('characterId');
  @override
  late final GeneratedColumn<String> characterId = GeneratedColumn<String>(
      'character_id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _stateJsonMeta =
      const VerificationMeta('stateJson');
  @override
  late final GeneratedColumn<String> stateJson = GeneratedColumn<String>(
      'state_json', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: false,
      defaultValue: const Constant('{}'));
  static const VerificationMeta _revisionMeta =
      const VerificationMeta('revision');
  @override
  late final GeneratedColumn<int> revision = GeneratedColumn<int>(
      'revision', aliasedName, false,
      type: DriftSqlType.int,
      requiredDuringInsert: false,
      defaultValue: const Constant(0));
  static const VerificationMeta _effectiveHistoryRevisionMeta =
      const VerificationMeta('effectiveHistoryRevision');
  @override
  late final GeneratedColumn<int> effectiveHistoryRevision =
      GeneratedColumn<int>('effective_history_revision', aliasedName, false,
          type: DriftSqlType.int,
          requiredDuringInsert: false,
          defaultValue: const Constant(0));
  static const VerificationMeta _effectiveHistoryDigestMeta =
      const VerificationMeta('effectiveHistoryDigest');
  @override
  late final GeneratedColumn<String> effectiveHistoryDigest =
      GeneratedColumn<String>('effective_history_digest', aliasedName, false,
          type: DriftSqlType.string,
          requiredDuringInsert: false,
          defaultValue: const Constant(''));
  static const VerificationMeta _authorizationDigestMeta =
      const VerificationMeta('authorizationDigest');
  @override
  late final GeneratedColumn<String> authorizationDigest =
      GeneratedColumn<String>('authorization_digest', aliasedName, true,
          type: DriftSqlType.string, requiredDuringInsert: false);
  static const VerificationMeta _createdAtMeta =
      const VerificationMeta('createdAt');
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
      'created_at', aliasedName, false,
      type: DriftSqlType.dateTime, requiredDuringInsert: true);
  static const VerificationMeta _updatedAtMeta =
      const VerificationMeta('updatedAt');
  @override
  late final GeneratedColumn<DateTime> updatedAt = GeneratedColumn<DateTime>(
      'updated_at', aliasedName, false,
      type: DriftSqlType.dateTime, requiredDuringInsert: true);
  @override
  List<GeneratedColumn> get $columns => [
        sessionId,
        storyLineId,
        characterId,
        stateJson,
        revision,
        effectiveHistoryRevision,
        effectiveHistoryDigest,
        authorizationDigest,
        createdAt,
        updatedAt
      ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'character_agent_states';
  @override
  VerificationContext validateIntegrity(
      Insertable<CharacterAgentState> instance,
      {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('session_id')) {
      context.handle(_sessionIdMeta,
          sessionId.isAcceptableOrUnknown(data['session_id']!, _sessionIdMeta));
    } else if (isInserting) {
      context.missing(_sessionIdMeta);
    }
    if (data.containsKey('story_line_id')) {
      context.handle(
          _storyLineIdMeta,
          storyLineId.isAcceptableOrUnknown(
              data['story_line_id']!, _storyLineIdMeta));
    } else if (isInserting) {
      context.missing(_storyLineIdMeta);
    }
    if (data.containsKey('character_id')) {
      context.handle(
          _characterIdMeta,
          characterId.isAcceptableOrUnknown(
              data['character_id']!, _characterIdMeta));
    } else if (isInserting) {
      context.missing(_characterIdMeta);
    }
    if (data.containsKey('state_json')) {
      context.handle(_stateJsonMeta,
          stateJson.isAcceptableOrUnknown(data['state_json']!, _stateJsonMeta));
    }
    if (data.containsKey('revision')) {
      context.handle(_revisionMeta,
          revision.isAcceptableOrUnknown(data['revision']!, _revisionMeta));
    }
    if (data.containsKey('effective_history_revision')) {
      context.handle(
          _effectiveHistoryRevisionMeta,
          effectiveHistoryRevision.isAcceptableOrUnknown(
              data['effective_history_revision']!,
              _effectiveHistoryRevisionMeta));
    }
    if (data.containsKey('effective_history_digest')) {
      context.handle(
          _effectiveHistoryDigestMeta,
          effectiveHistoryDigest.isAcceptableOrUnknown(
              data['effective_history_digest']!, _effectiveHistoryDigestMeta));
    }
    if (data.containsKey('authorization_digest')) {
      context.handle(
          _authorizationDigestMeta,
          authorizationDigest.isAcceptableOrUnknown(
              data['authorization_digest']!, _authorizationDigestMeta));
    }
    if (data.containsKey('created_at')) {
      context.handle(_createdAtMeta,
          createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta));
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    if (data.containsKey('updated_at')) {
      context.handle(_updatedAtMeta,
          updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta));
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {sessionId, storyLineId, characterId};
  @override
  CharacterAgentState map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return CharacterAgentState(
      sessionId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}session_id'])!,
      storyLineId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}story_line_id'])!,
      characterId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}character_id'])!,
      stateJson: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}state_json'])!,
      revision: attachedDatabase.typeMapping
          .read(DriftSqlType.int, data['${effectivePrefix}revision'])!,
      effectiveHistoryRevision: attachedDatabase.typeMapping.read(
          DriftSqlType.int,
          data['${effectivePrefix}effective_history_revision'])!,
      effectiveHistoryDigest: attachedDatabase.typeMapping.read(
          DriftSqlType.string,
          data['${effectivePrefix}effective_history_digest'])!,
      authorizationDigest: attachedDatabase.typeMapping.read(
          DriftSqlType.string, data['${effectivePrefix}authorization_digest']),
      createdAt: attachedDatabase.typeMapping
          .read(DriftSqlType.dateTime, data['${effectivePrefix}created_at'])!,
      updatedAt: attachedDatabase.typeMapping
          .read(DriftSqlType.dateTime, data['${effectivePrefix}updated_at'])!,
    );
  }

  @override
  $CharacterAgentStatesTable createAlias(String alias) {
    return $CharacterAgentStatesTable(attachedDatabase, alias);
  }
}

class CharacterAgentState extends DataClass
    implements Insertable<CharacterAgentState> {
  final String sessionId;
  final String storyLineId;
  final String characterId;
  final String stateJson;
  final int revision;
  final int effectiveHistoryRevision;
  final String effectiveHistoryDigest;
  final String? authorizationDigest;
  final DateTime createdAt;
  final DateTime updatedAt;
  const CharacterAgentState(
      {required this.sessionId,
      required this.storyLineId,
      required this.characterId,
      required this.stateJson,
      required this.revision,
      required this.effectiveHistoryRevision,
      required this.effectiveHistoryDigest,
      this.authorizationDigest,
      required this.createdAt,
      required this.updatedAt});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['session_id'] = Variable<String>(sessionId);
    map['story_line_id'] = Variable<String>(storyLineId);
    map['character_id'] = Variable<String>(characterId);
    map['state_json'] = Variable<String>(stateJson);
    map['revision'] = Variable<int>(revision);
    map['effective_history_revision'] = Variable<int>(effectiveHistoryRevision);
    map['effective_history_digest'] = Variable<String>(effectiveHistoryDigest);
    if (!nullToAbsent || authorizationDigest != null) {
      map['authorization_digest'] = Variable<String>(authorizationDigest);
    }
    map['created_at'] = Variable<DateTime>(createdAt);
    map['updated_at'] = Variable<DateTime>(updatedAt);
    return map;
  }

  CharacterAgentStatesCompanion toCompanion(bool nullToAbsent) {
    return CharacterAgentStatesCompanion(
      sessionId: Value(sessionId),
      storyLineId: Value(storyLineId),
      characterId: Value(characterId),
      stateJson: Value(stateJson),
      revision: Value(revision),
      effectiveHistoryRevision: Value(effectiveHistoryRevision),
      effectiveHistoryDigest: Value(effectiveHistoryDigest),
      authorizationDigest: authorizationDigest == null && nullToAbsent
          ? const Value.absent()
          : Value(authorizationDigest),
      createdAt: Value(createdAt),
      updatedAt: Value(updatedAt),
    );
  }

  factory CharacterAgentState.fromJson(Map<String, dynamic> json,
      {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return CharacterAgentState(
      sessionId: serializer.fromJson<String>(json['sessionId']),
      storyLineId: serializer.fromJson<String>(json['storyLineId']),
      characterId: serializer.fromJson<String>(json['characterId']),
      stateJson: serializer.fromJson<String>(json['stateJson']),
      revision: serializer.fromJson<int>(json['revision']),
      effectiveHistoryRevision:
          serializer.fromJson<int>(json['effectiveHistoryRevision']),
      effectiveHistoryDigest:
          serializer.fromJson<String>(json['effectiveHistoryDigest']),
      authorizationDigest:
          serializer.fromJson<String?>(json['authorizationDigest']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
      updatedAt: serializer.fromJson<DateTime>(json['updatedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'sessionId': serializer.toJson<String>(sessionId),
      'storyLineId': serializer.toJson<String>(storyLineId),
      'characterId': serializer.toJson<String>(characterId),
      'stateJson': serializer.toJson<String>(stateJson),
      'revision': serializer.toJson<int>(revision),
      'effectiveHistoryRevision':
          serializer.toJson<int>(effectiveHistoryRevision),
      'effectiveHistoryDigest':
          serializer.toJson<String>(effectiveHistoryDigest),
      'authorizationDigest': serializer.toJson<String?>(authorizationDigest),
      'createdAt': serializer.toJson<DateTime>(createdAt),
      'updatedAt': serializer.toJson<DateTime>(updatedAt),
    };
  }

  CharacterAgentState copyWith(
          {String? sessionId,
          String? storyLineId,
          String? characterId,
          String? stateJson,
          int? revision,
          int? effectiveHistoryRevision,
          String? effectiveHistoryDigest,
          Value<String?> authorizationDigest = const Value.absent(),
          DateTime? createdAt,
          DateTime? updatedAt}) =>
      CharacterAgentState(
        sessionId: sessionId ?? this.sessionId,
        storyLineId: storyLineId ?? this.storyLineId,
        characterId: characterId ?? this.characterId,
        stateJson: stateJson ?? this.stateJson,
        revision: revision ?? this.revision,
        effectiveHistoryRevision:
            effectiveHistoryRevision ?? this.effectiveHistoryRevision,
        effectiveHistoryDigest:
            effectiveHistoryDigest ?? this.effectiveHistoryDigest,
        authorizationDigest: authorizationDigest.present
            ? authorizationDigest.value
            : this.authorizationDigest,
        createdAt: createdAt ?? this.createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
      );
  CharacterAgentState copyWithCompanion(CharacterAgentStatesCompanion data) {
    return CharacterAgentState(
      sessionId: data.sessionId.present ? data.sessionId.value : this.sessionId,
      storyLineId:
          data.storyLineId.present ? data.storyLineId.value : this.storyLineId,
      characterId:
          data.characterId.present ? data.characterId.value : this.characterId,
      stateJson: data.stateJson.present ? data.stateJson.value : this.stateJson,
      revision: data.revision.present ? data.revision.value : this.revision,
      effectiveHistoryRevision: data.effectiveHistoryRevision.present
          ? data.effectiveHistoryRevision.value
          : this.effectiveHistoryRevision,
      effectiveHistoryDigest: data.effectiveHistoryDigest.present
          ? data.effectiveHistoryDigest.value
          : this.effectiveHistoryDigest,
      authorizationDigest: data.authorizationDigest.present
          ? data.authorizationDigest.value
          : this.authorizationDigest,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('CharacterAgentState(')
          ..write('sessionId: $sessionId, ')
          ..write('storyLineId: $storyLineId, ')
          ..write('characterId: $characterId, ')
          ..write('stateJson: $stateJson, ')
          ..write('revision: $revision, ')
          ..write('effectiveHistoryRevision: $effectiveHistoryRevision, ')
          ..write('effectiveHistoryDigest: $effectiveHistoryDigest, ')
          ..write('authorizationDigest: $authorizationDigest, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
      sessionId,
      storyLineId,
      characterId,
      stateJson,
      revision,
      effectiveHistoryRevision,
      effectiveHistoryDigest,
      authorizationDigest,
      createdAt,
      updatedAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is CharacterAgentState &&
          other.sessionId == this.sessionId &&
          other.storyLineId == this.storyLineId &&
          other.characterId == this.characterId &&
          other.stateJson == this.stateJson &&
          other.revision == this.revision &&
          other.effectiveHistoryRevision == this.effectiveHistoryRevision &&
          other.effectiveHistoryDigest == this.effectiveHistoryDigest &&
          other.authorizationDigest == this.authorizationDigest &&
          other.createdAt == this.createdAt &&
          other.updatedAt == this.updatedAt);
}

class CharacterAgentStatesCompanion
    extends UpdateCompanion<CharacterAgentState> {
  final Value<String> sessionId;
  final Value<String> storyLineId;
  final Value<String> characterId;
  final Value<String> stateJson;
  final Value<int> revision;
  final Value<int> effectiveHistoryRevision;
  final Value<String> effectiveHistoryDigest;
  final Value<String?> authorizationDigest;
  final Value<DateTime> createdAt;
  final Value<DateTime> updatedAt;
  final Value<int> rowid;
  const CharacterAgentStatesCompanion({
    this.sessionId = const Value.absent(),
    this.storyLineId = const Value.absent(),
    this.characterId = const Value.absent(),
    this.stateJson = const Value.absent(),
    this.revision = const Value.absent(),
    this.effectiveHistoryRevision = const Value.absent(),
    this.effectiveHistoryDigest = const Value.absent(),
    this.authorizationDigest = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  CharacterAgentStatesCompanion.insert({
    required String sessionId,
    required String storyLineId,
    required String characterId,
    this.stateJson = const Value.absent(),
    this.revision = const Value.absent(),
    this.effectiveHistoryRevision = const Value.absent(),
    this.effectiveHistoryDigest = const Value.absent(),
    this.authorizationDigest = const Value.absent(),
    required DateTime createdAt,
    required DateTime updatedAt,
    this.rowid = const Value.absent(),
  })  : sessionId = Value(sessionId),
        storyLineId = Value(storyLineId),
        characterId = Value(characterId),
        createdAt = Value(createdAt),
        updatedAt = Value(updatedAt);
  static Insertable<CharacterAgentState> custom({
    Expression<String>? sessionId,
    Expression<String>? storyLineId,
    Expression<String>? characterId,
    Expression<String>? stateJson,
    Expression<int>? revision,
    Expression<int>? effectiveHistoryRevision,
    Expression<String>? effectiveHistoryDigest,
    Expression<String>? authorizationDigest,
    Expression<DateTime>? createdAt,
    Expression<DateTime>? updatedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (sessionId != null) 'session_id': sessionId,
      if (storyLineId != null) 'story_line_id': storyLineId,
      if (characterId != null) 'character_id': characterId,
      if (stateJson != null) 'state_json': stateJson,
      if (revision != null) 'revision': revision,
      if (effectiveHistoryRevision != null)
        'effective_history_revision': effectiveHistoryRevision,
      if (effectiveHistoryDigest != null)
        'effective_history_digest': effectiveHistoryDigest,
      if (authorizationDigest != null)
        'authorization_digest': authorizationDigest,
      if (createdAt != null) 'created_at': createdAt,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  CharacterAgentStatesCompanion copyWith(
      {Value<String>? sessionId,
      Value<String>? storyLineId,
      Value<String>? characterId,
      Value<String>? stateJson,
      Value<int>? revision,
      Value<int>? effectiveHistoryRevision,
      Value<String>? effectiveHistoryDigest,
      Value<String?>? authorizationDigest,
      Value<DateTime>? createdAt,
      Value<DateTime>? updatedAt,
      Value<int>? rowid}) {
    return CharacterAgentStatesCompanion(
      sessionId: sessionId ?? this.sessionId,
      storyLineId: storyLineId ?? this.storyLineId,
      characterId: characterId ?? this.characterId,
      stateJson: stateJson ?? this.stateJson,
      revision: revision ?? this.revision,
      effectiveHistoryRevision:
          effectiveHistoryRevision ?? this.effectiveHistoryRevision,
      effectiveHistoryDigest:
          effectiveHistoryDigest ?? this.effectiveHistoryDigest,
      authorizationDigest: authorizationDigest ?? this.authorizationDigest,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (sessionId.present) {
      map['session_id'] = Variable<String>(sessionId.value);
    }
    if (storyLineId.present) {
      map['story_line_id'] = Variable<String>(storyLineId.value);
    }
    if (characterId.present) {
      map['character_id'] = Variable<String>(characterId.value);
    }
    if (stateJson.present) {
      map['state_json'] = Variable<String>(stateJson.value);
    }
    if (revision.present) {
      map['revision'] = Variable<int>(revision.value);
    }
    if (effectiveHistoryRevision.present) {
      map['effective_history_revision'] =
          Variable<int>(effectiveHistoryRevision.value);
    }
    if (effectiveHistoryDigest.present) {
      map['effective_history_digest'] =
          Variable<String>(effectiveHistoryDigest.value);
    }
    if (authorizationDigest.present) {
      map['authorization_digest'] = Variable<String>(authorizationDigest.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<DateTime>(updatedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('CharacterAgentStatesCompanion(')
          ..write('sessionId: $sessionId, ')
          ..write('storyLineId: $storyLineId, ')
          ..write('characterId: $characterId, ')
          ..write('stateJson: $stateJson, ')
          ..write('revision: $revision, ')
          ..write('effectiveHistoryRevision: $effectiveHistoryRevision, ')
          ..write('effectiveHistoryDigest: $effectiveHistoryDigest, ')
          ..write('authorizationDigest: $authorizationDigest, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $CharacterPrivateSummariesTable extends CharacterPrivateSummaries
    with TableInfo<$CharacterPrivateSummariesTable, CharacterPrivateSummary> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $CharacterPrivateSummariesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _sessionIdMeta =
      const VerificationMeta('sessionId');
  @override
  late final GeneratedColumn<String> sessionId = GeneratedColumn<String>(
      'session_id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _storyLineIdMeta =
      const VerificationMeta('storyLineId');
  @override
  late final GeneratedColumn<String> storyLineId = GeneratedColumn<String>(
      'story_line_id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _characterIdMeta =
      const VerificationMeta('characterId');
  @override
  late final GeneratedColumn<String> characterId = GeneratedColumn<String>(
      'character_id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _privateSummaryMeta =
      const VerificationMeta('privateSummary');
  @override
  late final GeneratedColumn<String> privateSummary = GeneratedColumn<String>(
      'private_summary', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: false,
      defaultValue: const Constant(''));
  static const VerificationMeta _summaryCursorMessageIdMeta =
      const VerificationMeta('summaryCursorMessageId');
  @override
  late final GeneratedColumn<String> summaryCursorMessageId =
      GeneratedColumn<String>('summary_cursor_message_id', aliasedName, true,
          type: DriftSqlType.string, requiredDuringInsert: false);
  static const VerificationMeta _summaryCursorRowidMeta =
      const VerificationMeta('summaryCursorRowid');
  @override
  late final GeneratedColumn<int> summaryCursorRowid = GeneratedColumn<int>(
      'summary_cursor_rowid', aliasedName, true,
      type: DriftSqlType.int, requiredDuringInsert: false);
  static const VerificationMeta _summaryRevisionMeta =
      const VerificationMeta('summaryRevision');
  @override
  late final GeneratedColumn<int> summaryRevision = GeneratedColumn<int>(
      'summary_revision', aliasedName, false,
      type: DriftSqlType.int,
      requiredDuringInsert: false,
      defaultValue: const Constant(0));
  static const VerificationMeta _revisionMeta =
      const VerificationMeta('revision');
  @override
  late final GeneratedColumn<int> revision = GeneratedColumn<int>(
      'revision', aliasedName, false,
      type: DriftSqlType.int,
      requiredDuringInsert: false,
      defaultValue: const Constant(0));
  static const VerificationMeta _effectiveHistoryRevisionMeta =
      const VerificationMeta('effectiveHistoryRevision');
  @override
  late final GeneratedColumn<int> effectiveHistoryRevision =
      GeneratedColumn<int>('effective_history_revision', aliasedName, false,
          type: DriftSqlType.int,
          requiredDuringInsert: false,
          defaultValue: const Constant(0));
  static const VerificationMeta _effectiveHistoryDigestMeta =
      const VerificationMeta('effectiveHistoryDigest');
  @override
  late final GeneratedColumn<String> effectiveHistoryDigest =
      GeneratedColumn<String>('effective_history_digest', aliasedName, false,
          type: DriftSqlType.string,
          requiredDuringInsert: false,
          defaultValue: const Constant(''));
  static const VerificationMeta _summaryPrefixMessageIdMeta =
      const VerificationMeta('summaryPrefixMessageId');
  @override
  late final GeneratedColumn<String> summaryPrefixMessageId =
      GeneratedColumn<String>('summary_prefix_message_id', aliasedName, true,
          type: DriftSqlType.string, requiredDuringInsert: false);
  static const VerificationMeta _summaryPrefixRowidMeta =
      const VerificationMeta('summaryPrefixRowid');
  @override
  late final GeneratedColumn<int> summaryPrefixRowid = GeneratedColumn<int>(
      'summary_prefix_rowid', aliasedName, true,
      type: DriftSqlType.int, requiredDuringInsert: false);
  static const VerificationMeta _summaryPrefixDigestMeta =
      const VerificationMeta('summaryPrefixDigest');
  @override
  late final GeneratedColumn<String> summaryPrefixDigest =
      GeneratedColumn<String>('summary_prefix_digest', aliasedName, true,
          type: DriftSqlType.string, requiredDuringInsert: false);
  static const VerificationMeta _authorizationDigestMeta =
      const VerificationMeta('authorizationDigest');
  @override
  late final GeneratedColumn<String> authorizationDigest =
      GeneratedColumn<String>('authorization_digest', aliasedName, true,
          type: DriftSqlType.string, requiredDuringInsert: false);
  static const VerificationMeta _nonAppendRevisionMeta =
      const VerificationMeta('nonAppendRevision');
  @override
  late final GeneratedColumn<int> nonAppendRevision = GeneratedColumn<int>(
      'non_append_revision', aliasedName, true,
      type: DriftSqlType.int, requiredDuringInsert: false);
  static const VerificationMeta _createdAtMeta =
      const VerificationMeta('createdAt');
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
      'created_at', aliasedName, false,
      type: DriftSqlType.dateTime, requiredDuringInsert: true);
  static const VerificationMeta _updatedAtMeta =
      const VerificationMeta('updatedAt');
  @override
  late final GeneratedColumn<DateTime> updatedAt = GeneratedColumn<DateTime>(
      'updated_at', aliasedName, false,
      type: DriftSqlType.dateTime, requiredDuringInsert: true);
  @override
  List<GeneratedColumn> get $columns => [
        sessionId,
        storyLineId,
        characterId,
        privateSummary,
        summaryCursorMessageId,
        summaryCursorRowid,
        summaryRevision,
        revision,
        effectiveHistoryRevision,
        effectiveHistoryDigest,
        summaryPrefixMessageId,
        summaryPrefixRowid,
        summaryPrefixDigest,
        authorizationDigest,
        nonAppendRevision,
        createdAt,
        updatedAt
      ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'character_private_summaries';
  @override
  VerificationContext validateIntegrity(
      Insertable<CharacterPrivateSummary> instance,
      {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('session_id')) {
      context.handle(_sessionIdMeta,
          sessionId.isAcceptableOrUnknown(data['session_id']!, _sessionIdMeta));
    } else if (isInserting) {
      context.missing(_sessionIdMeta);
    }
    if (data.containsKey('story_line_id')) {
      context.handle(
          _storyLineIdMeta,
          storyLineId.isAcceptableOrUnknown(
              data['story_line_id']!, _storyLineIdMeta));
    } else if (isInserting) {
      context.missing(_storyLineIdMeta);
    }
    if (data.containsKey('character_id')) {
      context.handle(
          _characterIdMeta,
          characterId.isAcceptableOrUnknown(
              data['character_id']!, _characterIdMeta));
    } else if (isInserting) {
      context.missing(_characterIdMeta);
    }
    if (data.containsKey('private_summary')) {
      context.handle(
          _privateSummaryMeta,
          privateSummary.isAcceptableOrUnknown(
              data['private_summary']!, _privateSummaryMeta));
    }
    if (data.containsKey('summary_cursor_message_id')) {
      context.handle(
          _summaryCursorMessageIdMeta,
          summaryCursorMessageId.isAcceptableOrUnknown(
              data['summary_cursor_message_id']!, _summaryCursorMessageIdMeta));
    }
    if (data.containsKey('summary_cursor_rowid')) {
      context.handle(
          _summaryCursorRowidMeta,
          summaryCursorRowid.isAcceptableOrUnknown(
              data['summary_cursor_rowid']!, _summaryCursorRowidMeta));
    }
    if (data.containsKey('summary_revision')) {
      context.handle(
          _summaryRevisionMeta,
          summaryRevision.isAcceptableOrUnknown(
              data['summary_revision']!, _summaryRevisionMeta));
    }
    if (data.containsKey('revision')) {
      context.handle(_revisionMeta,
          revision.isAcceptableOrUnknown(data['revision']!, _revisionMeta));
    }
    if (data.containsKey('effective_history_revision')) {
      context.handle(
          _effectiveHistoryRevisionMeta,
          effectiveHistoryRevision.isAcceptableOrUnknown(
              data['effective_history_revision']!,
              _effectiveHistoryRevisionMeta));
    }
    if (data.containsKey('effective_history_digest')) {
      context.handle(
          _effectiveHistoryDigestMeta,
          effectiveHistoryDigest.isAcceptableOrUnknown(
              data['effective_history_digest']!, _effectiveHistoryDigestMeta));
    }
    if (data.containsKey('summary_prefix_message_id')) {
      context.handle(
          _summaryPrefixMessageIdMeta,
          summaryPrefixMessageId.isAcceptableOrUnknown(
              data['summary_prefix_message_id']!, _summaryPrefixMessageIdMeta));
    }
    if (data.containsKey('summary_prefix_rowid')) {
      context.handle(
          _summaryPrefixRowidMeta,
          summaryPrefixRowid.isAcceptableOrUnknown(
              data['summary_prefix_rowid']!, _summaryPrefixRowidMeta));
    }
    if (data.containsKey('summary_prefix_digest')) {
      context.handle(
          _summaryPrefixDigestMeta,
          summaryPrefixDigest.isAcceptableOrUnknown(
              data['summary_prefix_digest']!, _summaryPrefixDigestMeta));
    }
    if (data.containsKey('authorization_digest')) {
      context.handle(
          _authorizationDigestMeta,
          authorizationDigest.isAcceptableOrUnknown(
              data['authorization_digest']!, _authorizationDigestMeta));
    }
    if (data.containsKey('non_append_revision')) {
      context.handle(
          _nonAppendRevisionMeta,
          nonAppendRevision.isAcceptableOrUnknown(
              data['non_append_revision']!, _nonAppendRevisionMeta));
    }
    if (data.containsKey('created_at')) {
      context.handle(_createdAtMeta,
          createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta));
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    if (data.containsKey('updated_at')) {
      context.handle(_updatedAtMeta,
          updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta));
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {sessionId, storyLineId, characterId};
  @override
  CharacterPrivateSummary map(Map<String, dynamic> data,
      {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return CharacterPrivateSummary(
      sessionId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}session_id'])!,
      storyLineId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}story_line_id'])!,
      characterId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}character_id'])!,
      privateSummary: attachedDatabase.typeMapping.read(
          DriftSqlType.string, data['${effectivePrefix}private_summary'])!,
      summaryCursorMessageId: attachedDatabase.typeMapping.read(
          DriftSqlType.string,
          data['${effectivePrefix}summary_cursor_message_id']),
      summaryCursorRowid: attachedDatabase.typeMapping.read(
          DriftSqlType.int, data['${effectivePrefix}summary_cursor_rowid']),
      summaryRevision: attachedDatabase.typeMapping
          .read(DriftSqlType.int, data['${effectivePrefix}summary_revision'])!,
      revision: attachedDatabase.typeMapping
          .read(DriftSqlType.int, data['${effectivePrefix}revision'])!,
      effectiveHistoryRevision: attachedDatabase.typeMapping.read(
          DriftSqlType.int,
          data['${effectivePrefix}effective_history_revision'])!,
      effectiveHistoryDigest: attachedDatabase.typeMapping.read(
          DriftSqlType.string,
          data['${effectivePrefix}effective_history_digest'])!,
      summaryPrefixMessageId: attachedDatabase.typeMapping.read(
          DriftSqlType.string,
          data['${effectivePrefix}summary_prefix_message_id']),
      summaryPrefixRowid: attachedDatabase.typeMapping.read(
          DriftSqlType.int, data['${effectivePrefix}summary_prefix_rowid']),
      summaryPrefixDigest: attachedDatabase.typeMapping.read(
          DriftSqlType.string, data['${effectivePrefix}summary_prefix_digest']),
      authorizationDigest: attachedDatabase.typeMapping.read(
          DriftSqlType.string, data['${effectivePrefix}authorization_digest']),
      nonAppendRevision: attachedDatabase.typeMapping.read(
          DriftSqlType.int, data['${effectivePrefix}non_append_revision']),
      createdAt: attachedDatabase.typeMapping
          .read(DriftSqlType.dateTime, data['${effectivePrefix}created_at'])!,
      updatedAt: attachedDatabase.typeMapping
          .read(DriftSqlType.dateTime, data['${effectivePrefix}updated_at'])!,
    );
  }

  @override
  $CharacterPrivateSummariesTable createAlias(String alias) {
    return $CharacterPrivateSummariesTable(attachedDatabase, alias);
  }
}

class CharacterPrivateSummary extends DataClass
    implements Insertable<CharacterPrivateSummary> {
  final String sessionId;
  final String storyLineId;
  final String characterId;
  final String privateSummary;
  final String? summaryCursorMessageId;
  final int? summaryCursorRowid;
  final int summaryRevision;
  final int revision;
  final int effectiveHistoryRevision;
  final String effectiveHistoryDigest;
  final String? summaryPrefixMessageId;
  final int? summaryPrefixRowid;
  final String? summaryPrefixDigest;
  final String? authorizationDigest;
  final int? nonAppendRevision;
  final DateTime createdAt;
  final DateTime updatedAt;
  const CharacterPrivateSummary(
      {required this.sessionId,
      required this.storyLineId,
      required this.characterId,
      required this.privateSummary,
      this.summaryCursorMessageId,
      this.summaryCursorRowid,
      required this.summaryRevision,
      required this.revision,
      required this.effectiveHistoryRevision,
      required this.effectiveHistoryDigest,
      this.summaryPrefixMessageId,
      this.summaryPrefixRowid,
      this.summaryPrefixDigest,
      this.authorizationDigest,
      this.nonAppendRevision,
      required this.createdAt,
      required this.updatedAt});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['session_id'] = Variable<String>(sessionId);
    map['story_line_id'] = Variable<String>(storyLineId);
    map['character_id'] = Variable<String>(characterId);
    map['private_summary'] = Variable<String>(privateSummary);
    if (!nullToAbsent || summaryCursorMessageId != null) {
      map['summary_cursor_message_id'] =
          Variable<String>(summaryCursorMessageId);
    }
    if (!nullToAbsent || summaryCursorRowid != null) {
      map['summary_cursor_rowid'] = Variable<int>(summaryCursorRowid);
    }
    map['summary_revision'] = Variable<int>(summaryRevision);
    map['revision'] = Variable<int>(revision);
    map['effective_history_revision'] = Variable<int>(effectiveHistoryRevision);
    map['effective_history_digest'] = Variable<String>(effectiveHistoryDigest);
    if (!nullToAbsent || summaryPrefixMessageId != null) {
      map['summary_prefix_message_id'] =
          Variable<String>(summaryPrefixMessageId);
    }
    if (!nullToAbsent || summaryPrefixRowid != null) {
      map['summary_prefix_rowid'] = Variable<int>(summaryPrefixRowid);
    }
    if (!nullToAbsent || summaryPrefixDigest != null) {
      map['summary_prefix_digest'] = Variable<String>(summaryPrefixDigest);
    }
    if (!nullToAbsent || authorizationDigest != null) {
      map['authorization_digest'] = Variable<String>(authorizationDigest);
    }
    if (!nullToAbsent || nonAppendRevision != null) {
      map['non_append_revision'] = Variable<int>(nonAppendRevision);
    }
    map['created_at'] = Variable<DateTime>(createdAt);
    map['updated_at'] = Variable<DateTime>(updatedAt);
    return map;
  }

  CharacterPrivateSummariesCompanion toCompanion(bool nullToAbsent) {
    return CharacterPrivateSummariesCompanion(
      sessionId: Value(sessionId),
      storyLineId: Value(storyLineId),
      characterId: Value(characterId),
      privateSummary: Value(privateSummary),
      summaryCursorMessageId: summaryCursorMessageId == null && nullToAbsent
          ? const Value.absent()
          : Value(summaryCursorMessageId),
      summaryCursorRowid: summaryCursorRowid == null && nullToAbsent
          ? const Value.absent()
          : Value(summaryCursorRowid),
      summaryRevision: Value(summaryRevision),
      revision: Value(revision),
      effectiveHistoryRevision: Value(effectiveHistoryRevision),
      effectiveHistoryDigest: Value(effectiveHistoryDigest),
      summaryPrefixMessageId: summaryPrefixMessageId == null && nullToAbsent
          ? const Value.absent()
          : Value(summaryPrefixMessageId),
      summaryPrefixRowid: summaryPrefixRowid == null && nullToAbsent
          ? const Value.absent()
          : Value(summaryPrefixRowid),
      summaryPrefixDigest: summaryPrefixDigest == null && nullToAbsent
          ? const Value.absent()
          : Value(summaryPrefixDigest),
      authorizationDigest: authorizationDigest == null && nullToAbsent
          ? const Value.absent()
          : Value(authorizationDigest),
      nonAppendRevision: nonAppendRevision == null && nullToAbsent
          ? const Value.absent()
          : Value(nonAppendRevision),
      createdAt: Value(createdAt),
      updatedAt: Value(updatedAt),
    );
  }

  factory CharacterPrivateSummary.fromJson(Map<String, dynamic> json,
      {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return CharacterPrivateSummary(
      sessionId: serializer.fromJson<String>(json['sessionId']),
      storyLineId: serializer.fromJson<String>(json['storyLineId']),
      characterId: serializer.fromJson<String>(json['characterId']),
      privateSummary: serializer.fromJson<String>(json['privateSummary']),
      summaryCursorMessageId:
          serializer.fromJson<String?>(json['summaryCursorMessageId']),
      summaryCursorRowid: serializer.fromJson<int?>(json['summaryCursorRowid']),
      summaryRevision: serializer.fromJson<int>(json['summaryRevision']),
      revision: serializer.fromJson<int>(json['revision']),
      effectiveHistoryRevision:
          serializer.fromJson<int>(json['effectiveHistoryRevision']),
      effectiveHistoryDigest:
          serializer.fromJson<String>(json['effectiveHistoryDigest']),
      summaryPrefixMessageId:
          serializer.fromJson<String?>(json['summaryPrefixMessageId']),
      summaryPrefixRowid: serializer.fromJson<int?>(json['summaryPrefixRowid']),
      summaryPrefixDigest:
          serializer.fromJson<String?>(json['summaryPrefixDigest']),
      authorizationDigest:
          serializer.fromJson<String?>(json['authorizationDigest']),
      nonAppendRevision: serializer.fromJson<int?>(json['nonAppendRevision']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
      updatedAt: serializer.fromJson<DateTime>(json['updatedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'sessionId': serializer.toJson<String>(sessionId),
      'storyLineId': serializer.toJson<String>(storyLineId),
      'characterId': serializer.toJson<String>(characterId),
      'privateSummary': serializer.toJson<String>(privateSummary),
      'summaryCursorMessageId':
          serializer.toJson<String?>(summaryCursorMessageId),
      'summaryCursorRowid': serializer.toJson<int?>(summaryCursorRowid),
      'summaryRevision': serializer.toJson<int>(summaryRevision),
      'revision': serializer.toJson<int>(revision),
      'effectiveHistoryRevision':
          serializer.toJson<int>(effectiveHistoryRevision),
      'effectiveHistoryDigest':
          serializer.toJson<String>(effectiveHistoryDigest),
      'summaryPrefixMessageId':
          serializer.toJson<String?>(summaryPrefixMessageId),
      'summaryPrefixRowid': serializer.toJson<int?>(summaryPrefixRowid),
      'summaryPrefixDigest': serializer.toJson<String?>(summaryPrefixDigest),
      'authorizationDigest': serializer.toJson<String?>(authorizationDigest),
      'nonAppendRevision': serializer.toJson<int?>(nonAppendRevision),
      'createdAt': serializer.toJson<DateTime>(createdAt),
      'updatedAt': serializer.toJson<DateTime>(updatedAt),
    };
  }

  CharacterPrivateSummary copyWith(
          {String? sessionId,
          String? storyLineId,
          String? characterId,
          String? privateSummary,
          Value<String?> summaryCursorMessageId = const Value.absent(),
          Value<int?> summaryCursorRowid = const Value.absent(),
          int? summaryRevision,
          int? revision,
          int? effectiveHistoryRevision,
          String? effectiveHistoryDigest,
          Value<String?> summaryPrefixMessageId = const Value.absent(),
          Value<int?> summaryPrefixRowid = const Value.absent(),
          Value<String?> summaryPrefixDigest = const Value.absent(),
          Value<String?> authorizationDigest = const Value.absent(),
          Value<int?> nonAppendRevision = const Value.absent(),
          DateTime? createdAt,
          DateTime? updatedAt}) =>
      CharacterPrivateSummary(
        sessionId: sessionId ?? this.sessionId,
        storyLineId: storyLineId ?? this.storyLineId,
        characterId: characterId ?? this.characterId,
        privateSummary: privateSummary ?? this.privateSummary,
        summaryCursorMessageId: summaryCursorMessageId.present
            ? summaryCursorMessageId.value
            : this.summaryCursorMessageId,
        summaryCursorRowid: summaryCursorRowid.present
            ? summaryCursorRowid.value
            : this.summaryCursorRowid,
        summaryRevision: summaryRevision ?? this.summaryRevision,
        revision: revision ?? this.revision,
        effectiveHistoryRevision:
            effectiveHistoryRevision ?? this.effectiveHistoryRevision,
        effectiveHistoryDigest:
            effectiveHistoryDigest ?? this.effectiveHistoryDigest,
        summaryPrefixMessageId: summaryPrefixMessageId.present
            ? summaryPrefixMessageId.value
            : this.summaryPrefixMessageId,
        summaryPrefixRowid: summaryPrefixRowid.present
            ? summaryPrefixRowid.value
            : this.summaryPrefixRowid,
        summaryPrefixDigest: summaryPrefixDigest.present
            ? summaryPrefixDigest.value
            : this.summaryPrefixDigest,
        authorizationDigest: authorizationDigest.present
            ? authorizationDigest.value
            : this.authorizationDigest,
        nonAppendRevision: nonAppendRevision.present
            ? nonAppendRevision.value
            : this.nonAppendRevision,
        createdAt: createdAt ?? this.createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
      );
  CharacterPrivateSummary copyWithCompanion(
      CharacterPrivateSummariesCompanion data) {
    return CharacterPrivateSummary(
      sessionId: data.sessionId.present ? data.sessionId.value : this.sessionId,
      storyLineId:
          data.storyLineId.present ? data.storyLineId.value : this.storyLineId,
      characterId:
          data.characterId.present ? data.characterId.value : this.characterId,
      privateSummary: data.privateSummary.present
          ? data.privateSummary.value
          : this.privateSummary,
      summaryCursorMessageId: data.summaryCursorMessageId.present
          ? data.summaryCursorMessageId.value
          : this.summaryCursorMessageId,
      summaryCursorRowid: data.summaryCursorRowid.present
          ? data.summaryCursorRowid.value
          : this.summaryCursorRowid,
      summaryRevision: data.summaryRevision.present
          ? data.summaryRevision.value
          : this.summaryRevision,
      revision: data.revision.present ? data.revision.value : this.revision,
      effectiveHistoryRevision: data.effectiveHistoryRevision.present
          ? data.effectiveHistoryRevision.value
          : this.effectiveHistoryRevision,
      effectiveHistoryDigest: data.effectiveHistoryDigest.present
          ? data.effectiveHistoryDigest.value
          : this.effectiveHistoryDigest,
      summaryPrefixMessageId: data.summaryPrefixMessageId.present
          ? data.summaryPrefixMessageId.value
          : this.summaryPrefixMessageId,
      summaryPrefixRowid: data.summaryPrefixRowid.present
          ? data.summaryPrefixRowid.value
          : this.summaryPrefixRowid,
      summaryPrefixDigest: data.summaryPrefixDigest.present
          ? data.summaryPrefixDigest.value
          : this.summaryPrefixDigest,
      authorizationDigest: data.authorizationDigest.present
          ? data.authorizationDigest.value
          : this.authorizationDigest,
      nonAppendRevision: data.nonAppendRevision.present
          ? data.nonAppendRevision.value
          : this.nonAppendRevision,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('CharacterPrivateSummary(')
          ..write('sessionId: $sessionId, ')
          ..write('storyLineId: $storyLineId, ')
          ..write('characterId: $characterId, ')
          ..write('privateSummary: $privateSummary, ')
          ..write('summaryCursorMessageId: $summaryCursorMessageId, ')
          ..write('summaryCursorRowid: $summaryCursorRowid, ')
          ..write('summaryRevision: $summaryRevision, ')
          ..write('revision: $revision, ')
          ..write('effectiveHistoryRevision: $effectiveHistoryRevision, ')
          ..write('effectiveHistoryDigest: $effectiveHistoryDigest, ')
          ..write('summaryPrefixMessageId: $summaryPrefixMessageId, ')
          ..write('summaryPrefixRowid: $summaryPrefixRowid, ')
          ..write('summaryPrefixDigest: $summaryPrefixDigest, ')
          ..write('authorizationDigest: $authorizationDigest, ')
          ..write('nonAppendRevision: $nonAppendRevision, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
      sessionId,
      storyLineId,
      characterId,
      privateSummary,
      summaryCursorMessageId,
      summaryCursorRowid,
      summaryRevision,
      revision,
      effectiveHistoryRevision,
      effectiveHistoryDigest,
      summaryPrefixMessageId,
      summaryPrefixRowid,
      summaryPrefixDigest,
      authorizationDigest,
      nonAppendRevision,
      createdAt,
      updatedAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is CharacterPrivateSummary &&
          other.sessionId == this.sessionId &&
          other.storyLineId == this.storyLineId &&
          other.characterId == this.characterId &&
          other.privateSummary == this.privateSummary &&
          other.summaryCursorMessageId == this.summaryCursorMessageId &&
          other.summaryCursorRowid == this.summaryCursorRowid &&
          other.summaryRevision == this.summaryRevision &&
          other.revision == this.revision &&
          other.effectiveHistoryRevision == this.effectiveHistoryRevision &&
          other.effectiveHistoryDigest == this.effectiveHistoryDigest &&
          other.summaryPrefixMessageId == this.summaryPrefixMessageId &&
          other.summaryPrefixRowid == this.summaryPrefixRowid &&
          other.summaryPrefixDigest == this.summaryPrefixDigest &&
          other.authorizationDigest == this.authorizationDigest &&
          other.nonAppendRevision == this.nonAppendRevision &&
          other.createdAt == this.createdAt &&
          other.updatedAt == this.updatedAt);
}

class CharacterPrivateSummariesCompanion
    extends UpdateCompanion<CharacterPrivateSummary> {
  final Value<String> sessionId;
  final Value<String> storyLineId;
  final Value<String> characterId;
  final Value<String> privateSummary;
  final Value<String?> summaryCursorMessageId;
  final Value<int?> summaryCursorRowid;
  final Value<int> summaryRevision;
  final Value<int> revision;
  final Value<int> effectiveHistoryRevision;
  final Value<String> effectiveHistoryDigest;
  final Value<String?> summaryPrefixMessageId;
  final Value<int?> summaryPrefixRowid;
  final Value<String?> summaryPrefixDigest;
  final Value<String?> authorizationDigest;
  final Value<int?> nonAppendRevision;
  final Value<DateTime> createdAt;
  final Value<DateTime> updatedAt;
  final Value<int> rowid;
  const CharacterPrivateSummariesCompanion({
    this.sessionId = const Value.absent(),
    this.storyLineId = const Value.absent(),
    this.characterId = const Value.absent(),
    this.privateSummary = const Value.absent(),
    this.summaryCursorMessageId = const Value.absent(),
    this.summaryCursorRowid = const Value.absent(),
    this.summaryRevision = const Value.absent(),
    this.revision = const Value.absent(),
    this.effectiveHistoryRevision = const Value.absent(),
    this.effectiveHistoryDigest = const Value.absent(),
    this.summaryPrefixMessageId = const Value.absent(),
    this.summaryPrefixRowid = const Value.absent(),
    this.summaryPrefixDigest = const Value.absent(),
    this.authorizationDigest = const Value.absent(),
    this.nonAppendRevision = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  CharacterPrivateSummariesCompanion.insert({
    required String sessionId,
    required String storyLineId,
    required String characterId,
    this.privateSummary = const Value.absent(),
    this.summaryCursorMessageId = const Value.absent(),
    this.summaryCursorRowid = const Value.absent(),
    this.summaryRevision = const Value.absent(),
    this.revision = const Value.absent(),
    this.effectiveHistoryRevision = const Value.absent(),
    this.effectiveHistoryDigest = const Value.absent(),
    this.summaryPrefixMessageId = const Value.absent(),
    this.summaryPrefixRowid = const Value.absent(),
    this.summaryPrefixDigest = const Value.absent(),
    this.authorizationDigest = const Value.absent(),
    this.nonAppendRevision = const Value.absent(),
    required DateTime createdAt,
    required DateTime updatedAt,
    this.rowid = const Value.absent(),
  })  : sessionId = Value(sessionId),
        storyLineId = Value(storyLineId),
        characterId = Value(characterId),
        createdAt = Value(createdAt),
        updatedAt = Value(updatedAt);
  static Insertable<CharacterPrivateSummary> custom({
    Expression<String>? sessionId,
    Expression<String>? storyLineId,
    Expression<String>? characterId,
    Expression<String>? privateSummary,
    Expression<String>? summaryCursorMessageId,
    Expression<int>? summaryCursorRowid,
    Expression<int>? summaryRevision,
    Expression<int>? revision,
    Expression<int>? effectiveHistoryRevision,
    Expression<String>? effectiveHistoryDigest,
    Expression<String>? summaryPrefixMessageId,
    Expression<int>? summaryPrefixRowid,
    Expression<String>? summaryPrefixDigest,
    Expression<String>? authorizationDigest,
    Expression<int>? nonAppendRevision,
    Expression<DateTime>? createdAt,
    Expression<DateTime>? updatedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (sessionId != null) 'session_id': sessionId,
      if (storyLineId != null) 'story_line_id': storyLineId,
      if (characterId != null) 'character_id': characterId,
      if (privateSummary != null) 'private_summary': privateSummary,
      if (summaryCursorMessageId != null)
        'summary_cursor_message_id': summaryCursorMessageId,
      if (summaryCursorRowid != null)
        'summary_cursor_rowid': summaryCursorRowid,
      if (summaryRevision != null) 'summary_revision': summaryRevision,
      if (revision != null) 'revision': revision,
      if (effectiveHistoryRevision != null)
        'effective_history_revision': effectiveHistoryRevision,
      if (effectiveHistoryDigest != null)
        'effective_history_digest': effectiveHistoryDigest,
      if (summaryPrefixMessageId != null)
        'summary_prefix_message_id': summaryPrefixMessageId,
      if (summaryPrefixRowid != null)
        'summary_prefix_rowid': summaryPrefixRowid,
      if (summaryPrefixDigest != null)
        'summary_prefix_digest': summaryPrefixDigest,
      if (authorizationDigest != null)
        'authorization_digest': authorizationDigest,
      if (nonAppendRevision != null) 'non_append_revision': nonAppendRevision,
      if (createdAt != null) 'created_at': createdAt,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  CharacterPrivateSummariesCompanion copyWith(
      {Value<String>? sessionId,
      Value<String>? storyLineId,
      Value<String>? characterId,
      Value<String>? privateSummary,
      Value<String?>? summaryCursorMessageId,
      Value<int?>? summaryCursorRowid,
      Value<int>? summaryRevision,
      Value<int>? revision,
      Value<int>? effectiveHistoryRevision,
      Value<String>? effectiveHistoryDigest,
      Value<String?>? summaryPrefixMessageId,
      Value<int?>? summaryPrefixRowid,
      Value<String?>? summaryPrefixDigest,
      Value<String?>? authorizationDigest,
      Value<int?>? nonAppendRevision,
      Value<DateTime>? createdAt,
      Value<DateTime>? updatedAt,
      Value<int>? rowid}) {
    return CharacterPrivateSummariesCompanion(
      sessionId: sessionId ?? this.sessionId,
      storyLineId: storyLineId ?? this.storyLineId,
      characterId: characterId ?? this.characterId,
      privateSummary: privateSummary ?? this.privateSummary,
      summaryCursorMessageId:
          summaryCursorMessageId ?? this.summaryCursorMessageId,
      summaryCursorRowid: summaryCursorRowid ?? this.summaryCursorRowid,
      summaryRevision: summaryRevision ?? this.summaryRevision,
      revision: revision ?? this.revision,
      effectiveHistoryRevision:
          effectiveHistoryRevision ?? this.effectiveHistoryRevision,
      effectiveHistoryDigest:
          effectiveHistoryDigest ?? this.effectiveHistoryDigest,
      summaryPrefixMessageId:
          summaryPrefixMessageId ?? this.summaryPrefixMessageId,
      summaryPrefixRowid: summaryPrefixRowid ?? this.summaryPrefixRowid,
      summaryPrefixDigest: summaryPrefixDigest ?? this.summaryPrefixDigest,
      authorizationDigest: authorizationDigest ?? this.authorizationDigest,
      nonAppendRevision: nonAppendRevision ?? this.nonAppendRevision,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (sessionId.present) {
      map['session_id'] = Variable<String>(sessionId.value);
    }
    if (storyLineId.present) {
      map['story_line_id'] = Variable<String>(storyLineId.value);
    }
    if (characterId.present) {
      map['character_id'] = Variable<String>(characterId.value);
    }
    if (privateSummary.present) {
      map['private_summary'] = Variable<String>(privateSummary.value);
    }
    if (summaryCursorMessageId.present) {
      map['summary_cursor_message_id'] =
          Variable<String>(summaryCursorMessageId.value);
    }
    if (summaryCursorRowid.present) {
      map['summary_cursor_rowid'] = Variable<int>(summaryCursorRowid.value);
    }
    if (summaryRevision.present) {
      map['summary_revision'] = Variable<int>(summaryRevision.value);
    }
    if (revision.present) {
      map['revision'] = Variable<int>(revision.value);
    }
    if (effectiveHistoryRevision.present) {
      map['effective_history_revision'] =
          Variable<int>(effectiveHistoryRevision.value);
    }
    if (effectiveHistoryDigest.present) {
      map['effective_history_digest'] =
          Variable<String>(effectiveHistoryDigest.value);
    }
    if (summaryPrefixMessageId.present) {
      map['summary_prefix_message_id'] =
          Variable<String>(summaryPrefixMessageId.value);
    }
    if (summaryPrefixRowid.present) {
      map['summary_prefix_rowid'] = Variable<int>(summaryPrefixRowid.value);
    }
    if (summaryPrefixDigest.present) {
      map['summary_prefix_digest'] =
          Variable<String>(summaryPrefixDigest.value);
    }
    if (authorizationDigest.present) {
      map['authorization_digest'] = Variable<String>(authorizationDigest.value);
    }
    if (nonAppendRevision.present) {
      map['non_append_revision'] = Variable<int>(nonAppendRevision.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<DateTime>(updatedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('CharacterPrivateSummariesCompanion(')
          ..write('sessionId: $sessionId, ')
          ..write('storyLineId: $storyLineId, ')
          ..write('characterId: $characterId, ')
          ..write('privateSummary: $privateSummary, ')
          ..write('summaryCursorMessageId: $summaryCursorMessageId, ')
          ..write('summaryCursorRowid: $summaryCursorRowid, ')
          ..write('summaryRevision: $summaryRevision, ')
          ..write('revision: $revision, ')
          ..write('effectiveHistoryRevision: $effectiveHistoryRevision, ')
          ..write('effectiveHistoryDigest: $effectiveHistoryDigest, ')
          ..write('summaryPrefixMessageId: $summaryPrefixMessageId, ')
          ..write('summaryPrefixRowid: $summaryPrefixRowid, ')
          ..write('summaryPrefixDigest: $summaryPrefixDigest, ')
          ..write('authorizationDigest: $authorizationDigest, ')
          ..write('nonAppendRevision: $nonAppendRevision, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $ConversationPublicSummariesTable extends ConversationPublicSummaries
    with
        TableInfo<$ConversationPublicSummariesTable,
            ConversationPublicSummary> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ConversationPublicSummariesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _sessionIdMeta =
      const VerificationMeta('sessionId');
  @override
  late final GeneratedColumn<String> sessionId = GeneratedColumn<String>(
      'session_id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _storyLineIdMeta =
      const VerificationMeta('storyLineId');
  @override
  late final GeneratedColumn<String> storyLineId = GeneratedColumn<String>(
      'story_line_id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _summaryMeta =
      const VerificationMeta('summary');
  @override
  late final GeneratedColumn<String> summary = GeneratedColumn<String>(
      'summary', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: false,
      defaultValue: const Constant(''));
  static const VerificationMeta _summaryCursorMessageIdMeta =
      const VerificationMeta('summaryCursorMessageId');
  @override
  late final GeneratedColumn<String> summaryCursorMessageId =
      GeneratedColumn<String>('summary_cursor_message_id', aliasedName, true,
          type: DriftSqlType.string, requiredDuringInsert: false);
  static const VerificationMeta _summaryCursorRowidMeta =
      const VerificationMeta('summaryCursorRowid');
  @override
  late final GeneratedColumn<int> summaryCursorRowid = GeneratedColumn<int>(
      'summary_cursor_rowid', aliasedName, true,
      type: DriftSqlType.int, requiredDuringInsert: false);
  static const VerificationMeta _summaryRevisionMeta =
      const VerificationMeta('summaryRevision');
  @override
  late final GeneratedColumn<int> summaryRevision = GeneratedColumn<int>(
      'summary_revision', aliasedName, false,
      type: DriftSqlType.int,
      requiredDuringInsert: false,
      defaultValue: const Constant(0));
  static const VerificationMeta _effectiveHistoryRevisionMeta =
      const VerificationMeta('effectiveHistoryRevision');
  @override
  late final GeneratedColumn<int> effectiveHistoryRevision =
      GeneratedColumn<int>('effective_history_revision', aliasedName, false,
          type: DriftSqlType.int,
          requiredDuringInsert: false,
          defaultValue: const Constant(0));
  static const VerificationMeta _effectiveHistoryDigestMeta =
      const VerificationMeta('effectiveHistoryDigest');
  @override
  late final GeneratedColumn<String> effectiveHistoryDigest =
      GeneratedColumn<String>('effective_history_digest', aliasedName, false,
          type: DriftSqlType.string,
          requiredDuringInsert: false,
          defaultValue: const Constant(''));
  static const VerificationMeta _summaryPrefixMessageIdMeta =
      const VerificationMeta('summaryPrefixMessageId');
  @override
  late final GeneratedColumn<String> summaryPrefixMessageId =
      GeneratedColumn<String>('summary_prefix_message_id', aliasedName, true,
          type: DriftSqlType.string, requiredDuringInsert: false);
  static const VerificationMeta _summaryPrefixRowidMeta =
      const VerificationMeta('summaryPrefixRowid');
  @override
  late final GeneratedColumn<int> summaryPrefixRowid = GeneratedColumn<int>(
      'summary_prefix_rowid', aliasedName, true,
      type: DriftSqlType.int, requiredDuringInsert: false);
  static const VerificationMeta _summaryPrefixDigestMeta =
      const VerificationMeta('summaryPrefixDigest');
  @override
  late final GeneratedColumn<String> summaryPrefixDigest =
      GeneratedColumn<String>('summary_prefix_digest', aliasedName, true,
          type: DriftSqlType.string, requiredDuringInsert: false);
  static const VerificationMeta _revisionMeta =
      const VerificationMeta('revision');
  @override
  late final GeneratedColumn<int> revision = GeneratedColumn<int>(
      'revision', aliasedName, false,
      type: DriftSqlType.int,
      requiredDuringInsert: false,
      defaultValue: const Constant(0));
  static const VerificationMeta _nonAppendRevisionMeta =
      const VerificationMeta('nonAppendRevision');
  @override
  late final GeneratedColumn<int> nonAppendRevision = GeneratedColumn<int>(
      'non_append_revision', aliasedName, true,
      type: DriftSqlType.int, requiredDuringInsert: false);
  static const VerificationMeta _createdAtMeta =
      const VerificationMeta('createdAt');
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
      'created_at', aliasedName, false,
      type: DriftSqlType.dateTime, requiredDuringInsert: true);
  static const VerificationMeta _updatedAtMeta =
      const VerificationMeta('updatedAt');
  @override
  late final GeneratedColumn<DateTime> updatedAt = GeneratedColumn<DateTime>(
      'updated_at', aliasedName, false,
      type: DriftSqlType.dateTime, requiredDuringInsert: true);
  @override
  List<GeneratedColumn> get $columns => [
        sessionId,
        storyLineId,
        summary,
        summaryCursorMessageId,
        summaryCursorRowid,
        summaryRevision,
        effectiveHistoryRevision,
        effectiveHistoryDigest,
        summaryPrefixMessageId,
        summaryPrefixRowid,
        summaryPrefixDigest,
        revision,
        nonAppendRevision,
        createdAt,
        updatedAt
      ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'conversation_public_summaries';
  @override
  VerificationContext validateIntegrity(
      Insertable<ConversationPublicSummary> instance,
      {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('session_id')) {
      context.handle(_sessionIdMeta,
          sessionId.isAcceptableOrUnknown(data['session_id']!, _sessionIdMeta));
    } else if (isInserting) {
      context.missing(_sessionIdMeta);
    }
    if (data.containsKey('story_line_id')) {
      context.handle(
          _storyLineIdMeta,
          storyLineId.isAcceptableOrUnknown(
              data['story_line_id']!, _storyLineIdMeta));
    } else if (isInserting) {
      context.missing(_storyLineIdMeta);
    }
    if (data.containsKey('summary')) {
      context.handle(_summaryMeta,
          summary.isAcceptableOrUnknown(data['summary']!, _summaryMeta));
    }
    if (data.containsKey('summary_cursor_message_id')) {
      context.handle(
          _summaryCursorMessageIdMeta,
          summaryCursorMessageId.isAcceptableOrUnknown(
              data['summary_cursor_message_id']!, _summaryCursorMessageIdMeta));
    }
    if (data.containsKey('summary_cursor_rowid')) {
      context.handle(
          _summaryCursorRowidMeta,
          summaryCursorRowid.isAcceptableOrUnknown(
              data['summary_cursor_rowid']!, _summaryCursorRowidMeta));
    }
    if (data.containsKey('summary_revision')) {
      context.handle(
          _summaryRevisionMeta,
          summaryRevision.isAcceptableOrUnknown(
              data['summary_revision']!, _summaryRevisionMeta));
    }
    if (data.containsKey('effective_history_revision')) {
      context.handle(
          _effectiveHistoryRevisionMeta,
          effectiveHistoryRevision.isAcceptableOrUnknown(
              data['effective_history_revision']!,
              _effectiveHistoryRevisionMeta));
    }
    if (data.containsKey('effective_history_digest')) {
      context.handle(
          _effectiveHistoryDigestMeta,
          effectiveHistoryDigest.isAcceptableOrUnknown(
              data['effective_history_digest']!, _effectiveHistoryDigestMeta));
    }
    if (data.containsKey('summary_prefix_message_id')) {
      context.handle(
          _summaryPrefixMessageIdMeta,
          summaryPrefixMessageId.isAcceptableOrUnknown(
              data['summary_prefix_message_id']!, _summaryPrefixMessageIdMeta));
    }
    if (data.containsKey('summary_prefix_rowid')) {
      context.handle(
          _summaryPrefixRowidMeta,
          summaryPrefixRowid.isAcceptableOrUnknown(
              data['summary_prefix_rowid']!, _summaryPrefixRowidMeta));
    }
    if (data.containsKey('summary_prefix_digest')) {
      context.handle(
          _summaryPrefixDigestMeta,
          summaryPrefixDigest.isAcceptableOrUnknown(
              data['summary_prefix_digest']!, _summaryPrefixDigestMeta));
    }
    if (data.containsKey('revision')) {
      context.handle(_revisionMeta,
          revision.isAcceptableOrUnknown(data['revision']!, _revisionMeta));
    }
    if (data.containsKey('non_append_revision')) {
      context.handle(
          _nonAppendRevisionMeta,
          nonAppendRevision.isAcceptableOrUnknown(
              data['non_append_revision']!, _nonAppendRevisionMeta));
    }
    if (data.containsKey('created_at')) {
      context.handle(_createdAtMeta,
          createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta));
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    if (data.containsKey('updated_at')) {
      context.handle(_updatedAtMeta,
          updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta));
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {sessionId, storyLineId};
  @override
  ConversationPublicSummary map(Map<String, dynamic> data,
      {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return ConversationPublicSummary(
      sessionId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}session_id'])!,
      storyLineId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}story_line_id'])!,
      summary: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}summary'])!,
      summaryCursorMessageId: attachedDatabase.typeMapping.read(
          DriftSqlType.string,
          data['${effectivePrefix}summary_cursor_message_id']),
      summaryCursorRowid: attachedDatabase.typeMapping.read(
          DriftSqlType.int, data['${effectivePrefix}summary_cursor_rowid']),
      summaryRevision: attachedDatabase.typeMapping
          .read(DriftSqlType.int, data['${effectivePrefix}summary_revision'])!,
      effectiveHistoryRevision: attachedDatabase.typeMapping.read(
          DriftSqlType.int,
          data['${effectivePrefix}effective_history_revision'])!,
      effectiveHistoryDigest: attachedDatabase.typeMapping.read(
          DriftSqlType.string,
          data['${effectivePrefix}effective_history_digest'])!,
      summaryPrefixMessageId: attachedDatabase.typeMapping.read(
          DriftSqlType.string,
          data['${effectivePrefix}summary_prefix_message_id']),
      summaryPrefixRowid: attachedDatabase.typeMapping.read(
          DriftSqlType.int, data['${effectivePrefix}summary_prefix_rowid']),
      summaryPrefixDigest: attachedDatabase.typeMapping.read(
          DriftSqlType.string, data['${effectivePrefix}summary_prefix_digest']),
      revision: attachedDatabase.typeMapping
          .read(DriftSqlType.int, data['${effectivePrefix}revision'])!,
      nonAppendRevision: attachedDatabase.typeMapping.read(
          DriftSqlType.int, data['${effectivePrefix}non_append_revision']),
      createdAt: attachedDatabase.typeMapping
          .read(DriftSqlType.dateTime, data['${effectivePrefix}created_at'])!,
      updatedAt: attachedDatabase.typeMapping
          .read(DriftSqlType.dateTime, data['${effectivePrefix}updated_at'])!,
    );
  }

  @override
  $ConversationPublicSummariesTable createAlias(String alias) {
    return $ConversationPublicSummariesTable(attachedDatabase, alias);
  }
}

class ConversationPublicSummary extends DataClass
    implements Insertable<ConversationPublicSummary> {
  final String sessionId;
  final String storyLineId;
  final String summary;
  final String? summaryCursorMessageId;
  final int? summaryCursorRowid;
  final int summaryRevision;
  final int effectiveHistoryRevision;
  final String effectiveHistoryDigest;
  final String? summaryPrefixMessageId;
  final int? summaryPrefixRowid;
  final String? summaryPrefixDigest;
  final int revision;
  final int? nonAppendRevision;
  final DateTime createdAt;
  final DateTime updatedAt;
  const ConversationPublicSummary(
      {required this.sessionId,
      required this.storyLineId,
      required this.summary,
      this.summaryCursorMessageId,
      this.summaryCursorRowid,
      required this.summaryRevision,
      required this.effectiveHistoryRevision,
      required this.effectiveHistoryDigest,
      this.summaryPrefixMessageId,
      this.summaryPrefixRowid,
      this.summaryPrefixDigest,
      required this.revision,
      this.nonAppendRevision,
      required this.createdAt,
      required this.updatedAt});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['session_id'] = Variable<String>(sessionId);
    map['story_line_id'] = Variable<String>(storyLineId);
    map['summary'] = Variable<String>(summary);
    if (!nullToAbsent || summaryCursorMessageId != null) {
      map['summary_cursor_message_id'] =
          Variable<String>(summaryCursorMessageId);
    }
    if (!nullToAbsent || summaryCursorRowid != null) {
      map['summary_cursor_rowid'] = Variable<int>(summaryCursorRowid);
    }
    map['summary_revision'] = Variable<int>(summaryRevision);
    map['effective_history_revision'] = Variable<int>(effectiveHistoryRevision);
    map['effective_history_digest'] = Variable<String>(effectiveHistoryDigest);
    if (!nullToAbsent || summaryPrefixMessageId != null) {
      map['summary_prefix_message_id'] =
          Variable<String>(summaryPrefixMessageId);
    }
    if (!nullToAbsent || summaryPrefixRowid != null) {
      map['summary_prefix_rowid'] = Variable<int>(summaryPrefixRowid);
    }
    if (!nullToAbsent || summaryPrefixDigest != null) {
      map['summary_prefix_digest'] = Variable<String>(summaryPrefixDigest);
    }
    map['revision'] = Variable<int>(revision);
    if (!nullToAbsent || nonAppendRevision != null) {
      map['non_append_revision'] = Variable<int>(nonAppendRevision);
    }
    map['created_at'] = Variable<DateTime>(createdAt);
    map['updated_at'] = Variable<DateTime>(updatedAt);
    return map;
  }

  ConversationPublicSummariesCompanion toCompanion(bool nullToAbsent) {
    return ConversationPublicSummariesCompanion(
      sessionId: Value(sessionId),
      storyLineId: Value(storyLineId),
      summary: Value(summary),
      summaryCursorMessageId: summaryCursorMessageId == null && nullToAbsent
          ? const Value.absent()
          : Value(summaryCursorMessageId),
      summaryCursorRowid: summaryCursorRowid == null && nullToAbsent
          ? const Value.absent()
          : Value(summaryCursorRowid),
      summaryRevision: Value(summaryRevision),
      effectiveHistoryRevision: Value(effectiveHistoryRevision),
      effectiveHistoryDigest: Value(effectiveHistoryDigest),
      summaryPrefixMessageId: summaryPrefixMessageId == null && nullToAbsent
          ? const Value.absent()
          : Value(summaryPrefixMessageId),
      summaryPrefixRowid: summaryPrefixRowid == null && nullToAbsent
          ? const Value.absent()
          : Value(summaryPrefixRowid),
      summaryPrefixDigest: summaryPrefixDigest == null && nullToAbsent
          ? const Value.absent()
          : Value(summaryPrefixDigest),
      revision: Value(revision),
      nonAppendRevision: nonAppendRevision == null && nullToAbsent
          ? const Value.absent()
          : Value(nonAppendRevision),
      createdAt: Value(createdAt),
      updatedAt: Value(updatedAt),
    );
  }

  factory ConversationPublicSummary.fromJson(Map<String, dynamic> json,
      {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return ConversationPublicSummary(
      sessionId: serializer.fromJson<String>(json['sessionId']),
      storyLineId: serializer.fromJson<String>(json['storyLineId']),
      summary: serializer.fromJson<String>(json['summary']),
      summaryCursorMessageId:
          serializer.fromJson<String?>(json['summaryCursorMessageId']),
      summaryCursorRowid: serializer.fromJson<int?>(json['summaryCursorRowid']),
      summaryRevision: serializer.fromJson<int>(json['summaryRevision']),
      effectiveHistoryRevision:
          serializer.fromJson<int>(json['effectiveHistoryRevision']),
      effectiveHistoryDigest:
          serializer.fromJson<String>(json['effectiveHistoryDigest']),
      summaryPrefixMessageId:
          serializer.fromJson<String?>(json['summaryPrefixMessageId']),
      summaryPrefixRowid: serializer.fromJson<int?>(json['summaryPrefixRowid']),
      summaryPrefixDigest:
          serializer.fromJson<String?>(json['summaryPrefixDigest']),
      revision: serializer.fromJson<int>(json['revision']),
      nonAppendRevision: serializer.fromJson<int?>(json['nonAppendRevision']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
      updatedAt: serializer.fromJson<DateTime>(json['updatedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'sessionId': serializer.toJson<String>(sessionId),
      'storyLineId': serializer.toJson<String>(storyLineId),
      'summary': serializer.toJson<String>(summary),
      'summaryCursorMessageId':
          serializer.toJson<String?>(summaryCursorMessageId),
      'summaryCursorRowid': serializer.toJson<int?>(summaryCursorRowid),
      'summaryRevision': serializer.toJson<int>(summaryRevision),
      'effectiveHistoryRevision':
          serializer.toJson<int>(effectiveHistoryRevision),
      'effectiveHistoryDigest':
          serializer.toJson<String>(effectiveHistoryDigest),
      'summaryPrefixMessageId':
          serializer.toJson<String?>(summaryPrefixMessageId),
      'summaryPrefixRowid': serializer.toJson<int?>(summaryPrefixRowid),
      'summaryPrefixDigest': serializer.toJson<String?>(summaryPrefixDigest),
      'revision': serializer.toJson<int>(revision),
      'nonAppendRevision': serializer.toJson<int?>(nonAppendRevision),
      'createdAt': serializer.toJson<DateTime>(createdAt),
      'updatedAt': serializer.toJson<DateTime>(updatedAt),
    };
  }

  ConversationPublicSummary copyWith(
          {String? sessionId,
          String? storyLineId,
          String? summary,
          Value<String?> summaryCursorMessageId = const Value.absent(),
          Value<int?> summaryCursorRowid = const Value.absent(),
          int? summaryRevision,
          int? effectiveHistoryRevision,
          String? effectiveHistoryDigest,
          Value<String?> summaryPrefixMessageId = const Value.absent(),
          Value<int?> summaryPrefixRowid = const Value.absent(),
          Value<String?> summaryPrefixDigest = const Value.absent(),
          int? revision,
          Value<int?> nonAppendRevision = const Value.absent(),
          DateTime? createdAt,
          DateTime? updatedAt}) =>
      ConversationPublicSummary(
        sessionId: sessionId ?? this.sessionId,
        storyLineId: storyLineId ?? this.storyLineId,
        summary: summary ?? this.summary,
        summaryCursorMessageId: summaryCursorMessageId.present
            ? summaryCursorMessageId.value
            : this.summaryCursorMessageId,
        summaryCursorRowid: summaryCursorRowid.present
            ? summaryCursorRowid.value
            : this.summaryCursorRowid,
        summaryRevision: summaryRevision ?? this.summaryRevision,
        effectiveHistoryRevision:
            effectiveHistoryRevision ?? this.effectiveHistoryRevision,
        effectiveHistoryDigest:
            effectiveHistoryDigest ?? this.effectiveHistoryDigest,
        summaryPrefixMessageId: summaryPrefixMessageId.present
            ? summaryPrefixMessageId.value
            : this.summaryPrefixMessageId,
        summaryPrefixRowid: summaryPrefixRowid.present
            ? summaryPrefixRowid.value
            : this.summaryPrefixRowid,
        summaryPrefixDigest: summaryPrefixDigest.present
            ? summaryPrefixDigest.value
            : this.summaryPrefixDigest,
        revision: revision ?? this.revision,
        nonAppendRevision: nonAppendRevision.present
            ? nonAppendRevision.value
            : this.nonAppendRevision,
        createdAt: createdAt ?? this.createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
      );
  ConversationPublicSummary copyWithCompanion(
      ConversationPublicSummariesCompanion data) {
    return ConversationPublicSummary(
      sessionId: data.sessionId.present ? data.sessionId.value : this.sessionId,
      storyLineId:
          data.storyLineId.present ? data.storyLineId.value : this.storyLineId,
      summary: data.summary.present ? data.summary.value : this.summary,
      summaryCursorMessageId: data.summaryCursorMessageId.present
          ? data.summaryCursorMessageId.value
          : this.summaryCursorMessageId,
      summaryCursorRowid: data.summaryCursorRowid.present
          ? data.summaryCursorRowid.value
          : this.summaryCursorRowid,
      summaryRevision: data.summaryRevision.present
          ? data.summaryRevision.value
          : this.summaryRevision,
      effectiveHistoryRevision: data.effectiveHistoryRevision.present
          ? data.effectiveHistoryRevision.value
          : this.effectiveHistoryRevision,
      effectiveHistoryDigest: data.effectiveHistoryDigest.present
          ? data.effectiveHistoryDigest.value
          : this.effectiveHistoryDigest,
      summaryPrefixMessageId: data.summaryPrefixMessageId.present
          ? data.summaryPrefixMessageId.value
          : this.summaryPrefixMessageId,
      summaryPrefixRowid: data.summaryPrefixRowid.present
          ? data.summaryPrefixRowid.value
          : this.summaryPrefixRowid,
      summaryPrefixDigest: data.summaryPrefixDigest.present
          ? data.summaryPrefixDigest.value
          : this.summaryPrefixDigest,
      revision: data.revision.present ? data.revision.value : this.revision,
      nonAppendRevision: data.nonAppendRevision.present
          ? data.nonAppendRevision.value
          : this.nonAppendRevision,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('ConversationPublicSummary(')
          ..write('sessionId: $sessionId, ')
          ..write('storyLineId: $storyLineId, ')
          ..write('summary: $summary, ')
          ..write('summaryCursorMessageId: $summaryCursorMessageId, ')
          ..write('summaryCursorRowid: $summaryCursorRowid, ')
          ..write('summaryRevision: $summaryRevision, ')
          ..write('effectiveHistoryRevision: $effectiveHistoryRevision, ')
          ..write('effectiveHistoryDigest: $effectiveHistoryDigest, ')
          ..write('summaryPrefixMessageId: $summaryPrefixMessageId, ')
          ..write('summaryPrefixRowid: $summaryPrefixRowid, ')
          ..write('summaryPrefixDigest: $summaryPrefixDigest, ')
          ..write('revision: $revision, ')
          ..write('nonAppendRevision: $nonAppendRevision, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
      sessionId,
      storyLineId,
      summary,
      summaryCursorMessageId,
      summaryCursorRowid,
      summaryRevision,
      effectiveHistoryRevision,
      effectiveHistoryDigest,
      summaryPrefixMessageId,
      summaryPrefixRowid,
      summaryPrefixDigest,
      revision,
      nonAppendRevision,
      createdAt,
      updatedAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ConversationPublicSummary &&
          other.sessionId == this.sessionId &&
          other.storyLineId == this.storyLineId &&
          other.summary == this.summary &&
          other.summaryCursorMessageId == this.summaryCursorMessageId &&
          other.summaryCursorRowid == this.summaryCursorRowid &&
          other.summaryRevision == this.summaryRevision &&
          other.effectiveHistoryRevision == this.effectiveHistoryRevision &&
          other.effectiveHistoryDigest == this.effectiveHistoryDigest &&
          other.summaryPrefixMessageId == this.summaryPrefixMessageId &&
          other.summaryPrefixRowid == this.summaryPrefixRowid &&
          other.summaryPrefixDigest == this.summaryPrefixDigest &&
          other.revision == this.revision &&
          other.nonAppendRevision == this.nonAppendRevision &&
          other.createdAt == this.createdAt &&
          other.updatedAt == this.updatedAt);
}

class ConversationPublicSummariesCompanion
    extends UpdateCompanion<ConversationPublicSummary> {
  final Value<String> sessionId;
  final Value<String> storyLineId;
  final Value<String> summary;
  final Value<String?> summaryCursorMessageId;
  final Value<int?> summaryCursorRowid;
  final Value<int> summaryRevision;
  final Value<int> effectiveHistoryRevision;
  final Value<String> effectiveHistoryDigest;
  final Value<String?> summaryPrefixMessageId;
  final Value<int?> summaryPrefixRowid;
  final Value<String?> summaryPrefixDigest;
  final Value<int> revision;
  final Value<int?> nonAppendRevision;
  final Value<DateTime> createdAt;
  final Value<DateTime> updatedAt;
  final Value<int> rowid;
  const ConversationPublicSummariesCompanion({
    this.sessionId = const Value.absent(),
    this.storyLineId = const Value.absent(),
    this.summary = const Value.absent(),
    this.summaryCursorMessageId = const Value.absent(),
    this.summaryCursorRowid = const Value.absent(),
    this.summaryRevision = const Value.absent(),
    this.effectiveHistoryRevision = const Value.absent(),
    this.effectiveHistoryDigest = const Value.absent(),
    this.summaryPrefixMessageId = const Value.absent(),
    this.summaryPrefixRowid = const Value.absent(),
    this.summaryPrefixDigest = const Value.absent(),
    this.revision = const Value.absent(),
    this.nonAppendRevision = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  ConversationPublicSummariesCompanion.insert({
    required String sessionId,
    required String storyLineId,
    this.summary = const Value.absent(),
    this.summaryCursorMessageId = const Value.absent(),
    this.summaryCursorRowid = const Value.absent(),
    this.summaryRevision = const Value.absent(),
    this.effectiveHistoryRevision = const Value.absent(),
    this.effectiveHistoryDigest = const Value.absent(),
    this.summaryPrefixMessageId = const Value.absent(),
    this.summaryPrefixRowid = const Value.absent(),
    this.summaryPrefixDigest = const Value.absent(),
    this.revision = const Value.absent(),
    this.nonAppendRevision = const Value.absent(),
    required DateTime createdAt,
    required DateTime updatedAt,
    this.rowid = const Value.absent(),
  })  : sessionId = Value(sessionId),
        storyLineId = Value(storyLineId),
        createdAt = Value(createdAt),
        updatedAt = Value(updatedAt);
  static Insertable<ConversationPublicSummary> custom({
    Expression<String>? sessionId,
    Expression<String>? storyLineId,
    Expression<String>? summary,
    Expression<String>? summaryCursorMessageId,
    Expression<int>? summaryCursorRowid,
    Expression<int>? summaryRevision,
    Expression<int>? effectiveHistoryRevision,
    Expression<String>? effectiveHistoryDigest,
    Expression<String>? summaryPrefixMessageId,
    Expression<int>? summaryPrefixRowid,
    Expression<String>? summaryPrefixDigest,
    Expression<int>? revision,
    Expression<int>? nonAppendRevision,
    Expression<DateTime>? createdAt,
    Expression<DateTime>? updatedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (sessionId != null) 'session_id': sessionId,
      if (storyLineId != null) 'story_line_id': storyLineId,
      if (summary != null) 'summary': summary,
      if (summaryCursorMessageId != null)
        'summary_cursor_message_id': summaryCursorMessageId,
      if (summaryCursorRowid != null)
        'summary_cursor_rowid': summaryCursorRowid,
      if (summaryRevision != null) 'summary_revision': summaryRevision,
      if (effectiveHistoryRevision != null)
        'effective_history_revision': effectiveHistoryRevision,
      if (effectiveHistoryDigest != null)
        'effective_history_digest': effectiveHistoryDigest,
      if (summaryPrefixMessageId != null)
        'summary_prefix_message_id': summaryPrefixMessageId,
      if (summaryPrefixRowid != null)
        'summary_prefix_rowid': summaryPrefixRowid,
      if (summaryPrefixDigest != null)
        'summary_prefix_digest': summaryPrefixDigest,
      if (revision != null) 'revision': revision,
      if (nonAppendRevision != null) 'non_append_revision': nonAppendRevision,
      if (createdAt != null) 'created_at': createdAt,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  ConversationPublicSummariesCompanion copyWith(
      {Value<String>? sessionId,
      Value<String>? storyLineId,
      Value<String>? summary,
      Value<String?>? summaryCursorMessageId,
      Value<int?>? summaryCursorRowid,
      Value<int>? summaryRevision,
      Value<int>? effectiveHistoryRevision,
      Value<String>? effectiveHistoryDigest,
      Value<String?>? summaryPrefixMessageId,
      Value<int?>? summaryPrefixRowid,
      Value<String?>? summaryPrefixDigest,
      Value<int>? revision,
      Value<int?>? nonAppendRevision,
      Value<DateTime>? createdAt,
      Value<DateTime>? updatedAt,
      Value<int>? rowid}) {
    return ConversationPublicSummariesCompanion(
      sessionId: sessionId ?? this.sessionId,
      storyLineId: storyLineId ?? this.storyLineId,
      summary: summary ?? this.summary,
      summaryCursorMessageId:
          summaryCursorMessageId ?? this.summaryCursorMessageId,
      summaryCursorRowid: summaryCursorRowid ?? this.summaryCursorRowid,
      summaryRevision: summaryRevision ?? this.summaryRevision,
      effectiveHistoryRevision:
          effectiveHistoryRevision ?? this.effectiveHistoryRevision,
      effectiveHistoryDigest:
          effectiveHistoryDigest ?? this.effectiveHistoryDigest,
      summaryPrefixMessageId:
          summaryPrefixMessageId ?? this.summaryPrefixMessageId,
      summaryPrefixRowid: summaryPrefixRowid ?? this.summaryPrefixRowid,
      summaryPrefixDigest: summaryPrefixDigest ?? this.summaryPrefixDigest,
      revision: revision ?? this.revision,
      nonAppendRevision: nonAppendRevision ?? this.nonAppendRevision,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (sessionId.present) {
      map['session_id'] = Variable<String>(sessionId.value);
    }
    if (storyLineId.present) {
      map['story_line_id'] = Variable<String>(storyLineId.value);
    }
    if (summary.present) {
      map['summary'] = Variable<String>(summary.value);
    }
    if (summaryCursorMessageId.present) {
      map['summary_cursor_message_id'] =
          Variable<String>(summaryCursorMessageId.value);
    }
    if (summaryCursorRowid.present) {
      map['summary_cursor_rowid'] = Variable<int>(summaryCursorRowid.value);
    }
    if (summaryRevision.present) {
      map['summary_revision'] = Variable<int>(summaryRevision.value);
    }
    if (effectiveHistoryRevision.present) {
      map['effective_history_revision'] =
          Variable<int>(effectiveHistoryRevision.value);
    }
    if (effectiveHistoryDigest.present) {
      map['effective_history_digest'] =
          Variable<String>(effectiveHistoryDigest.value);
    }
    if (summaryPrefixMessageId.present) {
      map['summary_prefix_message_id'] =
          Variable<String>(summaryPrefixMessageId.value);
    }
    if (summaryPrefixRowid.present) {
      map['summary_prefix_rowid'] = Variable<int>(summaryPrefixRowid.value);
    }
    if (summaryPrefixDigest.present) {
      map['summary_prefix_digest'] =
          Variable<String>(summaryPrefixDigest.value);
    }
    if (revision.present) {
      map['revision'] = Variable<int>(revision.value);
    }
    if (nonAppendRevision.present) {
      map['non_append_revision'] = Variable<int>(nonAppendRevision.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<DateTime>(updatedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ConversationPublicSummariesCompanion(')
          ..write('sessionId: $sessionId, ')
          ..write('storyLineId: $storyLineId, ')
          ..write('summary: $summary, ')
          ..write('summaryCursorMessageId: $summaryCursorMessageId, ')
          ..write('summaryCursorRowid: $summaryCursorRowid, ')
          ..write('summaryRevision: $summaryRevision, ')
          ..write('effectiveHistoryRevision: $effectiveHistoryRevision, ')
          ..write('effectiveHistoryDigest: $effectiveHistoryDigest, ')
          ..write('summaryPrefixMessageId: $summaryPrefixMessageId, ')
          ..write('summaryPrefixRowid: $summaryPrefixRowid, ')
          ..write('summaryPrefixDigest: $summaryPrefixDigest, ')
          ..write('revision: $revision, ')
          ..write('nonAppendRevision: $nonAppendRevision, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

abstract class _$AppDatabase extends GeneratedDatabase {
  _$AppDatabase(QueryExecutor e) : super(e);
  $AppDatabaseManager get managers => $AppDatabaseManager(this);
  late final $CharacterCardsTable characterCards = $CharacterCardsTable(this);
  late final $CardArchivesTable cardArchives = $CardArchivesTable(this);
  late final $CardRevisionsTable cardRevisions = $CardRevisionsTable(this);
  late final $CardFileOperationsTable cardFileOperations =
      $CardFileOperationsTable(this);
  late final $BackupRestoreOperationsTable backupRestoreOperations =
      $BackupRestoreOperationsTable(this);
  late final $ConversationsTable conversations = $ConversationsTable(this);
  late final $MessagesTable messages = $MessagesTable(this);
  late final $QuarantineAuditsTable quarantineAudits =
      $QuarantineAuditsTable(this);
  late final $MemoriesTable memories = $MemoriesTable(this);
  late final $UsageStatsTable usageStats = $UsageStatsTable(this);
  late final $WorldbooksTable worldbooks = $WorldbooksTable(this);
  late final $ActorStateTemplatesTable actorStateTemplates =
      $ActorStateTemplatesTable(this);
  late final $ScenariosTable scenarios = $ScenariosTable(this);
  late final $ManuscriptChaptersTable manuscriptChapters =
      $ManuscriptChaptersTable(this);
  late final $DeletedChapterSourcesTable deletedChapterSources =
      $DeletedChapterSourcesTable(this);
  late final $WritingDraftsTable writingDrafts = $WritingDraftsTable(this);
  late final $WritingWorkspacesTable writingWorkspaces =
      $WritingWorkspacesTable(this);
  late final $WritingCardSourcesTable writingCardSources =
      $WritingCardSourcesTable(this);
  late final $WritingAgentSessionsTable writingAgentSessions =
      $WritingAgentSessionsTable(this);
  late final $WritingAgentMessagesTable writingAgentMessages =
      $WritingAgentMessagesTable(this);
  late final $WritingAgentRequestsTable writingAgentRequests =
      $WritingAgentRequestsTable(this);
  late final $WritingAgentProposalsTable writingAgentProposals =
      $WritingAgentProposalsTable(this);
  late final $GenerationWorldbookSnapshotsTable generationWorldbookSnapshots =
      $GenerationWorldbookSnapshotsTable(this);
  late final $CharacterAgentBindingsTable characterAgentBindings =
      $CharacterAgentBindingsTable(this);
  late final $CharacterAgentStatesTable characterAgentStates =
      $CharacterAgentStatesTable(this);
  late final $CharacterPrivateSummariesTable characterPrivateSummaries =
      $CharacterPrivateSummariesTable(this);
  late final $ConversationPublicSummariesTable conversationPublicSummaries =
      $ConversationPublicSummariesTable(this);
  late final Index generationWorldbookSnapshotsSessionAnchorIdx = Index(
      'generation_worldbook_snapshots_session_anchor_idx',
      'CREATE INDEX generation_worldbook_snapshots_session_anchor_idx ON generation_worldbook_snapshots (session_id, anchor_message_id)');
  @override
  Iterable<TableInfo<Table, Object?>> get allTables =>
      allSchemaEntities.whereType<TableInfo<Table, Object?>>();
  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => [
        characterCards,
        cardArchives,
        cardRevisions,
        cardFileOperations,
        backupRestoreOperations,
        conversations,
        messages,
        quarantineAudits,
        memories,
        usageStats,
        worldbooks,
        actorStateTemplates,
        scenarios,
        manuscriptChapters,
        deletedChapterSources,
        writingDrafts,
        writingWorkspaces,
        writingCardSources,
        writingAgentSessions,
        writingAgentMessages,
        writingAgentRequests,
        writingAgentProposals,
        generationWorldbookSnapshots,
        characterAgentBindings,
        characterAgentStates,
        characterPrivateSummaries,
        conversationPublicSummaries,
        generationWorldbookSnapshotsSessionAnchorIdx
      ];
}

typedef $$CharacterCardsTableCreateCompanionBuilder = CharacterCardsCompanion
    Function({
  required String id,
  required String name,
  Value<String> data,
  Value<String?> novelId,
  Value<String?> currentRevisionId,
  Value<DateTime> createdAt,
  Value<int> rowid,
});
typedef $$CharacterCardsTableUpdateCompanionBuilder = CharacterCardsCompanion
    Function({
  Value<String> id,
  Value<String> name,
  Value<String> data,
  Value<String?> novelId,
  Value<String?> currentRevisionId,
  Value<DateTime> createdAt,
  Value<int> rowid,
});

class $$CharacterCardsTableFilterComposer
    extends Composer<_$AppDatabase, $CharacterCardsTable> {
  $$CharacterCardsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get name => $composableBuilder(
      column: $table.name, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get data => $composableBuilder(
      column: $table.data, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get novelId => $composableBuilder(
      column: $table.novelId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get currentRevisionId => $composableBuilder(
      column: $table.currentRevisionId,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnFilters(column));
}

class $$CharacterCardsTableOrderingComposer
    extends Composer<_$AppDatabase, $CharacterCardsTable> {
  $$CharacterCardsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get name => $composableBuilder(
      column: $table.name, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get data => $composableBuilder(
      column: $table.data, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get novelId => $composableBuilder(
      column: $table.novelId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get currentRevisionId => $composableBuilder(
      column: $table.currentRevisionId,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnOrderings(column));
}

class $$CharacterCardsTableAnnotationComposer
    extends Composer<_$AppDatabase, $CharacterCardsTable> {
  $$CharacterCardsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<String> get data =>
      $composableBuilder(column: $table.data, builder: (column) => column);

  GeneratedColumn<String> get novelId =>
      $composableBuilder(column: $table.novelId, builder: (column) => column);

  GeneratedColumn<String> get currentRevisionId => $composableBuilder(
      column: $table.currentRevisionId, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);
}

class $$CharacterCardsTableTableManager extends RootTableManager<
    _$AppDatabase,
    $CharacterCardsTable,
    CharacterCard,
    $$CharacterCardsTableFilterComposer,
    $$CharacterCardsTableOrderingComposer,
    $$CharacterCardsTableAnnotationComposer,
    $$CharacterCardsTableCreateCompanionBuilder,
    $$CharacterCardsTableUpdateCompanionBuilder,
    (
      CharacterCard,
      BaseReferences<_$AppDatabase, $CharacterCardsTable, CharacterCard>
    ),
    CharacterCard,
    PrefetchHooks Function()> {
  $$CharacterCardsTableTableManager(
      _$AppDatabase db, $CharacterCardsTable table)
      : super(TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$CharacterCardsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$CharacterCardsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$CharacterCardsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback: ({
            Value<String> id = const Value.absent(),
            Value<String> name = const Value.absent(),
            Value<String> data = const Value.absent(),
            Value<String?> novelId = const Value.absent(),
            Value<String?> currentRevisionId = const Value.absent(),
            Value<DateTime> createdAt = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) =>
              CharacterCardsCompanion(
            id: id,
            name: name,
            data: data,
            novelId: novelId,
            currentRevisionId: currentRevisionId,
            createdAt: createdAt,
            rowid: rowid,
          ),
          createCompanionCallback: ({
            required String id,
            required String name,
            Value<String> data = const Value.absent(),
            Value<String?> novelId = const Value.absent(),
            Value<String?> currentRevisionId = const Value.absent(),
            Value<DateTime> createdAt = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) =>
              CharacterCardsCompanion.insert(
            id: id,
            name: name,
            data: data,
            novelId: novelId,
            currentRevisionId: currentRevisionId,
            createdAt: createdAt,
            rowid: rowid,
          ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ));
}

typedef $$CharacterCardsTableProcessedTableManager = ProcessedTableManager<
    _$AppDatabase,
    $CharacterCardsTable,
    CharacterCard,
    $$CharacterCardsTableFilterComposer,
    $$CharacterCardsTableOrderingComposer,
    $$CharacterCardsTableAnnotationComposer,
    $$CharacterCardsTableCreateCompanionBuilder,
    $$CharacterCardsTableUpdateCompanionBuilder,
    (
      CharacterCard,
      BaseReferences<_$AppDatabase, $CharacterCardsTable, CharacterCard>
    ),
    CharacterCard,
    PrefetchHooks Function()>;
typedef $$CardArchivesTableCreateCompanionBuilder = CardArchivesCompanion
    Function({
  required String id,
  required String fingerprint,
  required String sourceName,
  required String format,
  required String originalPath,
  required String rawJson,
  required String parserVersion,
  required String compatibility,
  Value<DateTime> createdAt,
  Value<int> rowid,
});
typedef $$CardArchivesTableUpdateCompanionBuilder = CardArchivesCompanion
    Function({
  Value<String> id,
  Value<String> fingerprint,
  Value<String> sourceName,
  Value<String> format,
  Value<String> originalPath,
  Value<String> rawJson,
  Value<String> parserVersion,
  Value<String> compatibility,
  Value<DateTime> createdAt,
  Value<int> rowid,
});

class $$CardArchivesTableFilterComposer
    extends Composer<_$AppDatabase, $CardArchivesTable> {
  $$CardArchivesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get fingerprint => $composableBuilder(
      column: $table.fingerprint, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get sourceName => $composableBuilder(
      column: $table.sourceName, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get format => $composableBuilder(
      column: $table.format, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get originalPath => $composableBuilder(
      column: $table.originalPath, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get rawJson => $composableBuilder(
      column: $table.rawJson, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get parserVersion => $composableBuilder(
      column: $table.parserVersion, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get compatibility => $composableBuilder(
      column: $table.compatibility, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnFilters(column));
}

class $$CardArchivesTableOrderingComposer
    extends Composer<_$AppDatabase, $CardArchivesTable> {
  $$CardArchivesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get fingerprint => $composableBuilder(
      column: $table.fingerprint, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get sourceName => $composableBuilder(
      column: $table.sourceName, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get format => $composableBuilder(
      column: $table.format, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get originalPath => $composableBuilder(
      column: $table.originalPath,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get rawJson => $composableBuilder(
      column: $table.rawJson, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get parserVersion => $composableBuilder(
      column: $table.parserVersion,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get compatibility => $composableBuilder(
      column: $table.compatibility,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnOrderings(column));
}

class $$CardArchivesTableAnnotationComposer
    extends Composer<_$AppDatabase, $CardArchivesTable> {
  $$CardArchivesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get fingerprint => $composableBuilder(
      column: $table.fingerprint, builder: (column) => column);

  GeneratedColumn<String> get sourceName => $composableBuilder(
      column: $table.sourceName, builder: (column) => column);

  GeneratedColumn<String> get format =>
      $composableBuilder(column: $table.format, builder: (column) => column);

  GeneratedColumn<String> get originalPath => $composableBuilder(
      column: $table.originalPath, builder: (column) => column);

  GeneratedColumn<String> get rawJson =>
      $composableBuilder(column: $table.rawJson, builder: (column) => column);

  GeneratedColumn<String> get parserVersion => $composableBuilder(
      column: $table.parserVersion, builder: (column) => column);

  GeneratedColumn<String> get compatibility => $composableBuilder(
      column: $table.compatibility, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);
}

class $$CardArchivesTableTableManager extends RootTableManager<
    _$AppDatabase,
    $CardArchivesTable,
    CardArchive,
    $$CardArchivesTableFilterComposer,
    $$CardArchivesTableOrderingComposer,
    $$CardArchivesTableAnnotationComposer,
    $$CardArchivesTableCreateCompanionBuilder,
    $$CardArchivesTableUpdateCompanionBuilder,
    (
      CardArchive,
      BaseReferences<_$AppDatabase, $CardArchivesTable, CardArchive>
    ),
    CardArchive,
    PrefetchHooks Function()> {
  $$CardArchivesTableTableManager(_$AppDatabase db, $CardArchivesTable table)
      : super(TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$CardArchivesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$CardArchivesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$CardArchivesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback: ({
            Value<String> id = const Value.absent(),
            Value<String> fingerprint = const Value.absent(),
            Value<String> sourceName = const Value.absent(),
            Value<String> format = const Value.absent(),
            Value<String> originalPath = const Value.absent(),
            Value<String> rawJson = const Value.absent(),
            Value<String> parserVersion = const Value.absent(),
            Value<String> compatibility = const Value.absent(),
            Value<DateTime> createdAt = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) =>
              CardArchivesCompanion(
            id: id,
            fingerprint: fingerprint,
            sourceName: sourceName,
            format: format,
            originalPath: originalPath,
            rawJson: rawJson,
            parserVersion: parserVersion,
            compatibility: compatibility,
            createdAt: createdAt,
            rowid: rowid,
          ),
          createCompanionCallback: ({
            required String id,
            required String fingerprint,
            required String sourceName,
            required String format,
            required String originalPath,
            required String rawJson,
            required String parserVersion,
            required String compatibility,
            Value<DateTime> createdAt = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) =>
              CardArchivesCompanion.insert(
            id: id,
            fingerprint: fingerprint,
            sourceName: sourceName,
            format: format,
            originalPath: originalPath,
            rawJson: rawJson,
            parserVersion: parserVersion,
            compatibility: compatibility,
            createdAt: createdAt,
            rowid: rowid,
          ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ));
}

typedef $$CardArchivesTableProcessedTableManager = ProcessedTableManager<
    _$AppDatabase,
    $CardArchivesTable,
    CardArchive,
    $$CardArchivesTableFilterComposer,
    $$CardArchivesTableOrderingComposer,
    $$CardArchivesTableAnnotationComposer,
    $$CardArchivesTableCreateCompanionBuilder,
    $$CardArchivesTableUpdateCompanionBuilder,
    (
      CardArchive,
      BaseReferences<_$AppDatabase, $CardArchivesTable, CardArchive>
    ),
    CardArchive,
    PrefetchHooks Function()>;
typedef $$CardRevisionsTableCreateCompanionBuilder = CardRevisionsCompanion
    Function({
  required String id,
  required String cardId,
  Value<String?> archiveId,
  Value<String?> characterBookWorldbookId,
  required String data,
  required String sourceStatus,
  Value<DateTime> createdAt,
  Value<int> rowid,
});
typedef $$CardRevisionsTableUpdateCompanionBuilder = CardRevisionsCompanion
    Function({
  Value<String> id,
  Value<String> cardId,
  Value<String?> archiveId,
  Value<String?> characterBookWorldbookId,
  Value<String> data,
  Value<String> sourceStatus,
  Value<DateTime> createdAt,
  Value<int> rowid,
});

class $$CardRevisionsTableFilterComposer
    extends Composer<_$AppDatabase, $CardRevisionsTable> {
  $$CardRevisionsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get cardId => $composableBuilder(
      column: $table.cardId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get archiveId => $composableBuilder(
      column: $table.archiveId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get characterBookWorldbookId => $composableBuilder(
      column: $table.characterBookWorldbookId,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get data => $composableBuilder(
      column: $table.data, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get sourceStatus => $composableBuilder(
      column: $table.sourceStatus, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnFilters(column));
}

class $$CardRevisionsTableOrderingComposer
    extends Composer<_$AppDatabase, $CardRevisionsTable> {
  $$CardRevisionsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get cardId => $composableBuilder(
      column: $table.cardId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get archiveId => $composableBuilder(
      column: $table.archiveId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get characterBookWorldbookId => $composableBuilder(
      column: $table.characterBookWorldbookId,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get data => $composableBuilder(
      column: $table.data, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get sourceStatus => $composableBuilder(
      column: $table.sourceStatus,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnOrderings(column));
}

class $$CardRevisionsTableAnnotationComposer
    extends Composer<_$AppDatabase, $CardRevisionsTable> {
  $$CardRevisionsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get cardId =>
      $composableBuilder(column: $table.cardId, builder: (column) => column);

  GeneratedColumn<String> get archiveId =>
      $composableBuilder(column: $table.archiveId, builder: (column) => column);

  GeneratedColumn<String> get characterBookWorldbookId => $composableBuilder(
      column: $table.characterBookWorldbookId, builder: (column) => column);

  GeneratedColumn<String> get data =>
      $composableBuilder(column: $table.data, builder: (column) => column);

  GeneratedColumn<String> get sourceStatus => $composableBuilder(
      column: $table.sourceStatus, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);
}

class $$CardRevisionsTableTableManager extends RootTableManager<
    _$AppDatabase,
    $CardRevisionsTable,
    CardRevision,
    $$CardRevisionsTableFilterComposer,
    $$CardRevisionsTableOrderingComposer,
    $$CardRevisionsTableAnnotationComposer,
    $$CardRevisionsTableCreateCompanionBuilder,
    $$CardRevisionsTableUpdateCompanionBuilder,
    (
      CardRevision,
      BaseReferences<_$AppDatabase, $CardRevisionsTable, CardRevision>
    ),
    CardRevision,
    PrefetchHooks Function()> {
  $$CardRevisionsTableTableManager(_$AppDatabase db, $CardRevisionsTable table)
      : super(TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$CardRevisionsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$CardRevisionsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$CardRevisionsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback: ({
            Value<String> id = const Value.absent(),
            Value<String> cardId = const Value.absent(),
            Value<String?> archiveId = const Value.absent(),
            Value<String?> characterBookWorldbookId = const Value.absent(),
            Value<String> data = const Value.absent(),
            Value<String> sourceStatus = const Value.absent(),
            Value<DateTime> createdAt = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) =>
              CardRevisionsCompanion(
            id: id,
            cardId: cardId,
            archiveId: archiveId,
            characterBookWorldbookId: characterBookWorldbookId,
            data: data,
            sourceStatus: sourceStatus,
            createdAt: createdAt,
            rowid: rowid,
          ),
          createCompanionCallback: ({
            required String id,
            required String cardId,
            Value<String?> archiveId = const Value.absent(),
            Value<String?> characterBookWorldbookId = const Value.absent(),
            required String data,
            required String sourceStatus,
            Value<DateTime> createdAt = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) =>
              CardRevisionsCompanion.insert(
            id: id,
            cardId: cardId,
            archiveId: archiveId,
            characterBookWorldbookId: characterBookWorldbookId,
            data: data,
            sourceStatus: sourceStatus,
            createdAt: createdAt,
            rowid: rowid,
          ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ));
}

typedef $$CardRevisionsTableProcessedTableManager = ProcessedTableManager<
    _$AppDatabase,
    $CardRevisionsTable,
    CardRevision,
    $$CardRevisionsTableFilterComposer,
    $$CardRevisionsTableOrderingComposer,
    $$CardRevisionsTableAnnotationComposer,
    $$CardRevisionsTableCreateCompanionBuilder,
    $$CardRevisionsTableUpdateCompanionBuilder,
    (
      CardRevision,
      BaseReferences<_$AppDatabase, $CardRevisionsTable, CardRevision>
    ),
    CardRevision,
    PrefetchHooks Function()>;
typedef $$CardFileOperationsTableCreateCompanionBuilder
    = CardFileOperationsCompanion Function({
  required String id,
  required String fingerprint,
  required String requestKey,
  required String kind,
  required String state,
  required String cardId,
  required String revisionId,
  Value<String?> archiveId,
  required String paths,
  Value<String?> originPaths,
  Value<String?> scope,
  Value<DateTime> createdAt,
  Value<int> rowid,
});
typedef $$CardFileOperationsTableUpdateCompanionBuilder
    = CardFileOperationsCompanion Function({
  Value<String> id,
  Value<String> fingerprint,
  Value<String> requestKey,
  Value<String> kind,
  Value<String> state,
  Value<String> cardId,
  Value<String> revisionId,
  Value<String?> archiveId,
  Value<String> paths,
  Value<String?> originPaths,
  Value<String?> scope,
  Value<DateTime> createdAt,
  Value<int> rowid,
});

class $$CardFileOperationsTableFilterComposer
    extends Composer<_$AppDatabase, $CardFileOperationsTable> {
  $$CardFileOperationsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get fingerprint => $composableBuilder(
      column: $table.fingerprint, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get requestKey => $composableBuilder(
      column: $table.requestKey, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get kind => $composableBuilder(
      column: $table.kind, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get state => $composableBuilder(
      column: $table.state, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get cardId => $composableBuilder(
      column: $table.cardId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get revisionId => $composableBuilder(
      column: $table.revisionId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get archiveId => $composableBuilder(
      column: $table.archiveId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get paths => $composableBuilder(
      column: $table.paths, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get originPaths => $composableBuilder(
      column: $table.originPaths, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get scope => $composableBuilder(
      column: $table.scope, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnFilters(column));
}

class $$CardFileOperationsTableOrderingComposer
    extends Composer<_$AppDatabase, $CardFileOperationsTable> {
  $$CardFileOperationsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get fingerprint => $composableBuilder(
      column: $table.fingerprint, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get requestKey => $composableBuilder(
      column: $table.requestKey, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get kind => $composableBuilder(
      column: $table.kind, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get state => $composableBuilder(
      column: $table.state, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get cardId => $composableBuilder(
      column: $table.cardId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get revisionId => $composableBuilder(
      column: $table.revisionId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get archiveId => $composableBuilder(
      column: $table.archiveId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get paths => $composableBuilder(
      column: $table.paths, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get originPaths => $composableBuilder(
      column: $table.originPaths, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get scope => $composableBuilder(
      column: $table.scope, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnOrderings(column));
}

class $$CardFileOperationsTableAnnotationComposer
    extends Composer<_$AppDatabase, $CardFileOperationsTable> {
  $$CardFileOperationsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get fingerprint => $composableBuilder(
      column: $table.fingerprint, builder: (column) => column);

  GeneratedColumn<String> get requestKey => $composableBuilder(
      column: $table.requestKey, builder: (column) => column);

  GeneratedColumn<String> get kind =>
      $composableBuilder(column: $table.kind, builder: (column) => column);

  GeneratedColumn<String> get state =>
      $composableBuilder(column: $table.state, builder: (column) => column);

  GeneratedColumn<String> get cardId =>
      $composableBuilder(column: $table.cardId, builder: (column) => column);

  GeneratedColumn<String> get revisionId => $composableBuilder(
      column: $table.revisionId, builder: (column) => column);

  GeneratedColumn<String> get archiveId =>
      $composableBuilder(column: $table.archiveId, builder: (column) => column);

  GeneratedColumn<String> get paths =>
      $composableBuilder(column: $table.paths, builder: (column) => column);

  GeneratedColumn<String> get originPaths => $composableBuilder(
      column: $table.originPaths, builder: (column) => column);

  GeneratedColumn<String> get scope =>
      $composableBuilder(column: $table.scope, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);
}

class $$CardFileOperationsTableTableManager extends RootTableManager<
    _$AppDatabase,
    $CardFileOperationsTable,
    CardFileOperation,
    $$CardFileOperationsTableFilterComposer,
    $$CardFileOperationsTableOrderingComposer,
    $$CardFileOperationsTableAnnotationComposer,
    $$CardFileOperationsTableCreateCompanionBuilder,
    $$CardFileOperationsTableUpdateCompanionBuilder,
    (
      CardFileOperation,
      BaseReferences<_$AppDatabase, $CardFileOperationsTable, CardFileOperation>
    ),
    CardFileOperation,
    PrefetchHooks Function()> {
  $$CardFileOperationsTableTableManager(
      _$AppDatabase db, $CardFileOperationsTable table)
      : super(TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$CardFileOperationsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$CardFileOperationsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$CardFileOperationsTableAnnotationComposer(
                  $db: db, $table: table),
          updateCompanionCallback: ({
            Value<String> id = const Value.absent(),
            Value<String> fingerprint = const Value.absent(),
            Value<String> requestKey = const Value.absent(),
            Value<String> kind = const Value.absent(),
            Value<String> state = const Value.absent(),
            Value<String> cardId = const Value.absent(),
            Value<String> revisionId = const Value.absent(),
            Value<String?> archiveId = const Value.absent(),
            Value<String> paths = const Value.absent(),
            Value<String?> originPaths = const Value.absent(),
            Value<String?> scope = const Value.absent(),
            Value<DateTime> createdAt = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) =>
              CardFileOperationsCompanion(
            id: id,
            fingerprint: fingerprint,
            requestKey: requestKey,
            kind: kind,
            state: state,
            cardId: cardId,
            revisionId: revisionId,
            archiveId: archiveId,
            paths: paths,
            originPaths: originPaths,
            scope: scope,
            createdAt: createdAt,
            rowid: rowid,
          ),
          createCompanionCallback: ({
            required String id,
            required String fingerprint,
            required String requestKey,
            required String kind,
            required String state,
            required String cardId,
            required String revisionId,
            Value<String?> archiveId = const Value.absent(),
            required String paths,
            Value<String?> originPaths = const Value.absent(),
            Value<String?> scope = const Value.absent(),
            Value<DateTime> createdAt = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) =>
              CardFileOperationsCompanion.insert(
            id: id,
            fingerprint: fingerprint,
            requestKey: requestKey,
            kind: kind,
            state: state,
            cardId: cardId,
            revisionId: revisionId,
            archiveId: archiveId,
            paths: paths,
            originPaths: originPaths,
            scope: scope,
            createdAt: createdAt,
            rowid: rowid,
          ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ));
}

typedef $$CardFileOperationsTableProcessedTableManager = ProcessedTableManager<
    _$AppDatabase,
    $CardFileOperationsTable,
    CardFileOperation,
    $$CardFileOperationsTableFilterComposer,
    $$CardFileOperationsTableOrderingComposer,
    $$CardFileOperationsTableAnnotationComposer,
    $$CardFileOperationsTableCreateCompanionBuilder,
    $$CardFileOperationsTableUpdateCompanionBuilder,
    (
      CardFileOperation,
      BaseReferences<_$AppDatabase, $CardFileOperationsTable, CardFileOperation>
    ),
    CardFileOperation,
    PrefetchHooks Function()>;
typedef $$BackupRestoreOperationsTableCreateCompanionBuilder
    = BackupRestoreOperationsCompanion Function({
  required String id,
  required String fingerprint,
  required String state,
  required String resources,
  Value<DateTime> createdAt,
  Value<int> rowid,
});
typedef $$BackupRestoreOperationsTableUpdateCompanionBuilder
    = BackupRestoreOperationsCompanion Function({
  Value<String> id,
  Value<String> fingerprint,
  Value<String> state,
  Value<String> resources,
  Value<DateTime> createdAt,
  Value<int> rowid,
});

class $$BackupRestoreOperationsTableFilterComposer
    extends Composer<_$AppDatabase, $BackupRestoreOperationsTable> {
  $$BackupRestoreOperationsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get fingerprint => $composableBuilder(
      column: $table.fingerprint, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get state => $composableBuilder(
      column: $table.state, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get resources => $composableBuilder(
      column: $table.resources, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnFilters(column));
}

class $$BackupRestoreOperationsTableOrderingComposer
    extends Composer<_$AppDatabase, $BackupRestoreOperationsTable> {
  $$BackupRestoreOperationsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get fingerprint => $composableBuilder(
      column: $table.fingerprint, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get state => $composableBuilder(
      column: $table.state, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get resources => $composableBuilder(
      column: $table.resources, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnOrderings(column));
}

class $$BackupRestoreOperationsTableAnnotationComposer
    extends Composer<_$AppDatabase, $BackupRestoreOperationsTable> {
  $$BackupRestoreOperationsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get fingerprint => $composableBuilder(
      column: $table.fingerprint, builder: (column) => column);

  GeneratedColumn<String> get state =>
      $composableBuilder(column: $table.state, builder: (column) => column);

  GeneratedColumn<String> get resources =>
      $composableBuilder(column: $table.resources, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);
}

class $$BackupRestoreOperationsTableTableManager extends RootTableManager<
    _$AppDatabase,
    $BackupRestoreOperationsTable,
    BackupRestoreOperation,
    $$BackupRestoreOperationsTableFilterComposer,
    $$BackupRestoreOperationsTableOrderingComposer,
    $$BackupRestoreOperationsTableAnnotationComposer,
    $$BackupRestoreOperationsTableCreateCompanionBuilder,
    $$BackupRestoreOperationsTableUpdateCompanionBuilder,
    (
      BackupRestoreOperation,
      BaseReferences<_$AppDatabase, $BackupRestoreOperationsTable,
          BackupRestoreOperation>
    ),
    BackupRestoreOperation,
    PrefetchHooks Function()> {
  $$BackupRestoreOperationsTableTableManager(
      _$AppDatabase db, $BackupRestoreOperationsTable table)
      : super(TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$BackupRestoreOperationsTableFilterComposer(
                  $db: db, $table: table),
          createOrderingComposer: () =>
              $$BackupRestoreOperationsTableOrderingComposer(
                  $db: db, $table: table),
          createComputedFieldComposer: () =>
              $$BackupRestoreOperationsTableAnnotationComposer(
                  $db: db, $table: table),
          updateCompanionCallback: ({
            Value<String> id = const Value.absent(),
            Value<String> fingerprint = const Value.absent(),
            Value<String> state = const Value.absent(),
            Value<String> resources = const Value.absent(),
            Value<DateTime> createdAt = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) =>
              BackupRestoreOperationsCompanion(
            id: id,
            fingerprint: fingerprint,
            state: state,
            resources: resources,
            createdAt: createdAt,
            rowid: rowid,
          ),
          createCompanionCallback: ({
            required String id,
            required String fingerprint,
            required String state,
            required String resources,
            Value<DateTime> createdAt = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) =>
              BackupRestoreOperationsCompanion.insert(
            id: id,
            fingerprint: fingerprint,
            state: state,
            resources: resources,
            createdAt: createdAt,
            rowid: rowid,
          ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ));
}

typedef $$BackupRestoreOperationsTableProcessedTableManager
    = ProcessedTableManager<
        _$AppDatabase,
        $BackupRestoreOperationsTable,
        BackupRestoreOperation,
        $$BackupRestoreOperationsTableFilterComposer,
        $$BackupRestoreOperationsTableOrderingComposer,
        $$BackupRestoreOperationsTableAnnotationComposer,
        $$BackupRestoreOperationsTableCreateCompanionBuilder,
        $$BackupRestoreOperationsTableUpdateCompanionBuilder,
        (
          BackupRestoreOperation,
          BaseReferences<_$AppDatabase, $BackupRestoreOperationsTable,
              BackupRestoreOperation>
        ),
        BackupRestoreOperation,
        PrefetchHooks Function()>;
typedef $$ConversationsTableCreateCompanionBuilder = ConversationsCompanion
    Function({
  required String id,
  Value<String> name,
  Value<String?> novelId,
  Value<String> mode,
  Value<String> memberIds,
  Value<String> speakerStrategy,
  Value<bool> autoContinue,
  Value<int> rotationIndex,
  Value<String?> modelOverride,
  Value<String?> params,
  Value<String?> memory,
  Value<String> worldbook,
  Value<String?> worldbookState,
  Value<String> worldbookIds,
  Value<String?> worldbookSourcePolicy,
  Value<String?> gameEngineConfig,
  Value<String?> actorState,
  Value<String?> storyLines,
  Value<String?> creationRecord,
  Value<String?> memberRevisions,
  Value<String> memoryScope,
  Value<DateTime> createdAt,
  Value<String?> strictModelOverrides,
  Value<String> isolationMode,
  Value<String> isolationDecision,
  Value<int> isolationRevision,
  Value<String> isolationPendingLines,
  Value<String> isolationRestorePendingLines,
  Value<String> isolationBootstrapLines,
  Value<String?> archivedLegacyMemory,
  Value<String?> isolationRecoveryBindings,
  Value<int> rowid,
});
typedef $$ConversationsTableUpdateCompanionBuilder = ConversationsCompanion
    Function({
  Value<String> id,
  Value<String> name,
  Value<String?> novelId,
  Value<String> mode,
  Value<String> memberIds,
  Value<String> speakerStrategy,
  Value<bool> autoContinue,
  Value<int> rotationIndex,
  Value<String?> modelOverride,
  Value<String?> params,
  Value<String?> memory,
  Value<String> worldbook,
  Value<String?> worldbookState,
  Value<String> worldbookIds,
  Value<String?> worldbookSourcePolicy,
  Value<String?> gameEngineConfig,
  Value<String?> actorState,
  Value<String?> storyLines,
  Value<String?> creationRecord,
  Value<String?> memberRevisions,
  Value<String> memoryScope,
  Value<DateTime> createdAt,
  Value<String?> strictModelOverrides,
  Value<String> isolationMode,
  Value<String> isolationDecision,
  Value<int> isolationRevision,
  Value<String> isolationPendingLines,
  Value<String> isolationRestorePendingLines,
  Value<String> isolationBootstrapLines,
  Value<String?> archivedLegacyMemory,
  Value<String?> isolationRecoveryBindings,
  Value<int> rowid,
});

class $$ConversationsTableFilterComposer
    extends Composer<_$AppDatabase, $ConversationsTable> {
  $$ConversationsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get name => $composableBuilder(
      column: $table.name, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get novelId => $composableBuilder(
      column: $table.novelId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get mode => $composableBuilder(
      column: $table.mode, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get memberIds => $composableBuilder(
      column: $table.memberIds, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get speakerStrategy => $composableBuilder(
      column: $table.speakerStrategy,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<bool> get autoContinue => $composableBuilder(
      column: $table.autoContinue, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get rotationIndex => $composableBuilder(
      column: $table.rotationIndex, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get modelOverride => $composableBuilder(
      column: $table.modelOverride, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get params => $composableBuilder(
      column: $table.params, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get memory => $composableBuilder(
      column: $table.memory, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get worldbook => $composableBuilder(
      column: $table.worldbook, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get worldbookState => $composableBuilder(
      column: $table.worldbookState,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get worldbookIds => $composableBuilder(
      column: $table.worldbookIds, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get worldbookSourcePolicy => $composableBuilder(
      column: $table.worldbookSourcePolicy,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get gameEngineConfig => $composableBuilder(
      column: $table.gameEngineConfig,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get actorState => $composableBuilder(
      column: $table.actorState, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get storyLines => $composableBuilder(
      column: $table.storyLines, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get creationRecord => $composableBuilder(
      column: $table.creationRecord,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get memberRevisions => $composableBuilder(
      column: $table.memberRevisions,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get memoryScope => $composableBuilder(
      column: $table.memoryScope, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get strictModelOverrides => $composableBuilder(
      column: $table.strictModelOverrides,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get isolationMode => $composableBuilder(
      column: $table.isolationMode, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get isolationDecision => $composableBuilder(
      column: $table.isolationDecision,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get isolationRevision => $composableBuilder(
      column: $table.isolationRevision,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get isolationPendingLines => $composableBuilder(
      column: $table.isolationPendingLines,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get isolationRestorePendingLines => $composableBuilder(
      column: $table.isolationRestorePendingLines,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get isolationBootstrapLines => $composableBuilder(
      column: $table.isolationBootstrapLines,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get archivedLegacyMemory => $composableBuilder(
      column: $table.archivedLegacyMemory,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get isolationRecoveryBindings => $composableBuilder(
      column: $table.isolationRecoveryBindings,
      builder: (column) => ColumnFilters(column));
}

class $$ConversationsTableOrderingComposer
    extends Composer<_$AppDatabase, $ConversationsTable> {
  $$ConversationsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get name => $composableBuilder(
      column: $table.name, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get novelId => $composableBuilder(
      column: $table.novelId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get mode => $composableBuilder(
      column: $table.mode, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get memberIds => $composableBuilder(
      column: $table.memberIds, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get speakerStrategy => $composableBuilder(
      column: $table.speakerStrategy,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<bool> get autoContinue => $composableBuilder(
      column: $table.autoContinue,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get rotationIndex => $composableBuilder(
      column: $table.rotationIndex,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get modelOverride => $composableBuilder(
      column: $table.modelOverride,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get params => $composableBuilder(
      column: $table.params, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get memory => $composableBuilder(
      column: $table.memory, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get worldbook => $composableBuilder(
      column: $table.worldbook, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get worldbookState => $composableBuilder(
      column: $table.worldbookState,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get worldbookIds => $composableBuilder(
      column: $table.worldbookIds,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get worldbookSourcePolicy => $composableBuilder(
      column: $table.worldbookSourcePolicy,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get gameEngineConfig => $composableBuilder(
      column: $table.gameEngineConfig,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get actorState => $composableBuilder(
      column: $table.actorState, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get storyLines => $composableBuilder(
      column: $table.storyLines, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get creationRecord => $composableBuilder(
      column: $table.creationRecord,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get memberRevisions => $composableBuilder(
      column: $table.memberRevisions,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get memoryScope => $composableBuilder(
      column: $table.memoryScope, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get strictModelOverrides => $composableBuilder(
      column: $table.strictModelOverrides,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get isolationMode => $composableBuilder(
      column: $table.isolationMode,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get isolationDecision => $composableBuilder(
      column: $table.isolationDecision,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get isolationRevision => $composableBuilder(
      column: $table.isolationRevision,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get isolationPendingLines => $composableBuilder(
      column: $table.isolationPendingLines,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get isolationRestorePendingLines =>
      $composableBuilder(
          column: $table.isolationRestorePendingLines,
          builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get isolationBootstrapLines => $composableBuilder(
      column: $table.isolationBootstrapLines,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get archivedLegacyMemory => $composableBuilder(
      column: $table.archivedLegacyMemory,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get isolationRecoveryBindings => $composableBuilder(
      column: $table.isolationRecoveryBindings,
      builder: (column) => ColumnOrderings(column));
}

class $$ConversationsTableAnnotationComposer
    extends Composer<_$AppDatabase, $ConversationsTable> {
  $$ConversationsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<String> get novelId =>
      $composableBuilder(column: $table.novelId, builder: (column) => column);

  GeneratedColumn<String> get mode =>
      $composableBuilder(column: $table.mode, builder: (column) => column);

  GeneratedColumn<String> get memberIds =>
      $composableBuilder(column: $table.memberIds, builder: (column) => column);

  GeneratedColumn<String> get speakerStrategy => $composableBuilder(
      column: $table.speakerStrategy, builder: (column) => column);

  GeneratedColumn<bool> get autoContinue => $composableBuilder(
      column: $table.autoContinue, builder: (column) => column);

  GeneratedColumn<int> get rotationIndex => $composableBuilder(
      column: $table.rotationIndex, builder: (column) => column);

  GeneratedColumn<String> get modelOverride => $composableBuilder(
      column: $table.modelOverride, builder: (column) => column);

  GeneratedColumn<String> get params =>
      $composableBuilder(column: $table.params, builder: (column) => column);

  GeneratedColumn<String> get memory =>
      $composableBuilder(column: $table.memory, builder: (column) => column);

  GeneratedColumn<String> get worldbook =>
      $composableBuilder(column: $table.worldbook, builder: (column) => column);

  GeneratedColumn<String> get worldbookState => $composableBuilder(
      column: $table.worldbookState, builder: (column) => column);

  GeneratedColumn<String> get worldbookIds => $composableBuilder(
      column: $table.worldbookIds, builder: (column) => column);

  GeneratedColumn<String> get worldbookSourcePolicy => $composableBuilder(
      column: $table.worldbookSourcePolicy, builder: (column) => column);

  GeneratedColumn<String> get gameEngineConfig => $composableBuilder(
      column: $table.gameEngineConfig, builder: (column) => column);

  GeneratedColumn<String> get actorState => $composableBuilder(
      column: $table.actorState, builder: (column) => column);

  GeneratedColumn<String> get storyLines => $composableBuilder(
      column: $table.storyLines, builder: (column) => column);

  GeneratedColumn<String> get creationRecord => $composableBuilder(
      column: $table.creationRecord, builder: (column) => column);

  GeneratedColumn<String> get memberRevisions => $composableBuilder(
      column: $table.memberRevisions, builder: (column) => column);

  GeneratedColumn<String> get memoryScope => $composableBuilder(
      column: $table.memoryScope, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);

  GeneratedColumn<String> get strictModelOverrides => $composableBuilder(
      column: $table.strictModelOverrides, builder: (column) => column);

  GeneratedColumn<String> get isolationMode => $composableBuilder(
      column: $table.isolationMode, builder: (column) => column);

  GeneratedColumn<String> get isolationDecision => $composableBuilder(
      column: $table.isolationDecision, builder: (column) => column);

  GeneratedColumn<int> get isolationRevision => $composableBuilder(
      column: $table.isolationRevision, builder: (column) => column);

  GeneratedColumn<String> get isolationPendingLines => $composableBuilder(
      column: $table.isolationPendingLines, builder: (column) => column);

  GeneratedColumn<String> get isolationRestorePendingLines =>
      $composableBuilder(
          column: $table.isolationRestorePendingLines,
          builder: (column) => column);

  GeneratedColumn<String> get isolationBootstrapLines => $composableBuilder(
      column: $table.isolationBootstrapLines, builder: (column) => column);

  GeneratedColumn<String> get archivedLegacyMemory => $composableBuilder(
      column: $table.archivedLegacyMemory, builder: (column) => column);

  GeneratedColumn<String> get isolationRecoveryBindings => $composableBuilder(
      column: $table.isolationRecoveryBindings, builder: (column) => column);
}

class $$ConversationsTableTableManager extends RootTableManager<
    _$AppDatabase,
    $ConversationsTable,
    Conversation,
    $$ConversationsTableFilterComposer,
    $$ConversationsTableOrderingComposer,
    $$ConversationsTableAnnotationComposer,
    $$ConversationsTableCreateCompanionBuilder,
    $$ConversationsTableUpdateCompanionBuilder,
    (
      Conversation,
      BaseReferences<_$AppDatabase, $ConversationsTable, Conversation>
    ),
    Conversation,
    PrefetchHooks Function()> {
  $$ConversationsTableTableManager(_$AppDatabase db, $ConversationsTable table)
      : super(TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$ConversationsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$ConversationsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$ConversationsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback: ({
            Value<String> id = const Value.absent(),
            Value<String> name = const Value.absent(),
            Value<String?> novelId = const Value.absent(),
            Value<String> mode = const Value.absent(),
            Value<String> memberIds = const Value.absent(),
            Value<String> speakerStrategy = const Value.absent(),
            Value<bool> autoContinue = const Value.absent(),
            Value<int> rotationIndex = const Value.absent(),
            Value<String?> modelOverride = const Value.absent(),
            Value<String?> params = const Value.absent(),
            Value<String?> memory = const Value.absent(),
            Value<String> worldbook = const Value.absent(),
            Value<String?> worldbookState = const Value.absent(),
            Value<String> worldbookIds = const Value.absent(),
            Value<String?> worldbookSourcePolicy = const Value.absent(),
            Value<String?> gameEngineConfig = const Value.absent(),
            Value<String?> actorState = const Value.absent(),
            Value<String?> storyLines = const Value.absent(),
            Value<String?> creationRecord = const Value.absent(),
            Value<String?> memberRevisions = const Value.absent(),
            Value<String> memoryScope = const Value.absent(),
            Value<DateTime> createdAt = const Value.absent(),
            Value<String?> strictModelOverrides = const Value.absent(),
            Value<String> isolationMode = const Value.absent(),
            Value<String> isolationDecision = const Value.absent(),
            Value<int> isolationRevision = const Value.absent(),
            Value<String> isolationPendingLines = const Value.absent(),
            Value<String> isolationRestorePendingLines = const Value.absent(),
            Value<String> isolationBootstrapLines = const Value.absent(),
            Value<String?> archivedLegacyMemory = const Value.absent(),
            Value<String?> isolationRecoveryBindings = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) =>
              ConversationsCompanion(
            id: id,
            name: name,
            novelId: novelId,
            mode: mode,
            memberIds: memberIds,
            speakerStrategy: speakerStrategy,
            autoContinue: autoContinue,
            rotationIndex: rotationIndex,
            modelOverride: modelOverride,
            params: params,
            memory: memory,
            worldbook: worldbook,
            worldbookState: worldbookState,
            worldbookIds: worldbookIds,
            worldbookSourcePolicy: worldbookSourcePolicy,
            gameEngineConfig: gameEngineConfig,
            actorState: actorState,
            storyLines: storyLines,
            creationRecord: creationRecord,
            memberRevisions: memberRevisions,
            memoryScope: memoryScope,
            createdAt: createdAt,
            strictModelOverrides: strictModelOverrides,
            isolationMode: isolationMode,
            isolationDecision: isolationDecision,
            isolationRevision: isolationRevision,
            isolationPendingLines: isolationPendingLines,
            isolationRestorePendingLines: isolationRestorePendingLines,
            isolationBootstrapLines: isolationBootstrapLines,
            archivedLegacyMemory: archivedLegacyMemory,
            isolationRecoveryBindings: isolationRecoveryBindings,
            rowid: rowid,
          ),
          createCompanionCallback: ({
            required String id,
            Value<String> name = const Value.absent(),
            Value<String?> novelId = const Value.absent(),
            Value<String> mode = const Value.absent(),
            Value<String> memberIds = const Value.absent(),
            Value<String> speakerStrategy = const Value.absent(),
            Value<bool> autoContinue = const Value.absent(),
            Value<int> rotationIndex = const Value.absent(),
            Value<String?> modelOverride = const Value.absent(),
            Value<String?> params = const Value.absent(),
            Value<String?> memory = const Value.absent(),
            Value<String> worldbook = const Value.absent(),
            Value<String?> worldbookState = const Value.absent(),
            Value<String> worldbookIds = const Value.absent(),
            Value<String?> worldbookSourcePolicy = const Value.absent(),
            Value<String?> gameEngineConfig = const Value.absent(),
            Value<String?> actorState = const Value.absent(),
            Value<String?> storyLines = const Value.absent(),
            Value<String?> creationRecord = const Value.absent(),
            Value<String?> memberRevisions = const Value.absent(),
            Value<String> memoryScope = const Value.absent(),
            Value<DateTime> createdAt = const Value.absent(),
            Value<String?> strictModelOverrides = const Value.absent(),
            Value<String> isolationMode = const Value.absent(),
            Value<String> isolationDecision = const Value.absent(),
            Value<int> isolationRevision = const Value.absent(),
            Value<String> isolationPendingLines = const Value.absent(),
            Value<String> isolationRestorePendingLines = const Value.absent(),
            Value<String> isolationBootstrapLines = const Value.absent(),
            Value<String?> archivedLegacyMemory = const Value.absent(),
            Value<String?> isolationRecoveryBindings = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) =>
              ConversationsCompanion.insert(
            id: id,
            name: name,
            novelId: novelId,
            mode: mode,
            memberIds: memberIds,
            speakerStrategy: speakerStrategy,
            autoContinue: autoContinue,
            rotationIndex: rotationIndex,
            modelOverride: modelOverride,
            params: params,
            memory: memory,
            worldbook: worldbook,
            worldbookState: worldbookState,
            worldbookIds: worldbookIds,
            worldbookSourcePolicy: worldbookSourcePolicy,
            gameEngineConfig: gameEngineConfig,
            actorState: actorState,
            storyLines: storyLines,
            creationRecord: creationRecord,
            memberRevisions: memberRevisions,
            memoryScope: memoryScope,
            createdAt: createdAt,
            strictModelOverrides: strictModelOverrides,
            isolationMode: isolationMode,
            isolationDecision: isolationDecision,
            isolationRevision: isolationRevision,
            isolationPendingLines: isolationPendingLines,
            isolationRestorePendingLines: isolationRestorePendingLines,
            isolationBootstrapLines: isolationBootstrapLines,
            archivedLegacyMemory: archivedLegacyMemory,
            isolationRecoveryBindings: isolationRecoveryBindings,
            rowid: rowid,
          ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ));
}

typedef $$ConversationsTableProcessedTableManager = ProcessedTableManager<
    _$AppDatabase,
    $ConversationsTable,
    Conversation,
    $$ConversationsTableFilterComposer,
    $$ConversationsTableOrderingComposer,
    $$ConversationsTableAnnotationComposer,
    $$ConversationsTableCreateCompanionBuilder,
    $$ConversationsTableUpdateCompanionBuilder,
    (
      Conversation,
      BaseReferences<_$AppDatabase, $ConversationsTable, Conversation>
    ),
    Conversation,
    PrefetchHooks Function()>;
typedef $$MessagesTableCreateCompanionBuilder = MessagesCompanion Function({
  required String id,
  required String sessionId,
  required String role,
  Value<String?> characterId,
  Value<String> content,
  Value<String?> modelId,
  Value<String?> provenance,
  Value<String?> groupId,
  Value<int> version,
  Value<bool> isSelected,
  Value<String?> variant,
  Value<String> storyLineId,
  Value<DateTime> createdAt,
  Value<String> visibility,
  Value<String?> quarantineReason,
  Value<int> rowid,
});
typedef $$MessagesTableUpdateCompanionBuilder = MessagesCompanion Function({
  Value<String> id,
  Value<String> sessionId,
  Value<String> role,
  Value<String?> characterId,
  Value<String> content,
  Value<String?> modelId,
  Value<String?> provenance,
  Value<String?> groupId,
  Value<int> version,
  Value<bool> isSelected,
  Value<String?> variant,
  Value<String> storyLineId,
  Value<DateTime> createdAt,
  Value<String> visibility,
  Value<String?> quarantineReason,
  Value<int> rowid,
});

class $$MessagesTableFilterComposer
    extends Composer<_$AppDatabase, $MessagesTable> {
  $$MessagesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get sessionId => $composableBuilder(
      column: $table.sessionId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get role => $composableBuilder(
      column: $table.role, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get characterId => $composableBuilder(
      column: $table.characterId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get content => $composableBuilder(
      column: $table.content, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get modelId => $composableBuilder(
      column: $table.modelId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get provenance => $composableBuilder(
      column: $table.provenance, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get groupId => $composableBuilder(
      column: $table.groupId, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get version => $composableBuilder(
      column: $table.version, builder: (column) => ColumnFilters(column));

  ColumnFilters<bool> get isSelected => $composableBuilder(
      column: $table.isSelected, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get variant => $composableBuilder(
      column: $table.variant, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get storyLineId => $composableBuilder(
      column: $table.storyLineId, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get visibility => $composableBuilder(
      column: $table.visibility, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get quarantineReason => $composableBuilder(
      column: $table.quarantineReason,
      builder: (column) => ColumnFilters(column));
}

class $$MessagesTableOrderingComposer
    extends Composer<_$AppDatabase, $MessagesTable> {
  $$MessagesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get sessionId => $composableBuilder(
      column: $table.sessionId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get role => $composableBuilder(
      column: $table.role, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get characterId => $composableBuilder(
      column: $table.characterId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get content => $composableBuilder(
      column: $table.content, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get modelId => $composableBuilder(
      column: $table.modelId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get provenance => $composableBuilder(
      column: $table.provenance, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get groupId => $composableBuilder(
      column: $table.groupId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get version => $composableBuilder(
      column: $table.version, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<bool> get isSelected => $composableBuilder(
      column: $table.isSelected, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get variant => $composableBuilder(
      column: $table.variant, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get storyLineId => $composableBuilder(
      column: $table.storyLineId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get visibility => $composableBuilder(
      column: $table.visibility, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get quarantineReason => $composableBuilder(
      column: $table.quarantineReason,
      builder: (column) => ColumnOrderings(column));
}

class $$MessagesTableAnnotationComposer
    extends Composer<_$AppDatabase, $MessagesTable> {
  $$MessagesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get sessionId =>
      $composableBuilder(column: $table.sessionId, builder: (column) => column);

  GeneratedColumn<String> get role =>
      $composableBuilder(column: $table.role, builder: (column) => column);

  GeneratedColumn<String> get characterId => $composableBuilder(
      column: $table.characterId, builder: (column) => column);

  GeneratedColumn<String> get content =>
      $composableBuilder(column: $table.content, builder: (column) => column);

  GeneratedColumn<String> get modelId =>
      $composableBuilder(column: $table.modelId, builder: (column) => column);

  GeneratedColumn<String> get provenance => $composableBuilder(
      column: $table.provenance, builder: (column) => column);

  GeneratedColumn<String> get groupId =>
      $composableBuilder(column: $table.groupId, builder: (column) => column);

  GeneratedColumn<int> get version =>
      $composableBuilder(column: $table.version, builder: (column) => column);

  GeneratedColumn<bool> get isSelected => $composableBuilder(
      column: $table.isSelected, builder: (column) => column);

  GeneratedColumn<String> get variant =>
      $composableBuilder(column: $table.variant, builder: (column) => column);

  GeneratedColumn<String> get storyLineId => $composableBuilder(
      column: $table.storyLineId, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);

  GeneratedColumn<String> get visibility => $composableBuilder(
      column: $table.visibility, builder: (column) => column);

  GeneratedColumn<String> get quarantineReason => $composableBuilder(
      column: $table.quarantineReason, builder: (column) => column);
}

class $$MessagesTableTableManager extends RootTableManager<
    _$AppDatabase,
    $MessagesTable,
    Message,
    $$MessagesTableFilterComposer,
    $$MessagesTableOrderingComposer,
    $$MessagesTableAnnotationComposer,
    $$MessagesTableCreateCompanionBuilder,
    $$MessagesTableUpdateCompanionBuilder,
    (Message, BaseReferences<_$AppDatabase, $MessagesTable, Message>),
    Message,
    PrefetchHooks Function()> {
  $$MessagesTableTableManager(_$AppDatabase db, $MessagesTable table)
      : super(TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$MessagesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$MessagesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$MessagesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback: ({
            Value<String> id = const Value.absent(),
            Value<String> sessionId = const Value.absent(),
            Value<String> role = const Value.absent(),
            Value<String?> characterId = const Value.absent(),
            Value<String> content = const Value.absent(),
            Value<String?> modelId = const Value.absent(),
            Value<String?> provenance = const Value.absent(),
            Value<String?> groupId = const Value.absent(),
            Value<int> version = const Value.absent(),
            Value<bool> isSelected = const Value.absent(),
            Value<String?> variant = const Value.absent(),
            Value<String> storyLineId = const Value.absent(),
            Value<DateTime> createdAt = const Value.absent(),
            Value<String> visibility = const Value.absent(),
            Value<String?> quarantineReason = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) =>
              MessagesCompanion(
            id: id,
            sessionId: sessionId,
            role: role,
            characterId: characterId,
            content: content,
            modelId: modelId,
            provenance: provenance,
            groupId: groupId,
            version: version,
            isSelected: isSelected,
            variant: variant,
            storyLineId: storyLineId,
            createdAt: createdAt,
            visibility: visibility,
            quarantineReason: quarantineReason,
            rowid: rowid,
          ),
          createCompanionCallback: ({
            required String id,
            required String sessionId,
            required String role,
            Value<String?> characterId = const Value.absent(),
            Value<String> content = const Value.absent(),
            Value<String?> modelId = const Value.absent(),
            Value<String?> provenance = const Value.absent(),
            Value<String?> groupId = const Value.absent(),
            Value<int> version = const Value.absent(),
            Value<bool> isSelected = const Value.absent(),
            Value<String?> variant = const Value.absent(),
            Value<String> storyLineId = const Value.absent(),
            Value<DateTime> createdAt = const Value.absent(),
            Value<String> visibility = const Value.absent(),
            Value<String?> quarantineReason = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) =>
              MessagesCompanion.insert(
            id: id,
            sessionId: sessionId,
            role: role,
            characterId: characterId,
            content: content,
            modelId: modelId,
            provenance: provenance,
            groupId: groupId,
            version: version,
            isSelected: isSelected,
            variant: variant,
            storyLineId: storyLineId,
            createdAt: createdAt,
            visibility: visibility,
            quarantineReason: quarantineReason,
            rowid: rowid,
          ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ));
}

typedef $$MessagesTableProcessedTableManager = ProcessedTableManager<
    _$AppDatabase,
    $MessagesTable,
    Message,
    $$MessagesTableFilterComposer,
    $$MessagesTableOrderingComposer,
    $$MessagesTableAnnotationComposer,
    $$MessagesTableCreateCompanionBuilder,
    $$MessagesTableUpdateCompanionBuilder,
    (Message, BaseReferences<_$AppDatabase, $MessagesTable, Message>),
    Message,
    PrefetchHooks Function()>;
typedef $$QuarantineAuditsTableCreateCompanionBuilder
    = QuarantineAuditsCompanion Function({
  required String id,
  required String sessionId,
  required String storyLineId,
  required String messageId,
  required String characterId,
  required String action,
  Value<String?> reasonSummary,
  required int effectiveHistoryRevisionBefore,
  required int effectiveHistoryRevisionAfter,
  Value<DateTime> createdAt,
  Value<int> rowid,
});
typedef $$QuarantineAuditsTableUpdateCompanionBuilder
    = QuarantineAuditsCompanion Function({
  Value<String> id,
  Value<String> sessionId,
  Value<String> storyLineId,
  Value<String> messageId,
  Value<String> characterId,
  Value<String> action,
  Value<String?> reasonSummary,
  Value<int> effectiveHistoryRevisionBefore,
  Value<int> effectiveHistoryRevisionAfter,
  Value<DateTime> createdAt,
  Value<int> rowid,
});

class $$QuarantineAuditsTableFilterComposer
    extends Composer<_$AppDatabase, $QuarantineAuditsTable> {
  $$QuarantineAuditsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get sessionId => $composableBuilder(
      column: $table.sessionId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get storyLineId => $composableBuilder(
      column: $table.storyLineId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get messageId => $composableBuilder(
      column: $table.messageId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get characterId => $composableBuilder(
      column: $table.characterId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get action => $composableBuilder(
      column: $table.action, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get reasonSummary => $composableBuilder(
      column: $table.reasonSummary, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get effectiveHistoryRevisionBefore => $composableBuilder(
      column: $table.effectiveHistoryRevisionBefore,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get effectiveHistoryRevisionAfter => $composableBuilder(
      column: $table.effectiveHistoryRevisionAfter,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnFilters(column));
}

class $$QuarantineAuditsTableOrderingComposer
    extends Composer<_$AppDatabase, $QuarantineAuditsTable> {
  $$QuarantineAuditsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get sessionId => $composableBuilder(
      column: $table.sessionId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get storyLineId => $composableBuilder(
      column: $table.storyLineId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get messageId => $composableBuilder(
      column: $table.messageId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get characterId => $composableBuilder(
      column: $table.characterId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get action => $composableBuilder(
      column: $table.action, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get reasonSummary => $composableBuilder(
      column: $table.reasonSummary,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get effectiveHistoryRevisionBefore => $composableBuilder(
      column: $table.effectiveHistoryRevisionBefore,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get effectiveHistoryRevisionAfter => $composableBuilder(
      column: $table.effectiveHistoryRevisionAfter,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnOrderings(column));
}

class $$QuarantineAuditsTableAnnotationComposer
    extends Composer<_$AppDatabase, $QuarantineAuditsTable> {
  $$QuarantineAuditsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get sessionId =>
      $composableBuilder(column: $table.sessionId, builder: (column) => column);

  GeneratedColumn<String> get storyLineId => $composableBuilder(
      column: $table.storyLineId, builder: (column) => column);

  GeneratedColumn<String> get messageId =>
      $composableBuilder(column: $table.messageId, builder: (column) => column);

  GeneratedColumn<String> get characterId => $composableBuilder(
      column: $table.characterId, builder: (column) => column);

  GeneratedColumn<String> get action =>
      $composableBuilder(column: $table.action, builder: (column) => column);

  GeneratedColumn<String> get reasonSummary => $composableBuilder(
      column: $table.reasonSummary, builder: (column) => column);

  GeneratedColumn<int> get effectiveHistoryRevisionBefore => $composableBuilder(
      column: $table.effectiveHistoryRevisionBefore,
      builder: (column) => column);

  GeneratedColumn<int> get effectiveHistoryRevisionAfter => $composableBuilder(
      column: $table.effectiveHistoryRevisionAfter,
      builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);
}

class $$QuarantineAuditsTableTableManager extends RootTableManager<
    _$AppDatabase,
    $QuarantineAuditsTable,
    QuarantineAudit,
    $$QuarantineAuditsTableFilterComposer,
    $$QuarantineAuditsTableOrderingComposer,
    $$QuarantineAuditsTableAnnotationComposer,
    $$QuarantineAuditsTableCreateCompanionBuilder,
    $$QuarantineAuditsTableUpdateCompanionBuilder,
    (
      QuarantineAudit,
      BaseReferences<_$AppDatabase, $QuarantineAuditsTable, QuarantineAudit>
    ),
    QuarantineAudit,
    PrefetchHooks Function()> {
  $$QuarantineAuditsTableTableManager(
      _$AppDatabase db, $QuarantineAuditsTable table)
      : super(TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$QuarantineAuditsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$QuarantineAuditsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$QuarantineAuditsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback: ({
            Value<String> id = const Value.absent(),
            Value<String> sessionId = const Value.absent(),
            Value<String> storyLineId = const Value.absent(),
            Value<String> messageId = const Value.absent(),
            Value<String> characterId = const Value.absent(),
            Value<String> action = const Value.absent(),
            Value<String?> reasonSummary = const Value.absent(),
            Value<int> effectiveHistoryRevisionBefore = const Value.absent(),
            Value<int> effectiveHistoryRevisionAfter = const Value.absent(),
            Value<DateTime> createdAt = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) =>
              QuarantineAuditsCompanion(
            id: id,
            sessionId: sessionId,
            storyLineId: storyLineId,
            messageId: messageId,
            characterId: characterId,
            action: action,
            reasonSummary: reasonSummary,
            effectiveHistoryRevisionBefore: effectiveHistoryRevisionBefore,
            effectiveHistoryRevisionAfter: effectiveHistoryRevisionAfter,
            createdAt: createdAt,
            rowid: rowid,
          ),
          createCompanionCallback: ({
            required String id,
            required String sessionId,
            required String storyLineId,
            required String messageId,
            required String characterId,
            required String action,
            Value<String?> reasonSummary = const Value.absent(),
            required int effectiveHistoryRevisionBefore,
            required int effectiveHistoryRevisionAfter,
            Value<DateTime> createdAt = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) =>
              QuarantineAuditsCompanion.insert(
            id: id,
            sessionId: sessionId,
            storyLineId: storyLineId,
            messageId: messageId,
            characterId: characterId,
            action: action,
            reasonSummary: reasonSummary,
            effectiveHistoryRevisionBefore: effectiveHistoryRevisionBefore,
            effectiveHistoryRevisionAfter: effectiveHistoryRevisionAfter,
            createdAt: createdAt,
            rowid: rowid,
          ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ));
}

typedef $$QuarantineAuditsTableProcessedTableManager = ProcessedTableManager<
    _$AppDatabase,
    $QuarantineAuditsTable,
    QuarantineAudit,
    $$QuarantineAuditsTableFilterComposer,
    $$QuarantineAuditsTableOrderingComposer,
    $$QuarantineAuditsTableAnnotationComposer,
    $$QuarantineAuditsTableCreateCompanionBuilder,
    $$QuarantineAuditsTableUpdateCompanionBuilder,
    (
      QuarantineAudit,
      BaseReferences<_$AppDatabase, $QuarantineAuditsTable, QuarantineAudit>
    ),
    QuarantineAudit,
    PrefetchHooks Function()>;
typedef $$MemoriesTableCreateCompanionBuilder = MemoriesCompanion Function({
  required String id,
  required String sessionId,
  Value<String?> characterId,
  Value<String> content,
  Value<String> embedding,
  Value<double> importance,
  Value<String> importanceDims,
  Value<String?> prevId,
  Value<bool> isSuperseded,
  Value<String> storyLineId,
  Value<String> visibility,
  Value<String?> sourceMessageId,
  Value<int> effectiveHistoryRevision,
  Value<String> effectiveHistoryDigest,
  Value<DateTime> createdAt,
  Value<int> rowid,
});
typedef $$MemoriesTableUpdateCompanionBuilder = MemoriesCompanion Function({
  Value<String> id,
  Value<String> sessionId,
  Value<String?> characterId,
  Value<String> content,
  Value<String> embedding,
  Value<double> importance,
  Value<String> importanceDims,
  Value<String?> prevId,
  Value<bool> isSuperseded,
  Value<String> storyLineId,
  Value<String> visibility,
  Value<String?> sourceMessageId,
  Value<int> effectiveHistoryRevision,
  Value<String> effectiveHistoryDigest,
  Value<DateTime> createdAt,
  Value<int> rowid,
});

class $$MemoriesTableFilterComposer
    extends Composer<_$AppDatabase, $MemoriesTable> {
  $$MemoriesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get sessionId => $composableBuilder(
      column: $table.sessionId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get characterId => $composableBuilder(
      column: $table.characterId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get content => $composableBuilder(
      column: $table.content, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get embedding => $composableBuilder(
      column: $table.embedding, builder: (column) => ColumnFilters(column));

  ColumnFilters<double> get importance => $composableBuilder(
      column: $table.importance, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get importanceDims => $composableBuilder(
      column: $table.importanceDims,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get prevId => $composableBuilder(
      column: $table.prevId, builder: (column) => ColumnFilters(column));

  ColumnFilters<bool> get isSuperseded => $composableBuilder(
      column: $table.isSuperseded, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get storyLineId => $composableBuilder(
      column: $table.storyLineId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get visibility => $composableBuilder(
      column: $table.visibility, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get sourceMessageId => $composableBuilder(
      column: $table.sourceMessageId,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get effectiveHistoryRevision => $composableBuilder(
      column: $table.effectiveHistoryRevision,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get effectiveHistoryDigest => $composableBuilder(
      column: $table.effectiveHistoryDigest,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnFilters(column));
}

class $$MemoriesTableOrderingComposer
    extends Composer<_$AppDatabase, $MemoriesTable> {
  $$MemoriesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get sessionId => $composableBuilder(
      column: $table.sessionId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get characterId => $composableBuilder(
      column: $table.characterId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get content => $composableBuilder(
      column: $table.content, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get embedding => $composableBuilder(
      column: $table.embedding, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<double> get importance => $composableBuilder(
      column: $table.importance, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get importanceDims => $composableBuilder(
      column: $table.importanceDims,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get prevId => $composableBuilder(
      column: $table.prevId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<bool> get isSuperseded => $composableBuilder(
      column: $table.isSuperseded,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get storyLineId => $composableBuilder(
      column: $table.storyLineId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get visibility => $composableBuilder(
      column: $table.visibility, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get sourceMessageId => $composableBuilder(
      column: $table.sourceMessageId,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get effectiveHistoryRevision => $composableBuilder(
      column: $table.effectiveHistoryRevision,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get effectiveHistoryDigest => $composableBuilder(
      column: $table.effectiveHistoryDigest,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnOrderings(column));
}

class $$MemoriesTableAnnotationComposer
    extends Composer<_$AppDatabase, $MemoriesTable> {
  $$MemoriesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get sessionId =>
      $composableBuilder(column: $table.sessionId, builder: (column) => column);

  GeneratedColumn<String> get characterId => $composableBuilder(
      column: $table.characterId, builder: (column) => column);

  GeneratedColumn<String> get content =>
      $composableBuilder(column: $table.content, builder: (column) => column);

  GeneratedColumn<String> get embedding =>
      $composableBuilder(column: $table.embedding, builder: (column) => column);

  GeneratedColumn<double> get importance => $composableBuilder(
      column: $table.importance, builder: (column) => column);

  GeneratedColumn<String> get importanceDims => $composableBuilder(
      column: $table.importanceDims, builder: (column) => column);

  GeneratedColumn<String> get prevId =>
      $composableBuilder(column: $table.prevId, builder: (column) => column);

  GeneratedColumn<bool> get isSuperseded => $composableBuilder(
      column: $table.isSuperseded, builder: (column) => column);

  GeneratedColumn<String> get storyLineId => $composableBuilder(
      column: $table.storyLineId, builder: (column) => column);

  GeneratedColumn<String> get visibility => $composableBuilder(
      column: $table.visibility, builder: (column) => column);

  GeneratedColumn<String> get sourceMessageId => $composableBuilder(
      column: $table.sourceMessageId, builder: (column) => column);

  GeneratedColumn<int> get effectiveHistoryRevision => $composableBuilder(
      column: $table.effectiveHistoryRevision, builder: (column) => column);

  GeneratedColumn<String> get effectiveHistoryDigest => $composableBuilder(
      column: $table.effectiveHistoryDigest, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);
}

class $$MemoriesTableTableManager extends RootTableManager<
    _$AppDatabase,
    $MemoriesTable,
    Memory,
    $$MemoriesTableFilterComposer,
    $$MemoriesTableOrderingComposer,
    $$MemoriesTableAnnotationComposer,
    $$MemoriesTableCreateCompanionBuilder,
    $$MemoriesTableUpdateCompanionBuilder,
    (Memory, BaseReferences<_$AppDatabase, $MemoriesTable, Memory>),
    Memory,
    PrefetchHooks Function()> {
  $$MemoriesTableTableManager(_$AppDatabase db, $MemoriesTable table)
      : super(TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$MemoriesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$MemoriesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$MemoriesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback: ({
            Value<String> id = const Value.absent(),
            Value<String> sessionId = const Value.absent(),
            Value<String?> characterId = const Value.absent(),
            Value<String> content = const Value.absent(),
            Value<String> embedding = const Value.absent(),
            Value<double> importance = const Value.absent(),
            Value<String> importanceDims = const Value.absent(),
            Value<String?> prevId = const Value.absent(),
            Value<bool> isSuperseded = const Value.absent(),
            Value<String> storyLineId = const Value.absent(),
            Value<String> visibility = const Value.absent(),
            Value<String?> sourceMessageId = const Value.absent(),
            Value<int> effectiveHistoryRevision = const Value.absent(),
            Value<String> effectiveHistoryDigest = const Value.absent(),
            Value<DateTime> createdAt = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) =>
              MemoriesCompanion(
            id: id,
            sessionId: sessionId,
            characterId: characterId,
            content: content,
            embedding: embedding,
            importance: importance,
            importanceDims: importanceDims,
            prevId: prevId,
            isSuperseded: isSuperseded,
            storyLineId: storyLineId,
            visibility: visibility,
            sourceMessageId: sourceMessageId,
            effectiveHistoryRevision: effectiveHistoryRevision,
            effectiveHistoryDigest: effectiveHistoryDigest,
            createdAt: createdAt,
            rowid: rowid,
          ),
          createCompanionCallback: ({
            required String id,
            required String sessionId,
            Value<String?> characterId = const Value.absent(),
            Value<String> content = const Value.absent(),
            Value<String> embedding = const Value.absent(),
            Value<double> importance = const Value.absent(),
            Value<String> importanceDims = const Value.absent(),
            Value<String?> prevId = const Value.absent(),
            Value<bool> isSuperseded = const Value.absent(),
            Value<String> storyLineId = const Value.absent(),
            Value<String> visibility = const Value.absent(),
            Value<String?> sourceMessageId = const Value.absent(),
            Value<int> effectiveHistoryRevision = const Value.absent(),
            Value<String> effectiveHistoryDigest = const Value.absent(),
            Value<DateTime> createdAt = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) =>
              MemoriesCompanion.insert(
            id: id,
            sessionId: sessionId,
            characterId: characterId,
            content: content,
            embedding: embedding,
            importance: importance,
            importanceDims: importanceDims,
            prevId: prevId,
            isSuperseded: isSuperseded,
            storyLineId: storyLineId,
            visibility: visibility,
            sourceMessageId: sourceMessageId,
            effectiveHistoryRevision: effectiveHistoryRevision,
            effectiveHistoryDigest: effectiveHistoryDigest,
            createdAt: createdAt,
            rowid: rowid,
          ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ));
}

typedef $$MemoriesTableProcessedTableManager = ProcessedTableManager<
    _$AppDatabase,
    $MemoriesTable,
    Memory,
    $$MemoriesTableFilterComposer,
    $$MemoriesTableOrderingComposer,
    $$MemoriesTableAnnotationComposer,
    $$MemoriesTableCreateCompanionBuilder,
    $$MemoriesTableUpdateCompanionBuilder,
    (Memory, BaseReferences<_$AppDatabase, $MemoriesTable, Memory>),
    Memory,
    PrefetchHooks Function()>;
typedef $$UsageStatsTableCreateCompanionBuilder = UsageStatsCompanion Function({
  required String id,
  required String model,
  Value<int> promptTokens,
  Value<int> cachedTokens,
  Value<int> completionTokens,
  Value<DateTime> createdAt,
  Value<int> rowid,
});
typedef $$UsageStatsTableUpdateCompanionBuilder = UsageStatsCompanion Function({
  Value<String> id,
  Value<String> model,
  Value<int> promptTokens,
  Value<int> cachedTokens,
  Value<int> completionTokens,
  Value<DateTime> createdAt,
  Value<int> rowid,
});

class $$UsageStatsTableFilterComposer
    extends Composer<_$AppDatabase, $UsageStatsTable> {
  $$UsageStatsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get model => $composableBuilder(
      column: $table.model, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get promptTokens => $composableBuilder(
      column: $table.promptTokens, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get cachedTokens => $composableBuilder(
      column: $table.cachedTokens, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get completionTokens => $composableBuilder(
      column: $table.completionTokens,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnFilters(column));
}

class $$UsageStatsTableOrderingComposer
    extends Composer<_$AppDatabase, $UsageStatsTable> {
  $$UsageStatsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get model => $composableBuilder(
      column: $table.model, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get promptTokens => $composableBuilder(
      column: $table.promptTokens,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get cachedTokens => $composableBuilder(
      column: $table.cachedTokens,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get completionTokens => $composableBuilder(
      column: $table.completionTokens,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnOrderings(column));
}

class $$UsageStatsTableAnnotationComposer
    extends Composer<_$AppDatabase, $UsageStatsTable> {
  $$UsageStatsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get model =>
      $composableBuilder(column: $table.model, builder: (column) => column);

  GeneratedColumn<int> get promptTokens => $composableBuilder(
      column: $table.promptTokens, builder: (column) => column);

  GeneratedColumn<int> get cachedTokens => $composableBuilder(
      column: $table.cachedTokens, builder: (column) => column);

  GeneratedColumn<int> get completionTokens => $composableBuilder(
      column: $table.completionTokens, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);
}

class $$UsageStatsTableTableManager extends RootTableManager<
    _$AppDatabase,
    $UsageStatsTable,
    UsageStat,
    $$UsageStatsTableFilterComposer,
    $$UsageStatsTableOrderingComposer,
    $$UsageStatsTableAnnotationComposer,
    $$UsageStatsTableCreateCompanionBuilder,
    $$UsageStatsTableUpdateCompanionBuilder,
    (UsageStat, BaseReferences<_$AppDatabase, $UsageStatsTable, UsageStat>),
    UsageStat,
    PrefetchHooks Function()> {
  $$UsageStatsTableTableManager(_$AppDatabase db, $UsageStatsTable table)
      : super(TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$UsageStatsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$UsageStatsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$UsageStatsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback: ({
            Value<String> id = const Value.absent(),
            Value<String> model = const Value.absent(),
            Value<int> promptTokens = const Value.absent(),
            Value<int> cachedTokens = const Value.absent(),
            Value<int> completionTokens = const Value.absent(),
            Value<DateTime> createdAt = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) =>
              UsageStatsCompanion(
            id: id,
            model: model,
            promptTokens: promptTokens,
            cachedTokens: cachedTokens,
            completionTokens: completionTokens,
            createdAt: createdAt,
            rowid: rowid,
          ),
          createCompanionCallback: ({
            required String id,
            required String model,
            Value<int> promptTokens = const Value.absent(),
            Value<int> cachedTokens = const Value.absent(),
            Value<int> completionTokens = const Value.absent(),
            Value<DateTime> createdAt = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) =>
              UsageStatsCompanion.insert(
            id: id,
            model: model,
            promptTokens: promptTokens,
            cachedTokens: cachedTokens,
            completionTokens: completionTokens,
            createdAt: createdAt,
            rowid: rowid,
          ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ));
}

typedef $$UsageStatsTableProcessedTableManager = ProcessedTableManager<
    _$AppDatabase,
    $UsageStatsTable,
    UsageStat,
    $$UsageStatsTableFilterComposer,
    $$UsageStatsTableOrderingComposer,
    $$UsageStatsTableAnnotationComposer,
    $$UsageStatsTableCreateCompanionBuilder,
    $$UsageStatsTableUpdateCompanionBuilder,
    (UsageStat, BaseReferences<_$AppDatabase, $UsageStatsTable, UsageStat>),
    UsageStat,
    PrefetchHooks Function()>;
typedef $$WorldbooksTableCreateCompanionBuilder = WorldbooksCompanion Function({
  required String id,
  required String name,
  Value<String> description,
  Value<String> entries,
  Value<String> loadMode,
  Value<int?> recursiveScanning,
  Value<String?> novelId,
  Value<DateTime> createdAt,
  Value<int> rowid,
});
typedef $$WorldbooksTableUpdateCompanionBuilder = WorldbooksCompanion Function({
  Value<String> id,
  Value<String> name,
  Value<String> description,
  Value<String> entries,
  Value<String> loadMode,
  Value<int?> recursiveScanning,
  Value<String?> novelId,
  Value<DateTime> createdAt,
  Value<int> rowid,
});

class $$WorldbooksTableFilterComposer
    extends Composer<_$AppDatabase, $WorldbooksTable> {
  $$WorldbooksTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get name => $composableBuilder(
      column: $table.name, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get description => $composableBuilder(
      column: $table.description, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get entries => $composableBuilder(
      column: $table.entries, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get loadMode => $composableBuilder(
      column: $table.loadMode, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get recursiveScanning => $composableBuilder(
      column: $table.recursiveScanning,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get novelId => $composableBuilder(
      column: $table.novelId, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnFilters(column));
}

class $$WorldbooksTableOrderingComposer
    extends Composer<_$AppDatabase, $WorldbooksTable> {
  $$WorldbooksTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get name => $composableBuilder(
      column: $table.name, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get description => $composableBuilder(
      column: $table.description, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get entries => $composableBuilder(
      column: $table.entries, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get loadMode => $composableBuilder(
      column: $table.loadMode, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get recursiveScanning => $composableBuilder(
      column: $table.recursiveScanning,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get novelId => $composableBuilder(
      column: $table.novelId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnOrderings(column));
}

class $$WorldbooksTableAnnotationComposer
    extends Composer<_$AppDatabase, $WorldbooksTable> {
  $$WorldbooksTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<String> get description => $composableBuilder(
      column: $table.description, builder: (column) => column);

  GeneratedColumn<String> get entries =>
      $composableBuilder(column: $table.entries, builder: (column) => column);

  GeneratedColumn<String> get loadMode =>
      $composableBuilder(column: $table.loadMode, builder: (column) => column);

  GeneratedColumn<int> get recursiveScanning => $composableBuilder(
      column: $table.recursiveScanning, builder: (column) => column);

  GeneratedColumn<String> get novelId =>
      $composableBuilder(column: $table.novelId, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);
}

class $$WorldbooksTableTableManager extends RootTableManager<
    _$AppDatabase,
    $WorldbooksTable,
    Worldbook,
    $$WorldbooksTableFilterComposer,
    $$WorldbooksTableOrderingComposer,
    $$WorldbooksTableAnnotationComposer,
    $$WorldbooksTableCreateCompanionBuilder,
    $$WorldbooksTableUpdateCompanionBuilder,
    (Worldbook, BaseReferences<_$AppDatabase, $WorldbooksTable, Worldbook>),
    Worldbook,
    PrefetchHooks Function()> {
  $$WorldbooksTableTableManager(_$AppDatabase db, $WorldbooksTable table)
      : super(TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$WorldbooksTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$WorldbooksTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$WorldbooksTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback: ({
            Value<String> id = const Value.absent(),
            Value<String> name = const Value.absent(),
            Value<String> description = const Value.absent(),
            Value<String> entries = const Value.absent(),
            Value<String> loadMode = const Value.absent(),
            Value<int?> recursiveScanning = const Value.absent(),
            Value<String?> novelId = const Value.absent(),
            Value<DateTime> createdAt = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) =>
              WorldbooksCompanion(
            id: id,
            name: name,
            description: description,
            entries: entries,
            loadMode: loadMode,
            recursiveScanning: recursiveScanning,
            novelId: novelId,
            createdAt: createdAt,
            rowid: rowid,
          ),
          createCompanionCallback: ({
            required String id,
            required String name,
            Value<String> description = const Value.absent(),
            Value<String> entries = const Value.absent(),
            Value<String> loadMode = const Value.absent(),
            Value<int?> recursiveScanning = const Value.absent(),
            Value<String?> novelId = const Value.absent(),
            Value<DateTime> createdAt = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) =>
              WorldbooksCompanion.insert(
            id: id,
            name: name,
            description: description,
            entries: entries,
            loadMode: loadMode,
            recursiveScanning: recursiveScanning,
            novelId: novelId,
            createdAt: createdAt,
            rowid: rowid,
          ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ));
}

typedef $$WorldbooksTableProcessedTableManager = ProcessedTableManager<
    _$AppDatabase,
    $WorldbooksTable,
    Worldbook,
    $$WorldbooksTableFilterComposer,
    $$WorldbooksTableOrderingComposer,
    $$WorldbooksTableAnnotationComposer,
    $$WorldbooksTableCreateCompanionBuilder,
    $$WorldbooksTableUpdateCompanionBuilder,
    (Worldbook, BaseReferences<_$AppDatabase, $WorldbooksTable, Worldbook>),
    Worldbook,
    PrefetchHooks Function()>;
typedef $$ActorStateTemplatesTableCreateCompanionBuilder
    = ActorStateTemplatesCompanion Function({
  required String id,
  required String name,
  Value<String> description,
  Value<String> systemJson,
  Value<DateTime> createdAt,
  Value<int> rowid,
});
typedef $$ActorStateTemplatesTableUpdateCompanionBuilder
    = ActorStateTemplatesCompanion Function({
  Value<String> id,
  Value<String> name,
  Value<String> description,
  Value<String> systemJson,
  Value<DateTime> createdAt,
  Value<int> rowid,
});

class $$ActorStateTemplatesTableFilterComposer
    extends Composer<_$AppDatabase, $ActorStateTemplatesTable> {
  $$ActorStateTemplatesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get name => $composableBuilder(
      column: $table.name, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get description => $composableBuilder(
      column: $table.description, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get systemJson => $composableBuilder(
      column: $table.systemJson, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnFilters(column));
}

class $$ActorStateTemplatesTableOrderingComposer
    extends Composer<_$AppDatabase, $ActorStateTemplatesTable> {
  $$ActorStateTemplatesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get name => $composableBuilder(
      column: $table.name, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get description => $composableBuilder(
      column: $table.description, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get systemJson => $composableBuilder(
      column: $table.systemJson, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnOrderings(column));
}

class $$ActorStateTemplatesTableAnnotationComposer
    extends Composer<_$AppDatabase, $ActorStateTemplatesTable> {
  $$ActorStateTemplatesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<String> get description => $composableBuilder(
      column: $table.description, builder: (column) => column);

  GeneratedColumn<String> get systemJson => $composableBuilder(
      column: $table.systemJson, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);
}

class $$ActorStateTemplatesTableTableManager extends RootTableManager<
    _$AppDatabase,
    $ActorStateTemplatesTable,
    ActorStateTemplate,
    $$ActorStateTemplatesTableFilterComposer,
    $$ActorStateTemplatesTableOrderingComposer,
    $$ActorStateTemplatesTableAnnotationComposer,
    $$ActorStateTemplatesTableCreateCompanionBuilder,
    $$ActorStateTemplatesTableUpdateCompanionBuilder,
    (
      ActorStateTemplate,
      BaseReferences<_$AppDatabase, $ActorStateTemplatesTable,
          ActorStateTemplate>
    ),
    ActorStateTemplate,
    PrefetchHooks Function()> {
  $$ActorStateTemplatesTableTableManager(
      _$AppDatabase db, $ActorStateTemplatesTable table)
      : super(TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$ActorStateTemplatesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$ActorStateTemplatesTableOrderingComposer(
                  $db: db, $table: table),
          createComputedFieldComposer: () =>
              $$ActorStateTemplatesTableAnnotationComposer(
                  $db: db, $table: table),
          updateCompanionCallback: ({
            Value<String> id = const Value.absent(),
            Value<String> name = const Value.absent(),
            Value<String> description = const Value.absent(),
            Value<String> systemJson = const Value.absent(),
            Value<DateTime> createdAt = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) =>
              ActorStateTemplatesCompanion(
            id: id,
            name: name,
            description: description,
            systemJson: systemJson,
            createdAt: createdAt,
            rowid: rowid,
          ),
          createCompanionCallback: ({
            required String id,
            required String name,
            Value<String> description = const Value.absent(),
            Value<String> systemJson = const Value.absent(),
            Value<DateTime> createdAt = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) =>
              ActorStateTemplatesCompanion.insert(
            id: id,
            name: name,
            description: description,
            systemJson: systemJson,
            createdAt: createdAt,
            rowid: rowid,
          ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ));
}

typedef $$ActorStateTemplatesTableProcessedTableManager = ProcessedTableManager<
    _$AppDatabase,
    $ActorStateTemplatesTable,
    ActorStateTemplate,
    $$ActorStateTemplatesTableFilterComposer,
    $$ActorStateTemplatesTableOrderingComposer,
    $$ActorStateTemplatesTableAnnotationComposer,
    $$ActorStateTemplatesTableCreateCompanionBuilder,
    $$ActorStateTemplatesTableUpdateCompanionBuilder,
    (
      ActorStateTemplate,
      BaseReferences<_$AppDatabase, $ActorStateTemplatesTable,
          ActorStateTemplate>
    ),
    ActorStateTemplate,
    PrefetchHooks Function()>;
typedef $$ScenariosTableCreateCompanionBuilder = ScenariosCompanion Function({
  required String id,
  required String name,
  Value<String> description,
  Value<String?> cover,
  Value<String> data,
  Value<DateTime> createdAt,
  Value<String> kind,
  Value<int> rowid,
});
typedef $$ScenariosTableUpdateCompanionBuilder = ScenariosCompanion Function({
  Value<String> id,
  Value<String> name,
  Value<String> description,
  Value<String?> cover,
  Value<String> data,
  Value<DateTime> createdAt,
  Value<String> kind,
  Value<int> rowid,
});

class $$ScenariosTableFilterComposer
    extends Composer<_$AppDatabase, $ScenariosTable> {
  $$ScenariosTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get name => $composableBuilder(
      column: $table.name, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get description => $composableBuilder(
      column: $table.description, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get cover => $composableBuilder(
      column: $table.cover, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get data => $composableBuilder(
      column: $table.data, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get kind => $composableBuilder(
      column: $table.kind, builder: (column) => ColumnFilters(column));
}

class $$ScenariosTableOrderingComposer
    extends Composer<_$AppDatabase, $ScenariosTable> {
  $$ScenariosTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get name => $composableBuilder(
      column: $table.name, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get description => $composableBuilder(
      column: $table.description, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get cover => $composableBuilder(
      column: $table.cover, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get data => $composableBuilder(
      column: $table.data, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get kind => $composableBuilder(
      column: $table.kind, builder: (column) => ColumnOrderings(column));
}

class $$ScenariosTableAnnotationComposer
    extends Composer<_$AppDatabase, $ScenariosTable> {
  $$ScenariosTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<String> get description => $composableBuilder(
      column: $table.description, builder: (column) => column);

  GeneratedColumn<String> get cover =>
      $composableBuilder(column: $table.cover, builder: (column) => column);

  GeneratedColumn<String> get data =>
      $composableBuilder(column: $table.data, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);

  GeneratedColumn<String> get kind =>
      $composableBuilder(column: $table.kind, builder: (column) => column);
}

class $$ScenariosTableTableManager extends RootTableManager<
    _$AppDatabase,
    $ScenariosTable,
    Scenario,
    $$ScenariosTableFilterComposer,
    $$ScenariosTableOrderingComposer,
    $$ScenariosTableAnnotationComposer,
    $$ScenariosTableCreateCompanionBuilder,
    $$ScenariosTableUpdateCompanionBuilder,
    (Scenario, BaseReferences<_$AppDatabase, $ScenariosTable, Scenario>),
    Scenario,
    PrefetchHooks Function()> {
  $$ScenariosTableTableManager(_$AppDatabase db, $ScenariosTable table)
      : super(TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$ScenariosTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$ScenariosTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$ScenariosTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback: ({
            Value<String> id = const Value.absent(),
            Value<String> name = const Value.absent(),
            Value<String> description = const Value.absent(),
            Value<String?> cover = const Value.absent(),
            Value<String> data = const Value.absent(),
            Value<DateTime> createdAt = const Value.absent(),
            Value<String> kind = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) =>
              ScenariosCompanion(
            id: id,
            name: name,
            description: description,
            cover: cover,
            data: data,
            createdAt: createdAt,
            kind: kind,
            rowid: rowid,
          ),
          createCompanionCallback: ({
            required String id,
            required String name,
            Value<String> description = const Value.absent(),
            Value<String?> cover = const Value.absent(),
            Value<String> data = const Value.absent(),
            Value<DateTime> createdAt = const Value.absent(),
            Value<String> kind = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) =>
              ScenariosCompanion.insert(
            id: id,
            name: name,
            description: description,
            cover: cover,
            data: data,
            createdAt: createdAt,
            kind: kind,
            rowid: rowid,
          ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ));
}

typedef $$ScenariosTableProcessedTableManager = ProcessedTableManager<
    _$AppDatabase,
    $ScenariosTable,
    Scenario,
    $$ScenariosTableFilterComposer,
    $$ScenariosTableOrderingComposer,
    $$ScenariosTableAnnotationComposer,
    $$ScenariosTableCreateCompanionBuilder,
    $$ScenariosTableUpdateCompanionBuilder,
    (Scenario, BaseReferences<_$AppDatabase, $ScenariosTable, Scenario>),
    Scenario,
    PrefetchHooks Function()>;
typedef $$ManuscriptChaptersTableCreateCompanionBuilder
    = ManuscriptChaptersCompanion Function({
  required String id,
  required String novelId,
  Value<String> volume,
  required String title,
  Value<String> content,
  Value<String> summary,
  Value<bool> confirmed,
  Value<int> revision,
  Value<int> sort,
  Value<DateTime> createdAt,
  Value<DateTime> updatedAt,
  Value<int> rowid,
});
typedef $$ManuscriptChaptersTableUpdateCompanionBuilder
    = ManuscriptChaptersCompanion Function({
  Value<String> id,
  Value<String> novelId,
  Value<String> volume,
  Value<String> title,
  Value<String> content,
  Value<String> summary,
  Value<bool> confirmed,
  Value<int> revision,
  Value<int> sort,
  Value<DateTime> createdAt,
  Value<DateTime> updatedAt,
  Value<int> rowid,
});

class $$ManuscriptChaptersTableFilterComposer
    extends Composer<_$AppDatabase, $ManuscriptChaptersTable> {
  $$ManuscriptChaptersTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get novelId => $composableBuilder(
      column: $table.novelId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get volume => $composableBuilder(
      column: $table.volume, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get title => $composableBuilder(
      column: $table.title, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get content => $composableBuilder(
      column: $table.content, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get summary => $composableBuilder(
      column: $table.summary, builder: (column) => ColumnFilters(column));

  ColumnFilters<bool> get confirmed => $composableBuilder(
      column: $table.confirmed, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get revision => $composableBuilder(
      column: $table.revision, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get sort => $composableBuilder(
      column: $table.sort, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get updatedAt => $composableBuilder(
      column: $table.updatedAt, builder: (column) => ColumnFilters(column));
}

class $$ManuscriptChaptersTableOrderingComposer
    extends Composer<_$AppDatabase, $ManuscriptChaptersTable> {
  $$ManuscriptChaptersTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get novelId => $composableBuilder(
      column: $table.novelId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get volume => $composableBuilder(
      column: $table.volume, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get title => $composableBuilder(
      column: $table.title, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get content => $composableBuilder(
      column: $table.content, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get summary => $composableBuilder(
      column: $table.summary, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<bool> get confirmed => $composableBuilder(
      column: $table.confirmed, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get revision => $composableBuilder(
      column: $table.revision, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get sort => $composableBuilder(
      column: $table.sort, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get updatedAt => $composableBuilder(
      column: $table.updatedAt, builder: (column) => ColumnOrderings(column));
}

class $$ManuscriptChaptersTableAnnotationComposer
    extends Composer<_$AppDatabase, $ManuscriptChaptersTable> {
  $$ManuscriptChaptersTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get novelId =>
      $composableBuilder(column: $table.novelId, builder: (column) => column);

  GeneratedColumn<String> get volume =>
      $composableBuilder(column: $table.volume, builder: (column) => column);

  GeneratedColumn<String> get title =>
      $composableBuilder(column: $table.title, builder: (column) => column);

  GeneratedColumn<String> get content =>
      $composableBuilder(column: $table.content, builder: (column) => column);

  GeneratedColumn<String> get summary =>
      $composableBuilder(column: $table.summary, builder: (column) => column);

  GeneratedColumn<bool> get confirmed =>
      $composableBuilder(column: $table.confirmed, builder: (column) => column);

  GeneratedColumn<int> get revision =>
      $composableBuilder(column: $table.revision, builder: (column) => column);

  GeneratedColumn<int> get sort =>
      $composableBuilder(column: $table.sort, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);

  GeneratedColumn<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);
}

class $$ManuscriptChaptersTableTableManager extends RootTableManager<
    _$AppDatabase,
    $ManuscriptChaptersTable,
    ManuscriptChapter,
    $$ManuscriptChaptersTableFilterComposer,
    $$ManuscriptChaptersTableOrderingComposer,
    $$ManuscriptChaptersTableAnnotationComposer,
    $$ManuscriptChaptersTableCreateCompanionBuilder,
    $$ManuscriptChaptersTableUpdateCompanionBuilder,
    (
      ManuscriptChapter,
      BaseReferences<_$AppDatabase, $ManuscriptChaptersTable, ManuscriptChapter>
    ),
    ManuscriptChapter,
    PrefetchHooks Function()> {
  $$ManuscriptChaptersTableTableManager(
      _$AppDatabase db, $ManuscriptChaptersTable table)
      : super(TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$ManuscriptChaptersTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$ManuscriptChaptersTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$ManuscriptChaptersTableAnnotationComposer(
                  $db: db, $table: table),
          updateCompanionCallback: ({
            Value<String> id = const Value.absent(),
            Value<String> novelId = const Value.absent(),
            Value<String> volume = const Value.absent(),
            Value<String> title = const Value.absent(),
            Value<String> content = const Value.absent(),
            Value<String> summary = const Value.absent(),
            Value<bool> confirmed = const Value.absent(),
            Value<int> revision = const Value.absent(),
            Value<int> sort = const Value.absent(),
            Value<DateTime> createdAt = const Value.absent(),
            Value<DateTime> updatedAt = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) =>
              ManuscriptChaptersCompanion(
            id: id,
            novelId: novelId,
            volume: volume,
            title: title,
            content: content,
            summary: summary,
            confirmed: confirmed,
            revision: revision,
            sort: sort,
            createdAt: createdAt,
            updatedAt: updatedAt,
            rowid: rowid,
          ),
          createCompanionCallback: ({
            required String id,
            required String novelId,
            Value<String> volume = const Value.absent(),
            required String title,
            Value<String> content = const Value.absent(),
            Value<String> summary = const Value.absent(),
            Value<bool> confirmed = const Value.absent(),
            Value<int> revision = const Value.absent(),
            Value<int> sort = const Value.absent(),
            Value<DateTime> createdAt = const Value.absent(),
            Value<DateTime> updatedAt = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) =>
              ManuscriptChaptersCompanion.insert(
            id: id,
            novelId: novelId,
            volume: volume,
            title: title,
            content: content,
            summary: summary,
            confirmed: confirmed,
            revision: revision,
            sort: sort,
            createdAt: createdAt,
            updatedAt: updatedAt,
            rowid: rowid,
          ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ));
}

typedef $$ManuscriptChaptersTableProcessedTableManager = ProcessedTableManager<
    _$AppDatabase,
    $ManuscriptChaptersTable,
    ManuscriptChapter,
    $$ManuscriptChaptersTableFilterComposer,
    $$ManuscriptChaptersTableOrderingComposer,
    $$ManuscriptChaptersTableAnnotationComposer,
    $$ManuscriptChaptersTableCreateCompanionBuilder,
    $$ManuscriptChaptersTableUpdateCompanionBuilder,
    (
      ManuscriptChapter,
      BaseReferences<_$AppDatabase, $ManuscriptChaptersTable, ManuscriptChapter>
    ),
    ManuscriptChapter,
    PrefetchHooks Function()>;
typedef $$DeletedChapterSourcesTableCreateCompanionBuilder
    = DeletedChapterSourcesCompanion Function({
  required String id,
  required String novelId,
  required int revision,
  required String title,
  required String content,
  required String summary,
  required String fingerprint,
  required DateTime deletedAt,
  Value<int> rowid,
});
typedef $$DeletedChapterSourcesTableUpdateCompanionBuilder
    = DeletedChapterSourcesCompanion Function({
  Value<String> id,
  Value<String> novelId,
  Value<int> revision,
  Value<String> title,
  Value<String> content,
  Value<String> summary,
  Value<String> fingerprint,
  Value<DateTime> deletedAt,
  Value<int> rowid,
});

class $$DeletedChapterSourcesTableFilterComposer
    extends Composer<_$AppDatabase, $DeletedChapterSourcesTable> {
  $$DeletedChapterSourcesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get novelId => $composableBuilder(
      column: $table.novelId, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get revision => $composableBuilder(
      column: $table.revision, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get title => $composableBuilder(
      column: $table.title, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get content => $composableBuilder(
      column: $table.content, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get summary => $composableBuilder(
      column: $table.summary, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get fingerprint => $composableBuilder(
      column: $table.fingerprint, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get deletedAt => $composableBuilder(
      column: $table.deletedAt, builder: (column) => ColumnFilters(column));
}

class $$DeletedChapterSourcesTableOrderingComposer
    extends Composer<_$AppDatabase, $DeletedChapterSourcesTable> {
  $$DeletedChapterSourcesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get novelId => $composableBuilder(
      column: $table.novelId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get revision => $composableBuilder(
      column: $table.revision, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get title => $composableBuilder(
      column: $table.title, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get content => $composableBuilder(
      column: $table.content, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get summary => $composableBuilder(
      column: $table.summary, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get fingerprint => $composableBuilder(
      column: $table.fingerprint, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get deletedAt => $composableBuilder(
      column: $table.deletedAt, builder: (column) => ColumnOrderings(column));
}

class $$DeletedChapterSourcesTableAnnotationComposer
    extends Composer<_$AppDatabase, $DeletedChapterSourcesTable> {
  $$DeletedChapterSourcesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get novelId =>
      $composableBuilder(column: $table.novelId, builder: (column) => column);

  GeneratedColumn<int> get revision =>
      $composableBuilder(column: $table.revision, builder: (column) => column);

  GeneratedColumn<String> get title =>
      $composableBuilder(column: $table.title, builder: (column) => column);

  GeneratedColumn<String> get content =>
      $composableBuilder(column: $table.content, builder: (column) => column);

  GeneratedColumn<String> get summary =>
      $composableBuilder(column: $table.summary, builder: (column) => column);

  GeneratedColumn<String> get fingerprint => $composableBuilder(
      column: $table.fingerprint, builder: (column) => column);

  GeneratedColumn<DateTime> get deletedAt =>
      $composableBuilder(column: $table.deletedAt, builder: (column) => column);
}

class $$DeletedChapterSourcesTableTableManager extends RootTableManager<
    _$AppDatabase,
    $DeletedChapterSourcesTable,
    DeletedChapterSource,
    $$DeletedChapterSourcesTableFilterComposer,
    $$DeletedChapterSourcesTableOrderingComposer,
    $$DeletedChapterSourcesTableAnnotationComposer,
    $$DeletedChapterSourcesTableCreateCompanionBuilder,
    $$DeletedChapterSourcesTableUpdateCompanionBuilder,
    (
      DeletedChapterSource,
      BaseReferences<_$AppDatabase, $DeletedChapterSourcesTable,
          DeletedChapterSource>
    ),
    DeletedChapterSource,
    PrefetchHooks Function()> {
  $$DeletedChapterSourcesTableTableManager(
      _$AppDatabase db, $DeletedChapterSourcesTable table)
      : super(TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$DeletedChapterSourcesTableFilterComposer(
                  $db: db, $table: table),
          createOrderingComposer: () =>
              $$DeletedChapterSourcesTableOrderingComposer(
                  $db: db, $table: table),
          createComputedFieldComposer: () =>
              $$DeletedChapterSourcesTableAnnotationComposer(
                  $db: db, $table: table),
          updateCompanionCallback: ({
            Value<String> id = const Value.absent(),
            Value<String> novelId = const Value.absent(),
            Value<int> revision = const Value.absent(),
            Value<String> title = const Value.absent(),
            Value<String> content = const Value.absent(),
            Value<String> summary = const Value.absent(),
            Value<String> fingerprint = const Value.absent(),
            Value<DateTime> deletedAt = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) =>
              DeletedChapterSourcesCompanion(
            id: id,
            novelId: novelId,
            revision: revision,
            title: title,
            content: content,
            summary: summary,
            fingerprint: fingerprint,
            deletedAt: deletedAt,
            rowid: rowid,
          ),
          createCompanionCallback: ({
            required String id,
            required String novelId,
            required int revision,
            required String title,
            required String content,
            required String summary,
            required String fingerprint,
            required DateTime deletedAt,
            Value<int> rowid = const Value.absent(),
          }) =>
              DeletedChapterSourcesCompanion.insert(
            id: id,
            novelId: novelId,
            revision: revision,
            title: title,
            content: content,
            summary: summary,
            fingerprint: fingerprint,
            deletedAt: deletedAt,
            rowid: rowid,
          ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ));
}

typedef $$DeletedChapterSourcesTableProcessedTableManager
    = ProcessedTableManager<
        _$AppDatabase,
        $DeletedChapterSourcesTable,
        DeletedChapterSource,
        $$DeletedChapterSourcesTableFilterComposer,
        $$DeletedChapterSourcesTableOrderingComposer,
        $$DeletedChapterSourcesTableAnnotationComposer,
        $$DeletedChapterSourcesTableCreateCompanionBuilder,
        $$DeletedChapterSourcesTableUpdateCompanionBuilder,
        (
          DeletedChapterSource,
          BaseReferences<_$AppDatabase, $DeletedChapterSourcesTable,
              DeletedChapterSource>
        ),
        DeletedChapterSource,
        PrefetchHooks Function()>;
typedef $$WritingDraftsTableCreateCompanionBuilder = WritingDraftsCompanion
    Function({
  required String id,
  required String novelId,
  required String chapterId,
  required int version,
  required int baseRevision,
  required String title,
  required String content,
  Value<int?> committedRevision,
  Value<DateTime> updatedAt,
  Value<int> rowid,
});
typedef $$WritingDraftsTableUpdateCompanionBuilder = WritingDraftsCompanion
    Function({
  Value<String> id,
  Value<String> novelId,
  Value<String> chapterId,
  Value<int> version,
  Value<int> baseRevision,
  Value<String> title,
  Value<String> content,
  Value<int?> committedRevision,
  Value<DateTime> updatedAt,
  Value<int> rowid,
});

class $$WritingDraftsTableFilterComposer
    extends Composer<_$AppDatabase, $WritingDraftsTable> {
  $$WritingDraftsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get novelId => $composableBuilder(
      column: $table.novelId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get chapterId => $composableBuilder(
      column: $table.chapterId, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get version => $composableBuilder(
      column: $table.version, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get baseRevision => $composableBuilder(
      column: $table.baseRevision, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get title => $composableBuilder(
      column: $table.title, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get content => $composableBuilder(
      column: $table.content, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get committedRevision => $composableBuilder(
      column: $table.committedRevision,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get updatedAt => $composableBuilder(
      column: $table.updatedAt, builder: (column) => ColumnFilters(column));
}

class $$WritingDraftsTableOrderingComposer
    extends Composer<_$AppDatabase, $WritingDraftsTable> {
  $$WritingDraftsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get novelId => $composableBuilder(
      column: $table.novelId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get chapterId => $composableBuilder(
      column: $table.chapterId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get version => $composableBuilder(
      column: $table.version, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get baseRevision => $composableBuilder(
      column: $table.baseRevision,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get title => $composableBuilder(
      column: $table.title, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get content => $composableBuilder(
      column: $table.content, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get committedRevision => $composableBuilder(
      column: $table.committedRevision,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get updatedAt => $composableBuilder(
      column: $table.updatedAt, builder: (column) => ColumnOrderings(column));
}

class $$WritingDraftsTableAnnotationComposer
    extends Composer<_$AppDatabase, $WritingDraftsTable> {
  $$WritingDraftsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get novelId =>
      $composableBuilder(column: $table.novelId, builder: (column) => column);

  GeneratedColumn<String> get chapterId =>
      $composableBuilder(column: $table.chapterId, builder: (column) => column);

  GeneratedColumn<int> get version =>
      $composableBuilder(column: $table.version, builder: (column) => column);

  GeneratedColumn<int> get baseRevision => $composableBuilder(
      column: $table.baseRevision, builder: (column) => column);

  GeneratedColumn<String> get title =>
      $composableBuilder(column: $table.title, builder: (column) => column);

  GeneratedColumn<String> get content =>
      $composableBuilder(column: $table.content, builder: (column) => column);

  GeneratedColumn<int> get committedRevision => $composableBuilder(
      column: $table.committedRevision, builder: (column) => column);

  GeneratedColumn<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);
}

class $$WritingDraftsTableTableManager extends RootTableManager<
    _$AppDatabase,
    $WritingDraftsTable,
    WritingDraft,
    $$WritingDraftsTableFilterComposer,
    $$WritingDraftsTableOrderingComposer,
    $$WritingDraftsTableAnnotationComposer,
    $$WritingDraftsTableCreateCompanionBuilder,
    $$WritingDraftsTableUpdateCompanionBuilder,
    (
      WritingDraft,
      BaseReferences<_$AppDatabase, $WritingDraftsTable, WritingDraft>
    ),
    WritingDraft,
    PrefetchHooks Function()> {
  $$WritingDraftsTableTableManager(_$AppDatabase db, $WritingDraftsTable table)
      : super(TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$WritingDraftsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$WritingDraftsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$WritingDraftsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback: ({
            Value<String> id = const Value.absent(),
            Value<String> novelId = const Value.absent(),
            Value<String> chapterId = const Value.absent(),
            Value<int> version = const Value.absent(),
            Value<int> baseRevision = const Value.absent(),
            Value<String> title = const Value.absent(),
            Value<String> content = const Value.absent(),
            Value<int?> committedRevision = const Value.absent(),
            Value<DateTime> updatedAt = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) =>
              WritingDraftsCompanion(
            id: id,
            novelId: novelId,
            chapterId: chapterId,
            version: version,
            baseRevision: baseRevision,
            title: title,
            content: content,
            committedRevision: committedRevision,
            updatedAt: updatedAt,
            rowid: rowid,
          ),
          createCompanionCallback: ({
            required String id,
            required String novelId,
            required String chapterId,
            required int version,
            required int baseRevision,
            required String title,
            required String content,
            Value<int?> committedRevision = const Value.absent(),
            Value<DateTime> updatedAt = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) =>
              WritingDraftsCompanion.insert(
            id: id,
            novelId: novelId,
            chapterId: chapterId,
            version: version,
            baseRevision: baseRevision,
            title: title,
            content: content,
            committedRevision: committedRevision,
            updatedAt: updatedAt,
            rowid: rowid,
          ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ));
}

typedef $$WritingDraftsTableProcessedTableManager = ProcessedTableManager<
    _$AppDatabase,
    $WritingDraftsTable,
    WritingDraft,
    $$WritingDraftsTableFilterComposer,
    $$WritingDraftsTableOrderingComposer,
    $$WritingDraftsTableAnnotationComposer,
    $$WritingDraftsTableCreateCompanionBuilder,
    $$WritingDraftsTableUpdateCompanionBuilder,
    (
      WritingDraft,
      BaseReferences<_$AppDatabase, $WritingDraftsTable, WritingDraft>
    ),
    WritingDraft,
    PrefetchHooks Function()>;
typedef $$WritingWorkspacesTableCreateCompanionBuilder
    = WritingWorkspacesCompanion Function({
  required String novelId,
  required String chapterId,
  Value<DateTime> updatedAt,
  Value<int> rowid,
});
typedef $$WritingWorkspacesTableUpdateCompanionBuilder
    = WritingWorkspacesCompanion Function({
  Value<String> novelId,
  Value<String> chapterId,
  Value<DateTime> updatedAt,
  Value<int> rowid,
});

class $$WritingWorkspacesTableFilterComposer
    extends Composer<_$AppDatabase, $WritingWorkspacesTable> {
  $$WritingWorkspacesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get novelId => $composableBuilder(
      column: $table.novelId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get chapterId => $composableBuilder(
      column: $table.chapterId, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get updatedAt => $composableBuilder(
      column: $table.updatedAt, builder: (column) => ColumnFilters(column));
}

class $$WritingWorkspacesTableOrderingComposer
    extends Composer<_$AppDatabase, $WritingWorkspacesTable> {
  $$WritingWorkspacesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get novelId => $composableBuilder(
      column: $table.novelId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get chapterId => $composableBuilder(
      column: $table.chapterId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get updatedAt => $composableBuilder(
      column: $table.updatedAt, builder: (column) => ColumnOrderings(column));
}

class $$WritingWorkspacesTableAnnotationComposer
    extends Composer<_$AppDatabase, $WritingWorkspacesTable> {
  $$WritingWorkspacesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get novelId =>
      $composableBuilder(column: $table.novelId, builder: (column) => column);

  GeneratedColumn<String> get chapterId =>
      $composableBuilder(column: $table.chapterId, builder: (column) => column);

  GeneratedColumn<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);
}

class $$WritingWorkspacesTableTableManager extends RootTableManager<
    _$AppDatabase,
    $WritingWorkspacesTable,
    WritingWorkspace,
    $$WritingWorkspacesTableFilterComposer,
    $$WritingWorkspacesTableOrderingComposer,
    $$WritingWorkspacesTableAnnotationComposer,
    $$WritingWorkspacesTableCreateCompanionBuilder,
    $$WritingWorkspacesTableUpdateCompanionBuilder,
    (
      WritingWorkspace,
      BaseReferences<_$AppDatabase, $WritingWorkspacesTable, WritingWorkspace>
    ),
    WritingWorkspace,
    PrefetchHooks Function()> {
  $$WritingWorkspacesTableTableManager(
      _$AppDatabase db, $WritingWorkspacesTable table)
      : super(TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$WritingWorkspacesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$WritingWorkspacesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$WritingWorkspacesTableAnnotationComposer(
                  $db: db, $table: table),
          updateCompanionCallback: ({
            Value<String> novelId = const Value.absent(),
            Value<String> chapterId = const Value.absent(),
            Value<DateTime> updatedAt = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) =>
              WritingWorkspacesCompanion(
            novelId: novelId,
            chapterId: chapterId,
            updatedAt: updatedAt,
            rowid: rowid,
          ),
          createCompanionCallback: ({
            required String novelId,
            required String chapterId,
            Value<DateTime> updatedAt = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) =>
              WritingWorkspacesCompanion.insert(
            novelId: novelId,
            chapterId: chapterId,
            updatedAt: updatedAt,
            rowid: rowid,
          ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ));
}

typedef $$WritingWorkspacesTableProcessedTableManager = ProcessedTableManager<
    _$AppDatabase,
    $WritingWorkspacesTable,
    WritingWorkspace,
    $$WritingWorkspacesTableFilterComposer,
    $$WritingWorkspacesTableOrderingComposer,
    $$WritingWorkspacesTableAnnotationComposer,
    $$WritingWorkspacesTableCreateCompanionBuilder,
    $$WritingWorkspacesTableUpdateCompanionBuilder,
    (
      WritingWorkspace,
      BaseReferences<_$AppDatabase, $WritingWorkspacesTable, WritingWorkspace>
    ),
    WritingWorkspace,
    PrefetchHooks Function()>;
typedef $$WritingCardSourcesTableCreateCompanionBuilder
    = WritingCardSourcesCompanion Function({
  required String cardId,
  required String novelId,
  required String sourceCardId,
  required String sourceRevisionId,
  Value<int> rowid,
});
typedef $$WritingCardSourcesTableUpdateCompanionBuilder
    = WritingCardSourcesCompanion Function({
  Value<String> cardId,
  Value<String> novelId,
  Value<String> sourceCardId,
  Value<String> sourceRevisionId,
  Value<int> rowid,
});

class $$WritingCardSourcesTableFilterComposer
    extends Composer<_$AppDatabase, $WritingCardSourcesTable> {
  $$WritingCardSourcesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get cardId => $composableBuilder(
      column: $table.cardId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get novelId => $composableBuilder(
      column: $table.novelId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get sourceCardId => $composableBuilder(
      column: $table.sourceCardId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get sourceRevisionId => $composableBuilder(
      column: $table.sourceRevisionId,
      builder: (column) => ColumnFilters(column));
}

class $$WritingCardSourcesTableOrderingComposer
    extends Composer<_$AppDatabase, $WritingCardSourcesTable> {
  $$WritingCardSourcesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get cardId => $composableBuilder(
      column: $table.cardId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get novelId => $composableBuilder(
      column: $table.novelId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get sourceCardId => $composableBuilder(
      column: $table.sourceCardId,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get sourceRevisionId => $composableBuilder(
      column: $table.sourceRevisionId,
      builder: (column) => ColumnOrderings(column));
}

class $$WritingCardSourcesTableAnnotationComposer
    extends Composer<_$AppDatabase, $WritingCardSourcesTable> {
  $$WritingCardSourcesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get cardId =>
      $composableBuilder(column: $table.cardId, builder: (column) => column);

  GeneratedColumn<String> get novelId =>
      $composableBuilder(column: $table.novelId, builder: (column) => column);

  GeneratedColumn<String> get sourceCardId => $composableBuilder(
      column: $table.sourceCardId, builder: (column) => column);

  GeneratedColumn<String> get sourceRevisionId => $composableBuilder(
      column: $table.sourceRevisionId, builder: (column) => column);
}

class $$WritingCardSourcesTableTableManager extends RootTableManager<
    _$AppDatabase,
    $WritingCardSourcesTable,
    WritingCardSource,
    $$WritingCardSourcesTableFilterComposer,
    $$WritingCardSourcesTableOrderingComposer,
    $$WritingCardSourcesTableAnnotationComposer,
    $$WritingCardSourcesTableCreateCompanionBuilder,
    $$WritingCardSourcesTableUpdateCompanionBuilder,
    (
      WritingCardSource,
      BaseReferences<_$AppDatabase, $WritingCardSourcesTable, WritingCardSource>
    ),
    WritingCardSource,
    PrefetchHooks Function()> {
  $$WritingCardSourcesTableTableManager(
      _$AppDatabase db, $WritingCardSourcesTable table)
      : super(TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$WritingCardSourcesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$WritingCardSourcesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$WritingCardSourcesTableAnnotationComposer(
                  $db: db, $table: table),
          updateCompanionCallback: ({
            Value<String> cardId = const Value.absent(),
            Value<String> novelId = const Value.absent(),
            Value<String> sourceCardId = const Value.absent(),
            Value<String> sourceRevisionId = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) =>
              WritingCardSourcesCompanion(
            cardId: cardId,
            novelId: novelId,
            sourceCardId: sourceCardId,
            sourceRevisionId: sourceRevisionId,
            rowid: rowid,
          ),
          createCompanionCallback: ({
            required String cardId,
            required String novelId,
            required String sourceCardId,
            required String sourceRevisionId,
            Value<int> rowid = const Value.absent(),
          }) =>
              WritingCardSourcesCompanion.insert(
            cardId: cardId,
            novelId: novelId,
            sourceCardId: sourceCardId,
            sourceRevisionId: sourceRevisionId,
            rowid: rowid,
          ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ));
}

typedef $$WritingCardSourcesTableProcessedTableManager = ProcessedTableManager<
    _$AppDatabase,
    $WritingCardSourcesTable,
    WritingCardSource,
    $$WritingCardSourcesTableFilterComposer,
    $$WritingCardSourcesTableOrderingComposer,
    $$WritingCardSourcesTableAnnotationComposer,
    $$WritingCardSourcesTableCreateCompanionBuilder,
    $$WritingCardSourcesTableUpdateCompanionBuilder,
    (
      WritingCardSource,
      BaseReferences<_$AppDatabase, $WritingCardSourcesTable, WritingCardSource>
    ),
    WritingCardSource,
    PrefetchHooks Function()>;
typedef $$WritingAgentSessionsTableCreateCompanionBuilder
    = WritingAgentSessionsCompanion Function({
  required String id,
  required String novelId,
  required String creationName,
  required String name,
  required String taskDraft,
  required String selection,
  required int version,
  required DateTime createdAt,
  required DateTime updatedAt,
  Value<int> rowid,
});
typedef $$WritingAgentSessionsTableUpdateCompanionBuilder
    = WritingAgentSessionsCompanion Function({
  Value<String> id,
  Value<String> novelId,
  Value<String> creationName,
  Value<String> name,
  Value<String> taskDraft,
  Value<String> selection,
  Value<int> version,
  Value<DateTime> createdAt,
  Value<DateTime> updatedAt,
  Value<int> rowid,
});

class $$WritingAgentSessionsTableFilterComposer
    extends Composer<_$AppDatabase, $WritingAgentSessionsTable> {
  $$WritingAgentSessionsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get novelId => $composableBuilder(
      column: $table.novelId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get creationName => $composableBuilder(
      column: $table.creationName, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get name => $composableBuilder(
      column: $table.name, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get taskDraft => $composableBuilder(
      column: $table.taskDraft, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get selection => $composableBuilder(
      column: $table.selection, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get version => $composableBuilder(
      column: $table.version, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get updatedAt => $composableBuilder(
      column: $table.updatedAt, builder: (column) => ColumnFilters(column));
}

class $$WritingAgentSessionsTableOrderingComposer
    extends Composer<_$AppDatabase, $WritingAgentSessionsTable> {
  $$WritingAgentSessionsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get novelId => $composableBuilder(
      column: $table.novelId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get creationName => $composableBuilder(
      column: $table.creationName,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get name => $composableBuilder(
      column: $table.name, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get taskDraft => $composableBuilder(
      column: $table.taskDraft, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get selection => $composableBuilder(
      column: $table.selection, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get version => $composableBuilder(
      column: $table.version, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get updatedAt => $composableBuilder(
      column: $table.updatedAt, builder: (column) => ColumnOrderings(column));
}

class $$WritingAgentSessionsTableAnnotationComposer
    extends Composer<_$AppDatabase, $WritingAgentSessionsTable> {
  $$WritingAgentSessionsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get novelId =>
      $composableBuilder(column: $table.novelId, builder: (column) => column);

  GeneratedColumn<String> get creationName => $composableBuilder(
      column: $table.creationName, builder: (column) => column);

  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<String> get taskDraft =>
      $composableBuilder(column: $table.taskDraft, builder: (column) => column);

  GeneratedColumn<String> get selection =>
      $composableBuilder(column: $table.selection, builder: (column) => column);

  GeneratedColumn<int> get version =>
      $composableBuilder(column: $table.version, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);

  GeneratedColumn<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);
}

class $$WritingAgentSessionsTableTableManager extends RootTableManager<
    _$AppDatabase,
    $WritingAgentSessionsTable,
    WritingAgentSession,
    $$WritingAgentSessionsTableFilterComposer,
    $$WritingAgentSessionsTableOrderingComposer,
    $$WritingAgentSessionsTableAnnotationComposer,
    $$WritingAgentSessionsTableCreateCompanionBuilder,
    $$WritingAgentSessionsTableUpdateCompanionBuilder,
    (
      WritingAgentSession,
      BaseReferences<_$AppDatabase, $WritingAgentSessionsTable,
          WritingAgentSession>
    ),
    WritingAgentSession,
    PrefetchHooks Function()> {
  $$WritingAgentSessionsTableTableManager(
      _$AppDatabase db, $WritingAgentSessionsTable table)
      : super(TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$WritingAgentSessionsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$WritingAgentSessionsTableOrderingComposer(
                  $db: db, $table: table),
          createComputedFieldComposer: () =>
              $$WritingAgentSessionsTableAnnotationComposer(
                  $db: db, $table: table),
          updateCompanionCallback: ({
            Value<String> id = const Value.absent(),
            Value<String> novelId = const Value.absent(),
            Value<String> creationName = const Value.absent(),
            Value<String> name = const Value.absent(),
            Value<String> taskDraft = const Value.absent(),
            Value<String> selection = const Value.absent(),
            Value<int> version = const Value.absent(),
            Value<DateTime> createdAt = const Value.absent(),
            Value<DateTime> updatedAt = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) =>
              WritingAgentSessionsCompanion(
            id: id,
            novelId: novelId,
            creationName: creationName,
            name: name,
            taskDraft: taskDraft,
            selection: selection,
            version: version,
            createdAt: createdAt,
            updatedAt: updatedAt,
            rowid: rowid,
          ),
          createCompanionCallback: ({
            required String id,
            required String novelId,
            required String creationName,
            required String name,
            required String taskDraft,
            required String selection,
            required int version,
            required DateTime createdAt,
            required DateTime updatedAt,
            Value<int> rowid = const Value.absent(),
          }) =>
              WritingAgentSessionsCompanion.insert(
            id: id,
            novelId: novelId,
            creationName: creationName,
            name: name,
            taskDraft: taskDraft,
            selection: selection,
            version: version,
            createdAt: createdAt,
            updatedAt: updatedAt,
            rowid: rowid,
          ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ));
}

typedef $$WritingAgentSessionsTableProcessedTableManager
    = ProcessedTableManager<
        _$AppDatabase,
        $WritingAgentSessionsTable,
        WritingAgentSession,
        $$WritingAgentSessionsTableFilterComposer,
        $$WritingAgentSessionsTableOrderingComposer,
        $$WritingAgentSessionsTableAnnotationComposer,
        $$WritingAgentSessionsTableCreateCompanionBuilder,
        $$WritingAgentSessionsTableUpdateCompanionBuilder,
        (
          WritingAgentSession,
          BaseReferences<_$AppDatabase, $WritingAgentSessionsTable,
              WritingAgentSession>
        ),
        WritingAgentSession,
        PrefetchHooks Function()>;
typedef $$WritingAgentMessagesTableCreateCompanionBuilder
    = WritingAgentMessagesCompanion Function({
  required String id,
  required String novelId,
  required String sessionId,
  required int sequence,
  required String role,
  required String content,
  required DateTime createdAt,
  Value<int> rowid,
});
typedef $$WritingAgentMessagesTableUpdateCompanionBuilder
    = WritingAgentMessagesCompanion Function({
  Value<String> id,
  Value<String> novelId,
  Value<String> sessionId,
  Value<int> sequence,
  Value<String> role,
  Value<String> content,
  Value<DateTime> createdAt,
  Value<int> rowid,
});

class $$WritingAgentMessagesTableFilterComposer
    extends Composer<_$AppDatabase, $WritingAgentMessagesTable> {
  $$WritingAgentMessagesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get novelId => $composableBuilder(
      column: $table.novelId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get sessionId => $composableBuilder(
      column: $table.sessionId, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get sequence => $composableBuilder(
      column: $table.sequence, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get role => $composableBuilder(
      column: $table.role, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get content => $composableBuilder(
      column: $table.content, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnFilters(column));
}

class $$WritingAgentMessagesTableOrderingComposer
    extends Composer<_$AppDatabase, $WritingAgentMessagesTable> {
  $$WritingAgentMessagesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get novelId => $composableBuilder(
      column: $table.novelId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get sessionId => $composableBuilder(
      column: $table.sessionId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get sequence => $composableBuilder(
      column: $table.sequence, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get role => $composableBuilder(
      column: $table.role, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get content => $composableBuilder(
      column: $table.content, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnOrderings(column));
}

class $$WritingAgentMessagesTableAnnotationComposer
    extends Composer<_$AppDatabase, $WritingAgentMessagesTable> {
  $$WritingAgentMessagesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get novelId =>
      $composableBuilder(column: $table.novelId, builder: (column) => column);

  GeneratedColumn<String> get sessionId =>
      $composableBuilder(column: $table.sessionId, builder: (column) => column);

  GeneratedColumn<int> get sequence =>
      $composableBuilder(column: $table.sequence, builder: (column) => column);

  GeneratedColumn<String> get role =>
      $composableBuilder(column: $table.role, builder: (column) => column);

  GeneratedColumn<String> get content =>
      $composableBuilder(column: $table.content, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);
}

class $$WritingAgentMessagesTableTableManager extends RootTableManager<
    _$AppDatabase,
    $WritingAgentMessagesTable,
    WritingAgentMessage,
    $$WritingAgentMessagesTableFilterComposer,
    $$WritingAgentMessagesTableOrderingComposer,
    $$WritingAgentMessagesTableAnnotationComposer,
    $$WritingAgentMessagesTableCreateCompanionBuilder,
    $$WritingAgentMessagesTableUpdateCompanionBuilder,
    (
      WritingAgentMessage,
      BaseReferences<_$AppDatabase, $WritingAgentMessagesTable,
          WritingAgentMessage>
    ),
    WritingAgentMessage,
    PrefetchHooks Function()> {
  $$WritingAgentMessagesTableTableManager(
      _$AppDatabase db, $WritingAgentMessagesTable table)
      : super(TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$WritingAgentMessagesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$WritingAgentMessagesTableOrderingComposer(
                  $db: db, $table: table),
          createComputedFieldComposer: () =>
              $$WritingAgentMessagesTableAnnotationComposer(
                  $db: db, $table: table),
          updateCompanionCallback: ({
            Value<String> id = const Value.absent(),
            Value<String> novelId = const Value.absent(),
            Value<String> sessionId = const Value.absent(),
            Value<int> sequence = const Value.absent(),
            Value<String> role = const Value.absent(),
            Value<String> content = const Value.absent(),
            Value<DateTime> createdAt = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) =>
              WritingAgentMessagesCompanion(
            id: id,
            novelId: novelId,
            sessionId: sessionId,
            sequence: sequence,
            role: role,
            content: content,
            createdAt: createdAt,
            rowid: rowid,
          ),
          createCompanionCallback: ({
            required String id,
            required String novelId,
            required String sessionId,
            required int sequence,
            required String role,
            required String content,
            required DateTime createdAt,
            Value<int> rowid = const Value.absent(),
          }) =>
              WritingAgentMessagesCompanion.insert(
            id: id,
            novelId: novelId,
            sessionId: sessionId,
            sequence: sequence,
            role: role,
            content: content,
            createdAt: createdAt,
            rowid: rowid,
          ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ));
}

typedef $$WritingAgentMessagesTableProcessedTableManager
    = ProcessedTableManager<
        _$AppDatabase,
        $WritingAgentMessagesTable,
        WritingAgentMessage,
        $$WritingAgentMessagesTableFilterComposer,
        $$WritingAgentMessagesTableOrderingComposer,
        $$WritingAgentMessagesTableAnnotationComposer,
        $$WritingAgentMessagesTableCreateCompanionBuilder,
        $$WritingAgentMessagesTableUpdateCompanionBuilder,
        (
          WritingAgentMessage,
          BaseReferences<_$AppDatabase, $WritingAgentMessagesTable,
              WritingAgentMessage>
        ),
        WritingAgentMessage,
        PrefetchHooks Function()>;
typedef $$WritingAgentRequestsTableCreateCompanionBuilder
    = WritingAgentRequestsCompanion Function({
  required String id,
  required String novelId,
  required String sessionId,
  required String snapshot,
  required String status,
  required String response,
  required DateTime createdAt,
  Value<int> rowid,
});
typedef $$WritingAgentRequestsTableUpdateCompanionBuilder
    = WritingAgentRequestsCompanion Function({
  Value<String> id,
  Value<String> novelId,
  Value<String> sessionId,
  Value<String> snapshot,
  Value<String> status,
  Value<String> response,
  Value<DateTime> createdAt,
  Value<int> rowid,
});

class $$WritingAgentRequestsTableFilterComposer
    extends Composer<_$AppDatabase, $WritingAgentRequestsTable> {
  $$WritingAgentRequestsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get novelId => $composableBuilder(
      column: $table.novelId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get sessionId => $composableBuilder(
      column: $table.sessionId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get snapshot => $composableBuilder(
      column: $table.snapshot, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get status => $composableBuilder(
      column: $table.status, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get response => $composableBuilder(
      column: $table.response, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnFilters(column));
}

class $$WritingAgentRequestsTableOrderingComposer
    extends Composer<_$AppDatabase, $WritingAgentRequestsTable> {
  $$WritingAgentRequestsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get novelId => $composableBuilder(
      column: $table.novelId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get sessionId => $composableBuilder(
      column: $table.sessionId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get snapshot => $composableBuilder(
      column: $table.snapshot, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get status => $composableBuilder(
      column: $table.status, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get response => $composableBuilder(
      column: $table.response, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnOrderings(column));
}

class $$WritingAgentRequestsTableAnnotationComposer
    extends Composer<_$AppDatabase, $WritingAgentRequestsTable> {
  $$WritingAgentRequestsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get novelId =>
      $composableBuilder(column: $table.novelId, builder: (column) => column);

  GeneratedColumn<String> get sessionId =>
      $composableBuilder(column: $table.sessionId, builder: (column) => column);

  GeneratedColumn<String> get snapshot =>
      $composableBuilder(column: $table.snapshot, builder: (column) => column);

  GeneratedColumn<String> get status =>
      $composableBuilder(column: $table.status, builder: (column) => column);

  GeneratedColumn<String> get response =>
      $composableBuilder(column: $table.response, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);
}

class $$WritingAgentRequestsTableTableManager extends RootTableManager<
    _$AppDatabase,
    $WritingAgentRequestsTable,
    WritingAgentRequest,
    $$WritingAgentRequestsTableFilterComposer,
    $$WritingAgentRequestsTableOrderingComposer,
    $$WritingAgentRequestsTableAnnotationComposer,
    $$WritingAgentRequestsTableCreateCompanionBuilder,
    $$WritingAgentRequestsTableUpdateCompanionBuilder,
    (
      WritingAgentRequest,
      BaseReferences<_$AppDatabase, $WritingAgentRequestsTable,
          WritingAgentRequest>
    ),
    WritingAgentRequest,
    PrefetchHooks Function()> {
  $$WritingAgentRequestsTableTableManager(
      _$AppDatabase db, $WritingAgentRequestsTable table)
      : super(TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$WritingAgentRequestsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$WritingAgentRequestsTableOrderingComposer(
                  $db: db, $table: table),
          createComputedFieldComposer: () =>
              $$WritingAgentRequestsTableAnnotationComposer(
                  $db: db, $table: table),
          updateCompanionCallback: ({
            Value<String> id = const Value.absent(),
            Value<String> novelId = const Value.absent(),
            Value<String> sessionId = const Value.absent(),
            Value<String> snapshot = const Value.absent(),
            Value<String> status = const Value.absent(),
            Value<String> response = const Value.absent(),
            Value<DateTime> createdAt = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) =>
              WritingAgentRequestsCompanion(
            id: id,
            novelId: novelId,
            sessionId: sessionId,
            snapshot: snapshot,
            status: status,
            response: response,
            createdAt: createdAt,
            rowid: rowid,
          ),
          createCompanionCallback: ({
            required String id,
            required String novelId,
            required String sessionId,
            required String snapshot,
            required String status,
            required String response,
            required DateTime createdAt,
            Value<int> rowid = const Value.absent(),
          }) =>
              WritingAgentRequestsCompanion.insert(
            id: id,
            novelId: novelId,
            sessionId: sessionId,
            snapshot: snapshot,
            status: status,
            response: response,
            createdAt: createdAt,
            rowid: rowid,
          ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ));
}

typedef $$WritingAgentRequestsTableProcessedTableManager
    = ProcessedTableManager<
        _$AppDatabase,
        $WritingAgentRequestsTable,
        WritingAgentRequest,
        $$WritingAgentRequestsTableFilterComposer,
        $$WritingAgentRequestsTableOrderingComposer,
        $$WritingAgentRequestsTableAnnotationComposer,
        $$WritingAgentRequestsTableCreateCompanionBuilder,
        $$WritingAgentRequestsTableUpdateCompanionBuilder,
        (
          WritingAgentRequest,
          BaseReferences<_$AppDatabase, $WritingAgentRequestsTable,
              WritingAgentRequest>
        ),
        WritingAgentRequest,
        PrefetchHooks Function()>;
typedef $$WritingAgentProposalsTableCreateCompanionBuilder
    = WritingAgentProposalsCompanion Function({
  required String id,
  required String novelId,
  required String sessionId,
  required String requestId,
  required String payload,
  required String state,
  Value<String?> receipt,
  Value<int> rowid,
});
typedef $$WritingAgentProposalsTableUpdateCompanionBuilder
    = WritingAgentProposalsCompanion Function({
  Value<String> id,
  Value<String> novelId,
  Value<String> sessionId,
  Value<String> requestId,
  Value<String> payload,
  Value<String> state,
  Value<String?> receipt,
  Value<int> rowid,
});

class $$WritingAgentProposalsTableFilterComposer
    extends Composer<_$AppDatabase, $WritingAgentProposalsTable> {
  $$WritingAgentProposalsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get novelId => $composableBuilder(
      column: $table.novelId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get sessionId => $composableBuilder(
      column: $table.sessionId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get requestId => $composableBuilder(
      column: $table.requestId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get payload => $composableBuilder(
      column: $table.payload, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get state => $composableBuilder(
      column: $table.state, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get receipt => $composableBuilder(
      column: $table.receipt, builder: (column) => ColumnFilters(column));
}

class $$WritingAgentProposalsTableOrderingComposer
    extends Composer<_$AppDatabase, $WritingAgentProposalsTable> {
  $$WritingAgentProposalsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get novelId => $composableBuilder(
      column: $table.novelId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get sessionId => $composableBuilder(
      column: $table.sessionId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get requestId => $composableBuilder(
      column: $table.requestId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get payload => $composableBuilder(
      column: $table.payload, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get state => $composableBuilder(
      column: $table.state, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get receipt => $composableBuilder(
      column: $table.receipt, builder: (column) => ColumnOrderings(column));
}

class $$WritingAgentProposalsTableAnnotationComposer
    extends Composer<_$AppDatabase, $WritingAgentProposalsTable> {
  $$WritingAgentProposalsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get novelId =>
      $composableBuilder(column: $table.novelId, builder: (column) => column);

  GeneratedColumn<String> get sessionId =>
      $composableBuilder(column: $table.sessionId, builder: (column) => column);

  GeneratedColumn<String> get requestId =>
      $composableBuilder(column: $table.requestId, builder: (column) => column);

  GeneratedColumn<String> get payload =>
      $composableBuilder(column: $table.payload, builder: (column) => column);

  GeneratedColumn<String> get state =>
      $composableBuilder(column: $table.state, builder: (column) => column);

  GeneratedColumn<String> get receipt =>
      $composableBuilder(column: $table.receipt, builder: (column) => column);
}

class $$WritingAgentProposalsTableTableManager extends RootTableManager<
    _$AppDatabase,
    $WritingAgentProposalsTable,
    WritingAgentProposal,
    $$WritingAgentProposalsTableFilterComposer,
    $$WritingAgentProposalsTableOrderingComposer,
    $$WritingAgentProposalsTableAnnotationComposer,
    $$WritingAgentProposalsTableCreateCompanionBuilder,
    $$WritingAgentProposalsTableUpdateCompanionBuilder,
    (
      WritingAgentProposal,
      BaseReferences<_$AppDatabase, $WritingAgentProposalsTable,
          WritingAgentProposal>
    ),
    WritingAgentProposal,
    PrefetchHooks Function()> {
  $$WritingAgentProposalsTableTableManager(
      _$AppDatabase db, $WritingAgentProposalsTable table)
      : super(TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$WritingAgentProposalsTableFilterComposer(
                  $db: db, $table: table),
          createOrderingComposer: () =>
              $$WritingAgentProposalsTableOrderingComposer(
                  $db: db, $table: table),
          createComputedFieldComposer: () =>
              $$WritingAgentProposalsTableAnnotationComposer(
                  $db: db, $table: table),
          updateCompanionCallback: ({
            Value<String> id = const Value.absent(),
            Value<String> novelId = const Value.absent(),
            Value<String> sessionId = const Value.absent(),
            Value<String> requestId = const Value.absent(),
            Value<String> payload = const Value.absent(),
            Value<String> state = const Value.absent(),
            Value<String?> receipt = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) =>
              WritingAgentProposalsCompanion(
            id: id,
            novelId: novelId,
            sessionId: sessionId,
            requestId: requestId,
            payload: payload,
            state: state,
            receipt: receipt,
            rowid: rowid,
          ),
          createCompanionCallback: ({
            required String id,
            required String novelId,
            required String sessionId,
            required String requestId,
            required String payload,
            required String state,
            Value<String?> receipt = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) =>
              WritingAgentProposalsCompanion.insert(
            id: id,
            novelId: novelId,
            sessionId: sessionId,
            requestId: requestId,
            payload: payload,
            state: state,
            receipt: receipt,
            rowid: rowid,
          ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ));
}

typedef $$WritingAgentProposalsTableProcessedTableManager
    = ProcessedTableManager<
        _$AppDatabase,
        $WritingAgentProposalsTable,
        WritingAgentProposal,
        $$WritingAgentProposalsTableFilterComposer,
        $$WritingAgentProposalsTableOrderingComposer,
        $$WritingAgentProposalsTableAnnotationComposer,
        $$WritingAgentProposalsTableCreateCompanionBuilder,
        $$WritingAgentProposalsTableUpdateCompanionBuilder,
        (
          WritingAgentProposal,
          BaseReferences<_$AppDatabase, $WritingAgentProposalsTable,
              WritingAgentProposal>
        ),
        WritingAgentProposal,
        PrefetchHooks Function()>;
typedef $$GenerationWorldbookSnapshotsTableCreateCompanionBuilder
    = GenerationWorldbookSnapshotsCompanion Function({
  required String id,
  required String operationId,
  required String sessionId,
  required String storyLineId,
  Value<String?> novelId,
  required String operationKind,
  required String anchorType,
  Value<String?> anchorMessageId,
  Value<int?> anchorVersion,
  required String sourceManifest,
  required String payloadJson,
  required String digest,
  required int formatVersion,
  Value<DateTime> createdAt,
  Value<int> rowid,
});
typedef $$GenerationWorldbookSnapshotsTableUpdateCompanionBuilder
    = GenerationWorldbookSnapshotsCompanion Function({
  Value<String> id,
  Value<String> operationId,
  Value<String> sessionId,
  Value<String> storyLineId,
  Value<String?> novelId,
  Value<String> operationKind,
  Value<String> anchorType,
  Value<String?> anchorMessageId,
  Value<int?> anchorVersion,
  Value<String> sourceManifest,
  Value<String> payloadJson,
  Value<String> digest,
  Value<int> formatVersion,
  Value<DateTime> createdAt,
  Value<int> rowid,
});

class $$GenerationWorldbookSnapshotsTableFilterComposer
    extends Composer<_$AppDatabase, $GenerationWorldbookSnapshotsTable> {
  $$GenerationWorldbookSnapshotsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get operationId => $composableBuilder(
      column: $table.operationId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get sessionId => $composableBuilder(
      column: $table.sessionId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get storyLineId => $composableBuilder(
      column: $table.storyLineId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get novelId => $composableBuilder(
      column: $table.novelId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get operationKind => $composableBuilder(
      column: $table.operationKind, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get anchorType => $composableBuilder(
      column: $table.anchorType, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get anchorMessageId => $composableBuilder(
      column: $table.anchorMessageId,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get anchorVersion => $composableBuilder(
      column: $table.anchorVersion, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get sourceManifest => $composableBuilder(
      column: $table.sourceManifest,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get payloadJson => $composableBuilder(
      column: $table.payloadJson, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get digest => $composableBuilder(
      column: $table.digest, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get formatVersion => $composableBuilder(
      column: $table.formatVersion, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnFilters(column));
}

class $$GenerationWorldbookSnapshotsTableOrderingComposer
    extends Composer<_$AppDatabase, $GenerationWorldbookSnapshotsTable> {
  $$GenerationWorldbookSnapshotsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get operationId => $composableBuilder(
      column: $table.operationId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get sessionId => $composableBuilder(
      column: $table.sessionId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get storyLineId => $composableBuilder(
      column: $table.storyLineId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get novelId => $composableBuilder(
      column: $table.novelId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get operationKind => $composableBuilder(
      column: $table.operationKind,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get anchorType => $composableBuilder(
      column: $table.anchorType, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get anchorMessageId => $composableBuilder(
      column: $table.anchorMessageId,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get anchorVersion => $composableBuilder(
      column: $table.anchorVersion,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get sourceManifest => $composableBuilder(
      column: $table.sourceManifest,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get payloadJson => $composableBuilder(
      column: $table.payloadJson, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get digest => $composableBuilder(
      column: $table.digest, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get formatVersion => $composableBuilder(
      column: $table.formatVersion,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnOrderings(column));
}

class $$GenerationWorldbookSnapshotsTableAnnotationComposer
    extends Composer<_$AppDatabase, $GenerationWorldbookSnapshotsTable> {
  $$GenerationWorldbookSnapshotsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get operationId => $composableBuilder(
      column: $table.operationId, builder: (column) => column);

  GeneratedColumn<String> get sessionId =>
      $composableBuilder(column: $table.sessionId, builder: (column) => column);

  GeneratedColumn<String> get storyLineId => $composableBuilder(
      column: $table.storyLineId, builder: (column) => column);

  GeneratedColumn<String> get novelId =>
      $composableBuilder(column: $table.novelId, builder: (column) => column);

  GeneratedColumn<String> get operationKind => $composableBuilder(
      column: $table.operationKind, builder: (column) => column);

  GeneratedColumn<String> get anchorType => $composableBuilder(
      column: $table.anchorType, builder: (column) => column);

  GeneratedColumn<String> get anchorMessageId => $composableBuilder(
      column: $table.anchorMessageId, builder: (column) => column);

  GeneratedColumn<int> get anchorVersion => $composableBuilder(
      column: $table.anchorVersion, builder: (column) => column);

  GeneratedColumn<String> get sourceManifest => $composableBuilder(
      column: $table.sourceManifest, builder: (column) => column);

  GeneratedColumn<String> get payloadJson => $composableBuilder(
      column: $table.payloadJson, builder: (column) => column);

  GeneratedColumn<String> get digest =>
      $composableBuilder(column: $table.digest, builder: (column) => column);

  GeneratedColumn<int> get formatVersion => $composableBuilder(
      column: $table.formatVersion, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);
}

class $$GenerationWorldbookSnapshotsTableTableManager extends RootTableManager<
    _$AppDatabase,
    $GenerationWorldbookSnapshotsTable,
    GenerationWorldbookSnapshot,
    $$GenerationWorldbookSnapshotsTableFilterComposer,
    $$GenerationWorldbookSnapshotsTableOrderingComposer,
    $$GenerationWorldbookSnapshotsTableAnnotationComposer,
    $$GenerationWorldbookSnapshotsTableCreateCompanionBuilder,
    $$GenerationWorldbookSnapshotsTableUpdateCompanionBuilder,
    (
      GenerationWorldbookSnapshot,
      BaseReferences<_$AppDatabase, $GenerationWorldbookSnapshotsTable,
          GenerationWorldbookSnapshot>
    ),
    GenerationWorldbookSnapshot,
    PrefetchHooks Function()> {
  $$GenerationWorldbookSnapshotsTableTableManager(
      _$AppDatabase db, $GenerationWorldbookSnapshotsTable table)
      : super(TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$GenerationWorldbookSnapshotsTableFilterComposer(
                  $db: db, $table: table),
          createOrderingComposer: () =>
              $$GenerationWorldbookSnapshotsTableOrderingComposer(
                  $db: db, $table: table),
          createComputedFieldComposer: () =>
              $$GenerationWorldbookSnapshotsTableAnnotationComposer(
                  $db: db, $table: table),
          updateCompanionCallback: ({
            Value<String> id = const Value.absent(),
            Value<String> operationId = const Value.absent(),
            Value<String> sessionId = const Value.absent(),
            Value<String> storyLineId = const Value.absent(),
            Value<String?> novelId = const Value.absent(),
            Value<String> operationKind = const Value.absent(),
            Value<String> anchorType = const Value.absent(),
            Value<String?> anchorMessageId = const Value.absent(),
            Value<int?> anchorVersion = const Value.absent(),
            Value<String> sourceManifest = const Value.absent(),
            Value<String> payloadJson = const Value.absent(),
            Value<String> digest = const Value.absent(),
            Value<int> formatVersion = const Value.absent(),
            Value<DateTime> createdAt = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) =>
              GenerationWorldbookSnapshotsCompanion(
            id: id,
            operationId: operationId,
            sessionId: sessionId,
            storyLineId: storyLineId,
            novelId: novelId,
            operationKind: operationKind,
            anchorType: anchorType,
            anchorMessageId: anchorMessageId,
            anchorVersion: anchorVersion,
            sourceManifest: sourceManifest,
            payloadJson: payloadJson,
            digest: digest,
            formatVersion: formatVersion,
            createdAt: createdAt,
            rowid: rowid,
          ),
          createCompanionCallback: ({
            required String id,
            required String operationId,
            required String sessionId,
            required String storyLineId,
            Value<String?> novelId = const Value.absent(),
            required String operationKind,
            required String anchorType,
            Value<String?> anchorMessageId = const Value.absent(),
            Value<int?> anchorVersion = const Value.absent(),
            required String sourceManifest,
            required String payloadJson,
            required String digest,
            required int formatVersion,
            Value<DateTime> createdAt = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) =>
              GenerationWorldbookSnapshotsCompanion.insert(
            id: id,
            operationId: operationId,
            sessionId: sessionId,
            storyLineId: storyLineId,
            novelId: novelId,
            operationKind: operationKind,
            anchorType: anchorType,
            anchorMessageId: anchorMessageId,
            anchorVersion: anchorVersion,
            sourceManifest: sourceManifest,
            payloadJson: payloadJson,
            digest: digest,
            formatVersion: formatVersion,
            createdAt: createdAt,
            rowid: rowid,
          ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ));
}

typedef $$GenerationWorldbookSnapshotsTableProcessedTableManager
    = ProcessedTableManager<
        _$AppDatabase,
        $GenerationWorldbookSnapshotsTable,
        GenerationWorldbookSnapshot,
        $$GenerationWorldbookSnapshotsTableFilterComposer,
        $$GenerationWorldbookSnapshotsTableOrderingComposer,
        $$GenerationWorldbookSnapshotsTableAnnotationComposer,
        $$GenerationWorldbookSnapshotsTableCreateCompanionBuilder,
        $$GenerationWorldbookSnapshotsTableUpdateCompanionBuilder,
        (
          GenerationWorldbookSnapshot,
          BaseReferences<_$AppDatabase, $GenerationWorldbookSnapshotsTable,
              GenerationWorldbookSnapshot>
        ),
        GenerationWorldbookSnapshot,
        PrefetchHooks Function()>;
typedef $$CharacterAgentBindingsTableCreateCompanionBuilder
    = CharacterAgentBindingsCompanion Function({
  required String sessionId,
  required String storyLineId,
  required String characterId,
  required String cardRevisionId,
  required String modelId,
  Value<String> presetJson,
  Value<int> revision,
  required DateTime createdAt,
  required DateTime updatedAt,
  Value<int> rowid,
});
typedef $$CharacterAgentBindingsTableUpdateCompanionBuilder
    = CharacterAgentBindingsCompanion Function({
  Value<String> sessionId,
  Value<String> storyLineId,
  Value<String> characterId,
  Value<String> cardRevisionId,
  Value<String> modelId,
  Value<String> presetJson,
  Value<int> revision,
  Value<DateTime> createdAt,
  Value<DateTime> updatedAt,
  Value<int> rowid,
});

class $$CharacterAgentBindingsTableFilterComposer
    extends Composer<_$AppDatabase, $CharacterAgentBindingsTable> {
  $$CharacterAgentBindingsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get sessionId => $composableBuilder(
      column: $table.sessionId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get storyLineId => $composableBuilder(
      column: $table.storyLineId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get characterId => $composableBuilder(
      column: $table.characterId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get cardRevisionId => $composableBuilder(
      column: $table.cardRevisionId,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get modelId => $composableBuilder(
      column: $table.modelId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get presetJson => $composableBuilder(
      column: $table.presetJson, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get revision => $composableBuilder(
      column: $table.revision, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get updatedAt => $composableBuilder(
      column: $table.updatedAt, builder: (column) => ColumnFilters(column));
}

class $$CharacterAgentBindingsTableOrderingComposer
    extends Composer<_$AppDatabase, $CharacterAgentBindingsTable> {
  $$CharacterAgentBindingsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get sessionId => $composableBuilder(
      column: $table.sessionId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get storyLineId => $composableBuilder(
      column: $table.storyLineId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get characterId => $composableBuilder(
      column: $table.characterId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get cardRevisionId => $composableBuilder(
      column: $table.cardRevisionId,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get modelId => $composableBuilder(
      column: $table.modelId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get presetJson => $composableBuilder(
      column: $table.presetJson, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get revision => $composableBuilder(
      column: $table.revision, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get updatedAt => $composableBuilder(
      column: $table.updatedAt, builder: (column) => ColumnOrderings(column));
}

class $$CharacterAgentBindingsTableAnnotationComposer
    extends Composer<_$AppDatabase, $CharacterAgentBindingsTable> {
  $$CharacterAgentBindingsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get sessionId =>
      $composableBuilder(column: $table.sessionId, builder: (column) => column);

  GeneratedColumn<String> get storyLineId => $composableBuilder(
      column: $table.storyLineId, builder: (column) => column);

  GeneratedColumn<String> get characterId => $composableBuilder(
      column: $table.characterId, builder: (column) => column);

  GeneratedColumn<String> get cardRevisionId => $composableBuilder(
      column: $table.cardRevisionId, builder: (column) => column);

  GeneratedColumn<String> get modelId =>
      $composableBuilder(column: $table.modelId, builder: (column) => column);

  GeneratedColumn<String> get presetJson => $composableBuilder(
      column: $table.presetJson, builder: (column) => column);

  GeneratedColumn<int> get revision =>
      $composableBuilder(column: $table.revision, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);

  GeneratedColumn<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);
}

class $$CharacterAgentBindingsTableTableManager extends RootTableManager<
    _$AppDatabase,
    $CharacterAgentBindingsTable,
    CharacterAgentBinding,
    $$CharacterAgentBindingsTableFilterComposer,
    $$CharacterAgentBindingsTableOrderingComposer,
    $$CharacterAgentBindingsTableAnnotationComposer,
    $$CharacterAgentBindingsTableCreateCompanionBuilder,
    $$CharacterAgentBindingsTableUpdateCompanionBuilder,
    (
      CharacterAgentBinding,
      BaseReferences<_$AppDatabase, $CharacterAgentBindingsTable,
          CharacterAgentBinding>
    ),
    CharacterAgentBinding,
    PrefetchHooks Function()> {
  $$CharacterAgentBindingsTableTableManager(
      _$AppDatabase db, $CharacterAgentBindingsTable table)
      : super(TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$CharacterAgentBindingsTableFilterComposer(
                  $db: db, $table: table),
          createOrderingComposer: () =>
              $$CharacterAgentBindingsTableOrderingComposer(
                  $db: db, $table: table),
          createComputedFieldComposer: () =>
              $$CharacterAgentBindingsTableAnnotationComposer(
                  $db: db, $table: table),
          updateCompanionCallback: ({
            Value<String> sessionId = const Value.absent(),
            Value<String> storyLineId = const Value.absent(),
            Value<String> characterId = const Value.absent(),
            Value<String> cardRevisionId = const Value.absent(),
            Value<String> modelId = const Value.absent(),
            Value<String> presetJson = const Value.absent(),
            Value<int> revision = const Value.absent(),
            Value<DateTime> createdAt = const Value.absent(),
            Value<DateTime> updatedAt = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) =>
              CharacterAgentBindingsCompanion(
            sessionId: sessionId,
            storyLineId: storyLineId,
            characterId: characterId,
            cardRevisionId: cardRevisionId,
            modelId: modelId,
            presetJson: presetJson,
            revision: revision,
            createdAt: createdAt,
            updatedAt: updatedAt,
            rowid: rowid,
          ),
          createCompanionCallback: ({
            required String sessionId,
            required String storyLineId,
            required String characterId,
            required String cardRevisionId,
            required String modelId,
            Value<String> presetJson = const Value.absent(),
            Value<int> revision = const Value.absent(),
            required DateTime createdAt,
            required DateTime updatedAt,
            Value<int> rowid = const Value.absent(),
          }) =>
              CharacterAgentBindingsCompanion.insert(
            sessionId: sessionId,
            storyLineId: storyLineId,
            characterId: characterId,
            cardRevisionId: cardRevisionId,
            modelId: modelId,
            presetJson: presetJson,
            revision: revision,
            createdAt: createdAt,
            updatedAt: updatedAt,
            rowid: rowid,
          ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ));
}

typedef $$CharacterAgentBindingsTableProcessedTableManager
    = ProcessedTableManager<
        _$AppDatabase,
        $CharacterAgentBindingsTable,
        CharacterAgentBinding,
        $$CharacterAgentBindingsTableFilterComposer,
        $$CharacterAgentBindingsTableOrderingComposer,
        $$CharacterAgentBindingsTableAnnotationComposer,
        $$CharacterAgentBindingsTableCreateCompanionBuilder,
        $$CharacterAgentBindingsTableUpdateCompanionBuilder,
        (
          CharacterAgentBinding,
          BaseReferences<_$AppDatabase, $CharacterAgentBindingsTable,
              CharacterAgentBinding>
        ),
        CharacterAgentBinding,
        PrefetchHooks Function()>;
typedef $$CharacterAgentStatesTableCreateCompanionBuilder
    = CharacterAgentStatesCompanion Function({
  required String sessionId,
  required String storyLineId,
  required String characterId,
  Value<String> stateJson,
  Value<int> revision,
  Value<int> effectiveHistoryRevision,
  Value<String> effectiveHistoryDigest,
  Value<String?> authorizationDigest,
  required DateTime createdAt,
  required DateTime updatedAt,
  Value<int> rowid,
});
typedef $$CharacterAgentStatesTableUpdateCompanionBuilder
    = CharacterAgentStatesCompanion Function({
  Value<String> sessionId,
  Value<String> storyLineId,
  Value<String> characterId,
  Value<String> stateJson,
  Value<int> revision,
  Value<int> effectiveHistoryRevision,
  Value<String> effectiveHistoryDigest,
  Value<String?> authorizationDigest,
  Value<DateTime> createdAt,
  Value<DateTime> updatedAt,
  Value<int> rowid,
});

class $$CharacterAgentStatesTableFilterComposer
    extends Composer<_$AppDatabase, $CharacterAgentStatesTable> {
  $$CharacterAgentStatesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get sessionId => $composableBuilder(
      column: $table.sessionId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get storyLineId => $composableBuilder(
      column: $table.storyLineId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get characterId => $composableBuilder(
      column: $table.characterId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get stateJson => $composableBuilder(
      column: $table.stateJson, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get revision => $composableBuilder(
      column: $table.revision, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get effectiveHistoryRevision => $composableBuilder(
      column: $table.effectiveHistoryRevision,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get effectiveHistoryDigest => $composableBuilder(
      column: $table.effectiveHistoryDigest,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get authorizationDigest => $composableBuilder(
      column: $table.authorizationDigest,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get updatedAt => $composableBuilder(
      column: $table.updatedAt, builder: (column) => ColumnFilters(column));
}

class $$CharacterAgentStatesTableOrderingComposer
    extends Composer<_$AppDatabase, $CharacterAgentStatesTable> {
  $$CharacterAgentStatesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get sessionId => $composableBuilder(
      column: $table.sessionId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get storyLineId => $composableBuilder(
      column: $table.storyLineId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get characterId => $composableBuilder(
      column: $table.characterId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get stateJson => $composableBuilder(
      column: $table.stateJson, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get revision => $composableBuilder(
      column: $table.revision, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get effectiveHistoryRevision => $composableBuilder(
      column: $table.effectiveHistoryRevision,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get effectiveHistoryDigest => $composableBuilder(
      column: $table.effectiveHistoryDigest,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get authorizationDigest => $composableBuilder(
      column: $table.authorizationDigest,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get updatedAt => $composableBuilder(
      column: $table.updatedAt, builder: (column) => ColumnOrderings(column));
}

class $$CharacterAgentStatesTableAnnotationComposer
    extends Composer<_$AppDatabase, $CharacterAgentStatesTable> {
  $$CharacterAgentStatesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get sessionId =>
      $composableBuilder(column: $table.sessionId, builder: (column) => column);

  GeneratedColumn<String> get storyLineId => $composableBuilder(
      column: $table.storyLineId, builder: (column) => column);

  GeneratedColumn<String> get characterId => $composableBuilder(
      column: $table.characterId, builder: (column) => column);

  GeneratedColumn<String> get stateJson =>
      $composableBuilder(column: $table.stateJson, builder: (column) => column);

  GeneratedColumn<int> get revision =>
      $composableBuilder(column: $table.revision, builder: (column) => column);

  GeneratedColumn<int> get effectiveHistoryRevision => $composableBuilder(
      column: $table.effectiveHistoryRevision, builder: (column) => column);

  GeneratedColumn<String> get effectiveHistoryDigest => $composableBuilder(
      column: $table.effectiveHistoryDigest, builder: (column) => column);

  GeneratedColumn<String> get authorizationDigest => $composableBuilder(
      column: $table.authorizationDigest, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);

  GeneratedColumn<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);
}

class $$CharacterAgentStatesTableTableManager extends RootTableManager<
    _$AppDatabase,
    $CharacterAgentStatesTable,
    CharacterAgentState,
    $$CharacterAgentStatesTableFilterComposer,
    $$CharacterAgentStatesTableOrderingComposer,
    $$CharacterAgentStatesTableAnnotationComposer,
    $$CharacterAgentStatesTableCreateCompanionBuilder,
    $$CharacterAgentStatesTableUpdateCompanionBuilder,
    (
      CharacterAgentState,
      BaseReferences<_$AppDatabase, $CharacterAgentStatesTable,
          CharacterAgentState>
    ),
    CharacterAgentState,
    PrefetchHooks Function()> {
  $$CharacterAgentStatesTableTableManager(
      _$AppDatabase db, $CharacterAgentStatesTable table)
      : super(TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$CharacterAgentStatesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$CharacterAgentStatesTableOrderingComposer(
                  $db: db, $table: table),
          createComputedFieldComposer: () =>
              $$CharacterAgentStatesTableAnnotationComposer(
                  $db: db, $table: table),
          updateCompanionCallback: ({
            Value<String> sessionId = const Value.absent(),
            Value<String> storyLineId = const Value.absent(),
            Value<String> characterId = const Value.absent(),
            Value<String> stateJson = const Value.absent(),
            Value<int> revision = const Value.absent(),
            Value<int> effectiveHistoryRevision = const Value.absent(),
            Value<String> effectiveHistoryDigest = const Value.absent(),
            Value<String?> authorizationDigest = const Value.absent(),
            Value<DateTime> createdAt = const Value.absent(),
            Value<DateTime> updatedAt = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) =>
              CharacterAgentStatesCompanion(
            sessionId: sessionId,
            storyLineId: storyLineId,
            characterId: characterId,
            stateJson: stateJson,
            revision: revision,
            effectiveHistoryRevision: effectiveHistoryRevision,
            effectiveHistoryDigest: effectiveHistoryDigest,
            authorizationDigest: authorizationDigest,
            createdAt: createdAt,
            updatedAt: updatedAt,
            rowid: rowid,
          ),
          createCompanionCallback: ({
            required String sessionId,
            required String storyLineId,
            required String characterId,
            Value<String> stateJson = const Value.absent(),
            Value<int> revision = const Value.absent(),
            Value<int> effectiveHistoryRevision = const Value.absent(),
            Value<String> effectiveHistoryDigest = const Value.absent(),
            Value<String?> authorizationDigest = const Value.absent(),
            required DateTime createdAt,
            required DateTime updatedAt,
            Value<int> rowid = const Value.absent(),
          }) =>
              CharacterAgentStatesCompanion.insert(
            sessionId: sessionId,
            storyLineId: storyLineId,
            characterId: characterId,
            stateJson: stateJson,
            revision: revision,
            effectiveHistoryRevision: effectiveHistoryRevision,
            effectiveHistoryDigest: effectiveHistoryDigest,
            authorizationDigest: authorizationDigest,
            createdAt: createdAt,
            updatedAt: updatedAt,
            rowid: rowid,
          ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ));
}

typedef $$CharacterAgentStatesTableProcessedTableManager
    = ProcessedTableManager<
        _$AppDatabase,
        $CharacterAgentStatesTable,
        CharacterAgentState,
        $$CharacterAgentStatesTableFilterComposer,
        $$CharacterAgentStatesTableOrderingComposer,
        $$CharacterAgentStatesTableAnnotationComposer,
        $$CharacterAgentStatesTableCreateCompanionBuilder,
        $$CharacterAgentStatesTableUpdateCompanionBuilder,
        (
          CharacterAgentState,
          BaseReferences<_$AppDatabase, $CharacterAgentStatesTable,
              CharacterAgentState>
        ),
        CharacterAgentState,
        PrefetchHooks Function()>;
typedef $$CharacterPrivateSummariesTableCreateCompanionBuilder
    = CharacterPrivateSummariesCompanion Function({
  required String sessionId,
  required String storyLineId,
  required String characterId,
  Value<String> privateSummary,
  Value<String?> summaryCursorMessageId,
  Value<int?> summaryCursorRowid,
  Value<int> summaryRevision,
  Value<int> revision,
  Value<int> effectiveHistoryRevision,
  Value<String> effectiveHistoryDigest,
  Value<String?> summaryPrefixMessageId,
  Value<int?> summaryPrefixRowid,
  Value<String?> summaryPrefixDigest,
  Value<String?> authorizationDigest,
  Value<int?> nonAppendRevision,
  required DateTime createdAt,
  required DateTime updatedAt,
  Value<int> rowid,
});
typedef $$CharacterPrivateSummariesTableUpdateCompanionBuilder
    = CharacterPrivateSummariesCompanion Function({
  Value<String> sessionId,
  Value<String> storyLineId,
  Value<String> characterId,
  Value<String> privateSummary,
  Value<String?> summaryCursorMessageId,
  Value<int?> summaryCursorRowid,
  Value<int> summaryRevision,
  Value<int> revision,
  Value<int> effectiveHistoryRevision,
  Value<String> effectiveHistoryDigest,
  Value<String?> summaryPrefixMessageId,
  Value<int?> summaryPrefixRowid,
  Value<String?> summaryPrefixDigest,
  Value<String?> authorizationDigest,
  Value<int?> nonAppendRevision,
  Value<DateTime> createdAt,
  Value<DateTime> updatedAt,
  Value<int> rowid,
});

class $$CharacterPrivateSummariesTableFilterComposer
    extends Composer<_$AppDatabase, $CharacterPrivateSummariesTable> {
  $$CharacterPrivateSummariesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get sessionId => $composableBuilder(
      column: $table.sessionId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get storyLineId => $composableBuilder(
      column: $table.storyLineId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get characterId => $composableBuilder(
      column: $table.characterId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get privateSummary => $composableBuilder(
      column: $table.privateSummary,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get summaryCursorMessageId => $composableBuilder(
      column: $table.summaryCursorMessageId,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get summaryCursorRowid => $composableBuilder(
      column: $table.summaryCursorRowid,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get summaryRevision => $composableBuilder(
      column: $table.summaryRevision,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get revision => $composableBuilder(
      column: $table.revision, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get effectiveHistoryRevision => $composableBuilder(
      column: $table.effectiveHistoryRevision,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get effectiveHistoryDigest => $composableBuilder(
      column: $table.effectiveHistoryDigest,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get summaryPrefixMessageId => $composableBuilder(
      column: $table.summaryPrefixMessageId,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get summaryPrefixRowid => $composableBuilder(
      column: $table.summaryPrefixRowid,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get summaryPrefixDigest => $composableBuilder(
      column: $table.summaryPrefixDigest,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get authorizationDigest => $composableBuilder(
      column: $table.authorizationDigest,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get nonAppendRevision => $composableBuilder(
      column: $table.nonAppendRevision,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get updatedAt => $composableBuilder(
      column: $table.updatedAt, builder: (column) => ColumnFilters(column));
}

class $$CharacterPrivateSummariesTableOrderingComposer
    extends Composer<_$AppDatabase, $CharacterPrivateSummariesTable> {
  $$CharacterPrivateSummariesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get sessionId => $composableBuilder(
      column: $table.sessionId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get storyLineId => $composableBuilder(
      column: $table.storyLineId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get characterId => $composableBuilder(
      column: $table.characterId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get privateSummary => $composableBuilder(
      column: $table.privateSummary,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get summaryCursorMessageId => $composableBuilder(
      column: $table.summaryCursorMessageId,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get summaryCursorRowid => $composableBuilder(
      column: $table.summaryCursorRowid,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get summaryRevision => $composableBuilder(
      column: $table.summaryRevision,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get revision => $composableBuilder(
      column: $table.revision, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get effectiveHistoryRevision => $composableBuilder(
      column: $table.effectiveHistoryRevision,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get effectiveHistoryDigest => $composableBuilder(
      column: $table.effectiveHistoryDigest,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get summaryPrefixMessageId => $composableBuilder(
      column: $table.summaryPrefixMessageId,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get summaryPrefixRowid => $composableBuilder(
      column: $table.summaryPrefixRowid,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get summaryPrefixDigest => $composableBuilder(
      column: $table.summaryPrefixDigest,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get authorizationDigest => $composableBuilder(
      column: $table.authorizationDigest,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get nonAppendRevision => $composableBuilder(
      column: $table.nonAppendRevision,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get updatedAt => $composableBuilder(
      column: $table.updatedAt, builder: (column) => ColumnOrderings(column));
}

class $$CharacterPrivateSummariesTableAnnotationComposer
    extends Composer<_$AppDatabase, $CharacterPrivateSummariesTable> {
  $$CharacterPrivateSummariesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get sessionId =>
      $composableBuilder(column: $table.sessionId, builder: (column) => column);

  GeneratedColumn<String> get storyLineId => $composableBuilder(
      column: $table.storyLineId, builder: (column) => column);

  GeneratedColumn<String> get characterId => $composableBuilder(
      column: $table.characterId, builder: (column) => column);

  GeneratedColumn<String> get privateSummary => $composableBuilder(
      column: $table.privateSummary, builder: (column) => column);

  GeneratedColumn<String> get summaryCursorMessageId => $composableBuilder(
      column: $table.summaryCursorMessageId, builder: (column) => column);

  GeneratedColumn<int> get summaryCursorRowid => $composableBuilder(
      column: $table.summaryCursorRowid, builder: (column) => column);

  GeneratedColumn<int> get summaryRevision => $composableBuilder(
      column: $table.summaryRevision, builder: (column) => column);

  GeneratedColumn<int> get revision =>
      $composableBuilder(column: $table.revision, builder: (column) => column);

  GeneratedColumn<int> get effectiveHistoryRevision => $composableBuilder(
      column: $table.effectiveHistoryRevision, builder: (column) => column);

  GeneratedColumn<String> get effectiveHistoryDigest => $composableBuilder(
      column: $table.effectiveHistoryDigest, builder: (column) => column);

  GeneratedColumn<String> get summaryPrefixMessageId => $composableBuilder(
      column: $table.summaryPrefixMessageId, builder: (column) => column);

  GeneratedColumn<int> get summaryPrefixRowid => $composableBuilder(
      column: $table.summaryPrefixRowid, builder: (column) => column);

  GeneratedColumn<String> get summaryPrefixDigest => $composableBuilder(
      column: $table.summaryPrefixDigest, builder: (column) => column);

  GeneratedColumn<String> get authorizationDigest => $composableBuilder(
      column: $table.authorizationDigest, builder: (column) => column);

  GeneratedColumn<int> get nonAppendRevision => $composableBuilder(
      column: $table.nonAppendRevision, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);

  GeneratedColumn<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);
}

class $$CharacterPrivateSummariesTableTableManager extends RootTableManager<
    _$AppDatabase,
    $CharacterPrivateSummariesTable,
    CharacterPrivateSummary,
    $$CharacterPrivateSummariesTableFilterComposer,
    $$CharacterPrivateSummariesTableOrderingComposer,
    $$CharacterPrivateSummariesTableAnnotationComposer,
    $$CharacterPrivateSummariesTableCreateCompanionBuilder,
    $$CharacterPrivateSummariesTableUpdateCompanionBuilder,
    (
      CharacterPrivateSummary,
      BaseReferences<_$AppDatabase, $CharacterPrivateSummariesTable,
          CharacterPrivateSummary>
    ),
    CharacterPrivateSummary,
    PrefetchHooks Function()> {
  $$CharacterPrivateSummariesTableTableManager(
      _$AppDatabase db, $CharacterPrivateSummariesTable table)
      : super(TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$CharacterPrivateSummariesTableFilterComposer(
                  $db: db, $table: table),
          createOrderingComposer: () =>
              $$CharacterPrivateSummariesTableOrderingComposer(
                  $db: db, $table: table),
          createComputedFieldComposer: () =>
              $$CharacterPrivateSummariesTableAnnotationComposer(
                  $db: db, $table: table),
          updateCompanionCallback: ({
            Value<String> sessionId = const Value.absent(),
            Value<String> storyLineId = const Value.absent(),
            Value<String> characterId = const Value.absent(),
            Value<String> privateSummary = const Value.absent(),
            Value<String?> summaryCursorMessageId = const Value.absent(),
            Value<int?> summaryCursorRowid = const Value.absent(),
            Value<int> summaryRevision = const Value.absent(),
            Value<int> revision = const Value.absent(),
            Value<int> effectiveHistoryRevision = const Value.absent(),
            Value<String> effectiveHistoryDigest = const Value.absent(),
            Value<String?> summaryPrefixMessageId = const Value.absent(),
            Value<int?> summaryPrefixRowid = const Value.absent(),
            Value<String?> summaryPrefixDigest = const Value.absent(),
            Value<String?> authorizationDigest = const Value.absent(),
            Value<int?> nonAppendRevision = const Value.absent(),
            Value<DateTime> createdAt = const Value.absent(),
            Value<DateTime> updatedAt = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) =>
              CharacterPrivateSummariesCompanion(
            sessionId: sessionId,
            storyLineId: storyLineId,
            characterId: characterId,
            privateSummary: privateSummary,
            summaryCursorMessageId: summaryCursorMessageId,
            summaryCursorRowid: summaryCursorRowid,
            summaryRevision: summaryRevision,
            revision: revision,
            effectiveHistoryRevision: effectiveHistoryRevision,
            effectiveHistoryDigest: effectiveHistoryDigest,
            summaryPrefixMessageId: summaryPrefixMessageId,
            summaryPrefixRowid: summaryPrefixRowid,
            summaryPrefixDigest: summaryPrefixDigest,
            authorizationDigest: authorizationDigest,
            nonAppendRevision: nonAppendRevision,
            createdAt: createdAt,
            updatedAt: updatedAt,
            rowid: rowid,
          ),
          createCompanionCallback: ({
            required String sessionId,
            required String storyLineId,
            required String characterId,
            Value<String> privateSummary = const Value.absent(),
            Value<String?> summaryCursorMessageId = const Value.absent(),
            Value<int?> summaryCursorRowid = const Value.absent(),
            Value<int> summaryRevision = const Value.absent(),
            Value<int> revision = const Value.absent(),
            Value<int> effectiveHistoryRevision = const Value.absent(),
            Value<String> effectiveHistoryDigest = const Value.absent(),
            Value<String?> summaryPrefixMessageId = const Value.absent(),
            Value<int?> summaryPrefixRowid = const Value.absent(),
            Value<String?> summaryPrefixDigest = const Value.absent(),
            Value<String?> authorizationDigest = const Value.absent(),
            Value<int?> nonAppendRevision = const Value.absent(),
            required DateTime createdAt,
            required DateTime updatedAt,
            Value<int> rowid = const Value.absent(),
          }) =>
              CharacterPrivateSummariesCompanion.insert(
            sessionId: sessionId,
            storyLineId: storyLineId,
            characterId: characterId,
            privateSummary: privateSummary,
            summaryCursorMessageId: summaryCursorMessageId,
            summaryCursorRowid: summaryCursorRowid,
            summaryRevision: summaryRevision,
            revision: revision,
            effectiveHistoryRevision: effectiveHistoryRevision,
            effectiveHistoryDigest: effectiveHistoryDigest,
            summaryPrefixMessageId: summaryPrefixMessageId,
            summaryPrefixRowid: summaryPrefixRowid,
            summaryPrefixDigest: summaryPrefixDigest,
            authorizationDigest: authorizationDigest,
            nonAppendRevision: nonAppendRevision,
            createdAt: createdAt,
            updatedAt: updatedAt,
            rowid: rowid,
          ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ));
}

typedef $$CharacterPrivateSummariesTableProcessedTableManager
    = ProcessedTableManager<
        _$AppDatabase,
        $CharacterPrivateSummariesTable,
        CharacterPrivateSummary,
        $$CharacterPrivateSummariesTableFilterComposer,
        $$CharacterPrivateSummariesTableOrderingComposer,
        $$CharacterPrivateSummariesTableAnnotationComposer,
        $$CharacterPrivateSummariesTableCreateCompanionBuilder,
        $$CharacterPrivateSummariesTableUpdateCompanionBuilder,
        (
          CharacterPrivateSummary,
          BaseReferences<_$AppDatabase, $CharacterPrivateSummariesTable,
              CharacterPrivateSummary>
        ),
        CharacterPrivateSummary,
        PrefetchHooks Function()>;
typedef $$ConversationPublicSummariesTableCreateCompanionBuilder
    = ConversationPublicSummariesCompanion Function({
  required String sessionId,
  required String storyLineId,
  Value<String> summary,
  Value<String?> summaryCursorMessageId,
  Value<int?> summaryCursorRowid,
  Value<int> summaryRevision,
  Value<int> effectiveHistoryRevision,
  Value<String> effectiveHistoryDigest,
  Value<String?> summaryPrefixMessageId,
  Value<int?> summaryPrefixRowid,
  Value<String?> summaryPrefixDigest,
  Value<int> revision,
  Value<int?> nonAppendRevision,
  required DateTime createdAt,
  required DateTime updatedAt,
  Value<int> rowid,
});
typedef $$ConversationPublicSummariesTableUpdateCompanionBuilder
    = ConversationPublicSummariesCompanion Function({
  Value<String> sessionId,
  Value<String> storyLineId,
  Value<String> summary,
  Value<String?> summaryCursorMessageId,
  Value<int?> summaryCursorRowid,
  Value<int> summaryRevision,
  Value<int> effectiveHistoryRevision,
  Value<String> effectiveHistoryDigest,
  Value<String?> summaryPrefixMessageId,
  Value<int?> summaryPrefixRowid,
  Value<String?> summaryPrefixDigest,
  Value<int> revision,
  Value<int?> nonAppendRevision,
  Value<DateTime> createdAt,
  Value<DateTime> updatedAt,
  Value<int> rowid,
});

class $$ConversationPublicSummariesTableFilterComposer
    extends Composer<_$AppDatabase, $ConversationPublicSummariesTable> {
  $$ConversationPublicSummariesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get sessionId => $composableBuilder(
      column: $table.sessionId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get storyLineId => $composableBuilder(
      column: $table.storyLineId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get summary => $composableBuilder(
      column: $table.summary, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get summaryCursorMessageId => $composableBuilder(
      column: $table.summaryCursorMessageId,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get summaryCursorRowid => $composableBuilder(
      column: $table.summaryCursorRowid,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get summaryRevision => $composableBuilder(
      column: $table.summaryRevision,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get effectiveHistoryRevision => $composableBuilder(
      column: $table.effectiveHistoryRevision,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get effectiveHistoryDigest => $composableBuilder(
      column: $table.effectiveHistoryDigest,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get summaryPrefixMessageId => $composableBuilder(
      column: $table.summaryPrefixMessageId,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get summaryPrefixRowid => $composableBuilder(
      column: $table.summaryPrefixRowid,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get summaryPrefixDigest => $composableBuilder(
      column: $table.summaryPrefixDigest,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get revision => $composableBuilder(
      column: $table.revision, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get nonAppendRevision => $composableBuilder(
      column: $table.nonAppendRevision,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get updatedAt => $composableBuilder(
      column: $table.updatedAt, builder: (column) => ColumnFilters(column));
}

class $$ConversationPublicSummariesTableOrderingComposer
    extends Composer<_$AppDatabase, $ConversationPublicSummariesTable> {
  $$ConversationPublicSummariesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get sessionId => $composableBuilder(
      column: $table.sessionId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get storyLineId => $composableBuilder(
      column: $table.storyLineId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get summary => $composableBuilder(
      column: $table.summary, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get summaryCursorMessageId => $composableBuilder(
      column: $table.summaryCursorMessageId,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get summaryCursorRowid => $composableBuilder(
      column: $table.summaryCursorRowid,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get summaryRevision => $composableBuilder(
      column: $table.summaryRevision,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get effectiveHistoryRevision => $composableBuilder(
      column: $table.effectiveHistoryRevision,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get effectiveHistoryDigest => $composableBuilder(
      column: $table.effectiveHistoryDigest,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get summaryPrefixMessageId => $composableBuilder(
      column: $table.summaryPrefixMessageId,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get summaryPrefixRowid => $composableBuilder(
      column: $table.summaryPrefixRowid,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get summaryPrefixDigest => $composableBuilder(
      column: $table.summaryPrefixDigest,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get revision => $composableBuilder(
      column: $table.revision, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get nonAppendRevision => $composableBuilder(
      column: $table.nonAppendRevision,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get updatedAt => $composableBuilder(
      column: $table.updatedAt, builder: (column) => ColumnOrderings(column));
}

class $$ConversationPublicSummariesTableAnnotationComposer
    extends Composer<_$AppDatabase, $ConversationPublicSummariesTable> {
  $$ConversationPublicSummariesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get sessionId =>
      $composableBuilder(column: $table.sessionId, builder: (column) => column);

  GeneratedColumn<String> get storyLineId => $composableBuilder(
      column: $table.storyLineId, builder: (column) => column);

  GeneratedColumn<String> get summary =>
      $composableBuilder(column: $table.summary, builder: (column) => column);

  GeneratedColumn<String> get summaryCursorMessageId => $composableBuilder(
      column: $table.summaryCursorMessageId, builder: (column) => column);

  GeneratedColumn<int> get summaryCursorRowid => $composableBuilder(
      column: $table.summaryCursorRowid, builder: (column) => column);

  GeneratedColumn<int> get summaryRevision => $composableBuilder(
      column: $table.summaryRevision, builder: (column) => column);

  GeneratedColumn<int> get effectiveHistoryRevision => $composableBuilder(
      column: $table.effectiveHistoryRevision, builder: (column) => column);

  GeneratedColumn<String> get effectiveHistoryDigest => $composableBuilder(
      column: $table.effectiveHistoryDigest, builder: (column) => column);

  GeneratedColumn<String> get summaryPrefixMessageId => $composableBuilder(
      column: $table.summaryPrefixMessageId, builder: (column) => column);

  GeneratedColumn<int> get summaryPrefixRowid => $composableBuilder(
      column: $table.summaryPrefixRowid, builder: (column) => column);

  GeneratedColumn<String> get summaryPrefixDigest => $composableBuilder(
      column: $table.summaryPrefixDigest, builder: (column) => column);

  GeneratedColumn<int> get revision =>
      $composableBuilder(column: $table.revision, builder: (column) => column);

  GeneratedColumn<int> get nonAppendRevision => $composableBuilder(
      column: $table.nonAppendRevision, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);

  GeneratedColumn<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);
}

class $$ConversationPublicSummariesTableTableManager extends RootTableManager<
    _$AppDatabase,
    $ConversationPublicSummariesTable,
    ConversationPublicSummary,
    $$ConversationPublicSummariesTableFilterComposer,
    $$ConversationPublicSummariesTableOrderingComposer,
    $$ConversationPublicSummariesTableAnnotationComposer,
    $$ConversationPublicSummariesTableCreateCompanionBuilder,
    $$ConversationPublicSummariesTableUpdateCompanionBuilder,
    (
      ConversationPublicSummary,
      BaseReferences<_$AppDatabase, $ConversationPublicSummariesTable,
          ConversationPublicSummary>
    ),
    ConversationPublicSummary,
    PrefetchHooks Function()> {
  $$ConversationPublicSummariesTableTableManager(
      _$AppDatabase db, $ConversationPublicSummariesTable table)
      : super(TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$ConversationPublicSummariesTableFilterComposer(
                  $db: db, $table: table),
          createOrderingComposer: () =>
              $$ConversationPublicSummariesTableOrderingComposer(
                  $db: db, $table: table),
          createComputedFieldComposer: () =>
              $$ConversationPublicSummariesTableAnnotationComposer(
                  $db: db, $table: table),
          updateCompanionCallback: ({
            Value<String> sessionId = const Value.absent(),
            Value<String> storyLineId = const Value.absent(),
            Value<String> summary = const Value.absent(),
            Value<String?> summaryCursorMessageId = const Value.absent(),
            Value<int?> summaryCursorRowid = const Value.absent(),
            Value<int> summaryRevision = const Value.absent(),
            Value<int> effectiveHistoryRevision = const Value.absent(),
            Value<String> effectiveHistoryDigest = const Value.absent(),
            Value<String?> summaryPrefixMessageId = const Value.absent(),
            Value<int?> summaryPrefixRowid = const Value.absent(),
            Value<String?> summaryPrefixDigest = const Value.absent(),
            Value<int> revision = const Value.absent(),
            Value<int?> nonAppendRevision = const Value.absent(),
            Value<DateTime> createdAt = const Value.absent(),
            Value<DateTime> updatedAt = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) =>
              ConversationPublicSummariesCompanion(
            sessionId: sessionId,
            storyLineId: storyLineId,
            summary: summary,
            summaryCursorMessageId: summaryCursorMessageId,
            summaryCursorRowid: summaryCursorRowid,
            summaryRevision: summaryRevision,
            effectiveHistoryRevision: effectiveHistoryRevision,
            effectiveHistoryDigest: effectiveHistoryDigest,
            summaryPrefixMessageId: summaryPrefixMessageId,
            summaryPrefixRowid: summaryPrefixRowid,
            summaryPrefixDigest: summaryPrefixDigest,
            revision: revision,
            nonAppendRevision: nonAppendRevision,
            createdAt: createdAt,
            updatedAt: updatedAt,
            rowid: rowid,
          ),
          createCompanionCallback: ({
            required String sessionId,
            required String storyLineId,
            Value<String> summary = const Value.absent(),
            Value<String?> summaryCursorMessageId = const Value.absent(),
            Value<int?> summaryCursorRowid = const Value.absent(),
            Value<int> summaryRevision = const Value.absent(),
            Value<int> effectiveHistoryRevision = const Value.absent(),
            Value<String> effectiveHistoryDigest = const Value.absent(),
            Value<String?> summaryPrefixMessageId = const Value.absent(),
            Value<int?> summaryPrefixRowid = const Value.absent(),
            Value<String?> summaryPrefixDigest = const Value.absent(),
            Value<int> revision = const Value.absent(),
            Value<int?> nonAppendRevision = const Value.absent(),
            required DateTime createdAt,
            required DateTime updatedAt,
            Value<int> rowid = const Value.absent(),
          }) =>
              ConversationPublicSummariesCompanion.insert(
            sessionId: sessionId,
            storyLineId: storyLineId,
            summary: summary,
            summaryCursorMessageId: summaryCursorMessageId,
            summaryCursorRowid: summaryCursorRowid,
            summaryRevision: summaryRevision,
            effectiveHistoryRevision: effectiveHistoryRevision,
            effectiveHistoryDigest: effectiveHistoryDigest,
            summaryPrefixMessageId: summaryPrefixMessageId,
            summaryPrefixRowid: summaryPrefixRowid,
            summaryPrefixDigest: summaryPrefixDigest,
            revision: revision,
            nonAppendRevision: nonAppendRevision,
            createdAt: createdAt,
            updatedAt: updatedAt,
            rowid: rowid,
          ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ));
}

typedef $$ConversationPublicSummariesTableProcessedTableManager
    = ProcessedTableManager<
        _$AppDatabase,
        $ConversationPublicSummariesTable,
        ConversationPublicSummary,
        $$ConversationPublicSummariesTableFilterComposer,
        $$ConversationPublicSummariesTableOrderingComposer,
        $$ConversationPublicSummariesTableAnnotationComposer,
        $$ConversationPublicSummariesTableCreateCompanionBuilder,
        $$ConversationPublicSummariesTableUpdateCompanionBuilder,
        (
          ConversationPublicSummary,
          BaseReferences<_$AppDatabase, $ConversationPublicSummariesTable,
              ConversationPublicSummary>
        ),
        ConversationPublicSummary,
        PrefetchHooks Function()>;

class $AppDatabaseManager {
  final _$AppDatabase _db;
  $AppDatabaseManager(this._db);
  $$CharacterCardsTableTableManager get characterCards =>
      $$CharacterCardsTableTableManager(_db, _db.characterCards);
  $$CardArchivesTableTableManager get cardArchives =>
      $$CardArchivesTableTableManager(_db, _db.cardArchives);
  $$CardRevisionsTableTableManager get cardRevisions =>
      $$CardRevisionsTableTableManager(_db, _db.cardRevisions);
  $$CardFileOperationsTableTableManager get cardFileOperations =>
      $$CardFileOperationsTableTableManager(_db, _db.cardFileOperations);
  $$BackupRestoreOperationsTableTableManager get backupRestoreOperations =>
      $$BackupRestoreOperationsTableTableManager(
          _db, _db.backupRestoreOperations);
  $$ConversationsTableTableManager get conversations =>
      $$ConversationsTableTableManager(_db, _db.conversations);
  $$MessagesTableTableManager get messages =>
      $$MessagesTableTableManager(_db, _db.messages);
  $$QuarantineAuditsTableTableManager get quarantineAudits =>
      $$QuarantineAuditsTableTableManager(_db, _db.quarantineAudits);
  $$MemoriesTableTableManager get memories =>
      $$MemoriesTableTableManager(_db, _db.memories);
  $$UsageStatsTableTableManager get usageStats =>
      $$UsageStatsTableTableManager(_db, _db.usageStats);
  $$WorldbooksTableTableManager get worldbooks =>
      $$WorldbooksTableTableManager(_db, _db.worldbooks);
  $$ActorStateTemplatesTableTableManager get actorStateTemplates =>
      $$ActorStateTemplatesTableTableManager(_db, _db.actorStateTemplates);
  $$ScenariosTableTableManager get scenarios =>
      $$ScenariosTableTableManager(_db, _db.scenarios);
  $$ManuscriptChaptersTableTableManager get manuscriptChapters =>
      $$ManuscriptChaptersTableTableManager(_db, _db.manuscriptChapters);
  $$DeletedChapterSourcesTableTableManager get deletedChapterSources =>
      $$DeletedChapterSourcesTableTableManager(_db, _db.deletedChapterSources);
  $$WritingDraftsTableTableManager get writingDrafts =>
      $$WritingDraftsTableTableManager(_db, _db.writingDrafts);
  $$WritingWorkspacesTableTableManager get writingWorkspaces =>
      $$WritingWorkspacesTableTableManager(_db, _db.writingWorkspaces);
  $$WritingCardSourcesTableTableManager get writingCardSources =>
      $$WritingCardSourcesTableTableManager(_db, _db.writingCardSources);
  $$WritingAgentSessionsTableTableManager get writingAgentSessions =>
      $$WritingAgentSessionsTableTableManager(_db, _db.writingAgentSessions);
  $$WritingAgentMessagesTableTableManager get writingAgentMessages =>
      $$WritingAgentMessagesTableTableManager(_db, _db.writingAgentMessages);
  $$WritingAgentRequestsTableTableManager get writingAgentRequests =>
      $$WritingAgentRequestsTableTableManager(_db, _db.writingAgentRequests);
  $$WritingAgentProposalsTableTableManager get writingAgentProposals =>
      $$WritingAgentProposalsTableTableManager(_db, _db.writingAgentProposals);
  $$GenerationWorldbookSnapshotsTableTableManager
      get generationWorldbookSnapshots =>
          $$GenerationWorldbookSnapshotsTableTableManager(
              _db, _db.generationWorldbookSnapshots);
  $$CharacterAgentBindingsTableTableManager get characterAgentBindings =>
      $$CharacterAgentBindingsTableTableManager(
          _db, _db.characterAgentBindings);
  $$CharacterAgentStatesTableTableManager get characterAgentStates =>
      $$CharacterAgentStatesTableTableManager(_db, _db.characterAgentStates);
  $$CharacterPrivateSummariesTableTableManager get characterPrivateSummaries =>
      $$CharacterPrivateSummariesTableTableManager(
          _db, _db.characterPrivateSummaries);
  $$ConversationPublicSummariesTableTableManager
      get conversationPublicSummaries =>
          $$ConversationPublicSummariesTableTableManager(
              _db, _db.conversationPublicSummaries);
}
