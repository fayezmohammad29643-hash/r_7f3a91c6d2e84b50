import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart' show ChangeSource;
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/editor/note_quill_document_codec.dart';
import 'package:observant/features/notes/models/note_block.dart';
import 'package:observant/features/notes/widgets/note_unified_editor.dart';

void main() {
  final createdAt = DateTime.utc(2026, 11, 20);

  NoteBlock tableBlock(String id, List<List<String>> rows, {int order = 0, Map<String, dynamic> extra = const {}}) =>
      NoteBlock(
        id: id,
        pageId: 'page-1',
        type: 'table',
        data: {'table_rows': rows, 'table_has_header': true, ...extra},
        orderIndex: order,
        createdAt: createdAt,
        updatedAt: createdAt,
      );

  NoteBlock paragraph(String id, String text, int order) => NoteBlock(
        id: id,
        pageId: 'page-1',
        type: 'paragraph',
        data: {'text': text},
        orderIndex: order,
        createdAt: createdAt,
        updatedAt: createdAt,
      );

  Future<void> mount(WidgetTester tester, GlobalKey<NoteUnifiedEditorState> key, List<NoteBlock> blocks, {ValueChanged<List<NoteBlock>>? onChanged}) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SizedBox(
          height: 680,
          child: NoteUnifiedEditor(
            key: key,
            pageId: 'page-1',
            blocks: blocks,
            editable: true,
            onChanged: onChanged,
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('switching tables keeps one controller and stable block identities', (tester) async {
    final first = tableBlock('table-focus-1', [['A1', 'A2'], ['B1', 'B2']], extra: const {'table_alignments': ['left', 'right']});
    final middle = paragraph('between-tables', 'Between tables', 1);
    final second = tableBlock('table-focus-2', [['C1', 'C2'], ['D1', 'D2']], order: 2);
    final key = GlobalKey<NoteUnifiedEditorState>();
    await mount(tester, key, [first, middle, second]);
    final state = key.currentState!;
    final controller = state.controller;

    state.editBlockSource(first.id, sourceCaretOffset: 3);
    await tester.pumpAndSettle();
    expect(state.isEditingEmbedSource, isTrue);
    expect(identical(state.controller, controller), isTrue);
    expect(find.byType(TextField), findsNothing);

    var text = controller.document.toPlainText();
    var offset = text.indexOf('B2');
    controller.replaceText(offset, 2, 'First changed', TextSelection.collapsed(offset: offset + 'First changed'.length));
    await tester.pumpAndSettle();
    expect(state.snapshotBlocks().singleWhere((block) => block.id == first.id).data['table_rows'], [['A1', 'A2'], ['B1', 'First changed']]);

    text = controller.document.toPlainText();
    final middleOffset = text.indexOf('Between tables');
    controller.updateSelection(TextSelection.collapsed(offset: middleOffset + 2), ChangeSource.local);
    await tester.pumpAndSettle();
    expect(state.isEditingEmbedSource, isFalse);
    expect(state.snapshotBlocks().map((block) => block.id), [first.id, middle.id, second.id]);
    expect(state.embeddedBlockById(second.id), isNotNull,
        reason: 'Leaving one table source must restore the next table embed in the live Delta.');

    state.editBlockSource(second.id, sourceCaretOffset: 3);
    await tester.pumpAndSettle();
    expect(state.isEditingEmbedSource, isTrue);
    expect(identical(state.controller, controller), isTrue);
    text = controller.document.toPlainText();
    final secondTableSourceOffset = text.indexOf('| C1');
    expect(secondTableSourceOffset, isNonNegative);
    expect(
      controller.selection.extentOffset,
      secondTableSourceOffset + 3,
      reason: 'Opening the second table must move the main caret into its Markdown source, not leave it in the preceding paragraph.',
    );
    offset = text.indexOf('D2');
    controller.replaceText(offset, 2, 'Second changed', TextSelection.collapsed(offset: offset + 'Second changed'.length));
    await tester.pumpAndSettle();

    final snapshot = state.snapshotBlocks();
    expect(snapshot.where((block) => block.id == first.id), hasLength(1));
    expect(snapshot.where((block) => block.id == second.id), hasLength(1));
    expect(snapshot.where((block) => block.id == middle.id), hasLength(1));
    expect(snapshot.singleWhere((block) => block.id == second.id).data['table_rows'], [['C1', 'C2'], ['D1', 'Second changed']]);
    expect(find.byType(TextField), findsNothing);
    expect(identical(state.controller, controller), isTrue);
  });

  testWidgets('onChanged publishes a canonical table block instead of split Markdown paragraphs', (tester) async {
    final table = tableBlock('canonical-table', [['Heading', 'Value'], ['Row', 'Before']], extra: const {'private_extension': {'preserve': true}});
    final following = paragraph('following', 'Following', 1);
    final key = GlobalKey<NoteUnifiedEditorState>();
    List<NoteBlock>? published;
    await mount(tester, key, [table, following], onChanged: (blocks) => published = blocks);
    final state = key.currentState!;

    state.editBlockSource(table.id, sourceCaretOffset: 3);
    await tester.pumpAndSettle();
    final text = state.controller.document.toPlainText();
    final offset = text.indexOf('Before');
    state.controller.replaceText(offset, 'Before'.length, 'After', TextSelection.collapsed(offset: offset + 'After'.length));
    await tester.pumpAndSettle();

    expect(published, isNotNull);
    final savedTable = published!.singleWhere((block) => block.id == table.id);
    expect(savedTable.type, 'table');
    expect(savedTable.data['table_rows'], [['Heading', 'Value'], ['Row', 'After']]);
    expect(savedTable.data['private_extension'], {'preserve': true});
    expect(published!.where((block) => block.id == table.id), hasLength(1));
    expect(published!.map((block) => block.id), [table.id, following.id]);
  });

  testWidgets('closed table source survives a NoteBlock to Quill to NoteBlock round-trip', (tester) async {
    final table = tableBlock('round-trip-table', [['Name', 'Status'], ['Task', 'Pending']], extra: const {'table_alignments': ['left', 'center'], 'extension_field': 'must survive'});
    final following = paragraph('round-trip-following', 'Following paragraph', 1);
    final key = GlobalKey<NoteUnifiedEditorState>();
    await mount(tester, key, [table, following]);
    final state = key.currentState!;
    final controller = state.controller;

    state.editBlockSource(table.id, sourceCaretOffset: 3);
    await tester.pumpAndSettle();
    final text = controller.document.toPlainText();
    final valueOffset = text.indexOf('Pending');
    controller.replaceText(valueOffset, 'Pending'.length, 'Complete', TextSelection.collapsed(offset: valueOffset + 'Complete'.length));
    await tester.pumpAndSettle();

    final followingOffset = controller.document.toPlainText().indexOf('Following paragraph');
    controller.updateSelection(TextSelection.collapsed(offset: followingOffset + 2), ChangeSource.local);
    await tester.pumpAndSettle();
    expect(state.isEditingEmbedSource, isFalse);
    expect(identical(state.controller, controller), isTrue);
    final canonical = state.snapshotBlocks();
    expect(canonical.map((block) => block.id), [table.id, following.id]);

    final document = NoteQuillDocumentCodec.toDocument(canonical);
    final reopened = NoteQuillDocumentCodec.toNoteBlocks(document, fallbackPageId: 'page-1', previousBlocks: canonical);
    final restored = reopened.singleWhere((block) => block.id == table.id);
    expect(restored.type, 'table');
    expect(restored.data['table_rows'], [['Name', 'Status'], ['Task', 'Complete']]);
    expect(restored.data['table_alignments'], ['left', 'center']);
    expect(restored.data['extension_field'], 'must survive');
    expect(reopened.where((block) => block.id == table.id), hasLength(1));
  });
}
