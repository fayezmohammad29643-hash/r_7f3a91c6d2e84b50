import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import 'ayah_mapping_result.dart';

class _MappingContractException implements Exception {
  const _MappingContractException(this.status, this.message);
  final AyahMappingStatus status;
  final String message;
}

class AyahMappingService {
  AyahMappingService._({
    http.Client Function()? clientFactory,
    Future<String> Function()? databasesPathProvider,
    Uri? downloadUrl,
    String? expectedSha256,
    bool useBundledAsset = false,
  })  : _clientFactory = clientFactory ?? (() => http.Client()),
        _databasesPathProvider = databasesPathProvider ?? getDatabasesPath,
        _downloadUrl = downloadUrl ??
            Uri.parse(
              'https://vqtgwxpcynsqgnxltdid.supabase.co/storage/v1/object/public/other/ayah_mapping.sqlite',
            ),
        _expectedSha256 = expectedSha256 ??
            '729f5aba7dfe7b13d8dce0df5eb3250983d2f0bd7596f1a527a91ef439a6f255',
        _useBundledAsset = useBundledAsset;

  static final AyahMappingService instance = AyahMappingService._();

  @visibleForTesting
  AyahMappingService.forTesting({
    required http.Client client,
    required Future<String> Function() databasesPathProvider,
    required Uri downloadUrl,
    required String expectedSha256,
  }) : this._(
          clientFactory: () => client,
          databasesPathProvider: databasesPathProvider,
          downloadUrl: downloadUrl,
          expectedSha256: expectedSha256,
          useBundledAsset: false,
        );

  static const String _localDbFileName = 'ayah_mapping.sqlite';
  static const int _maxCacheSize = 100;
  static const Map<int, ({String key, String rawi, int ayahCount})>
      _expectedEditions = {
    1: (key: 'hafs-6236', rawi: 'hafs', ayahCount: 6236),
    2: (key: 'warsh-6214', rawi: 'warsh', ayahCount: 6214),
    3: (key: 'qalun-6214', rawi: 'qalun', ayahCount: 6214),
    4: (key: 'douri-6217', rawi: 'douri', ayahCount: 6217),
  };
  static const List<int> _hafsSurahAyahCounts = [
    7,286,200,176,120,165,206,75,129,109,123,111,43,52,99,128,111,110,98,
    135,112,78,118,64,77,227,93,88,69,60,34,30,73,54,45,83,182,88,75,85,
    54,53,89,59,37,35,38,29,18,45,60,49,62,55,78,96,29,22,24,13,14,11,11,
    18,12,12,30,52,52,44,28,28,20,56,40,31,50,40,46,42,29,19,36,25,22,17,
    19,26,30,20,15,21,11,8,8,19,5,8,8,11,11,8,3,9,5,4,7,3,6,3,5,4,5,6,
  ];

  final http.Client Function() _clientFactory;
  final Future<String> Function() _databasesPathProvider;
  final Uri _downloadUrl;
  final String _expectedSha256;
  final bool _useBundledAsset;

  Database? _db;
  Completer<Database>? _dbInitCompleter;
  String? _mappingContractVersion;
  final Map<String, AyahMappingResult> _mappingCache = {};

  int? _resolveEditionId(String riwayahId) {
    switch (riwayahId.toLowerCase().trim()) {
      case 'hafs': return 1;
      case 'warsh': return 2;
      case 'qaloun':
      case 'qalun': return 3;
      case 'douri': return 4;
      default: return null;
    }
  }

  /// Downloads the shared mapping once and persists it in the app-private DB directory.
  Future<void> ensureReady() async {
    await _getOrOpenDatabase();
  }

  Future<String> _sha256File(File file) async =>
      (await sha256.bind(file.openRead()).first).toString();

