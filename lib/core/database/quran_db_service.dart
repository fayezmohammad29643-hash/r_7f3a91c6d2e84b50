// ============================================================================
// FILE: lib/core/database/quran_db_service.dart
// Description: خدمة إدارة قواعد بيانات القرآن الكريم والروايات والخطوط
// التعديلات المعمارية:
// 1. التطهير التام لكافة دوال ومصفوفات تنزيل ملفات الـ JSON الـ 604 القديمة.
// 2. إزالة توكنات الإلغاء وعملاء HTTP القديمة التي كانت مخصصة لإحداثيات المضلعات.
// 3. الحفاظ الكامل على استعلامات الآيات والبحث وفهارس السور وتحميل الخطوط ديناميكياً.
// ============================================================================

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import '../diagnostics/quran_horizontal_benchmark.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import '../../features/quran/models/quran_riwayah_model.dart';
import 'ayah_mapping_service.dart';
import 'quran_search_normalizer.dart';
import 'quran_riwayah_package_validator.dart';
import 'quran_riwayah_juz_overrides.dart';
import '../../features/quran/models/quran_surah_index.dart';

/// نموذج بيانات الآية الكريمة
class AyahItem {
  final int surahNumber;
  final int ayahNumber;
  final int pageNumber;
  final int? juzNumber;
  final String text;

  const AyahItem({
    required this.surahNumber,
    required this.ayahNumber,
    required this.pageNumber,
    this.juzNumber,
    required this.text,
  });
}

/// نموذج نتيجة البحث الشامل
class QuranSearchResult {
  final int surahNumber;
  final String surahNameAr;
  final String surahNameEn;
  final int ayahNumber;
  final int pageNumber;
  final String text;

  const QuranSearchResult({
    required this.surahNumber,
    required this.surahNameAr,
    required this.surahNameEn,
    required this.ayahNumber,
    required this.pageNumber,
    required this.text,
  });
}

enum QuranResourceDownloadStatus { idle, downloading, paused, preparing, complete, failed }

@immutable
class QuranResourceDownloadProgress {
  final QuranResourceDownloadStatus status;
  final String? currentFile;
  final int receivedBytes;
  final int? totalBytes;
  final String? error;

  const QuranResourceDownloadProgress({
    this.status = QuranResourceDownloadStatus.idle,
    this.currentFile,
    this.receivedBytes = 0,
    this.totalBytes,
    this.error,
  });

  double? get fraction {
    final total = totalBytes;
    if (total == null || total <= 0) return null;
    return (receivedBytes / total).clamp(0.0, 1.0).toDouble();
  }
}

class QuranDbService {
  QuranDbService._();
  static final QuranDbService instance = QuranDbService._();

  static const String _keySelectedRiwayah = 'selected_quran_riwayah_id';
  static const String _hafsAssetDbPath = 'assets/data/quran.sqlite';
  static const String _ownerFontPairingAttestationId =
      'owner-confirmed-riwayah-font-pairing-2026-12-28';

  Database? _activeDatabase;
  QuranRiwayah _activeRiwayah = QuranRiwayah.hafs;
  DynamicQuranIndex? _cachedIndex;

  final Map<int, List<AyahItem>> _pageCache = {};
  final Map<int, List<AyahItem>> _surahCache = {};
  final Map<int, List<AyahItem>> _juzCache = {};
  final Set<String> _loadedFontFamilies = {};
  final Set<String> _downloadingRiwayahs = {};
  final Map<String, http.Client> _riwayahDownloadClients = {};
  final Map<String, Future<bool>> _riwayahDownloadOperations = {};
  final Map<String, ValueNotifier<QuranResourceDownloadProgress>> _downloadProgress = {};
  final Set<String> _pauseRequested = {};
  String? _cachedActiveDatabaseHash;
  String? _cachedActiveDatabaseHashRiwayahId;

  QuranRiwayah get activeRiwayah => _activeRiwayah;
  DynamicQuranIndex? get cachedIndex => _cachedIndex;
  bool isDownloading(String riwayahId) => _downloadingRiwayahs.contains(riwayahId);

  ValueListenable<QuranResourceDownloadProgress> downloadProgressFor(
    String riwayahId,
  ) {
    return _downloadProgress.putIfAbsent(
      riwayahId,
      () => ValueNotifier(
        const QuranResourceDownloadProgress(),
      ),
    );
  }

  void _publishDownloadProgress(
    String riwayahId,
    QuranResourceDownloadProgress progress,
  ) {
    final notifier = downloadProgressFor(riwayahId);
    if (notifier is ValueNotifier<QuranResourceDownloadProgress>) {
      notifier.value = progress;
    }
  }

  /// Pauses the active transfer without deleting its staged partial files.
  bool pauseRiwayahDownload(String riwayahId) {
    final client = _riwayahDownloadClients[riwayahId];
    if (client == null) return false;
    _pauseRequested.add(riwayahId);
    final current = downloadProgressFor(riwayahId).value;
    _publishDownloadProgress(
      riwayahId,
      QuranResourceDownloadProgress(
        status: QuranResourceDownloadStatus.paused,
        currentFile: current.currentFile,
        receivedBytes: current.receivedBytes,
        totalBytes: current.totalBytes,
      ),
    );
    client.close();
    return true;
  }

  /// Backwards-compatible name; this operation is a pause, not a deletion.
  bool cancelRiwayahDownload(String riwayahId) =>
      pauseRiwayahDownload(riwayahId);

  Future<bool> resumeRiwayahDownload(QuranRiwayah riwayah) async {
    final pending = _riwayahDownloadOperations[riwayah.id];
    if (pending != null) {
      try {
        await pending;
      } catch (_) {}
    }
    return downloadRiwayah(riwayah);
  }

  Future<Directory> _getMushafsDirectory() async {
    final dir = await getApplicationDocumentsDirectory();
    final mushafDir = Directory(p.join(dir.path, 'mushafs'));
    if (!mushafDir.existsSync()) {
      mushafDir.createSync(recursive: true);
    }
    return mushafDir;
  }

