import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/models/note_block.dart';
import 'package:observant/features/notes/widgets/note_unified_editor.dart';
import 'package:shared_preferences/shared_preferences.dart';

NoteBlock _tableBlock() {
  final now = DateTime.utc(2026, 12, 4);
  return NoteBlock(
    id: 'context-menu-table',
    pageId: 'page-1',
    type: 'table',
    data: const {
      'table_rows': [
        ['A', 'B'],
        ['C', 'D'],
        ['E', 'F'],
      ],
      'table_direction': 'ltr',
    },
    orderIndex: 0,
    createdAt: now,
    updatedAt: now,
  );
}

Widget _host(
  NoteUnifiedEditor child, {
  Locale locale = const Locale('ar'),
}) => MaterialApp(
      locale: locale,
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: Scaffold(body: SingleChildScrollView(child: child)),
    );

NoteBlock _snapshot(GlobalKey<NoteUnifiedEditorState> key) =>
    key.currentState!.snapshotBlocks().singleWhere((block) => block.id == 'context-menu-table');

List<List<String>> _rows(GlobalKey<NoteUnifiedEditorState> key) {
  final raw = _snapshot(key).data['table_rows'] as List;
  return raw.map((row) => (row as List).map((cell) => cell.toString()).toList()).toList();
}

Future<void> _openCellMenu(WidgetTester tester, int row, int column) async {
  await tester.longPress(find.byKey(ValueKey('note-table-cell-context-menu-table-$row-$column')));
  await tester.pumpAndSettle();
}