  Future<Database> _getOrOpenDatabase() async {
    if (_db != null && _db!.isOpen) return _db!;
    final pending = _dbInitCompleter;
    if (pending != null) return pending.future;

    final completer = Completer<Database>();
    _dbInitCompleter = completer;
    http.Client? client;
    File? stagedFile;
    try {
      final databasesPath = await _databasesPathProvider();
      await Directory(databasesPath).create(recursive: true);
      final dbPath = p.join(databasesPath, _localDbFileName);
      final localFile = File(dbPath);

      if (await localFile.exists()) {
        try {
          if (await _sha256File(localFile) == _expectedSha256) {
            await _validateMappingDatabase(dbPath);
            final opened = await openDatabase(dbPath, readOnly: true);
            _db = opened;
            completer.complete(opened);
            return opened;
          }
        } catch (error) {
          debugPrint('Ignoring invalid cached Ayah Mapping database: $error');
        }
      }

      // Mapping is a separately managed Supabase resource, never a bundled asset.
      client = _clientFactory();
      final response = await client.get(_downloadUrl).timeout(const Duration(seconds: 90));
      if (response.statusCode != 200) {
        throw HttpException('Ayah Mapping download returned HTTP ${response.statusCode}.', uri: _downloadUrl);
      }
      final bytes = response.bodyBytes;
      if (bytes.isEmpty || bytes.length > 5 * 1024 * 1024) {
        throw const FormatException('Ayah Mapping download size is invalid.');
      }
      final actualSha256 = sha256.convert(bytes).toString();
      if (actualSha256 != _expectedSha256) {
        throw FormatException(
          'Ayah Mapping SHA-256 mismatch: expected $_expectedSha256, got $actualSha256.',
        );
      }

      stagedFile = File('$dbPath.staging');
      await stagedFile.writeAsBytes(bytes, flush: true);
      await _validateMappingDatabase(stagedFile.path);

      // Replace the previous local copy only after exact hash and schema validation.
      if (await localFile.exists()) await localFile.delete();
      await stagedFile.rename(dbPath);
      stagedFile = null;

      final opened = await openDatabase(dbPath, readOnly: true);
      _db = opened;
      completer.complete(opened);
      return opened;
    } catch (error, stackTrace) {
      if (!completer.isCompleted) completer.completeError(error, stackTrace);
      debugPrint('AyahMappingService database initialization failed: $error');
      // Observe the same completer future for the first caller as well as
      // concurrent callers; otherwise an unused completer error is unhandled.
      return await completer.future;
    } finally {
      if (stagedFile != null && await stagedFile.exists()) {
        await stagedFile.delete();
      }
      client?.close();
      _dbInitCompleter = null;
    }
  }

  Future<void> _validateMappingDatabase(String path) async {
    Database? database;
    try {
      database = await openDatabase(path, readOnly: true);
      final tableRows = await database.rawQuery(
        "SELECT name FROM sqlite_master WHERE type='table'",
      );
      final tables = tableRows
          .map((row) => row['name'] as String?)
          .whereType<String>()
          .toSet();
      if (!tables.containsAll({'ayah_hafs_map', 'editions', 'metadata'})) {
        throw const _MappingContractException(
          AyahMappingStatus.invalidMappingData,
          'Mapping database is missing a required table.',
        );
      }
      final mappingColumns = await database.rawQuery(
        'PRAGMA table_info(ayah_hafs_map)',
      );
      final columns = mappingColumns
          .map((row) => row['name'] as String?)
          .whereType<String>()
          .toSet();
      if (!columns.containsAll({'edition_id', 'surah', 'ayah', 'hafs_ayah'})) {
        throw const _MappingContractException(
          AyahMappingStatus.invalidMappingData,
          'Mapping consumer columns are incomplete.',
        );
      }
      final editionColumnRows =
          await database.rawQuery('PRAGMA table_info(editions)');
      final editionColumns = editionColumnRows
          .map((row) => row['name'] as String?)
          .whereType<String>()
          .toSet();
      if (!editionColumns.containsAll({
        'edition_id',
        'edition_key',
        'rawi',
        'ayah_count',
        'reference',
      })) {
        throw const _MappingContractException(
          AyahMappingStatus.invalidMappingData,
          'Edition catalog columns are incomplete.',
        );
      }
      final metadataColumnRows =
          await database.rawQuery('PRAGMA table_info(metadata)');
      final metadataColumns = metadataColumnRows
          .map((row) => row['name'] as String?)
          .whereType<String>()
          .toSet();
      if (!metadataColumns.containsAll({'key', 'value'})) {
        throw const _MappingContractException(
          AyahMappingStatus.invalidMappingData,
          'Metadata columns are incomplete.',
        );
      }
      final metadataRows = await database.rawQuery('SELECT key, value FROM metadata');
      final metadata = <String, String>{
        for (final row in metadataRows)
          if (row['key'] != null && row['value'] != null)
            row['key'].toString(): row['value'].toString(),
      };
      if (metadata['schema_version'] != '1') {
        throw const _MappingContractException(
          AyahMappingStatus.mappingVersionMismatch,
          'Unsupported mapping schema version.',
        );
      }
      final editionRows = await database.rawQuery(
        'SELECT edition_id, edition_key, rawi, ayah_count, reference '
        'FROM editions ORDER BY edition_id',
      );
      if (editionRows.length != _expectedEditions.length) {
        throw const _MappingContractException(
          AyahMappingStatus.mappingVersionMismatch,
          'Mapping edition catalog size mismatch.',
        );
      }
      for (final row in editionRows) {
        final id = (row['edition_id'] as num?)?.toInt();
        final expected = id == null ? null : _expectedEditions[id];
        if (expected == null ||
            row['edition_key'] != expected.key ||
            row['rawi'] != expected.rawi ||
            (row['ayah_count'] as num?)?.toInt() != expected.ayahCount ||
            row['reference'] != 'hafs-kufi') {
          throw _MappingContractException(
            AyahMappingStatus.mappingVersionMismatch,
            'Mapping edition catalog mismatch for edition_id=$id.',
          );
        }
      }
      _mappingContractVersion =
          'schema:' + metadata['schema_version']! + '|reference:hafs-kufi';
    } finally {
      if (database != null && database.isOpen) await database.close();
    }
  }