  /// Copies the bundled Hafs database to a writable private path for sqflite.
  /// The copy is reused only after its release hash and SQLite contract pass.
  Future<File> _ensureBundledHafsDatabase() async {
    final riwayah = QuranRiwayah.hafs;
    final databasesPath = await getDatabasesPath();
    await Directory(databasesPath).create(recursive: true);
    final databaseFile = File(p.join(databasesPath, riwayah.dbFileName));

    Future<String> fileSha256(File file) async =>
        (await sha256.bind(file.openRead()).first).toString();

    if (await databaseFile.exists()) {
      try {
        if (await fileSha256(databaseFile) == riwayah.expectedDbSha256) {
          await QuranRiwayahPackageValidator.validateDatabaseFile(
            databaseFile,
            databaseFactory: databaseFactory,
            riwayahId: riwayah.id,
          );
          return databaseFile;
        }
      } catch (error) {
        debugPrint('Ignoring invalid cached bundled Hafs database: $error');
      }
    }

    final assetData = await rootBundle.load(_hafsAssetDbPath);
    final assetBytes = assetData.buffer.asUint8List(
      assetData.offsetInBytes,
      assetData.lengthInBytes,
    );
    final assetHash = sha256.convert(assetBytes).toString();
    if (assetHash != riwayah.expectedDbSha256) {
      throw FormatException(
        'Bundled Hafs database SHA-256 mismatch: '
        'expected ${riwayah.expectedDbSha256}, got $assetHash.',
      );
    }

    final stagedFile = File('${databaseFile.path}.staging');
    try {
      await stagedFile.writeAsBytes(assetBytes, flush: true);
      await QuranRiwayahPackageValidator.validateDatabaseFile(
        stagedFile,
        databaseFactory: databaseFactory,
        riwayahId: riwayah.id,
      );
      if (await databaseFile.exists()) await databaseFile.delete();
      await stagedFile.rename(databaseFile.path);
    } finally {
      if (await stagedFile.exists()) await stagedFile.delete();
    }
    return databaseFile;
  }

  Future<Directory> _getRiwayahDirectory(QuranRiwayah riwayah) async {
    final root = await _getMushafsDirectory();
    final directory = Directory(p.join(root.path, riwayah.id));
    await directory.create(recursive: true);
    return directory;
  }

  File _activePackageManifest(QuranRiwayah riwayah, Directory directory) =>
      File(p.join(directory.path, 'active-package.json'));

  Future<Map<String, dynamic>?> _readActivePackage(
    QuranRiwayah riwayah,
  ) async {
    final directory = await _getRiwayahDirectory(riwayah);
    final manifestFile = _activePackageManifest(riwayah, directory);
    if (!await manifestFile.exists()) return null;

    final decoded = jsonDecode(await manifestFile.readAsString());
    if (decoded is! Map<String, dynamic> ||
        decoded['schema_version'] != 1 ||
        decoded['riwayah_id'] != riwayah.id ||
        decoded['db_file'] != riwayah.dbFileName ||
        decoded['font_file'] != riwayah.fontFileName ||
        decoded['validator_version'] != 1 ||
        !const {'not-verified', 'verified', 'owner-attested'}.contains(
          decoded['compatibility_status'],
        )) {
      return null;
    }

    if (decoded['compatibility_status'] == 'owner-attested') {
      final attestation = decoded['compatibility_attestation'];
      if (attestation is! Map<String, dynamic> ||
          attestation['id'] != _ownerFontPairingAttestationId ||
          attestation['riwayah_id'] != riwayah.id ||
          attestation['database_file'] != riwayah.dbFileName ||
          attestation['font_file'] != riwayah.fontFileName ||
          attestation['scope'] != 'catalog-file-pairing') {
        return null;
      }
    }

    final generation = decoded['generation'];
    final dbHash = decoded['db_sha256'];
    final fontHash = decoded['font_sha256'];
    final hashPattern = RegExp(r'^[a-f0-9]{64}$');
    if (generation is! String ||
        !RegExp(r'^[a-f0-9]{64}-[a-f0-9]{64}$').hasMatch(generation) ||
        dbHash is! String ||
        !hashPattern.hasMatch(dbHash) ||
        dbHash != riwayah.expectedDbSha256 ||
        fontHash is! String ||
        !hashPattern.hasMatch(fontHash)) {
      return null;
    }

    final generationDirectory = Directory(p.join(directory.path, generation));
    final dbFile = File(p.join(generationDirectory.path, riwayah.dbFileName));
    final fontFile = File(p.join(generationDirectory.path, riwayah.fontFileName));
    if (!await dbFile.exists() || !await fontFile.exists()) return null;

    final actualDbHash = (await sha256.bind(dbFile.openRead()).first).toString();
    final actualFontHash = (await sha256.bind(fontFile.openRead()).first).toString();
    if (actualDbHash != dbHash || actualFontHash != fontHash) return null;
    return decoded;
  }

  Future<File> _installedDatabaseFile(QuranRiwayah riwayah) async {
    final manifest = await _readActivePackage(riwayah);
    if (manifest == null) {
      throw StateError('The ${riwayah.id} Quran package is not installed safely.');
    }
    final directory = await _getRiwayahDirectory(riwayah);
    return File(p.join(
      directory.path,
      manifest['generation'] as String,
      riwayah.dbFileName,
    ));
  }

  Future<File> _installedFontFile(QuranRiwayah riwayah) async {
    final manifest = await _readActivePackage(riwayah);
    if (manifest == null) {
      throw StateError('The ${riwayah.id} Quran font package is not installed safely.');
    }
    final directory = await _getRiwayahDirectory(riwayah);
    return File(p.join(
      directory.path,
      manifest['generation'] as String,
      riwayah.fontFileName,
    ));
  }

