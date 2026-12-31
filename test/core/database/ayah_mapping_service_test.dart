import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:observant/core/database/ayah_mapping_result.dart';
import 'package:observant/core/database/ayah_mapping_service.dart';

Future<Uint8List> _mappingFixtureBytes(String path) async {
  final database = await databaseFactoryFfi.openDatabase(path);
  try {
    await database.execute(
      'CREATE TABLE metadata (key TEXT PRIMARY KEY, value TEXT NOT NULL)',
    );
    await database.execute(
      'CREATE TABLE editions (edition_id INTEGER PRIMARY KEY, edition_key TEXT, rawi TEXT, ayah_count INTEGER, reference TEXT)',
    );
    await database.execute(
      'CREATE TABLE ayah_hafs_map (edition_id INTEGER NOT NULL, surah INTEGER NOT NULL, ayah INTEGER NOT NULL, hafs_ayah INTEGER NOT NULL, PRIMARY KEY (edition_id, surah, ayah, hafs_ayah)) WITHOUT ROWID',
    );
    await database.insert('metadata', {'key': 'schema_version', 'value': '1'});
    const editions = [
      (1, 'hafs-6236', 'hafs', 6236),
      (2, 'warsh-6214', 'warsh', 6214),
      (3, 'qalun-6214', 'qalun', 6214),
      (4, 'douri-6217', 'douri', 6217),
    ];
    for (final edition in editions) {
      await database.insert('editions', {
        'edition_id': edition.$1,
        'edition_key': edition.$2,
        'rawi': edition.$3,
        'ayah_count': edition.$4,
        'reference': 'hafs-kufi',
      });
    }
    await database.insert('ayah_hafs_map', {
      'edition_id': 2,
      'surah': 1,
      'ayah': 1,
      'hafs_ayah': 2,
    });
    await database.insert('ayah_hafs_map', {
      'edition_id': 2,
      'surah': 1,
      'ayah': 2,
      'hafs_ayah': 2,
    });
  } finally {
    await database.close();
  }
  return File(path).readAsBytes();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDirectory;
  late AyahMappingService service;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    tempDirectory = await Directory.systemTemp.createTemp('ayah_mapping_remote_');
  });

  tearDown(() async {
    await service.close();
    await tempDirectory.delete(recursive: true);
  });

  test('downloads Supabase mapping once and resolves Warsh from the cached file', () async {
    final fixturePath = p.join(tempDirectory.path, 'mapping-fixture.sqlite');
    final bytes = await _mappingFixtureBytes(fixturePath);
    final expectedSha = sha256.convert(bytes).toString();
    final downloadUrl = Uri.parse('https://example.test/other/ayah_mapping.sqlite');
    var downloadCount = 0;

    service = AyahMappingService.forTesting(
      client: MockClient((request) async {
        downloadCount++;
        expect(request.url, downloadUrl);
        return http.Response.bytes(bytes, 200);
      }),
      databasesPathProvider: () async => p.join(tempDirectory.path, 'app-db'),
      downloadUrl: downloadUrl,
      expectedSha256: expectedSha,
    );

    await service.ensureReady();
    final result = await service.resolveHafsAyahs(
      riwayahId: 'warsh',
      surahNumber: 1,
      ayahNumber: 1,
    );
    await service.ensureReady();

    expect(result.status, AyahMappingStatus.mapped);
    expect(result.hafsAyahs, [2]);
    expect(downloadCount, 1);
    expect(
      await File(p.join(tempDirectory.path, 'app-db', 'ayah_mapping.sqlite')).exists(),
      isTrue,
    );
  });


  test('reverse lookup returns every source ayah for one Hafs reference', () async {
    final fixturePath = p.join(tempDirectory.path, 'mapping-reverse.sqlite');
    final bytes = await _mappingFixtureBytes(fixturePath);
    final downloadUrl = Uri.parse('https://example.test/other/ayah_mapping.sqlite');
    service = AyahMappingService.forTesting(
      client: MockClient((request) async => http.Response.bytes(bytes, 200)),
      databasesPathProvider: () async => p.join(tempDirectory.path, 'reverse-db'),
      downloadUrl: downloadUrl,
      expectedSha256: sha256.convert(bytes).toString(),
    );

    final result = await service.resolveSourceAyahsFromHafs(
      riwayahId: 'warsh',
      surahNumber: 1,
      hafsAyahNumber: 2,
    );
    expect(result.status, AyahMappingStatus.mapped);
    expect(result.ayahs, [1, 2]);
  });

  test('rejects downloaded mapping with a mismatched SHA before installation', () async {
    final downloadUrl = Uri.parse('https://example.test/other/ayah_mapping.sqlite');
    service = AyahMappingService.forTesting(
      client: MockClient((request) async => http.Response.bytes([1, 2, 3, 4], 200)),
      databasesPathProvider: () async => p.join(tempDirectory.path, 'app-db'),
      downloadUrl: downloadUrl,
      expectedSha256: List.filled(64, '0').join(),
    );

    await expectLater(service.ensureReady(), throwsA(isA<FormatException>()));
    expect(
      await File(p.join(tempDirectory.path, 'app-db', 'ayah_mapping.sqlite')).exists(),
      isFalse,
    );
  });
}
