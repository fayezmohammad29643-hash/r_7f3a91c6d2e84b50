import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:observant/core/database/ayah_mapping_result.dart';
import 'package:observant/core/database/ayah_mapping_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  tearDown(() async {
    await AyahMappingService.instance.close();
  });

  test('loads the bundled mapping database and resolves Warsh offline', () async {
    final asset = await rootBundle.load('assets/data/ayah_mapping.sqlite');
    final bytes = asset.buffer.asUint8List(
      asset.offsetInBytes,
      asset.lengthInBytes,
    );
    final fixtureDirectory =
        await Directory.systemTemp.createTemp('ayah_mapping_fixture_');
    final fixturePath = p.join(fixtureDirectory.path, 'fixture.sqlite');
    await File(fixturePath).writeAsBytes(bytes, flush: true);

    final fixtureDb = await openDatabase(fixturePath, readOnly: true);
    final rows = await fixtureDb.rawQuery(
      'SELECT surah, ayah, hafs_ayah FROM ayah_hafs_map '
      'WHERE edition_id = 2 ORDER BY surah, ayah LIMIT 1',
    );
    await fixtureDb.close();
    expect(rows, isNotEmpty);

    final row = rows.single;
    final result = await AyahMappingService.instance.resolveHafsAyahs(
      riwayahId: 'warsh',
      surahNumber: (row['surah'] as num).toInt(),
      ayahNumber: (row['ayah'] as num).toInt(),
    );

    expect(result.status, AyahMappingStatus.mapped);
    expect(
      result.hafsAyahs,
      contains((row['hafs_ayah'] as num).toInt()),
    );

    final databasesPath = await getDatabasesPath();
    expect(
      await File(p.join(databasesPath, 'ayah_mapping.sqlite')).exists(),
      isTrue,
      reason: 'The service must materialize the bundled database locally.',
    );

    await fixtureDirectory.delete(recursive: true);
  });
}