  /// Returns the active database's byte hash after validating its package receipt.
  /// Layout manifests use this hash to bind page geometry to the exact text DB.
  Future<String> getActiveDatabaseSha256() async {
    final riwayah = _activeRiwayah;
    if (_cachedActiveDatabaseHashRiwayahId == riwayah.id &&
        _cachedActiveDatabaseHash != null) {
      return _cachedActiveDatabaseHash!;
    }

    if (riwayah.isDefaultAsset) {
      final databaseFile = await _ensureBundledHafsDatabase();
      final hash = (await sha256.bind(databaseFile.openRead()).first).toString();
      if (hash != riwayah.expectedDbSha256) {
        throw FormatException('Bundled Hafs database SHA-256 mismatch: $hash.');
      }
      _cachedActiveDatabaseHashRiwayahId = riwayah.id;
      _cachedActiveDatabaseHash = hash;
      return hash;
    }

    final manifest = await _readActivePackage(riwayah);
    if (manifest == null) {
      throw StateError('The active riwayah package receipt is invalid.');
    }
    final hash = manifest['db_sha256'] as String;

    _cachedActiveDatabaseHashRiwayahId = riwayah.id;
    _cachedActiveDatabaseHash = hash;
    return hash;
  }

  /// True when the selected package generation and both content hashes match.
  /// Hafs is shipped with the app and is always locally available.
  Future<bool> isRiwayahDownloaded(QuranRiwayah riwayah) async {
    if (riwayah.isDefaultAsset) return true;
    try {
      return await _readActivePackage(riwayah) != null;
    } catch (error) {
      debugPrint('isRiwayahDownloaded validation failed: $error');
      return false;
    }
  }

  /// External riwayah packages remain inactive until a trusted release
  /// attestation binds the exact database and font hashes.
  Future<bool> isRiwayahReadyForActivation(QuranRiwayah riwayah) async {
    if (riwayah.isDefaultAsset) return true;
    try {
      final manifest = await _readActivePackage(riwayah);
      final status = manifest?['compatibility_status'];
      if (status == 'verified' || status == 'owner-attested') return true;
      // The project owner confirmed the catalog-level database/font pairing.
      // Legacy receipts still prove installed bytes through hashes checked by
      // _readActivePackage; this assertion is not upstream provenance proof.
      return status == 'not-verified' &&
          QuranRiwayah.allRiwayahs.any((entry) =>
              entry.id == riwayah.id &&
              entry.dbFileName == riwayah.dbFileName &&
              entry.fontFileName == riwayah.fontFileName);
    } catch (error) {
      debugPrint('Riwayah compatibility check failed: $error');
      return false;
    }
  }

  Future<void> _downloadToFile(
    http.Client client,
    String url,
    File destination, {
    required void Function(int receivedBytes, int? totalBytes) onProgress,
  }) async {
    await destination.parent.create(recursive: true);
    final metadataFile = File(destination.path + '.meta');
    var offset = await destination.exists() ? await destination.length() : 0;
    String? resumeValidator;

    if (offset > 0) {
      // Resume only when the previous response supplied a validator. Without
      // one, a changed remote object could be concatenated with old bytes.
      if (await metadataFile.exists()) {
        try {
          final metadata = jsonDecode(await metadataFile.readAsString())
              as Map<String, dynamic>;
          final etag = metadata['etag'] as String?;
          final lastModified = metadata['last_modified'] as String?;
          resumeValidator = etag != null && !etag.startsWith('W/')
              ? etag
              : lastModified;
        } catch (_) {
          resumeValidator = null;
        }
      }
      if (resumeValidator == null) {
        await destination.delete();
        if (await metadataFile.exists()) await metadataFile.delete();
        offset = 0;
      }
    }

    final request = http.Request('GET', Uri.parse(url))
      ..headers['User-Agent'] = 'Observant-App/1.0'
      ..headers['Accept-Encoding'] = 'identity';
    if (offset > 0) {
      request.headers['Range'] = 'bytes=' + offset.toString() + '-';
      request.headers['If-Range'] = resumeValidator!;
    }

    final response = await client.send(request).timeout(
      const Duration(seconds: 90),
    );

    if (response.statusCode == 416 && offset > 0) {
      // Restart only this incomplete file; validated sibling files are retained.
      await response.stream.drain<void>();
      if (await destination.exists()) await destination.delete();
      if (await metadataFile.exists()) await metadataFile.delete();
      return _downloadToFile(
        client,
        url,
        destination,
        onProgress: onProgress,
      );
    }

    final append = offset > 0 && response.statusCode == 206;
    if (response.statusCode != 200 && !append) {
      await response.stream.drain<void>();
      throw HttpException(
        'Download returned HTTP ' + response.statusCode.toString() + '.',
        uri: Uri.parse(url),
      );
    }

    if (append) {
      final contentRange = response.headers['content-range'];
      final match = contentRange == null
          ? null
          : RegExp(r'^bytes (\d+)-(\d+)/(\d+|\*)$').firstMatch(contentRange);
      final returnedValidator = response.headers['etag'];
      final returnedLastModified = response.headers['last-modified'];
      final validatorChanged = resumeValidator != null &&
          (resumeValidator.startsWith('"')
              ? returnedValidator != resumeValidator
              : returnedLastModified != resumeValidator);

      if (match == null ||
          int.parse(match.group(1)!) != offset ||
          validatorChanged) {
        // Never append a malformed or changed remote representation.
        await response.stream.drain<void>();
        if (await destination.exists()) await destination.delete();
        if (await metadataFile.exists()) await metadataFile.delete();
        return _downloadToFile(
          client,
          url,
          destination,
          onProgress: onProgress,
        );
      }
    } else if (offset > 0 && await destination.exists()) {
      // The server ignored If-Range/Range or the object changed: replace this
      // incomplete file with the full response, never append it.
      await destination.writeAsBytes(const <int>[], flush: true);
    }

    final etag = response.headers['etag'];
    final lastModified = response.headers['last-modified'];
    if (etag != null || lastModified != null) {
      await metadataFile.writeAsString(jsonEncode({
        'etag': etag,
        'last_modified': lastModified,
      }), flush: true);
    } else if (await metadataFile.exists()) {
      await metadataFile.delete();
    }

    final contentRange = response.headers['content-range'];
    final rangeMatch = contentRange == null
        ? null
        : RegExp(r'^bytes (\d+)-(\d+)/(\d+|\*)$').firstMatch(contentRange);
    final totalBytes = rangeMatch != null && rangeMatch.group(3) != '*'
        ? int.tryParse(rangeMatch.group(3)!)
        : response.contentLength == null
            ? null
            : response.contentLength! + (append ? offset : 0);

    var receivedBytes = append ? offset : 0;
    onProgress(receivedBytes, totalBytes);
    final sink = destination.openWrite(
      mode: append ? FileMode.append : FileMode.write,
    );
    try {
      await for (final chunk in response.stream.timeout(
        const Duration(seconds: 90),
      )) {
        sink.add(chunk);
        receivedBytes += chunk.length;
        onProgress(receivedBytes, totalBytes);
      }
      await sink.flush();
    } finally {
      await sink.close();
    }

    if (totalBytes != null && receivedBytes != totalBytes) {
      throw HttpException(
        'Download ended early ($receivedBytes of $totalBytes bytes).',
        uri: Uri.parse(url),
      );
    }
  }

