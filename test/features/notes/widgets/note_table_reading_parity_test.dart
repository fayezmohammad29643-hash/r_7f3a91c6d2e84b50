import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/models/note_block.dart';
import 'package:observant/features/notes/widgets/note_reading_view.dart';

NoteBlock _tableBlock({
  required String id,
  required Map<String, dynamic> data,
}) {
  final now = DateTime.utc(2026, 12, 4);
  return NoteBlock(
    id: id,
    pageId: 'page-1',
    type: 'table',
    data: data,
    orderIndex: 0,
    createdAt: now,
    updatedAt: now,
  );
}

Widget _host(NoteReadingView view) => MaterialApp(
      home: Scaffold(body: view),
    );

void main() {
  testWidgets('a table without header metadata does not promote its first row in Reading View', (tester) async {
    await tester.pumpWidget(_host(NoteReadingView(
      isArabic: false,
      blocks: [
        _tableBlock(
          id: 'plain-reading-table',
          data: const {
            'table_rows': [
              ['Data A', 'Data B'],
              ['Value A', 'Value B'],
            ],
            'table_has_header': false,
            'table_alignments': ['center', 'right'],
            'table_direction': 'ltr',
          },
        ),
      ],
    )));
    await tester.pumpAndSettle();

    final firstCell = tester.widget<Text>(
      find.byKey(const ValueKey('note-reading-table-cell-plain-reading-table-0-0')),
    );
    final secondColumnCell = tester.widget<Text>(
      find.byKey(const ValueKey('note-reading-table-cell-plain-reading-table-0-1')),
    );
    final table = tester.widget<Table>(find.byType(Table));
    expect(firstCell.style?.fontWeight, FontWeight.normal);
    expect(firstCell.textAlign, TextAlign.center);
    expect(secondColumnCell.textAlign, TextAlign.right);
    expect(table.textDirection, TextDirection.ltr);
  });

  testWidgets('Reading View styles the first row as a header only when enabled and preserves RTL layout', (tester) async {
    await tester.pumpWidget(_host(NoteReadingView(
      isArabic: false,
      blocks: [
        _tableBlock(
          id: 'header-reading-table',
          data: const {
            'table_rows': [
              ['عنوان', 'القيمة'],
              ['أ', '١'],
            ],
            'table_has_header': true,
            'table_alignments': ['right', 'center'],
            'table_direction': 'rtl',
          },
        ),
      ],
    )));
    await tester.pumpAndSettle();

    final header = tester.widget<Text>(
      find.byKey(const ValueKey('note-reading-table-cell-header-reading-table-0-0')),
    );
    final body = tester.widget<Text>(
      find.byKey(const ValueKey('note-reading-table-cell-header-reading-table-1-0')),
    );
    final table = tester.widget<Table>(find.byType(Table));
    expect(header.style?.fontWeight, FontWeight.w700);
    expect(body.style?.fontWeight, FontWeight.normal);
    expect(header.textAlign, TextAlign.right);
    expect(table.textDirection, TextDirection.rtl);
  });
}
