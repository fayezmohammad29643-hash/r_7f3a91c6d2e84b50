import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/utils/note_table_model.dart';

void main() {
  group('NoteTableModel', () {
    test('creates a rectangular default table', () {
      final rows = NoteTableModel.empty();
      expect(rows.length, 3);
      expect(rows.every((row) => row.length == 3), isTrue);
    });

    test('normalizes malformed and ragged JSON without losing cell text', () {
      final rows = NoteTableModel.normalize([
        ['Header', 12],
        ['Body'],
        'not a row',
      ]);
      expect(rows, [
        ['Header', '12'],
        ['Body', ''],
      ]);
    });

    test('bounds rows and columns from persisted data', () {
      final rows = NoteTableModel.normalize(
        List.generate(NoteTableModel.maxRows + 5,
            (_) => List<String>.filled(NoteTableModel.maxColumns + 3, 'x')),
      );
      expect(rows.length, NoteTableModel.maxRows);
      expect(rows.first.length, NoteTableModel.maxColumns);
    });

    test('inserts, removes, and moves a selected row without losing cell data', () {
      final rows = [
        ['A1', 'A2'],
        ['B1', 'B2'],
        ['C1', 'C2'],
      ];

      final inserted = NoteTableModel.insertRow(rows, 1);
      expect(inserted, [
        ['A1', 'A2'],
        ['', ''],
        ['B1', 'B2'],
        ['C1', 'C2'],
      ]);
      expect(NoteTableModel.removeRowAt(inserted, 2), [
        ['A1', 'A2'],
        ['', ''],
        ['C1', 'C2'],
      ]);
      expect(NoteTableModel.moveRow(rows, 0, 2), [
        ['B1', 'B2'],
        ['C1', 'C2'],
        ['A1', 'A2'],
      ]);
    });

    test('inserts, removes, and moves a selected column without losing cell data', () {
      final rows = [
        ['A1', 'A2', 'A3'],
        ['B1', 'B2', 'B3'],
      ];

      expect(NoteTableModel.insertColumn(rows, 1), [
        ['A1', '', 'A2', 'A3'],
        ['B1', '', 'B2', 'B3'],
      ]);
      expect(NoteTableModel.removeColumnAt(rows, 1), [
        ['A1', 'A3'],
        ['B1', 'B3'],
      ]);
      expect(NoteTableModel.moveColumn(rows, 0, 2), [
        ['A2', 'A3', 'A1'],
        ['B2', 'B3', 'B1'],
      ]);
    });

    test('does not exceed structural limits when inserting at a selected index', () {
      final fullRows = List.generate(
        NoteTableModel.maxRows,
        (index) => ['$index', 'cell'],
      );
      final fullColumns = List.generate(
        2,
        (_) => List<String>.filled(NoteTableModel.maxColumns, 'x'),
      );
      expect(NoteTableModel.insertRow(fullRows, 0).length, NoteTableModel.maxRows);
      expect(NoteTableModel.insertColumn(fullColumns, 0).first.length, NoteTableModel.maxColumns);
    });

    test('adds and removes rows and columns within safe limits', () {
      var rows = NoteTableModel.empty(rows: 2, columns: 2);
      rows = NoteTableModel.addRow(rows);
      rows = NoteTableModel.addColumn(rows);
      expect(rows.length, 3);
      expect(rows.first.length, 3);

      rows = NoteTableModel.removeLastRow(rows);
      rows = NoteTableModel.removeLastColumn(rows);
      expect(rows.length, 2);
      expect(rows.first.length, 2);

      expect(NoteTableModel.removeLastRow(rows).length, 2);
      expect(NoteTableModel.removeLastColumn(rows).first.length, 2);
    });
  });
}
