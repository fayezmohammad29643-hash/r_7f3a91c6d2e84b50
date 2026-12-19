import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/markdown/interactive/tables/note_markdown_table_model.dart';
import 'package:observant/features/notes/markdown/interactive/tables/note_markdown_table_parser.dart';
import 'package:observant/features/notes/markdown/interactive/tables/note_markdown_table_serializer.dart';
import 'package:observant/features/notes/markdown/note_markdown_ast.dart';
import 'package:observant/features/notes/markdown/note_markdown_engine.dart';

void main() {
  const engine = NoteMarkdownEngine();
  const parser = NoteMarkdownTableParser();
  const serializer = NoteMarkdownTableSerializer();

  NoteMarkdownTableModel modelFrom(String source) {
    final document = engine.parse(source);
    final table = document.blocks.singleWhere(
      (node) => node.type == NoteMarkdownNodeType.table,
    );
    final parsed = parser.parse(document, table);
    expect(parsed.isSuccess, isTrue);
    return parsed.model!;
  }

  group('Markdown table serialization', () {
    test('preserves cell source, header, column count and alignment', () {
      const source =
          '| Name | Details | Code |\n'
          '| :--- | :---: | ---: |\n'
          '| Arabic مرحباً | [docs](https://example.com) | `x|y` |';
      final model = modelFrom(source);

      final serialized = serializer.serializeModel(model);

      expect(serialized, source);
      final reparsed = modelFrom(serialized);
      expect(reparsed.hasHeader, isTrue);
      expect(reparsed.rowCount, model.rowCount);
      expect(reparsed.columnCount, model.columnCount);
      expect(reparsed.columnAlignments, [
        NoteMarkdownTableAlignment.left,
        NoteMarkdownTableAlignment.center,
        NoteMarkdownTableAlignment.right,
      ]);
      expect(reparsed.rows.last.cells[0].source, 'Arabic مرحباً');
      expect(reparsed.rows.last.cells[1].source, '[docs](https://example.com)');
      expect(reparsed.rows.last.cells[2].source, '`x|y`');
    });

    test('escapes only unsafe pipes and preserves code spans', () {
      final slash = String.fromCharCode(92);
      expect(
        serializer.serializeCellContent('left | right'),
        'left ${slash}| right',
      );
      expect(
        serializer.serializeCellContent('already ${slash}| escaped'),
        'already ${slash}| escaped',
      );
      expect(serializer.serializeCellContent('`inside|code`'), '`inside|code`');
      expect(
        serializer.serializeCellContent(
          'two slashes ${slash}${slash}| delimiter',
        ),
        'two slashes ${slash}${slash}${slash}| delimiter',
      );
      expect(
        serializer.serializeCellContent('unmatched `tick | divider'),
        'unmatched `tick ${slash}| divider',
      );
    });
    test(
      'converts editor newlines to supported hard breaks inside one row',
      () {
        const input = 'line one\r\nline two\nمرحبا `code\nspan`';
        const expected = 'line one<br>line two<br>مرحبا `code span`';

        final serialized = serializer.serializeCellContent(input);
        expect(serialized, expected);

        final model = modelFrom('| Header |\n| --- |\n| $serialized |');
        expect(model.rowCount, 2);
        expect(model.columnCount, 1);
        expect(model.rows.last.cells.single.source, expected);
        expect(
          model.rows.last.cells.single.node.children.any(
            (node) => node.type == NoteMarkdownNodeType.hardBreak,
          ),
          isTrue,
        );
      },
    );

    test('uses CRLF when replacing a CRLF table', () {
      const source =
          'before\r\n'
          '| Header | Value |\r\n'
          '| --- | ---: |\r\n'
          '| Arabic | 2 |\r\n'
          '\r\nafter';
      final model = modelFrom(source);

      expect(serializer.lineEndingFor(model), '\r\n');
      final serialized = serializer.serializeModel(model);
      expect(serialized, contains('\r\n'));
      expect(serialized.replaceAll('\r\n', ''), isNot(contains('\n')));
    });

    test('rejects malformed column shape and unsupported HTML tables', () {
      expect(
        () => serializer.serializeRows(
          rows: [
            ['header', 'other'],
            ['short'],
          ],
          columnAlignments: const [
            NoteMarkdownTableAlignment.defaultAlignment,
            NoteMarkdownTableAlignment.defaultAlignment,
          ],
        ),
        throwsStateError,
      );

      const html =
          '<table>\n<tbody>\n'
          '<tr><td align="right">يمين</td><td>Empty</td></tr>\n'
          '</tbody>\n</table>';
      final htmlModel = modelFrom(html);
      expect(
        () => serializer.serializeModel(htmlModel),
        throwsUnsupportedError,
      );
    });
  });
}
