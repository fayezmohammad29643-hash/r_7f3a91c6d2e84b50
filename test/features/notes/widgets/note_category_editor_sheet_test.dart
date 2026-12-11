import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/models/note_category.dart';
import 'package:observant/features/notes/widgets/note_category_editor_sheet.dart';

NoteCategory _category({String? coverPath}) {
  final now = DateTime(2026, 12, 6);
  return NoteCategory(
    id: 'category-cover-test',
    name: 'Research',
    description: 'Reference material',
    coverLocalPath: coverPath,
    createdAt: now,
    updatedAt: now,
  );
}

Future<NoteCategoryDraft?> _openAndSave(
  WidgetTester tester, {
  required NoteCategory category,
  required bool removeCover,
}) async {
  NoteCategoryDraft? result;
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: ElevatedButton(
              onPressed: () async {
                result = await NoteCategoryEditorSheet.show(
                  context,
                  category: category,
                  accentColor: Colors.teal,
                  isArabic: false,
                );
              },
              child: const Text('Open editor'),
            ),
          ),
        ),
      ),
    ),
  );

  await tester.tap(find.text('Open editor'));
  await tester.pumpAndSettle();
  if (removeCover) {
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
  }
  await tester.ensureVisible(find.text('Save changes'));
  await tester.tap(find.text('Save changes'));
  await tester.pumpAndSettle();
  return result;
}

void main() {
  group('NoteCategoryEditorSheet cover editing', () {
    testWidgets('keeps the existing cover when the editor is saved unchanged', (tester) async {
      const existingCover = '/app/notes/category_covers/research-cover.png';
      final draft = await _openAndSave(
        tester,
        category: _category(coverPath: existingCover),
        removeCover: false,
      );

      expect(draft, isNotNull);
      expect(draft!.coverLocalPath, existingCover);
      expect(draft.name, 'Research');
      expect(draft.description, 'Reference material');
    });

    testWidgets('persists an explicit cover removal in the returned draft', (tester) async {
      final draft = await _openAndSave(
        tester,
        category: _category(coverPath: '/app/notes/category_covers/research-cover.png'),
        removeCover: true,
      );

      expect(draft, isNotNull);
      expect(draft!.coverLocalPath, isNull);
    });
  });
}
