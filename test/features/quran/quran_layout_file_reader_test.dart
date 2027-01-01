import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:observant/core/diagnostics/quran_horizontal_benchmark.dart';
import 'package:observant/features/quran/services/quran_layout_file_reader.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('QuranLayoutFileReader', () {
    late Directory temporaryDirectory;

    setUp(() async {
      temporaryDirectory =
          await Directory.systemTemp.createTemp('quran-layout-reader-');
    });

    tearDown(() async {
      QuranHorizontalBenchmark.instance.stopWithoutSavingForTest();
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

    test('records open, length, byte read, decode, and exact byte size', () async {
      const contents = '{"page":1,"text":"القرآن"}';
      final file = File('${temporaryDirectory.path}/page_001.json');
      await file.writeAsString(contents);
      final benchmark = QuranHorizontalBenchmark.instance;
      await benchmark.start(deviceModel: 'test-device');

      expect(
        await QuranLayoutFileReader.readIfPresent(
          file,
          pageNumber: 1,
          source: 'foreground',
          requestId: 'layout-request-test',
        ),
        contents,
      );

      final read = benchmark.debugLocalFileReads.single;
      final phases = read['phases'] as Map<String, Object?>;
      expect(read['page'], 1);
      expect(read['request_id'], 'layout-request-test');
      expect(read['file_size_bytes'], utf8.encode(contents).length);
      expect(read['bytes_read'], utf8.encode(contents).length);
      expect(phases.keys, containsAll([
        'file_open', 'file_length', 'file_read_bytes', 'utf8_decode', 'file_close',
      ]));
      expect(read['outcome'], 'success');
    });

    test('does not create a missing cache file while checking it', () async {
      final file = File('${temporaryDirectory.path}/missing.json');
      final benchmark = QuranHorizontalBenchmark.instance;
      await benchmark.start(deviceModel: 'test-device');

      await QuranLayoutFileReader.readIfPresent(
        file,
        pageNumber: 404,
        source: 'foreground',
        requestId: 'missing-page-request',
      );

      expect(await file.exists(), isFalse);
      final read = benchmark.debugLocalFileReads.single;
      expect(read['page'], 404);
      expect(read['outcome'], 'missing_or_unreadable');
      final phases = read['phases'] as Map<String, Object?>;
      final openPhase = phases['file_open'] as Map<String, Object?>;
      expect(openPhase['outcome'], 'error');
      expect(read['file_size_bytes'], isNull);
    });
  });
}
