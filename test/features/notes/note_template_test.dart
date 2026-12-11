import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_common_ffi.dart';
import 'package:observant/core/database/notes_schema.dart';
import 'package:observant/core/database/notes_search_index.dart';
import 'package:observant/features/notes/data/note_file_store.dart';
import 'package:observant/features/notes/data/notes_repository.dart';
import 'package:observant/features/notes/models/note_category.dart';
import 'package:observant/features/notes/models/note_template.dart';

void main() {
  test('template round trips exact Markdown and independent metadata', () {
    final now = DateTime.utc(2026, 12, 11);
    const source = '# اجتماع\n\n- [ ] إرسال الملخص\n';
    final template = NoteTemplate(
      id: 'template-1',
      name: 'اجتماع الفريق',
      title: 'اجتماع',
      summary: 'ملخص الاجتماع',
      contentMd: source,
      createdAt: now,
      updatedAt: now,
    );
    final restored = NoteTemplate.fromMap(template.toMap());
    expect(restored.name, template.name);
    expect(restored.title, template.title);
    expect(restored.summary, template.summary);
    expect(restored.description, template.description);
    expect(restored.contentMd, source);
    expect(restored.toMap(), template.toMap());
  });

  test('built-in presets provide Markdown, not block snapshots', () {
    final daily = NoteTemplatePreset.all.firstWhere(
      (item) => item.id == 'daily',
    );
    expect(daily.title(true), 'مدخلة يومية');
    expect(daily.title(false), 'Daily entry');
    expect(daily.buildMarkdown(true), contains('## أحداث اليوم'));
    expect(daily.buildMarkdown(false), contains('## Today'));
    expect(
      daily.buildMarkdown(true),
      contains('ما الفكرة التي أريد الاحتفاظ بها؟'),
    );
  });

  group('Note template repository lifecycle', () {
    late Directory temporary;
    late Database database;
    late NotesRepository repository;

    setUpAll(sqfliteFfiInit);
    setUp(() async {
      temporary = await Directory.systemTemp.createTemp(
        'observant-template-test-',
      );
      final documents = Directory(temporary.path + '/documents');
      await documents.create(recursive: true);
      database = await databaseFactoryFfi.openDatabase(
        temporary.path + '/notes.db',
      );
      await database.execute('PRAGMA foreign_keys = ON');
      await NotesSchema.create(database);
      expect(await NotesSearchIndex.ensure(database), isTrue);
      repository = NotesRepository(
        database: database,
        noteFileStore: NoteFileStore(documentsDirectory: () async => documents),
      );
      await repository.initialize();
    });
    tearDown(() async {
      if (database.isOpen) await database.close();
      if (await temporary.exists()) await temporary.delete(recursive: true);
    });

    test('stores Markdown templates and creates Markdown pages without live attachment IDs', () async {
      const source =
          '# Agenda\\n\\n![Page image](observant-attachment://page_asset)\\n\\n'
          '```text\\nobservant-attachment://example_asset\\n```\\n';
      final template = await repository.createTemplate(
        name: 'Meeting',
        title: 'Team meeting',
        summary: 'Reusable agenda',
        contentMd: source,
      );
      expect(template.contentMd, contains('# Agenda'));
      expect(template.contentMd, isNot(contains('page_asset')));
      expect(
        template.contentMd,
        contains('observant-attachment://example_asset'),
      );
      expect((await repository.getTemplates()).single.id, template.id);
      final page = await repository.createPageFromTemplate(
        categoryId: NoteCategory.defaultJournalId,
        templateId: template.id,
      );
      expect(page.contentMd, template.contentMd);
      expect(page.title, 'Team meeting');
      expect(page.summary, 'Reusable agenda');
      expect(page.contentVersion, greaterThan(0));
      expect(await repository.getPageById(page.id), isNotNull);
    });
  });
}
