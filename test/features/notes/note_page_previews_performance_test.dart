import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:observant/core/database/notes_schema.dart';
import 'package:observant/core/database/notes_search_index.dart';
import 'package:observant/features/notes/data/notes_repository.dart';

void main() {
  setUpAll(sqfliteFfiInit);

  test('page previews derive from Markdown and ignore empty note bodies', () async {
    final directory = await Directory.systemTemp.createTemp(
      'observant-note-previews-',
    );
    final database = await databaseFactoryFfi.openDatabase(
      '${directory.path}/notes.db',
    );
    try {
      await database.execute('PRAGMA foreign_keys = ON');
      await NotesSchema.create(database);
      expect(await NotesSearchIndex.ensure(database), isTrue);

      final now = DateTime.utc(2026, 12, 6).toIso8601String();
      await database.insert('note_categories', {
        'id': 'preview-category',
        'name': 'Previews',
        'created_at': now,
        'updated_at': now,
      });

      Future<void> seedPage(String pageId, String markdown) async {
        await database.insert('note_pages', {
          'id': pageId,
          'category_id': 'preview-category',
          'title': pageId,
          'content_md': markdown,
          'content_version': 1,
          'created_at': now,
          'updated_at': now,
        });
      }

      await seedPage(
        'preview-small',
        '\n\n# First readable preview\n\n'
        'A **Markdown** body with [linked text](observant://note/preview-target).',
      );
      await seedPage(
        'preview-large',
        '\n\n' +
            List.filled(1200, '   ').join('\n\n') +
            '\n\n# Preview after many empty source lines',
      );
      await seedPage('preview-empty', ' \n\n   \n');

      final repository = NotesRepository(database: database);
      final previews = await repository.getPagePreviews([
        'preview-small',
        'preview-large',
        'preview-empty',
        'missing-page',
      ]);

      expect(previews, {
        'preview-small':
            'First readable preview A Markdown body with linked text.',
        'preview-large': 'Preview after many empty source lines',
      });
      expect(previews.containsKey('preview-empty'), isFalse);
      expect(
        await database.rawQuery(
          "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'note_blocks'",
        ),
        isEmpty,
        reason: 'Markdown previews must not depend on retired Block storage.',
      );
    } finally {
      await database.close();
      if (await directory.exists()) {
        await directory.delete(recursive: true);
      }
    }
  });
}