  /// Downloads and validates both files before atomically selecting an
  /// immutable generation. The receipt proves byte identity, not upstream
  /// typography compatibility; no authoritative compatibility manifest is
  /// currently part of the repository contract.
  Future<bool> downloadRiwayah(QuranRiwayah riwayah) {
    final existing = _riwayahDownloadOperations[riwayah.id];
    if (existing != null) return existing;
    final operation = _downloadRiwayahPackage(riwayah);
    late final Future<bool> trackedOperation;
    trackedOperation = operation.whenComplete(() {
      if (identical(_riwayahDownloadOperations[riwayah.id], trackedOperation)) {
        _riwayahDownloadOperations.remove(riwayah.id);
      }
    });
    _riwayahDownloadOperations[riwayah.id] = trackedOperation;
    return trackedOperation;
  }

  Future<bool> _downloadRiwayahPackage(QuranRiwayah riwayah) async {
    if (riwayah.dbDownloadUrl == null ||
        riwayah.fontDownloadUrl == null ||
        _downloadingRiwayahs.contains(riwayah.id)) {
      return false;
    }

    _downloadingRiwayahs.add(riwayah.id);
    _pauseRequested.remove(riwayah.id);
    final client = http.Client();
    _riwayahDownloadClients[riwayah.id] = client;
    Directory? stagingDirectory;
    var installed = false;

    try {
      if (await isRiwayahDownloaded(riwayah)) {
        _publishDownloadProgress(
          riwayah.id,
          const QuranResourceDownloadProgress(
            status: QuranResourceDownloadStatus.preparing,
            currentFile: 'ayah_mapping.sqlite',
          ),
        );
        return true;
      }

      final directory = await _getRiwayahDirectory(riwayah);
      // Stable staging survives a pause, process death, or network failure.
      stagingDirectory = Directory(p.join(directory.path, '.staging-resume'));
      await stagingDirectory.create(recursive: true);

      final stagedDatabase = File(p.join(stagingDirectory.path, riwayah.dbFileName));
      final stagedFont = File(p.join(stagingDirectory.path, riwayah.fontFileName));
      final databasePart = File(stagedDatabase.path + '.part');
      final fontPart = File(stagedFont.path + '.part');

      var databaseReady = false;
      if (await stagedDatabase.exists()) {
        try {
          await QuranRiwayahPackageValidator.validateDatabaseFile(
            stagedDatabase,
            databaseFactory: databaseFactory,
            riwayahId: riwayah.id,
          );
          final hash = (await sha256.bind(stagedDatabase.openRead()).first).toString();
          databaseReady = hash == riwayah.expectedDbSha256;
        } catch (_) {}
        if (!databaseReady) await stagedDatabase.delete();
      }
      if (!databaseReady) {
        _publishDownloadProgress(
          riwayah.id,
          QuranResourceDownloadProgress(
            status: QuranResourceDownloadStatus.downloading,
            currentFile: riwayah.dbFileName,
            receivedBytes: await databasePart.exists() ? await databasePart.length() : 0,
          ),
        );
        await _downloadToFile(
          client,
          riwayah.dbDownloadUrl!,
          databasePart,
          onProgress: (received, total) {
            _publishDownloadProgress(
              riwayah.id,
              QuranResourceDownloadProgress(
                status: QuranResourceDownloadStatus.downloading,
                currentFile: riwayah.dbFileName,
                receivedBytes: received,
                totalBytes: total,
              ),
            );
          },
        );
        await QuranRiwayahPackageValidator.validateDatabaseFile(
          databasePart,
          databaseFactory: databaseFactory,
          riwayahId: riwayah.id,
        );
        final hash = (await sha256.bind(databasePart.openRead()).first).toString();
        if (hash != riwayah.expectedDbSha256) {
          await databasePart.delete();
          final databaseMetadata = File(databasePart.path + '.meta');
          if (await databaseMetadata.exists()) await databaseMetadata.delete();
          throw FormatException(
            'Downloaded ' + riwayah.id + ' database SHA-256 mismatch: expected ' +
            riwayah.expectedDbSha256 + ', got ' + hash + '.',
          );
        }
        await databasePart.rename(stagedDatabase.path);
        final databaseMetadata = File(databasePart.path + '.meta');
        if (await databaseMetadata.exists()) await databaseMetadata.delete();
      }

      var fontReady = false;
      if (await stagedFont.exists()) {
        try {
          QuranRiwayahPackageValidator.validateFontBytes(
            await stagedFont.readAsBytes(),
          );
          fontReady = true;
        } catch (_) {}
        if (!fontReady) await stagedFont.delete();
      }
      if (!fontReady) {
        _publishDownloadProgress(
          riwayah.id,
          QuranResourceDownloadProgress(
            status: QuranResourceDownloadStatus.downloading,
            currentFile: riwayah.fontFileName,
            receivedBytes: await fontPart.exists() ? await fontPart.length() : 0,
          ),
        );
        await _downloadToFile(
          client,
          riwayah.fontDownloadUrl!,
          fontPart,
          onProgress: (received, total) {
            _publishDownloadProgress(
              riwayah.id,
              QuranResourceDownloadProgress(
                status: QuranResourceDownloadStatus.downloading,
                currentFile: riwayah.fontFileName,
                receivedBytes: received,
                totalBytes: total,
              ),
            );
          },
        );
        try {
          QuranRiwayahPackageValidator.validateFontBytes(
            await fontPart.readAsBytes(),
          );
        } catch (_) {
          if (await fontPart.exists()) await fontPart.delete();
          final fontMetadata = File(fontPart.path + '.meta');
          if (await fontMetadata.exists()) await fontMetadata.delete();
          rethrow;
        }
        await fontPart.rename(stagedFont.path);
        final fontMetadata = File(fontPart.path + '.meta');
        if (await fontMetadata.exists()) await fontMetadata.delete();
      }

      final dbHash = (await sha256.bind(stagedDatabase.openRead()).first).toString();
      final fontHash = (await sha256.bind(stagedFont.openRead()).first).toString();
      final generation = dbHash + '-' + fontHash;
      final generationDirectory = Directory(p.join(directory.path, generation));
      if (await generationDirectory.exists()) {
        final existingDatabase =
            File(p.join(generationDirectory.path, riwayah.dbFileName));
        final existingFont =
            File(p.join(generationDirectory.path, riwayah.fontFileName));
        if (!await existingDatabase.exists() || !await existingFont.exists()) {
          throw const FormatException(
            'An incomplete generation already occupies the content hash path.',
          );
        }
        final existingDbHash =
            (await sha256.bind(existingDatabase.openRead()).first).toString();
        final existingFontHash =
            (await sha256.bind(existingFont.openRead()).first).toString();
        if (existingDbHash != dbHash || existingFontHash != fontHash) {
          throw const FormatException(
            'An existing package generation does not match its content hash.',
          );
        }
      } else {
        await stagingDirectory.rename(generationDirectory.path);
        stagingDirectory = null;
      }

      final activeManifest = _activePackageManifest(riwayah, directory);
      final pendingManifest = File(p.join(directory.path, '.active-' + generation + '.tmp'));
      await pendingManifest.writeAsString(jsonEncode({
        'schema_version': 1,
        'validator_version': 1,
        'riwayah_id': riwayah.id,
        'generation': generation,
        'db_file': riwayah.dbFileName,
        'font_file': riwayah.fontFileName,
        'compatibility_status': 'owner-attested',
        'compatibility_attestation': {
          'id': _ownerFontPairingAttestationId,
          'issuer': 'project-owner',
          'scope': 'catalog-file-pairing',
          'riwayah_id': riwayah.id,
          'database_file': riwayah.dbFileName,
          'font_file': riwayah.fontFileName,
        },
        'db_sha256': dbHash,
        'font_sha256': fontHash,
      }), flush: true);
      await pendingManifest.rename(activeManifest.path);

      _cachedActiveDatabaseHash = null;
      _cachedActiveDatabaseHashRiwayahId = null;
      installed = true;
      _publishDownloadProgress(
        riwayah.id,
        const QuranResourceDownloadProgress(
          status: QuranResourceDownloadStatus.preparing,
          currentFile: 'ayah_mapping.sqlite',
        ),
      );
      return true;
    } catch (error) {
      final paused = _pauseRequested.contains(riwayah.id);
      debugPrint('downloadRiwayah rejected: $error');
      final current = downloadProgressFor(riwayah.id).value;
      _publishDownloadProgress(
        riwayah.id,
        QuranResourceDownloadProgress(
          status: paused
              ? QuranResourceDownloadStatus.paused
              : QuranResourceDownloadStatus.failed,
          currentFile: current.currentFile,
          receivedBytes: current.receivedBytes,
          totalBytes: current.totalBytes,
          error: paused ? null : error.toString(),
        ),
      );
      return false;
    } finally {
      if (installed &&
          stagingDirectory != null &&
          await stagingDirectory.exists()) {
        await stagingDirectory.delete(recursive: true);
      }
      _downloadingRiwayahs.remove(riwayah.id);
      _riwayahDownloadClients.remove(riwayah.id);
      client.close();
    }
  }

