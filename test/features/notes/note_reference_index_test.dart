import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:observant/core/database/notes_schema.dart';
import 'package:observant/core/database/notes_search_index.dart';
import 'package:observant/features/notes/data/note_reference_index.dart';
import 'package:observant/features/notes/data/notes_repository.dart';
import 'package:observant/features/notes/services/note_link_reference_codec.dart';
import 'package:observant/features/notes/models/note_page.dart';

void main() {
  setUpAll(sqfliteFfiInit);

  group('Markdown-derived note reference index', () {
    late Directory temporaryDirectory;
    late Database database;
    late NotesRepository repository;
    late String categoryId;

    setUp(() async {
      temporaryDirectory = await Directory.systemTemp.createTemp(
        'observant-note-reference-index-',
      );
      database = await databaseFactoryFfi.openDatabase(
        '${temporaryDirectory.path}/notes.db',
      );
      await database.execute('PRAGMA foreign_keys = ON');
      await NotesSchema.create(database);
      expect(await NotesSearchIndex.ensure(database), isTrue);
      await NoteReferenceIndex.ensure(database);
      repository = NotesRepository(database: database);
      await repository.initialize();
      final category = await repository.createCategory(name: 'Reference tests');
      categoryId = category.id;
    });

    tearDown(() async {
      if (database.isOpen) await database.close();
      if (await temporaryDirectory.exists()) {
        await temporaryDirectory.delete(recursive: true);
      }
    });

    test('extracts internal, embedded, external and typed references from Markdown', () async {
      final target = await repository.createPage(
        categoryId: categoryId,
        title: 'Target note',
      );
      await _save(
        repository,
        target,
        '## Target section\n\nThe target content is here.\n^target-section',
      );

      final dhikrId = NoteLinkReferenceCodec.dhikrId(
        category: 'أذكار الصباح',
        zekr: 'أصبحنا وأصبح الملك لله',
      );
      final source = await repository.createPage(
        categoryId: categoryId,
        title: 'Source note',
      );
      final fence = List.filled(3, String.fromCharCode(96)).join();
      final sourceMarkdown = [
        '[Target](observant://note/' + target.id + '#^target-section)',
        '![Embedded target](observant://note/' + target.id + ')',
        '[Ayat al-Kursi](observant://quran/ayah/s2%3Aa255)',
        '[Morning remembrance](observant://dhikr/' + dhikrId + ')',
        '[Review task](observant://schedule/task/task-123)',
        '[Roadmap](observant://project/project-123)',
        '[External guide](https://example.com/guide)',
        '![Attachment](observant-attachment://attachment-123)',
        '[Missing note](observant://note/missing-note)',
        '[Missing section](observant://note/' +
            target.id +
            '#^missing-section)',
        '[Local section](#^local-section)',
        '[Missing local section](#^missing-local-section)',
        'Local content follows.',
        '^local-section',
        'Topic #research',
        fence + 'markdown',
        '[Do not index](observant://note/ignored-note)',
        '#not-a-tag',
        fence,
      ].join('\n');

      await _save(repository, source, sourceMarkdown);
      final stored = await repository.getPageById(source.id);
      expect(stored?.contentMd, sourceMarkdown);

      final references = await repository.getLinks(source.id);
      expect(references, isNotEmpty);

      final pages = references
          .where((reference) => reference.targetType == 'obsidian_page')
          .toList();
      expect(pages, hasLength(4));
      expect(
        pages.any(
          (reference) =>
              reference.targetId == target.id &&
              reference.metadata['anchor_id'] == 'target-section' &&
              reference.metadata['status'] == 'resolved',
        ),
        isTrue,
      );
      expect(
        pages.any(
          (reference) =>
              reference.targetId == target.id &&
              reference.metadata['embed'] == true,
        ),
        isTrue,
      );
      expect(
        pages.any(
          (reference) =>
              reference.targetId == 'missing-note' &&
              reference.metadata['status'] == 'broken',
        ),
        isTrue,
      );
      expect(
        pages.any(
          (reference) =>
              reference.targetId == target.id &&
              reference.metadata['anchor_id'] == 'missing-section' &&
              reference.metadata['status'] == 'unresolved_anchor',
        ),
        isTrue,
      );

      final typed = references.map((reference) => reference.targetType).toSet();
      expect(
        typed,
        containsAll({
          'quran_ayah',
          'dhikr',
          'schedule_task',
          'project',
          'external_link',
          'obsidian_tag',
          'anchor',
          'attachment',
        }),
      );
      final project = references.singleWhere(
        (reference) => reference.targetType == 'project',
      );
      expect(project.metadata['status'], 'reserved');
      final external = references.singleWhere(
        (reference) => reference.targetType == 'external_link',
      );
      expect(external.targetId, 'https://example.com/guide');
      final tag = references.singleWhere(
        (reference) => reference.targetType == 'obsidian_tag',
      );
      expect(tag.targetId, 'research');
      final rawTagRows = await database.query(
        'note_markdown_references',
        columns: ['label'],
        where: 'source_page_id = ? AND target_type = ?',
        whereArgs: [source.id, 'obsidian_tag'],
      );
      expect(rawTagRows.single['label'], 'research');
      expect(
        references.any(
          (reference) =>
              reference.targetType == 'anchor' &&
              reference.targetId == 'missing-local-section' &&
              reference.metadata['status'] == 'broken',
        ),
        isTrue,
      );
      final rawDerivedRows = await database.query(
        'note_markdown_references',
        where: 'source_page_id = ?',
        whereArgs: [source.id],
      );
      expect(
        rawDerivedRows.any(
          (row) =>
              row['target_type'] == 'anchor_definition' &&
              row['target_id'] == 'local-section' &&
              row['status'] == 'valid',
        ),
        isTrue,
      );
      expect(
        (await repository.getLinks(source.id))
            .where((reference) => reference.targetType == 'anchor_definition'),
        isEmpty,
      );
      expect(
        references.where((reference) => reference.targetId == 'ignored-note'),
        isEmpty,
      );
      expect(
        references.where((reference) => reference.targetId == 'not-a-tag'),
        isEmpty,
      );

      expect(rawDerivedRows, isNotEmpty);
      expect(
        rawDerivedRows.every(
          (row) => row['source_content_version'] == stored!.contentVersion,
        ),
        isTrue,
      );
      expect(
        await database.query(
          'note_links',
          where: 'page_id = ? AND target_type NOT IN (?, ?)',
          whereArgs: [source.id, 'obsidian_alias', 'obsidian_property'],
        ),
        isEmpty,
      );
      expect(await repository.getPageBacklinks(target.id), hasLength(1));
    });

    test('resolves legacy wiki links by stable page ID and reindexes alias changes', () async {
      final target = await repository.createPage(
        categoryId: categoryId,
        title: 'Legacy target',
      );
      await repository.savePageMetadata(
        pageId: target.id,
        aliases: ['Notebook Alias'],
        properties: const {},
      );
      final sourcePage = await repository.createPage(
        categoryId: categoryId,
        title: 'Legacy source',
      );
      final source = await _save(
        repository,
        sourcePage,
        'See [[Notebook Alias]] for context.',
      );

      var links = await repository.getLinks(source.id);
      expect(links, hasLength(1));
      expect(links.single.targetType, 'obsidian_page');
      expect(links.single.targetId, target.id);
      expect(links.single.metadata['status'], 'resolved');

      await repository.savePageMetadata(
        pageId: target.id,
        aliases: ['Renamed Alias'],
        properties: const {},
      );
      links = await repository.getLinks(source.id);
      expect(links, hasLength(1));
      expect(links.single.targetType, 'legacy_wiki_link');
      expect(links.single.targetId, 'Notebook Alias');
      expect(links.single.metadata['status'], 'broken');
      expect(
        (await repository.getPageById(source.id))?.contentMd,
        source.contentMd,
      );
    });

    test(
      'records missing targets as broken without changing source Markdown',
      () async {
        final source = await repository.createPage(
          categoryId: categoryId,
          title: 'Broken reference source',
        );
        var current = await _save(
          repository,
          source,
          '[Removed page](observant://note/deleted-target)',
        );

        var broken = (await repository.getLinks(source.id)).single;
        expect(broken.targetType, 'obsidian_page');
        expect(broken.metadata['status'], 'broken');
        expect(
          current.contentMd,
          '[Removed page](observant://note/deleted-target)',
        );

        final target = await repository.createPage(
          categoryId: categoryId,
          title: 'Target that will be deleted',
        );
        current = await _save(
          repository,
          current,
          '[Deleted target](observant://note/' + target.id + ')',
        );
        await repository.deletePage(target.id);

        final after = await repository.getPageById(source.id);
        broken = (await repository.getLinks(source.id)).single;
        expect(broken.metadata['status'], 'broken');
        expect(after?.contentMd, current.contentMd);
      },
    );

    test(
      'standalone pending rebuild ensures the reference schema and triggers',
      () async {
        await database.execute(
          'DROP TRIGGER IF EXISTS trg_note_references_content_update',
        );
        final before = await database.rawQuery(
          "SELECT name FROM sqlite_master WHERE type = 'trigger' "
          "AND name = 'trg_note_references_content_update'",
        );
        expect(before, isEmpty);

        await NoteReferenceIndex.rebuildPending(database);

        final after = await database.rawQuery(
          "SELECT name FROM sqlite_master WHERE type = 'trigger' "
          "AND name = 'trg_note_references_content_update'",
        );
        expect(after, hasLength(1));
      },
    );

    test(
      'single and full rebuilds are idempotent and never mutate Markdown',
      () async {
        final target = await repository.createPage(
          categoryId: categoryId,
          title: 'Rebuild target',
        );
        final source = await repository.createPage(
          categoryId: categoryId,
          title: 'Rebuild source',
        );
        final markdown = [
          '[Target](observant://note/' + target.id + ')',
          '[Ayah](observant://quran/ayah/s2%3Aa255)',
          'Research #rebuild',
        ].join('\n');
        final saved = await _save(repository, source, markdown);

        final initialRows = await _referenceProjection(database, source.id);
        expect(initialRows, isNotEmpty);

        await database.delete(
          'note_markdown_references',
          where: 'source_page_id = ?',
          whereArgs: [source.id],
        );
        await database.update(
          'note_index_state',
          {'status': 'pending', 'indexed_at': null},
          where: 'page_id = ? AND index_name = ?',
          whereArgs: [source.id, 'references'],
        );

        expect(await repository.rebuildNoteIndex(source.id), isTrue);
        final rebuiltRows = await _referenceProjection(database, source.id);
        expect(rebuiltRows, initialRows);

        expect(await repository.rebuildAllNoteIndexes(), isTrue);
        expect(await repository.rebuildAllNoteIndexes(), isTrue);
        expect(await _referenceProjection(database, source.id), initialRows);

        final after = await repository.getPageById(source.id);
        expect(after?.contentMd, markdown);
        expect(after?.contentVersion, saved.contentVersion);
        expect(await NoteReferenceIndex.isFullyCurrent(database), isTrue);
        expect(await NotesSearchIndex.isFullyCurrent(database), isTrue);
      },
    );

    test(
      'rejects a stale parse when Markdown changes before index commit',
      () async {
        final targetA = await repository.createPage(
          categoryId: categoryId,
          title: 'First target',
        );
        final targetB = await repository.createPage(
          categoryId: categoryId,
          title: 'Second target',
        );
        final sourcePage = await repository.createPage(
          categoryId: categoryId,
          title: 'Concurrent source',
        );
        final source = await _save(
          repository,
          sourcePage,
          '[First](observant://note/' + targetA.id + ')',
        );

        final latestMarkdown = '[Second](observant://note/' + targetB.id + ')';
        final staleResult = await NoteReferenceIndex.rebuildPage(
          database,
          source.id,
          beforeCommit: () async {
            await database.update(
              'note_pages',
              {
                'content_md': latestMarkdown,
                'content_version': source.contentVersion + 1,
                'updated_at': DateTime.now().toIso8601String(),
              },
              where: 'id = ?',
              whereArgs: [source.id],
            );
          },
        );
        expect(staleResult, isFalse);

        final indexState = await database.query(
          'note_index_state',
          where: 'page_id = ? AND index_name = ?',
          whereArgs: [source.id, 'references'],
          limit: 1,
        );
        expect(indexState.single['status'], 'pending');
        expect(indexState.single['last_error'], 'stale_snapshot');

        expect(await repository.rebuildNoteIndex(source.id), isTrue);
        final indexed = (await repository.getLinks(source.id))
            .where((reference) => reference.targetType == 'obsidian_page')
            .toList();
        expect(indexed, hasLength(1));
        expect(indexed.single.targetId, targetB.id);
        expect(indexed.single.targetId, isNot(targetA.id));
        expect(
          (await repository.getPageById(source.id))?.contentMd,
          latestMarkdown,
        );
      },
    );

    test(
      'backlinks deduplicate links and embeds and follow target archive lifecycle',
      () async {
        final target = await repository.createPage(
          categoryId: categoryId,
          title: 'Backlink target',
        );
        final sourcePage = await repository.createPage(
          categoryId: categoryId,
          title: 'Backlink source',
        );
        final markdown = [
          '[First link](observant://note/' + target.id + ')',
          '[Second link](observant://note/' + target.id + ')',
          '![Embedded note](observant://note/' + target.id + ')',
        ].join('\n');
        final source = await _save(repository, sourcePage, markdown);

        expect(await repository.getPageBacklinks(target.id), hasLength(1));

        await repository.archivePage(target.id);
        expect(await repository.getPageBacklinks(target.id), isEmpty);
        final archivedLinks = await repository.getLinks(source.id);
        expect(archivedLinks, hasLength(3));
        expect(
          archivedLinks.every((link) => link.metadata['status'] == 'broken'),
          isTrue,
        );

        await repository.restoreArchivedPage(target.id);
        expect(await repository.getPageBacklinks(target.id), hasLength(1));
        final restoredLinks = await repository.getLinks(source.id);
        expect(
          restoredLinks.every((link) => link.metadata['status'] == 'resolved'),
          isTrue,
        );
        expect(
          (await repository.getPageById(source.id))?.contentMd,
          markdown,
        );
        expect(
          (await repository.getPageById(source.id))?.contentVersion,
          source.contentVersion,
        );
      },
    );

    test(
      'ambiguous legacy wiki links never produce arbitrary backlinks',
      () async {
        final firstTarget = await repository.createPage(
          categoryId: categoryId,
          title: 'Duplicate title',
        );
        final secondTarget = await repository.createPage(
          categoryId: categoryId,
          title: 'Duplicate title',
        );
        final sourcePage = await repository.createPage(
          categoryId: categoryId,
          title: 'Ambiguous source',
        );
        const markdown = 'See [[Duplicate title]] for context.';
        final source = await _save(repository, sourcePage, markdown);

        final links = await repository.getLinks(source.id);
        expect(links, hasLength(1));
        expect(links.single.targetType, 'legacy_wiki_link');
        expect(links.single.targetId, 'Duplicate title');
        expect(links.single.metadata['status'], 'ambiguous');
        expect(await repository.getPageBacklinks(firstTarget.id), isEmpty);
        expect(await repository.getPageBacklinks(secondTarget.id), isEmpty);
        expect(
          (await repository.getPageById(source.id))?.contentMd,
          markdown,
        );
      },
    );

    test(
      'FTS finds Arabic and English text from the current Markdown body',
      () async {
        final page = await repository.createPage(
          categoryId: categoryId,
          title: 'Search fixture',
        );
        await _save(
          repository,
          page,
          'المكتبة العربية تحفظ knowledgebase والبحث الدقيق.',
        );

        final english = await repository.searchPageEntries('knowledgebase');
        final arabic = await repository.searchPageEntries('المكتبة');
        expect(english.map((entry) => entry.page.id), contains(page.id));
        expect(arabic.map((entry) => entry.page.id), contains(page.id));
      },
    );
  });
}

Future<NotePage> _save(
  NotesRepository repository,
  NotePage page,
  String markdown,
) {
  return repository.saveMarkdownContent(
    pageId: page.id,
    contentMd: markdown,
    expectedContentVersion: page.contentVersion,
  );
}

Future<List<Map<String, Object?>>> _referenceProjection(
  Database database,
  String pageId,
) {
  return database.query(
    'note_markdown_references',
    columns: [
      'source_page_id',
      'source_content_version',
      'target_type',
      'target_id',
      'uri',
      'label',
      'anchor_id',
      'is_embed',
      'status',
      'source_start',
      'source_end',
      'metadata_json',
    ],
    where: 'source_page_id = ?',
    whereArgs: [pageId],
    orderBy: 'source_start ASC, target_type ASC',
  );
}