  Future<AyahMappingResult> resolveHafsAyahs({
    required String riwayahId,
    required int surahNumber,
    required int ayahNumber,
  }) async {
    final cleanRiwayah = riwayahId.toLowerCase().trim();
    if (surahNumber < 1 ||
        surahNumber > 114 ||
        ayahNumber < 1 ||
        (cleanRiwayah == 'hafs' &&
            ayahNumber > _hafsSurahAyahCounts[surahNumber - 1])) {
      return AyahMappingResult.failure(
        AyahMappingStatus.invalidCoordinates,
        details: 'Invalid source coordinate $surahNumber:$ayahNumber.',
      );
    }
    final editionId = _resolveEditionId(cleanRiwayah);
    if (editionId == null) {
      return AyahMappingResult.failure(
        AyahMappingStatus.unsupportedRiwayah,
        details: 'Unsupported riwayah: $cleanRiwayah',
      );
    }
    if (cleanRiwayah == 'hafs') {
      return AyahMappingResult.exactIdentity(
        hafsAyah: ayahNumber,
        cacheToken: 'hafs-identity-v1',
      );
    }

    try {
      final db = await _getOrOpenDatabase();
      final versionToken =
          _mappingContractVersion ?? 'mapping-contract-v1';

      // The mapping catalog is the source of the accepted source-number range.
      // An absent row inside that range is NoMapping; a number above its bound
      // is an invalid coordinate, not a missing scholarly-content record.
      final sourceBounds = await db.rawQuery(
        'SELECT MAX(ayah) AS max_ayah FROM ayah_hafs_map '
        'WHERE edition_id = ? AND surah = ?',
        [editionId, surahNumber],
      );
      final maxSourceAyah =
          (sourceBounds.first['max_ayah'] as num?)?.toInt();
      if (maxSourceAyah == null || ayahNumber > maxSourceAyah) {
        return AyahMappingResult.failure(
          AyahMappingStatus.invalidCoordinates,
          details: 'Source coordinate $surahNumber:$ayahNumber is outside the edition range.',
        );
      }

      final cacheKey = '$versionToken|$editionId|$surahNumber|$ayahNumber';
      final cached = _mappingCache.remove(cacheKey);
      if (cached != null) {
        _mappingCache[cacheKey] = cached;
        return cached;
      }

      final rows = await db.rawQuery(
        '''
        SELECT hafs_ayah
        FROM ayah_hafs_map
        WHERE edition_id = ? AND surah = ? AND ayah = ?
        ORDER BY hafs_ayah ASC
        ''',
        [editionId, surahNumber, ayahNumber],
      );
      if (rows.isEmpty) {
        final missing = AyahMappingResult.noMapping(cacheToken: versionToken);
        _cacheResult(cacheKey, missing);
        return missing;
      }

      final targets = <int>[];
      final seen = <int>{};
      for (final row in rows) {
        final rawTarget = row['hafs_ayah'];
        if (rawTarget is! num ||
            rawTarget != rawTarget.toInt() ||
            rawTarget.toInt() < 1 ||
            rawTarget.toInt() > _hafsSurahAyahCounts[surahNumber - 1] ||
            !seen.add(rawTarget.toInt())) {
          return AyahMappingResult.failure(
            AyahMappingStatus.invalidMappingData,
            details: 'Invalid or duplicate Hafs target for $surahNumber:$ayahNumber.',
          );
        }
        targets.add(rawTarget.toInt());
      }
      final resolved = AyahMappingResult.mapped(
        hafsAyahs: targets,
        cacheToken: versionToken,
      );
      _cacheResult(cacheKey, resolved);
      return resolved;
    } on _MappingContractException catch (error) {
      return AyahMappingResult.failure(
        error.status,
        details: error.message,
      );
    } catch (error, stackTrace) {
      debugPrint('AyahMappingService lookup failed: $error\n$stackTrace');
      return AyahMappingResult.failure(
        AyahMappingStatus.databaseUnavailable,
        details: error.toString(),
      );
    }
  }


