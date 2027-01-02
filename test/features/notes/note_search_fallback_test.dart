import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:observant/core/database/notes_schema.dart';
import 'package:observant/core/database/notes_search_index.dart';
import 'package:observant/features/notes/data/notes_repository.dart';

void main() {
  setUpAll(sqfliteFfiInit);

  test(
    'literal search and Markdown writes remain available with FTS5 disabled',
    () async {
    final directory = await Directory.systemTemp.createTemp(
      'observant-notes-search-fts5-disabled-',
    );
    final database = await databaseFactoryFfi.openDatabase(
      '${directory.path}/notes.db',
    );
    try {
      await database.execute('PRAGMA foreign_keys = ON');
      await NotesSchema.create(database);
      const now = '2026-12-23T08:00:00.000Z';
      await database.insert('note_categories', {
        'id': 'fts5-disabled-category',
        'name': 'FTS5 disabled',
        'created_at': now,
        'updated_at': now,
      });
      await database.insert('note_pages', {
        'id': 'fts5-disabled-page',
        'category_id': 'fts5-disabled-category',
        'title': 'Literal fallback',
        'content_md': 'persisted markdown searchablewithoutfts5',
        'created_at': now,
        'updated_at': now,
      });
      await database.insert('note_index_retry_control', {
        'index_name': 'search',
        'consecutive_failures': 1,
        'retry_after': null,
        'last_error_code': 'fts5_module_missing',
        'last_failure_at': now,
        'updated_at': now,
      });
      final repository = NotesRepository(database: database);
      await repository.initialize();
      final results = await repository.searchPageEntries(
        'searchablewithoutfts5',
      );
      expect(results.map((entry) => entry.page.id), ['fts5-disabled-page']);
      expect(results.single.sourceRangeStart, 19);
      expect(results.single.sourceRangeEnd, 40);
      expect(
        results.single.sourceContentVersion,
        results.single.page.contentVersion,
      );
      await repository.saveMarkdownContent(
        pageId: 'fts5-disabled-page',
        contentMd: 'updated content still saved without fts5',
        expectedContentVersion: 1,
      );
      final persisted = await database.query(
        'note_pages',
        columns: ['content_md'],
        where: 'id = ?',
        whereArgs: ['fts5-disabled-page'],
      );
      expect(
        persisted.single['content_md'],
        'updated content still saved without fts5',
      );
      expect(await repository.getPageById('fts5-disabled-page'), isNotNull);
    } finally {
      await database.close();
      if (await directory.exists()) await directory.delete(recursive: true);
    }
  });

  test('search falls back to literal Markdown matching when FTS query is unavailable', () async {
    final directory = await Directory.systemTemp.createTemp(
      'observant-notes-search-fallback-',
    );
    final database = await databaseFactoryFfi.openDatabase(
      '${directory.path}/notes.db',
    );
    try {
      await database.execute('PRAGMA foreign_keys = ON');
      await NotesSchema.create(database);
      expect(await NotesSearchIndex.ensure(database), isTrue);
      const now = '2026-12-11T08:00:00.000Z';
      await database.insert('note_categories', {
        'id': 'fallback-category',
        'name': 'Fallback',
        'created_at': now,
        'updated_at': now,
      });
      await database.insert('note_pages', {
        'id': 'fallback-page',
        'category_id': 'fallback-category',
        'title': 'Fallback fixture',
        'summary': 'A literal search fallback fixture',
        'content_md': 'Arabic البحث الدقيق and fallbackneedle in Markdown.',
        'content_version': 1,
        'created_at': now,
        'updated_at': now,
      });
      expect(await NotesSearchIndex.rebuildPage(database, 'fallback-page'), isTrue);
      expect(await NotesSearchIndex.isFullyCurrent(database), isTrue);

      final repository = NotesRepository(database: database);
      await repository.initialize();

      // Keep the table name/state but replace FTS5 with an ordinary SQLite
      // table. The index-state check still passes; MATCH then fails at query
      // time and NotesRepository must switch to its literal instr() fallback.
      await database.execute('DROP TABLE note_pages_fts');
      await database.execute('''
        CREATE TABLE note_pages_fts (
          rowid INTEGER,
          page_id TEXT,
          title TEXT,
          summary TEXT,
          body TEXT
        )
      ''');

      final english = await repository.searchPageEntries('fallbackneedle');
      final arabic = await repository.searchPageEntries('البحث الدقيق');

      expect(english.map((entry) => entry.page.id), ['fallback-page']);
      expect(arabic.map((entry) => entry.page.id), ['fallback-page']);
      expect(await NotesSearchIndex.isFullyCurrent(database), isTrue);
    } finally {
      await database.close();
      if (await directory.exists()) {
        await directory.delete(recursive: true);
      }
    }
  });
  
  test('search uses the literal fallback while a projection remains pending', () async {
    final directory = await Directory.systemTemp.createTemp(
      'observant-notes-search-pending-',
    );
    final database = await databaseFactoryFfi.openDatabase(
      '${directory.path}/notes.db',
    );
    try {
      await database.execute('PRAGMA foreign_keys = ON');
      await NotesSchema.create(database);
      expect(await NotesSearchIndex.ensure(database), isTrue);
      const now = '2026-12-11T08:00:00.000Z';
      await database.insert('note_categories', {
        'id': 'pending-category',
        'name': 'Pending',
        'created_at': now,
        'updated_at': now,
      });
      await database.insert('note_pages', {
        'id': 'pending-page',
        'category_id': 'pending-category',
        'title': 'Pending fixture',
        'content_md': 'Projection recovery phrase stays searchable.',
        'content_version': 4,
        'created_at': now,
        'updated_at': now,
      });

      final repository = NotesRepository(database: database);
      await repository.initialize();

      // Simulate an interrupted projection after the schema has initialized.
      // The current search call must use literal matching and leave the row
      // pending for a later maintenance pass.
      await database.execute('DROP TABLE note_pages_fts');
      await database.execute('CREATE TABLE note_pages_fts (rowid INTEGER)');
      await database.update(
        'note_index_state',
        {'status': 'pending', 'indexed_at': null},
        where: 'page_id = ? AND index_name = ?',
        whereArgs: ['pending-page', 'search'],
      );
      final results = await repository.searchPageEntries('recovery phrase');

      expect(results.map((entry) => entry.page.id), ['pending-page']);
      final state = (await database.query(
        'note_index_state',
        where: 'page_id = ? AND index_name = ?',
        whereArgs: ['pending-page', 'search'],
      )).single;
      expect(state['status'], 'pending');
    } finally {
      await database.close();
      if (await directory.exists()) {
        await directory.delete(recursive: true);
      }
    }
  });

  test(
    'FTS search returns current source ranges and does not invent body offsets',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'observant-notes-search-source-ranges-',
      );
      final database = await databaseFactoryFfi.openDatabase(
        '${directory.path}/notes.db',
      );
      try {
        await database.execute('PRAGMA foreign_keys = ON');
        await NotesSchema.create(database);
        final repository = NotesRepository(database: database);
        await repository.initialize();

        const now = '2026-12-26T08:00:00.000Z';
        await database.insert('note_categories', {
          'id': 'search-range-category',
          'name': 'Search ranges',
          'created_at': now,
          'updated_at': now,
        });

        const body = '😀 مقدمة قبل target داخل النص';
        await database.insert('note_pages', {
          'id': 'search-range-body',
          'category_id': 'search-range-category',
          'title': 'needle in title',
          'content_md': body,
          'content_version': 4,
          'created_at': now,
          'updated_at': now,
        });
        await database.insert('note_pages', {
          'id': 'search-range-title-only',
          'category_id': 'search-range-category',
          'title': 'titleonlyneedle',
          'content_md': 'لا يحتوي الجسم على عبارة البحث',
          'content_version': 2,
          'created_at': now,
          'updated_at': now,
        });
        await database.insert('note_pages', {
          'id': 'search-range-archived',
          'category_id': 'search-range-category',
          'title': 'archivedneedle',
          'content_md': 'archivedneedle',
          'archived_at': now,
          'content_version': 1,
          'created_at': now,
          'updated_at': now,
        });
        await database.insert('note_pages', {
          'id': 'search-range-deleted',
          'category_id': 'search-range-category',
          'title': 'deletedneedle',
          'content_md': 'deletedneedle',
          'deleted_at': now,
          'content_version': 1,
          'created_at': now,
          'updated_at': now,
        });

        expect(await NotesSearchIndex.rebuildPending(database), 4);
        expect(await NotesSearchIndex.isFullyCurrent(database), isTrue);

        final bodyResults = await repository.searchPageEntries('needle target');
        expect(bodyResults.map((entry) => entry.page.id), ['search-range-body']);
        expect(bodyResults.single.sourceRangeStart, body.indexOf('target'));
        expect(
          bodyResults.single.sourceRangeEnd,
          body.indexOf('target') + 'target'.length,
        );
        expect(bodyResults.single.sourceContentVersion, 4);

        final titleOnlyResults = await repository.searchPageEntries(
          'titleonlyneedle',
        );
        expect(
          titleOnlyResults.map((entry) => entry.page.id),
          ['search-range-title-only'],
        );
        expect(titleOnlyResults.single.sourceRangeStart, isNull);
        expect(titleOnlyResults.single.sourceRangeEnd, isNull);
        expect(
          titleOnlyResults.single.sourceContentVersion,
          titleOnlyResults.single.page.contentVersion,
        );

        final hiddenResults = await repository.searchPageEntries('archivedneedle');
        expect(hiddenResults, isEmpty);
        expect(
          await repository.searchPageEntries('deletedneedle'),
          isEmpty,
        );
      } finally {
        await database.close();
        if (await directory.exists()) {
          await directory.delete(recursive: true);
        }
      }
    },
  );

  test(
    'search results follow committed Markdown revisions without stale FTS hits',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'observant-notes-search-revision-',
      );
      final database = await databaseFactoryFfi.openDatabase(
        '${directory.path}/notes.db',
      );
      try {
        await database.execute('PRAGMA foreign_keys = ON');
        await NotesSchema.create(database);
        final repository = NotesRepository(database: database);
        await repository.initialize();

        const now = '2026-12-26T08:00:00.000Z';
        await database.insert('note_categories', {
          'id': 'search-revision-category',
          'name': 'Search revisions',
          'created_at': now,
          'updated_at': now,
        });
        await database.insert('note_pages', {
          'id': 'search-revision-page',
          'category_id': 'search-revision-category',
          'title': 'Revision search',
          'content_md': 'oldrevisiontoken',
          'content_version': 1,
          'created_at': now,
          'updated_at': now,
        });
        expect(await NotesSearchIndex.rebuildPending(database), 1);

        final initial = await repository.searchPageEntries('oldrevisiontoken');
        expect(initial.map((entry) => entry.page.id), ['search-revision-page']);
        expect(initial.single.sourceRangeStart, 0);
        expect(initial.single.sourceRangeEnd, 'oldrevisiontoken'.length);
        expect(initial.single.sourceContentVersion, 1);

        final committed = await repository.saveMarkdownContent(
          pageId: 'search-revision-page',
          contentMd: '😀 newrevisiontoken is now authoritative',
          expectedContentVersion: 1,
        );
        expect(committed.contentVersion, 2);

        final oldResults = await repository.searchPageEntries('oldrevisiontoken');
        expect(oldResults, isEmpty);
        final currentResults = await repository.searchPageEntries(
          'newrevisiontoken',
        );
        expect(
          currentResults.map((entry) => entry.page.id),
          ['search-revision-page'],
        );
        expect(
          currentResults.single.sourceRangeStart,
          committed.contentMd.indexOf('newrevisiontoken'),
        );
        expect(
          currentResults.single.sourceRangeEnd,
          committed.contentMd.indexOf('newrevisiontoken') +
              'newrevisiontoken'.length,
        );
        expect(currentResults.single.sourceContentVersion, 2);

        final persisted = (await database.query(
          'note_pages',
          columns: ['content_md', 'content_version'],
          where: 'id = ?',
          whereArgs: ['search-revision-page'],
        )).single;
        expect(persisted['content_md'], committed.contentMd);
        expect(persisted['content_version'], 2);
        expect(await NotesSearchIndex.isFullyCurrent(database), isTrue);
      } finally {
        await database.close();
        if (await directory.exists()) {
          await directory.delete(recursive: true);
        }
      }
    },
  );

}
