import 'dart:convert';
import 'dart:io';

import '../../../core/diagnostics/quran_horizontal_benchmark.dart';

/// Reads an optional cached layout without a separate filesystem stat.
/// Each I/O and decoding stage is measured independently during a benchmark.
class QuranLayoutFileReader {
  const QuranLayoutFileReader._();

  static Future<String?> readIfPresent(
    File file, {
    int? pageNumber,
    String source = 'unknown',
    String requestId = 'untracked',
  }) async {
    final benchmark = QuranHorizontalBenchmark.instance;
    final readId = benchmark.beginLocalFileRead(
      page: pageNumber ?? -1, source: source, requestId: requestId,
      fileName: file.uri.pathSegments.isEmpty ? 'unknown' : file.uri.pathSegments.last,
    );
    final fileReadTrace = await benchmark.beginPerfettoSpan(
      name: 'quran.local_file_read', page: pageNumber, source: source, requestId: requestId,
      details: {'read_id': readId ?? 'untracked', 'file_name': file.uri.pathSegments.isEmpty ? 'unknown' : file.uri.pathSegments.last},
    );
    benchmark.markLocalFileReadStarted(readId);
    RandomAccessFile? handle;
    int? fileSizeBytes;
    int? bytesRead;
    int? decodedCharacters;
    var outcome = 'error';
    String? errorType;

    Future<T> measure<T>(String phase, Future<T> Function() action) async {
      final phaseTrace = await benchmark.beginPerfettoSpan(
        name: 'quran.file.$phase', page: pageNumber, source: source,
        requestId: requestId, details: {'read_id': readId ?? 'untracked'},
      );
      final startElapsedUs = benchmark.elapsedMicroseconds;
      final stopwatch = Stopwatch()..start();
      try {
        final value = await action();
        stopwatch.stop();
        await benchmark.endPerfettoSpan(phaseTrace);
        if (readId != null) {
          benchmark.recordLocalFileReadPhase(
            readId: readId, phase: phase,
            durationUs: stopwatch.elapsedMicroseconds,
            startElapsedUs: startElapsedUs, outcome: 'success',
          );
        }
        return value;
      } catch (error) {
        stopwatch.stop();
        await benchmark.endPerfettoSpan(phaseTrace);
        if (readId != null) {
          benchmark.recordLocalFileReadPhase(
            readId: readId, phase: phase,
            durationUs: stopwatch.elapsedMicroseconds,
            startElapsedUs: startElapsedUs, outcome: 'error',
            details: {'error_type': error.runtimeType.toString()},
          );
        }
        rethrow;
      }
    }

    try {
      final openedHandle = await measure(
        'file_open',
        () => file.open(mode: FileMode.read),
      );
      handle = openedHandle;
      final measuredFileSizeBytes =
          await measure('file_length', openedHandle.length);
      fileSizeBytes = measuredFileSizeBytes;
      final data = await measure(
        'file_read_bytes',
        () => openedHandle.read(measuredFileSizeBytes),
      );
      bytesRead = data.length;
      final decodeTrace = await benchmark.beginPerfettoSpan(
        name: 'quran.file.utf8_decode', page: pageNumber, source: source,
        requestId: requestId, details: {'read_id': readId ?? 'untracked'},
      );
      final decodeStartUs = benchmark.elapsedMicroseconds;
      final decodeStopwatch = Stopwatch()..start();
      try {
        final contents = utf8.decode(data);
        decodeStopwatch.stop();
        await benchmark.endPerfettoSpan(decodeTrace);
        decodedCharacters = contents.length;
        if (readId != null) {
          benchmark.recordLocalFileReadPhase(
            readId: readId, phase: 'utf8_decode',
            durationUs: decodeStopwatch.elapsedMicroseconds,
            startElapsedUs: decodeStartUs, outcome: 'success',
            details: {'bytes_read': bytesRead, 'decoded_characters': decodedCharacters},
          );
        }
        outcome = 'success';
        return contents;
      } catch (error) {
        decodeStopwatch.stop();
        await benchmark.endPerfettoSpan(decodeTrace);
        if (readId != null) {
          benchmark.recordLocalFileReadPhase(
            readId: readId, phase: 'utf8_decode',
            durationUs: decodeStopwatch.elapsedMicroseconds,
            startElapsedUs: decodeStartUs, outcome: 'error',
            details: {'error_type': error.runtimeType.toString()},
          );
        }
        rethrow;
      }
    } on FileSystemException catch (error) {
      outcome = 'missing_or_unreadable';
      errorType = error.runtimeType.toString();
      return null;
    } catch (error) {
      outcome = 'error';
      errorType = error.runtimeType.toString();
      rethrow;
    } finally {
      if (handle != null) {
        try {
          await measure('file_close', handle.close);
        } catch (error) {
          if (outcome == 'success') {
            outcome = 'close_error';
            errorType = error.runtimeType.toString();
          }
        }
      }
      if (readId != null) {
        benchmark.finishLocalFileRead(
          readId: readId, outcome: outcome,
          fileSizeBytes: handle == null ? null : fileSizeBytes,
          bytesRead: handle == null ? null : bytesRead,
          decodedCharacters: handle == null ? null : decodedCharacters,
          errorType: errorType,
        );
      }
      await benchmark.endPerfettoSpan(fileReadTrace);
    }
  }
}