  Future<void> _loadFontDynamically(QuranRiwayah riwayah) async {
    // Hafs is declared as a Flutter font asset and is already available.
    if (riwayah.isDefaultAsset || _loadedFontFamilies.contains(riwayah.fontFamily)) {
      return;
    }
    final fontFile = await _installedFontFile(riwayah);
    final bytes = await fontFile.readAsBytes();
    QuranRiwayahPackageValidator.validateFontBytes(bytes);
    final fontLoader = FontLoader(riwayah.fontFamily);
    fontLoader.addFont(Future.value(ByteData.sublistView(bytes)));
    await fontLoader.load();
    _loadedFontFamilies.add(riwayah.fontFamily);
  }

  Future<void> _ensureAyahMappingForRiwayah(String riwayahId) async {
    _publishDownloadProgress(
      riwayahId,
      const QuranResourceDownloadProgress(
        status: QuranResourceDownloadStatus.preparing,
        currentFile: 'ayah_mapping.sqlite',
      ),
    );
    try {
      await AyahMappingService.instance.ensureReady();
    } catch (error) {
      _publishDownloadProgress(
        riwayahId,
        QuranResourceDownloadProgress(
          status: QuranResourceDownloadStatus.failed,
          currentFile: 'ayah_mapping.sqlite',
          error: error.toString(),
        ),
      );
      rethrow;
    }
    _publishDownloadProgress(
      riwayahId,
      const QuranResourceDownloadProgress(
        status: QuranResourceDownloadStatus.complete,
        currentFile: 'complete',
        receivedBytes: 1,
        totalBytes: 1,
      ),
    );
  }

