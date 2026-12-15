import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/markdown/interactive/tables/note_markdown_table_model.dart';
import 'package:observant/features/notes/markdown/interactive/tables/note_markdown_table_parser.dart';
import 'package:observant/features/notes/markdown/note_markdown_ast.dart';
import 'package:observant/features/notes/markdown/note_markdown_engine.dart';

void main() {
  const engine = NoteMarkdownEngine();
  const parser = NoteMarkdownTableParser();

  NoteMarkdownNode tableFrom(String source) {
    final document = engine.parse(source);
    return document.blocks.singleWhere(
      (node) => node.type == NoteMarkdownNodeType.table,
    );
  }

  group('table AST source mapping', () {
    test('maps escaped pipes, empty cells, inline syntax and alignment', () {
      const source =
          '| الاسم | الوصف | الكود |\n'
          '| :--- | :---: | ---: |\n'
          '| قيمة\\|مركبة |  | `a|b` **قوي** |';
      final document = engine.parse(source);
      final table = tableFrom(source);
      final result = parser.parse(document, table);

      expect(result.isSuccess, isTrue);
      final model = result.model!;
      expect(model.rowCount, 2);
      expect(model.columnCount, 3);
      expect(model.columnAlignments, [
        NoteMarkdownTableAlignment.left,
        NoteMarkdownTableAlignment.center,
        NoteMarkdownTableAlignment.right,
      ]);
      expect(model.rows.first.isHeader, isTrue);
      expect(model.rows.last.cells[0].source, contains(r'\|'));
      expect(model.rows.last.cells[1].source, isEmpty);
      expect(model.rows.last.cells[2].source, contains('`a|b`'));
      expect(
        result.sourceMap!.cellAt(1, 2)!.range,
        model.rows.last.cells[2].sourceRange,
      );
      expect(model.source, source);
    });

    test('preserves CRLF offsets and Arabic mixed-direction source', () {
      const source =
          'قبل الجدول\r\n'
          '| العنوان | Value |\r\n'
          '| --- | --- |\r\n'
          '| مرحباً 👋 | نص عربي English |\r\n'
          '\r\nبعد الجدول';
      final document = engine.parse(source);
      final table = document.blocks.singleWhere(
        (node) => node.type == NoteMarkdownNodeType.table,
      );
      final result = parser.parse(document, table);

      expect(result.isSuccess, isTrue);
      final model = result.model!;
      expect(model.rows.last.cells.first.source, contains('مرحباً'));
      expect(model.rows.last.cells.last.source, contains('English'));
      expect(
        model.source.substring(model.sourceRange.start, model.sourceRange.end),
        table.rawSource,
      );
      expect(
        result.sourceMap!.contains(model.rows.last.cells.first.sourceRange),
        isTrue,
      );
    });

    test('retains HTML table cell source and explicit alignment', () {
      const source =
          '<table>\n<tbody>\n'
          '<tr><td align="right">يمين</td><td>Empty</td></tr>\n'
          '</tbody>\n</table>';
      final document = engine.parse(source);
      final table = tableFrom(source);
      final result = parser.parse(document, table);

      expect(result.isSuccess, isTrue);
      expect(result.model!.sourceKind, NoteMarkdownTableSourceKind.html);
      expect(
        result.model!.rows.single.cells.first.alignment,
        NoteMarkdownTableAlignment.right,
      );
      expect(result.model!.rows.single.cells.first.source, 'يمين');
    });

    test(
      'rejects malformed or inconsistent table AST without changing source',
      () {
        const source = '| A | B |\n| --- | --- |\n| 1 | 2 |';
        final document = engine.parse(source);
        final table = tableFrom(source);
        final malformed = table.copyWith(
          children: [table.children.first.copyWith(children: const [])],
        );
        final result = parser.parse(document, malformed);

        expect(result.isSuccess, isFalse);
        expect(result.failure, isNotNull);
        expect(document.source, source);
      },
    );

    test('rejects a node from a different source snapshot', () {
      const original = '| A | B |\n| --- | --- |\n| 1 | 2 |';
      const changed = 'prefix\n$original';
      final oldDocument = engine.parse(original);
      final newDocument = engine.parse(changed);
      final staleTable = oldDocument.blocks.singleWhere(
        (node) => node.type == NoteMarkdownNodeType.table,
      );
      final result = parser.parse(newDocument, staleTable);

      expect(result.isSuccess, isFalse);
      expect(result.failure, NoteMarkdownTableParseFailure.invalidTableRange);
      expect(newDocument.source, changed);
    });

    test('supports one-column tables, links, and long cell content', () {
      const longValue =
          'محتوى طويل متعدد الكلمات يحافظ على المصدر الأصلي دون اقتطاع '
          'ومع نص إضافي لاختبار الخلايا الطويلة في الجداول التفاعلية.';
      const source =
          '| المحتوى |\\n'
          '| --- |\\n'
          '|   [رابط](https://example.com/path?a=1&b=2) — $longValue   |';
      final document = engine.parse(source);
      final table = tableFrom(source);
      final result = parser.parse(document, table);

      expect(result.isSuccess, isTrue);
      expect(result.model!.columnCount, 1);
      expect(result.model!.rowCount, 2);
      expect(result.model!.rows.last.cells.single.source, contains('[رابط]'));
      expect(result.model!.rows.last.cells.single.source, contains(longValue));
      expect(
        result.sourceMap!.cellAt(1, 0)!.range,
        result.model!.rows.last.cells.single.sourceRange,
      );
      expect(document.source, source);
    });

    test('rejects rows whose AST cell count differs from the separator', () {
      const source = '| A | B |\\n| --- | --- |\\n| 1 | 2 |';
      final document = engine.parse(source);
      final table = tableFrom(source);

      NoteMarkdownNode removeLastCell(NoteMarkdownNode node) {
        if (node.type == NoteMarkdownNodeType.tableRow) {
          return node.copyWith(
            children: node.children.take(node.children.length - 1).toList(),
          );
        }
        return node.copyWith(
          children: node.children.map(removeLastCell).toList(),
        );
      }

      final malformed = table.copyWith(
        children: table.children.map(removeLastCell).toList(),
      );
      final result = parser.parse(document, malformed);

      expect(result.isSuccess, isFalse);
      expect(
        result.failure,
        NoteMarkdownTableParseFailure.inconsistentColumnCount,
      );
      expect(document.source, source);
    });
  });
}
