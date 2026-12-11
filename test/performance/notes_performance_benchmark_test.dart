import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:observant/core/database/notes_schema.dart';
import 'package:observant/core/database/notes_search_index.dart';
import 'package:observant/features/notes/data/notes_repository.dart';
import 'package:observant/features/notes/models/note_page_collection_entry.dart';

void main() {
  setUpAll(sqfliteFfiInit);

  test('profiles large Markdown writes, FTS search, previews, memory and scroll windows', () async {
    final directory = await Directory.systemTemp.createTemp(
      'observant-notes-performance-',
    );
    final db = await databaseFactoryFfi.openDatabase(
      '${directory.path}/benchmark.db',
    );
    try {
      await db.execute('PRAGMA foreign_keys = ON');
      await NotesSchema.create(db);
      expect(await NotesSearchIndex.ensure(db), isTrue);

      const categoryId = 'performance-category';
      const pageCount = 64;
      const paragraphsPerPage = 96;
      const now = '2026-12-06T00:00:00.000Z';
      await db.insert('note_categories', {
        'id': categoryId,
        'name': 'Performance benchmark',
        'created_at': now,
        'updated_at': now,
      });

      final paragraph =
          'notesearchbenchmarkneedle repeated Markdown content '
          'used to profile large note lists and incremental writes.';
      final sourceBody = List.filled(paragraphsPerPage, paragraph).join('\n\n');
      final rssBeforeSeed = ProcessInfo.currentRss;
      final pageIds = <String>[];
      final seedWatch = Stopwatch()..start();
      for (var pageIndex = 0; pageIndex < pageCount; pageIndex++) {
        final pageId = 'benchmark-page-$pageIndex';
        pageIds.add(pageId);
        await db.transaction((txn) async {
          await NotesSearchIndex.withPageBatch(txn, pageId, () async {
            await txn.insert('note_pages', {
              'id': pageId,
              'category_id': categoryId,
              'title': 'Benchmark note $pageIndex',
              'summary': 'Searchable Markdown benchmark document',
              'content_md': sourceBody,
              'content_version': 1,
              'is_pinned': 1,
              'created_at': now,
              'updated_at': now,
            });
          });
        });
      }
      seedWatch.stop();
      final rssAfterSeed = ProcessInfo.currentRss;

      final repository = NotesRepository(database: db);
      var page = (await repository.getPageById(pageIds.first))!;
      var currentBody = page.contentMd;
      final writeSamples = <int>[];
      final beforeChanges = Sqflite.firstIntValue(
        await db.rawQuery('SELECT total_changes()'),
      )!;
      for (var sample = 0; sample < 6; sample++) {
        currentBody = '$currentBody\n\nincrementaledit$sample';
        final watch = Stopwatch()..start();
        page = await repository.saveMarkdownContent(
          pageId: page.id,
          contentMd: currentBody,
          expectedContentVersion: page.contentVersion,
        );
        watch.stop();
        writeSamples.add(watch.elapsedMicroseconds);
      }
      final afterChanges = Sqflite.firstIntValue(
        await db.rawQuery('SELECT total_changes()'),
      )!;

      final searchSamples = <int>[];
      var lastSearchCount = 0;
      for (var sample = 0; sample < 6; sample++) {
        final watch = Stopwatch()..start();
        final result = await repository.searchPageEntries(
          'notesearchbenchmarkneedle',
          limit: pageCount,
        );
        watch.stop();
        searchSamples.add(watch.elapsedMicroseconds);
        lastSearchCount = result.length;
      }

      final previewWatch = Stopwatch()..start();
      final previews = await repository.getPagePreviews(pageIds);
      previewWatch.stop();

      final collectionSamples = <int>[];
      var loadedPageCount = 0;
      for (final offset in [0, 24, 48]) {
        final watch = Stopwatch()..start();
        final pageWindow = await repository.getPageCollectionEntries(
          collection: NotePageCollection.pinned,
          limit: 24,
          offset: offset,
        );
        watch.stop();
        collectionSamples.add(watch.elapsedMicroseconds);
        loadedPageCount += pageWindow.length;
      }

      final rssAfterMeasurements = ProcessInfo.currentRss;
      expect(lastSearchCount, pageCount);
      expect(previews, hasLength(pageCount));
      expect(loadedPageCount, pageCount);
      expect(writeSamples, hasLength(6));
      expect(searchSamples, hasLength(6));

      double percentileMs(List<int> samples, double percentile) {
        final sorted = List<int>.of(samples)..sort();
        final index = ((sorted.length - 1) * percentile).round();
        return sorted[index] / 1000.0;
      }

      final report = {
        'dataset_pages': pageCount,
        'paragraphs_per_page': paragraphsPerPage,
        'dataset_paragraphs': pageCount * paragraphsPerPage,
        'seed_ms': seedWatch.elapsedMicroseconds / 1000.0,
        'write_ms_p50': percentileMs(writeSamples, 0.50),
        'write_ms_p95': percentileMs(writeSamples, 0.95),
        'search_ms_p50': percentileMs(searchSamples, 0.50),
        'search_ms_p95': percentileMs(searchSamples, 0.95),
        'preview_batch_ms': previewWatch.elapsedMicroseconds / 1000.0,
        'collection_window_ms_p50': percentileMs(collectionSamples, 0.50),
        'collection_window_ms_p95': percentileMs(collectionSamples, 0.95),
        'rss_bytes_before_seed': rssBeforeSeed,
        'rss_bytes_after_seed': rssAfterSeed,
        'rss_bytes_after_measurements': rssAfterMeasurements,
        'rss_delta_bytes': rssAfterMeasurements - rssBeforeSeed,
        'sqlite_row_changes_for_six_incremental_writes':
            afterChanges - beforeChanges,
      };
      // Measurements are trend data; runner-dependent timings are not hard
      // budgets or substitutes for representative Android device profiling.
      // ignore: avoid_print
      print('NOTES_PERFORMANCE_BENCHMARK ${jsonEncode(report)}');
    } finally {
      await db.close();
      if (await directory.exists()) {
        await directory.delete(recursive: true);
      }
    }
  });
}
