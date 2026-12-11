import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/utils/note_table_model.dart';

void main() {
  group('NoteTableModel adversarial normalization', () {
    test('normalizes empty, null, scalar and mixed nested input deterministically', () {
      for (final input in <Object?>[
        null,
        '',
        42,
        <Object?>[],
        <Object?>['not a row', null, 7],
        <Object?>[
          <Object?>['', null, 7, true],
          'ignored row',
          <Object?>['مرحبا', <String, Object?>{'unexpected': 'map'}],
          <Object?>[],
        ],
      ]) {
        final normalized = NoteTableModel.normalize(input);
        expect(
          normalized.length,
          inInclusiveRange(NoteTableModel.minRows, NoteTableModel.maxRows),
        );
        expect(
          normalized.every((row) =>
              row.length == normalized.first.length &&
              row.length >= NoteTableModel.minColumns &&
              row.length <= NoteTableModel.maxColumns),
          isTrue,
        );
        expect(normalized.expand((row) => row), everyElement(isA<String>()));
      }
    });

    test('repeated adversarial structural edits stay rectangular and bounded', () {
      var rows = <List<String>>[
        ['r0c0', 'r0c1', 'r0c2'],
        ['r1c0', 'r1c1', 'r1c2'],
        ['r2c0', 'r2c1', 'r2c2'],
      ];

      for (var step = 0; step < 360; step++) {
        final input = rows;
        final before = rows.map((row) => List<String>.of(row)).toList();
        final rowCount = rows.length;
        final columnCount = rows.first.length;
        switch (step % 8) {
          case 0:
            rows = NoteTableModel.addRow(input);
            break;
          case 1:
            rows = NoteTableModel.insertRow(input, step % (rowCount + 1));
            break;
          case 2:
            rows = NoteTableModel.removeRowAt(input, step % rowCount);
            break;
          case 3:
            rows = NoteTableModel.moveRow(
              input,
              step % rowCount,
              (step + 1) % rowCount,
            );
            break;
          case 4:
            rows = NoteTableModel.addColumn(input);
            break;
          case 5:
            rows = NoteTableModel.insertColumn(
              input,
              step % (columnCount + 1),
            );
            break;
          case 6:
            rows = NoteTableModel.removeColumnAt(input, step % columnCount);
            break;
          case 7:
            rows = NoteTableModel.moveColumn(
              input,
              step % columnCount,
              (step + 1) % columnCount,
            );
            break;
        }

        expect(input, before, reason: 'operation $step mutated its input');
        expect(rows.length, inInclusiveRange(
          NoteTableModel.minRows,
          NoteTableModel.maxRows,
        ));
        expect(rows.first.length, inInclusiveRange(
          NoteTableModel.minColumns,
          NoteTableModel.maxColumns,
        ));
        expect(
          rows.every((row) => row.length == rows.first.length),
          isTrue,
          reason: 'rectangular invariant failed after structural operation $step',
        );
      }
    });

    test('a maximum-sized table remains capped under repeated inserts', () {
      final rows = NoteTableModel.empty(
        rows: NoteTableModel.maxRows,
        columns: NoteTableModel.maxColumns,
      );
      final afterRowInsert = NoteTableModel.insertRow(rows, 0);
      final afterColumnInsert = NoteTableModel.insertColumn(rows, 0);

      expect(afterRowInsert, hasLength(NoteTableModel.maxRows));
      expect(afterColumnInsert.first, hasLength(NoteTableModel.maxColumns));
      expect(afterColumnInsert.every(
        (row) => row.length == NoteTableModel.maxColumns,
      ), isTrue);
      expect(rows, hasLength(NoteTableModel.maxRows));
      expect(rows.first, hasLength(NoteTableModel.maxColumns));
    });
  });
}
