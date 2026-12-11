import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/models/note_block.dart';
import 'package:observant/features/notes/widgets/note_unified_editor.dart';

void main() {
  final createdAt = DateTime.utc(2026, 12, 6);
  final table = NoteBlock(
    id: 'table-text-edit-stress',
    pageId: 'page-1',
    type: 'table',
    data: const {
      'table_rows': [
        ['العنوان', 'Value'],
        ['مرحبا', 'A|B'],
      ],
      'table_has_header': true,
      'table_alignments': ['right', 'left'],
      'custom_metadata': {'retain': true},
    },
    orderIndex: 0,
    createdAt: createdAt,
    updatedAt: createdAt,
  );

  Future<GlobalKey<NoteUnifiedEditorState>> mount(WidgetTester tester) async {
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
    return key;
  }

  testWidgets('multilingual and escaped cells are edited inside the main Quill document', (tester) async {
    final key = await mount(tester);
    final state = key.currentState!;
    final controller = state.controller;
    state.editBlockSource(table.id, sourceCaretOffset: 3);
    await tester.pumpAndSettle();

    expect(state.isEditingEmbedSource, isTrue);
    expect(identical(state.controller, controller), isTrue);
    expect(find.byType(TextField), findsNothing);
    final text = controller.document.toPlainText();
    expect(text, contains('A\\|B'));
    final offset = text.indexOf('مرحبا');
    controller.replaceText(
      offset,
      'مرحبا'.length,
      'أهلاً',
      TextSelection.collapsed(offset: offset + 'أهلاً'.length),
    );
    await tester.pumpAndSettle();

    final updated = state.snapshotBlocks().singleWhere((block) => block.id == table.id);
    expect(updated.type, 'table');
    expect(updated.data['table_rows'], [
      ['العنوان', 'Value'],
      ['أهلاً', 'A|B'],
    ]);
    expect(updated.data['table_alignments'], ['right', 'left']);
    expect(updated.data['custom_metadata'], {'retain': true});
    expect(state.snapshotBlocks().where((block) => block.id == table.id), hasLength(1));
  });

  testWidgets('repeated cell edits participate in the main editor undo and redo history', (tester) async {
    final key = await mount(tester);
    final state = key.currentState!;
    final controller = state.controller;
    state.editBlockSource(table.id, sourceCaretOffset: 3);
    await tester.pumpAndSettle();

    var text = controller.document.toPlainText();
    var offset = text.indexOf('مرحبا');
    controller.replaceText(
      offset,
      'مرحبا'.length,
      'First',
      TextSelection.collapsed(offset: offset + 'First'.length),
    );
    await tester.pumpAndSettle();
    expect(state.snapshotBlocks().single.data['table_rows'][1][0], 'First');
    // Quill groups typing by wall-clock time; use real async time rather
    // than FakeAsync's widget-test clock to create a distinct history group.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 450)),
    );
    await tester.pumpAndSettle();

    text = controller.document.toPlainText();
    offset = text.indexOf('First');
    controller.replaceText(
      offset,
      'First'.length,
      'Final',
      TextSelection.collapsed(offset: offset + 'Final'.length),
    );
    await tester.pumpAndSettle();
    expect(state.snapshotBlocks().single.data['table_rows'][1][0], 'Final');

    controller.undo();
    await tester.pumpAndSettle();
    expect(
      controller.document.toPlainText(),
      contains('First'),
      reason: 'Undo must restore the previous cell edit inside the same projection.',
    );
    expect(state.snapshotBlocks().single.data['table_rows'][1][0], 'First');
    controller.redo();
    await tester.pumpAndSettle();
    expect(state.snapshotBlocks().single.data['table_rows'][1][0], 'Final');
    expect(identical(state.controller, controller), isTrue);
    expect(find.byType(TextField), findsNothing);
  });
}
