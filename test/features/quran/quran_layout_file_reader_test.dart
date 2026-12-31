import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/quran/services/quran_layout_file_reader.dart';

void main() {
  group('QuranLayoutFileReader', () {
    late Directory temporaryDirectory;

    setUp(() async {
      temporaryDirectory =
          await Directory.systemTemp.createTemp('quran-layout-reader-');
    });

    tearDown(() async {
      if (await temporaryDirectory.exists()) {
        await temporaryDirectory.delete(recursive: true);
      }
    });

    test('returns contents for an existing cached layout', () async {
      final file = File('${temporaryDirectory.path}/page_001.json');
      await file.writeAsString('{"page":1}');

      expect(await QuranLayoutFileReader.readIfPresent(file), '{"page":1}');
    });

    test('returns null for a missing cached layout without throwing', () async {
      final file = File('${temporaryDirectory.path}/missing.json');

      expect(await QuranLayoutFileReader.readIfPresent(file), isNull);
    });

    test('does not create a missing cache file while checking it', () async {
      final file = File('${temporaryDirectory.path}/missing.json');

      await QuranLayoutFileReader.readIfPresent(file);

      expect(await file.exists(), isFalse);
    });
  });
}
