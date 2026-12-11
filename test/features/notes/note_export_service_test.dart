import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/data/note_export_service.dart';
import 'package:observant/features/notes/models/note_page.dart';

void main() {
  group('NoteExportService Markdown export', () {
    final createdAt = DateTime.utc(2026, 11, 8);
    final page = NotePage(
      id: 'page-export',
      categoryId: 'category-study',
      title: 'ملاحظات الدراسة',
      summary: 'ملخص مستقل',
      contentMd: '---\\ntitle: External document\\n---\\n\\n'
          '# المحتوى الأصلي\\n\\n'
          '![Image](observant-attachment://asset-1)\\n'
          '```text\\nobservant-attachment://literal-example\\n```\\n',
      createdAt: createdAt,
      updatedAt: createdAt,
    );

    test('exports the Markdown body exactly without adding Metadata', () {
      final markdown = const NoteExportService().toMarkdown(page: page);
      expect(markdown, page.contentMd);
      expect(markdown, contains('title: External document'));
      expect(markdown, isNot(contains('ملخص مستقل')));
      expect(markdown, contains('observant-attachment://asset-1'));
    });

    test('writes the exact Markdown body to a safe .md filename', () async {
      final temporary = await Directory.systemTemp.createTemp(
        'observant-note-export-',
      );
      addTearDown(() => temporary.delete(recursive: true));
      final service = NoteExportService(
        exportDirectoryProvider: () async => temporary,
      );
      final file = await service.writeMarkdown(page: page);
      expect(file.path, endsWith('.md'));
      expect(await file.readAsString(), page.contentMd);
    });
  });
}
