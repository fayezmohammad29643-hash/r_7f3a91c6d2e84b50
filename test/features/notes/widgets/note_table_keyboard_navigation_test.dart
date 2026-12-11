import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/editor/note_live_preview_syntax.dart';
import 'package:observant/features/notes/models/note_block.dart';
import 'package:observant/features/notes/widgets/note_unified_editor.dart';

void main() {
  final createdAt = DateTime.utc(2026, 12, 4);
  final rows = <List<String>>[
    ['Name', 'Description', 'Status'],
    ['Alpha', 'Longer text', 'Open'],
    ['Beta', 'Other cell', 'Closed'],
  ];

  NoteBlock tableBlock() => NoteBlock(
    id: 'keyboard-table',
    pageId: 'page-1',
    type: 'table',
    data: {
      'table_rows': rows,
      'table_has_header': true,
      'table_direction': 'ltr',
    },
    orderIndex: 0,
    createdAt: createdAt,
    updatedAt: createdAt,
  );

  test('Markdown table caret offsets address the requested cell end', () {
    final source = NoteLivePreviewSyntax.markdownTableSource(rows);
    expect(
      NoteLivePreviewSyntax.markdownTableCellCaretOffset(rows, 1, 1),
      source.indexOf('Longer text') + 'Longer text'.length,
    );
    expect(
      NoteLivePreviewSyntax.markdownTableCellCaretOffset(rows, 2, 2),
      source.indexOf('Closed') + 'Closed'.length,
    );
  });

  testWidgets('cell source uses the primary Quill selection and undo history', (tester) async {
    final table = tableBlock();
    final key = GlobalKey<NoteUnifiedEditorState>();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SizedBox(
          height: 640,
          child: NoteUnifiedEditor(
            key: key,
            pageId: table.pageId,
            blocks: [table],
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    final state = key.currentState!;
    final controller = state.controller;
    state.editBlockSource(
      table.id,
      sourceCaretOffset: NoteLivePreviewSyntax.markdownTableCellCaretOffset(rows, 1, 1),
    );
    await tester.pumpAndSettle();

    expect(state.isEditingEmbedSource, isTrue);
    expect(identical(state.controller, controller), isTrue);
    expect(controller.document.toPlainText(), contains('| Alpha | Longer text |'));
    expect(find.byType(TextField), findsNothing);

    final source = controller.document.toPlainText();
    final offset = source.indexOf('Longer text');
    controller.replaceText(
      offset,
      'Longer text'.length,
      'Edited with Quill',
      TextSelection.collapsed(offset: offset + 'Edited with Quill'.length),
    );
    await tester.pumpAndSettle();

    expect(state.snapshotBlocks().single.data['table_rows'], [
      ['Name', 'Description', 'Status'],
      ['Alpha', 'Edited with Quill', 'Open'],
      ['Beta', 'Other cell', 'Closed'],
    ]);
    controller.undo();
    await tester.pumpAndSettle();
    expect(
      controller.document.toPlainText(),
      contains('| Alpha | Longer text |'),
      reason: 'Undo must restore the original Markdown source without discarding the active projection.',
    );
    expect(state.snapshotBlocks().single.data['table_rows'], rows);
    expect(identical(state.controller, controller), isTrue);
  });
}