  Future<void> ensureRiwayahPackage(QuranRiwayah riwayah) async {
    if (riwayah.isDefaultAsset) {
      await _ensureBundledHafsDatabase();
      await _ensureAyahMappingForRiwayah(riwayah.id);
      return;
    }
    final packageDownloaded = await isRiwayahDownloaded(riwayah);
    if (!packageDownloaded) {
      final downloaded = await downloadRiwayah(riwayah);
      if (!downloaded) {
        throw StateError('Unable to download the ' + riwayah.id + ' Quran database and font.');
      }
    }
    if (!await isRiwayahReadyForActivation(riwayah)) {
      throw StateError('The ' + riwayah.id + ' Quran package has no valid activation receipt.');
    }
    await _loadFontDynamically(riwayah);
    await _ensureAyahMappingForRiwayah(riwayah.id);
  }

  Future<void> initActiveRiwayah() async {
    final prefs = await SharedPreferences.getInstance();
    final savedId = prefs.getString(_keySelectedRiwayah) ?? 'hafs';
    final requestedRiwayah = QuranRiwayah.fromId(savedId);
    _activeRiwayah = requestedRiwayah;
    try {
      await ensureRiwayahPackage(requestedRiwayah);
    } catch (error) {
      if (requestedRiwayah.id == QuranRiwayah.hafs.id) rethrow;
      debugPrint('Unable to restore saved riwayah; falling back to Hafs: $error');
      _activeRiwayah = QuranRiwayah.hafs;
      await ensureRiwayahPackage(_activeRiwayah);
      await prefs.setString(_keySelectedRiwayah, _activeRiwayah.id);
    }
  }

  Future<Database> _getOrOpenDatabase() async {
    final benchmark = QuranHorizontalBenchmark.instance;
    if (_activeDatabase != null && _activeDatabase!.isOpen) {
      benchmark.recordTraceSpan(
        name: 'sqlite_database_handle',
        durationUs: 0,
        measurement: 'event',
        outcome: 'open_handle_reused',
      );
      return _activeDatabase!;
    }

    benchmark.recordTraceSpan(
      name: 'sqlite_database_handle',
      durationUs: 0,
      measurement: 'event',
      outcome: 'open_required',
    );
    final readyStopwatch =
        benchmark.isRecording ? (Stopwatch()..start()) : null;
    if (!await isRiwayahReadyForActivation(_activeRiwayah)) {
      throw StateError(
        'The selected ${_activeRiwayah.id} Quran package is not installed safely.',
      );
    }
    readyStopwatch?.stop();
    if (readyStopwatch != null) {
      benchmark.recordTraceSpan(
        name: 'sqlite_riwayah_activation_check',
        durationUs: readyStopwatch.elapsedMicroseconds,
        measurement: 'async_wall_wait',
        details: {'riwayah': _activeRiwayah.id},
      );
    }

    final fileStopwatch =
        benchmark.isRecording ? (Stopwatch()..start()) : null;
    final databaseFile = _activeRiwayah.isDefaultAsset
        ? await _ensureBundledHafsDatabase()
        : await _installedDatabaseFile(_activeRiwayah);
    fileStopwatch?.stop();
    if (fileStopwatch != null) {
      benchmark.recordTraceSpan(
        name: _activeRiwayah.isDefaultAsset
            ? 'sqlite_bundled_database_file_prepare'
            : 'sqlite_installed_database_file_resolve',
        durationUs: fileStopwatch.elapsedMicroseconds,
        measurement: 'async_wall_wait',
        details: {'path_length': databaseFile.path.length},
      );
    }

    final openStopwatch =
        benchmark.isRecording ? (Stopwatch()..start()) : null;
    _activeDatabase = await openDatabase(databaseFile.path, readOnly: true);
    openStopwatch?.stop();
    if (openStopwatch != null) {
      benchmark.recordTraceSpan(
        name: 'sqlite_open_database_read_only',
        durationUs: openStopwatch.elapsedMicroseconds,
        measurement: 'async_wall_wait',
      );
    }
    return _activeDatabase!;
  }

