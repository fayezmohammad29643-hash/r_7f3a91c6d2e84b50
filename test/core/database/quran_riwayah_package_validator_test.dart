import 'dart:io';
import 'dart:typed_data';

import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:observant/core/database/quran_riwayah_package_validator.dart';

void _expect(bool condition, String message) {
  if (!condition) throw StateError(message);
}

Uint8List _fontBytes({bool valid = true, bool duplicateTag = false}) {
  const tags = ['cmap', 'head', 'hhea', 'hmtx', 'maxp', 'name', 'glyf', 'loca'];
  final directoryEnd = 12 + tags.length * 16;
  const tableSize = 64;
  final bytes = Uint8List(directoryEnd + tableSize * tags.length);
  final data = ByteData.sublistView(bytes);
  bytes.setRange(0, 4, valid ? [0, 1, 0, 0] : [1, 2, 3, 4]);
  data.setUint16(4, tags.length, Endian.big);
  var tableOffset = directoryEnd;
  for (var i = 0; i < tags.length; i++) {
    final entry = 12 + i * 16;
    final tag = duplicateTag && i == tags.length - 1 ? tags.first : tags[i];
    bytes.setRange(entry, entry + 4, tag.codeUnits);
    data.setUint32(entry + 8, tableOffset, Endian.big);
    data.setUint32(entry + 12, tableSize, Endian.big);
    if (tag == 'head') {
      data.setUint32(tableOffset + 12, 0x5F0F3CF5, Endian.big);
      data.setUint16(tableOffset + 18, 1000, Endian.big);
      data.setInt16(tableOffset + 50, 0, Endian.big);
    }
    if (tag == 'hhea') data.setUint16(tableOffset + 34, 10, Endian.big);
    if (tag == 'maxp') data.setUint16(tableOffset + 4, 10, Endian.big);
    tableOffset += tableSize;
  }
  return bytes;
}

Future<File> _createDatabase(
  Directory directory, {
  bool duplicateAyah = false,
  bool invalidJuz = false,
  bool missingTextColumn = false,
  int surah = 1,
  int ayah = 1,
  int juz = 1,
}) async {
  final file = File('${directory.path}/quran.sqlite');
  final database = await databaseFactoryFfi.openDatabase(file.path);
  try {
    await database.execute(missingTextColumn
        ? 'CREATE TABLE ayat (surah INTEGER, ayah INTEGER, page INTEGER, juz INTEGER)'
        : 'CREATE TABLE ayat (surah INTEGER, ayah INTEGER, page INTEGER, juz INTEGER, text TEXT)');
    final row = <String, Object>{
      'surah': surah,
      'ayah': ayah,
      'page': 1,
      'juz': invalidJuz ? 31 : juz,
      if (!missingTextColumn) 'text': 'بسم الله',
    };
    await database.insert('ayat', row);
    if (duplicateAyah) await database.insert('ayat', row);
  } finally {
    await database.close();
  }
  return file;
}

Future<void> main() async {
  sqfliteFfiInit();
  final temp = await Directory.systemTemp.createTemp('riwayah-validator-');
  try {
    final validDb = await _createDatabase(temp);
    await QuranRiwayahPackageValidator.validateDatabaseFile(
      validDb,
      databaseFactory: databaseFactoryFfi,
      riwayahId: 'hafs',
    );

    final missingDir = await Directory('${temp.path}/missing').create();
    final missing = await _createDatabase(missingDir, missingTextColumn: true);
    var rejected = false;
    try {
      await QuranRiwayahPackageValidator.validateDatabaseFile(
        missing,
        databaseFactory: databaseFactoryFfi,
        riwayahId: 'hafs',
      );
    } on FormatException {
      rejected = true;
    }
    _expect(rejected, 'Missing required ayat column must be rejected.');

    final duplicateDir = await Directory('${temp.path}/duplicate').create();
    final duplicate = await _createDatabase(duplicateDir, duplicateAyah: true);
    rejected = false;
    try {
      await QuranRiwayahPackageValidator.validateDatabaseFile(
        duplicate,
        databaseFactory: databaseFactoryFfi,
        riwayahId: 'hafs',
      );
    } on FormatException {
      rejected = true;
    }
    _expect(rejected, 'Duplicate ayah coordinates must be rejected.');

    final invalidJuzDir = await Directory('${temp.path}/invalid-juz').create();
    final invalidJuz = await _createDatabase(invalidJuzDir, invalidJuz: true);
    rejected = false;
    try {
      await QuranRiwayahPackageValidator.validateDatabaseFile(
        invalidJuz,
        databaseFactory: databaseFactoryFfi,
        riwayahId: 'warsh',
      );
    } on FormatException {
      rejected = true;
    }
    _expect(rejected, 'Out-of-range juz must be rejected.');

    final sentinelDir = await Directory('${temp.path}/mapped-juz-sentinel').create();
    final sentinelDb = await _createDatabase(
      sentinelDir,
      surah: 5,
      ayah: 121,
      juz: 0,
    );
    await QuranRiwayahPackageValidator.validateDatabaseFile(
      sentinelDb,
      databaseFactory: databaseFactoryFfi,
      riwayahId: 'warsh',
    );

    final unknownSentinelDir = await Directory('${temp.path}/unknown-juz-sentinel').create();
    final unknownSentinelDb = await _createDatabase(
      unknownSentinelDir,
      surah: 1,
      ayah: 1,
      juz: 0,
    );
    rejected = false;
    try {
      await QuranRiwayahPackageValidator.validateDatabaseFile(
        unknownSentinelDb,
        databaseFactory: databaseFactoryFfi,
        riwayahId: 'warsh',
      );
    } on FormatException {
      rejected = true;
    }
    _expect(rejected, 'Unmapped juz=0 source coordinate must be rejected.');

    QuranRiwayahPackageValidator.validateFontBytes(_fontBytes());
    rejected = false;
    try {
      QuranRiwayahPackageValidator.validateFontBytes(_fontBytes(valid: false));
    } on FormatException {
      rejected = true;
    }
    _expect(rejected, 'Invalid SFNT signature must be rejected.');

    rejected = false;
    try {
      QuranRiwayahPackageValidator.validateFontBytes(_fontBytes(duplicateTag: true));
    } on FormatException {
      rejected = true;
    }
    _expect(rejected, 'Duplicate font table tags must be rejected.');
    print('Quran riwayah package validator checks passed.');
  } finally {
    await temp.delete(recursive: true);
  }
}
