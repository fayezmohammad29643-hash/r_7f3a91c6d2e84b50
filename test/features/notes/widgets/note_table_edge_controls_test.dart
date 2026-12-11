import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/models/note_block.dart';
import 'package:observant/features/notes/widgets/note_unified_editor.dart';
import 'package:shared_preferences/shared_preferences.dart';

NoteBlock _tableBlock(String id, {List<List<String>>? rows}) {
  final now = DateTime.utc(2026, 12, 4);
  return NoteBlock(
    id: id,
    pageId: 'page-1',
    type: 'table',
    data: {
      'table_rows': rows ?? [
        ['A', 'B'],
        ['C', 'D'],
      ],
      'table_direction': 'ltr',
    },
    orderIndex: 0,
    createdAt: now,
    updatedAt: now,
  );
}

Widget _host(NoteUnifiedEditor child) => MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(child: child),
      ),
    );

List<List<String>> _rows(NoteUnifiedEditorState state, String id) {
  final table = state.snapshotBlocks().singleWhere((block) => block.id == id);
  final raw = table.data['table_rows'] as List;
  return raw
      .map((row) => (row as List).map((cell) => cell.toString()).toList())
      .toList();
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({
      'observant_confirm_delete_table_row_v1': false,
      'observant_confirm_delete_table_column_v1': false,
    });
  });

  testWidgets('internal boundary controls insert rows and columns at the exact boundary', (tester) async {
    final block = _tableBlock('edge-internal');
    final editorKey = GlobalKey<NoteUnifiedEditorState>();
    await tester.pumpWidget(_host(NoteUnifiedEditor(
      key: editorKey,
      pageId: 'page-1',
      blocks: [block],
      textDirection: TextDirection.ltr,
    )));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('note-table-boundary-add-column-edge-internal-1')));
    await tester.pumpAndSettle();
    expect(_rows(editorKey.currentState!, block.id), [
      ['A', '', 'B'],
      ['C', '', 'D'],
    ]);

    final addRowAtBoundary = find.byKey(
      const ValueKey('note-table-boundary-add-row-edge-internal-0'),
    );
    await tester.ensureVisible(addRowAtBoundary);
    await tester.pumpAndSettle();
    await tester.tap(addRowAtBoundary);
    await tester.pumpAndSettle();
    expect(_rows(editorKey.currentState!, block.id), [
      ['A', '', 'B'],
      ['', '', ''],
      ['C', '', 'D'],
    ]);
  });

  testWidgets('outer edge controls add rows and columns at the corresponding table ends', (tester) async {
    final block = _tableBlock('edge-outer');
    final editorKey = GlobalKey<NoteUnifiedEditorState>();
    await tester.pumpWidget(_host(NoteUnifiedEditor(
      key: editorKey,
      pageId: 'page-1',
      blocks: [block],
      textDirection: TextDirection.ltr,
    )));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('note-table-edge-edge-outer-top-add-row')));
    await tester.pumpAndSettle();
    expect(_rows(editorKey.currentState!, block.id).first, ['', '']);

    await tester.tap(find.byKey(const ValueKey('note-table-edge-edge-outer-bottom-add-row')));
    await tester.pumpAndSettle();
    expect(_rows(editorKey.currentState!, block.id).last, ['', '']);

    await tester.tap(find.byKey(const ValueKey('note-table-edge-edge-outer-start-add-column')));
    await tester.pumpAndSettle();
    expect(_rows(editorKey.currentState!, block.id).map((row) => row.first).toList(), ['', '', '', '']);

    final addEndColumn = find.byKey(
      const ValueKey('note-table-edge-edge-outer-end-add-column'),
    );
    await tester.ensureVisible(addEndColumn);
    await tester.pumpAndSettle();
    await tester.tap(addEndColumn);
    await tester.pumpAndSettle();
    expect(_rows(editorKey.currentState!, block.id).map((row) => row.last).toList(), ['', '', '', '']);

    expect(find.byIcon(Icons.drag_indicator_rounded), findsNothing);
    expect(find.text('1 × 1'), findsNothing);
  });

  testWidgets('edge removals delete only the first or last row and column', (tester) async {
    final block = _tableBlock(
      'edge-remove',
      rows: [
        ['A', 'B', 'C'],
        ['D', 'E', 'F'],
        ['G', 'H', 'I'],
      ],
    );
    final editorKey = GlobalKey<NoteUnifiedEditorState>();
    await tester.pumpWidget(_host(NoteUnifiedEditor(
      key: editorKey,
      pageId: 'page-1',
      blocks: [block],
      textDirection: TextDirection.ltr,
    )));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('note-table-edge-edge-remove-top-remove-row')));
    await tester.pumpAndSettle();
    expect(_rows(editorKey.currentState!, block.id), [
      ['D', 'E', 'F'],
      ['G', 'H', 'I'],
    ]);

    await tester.tap(find.byKey(const ValueKey('note-table-edge-edge-remove-end-remove-column')));
    await tester.pumpAndSettle();
    expect(_rows(editorKey.currentState!, block.id), [
      ['D', 'E'],
      ['G', 'H'],
    ]);
  });

  testWidgets('edge removals are disabled at the minimum table dimensions', (tester) async {
    final block = _tableBlock('edge-minimum');
    await tester.pumpWidget(_host(NoteUnifiedEditor(
      pageId: 'page-1',
      blocks: [block],
      textDirection: TextDirection.ltr,
    )));
    await tester.pumpAndSettle();

    final removeFirstRow = tester.widget<IconButton>(
      find.byKey(const ValueKey('note-table-edge-edge-minimum-top-remove-row')),
    );
    final removeFirstColumn = tester.widget<IconButton>(
      find.byKey(const ValueKey('note-table-edge-edge-minimum-start-remove-column')),
    );
    expect(removeFirstRow.onPressed, isNull);
    expect(removeFirstColumn.onPressed, isNull);
  });
}
