import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:observant/core/database/notes_schema.dart';
import 'package:observant/core/database/notes_search_index.dart';
import 'package:observant/features/notes/data/notes_repository.dart';
import 'package:observant/features/notes/models/note_link.dart';
import 'package:observant/features/notes/models/note_page.dart';

void main() {
  setUpAll(sqfliteFfiInit);

  group('Notes relationships repository', () {
    late Directory temporaryDirectory;
    late Database database;
    late NotesRepository repository;

    setUp(() async {
      temporaryDirectory = await Directory.systemTemp.createTemp(
        'observant-note-relationships-',
      );
      database = await databaseFactoryFfi.openDatabase(
        '${temporaryDirectory.path}/notes.db',
      );
      await database.execute('PRAGMA foreign_keys = ON');
      await NotesSchema.create(database);
      expect(await NotesSearchIndex.ensure(database), isTrue);
      repository = NotesRepository(database: database);
      await repository.initialize();
    });

    tearDown(() async {
      if (database.isOpen) await database.close();
      if (await temporaryDirectory.exists()) {
        await temporaryDirectory.delete(recursive: true);
      }
    });

    test(
      'backlinks are rebuilt from Markdown and exclude inactive notes',
      () async {
        final targetCategory = await repository.createCategory(name: 'Target');
        final target = await repository.createPage(
          categoryId: targetCategory.id,
          title: 'Target note',
        );
        final activeSource = await repository.createPage(
          categoryId: targetCategory.id,
          title: 'Active source',
        );
        final archivedSource = await repository.createPage(
          categoryId: targetCategory.id,
          title: 'Archived source',
        );
        final deletedSource = await repository.createPage(
          categoryId: targetCategory.id,
          title: 'Deleted source',
        );
        final archivedCategory = await repository.createCategory(
          name: 'Archived source section',
        );
        final archivedSectionSource = await repository.createPage(
          categoryId: archivedCategory.id,
          title: 'Source in archived section',
        );

        await _saveMarkdown(
          repository,
          activeSource,
          '[Target](observant://note/${target.id})',
        );
        await _saveMarkdown(
          repository,
          archivedSource,
          '[Target](observant://note/${target.id})',
        );
        await _saveMarkdown(
          repository,
          deletedSource,
          '[Target](observant://note/${target.id})',
        );
        await _saveMarkdown(
          repository,
          archivedSectionSource,
          '[Target](observant://note/${target.id})',
        );

        expect(
          (await repository.getLinks(activeSource.id))
              .where((link) => link.targetType == 'obsidian_page')
              .map((link) => link.targetId),
          [target.id],
        );
        expect(await repository.getPageBacklinks(target.id), hasLength(4));

        await repository.archivePage(archivedSource.id);
        await repository.deletePage(deletedSource.id);
        await repository.archiveCategory(archivedCategory.id);

        final backlinks = await repository.getPageBacklinks(target.id);
        expect(backlinks.map((entry) => entry.page.id), [activeSource.id]);

        await repository.archivePage(target.id);
        expect(await repository.getPageBacklinks(target.id), isEmpty);
      },
    );

    test('knowledge graph contains only active Markdown page edges', () async {
      final activeCategory = await repository.createCategory(name: 'Active');
      final hiddenCategory = await repository.createCategory(name: 'Hidden');
      final first = await repository.createPage(
        categoryId: activeCategory.id,
        title: 'First',
      );
      final second = await repository.createPage(
        categoryId: activeCategory.id,
        title: 'Second',
      );
      final hidden = await repository.createPage(
        categoryId: hiddenCategory.id,
        title: 'Hidden target',
      );

      await _saveMarkdown(
        repository,
        first,
        '[Second](observant://note/${second.id}) '
        '[Self](observant://note/${first.id}) '
        '[Hidden](observant://note/${hidden.id}) '
        '[Ayat](observant://quran/ayah/s2%3Aa255)',
      );
      await _saveMarkdown(
        repository,
        second,
        '[First](observant://note/${first.id})',
      );
      await repository.archiveCategory(hiddenCategory.id);

      final snapshot = await repository.getKnowledgeGraphSnapshot(limit: 120);
      expect(snapshot.nodes.map((node) => node.page.id).toSet(), {
        first.id,
        second.id,
      });
      expect(
        snapshot.edges
            .map((edge) => '${edge.sourcePageId}->${edge.targetPageId}')
            .toSet(),
        {'${first.id}->${second.id}', '${second.id}->${first.id}'},
      );
      expect(
        snapshot.nodes
            .singleWhere((node) => node.page.id == first.id)
            .connectionCount,
        2,
      );
    });

    test(
      'smart connections use Markdown tags and ignore inactive pages',
      () async {
        final category = await repository.createCategory(name: 'Research');
        final source = await repository.createPage(
          categoryId: category.id,
          title: 'Source note',
        );
        final related = await repository.createPage(
          categoryId: category.id,
          title: 'Related note',
        );
        final archived = await repository.createPage(
          categoryId: category.id,
          title: 'Archived related note',
        );
        final unrelated = await repository.createPage(
          categoryId: category.id,
          title: 'Unrelated note',
        );

        await _saveMarkdown(repository, source, 'Shared topic #research');
        await _saveMarkdown(repository, related, 'Related material #research');
        await _saveMarkdown(repository, archived, 'Old material #research');
        await _saveMarkdown(repository, unrelated, 'Different topic #planning');

        expect(await repository.getPageTags(source.id), ['research']);
        await repository.archivePage(archived.id);

        final connections = await repository.getSmartConnections(source.id);
        expect(connections.map((entry) => entry.page.id), [related.id]);
        expect(connections.single.preview, '1');
        expect(await repository.getPagesByTag('research'), hasLength(2));
      },
    );

    test(
      'references cannot be manually added or removed outside Markdown',
      () async {
        final category = await repository.createCategory(name: 'References');
        final page = await repository.createPage(
          categoryId: category.id,
          title: 'Reference source',
        );
        await expectLater(
          repository.addLink(
            NoteLink(
              id: 'manual-link',
              pageId: page.id,
              targetType: 'quran_ayah',
              targetId: 's2:a255',
              metadata: const {},
              createdAt: DateTime.utc(2026, 12, 6),
            ),
          ),
          throwsA(isA<UnsupportedError>()),
        );
        expect(await repository.getLinks(page.id), isEmpty);
      },
    );
  });
}

Future<NotePage> _saveMarkdown(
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