  Future<AyahMappingCoordinatesResult> resolveSourceAyahsFromHafs({
    required String riwayahId, required int surahNumber, required int hafsAyahNumber,
  }) async {
    final clean=riwayahId.toLowerCase().trim();
    if(surahNumber<1||surahNumber>114||hafsAyahNumber<1||hafsAyahNumber>_hafsSurahAyahCounts[surahNumber-1]) {
      return AyahMappingCoordinatesResult.failure(AyahMappingStatus.invalidCoordinates,details:'Invalid Hafs coordinate.');
    }
    final edition=_resolveEditionId(clean);
    if(edition==null) return AyahMappingCoordinatesResult.failure(AyahMappingStatus.unsupportedRiwayah);
    if(clean=='hafs') return AyahMappingCoordinatesResult.resolved(ayahs:[hafsAyahNumber],cacheToken:'hafs-identity-v1',identity:true);
    try {
      final db=await _getOrOpenDatabase();
      final token=_mappingContractVersion??'mapping-contract-v1';
      final rows=await db.rawQuery('SELECT ayah FROM ayah_hafs_map WHERE edition_id=? AND surah=? AND hafs_ayah=? ORDER BY ayah',[edition,surahNumber,hafsAyahNumber]);
      if(rows.isEmpty) return AyahMappingCoordinatesResult.noMapping(cacheToken:token);
      final values=<int>[], seen=<int>{};
      for(final row in rows) {
        final raw=row['ayah'];
        if(raw is! num||raw!=raw.toInt()||raw.toInt()<1||!seen.add(raw.toInt())) {
          return AyahMappingCoordinatesResult.failure(AyahMappingStatus.invalidMappingData,details:'Invalid reverse mapping row.');
        }
        values.add(raw.toInt());
      }
      return AyahMappingCoordinatesResult.resolved(ayahs:values,cacheToken:token);
    } on _MappingContractException catch(e) {
      return AyahMappingCoordinatesResult.failure(e.status,details:e.message);
    } catch(e) {
      return AyahMappingCoordinatesResult.failure(AyahMappingStatus.databaseUnavailable,details:e.toString());
    }
  }

  void _cacheResult(String key, AyahMappingResult result) {
    if (_mappingCache.length >= _maxCacheSize) {
      _mappingCache.remove(_mappingCache.keys.first);
    }
    _mappingCache[key] = result;
  }

  @Deprecated('Use resolveHafsAyahs and inspect AyahMappingResult.status.')
  Future<List<int>> getHafsAyahs({
    required String riwayahId,
    required int surahNumber,
    required int ayahNumber,
  }) async {
    final result = await resolveHafsAyahs(
      riwayahId: riwayahId,
      surahNumber: surahNumber,
      ayahNumber: ayahNumber,
    );
    return result.requireHafsAyahs();
  }

  void clearCache() => _mappingCache.clear();

  Future<void> close() async {
    final database = _db;
    _db = null;
    _mappingContractVersion = null;
    _mappingCache.clear();
    if (database != null && database.isOpen) await database.close();
  }
}
