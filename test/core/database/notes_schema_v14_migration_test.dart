import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:observant/core/database/notes_schema.dart';

void main() {
  setUpAll(sqfliteFfiInit);

  test('Markdown schema performance indexes are idempotent', () async {
    final directory = await Directory.systemTemp.createTemp('observant-notes-markdown-indexes-');
    final db = await databaseFactoryFfi.openDatabase(directory.path + '/notes.db');
    try {
      await NotesSchema.create(db);
      await NotesSchema.ensurePerformanceIndexes(db);
      await NotesSchema.ensurePerformanceIndexes(db);

      final trashIndex = await db.rawQuery(
        "SELECT sql FROM sqlite_master WHERE type='index' AND name='idx_note_pages_trash'",
      );
      expect(trashIndex, hasLength(1));
      expect(
        trashIndex.single['sql']?.toString().toLowerCase(),
        contains('where deleted_at is not null'),
      );

      final columns = await db.rawQuery('PRAGMA table_info(note_pages)');
      expect(columns.map((row) => row['name']), contains('content_md'));
      expect(
        await db.rawQuery("SELECT name FROM sqlite_master WHERE type='table' AND name='note_blocks'"),
        isEmpty,
      );
    } finally {
      await db.close();
      if (await directory.exists()) await directory.delete(recursive: true);
    }
  });
}
