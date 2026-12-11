import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/utils/note_paired_character_behavior.dart';

void main() {
  group('NotePairedCharacterBehavior', () {
    test('inserts the matching bracket and keeps the caret inside', () {
      final edit = NotePairedCharacterBehavior.detect(
        previousText: 'hello',
        currentText: 'hello(',
        caretOffset: 6,
        isCodeContext: false,
      );

      expect(edit, isNotNull);
      expect(edit!.kind, NotePairedCharacterEditKind.insertClosing);
      expect(edit.insertedText, ')');
      expect(edit.editOffset, 6);
      expect(edit.selectionOffset, 6);
    });

    test('supports square and curly brackets', () {
      final cases = <String, String>{'[': ']', '{': '}'};
      for (final entry in cases.entries) {
        final edit = NotePairedCharacterBehavior.detect(
          previousText: 'x',
          currentText: 'x${entry.key}',
          caretOffset: 2,
          isCodeContext: false,
        );
        expect(edit?.insertedText, entry.value);
      }
    });

    test('wraps selected Arabic or English text and leaves caret inside', () {
      final edit = NotePairedCharacterBehavior.detect(
        previousText: 'العلم نور',
        currentText: '(',
        caretOffset: 1,
        isCodeContext: false,
      );

      expect(edit, isNotNull);
      expect(edit!.kind, NotePairedCharacterEditKind.wrapSelection);
      expect(edit.insertedText, 'العلم نور)');
      expect(edit.editOffset, 1);
      expect(edit.selectionOffset, 10);
    });

    test('skips an existing closing bracket instead of duplicating it', () {
      final edit = NotePairedCharacterBehavior.detect(
        previousText: '()',
        currentText: '())',
        caretOffset: 2,
        isCodeContext: false,
      );

      expect(edit, isNotNull);
      expect(edit!.kind, NotePairedCharacterEditKind.skipExistingClosing);
      expect(edit.editOffset, 1);
      expect(edit.selectionOffset, 2);
    });

    test('deletes both characters when backspacing inside an empty pair', () {
      final edit = NotePairedCharacterBehavior.detect(
        previousText: '()',
        currentText: ')',
        caretOffset: 0,
        isCodeContext: false,
      );

      expect(edit, isNotNull);
      expect(edit!.kind, NotePairedCharacterEditKind.deleteMatchingPair);
      expect(edit.editOffset, 0);
      expect(edit.selectionOffset, 0);
    });

    test('pairs straight and Arabic-style quotation marks', () {
      final straight = NotePairedCharacterBehavior.detect(
        previousText: '',
        currentText: '"',
        caretOffset: 1,
        isCodeContext: false,
      );
      final guillemet = NotePairedCharacterBehavior.detect(
        previousText: '',
        currentText: '«',
        caretOffset: 1,
        isCodeContext: false,
      );

      expect(straight?.insertedText, '"');
      expect(guillemet?.insertedText, '»');
    });

    test('skips over an existing quote without duplicating it', () {
      final edit = NotePairedCharacterBehavior.detect(
        previousText: '""',
        currentText: '"""',
        caretOffset: 2,
        isCodeContext: false,
      );

      expect(edit, isNotNull);
      expect(edit!.kind, NotePairedCharacterEditKind.skipExistingClosing);
      expect(edit.selectionOffset, 2);
    });

    test('does not auto-pair apostrophes inside words', () {
      final edit = NotePairedCharacterBehavior.detect(
        previousText: 'don',
        currentText: "don'",
        caretOffset: 4,
        isCodeContext: false,
      );

      expect(edit, isNull);
    });

    test('does not change text inside code blocks or inline code', () {
      final edit = NotePairedCharacterBehavior.detect(
        previousText: 'print',
        currentText: 'print(',
        caretOffset: 6,
        isCodeContext: true,
      );

      expect(edit, isNull);
    });

    test('leaves multi-character paste or IME composition untouched', () {
      final edit = NotePairedCharacterBehavior.detect(
        previousText: 'value',
        currentText: 'value()',
        caretOffset: 7,
        isCodeContext: false,
      );

      expect(edit, isNull);
    });

    test('does not wrap an embed placeholder', () {
      final edit = NotePairedCharacterBehavior.detect(
        previousText: 'before\uFFFCafter',
        currentText: '(',
        caretOffset: 1,
        isCodeContext: false,
      );

      expect(edit, isNull);
    });
  });
}
