import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:observant/features/quran/models/quran_reciter_model.dart';


class ControlledAudioHttpClient extends http.BaseClient {
  final Completer<void> requestStarted = Completer<void>();
  final Completer<void> chunkReceived = Completer<void>();
  final StreamController<List<int>> audioStream =
      StreamController<List<int>>();
  bool _closed = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (!requestStarted.isCompleted) requestStarted.complete();
    if (request.url.path.endsWith('.mp3')) {
      return http.StreamedResponse(
        audioStream.stream.map((chunk) {
          if (!chunkReceived.isCompleted) chunkReceived.complete();
          return chunk;
        }),
        200,
        contentLength: 12004,
      );
    }
    return http.StreamedResponse(const Stream<List<int>>.empty(), 503);
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    if (!audioStream.isClosed) {
      audioStream.close();
    }
  }
}


class MismatchedLengthHttpClient extends http.BaseClient {
  MismatchedLengthHttpClient(this.bytes, this.declaredLength);

  final List<int> bytes;
  final int declaredLength;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    return http.StreamedResponse(
      Stream<List<int>>.value(bytes),
      200,
      contentLength: declaredLength,
    );
  }

  @override
  void close() {}
}

class SilentAudioHttpClient extends http.BaseClient {
  final StreamController<List<int>> _stream =
      StreamController<List<int>>();
  bool _closed = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    return http.StreamedResponse(
      _stream.stream,
      200,
      contentLength: 12004,
    );
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    if (!_stream.isClosed) _stream.close();
  }
}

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
    Future<http.Response> Function(http.BaseRequest request) handler, {
    Duration audioRequestTimeout = const Duration(seconds: 90),
    Duration audioStreamIdleTimeout = const Duration(seconds: 30),
    Duration timingRequestTimeout = const Duration(seconds: 15),
  }) async {
    return QuranRecitersService.forTesting(
      directoryProvider: () async => temporaryDirectory,
      clientFactory: () => MockClient(handler),
      audioRequestTimeout: audioRequestTimeout,
      audioStreamIdleTimeout: audioStreamIdleTimeout,
      timingRequestTimeout: timingRequestTimeout,
    );
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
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
        await service.isLocalTimingAvailable(reciter, 1),
        isFalse,
      );
      final manifest = json.decode(
        await File(await service.getLocalManifestPath(reciter.id)).readAsString(),
      ) as Map<String, dynamic>;
      expect(manifest['schemaVersion'], 1);
      expect(manifest['reciterId'], reciter.id);
      expect(manifest['readId'], reciter.readId);
      expect((manifest['surahs'] as Map)['1']['audio']['sha256'], isNotEmpty);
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

    test('binds timing integrity to the exact reciter and read in the manifest', () async {
      final timingPayload = json.encode([
        {'ayah': 1, 'start_time': 0, 'end_time': 1000},
        {'ayah': 2, 'start_time': 1000, 'end_time': 2000},
      ]);
      final service = await createService((request) async {
        if (request.url.path.endsWith('/001.mp3')) {
          return http.Response.bytes(validMp3Bytes(), 200);
        }
        return http.Response(timingPayload, 200);
      });

      expect(
        await service.downloadSurah(
          reciter: reciter,
          surahNumber: 1,
          onProgress: (_) {},
        ),
        isTrue,
      );
      expect(await service.isLocalTimingAvailable(reciter, 1), isTrue);

      final timingFile = File(await service.getLocalTimingPath(reciter.id, 1));
      await timingFile.writeAsString(json.encode([
        {'ayah': 1, 'start_time': 0, 'end_time': 900},
        {'ayah': 2, 'start_time': 900, 'end_time': 2000},
      ]));
      expect(await service.isLocalTimingAvailable(reciter, 1), isFalse);

      final audioFile = File(await service.getLocalSurahPath(reciter.id, 1));
      final corruptedAudio = await audioFile.readAsBytes();
      corruptedAudio[100] = 0x11;
      await audioFile.writeAsBytes(corruptedAudio);
      expect(await service.isSurahDownloaded(reciter.id, 1), isFalse);
    });

    test('times out a stalled audio request and removes its temporary state', () async {
      final pendingResponse = Completer<http.Response>();
      final service = await createService(
        (request) => pendingResponse.future,
        audioRequestTimeout: const Duration(milliseconds: 10),
      );

      final downloaded = await service.downloadSurah(
        reciter: reciter,
        surahNumber: 1,
        onProgress: (_) {},
      );

      expect(downloaded, isFalse);
      expect(await service.isSurahDownloaded(reciter.id, 1), isFalse);
      expect(service.getSurahProgress(reciter.id, 1), isNull);
      pendingResponse.complete(http.Response.bytes(validMp3Bytes(), 200));
    });

    test('keeps valid audio when the optional timing request times out', () async {
      final pendingTiming = Completer<http.Response>();
      final service = await createService(
        (request) async {
          if (request.url.path.endsWith('/001.mp3')) {
            return http.Response.bytes(validMp3Bytes(), 200);
          }
          return pendingTiming.future;
        },
        timingRequestTimeout: const Duration(milliseconds: 10),
      );

      final downloaded = await service.downloadSurah(
        reciter: reciter,
        surahNumber: 1,
        onProgress: (_) {},
      );

      expect(downloaded, isTrue);
      expect(await service.isSurahDownloaded(reciter.id, 1), isTrue);
      expect(await service.isLocalTimingAvailable(reciter, 1), isFalse);
      pendingTiming.complete(http.Response('[]', 200));
    });

    test('cancels a full download after audio streaming has begun', () async {
      final client = ControlledAudioHttpClient();
      final service = QuranRecitersService.forTesting(
        directoryProvider: () async => temporaryDirectory,
        clientFactory: () => client,
      );
      final download = service.downloadFullQuran(
        reciter: reciter,
        onProgress: (_, __, ___) {},
      );
      await client.requestStarted.future.timeout(const Duration(seconds: 2));
      client.audioStream.add(validMp3Bytes());
      await client.chunkReceived.future.timeout(const Duration(seconds: 2));

      service.cancelFullQuranDownload(reciter.id);
      expect(await download, isFalse);
      expect(await service.isSurahDownloaded(reciter.id, 1), isFalse);
    });

    test('rejects a truncated response whose final bytes differ from Content-Length', () async {
      final client = MismatchedLengthHttpClient(validMp3Bytes(), 13000);
      final service = QuranRecitersService.forTesting(
        directoryProvider: () async => temporaryDirectory,
        clientFactory: () => client,
      );

      expect(
        await service.downloadSurah(
          reciter: reciter,
          surahNumber: 1,
          onProgress: (_) {},
        ),
        isFalse,
      );
      expect(await service.isSurahDownloaded(reciter.id, 1), isFalse);
    });

    test('times out an audio stream that stops producing bytes', () async {
      final client = SilentAudioHttpClient();
      final service = QuranRecitersService.forTesting(
        directoryProvider: () async => temporaryDirectory,
        clientFactory: () => client,
        audioStreamIdleTimeout: const Duration(milliseconds: 10),
      );

      expect(
        await service.downloadSurah(
          reciter: reciter,
          surahNumber: 1,
          onProgress: (_) {},
        ),
        isFalse,
      );
      expect(await service.isSurahDownloaded(reciter.id, 1), isFalse);
      expect(service.getSurahProgress(reciter.id, 1), isNull);
    });


  group('QuranReciter localized names', () {
    test('every curated reader has an English display name', () {
      final reciters = [
        ...QuranReciter.hafsReciters,
        ...QuranReciter.qalounReciters,
        ...QuranReciter.warshReciters,
        ...QuranReciter.douriReciters,
      ];
      final arabicCharacters = RegExp(r'[\u0600-\u06FF]');
      for (final reciter in reciters) {
        expect(
          reciter.localizedName(isArabic: false),
          isNot(matches(arabicCharacters)),
          reason: 'Missing English label for ${reciter.cleanName}.',
        );
        expect(reciter.localizedName(isArabic: true), reciter.cleanName);
      }
    });
  });

  group('QuranRecitersService pause and resume', () {
    test('pauses and resumes a single surah download', () async {
      final firstClient = ControlledAudioHttpClient();
      var clientFactoryCalls = 0;
      String? resumedRange;
      final service = QuranRecitersService.forTesting(
        directoryProvider: () async => temporaryDirectory,
        clientFactory: () {
          clientFactoryCalls++;
          if (clientFactoryCalls == 1) return firstClient;
          return MockClient((request) async {
            if (request.url.path.endsWith('.mp3')) {
              resumedRange = request.headers['range'];
              final offset = resumedRange == null
                  ? 0
                  : int.parse(resumedRange!.replaceFirst('bytes=', '').replaceAll('-', ''));
              final bytes = validMp3Bytes();
              return offset > 0
                  ? http.Response.bytes(
                      bytes.skip(offset).toList(),
                      206,
                      headers: {
                        'content-range':
                            'bytes $offset-${bytes.length - 1}/${bytes.length}',
                      },
                    )
                  : http.Response.bytes(bytes, 200);
            }
            return http.Response('timing unavailable', 503);
          });
        },
      );

      final download = service.downloadSurah(
        reciter: reciter,
        surahNumber: 1,
        onProgress: (_) {},
      );
      await firstClient.requestStarted.future.timeout(
        const Duration(seconds: 2),
      );
      firstClient.audioStream.add(validMp3Bytes().take(5000).toList());
      await firstClient.chunkReceived.future.timeout(
        const Duration(seconds: 2),
      );

      expect(
        service.pauseSurahDownload(reciterId: reciter.id, surahNumber: 1),
        isTrue,
      );
      expect(await download, isFalse);
      expect(service.isSurahPaused(reciter.id, 1), isTrue);
      expect(service.getSurahProgress(reciter.id, 1), isNotNull);

      expect(
        await service.resumeSurahDownload(
          reciter: reciter,
          surahNumber: 1,
          onProgress: (_) {},
        ),
        isTrue,
      );
      expect(resumedRange, 'bytes=5000-');
      expect(service.isSurahPaused(reciter.id, 1), isFalse);
      expect(service.getSurahProgress(reciter.id, 1), isNull);
      expect(await service.isSurahDownloaded(reciter.id, 1), isTrue);
    });

    test('pauses and resumes full Quran without regressing progress', () async {
      final firstClient = ControlledAudioHttpClient();
      var clientFactoryCalls = 0;
      final resumedRanges = <String>[];
      MockClient successfulClient() => MockClient((request) async {
            if (request.url.path.endsWith('.mp3')) {
              final range = request.headers['range'];
              if (range != null) {
                resumedRanges.add(range);
                final offset = int.parse(
                  range.replaceFirst('bytes=', '').replaceAll('-', ''),
                );
                final bytes = validMp3Bytes();
                return http.Response.bytes(
                  bytes.skip(offset).toList(),
                  206,
                  headers: {
                    'content-range':
                        'bytes $offset-${bytes.length - 1}/${bytes.length}',
                  },
                );
              }
              return http.Response.bytes(validMp3Bytes(), 200);
            }
            return http.Response('timing unavailable', 503);
          });

      final service = QuranRecitersService.forTesting(
        directoryProvider: () async => temporaryDirectory,
        clientFactory: () {
          clientFactoryCalls++;
          if (clientFactoryCalls == 3) return firstClient;
          return successfulClient();
        },
      );

      // Seed two already-validated files so resuming must skip checkpoints
      // that are earlier than the saved progress.
      expect(
        await service.downloadSurah(
          reciter: reciter,
          surahNumber: 1,
          onProgress: (_) {},
        ),
        isTrue,
      );
      expect(
        await service.downloadSurah(
          reciter: reciter,
          surahNumber: 2,
          onProgress: (_) {},
        ),
        isTrue,
      );

      final progressValues = <double>[];
      final download = service.downloadFullQuran(
        reciter: reciter,
        onProgress: (progress, _, __) => progressValues.add(progress),
      );
      await firstClient.requestStarted.future.timeout(
        const Duration(seconds: 2),
      );
      firstClient.audioStream.add(validMp3Bytes().take(5000).toList());
      await firstClient.chunkReceived.future.timeout(
        const Duration(seconds: 2),
      );

      expect(service.pauseFullQuranDownload(reciter.id), isTrue);
      expect(await download, isFalse);
      expect(service.isFullQuranPaused(reciter.id), isTrue);
      final savedProgress = service.getFullQuranProgress(reciter.id);
      expect(savedProgress, isNotNull);
      expect(savedProgress, closeTo(2 / 114, 0.000001));

      expect(
        await service.resumeFullQuranDownload(
          reciter: reciter,
          onProgress: (progress, _, __) => progressValues.add(progress),
        ),
        isTrue,
      );
      expect(resumedRanges, contains('bytes=5000-'));
      expect(service.isFullQuranPaused(reciter.id), isFalse);
      expect(service.getFullQuranProgress(reciter.id), isNull);
      expect(await service.isFullQuranDownloaded(reciter.id), isTrue);
      expect(await service.getDownloadedSurahsCount(reciter.id), 114);

      for (var index = 1; index < progressValues.length; index++) {
        expect(
          progressValues[index],
          greaterThanOrEqualTo(progressValues[index - 1]),
          reason: 'Full-Quran progress must not regress after resume.',
        );
      }
      expect(progressValues.last, 1.0);
    });
  });

}
