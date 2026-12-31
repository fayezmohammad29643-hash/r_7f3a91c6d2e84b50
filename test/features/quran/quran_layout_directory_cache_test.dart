import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/quran/services/quran_layout_directory_cache.dart';

void main() {
  group('QuranLayoutDirectoryCache', () {
    test('shares one initialization between concurrent requests', () async {
      final cache = QuranLayoutDirectoryCache();
      final directory = Directory.systemTemp.createTempSync('quran-layout-');
      var createCount = 0;

      Future<Directory> create() async {
        createCount++;
        await Future<void>.delayed(const Duration(milliseconds: 10));
        return directory;
      }

      final results = await Future.wait([
        cache.get('hafs|database-a', create: create),
        cache.get('hafs|database-a', create: create),
        cache.get('hafs|database-a', create: create),
      ]);

      expect(createCount, 1);
      expect(results.every((result) => identical(result, directory)), isTrue);
      expect(cache.inFlightEntryCount, 0);
      expect(cache.resolvedEntryCount, 1);
      directory.deleteSync(recursive: true);
    });

    test('reuses resolved directories without invoking the factory', () async {
      final cache = QuranLayoutDirectoryCache();
      final directory = Directory.systemTemp.createTempSync('quran-layout-');
      var createCount = 0;

      Future<Directory> create() async {
        createCount++;
        return directory;
      }

      await cache.get('hafs|database-a', create: create);
      final second = await cache.get('hafs|database-a', create: create);

      expect(createCount, 1);
      expect(identical(second, directory), isTrue);
      directory.deleteSync(recursive: true);
    });

    test('does not retain failed initialization and allows retry', () async {
      final cache = QuranLayoutDirectoryCache();
      final directory = Directory.systemTemp.createTempSync('quran-layout-');
      var createCount = 0;

      Future<Directory> create() async {
        createCount++;
        if (createCount == 1) throw FileSystemException('temporary failure');
        return directory;
      }

      await expectLater(
        cache.get('hafs|database-a', create: create),
        throwsA(isA<FileSystemException>()),
      );
      expect(cache.inFlightEntryCount, 0);

      final result = await cache.get('hafs|database-a', create: create);
      expect(identical(result, directory), isTrue);
      expect(createCount, 2);
      directory.deleteSync(recursive: true);
    });

    test('bounds resolved entries and evicts least recently used key', () async {
      final cache = QuranLayoutDirectoryCache(maxEntries: 2);
      final directories = <String, Directory>{};
      for (final key in ['a', 'b', 'c']) {
        directories[key] =
            Directory.systemTemp.createTempSync('quran-layout-$key-');
        await cache.get(key, create: () async => directories[key]!);
      }

      // Touch b so a is the least recently used entry.
      await cache.get('b', create: () async => directories['b']!);
      var recreatedA = 0;
      await cache.get('a', create: () async {
        recreatedA++;
        return directories['a']!;
      });

      expect(recreatedA, 1);
      expect(cache.resolvedEntryCount, 2);
      for (final directory in directories.values) {
        directory.deleteSync(recursive: true);
      }
    });
  });
}
