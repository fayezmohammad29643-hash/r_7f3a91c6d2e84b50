import 'package:flutter_test/flutter_test.dart';
import 'package:observant/core/database/quran_db_service.dart';
import 'package:observant/features/quran/models/quran_page_layout_model.dart';

void main() {
  group('Quran resource download progress', () {
    test('reports a bounded byte fraction when total size is known', () {
      const progress = QuranResourceDownloadProgress(
        status: QuranResourceDownloadStatus.downloading,
        currentFile: 'warsh.sqlite',
        receivedBytes: 25,
        totalBytes: 100,
      );

      expect(progress.fraction, 0.25);
      expect(progress.status, QuranResourceDownloadStatus.downloading);
      expect(progress.currentFile, 'warsh.sqlite');
    });

    test('keeps progress indeterminate when the server omits content length', () {
      const progress = QuranResourceDownloadProgress(
        status: QuranResourceDownloadStatus.downloading,
        receivedBytes: 128,
      );

      expect(progress.fraction, isNull);
    });

    test('does not report a fraction above one', () {
      const progress = QuranResourceDownloadProgress(
        status: QuranResourceDownloadStatus.downloading,
        receivedBytes: 120,
        totalBytes: 100,
      );

      expect(progress.fraction, 1.0);
    });
  });

  group('Quran layout package download progress', () {
    test('reports progress as verified pages out of the full package', () {
      const progress = QuranLayoutDownloadProgress(
        status: QuranLayoutDownloadStatus.downloading,
        processedPages: 151,
        totalPages: 604,
        availablePages: 150,
        failedPages: [47],
      );

      expect(progress.fraction, 0.25);
      expect(progress.processedPages, 151);
      expect(progress.failedPages, [47]);
    });

    test('starts at zero and clamps progress to the package bounds', () {
      const idle = QuranLayoutDownloadProgress();
      const completed = QuranLayoutDownloadProgress(
        status: QuranLayoutDownloadStatus.complete,
        processedPages: 604,
        totalPages: 604,
        availablePages: 604,
      );
      const overrun = QuranLayoutDownloadProgress(
        processedPages: 700,
        totalPages: 604,
      );

      expect(idle.fraction, 0.0);
      expect(completed.fraction, 1.0);
      expect(overrun.fraction, 1.0);
    });
  });
}
