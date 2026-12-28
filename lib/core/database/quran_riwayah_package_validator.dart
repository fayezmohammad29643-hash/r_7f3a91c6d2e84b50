import 'dart:io';
import 'dart:typed_data';
import 'package:sqflite_common/sqlite_api.dart';

/// Structural validation for downloaded riwayah text and font files.
///
/// This validates file integrity and the schema consumed by QuranDbService.
/// It does not claim that a font is typographically compatible with a database:
/// that requires authoritative upstream compatibility metadata.
class QuranRiwayahPackageValidator {
  QuranRiwayahPackageValidator._();

  static const _requiredAyahColumns = {
    'surah', 'ayah', 'page', 'juz', 'text',
  };

  static Future<void> validateDatabaseFile(
    File file, {
    required DatabaseFactory databaseFactory,
  }) async {
    if (!await file.exists() || await file.length() == 0) {
      throw const FormatException('Quran SQLite file is missing or empty.');
    }

    Database? database;
    try {
      database = await databaseFactory.openDatabase(
        file.path,
        options: OpenDatabaseOptions(
          readOnly: true,
          singleInstance: false,
        ),
      );
      final integrityRows = await database.rawQuery('PRAGMA integrity_check');
      if (integrityRows.length != 1 ||
          integrityRows.single.values.single.toString().toLowerCase() != 'ok') {
        throw const FormatException('SQLite integrity_check did not return ok.');
      }

      if ((await database.rawQuery('PRAGMA foreign_key_check')).isNotEmpty) {
        throw const FormatException('SQLite foreign_key_check found violations.');
      }

      final tableRows = await database.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table' AND name = ?",
        ['ayat'],
      );
      if (tableRows.length != 1) {
        throw const FormatException('Required SQLite table ayat is missing.');
      }

      final columnRows = await database.rawQuery('PRAGMA table_info(ayat)');
      final columns = columnRows
          .map((row) => row['name'] as String?)
          .whereType<String>()
          .toSet();
      if (!columns.containsAll(_requiredAyahColumns)) {
        throw const FormatException(
          'The ayat table does not satisfy the QuranDbService schema.',
        );
      }

      final aggregateRows = await database.rawQuery('''
        SELECT COUNT(*) AS total,
          SUM(CASE
            WHEN typeof(surah) != 'integer' OR surah NOT BETWEEN 1 AND 114
              OR typeof(ayah) != 'integer' OR ayah < 1
              OR typeof(page) != 'integer' OR page < 1
              OR typeof(juz) != 'integer' OR juz NOT BETWEEN 1 AND 30
              OR typeof(text) != 'text' OR length(trim(text)) = 0
            THEN 1 ELSE 0 END) AS invalid
        FROM ayat
      ''');
      final total = (aggregateRows.single['total'] as num?)?.toInt() ?? 0;
      final invalid = (aggregateRows.single['invalid'] as num?)?.toInt() ?? 0;
      if (total == 0 || invalid != 0) {
        throw FormatException('The ayat table has $total rows and $invalid invalid rows.');
      }

      final duplicateRows = await database.rawQuery('''
        SELECT surah, ayah FROM ayat
        GROUP BY surah, ayah HAVING COUNT(*) > 1 LIMIT 1
      ''');
      if (duplicateRows.isNotEmpty) {
        throw const FormatException('The ayat table contains duplicate coordinates.');
      }
    } on FormatException {
      rethrow;
    } catch (error) {
      throw FormatException('Unable to validate Quran SQLite file: $error');
    } finally {
      await database?.close();
    }
  }

  /// Validates SFNT directory bounds and core shaping tables.
  static void validateFontBytes(List<int> bytes) {
    if (bytes.length < 12) {
      throw const FormatException('Font file is shorter than an SFNT header.');
    }
    final signature = String.fromCharCodes(bytes.take(4));
    const supportedSignatures = {'\x00\x01\x00\x00', 'OTTO', 'true', 'typ1'};
    if (!supportedSignatures.contains(signature)) {
      throw const FormatException('Font file has an unsupported SFNT signature.');
    }

    final data = ByteData.sublistView(Uint8List.fromList(bytes));
    final tableCount = data.getUint16(4, Endian.big);
    final directoryEnd = 12 + tableCount * 16;
    if (tableCount == 0 || directoryEnd > bytes.length) {
      throw const FormatException('Font SFNT table directory is invalid.');
    }

    final tables = <String, (int, int)>{};
    for (var index = 0; index < tableCount; index++) {
      final entry = 12 + index * 16;
      final tag = String.fromCharCodes(bytes.sublist(entry, entry + 4));
      final tableOffset = data.getUint32(entry + 8, Endian.big);
      final tableLength = data.getUint32(entry + 12, Endian.big);
      if (tables.containsKey(tag) ||
          tableOffset < directoryEnd ||
          tableOffset > bytes.length ||
          tableLength > bytes.length - tableOffset) {
        throw FormatException('Font table "$tag" has an invalid directory entry.');
      }
      tables[tag] = (tableOffset, tableLength);
    }

    const required = {'cmap', 'head', 'hhea', 'hmtx', 'maxp', 'name'};
    if (!tables.keys.toSet().containsAll(required) ||
        (!tables.containsKey('glyf') &&
            !tables.containsKey('CFF ') &&
            !tables.containsKey('CFF2'))) {
      throw const FormatException('Font is missing required shaping tables.');
    }
    final head = tables['head']!;
    final maxp = tables['maxp']!;
    if (head.$2 < 54 || maxp.$2 < 6) {
      throw const FormatException('Font head/maxp table is truncated.');
    }
    if (data.getUint16(head.$1 + 18, Endian.big) == 0 ||
        data.getUint16(maxp.$1 + 4, Endian.big) == 0) {
      throw const FormatException('Font metrics are invalid.');
    }
  }
}