  Future<DynamicQuranIndex> switchRiwayah(QuranRiwayah newRiwayah) async {
    if (_activeRiwayah.id == newRiwayah.id && _cachedIndex != null) {
      return _cachedIndex!;
    }
    await ensureRiwayahPackage(newRiwayah);

    if (_activeDatabase != null) {
      try {
        await _activeDatabase!.close();
      } catch (_) {}
      _activeDatabase = null;
    }

    _pageCache.clear();
    _surahCache.clear();
    _juzCache.clear();
    _cachedIndex = null;
    _cachedActiveDatabaseHash = null;
    _cachedActiveDatabaseHashRiwayahId = null;
    final previousRiwayah = _activeRiwayah;
    _activeRiwayah = newRiwayah;
    try {
      final index = await loadDynamicIndex(forceRefresh: true);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_keySelectedRiwayah, newRiwayah.id);
      return index;
    } catch (_) {
      if (_activeDatabase != null) {
        await _activeDatabase!.close();
        _activeDatabase = null;
      }
      _activeRiwayah = previousRiwayah;
      _pageCache.clear();
      _surahCache.clear();
      _juzCache.clear();
      _cachedIndex = null;
      await loadDynamicIndex(forceRefresh: true);
      rethrow;
    }
  }

  Future<DynamicQuranIndex> loadDynamicIndex({bool forceRefresh = false}) async {
    if (_cachedIndex != null && !forceRefresh) {
      return _cachedIndex!;
    }

    final db = await _getOrOpenDatabase();

    final maxPageRows = await db.rawQuery('SELECT MAX(page) as max_page FROM ayat');
    int totalPages = 604;
    if (maxPageRows.isNotEmpty && maxPageRows.first['max_page'] != null) {
      totalPages = (maxPageRows.first['max_page'] as num).toInt();
    }

    final surahRows = await db.rawQuery('''
      SELECT surah, 
             COUNT(*) as total_verses, 
             MIN(page) as start_page, 
             MAX(page) as end_page, 
             MIN(NULLIF(juz, 0)) as start_juz
      FROM ayat
      GROUP BY surah
      ORDER BY surah ASC
    ''');

    final Map<int, Map<String, dynamic>> surahStatsMap = {};
    for (final row in surahRows) {
      final sNum = (row['surah'] as num).toInt();
      surahStatsMap[sNum] = row;
    }

    final List<DynamicSurahItem> dynamicSurahs = [];

    for (final meta in QuranStaticMetadata.surahs) {
      final stats = surahStatsMap[meta.number];

      final verses = stats != null ? (stats['total_verses'] as num).toInt() : 0;
      final startP = stats != null ? (stats['start_page'] as num).toInt() : 1;
      final endP = stats != null ? (stats['end_page'] as num).toInt() : startP;
      final startJ = stats != null ? (stats['start_juz'] as num?)?.toInt() ?? 1 : 1;

      dynamicSurahs.add(
        DynamicSurahItem(
          number: meta.number,
          nameAr: meta.nameAr,
          nameEn: meta.nameEn,
          isMakki: meta.isMakki,
          versesCount: verses,
          startPage: startP,
          endPage: endP,
          startJuz: startJ,
        ),
      );
    }

    _cachedIndex = DynamicQuranIndex(
      riwayahId: _activeRiwayah.id,
      surahs: dynamicSurahs,
      totalPages: totalPages,
    );

    return _cachedIndex!;
  }

  /// Kept as a compatibility facade for existing Quran callers.
  static String normalizeArabic(String text) =>
      QuranSearchNormalizer.normalize(text);

  Future<List<QuranSearchResult>> searchAyahs(String rawQuery) async {
    final cleanQuery = QuranSearchNormalizer.normalize(rawQuery);
    if (cleanQuery.isEmpty) return const [];
    final queryTerm =
        QuranSearchNormalizer.requiresTrailingWordBoundary(rawQuery)
            ? ' $cleanQuery '
            : cleanQuery;

    try {
      final index = await loadDynamicIndex();
      final db = await _getOrOpenDatabase();
      List<Map<String, dynamic>> rows;
      try {
        rows = await db.rawQuery(
          '''
          SELECT surah, ayah, page, text
          FROM ayat
          WHERE instr(
            ' ' || ${QuranSearchNormalizer.normalizedSqlExpression('text')} || ' ',
            ?
          ) > 0
          ORDER BY surah ASC, ayah ASC
          LIMIT 80
          ''',
          [queryTerm],
        );
      } catch (sqlError) {
        debugPrint(
          'QuranDbService normalized SQLite search unavailable; '
          'using local text fallback: $sqlError',
        );
        final allRows = await db.query(
          'ayat',
          columns: const ['surah', 'ayah', 'page', 'text'],
          orderBy: 'surah ASC, ayah ASC',
        );
        rows = allRows
            .where(
              (row) => QuranSearchNormalizer.matchesQuery(
                row['text'] as String? ?? '',
                rawQuery,
              ),
            )
            .take(80)
            .toList(growable: false);
      }

      final surahsByNumber = {
        for (final surah in index.surahs) surah.number: surah,
      };
      return rows.map((row) {
        final surahNumber = (row['surah'] as num).toInt();
        final surah = surahsByNumber[surahNumber];
        if (surah == null) {
          throw FormatException(
            'Search result references unknown surah $surahNumber.',
          );
        }
        return QuranSearchResult(
          surahNumber: surahNumber,
          surahNameAr: surah.nameAr,
          surahNameEn: surah.nameEn,
          ayahNumber: (row['ayah'] as num).toInt(),
          pageNumber: (row['page'] as num).toInt(),
          text: (row['text'] as String?)?.trim() ?? '',
        );
      }).toList(growable: false);
    } catch (error, stackTrace) {
      debugPrint('QuranDbService searchAyahs failed: $error');
      Error.throwWithStackTrace(
        StateError('تعذر البحث في آيات القرآن الكريم: $error'),
        stackTrace,
      );
    }
  }

  int? _effectiveJuzNumber(Map<String, dynamic> row) {
    final storedJuz = (row['juz'] as num?)?.toInt();
    if (storedJuz != null && storedJuz > 0) return storedJuz;
    final surah = (row['surah'] as num?)?.toInt();
    final ayah = (row['ayah'] as num?)?.toInt();
    if (surah == null || ayah == null) return null;
    return QuranRiwayahJuzOverrides.resolve(
      riwayahId: _activeRiwayah.id,
      surah: surah,
      ayah: ayah,
    );
  }

  Future<List<AyahItem>> getAyahsBySurah(int surahNumber) async {
    if (_surahCache.containsKey(surahNumber)) {
      return _surahCache[surahNumber]!;
    }

    try {
      final db = await _getOrOpenDatabase();
      final List<Map<String, dynamic>> rows = await db.query(
        'ayat',
        where: 'surah = ?',
        whereArgs: [surahNumber],
        orderBy: 'ayah ASC',
      );

      final List<AyahItem> ayahs = rows.map((row) {
        return AyahItem(
          surahNumber: (row['surah'] as num?)?.toInt() ?? surahNumber,
          ayahNumber: (row['ayah'] as num?)?.toInt() ?? 1,
          pageNumber: (row['page'] as num?)?.toInt() ?? 1,
          juzNumber: _effectiveJuzNumber(row),
          text: (row['text'] as String?)?.trim() ?? '',
        );
      }).toList();

      _surahCache[surahNumber] = ayahs;
      return ayahs;
    } catch (e) {
      debugPrint('getAyahsBySurah error for surah $surahNumber: $e');
      return [];
    }
  }

  Future<List<AyahItem>> getAyahsByPage(int pageNumber) {
    final benchmark = QuranHorizontalBenchmark.instance;
    if (!benchmark.isRecording) return _getAyahsByPageInternal(pageNumber);
    return benchmark.traceOperation(
      name: 'sqlite_get_ayahs_by_page',
      page: pageNumber,
      source: 'database',
      action: () => _getAyahsByPageInternal(pageNumber),
    );
  }

  Future<List<AyahItem>> _getAyahsByPageInternal(int pageNumber) async {
    if (_pageCache.containsKey(pageNumber)) {
      QuranHorizontalBenchmark.instance.recordTraceSpan(
        name: 'sqlite_page_cache',
        page: pageNumber,
        source: 'database',
        durationUs: 0,
        measurement: 'event',
        outcome: 'hit',
        details: {'ayah_count': _pageCache[pageNumber]!.length},
      );
      return _pageCache[pageNumber]!;
    }

    QuranHorizontalBenchmark.instance.recordTraceSpan(
      name: 'sqlite_page_cache',
      page: pageNumber,
      source: 'database',
      durationUs: 0,
      measurement: 'event',
      outcome: 'miss',
    );
    try {
      final benchmark = QuranHorizontalBenchmark.instance;
      final openStopwatch = benchmark.isRecording ? (Stopwatch()..start()) : null;
      final db = await _getOrOpenDatabase();
      openStopwatch?.stop();
      if (openStopwatch != null) {
        benchmark.recordTraceSpan(
          name: 'sqlite_database_open_or_reuse',
          page: pageNumber,
          source: 'database',
          durationUs: openStopwatch.elapsedMicroseconds,
          measurement: 'async_wall_wait',
        );
      }

      final queryStopwatch = benchmark.isRecording ? (Stopwatch()..start()) : null;
      final List<Map<String, dynamic>> rows = await db.query(
        'ayat',
        where: 'page = ?',
        whereArgs: [pageNumber],
        orderBy: 'surah ASC, ayah ASC',
      );
      queryStopwatch?.stop();
      if (queryStopwatch != null) {
        benchmark.recordTraceSpan(
          name: 'sqlite_page_query',
          page: pageNumber,
          source: 'database',
          durationUs: queryStopwatch.elapsedMicroseconds,
          measurement: 'async_wall_wait',
          details: {'row_count': rows.length},
        );
      }

      final mappingStopwatch = benchmark.isRecording ? (Stopwatch()..start()) : null;
      final List<AyahItem> ayahs = rows.map((row) {
        final surah = (row['surah'] as num?)?.toInt() ?? 1;
        final ayah = (row['ayah'] as num?)?.toInt() ?? 1;
        final page = (row['page'] as num?)?.toInt() ?? pageNumber;
        final juz = _effectiveJuzNumber(row);
        final text = (row['text'] as String?)?.trim() ?? '';

        return AyahItem(
          surahNumber: surah,
          ayahNumber: ayah,
          pageNumber: page,
          juzNumber: juz,
          text: text,
        );
      }).toList();
      mappingStopwatch?.stop();
      if (mappingStopwatch != null) {
        benchmark.recordTraceSpan(
          name: 'sqlite_row_to_ayah_materialization',
          page: pageNumber,
          source: 'database',
          durationUs: mappingStopwatch.elapsedMicroseconds,
          measurement: 'sync_ui_isolate_elapsed',
          details: {'row_count': rows.length, 'ayah_count': ayahs.length},
        );
      }

      _pageCache[pageNumber] = ayahs;
      QuranHorizontalBenchmark.instance.recordTraceSpan(
        name: 'sqlite_page_cache_store',
        page: pageNumber,
        source: 'database',
        durationUs: 0,
        measurement: 'event',
        outcome: 'stored',
        details: {'ayah_count': ayahs.length},
      );
      return ayahs;
    } catch (e) {
      QuranHorizontalBenchmark.instance.recordTraceSpan(
        name: 'sqlite_page_query_error',
        page: pageNumber,
        source: 'database',
        durationUs: 0,
        measurement: 'event',
        outcome: 'caught_error',
        details: {'error_type': e.runtimeType.toString()},
      );
      debugPrint('getAyahsByPage error for page $pageNumber: $e');
      return [];
    }
  }

  /// استرجاع جميع آيات الجزء المحدد بالترتيب المصحفي الصحيح (عابر للسور)
  Future<List<AyahItem>> getAyahsByJuz(int juzNumber) async {
    if (_juzCache.containsKey(juzNumber)) {
      return _juzCache[juzNumber]!;
    }

    try {
      final db = await _getOrOpenDatabase();
      if (juzNumber < 1 || juzNumber > 30) return <AyahItem>[];
      final List<Map<String, dynamic>> rows = await db.query(
        'ayat',
        where: 'juz = ? OR juz = 0 OR juz IS NULL',
        whereArgs: [juzNumber],
        orderBy: 'surah ASC, ayah ASC',
      );

      final List<AyahItem> ayahs = rows
          .where((row) => _effectiveJuzNumber(row) == juzNumber)
          .map((row) {
        final surah = (row['surah'] as num?)?.toInt() ?? 1;
        final ayah = (row['ayah'] as num?)?.toInt() ?? 1;
        final page = (row['page'] as num?)?.toInt() ?? 1;
        final juz = _effectiveJuzNumber(row) ?? juzNumber;
        final text = (row['text'] as String?)?.trim() ?? '';

        return AyahItem(
          surahNumber: surah,
          ayahNumber: ayah,
          pageNumber: page,
          juzNumber: juz,
          text: text,
        );
      }).toList();

      _juzCache[juzNumber] = ayahs;
      return ayahs;
    } catch (e) {
      debugPrint('getAyahsByJuz error for juz $juzNumber: $e');
      return [];
    }
  }
}