Future<void> _tapMenuAction(WidgetTester tester, String title) async {
  final finder = find.text(title);
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({
      'observant_confirm_delete_table_row_v1': false,
      'observant_confirm_delete_table_column_v1': false,
    });
  });

  testWidgets('long-press menu exposes row and column actions', (tester) async {
    final editorKey = GlobalKey<NoteUnifiedEditorState>();
    await tester.pumpWidget(_host(NoteUnifiedEditor(
      key: editorKey,
      pageId: 'page-1',
      blocks: [_tableBlock()],
      textDirection: TextDirection.ltr,
    )));
    await tester.pumpAndSettle();

    await _openCellMenu(tester, 0, 0);
    expect(find.text('إضافة صف أعلى'), findsOneWidget);
    expect(find.text('إضافة صف أسفل'), findsOneWidget);
    expect(find.text('تحريك الصف للأعلى'), findsOneWidget);
    expect(find.text('تحريك الصف للأسفل'), findsOneWidget);
    expect(find.text('حذف الصف'), findsOneWidget);
    expect(find.text('إضافة عمود إلى اليسار'), findsOneWidget);
    expect(find.text('إضافة عمود إلى اليمين'), findsOneWidget);
    expect(find.text('تحريك العمود لليسار'), findsOneWidget);
    expect(find.text('تحريك العمود لليمين'), findsOneWidget);
    expect(find.text('حذف العمود'), findsOneWidget);
  });

  testWidgets('long press on a rendered table cell opens row actions without an internal editor', (tester) async {
    final editorKey = GlobalKey<NoteUnifiedEditorState>();
    await tester.pumpWidget(_host(NoteUnifiedEditor(
      key: editorKey,
      pageId: 'page-1',
      blocks: [_tableBlock()],
      textDirection: TextDirection.ltr,
    )));
    await tester.pumpAndSettle();

    expect(find.byType(TextField), findsNothing);
    await _openCellMenu(tester, 0, 0);
    await tester.pumpAndSettle();

    expect(find.text('إضافة صف أعلى'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(_rows(editorKey), [
      ['A', 'B'],
      ['C', 'D'],
      ['E', 'F'],
    ]);
  });

  testWidgets('menu labels follow the app locale while table layout direction stays independent', (tester) async {
    final block = _tableBlock();
    final editorKey = GlobalKey<NoteUnifiedEditorState>();
    await tester.pumpWidget(_host(
      NoteUnifiedEditor(
        key: editorKey,
        pageId: 'page-1',
        blocks: [block],
        textDirection: TextDirection.ltr,
      ),
      locale: const Locale('en'),
    ));
    await tester.pumpAndSettle();

    await tester.longPress(
      find.byKey(const ValueKey('note-table-cell-context-menu-table-0-0')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Insert row above'), findsOneWidget);
    expect(find.text('Insert column to the left'), findsOneWidget);
    expect(find.byType(Table).first, findsOneWidget);
    expect(tester.widget<Table>(find.byType(Table).first).textDirection, TextDirection.ltr);
  });

  testWidgets('menu actions add, move and delete the row selected by long press', (tester) async {
    final editorKey = GlobalKey<NoteUnifiedEditorState>();
    await tester.pumpWidget(_host(NoteUnifiedEditor(
      key: editorKey,
      pageId: 'page-1',
      blocks: [_tableBlock()],
      textDirection: TextDirection.ltr,
    )));
    await tester.pumpAndSettle();

    await _openCellMenu(tester, 1, 0);
    await _tapMenuAction(tester, 'إضافة صف أعلى');
    expect(_rows(editorKey), [
      ['A', 'B'],
      ['', ''],
      ['C', 'D'],
      ['E', 'F'],
    ]);

    await _openCellMenu(tester, 2, 0);
    await _tapMenuAction(tester, 'تحريك الصف للأسفل');
    expect(_rows(editorKey)[2], ['E', 'F']);
    expect(_rows(editorKey)[3], ['C', 'D']);

    await _openCellMenu(tester, 2, 0);
    await _tapMenuAction(tester, 'حذف الصف');
    expect(_rows(editorKey), [
      ['A', 'B'],
      ['', ''],
      ['C', 'D'],
    ]);
  });

  testWidgets('menu toggles header styling and persists physical column alignment', (tester) async {
    final editorKey = GlobalKey<NoteUnifiedEditorState>();
    await tester.pumpWidget(_host(NoteUnifiedEditor(
      key: editorKey,
      pageId: 'page-1',
      blocks: [_tableBlock()],
      textDirection: TextDirection.ltr,
    )));
    await tester.pumpAndSettle();

    await _openCellMenu(tester, 0, 0);
    await _tapMenuAction(tester, 'جعل الصف الأول عنواناً');
    expect(_snapshot(editorKey).data['table_has_header'], isTrue);
    expect(find.byType(TextField), findsNothing, reason: 'settings actions should not unexpectedly activate a cell');

    await _openCellMenu(tester, 1, 1);
    await _tapMenuAction(tester, 'محاذاة العمود لليمين');
    expect(_snapshot(editorKey).data['table_alignments'], ['', 'right']);
    expect(find.byType(TextField), findsNothing, reason: 'alignment changes should not summon the keyboard');

    await _openCellMenu(tester, 0, 0);
    expect(find.text('إلغاء صف العناوين'), findsOneWidget);
  });

  testWidgets('moving and deleting columns preserves the matching alignment metadata', (tester) async {
    final block = _tableBlock().copyWith(
      data: const {
        'table_rows': [
          ['A', 'B', 'C'],
          ['D', 'E', 'F'],
          ['G', 'H', 'I'],
        ],
        'table_alignments': ['left', 'center', 'right'],
        'table_direction': 'ltr',
      },
    );
    final editorKey = GlobalKey<NoteUnifiedEditorState>();
    await tester.pumpWidget(_host(NoteUnifiedEditor(
      key: editorKey,
      pageId: 'page-1',
      blocks: [block],
      textDirection: TextDirection.ltr,
    )));
    await tester.pumpAndSettle();

    await _openCellMenu(tester, 0, 1);
    await _tapMenuAction(tester, 'تحريك العمود لليمين');
    expect(_rows(editorKey).first, ['A', 'C', 'B']);
    expect(_snapshot(editorKey).data['table_alignments'], ['left', 'right', 'center']);

    await _openCellMenu(tester, 0, 1);
    await _tapMenuAction(tester, 'حذف العمود');
    expect(_rows(editorKey).first, ['A', 'B']);
    expect(_snapshot(editorKey).data['table_alignments'], ['left', 'center']);
  });
}
