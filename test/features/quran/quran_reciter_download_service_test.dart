import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:observant/features/quran/models/quran_reciter_model.dart';

void main() {
  late Directory temporaryDirectory;

  const reciter = QuranReciter(
    id: 123,
    readId: 123,
    rawName: 'Test reciter',
    cleanName: 'Test reciter',
    rawiName: 'Hafs',
    recitationTypeName: 'Murattal',
    serverUrl: 'https://audio.example.test/reciter',
  );

  List<int> validMp3Bytes() => <int>[
        0xff,
        0xfb,
        0x90,
        0x64,
        ...List<int>.filled(12000, 0),
      ];

  Future<QuranRecitersService> createService(
    Future<http.Response> Function(http.BaseRequest request) handler,
  ) async {
    return QuranRecitersService.forTesting(
      directoryProvider: () async => temporaryDirectory,
      clientFactory: () => MockClient(handler),
    );
  }

  setUp(() async {
    temporaryDirectory = await Directory.systemTemp.createTemp(
      'quran-reciter-download-test-',
    );
  });

  tearDown(() async {
    if (await temporaryDirectory.exists()) {
      await temporaryDirectory.delete(recursive: true);
    }
  });

  group('QuranRecitersService.downloadSurah', () {
    test('publishes a valid MP3 and treats timing metadata as optional', () async {
      final service = await createService((request) async {
        if (request.url.path.endsWith('/001.mp3')) {
          return http.Response.bytes(validMp3Bytes(), 200);
        }
        return http.Response('timing endpoint unavailable', 503);
      });

      final progress = <double>[];
      final downloaded = await service.downloadSurah(
        reciter: reciter,
        surahNumber: 1,
        onProgress: progress.add,
      );

      expect(downloaded, isTrue);
      expect(await service.isSurahDownloaded(reciter.id, 1), isTrue);
      expect(progress.first, 0.0);
      expect(progress.last, 1.0);
      expect(progress, everyElement(inInclusiveRange(0.0, 1.0)));
      expect(
        await File(await service.getLocalTimingPath(reciter.id, 1)).exists(),
        isFalse,
      );
    });

    test('rejects a large HTML error body and preserves the previous MP3', () async {
      final service = await createService((request) async {
        return http.Response(
          List<int>.filled(12001, 0x3c).map(String.fromCharCode).join(),
          200,
        );
      });

      final destination = File(await service.getLocalSurahPath(reciter.id, 1));
      final previousBytes = validMp3Bytes();
      await destination.writeAsBytes(previousBytes);

      final downloaded = await service.downloadSurah(
        reciter: reciter,
        surahNumber: 1,
        onProgress: (_) {},
      );

      expect(downloaded, isFalse);
      expect(await destination.readAsBytes(), previousBytes);
      expect(await service.isSurahDownloaded(reciter.id, 1), isTrue);
      expect(await File('${destination.path}.download.tmp').exists(), isFalse);
    });

    test('rejects non-success HTTP responses without publishing a file', () async {
      final service = await createService((request) async {
        return http.Response('not found', 404);
      });

      final downloaded = await service.downloadSurah(
        reciter: reciter,
        surahNumber: 1,
        onProgress: (_) {},
      );

      expect(downloaded, isFalse);
      expect(await service.isSurahDownloaded(reciter.id, 1), isFalse);
    });

    test('rejects a duplicate in-flight download for the same surah', () async {
      final response = Completer<http.Response>();
      final service = await createService((request) => response.future);

      final first = service.downloadSurah(
        reciter: reciter,
        surahNumber: 1,
        onProgress: (_) {},
      );
      await Future<void>.delayed(Duration.zero);

      final duplicate = await service.downloadSurah(
        reciter: reciter,
        surahNumber: 1,
        onProgress: (_) {},
      );

      expect(duplicate, isFalse);
      response.complete(http.Response.bytes(validMp3Bytes(), 200));
      expect(await first, isTrue);
    });

    test('progress callback failures do not strand the download lock', () async {
      final service = await createService((request) async {
        if (request.url.path.endsWith('/001.mp3')) {
          return http.Response.bytes(validMp3Bytes(), 200);
        }
        return http.Response('unavailable', 503);
      });

      final downloaded = await service.downloadSurah(
        reciter: reciter,
        surahNumber: 1,
        onProgress: (_) => throw StateError('disposed progress listener'),
      );

      expect(downloaded, isTrue);
      expect(await service.isSurahDownloaded(reciter.id, 1), isTrue);
    });
  });
    test('cancels an active full-Quran download and cleans its state', () async {
      final requestStarted = Completer<void>();
      final response = Completer<http.Response>();
      final service = await createService((request) async {
        if (!requestStarted.isCompleted) requestStarted.complete();
        return response.future;
      });

      final download = service.downloadFullQuran(
        reciter: reciter,
        onProgress: (_, __, ___) {},
      );
      await requestStarted.future.timeout(const Duration(seconds: 2));

      service.cancelFullQuranDownload(reciter.id);
      response.complete(http.Response.bytes(validMp3Bytes(), 200));

      expect(await download, isFalse);
      expect(service.getFullQuranProgress(reciter.id), isNull);
      expect(await service.isSurahDownloaded(reciter.id, 1), isFalse);
    });

    test('does not count a large non-MP3 local file as downloaded', () async {
      final service = await createService((request) async {
        return http.Response('unused', 404);
      });
      final destination = File(await service.getLocalSurahPath(reciter.id, 1));
      await destination.writeAsBytes(List<int>.filled(12001, 0x3c));

      expect(await service.isSurahDownloaded(reciter.id, 1), isFalse);
      expect(await service.getDownloadedSurahsCount(reciter.id), 0);
      expect(await service.isFullQuranDownloaded(reciter.id), isFalse);
    });

}
