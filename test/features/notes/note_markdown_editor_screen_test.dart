import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:observant/features/notes/data/note_file_store.dart';
import 'package:observant/features/notes/data/notes_repository.dart';
import 'package:observant/features/notes/models/note_attachment.dart';
import 'package:observant/features/notes/models/note_category.dart';
import 'package:observant/features/notes/models/note_page.dart';
import 'package:observant/features/notes/models/note_revision.dart';
import 'package:observant/features/notes/markdown/note_markdown_ast.dart';
import 'package:observant/features/notes/screens/note_markdown_editor_screen.dart';
import 'package:observant/features/notes/screens/note_page_editor_screen.dart';

void main() {
  group('NoteMarkdownEditorScreen', () {
    late _MemoryNotesRepository repository;
    late NoteCategory category;

    setUp(() {
      repository = _MemoryNotesRepository();
      repository.failMarkdownSave = false;
      category = NoteCategory(
        id: NoteCategory.defaultJournalId,
        name: NoteCategory.defaultJournalName,
        createdAt: DateTime.utc(2026, 12, 10),
        updatedAt: DateTime.utc(2026, 12, 10),
      );
    });

    Future<void> openEditor(
      WidgetTester tester, {
      NotePage? page,
      NoteMarkdownImagePicker? pickImage,
      NoteMarkdownFilePicker? pickFile,
      NoteMarkdownImageStore? storeImage,
      NoteMarkdownPlatformFileStore? storePlatformFile,
      String? initialAnchorId,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          home: NoteMarkdownEditorScreen(
            category: category,
            page: page,
            repository: repository,
            pickImage: pickImage,
            pickFile: pickFile,
            storeImage: storeImage,
            storePlatformFile: storePlatformFile,
            initialAnchorId: initialAnchorId,
          ),
        ),
      );
      final editorFinder = find.byKey(
        const ValueKey<String>('note-markdown-content-field'),
      );
      for (var attempt = 0; attempt < 8; attempt++) {
        await tester.pump();
        if (editorFinder.evaluate().isNotEmpty) return;
      }
      fail('Markdown editor did not finish loading.');
    }

    testWidgets('offers Markdown and bundle transfer actions', (tester) async {
      await openEditor(tester);
      await tester.tap(find.byTooltip('Note options'));
      await tester.pumpAndSettle();
      expect(find.text('Export Markdown'), findsOneWidget);
      expect(find.text('Export Observant bundle'), findsOneWidget);
      expect(find.text('Import Markdown'), findsOneWidget);
      expect(find.text('Import Observant bundle'), findsOneWidget);
    });

    testWidgets('opens the editor at the requested Markdown anchor', (
      tester,
    ) async {
      final now = DateTime.utc(2026, 12, 10);
      final page = NotePage(
        id: 'markdown-anchor-navigation-page',
        categoryId: category.id,
        title: 'Anchor navigation',
        contentMd: 'First paragraph.\n\nSecond paragraph.\n^target-section',
        contentVersion: 1,
        createdAt: now,
        updatedAt: now,
      );
      repository.page = page;

      await openEditor(tester, page: page, initialAnchorId: 'target-section');

      final field = tester.widget<TextField>(
        find.byKey(const ValueKey<String>('note-markdown-content-field')),
      );
      // The unified surface keeps the complete canonical source editable.
      expect(field.controller!.text, page.contentMd);
      expect(
        field.controller!.selection.extentOffset,
        page.contentMd.indexOf('^target-section') + '^target-section'.length,
      );
      expect(repository.savedBodies, isEmpty);
    });

    testWidgets(
      'edits a callout through its UI and autosaves the source across reopen',
      (tester) async {
        const original =
            'Before\n\n> [!NOTE] Original\n> Existing body\n\nAfter';
        const expected =
            'Before\n\n> [!NOTE] Original\n'
            '> Saved **callout** content\n\nAfter';
        final now = DateTime.utc(2026, 12, 10);
        final page = NotePage(
          id: 'markdown-interactive-callout-persistence',
          categoryId: category.id,
          title: 'Interactive callout persistence',
          contentMd: original,
          contentVersion: 1,
          createdAt: now,
          updatedAt: now,
        );
        repository.page = page;

        await openEditor(tester, page: page);
        await tester.tap(
          find.byKey(const ValueKey<String>('callout-edit-menu')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Edit content'));
        await tester.pumpAndSettle();
        final calloutContentField = find.byKey(
          const ValueKey<String>('callout-content-field'),
        );
        await tester.enterText(
          calloutContentField,
          'Saved **callout** content',
        );
        expect(
          tester.widget<TextField>(calloutContentField).controller!.text,
          'Saved **callout** content',
        );
        await tester.tap(find.byKey(const ValueKey<String>('callout-save')));
        await tester.pumpAndSettle();
        final dynamic liveEditorController = tester
            .widget<TextField>(
              find.byKey(const ValueKey<String>('note-markdown-content-field')),
            )
            .controller;
        expect(liveEditorController.projection.source, expected);
        await tester.pump(const Duration(milliseconds: 700));
        for (var attempt = 0; attempt < 8; attempt++) {
          await tester.pump();
          if (repository.page?.contentMd == expected) break;
        }

        expect(repository.page?.contentMd, expected);
        await tester.pumpWidget(const SizedBox.shrink());
        await openEditor(tester, page: repository.page);

        final field = tester.widget<TextField>(
          find.byKey(const ValueKey<String>('note-markdown-content-field')),
        );
        expect(field.controller?.text, contains('Saved callout content'));
        expect(field.controller?.text, isNot(contains('**')));
        expect(repository.page?.contentMd, expected);
      },
    );

    testWidgets(
      'code block body autosaves exact Markdown and survives editor reopen',
      (tester) async {
        const original = 'Before\n\n~~~dart\nprint(1);\n~~~\n\nAfter';
        const expected = 'Before\n\n~~~dart\nprint(2);\n~~~\n\nAfter';
        final now = DateTime.utc(2026, 12, 10);
        final page = NotePage(
          id: 'markdown-code-block-persistence',
          categoryId: category.id,
          title: 'Code block persistence',
          contentMd: original,
          contentVersion: 1,
          createdAt: now,
          updatedAt: now,
        );
        repository.page = page;

        await openEditor(tester, page: page);
        final fieldFinder = find.byKey(
          const ValueKey<String>('note-markdown-content-field'),
        );
        await tester.tap(find.byKey(const ValueKey<String>('edit-code-block')));
        await tester.pumpAndSettle();

        final editingController = tester
            .widget<TextField>(fieldFinder)
            .controller!;
        final bodyStart = editingController.text.indexOf('print(1);');
        final bodyEnd = bodyStart + 'print(1);\n'.length;
        final updatedText = editingController.text.replaceRange(
          bodyStart,
          bodyEnd,
          'print(2);\n',
        );
        editingController.value = TextEditingValue(
          text: updatedText,
          selection: TextSelection.collapsed(
            offset: bodyStart + 'print(2);'.length,
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 700));
        for (var attempt = 0; attempt < 8; attempt++) {
          await tester.pump();
          if (repository.page?.contentMd == expected) break;
        }

        expect(repository.page?.contentMd, expected);
        await tester.pumpWidget(const SizedBox.shrink());
        await openEditor(tester, page: repository.page);

        final reopenedField = tester.widget<TextField>(fieldFinder);
        expect(reopenedField.controller?.text, expected);
        expect(repository.page?.contentMd, expected);
      },
    );

    testWidgets('edits source Markdown and autosaves to the repository', (
      tester,
    ) async {
      await openEditor(tester);
      const markdown = '# Heading\n\nمرحبا 👋 **Observant**.';
      await tester.enterText(
        find.byKey(const ValueKey<String>('note-markdown-content-field')),
        markdown,
      );
      await tester.pump(const Duration(milliseconds: 700));
      for (var attempt = 0; attempt < 8; attempt++) {
        await tester.pump();
        if (repository.page?.contentMd == markdown) break;
      }

      expect(repository.page, isNotNull);
      expect(repository.page!.contentMd, markdown);
      expect(repository.page!.contentVersion, 1);
      expect(repository.savedBodies, isEmpty);
    });

    testWidgets(
      'edits a GFM table as Markdown source and autosaves the exact text',
      (tester) async {
        await openEditor(tester);
        const markdown =
            '| Item | Quantity |\n| --- | ---: |\n| Notebook | 2 |';
        final fieldFinder = find.byKey(
          const ValueKey<String>('note-markdown-content-field'),
        );
        await tester.enterText(fieldFinder, markdown);
        await tester.pump(const Duration(milliseconds: 700));
        for (var attempt = 0; attempt < 8; attempt++) {
          await tester.pump();
          if (repository.page?.contentMd == markdown) break;
        }

        expect(repository.page?.contentMd, markdown);
        expect(
          tester.widget<TextField>(fieldFinder).controller!.text,
          markdown,
        );
      },
    );
    testWidgets(
      'table operations undo and redo as one source history and survive reopen',
      (tester) async {
        const original =
            'before\n\n'
            '| Name | Value |\n'
            '| --- | ---: |\n'
            '| A | 1 |\n'
            '| B | 2 |'
            '\n\nafter\n\nTail.';
        const expected =
            'before\n\n'
            '| Name |  | Value |\n'
            '| :---: | --- | ---: |\n'
            '| A |  | 9 \\| 10<br>مرحبا 👋 |\n'
            '| B |  | 2 |'
            '\n\nafter\n\nTail.';
        final now = DateTime.utc(2026, 12, 10);
        final page = NotePage(
          id: 'markdown-interactive-table-persistence',
          categoryId: category.id,
          title: 'Interactive table persistence',
          contentMd: original,
          contentVersion: 1,
          createdAt: now,
          updatedAt: now,
        );
        repository.page = page;

        await openEditor(tester, page: page);
        await tester.tap(find.byTooltip('Edit table'));
        await tester.pump();
        await tester.tap(
          find.byKey(const ValueKey<String>('interactive-table-cell-1-1')),
        );
        await tester.pump();

        final fieldFinder = find.byKey(
          const ValueKey<String>('note-markdown-content-field'),
        );
        final fieldController = tester
            .widget<TextField>(fieldFinder)
            .controller!;
        final selection = fieldController.selection;
        expect(selection.isCollapsed, isFalse);
        const cellEntry = '9 | 10\nمرحبا 👋';
        const serializedCell = '9 \\| 10<br>مرحبا 👋';
        final replaced = fieldController.text.replaceRange(
          selection.start,
          selection.end,
          cellEntry,
        );
        fieldController.value = TextEditingValue(
          text: replaced,
          selection: TextSelection.collapsed(
            offset: selection.start + cellEntry.length,
          ),
        );
        await tester.pump();
        expect(fieldController.text, contains('| A | ${serializedCell} |'));

        final addRowButton = find.text('Add row below');
        await tester.ensureVisible(addRowButton);
        await tester.tap(addRowButton);
        await tester.pump();
        expect(fieldController.text, contains('|  |  |'));

        final addedRowCell = find.byKey(
          const ValueKey<String>('interactive-table-cell-2-0'),
        );
        await tester.ensureVisible(addedRowCell);
        await tester.tap(addedRowCell);
        await tester.pump();

        final deleteRowButton = find.text('Delete row');
        await tester.ensureVisible(deleteRowButton);
        await tester.tap(deleteRowButton);
        await tester.pump();
        expect(fieldController.text, isNot(contains('|  |  |')));

        final addColumnButton = find.text('Add column');
        await tester.ensureVisible(addColumnButton);
        await tester.tap(addColumnButton);
        await tester.pump();
        expect(fieldController.text, contains('| Name |  | Value |'));

        final alignmentButton = find.byTooltip('Column alignment');
        await tester.ensureVisible(alignmentButton);
        await tester.tap(alignmentButton);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Align center'));
        await tester.pump();
        expect(fieldController.text, contains('| :---: | --- | ---: |'));
        expect(fieldController.text, contains('| A |  | ${serializedCell} |'));

        tester.view.viewInsets = const FakeViewPadding(bottom: 300);
        await tester.pump();
        final undoButton = find.byTooltip('Undo');
        final redoButton = find.byTooltip('Redo');
        for (var index = 0; index < 5; index++) {
          await tester.ensureVisible(undoButton);
          await tester.tap(undoButton);
          await tester.pump();
        }
        expect(fieldController.text, original);

        for (var index = 0; index < 5; index++) {
          await tester.ensureVisible(redoButton);
          await tester.tap(redoButton);
          await tester.pump();
        }
        expect(fieldController.text, expected);

        await tester.pump(const Duration(milliseconds: 700));
        for (var attempt = 0; attempt < 8; attempt++) {
          await tester.pump();
          if (repository.page?.contentMd == expected) break;
        }
        expect(repository.page?.contentMd, expected);
        expect(repository.savedBodies, contains(expected));

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await openEditor(tester, page: repository.page);
        final reopenedField = tester.widget<TextField>(
          find.byKey(const ValueKey<String>('note-markdown-content-field')),
        );
        expect(reopenedField.controller!.text, expected);
      },
    );

    testWidgets(
      'persists a complete Phase 4 composite Markdown document and restores it after reopen',
      (tester) async {
        const composite = r'''
# Phase 4 Acceptance

فقرة عربية RTL قبل العناصر. Mixed English and العربية. [عنوان داخلي](#phase-4-acceptance) و[رابط خارجي](https://example.com).

| العنصر | القيمة |
| --- | ---: |
| الجدول | ٢ |

> [!NOTE] تنبيه تكاملي
> محتوى عربي **محفوظ**.
> سطر ثانٍ يبقى كما هو.

معادلة داخل النص $x^2 + y^2$.

$$
\frac{a}{b} + \sqrt{x}
$$

~~~mermaid title=acceptance
flowchart TD
  A --> B
~~~

~~~dart title=acceptance
void main() {
  print('phase4');
}
~~~

<details open>
<summary>Toggle محفوظ</summary>

محتوى Toggle لا يجوز فقدانه.
</details>

![مرفق](observant-attachment://attachment_1)

^phase-4-acceptance
''';
        final now = DateTime.utc(2026, 12, 10);
        repository.page = NotePage(
          id: 'markdown-phase4-composite-persistence',
          categoryId: category.id,
          title: 'Phase 4 composite persistence',
          contentMd: '',
          contentVersion: 1,
          createdAt: now,
          updatedAt: now,
        );

        repository.failMarkdownSave = true;
        await openEditor(tester, page: repository.page);
        final fieldFinder = find.byKey(
          const ValueKey<String>('note-markdown-content-field'),
        );
        await tester.enterText(fieldFinder, composite);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 700));
        for (var attempt = 0; attempt < 4; attempt++) {
          await tester.pump(const Duration(milliseconds: 50));
        }

        expect(repository.page?.contentMd, isEmpty);
        expect(repository.savedBodies, isEmpty);
        final failedSaveController =
            tester.widget<TextField>(fieldFinder).controller as dynamic;
        expect(failedSaveController.projection.source, composite);

        // A transient persistence failure must retry the exact canonical source.
        repository.failMarkdownSave = false;
        await tester.pump(const Duration(milliseconds: 700));
        for (var attempt = 0; attempt < 12; attempt++) {
          await tester.pump(const Duration(milliseconds: 50));
          if (repository.page?.contentMd == composite) break;
        }

        expect(repository.page?.contentMd, composite);
        expect(repository.savedBodies, contains(composite));

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await openEditor(tester, page: repository.page);

        final reopenedField = tester.widget<TextField>(fieldFinder);
        final dynamic reopenedController = reopenedField.controller;
        expect(reopenedController.projection.source, composite);
        expect(reopenedController.projection.document.source, composite);
        expect(
          reopenedController.projection.document.references.any(
            (reference) =>
                reference.targetId == 'phase-4-acceptance' &&
                reference.type == NoteMarkdownReferenceType.anchor,
          ),
          isTrue,
        );
        expect(find.byTooltip('Edit table'), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('edit-mermaid')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('edit-code-block')),
          findsOneWidget,
        );
        expect(repository.page?.contentMd, composite);
      },
    );

    testWidgets('Undo and Redo restore source text edits', (tester) async {
      tester.view.resetViewInsets();
      await openEditor(tester);
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pump();
      final fieldFinder = find.byKey(
        const ValueKey<String>('note-markdown-content-field'),
      );
      await tester.enterText(fieldFinder, 'First');
      await tester.pump();
      await tester.enterText(fieldFinder, 'Second');
      await tester.pump();

      await tester.tap(find.byTooltip('Undo'));
      await tester.pump();
      final field = tester.widget<TextField>(fieldFinder);
      expect(field.controller!.text, 'First');

      await tester.tap(find.byTooltip('Redo'));
      await tester.pump();
      final redoneField = tester.widget<TextField>(fieldFinder);
      expect(redoneField.controller!.text, 'Second');
    });

    testWidgets(
      'Undo and Redo restore toolbar formatting and the selected source range',
      (tester) async {
        tester.view.resetViewInsets();
        await openEditor(tester);
        tester.view.viewInsets = const FakeViewPadding(bottom: 300);
        await tester.pump();
        final fieldFinder = find.byKey(
          const ValueKey<String>('note-markdown-content-field'),
        );

        await tester.enterText(fieldFinder, 'bold me');
        await tester.pump();
        final fieldController = tester
            .widget<TextField>(fieldFinder)
            .controller!;
        fieldController.selection = const TextSelection(
          baseOffset: 0,
          extentOffset: 7,
        );
        await tester.pump();

        final boldTool = find.byTooltip('Bold');
        await tester.ensureVisible(boldTool);
        await tester.tap(boldTool);
        await tester.pump();
        expect(fieldController.selection.isCollapsed, isTrue);
        await tester.pump(const Duration(milliseconds: 700));
        for (var attempt = 0; attempt < 8; attempt++) {
          await tester.pump();
          if (repository.page?.contentMd == '**bold me**') break;
        }
        expect(repository.page?.contentMd, '**bold me**');

        await tester.ensureVisible(find.byTooltip('Undo'));
        await tester.tap(find.byTooltip('Undo'));
        await tester.pump();
        expect(fieldController.text, 'bold me');
        expect(fieldController.selection.baseOffset, 0);
        expect(fieldController.selection.extentOffset, 7);
        await tester.pump(const Duration(milliseconds: 700));
        for (var attempt = 0; attempt < 8; attempt++) {
          await tester.pump();
          if (repository.page?.contentMd == 'bold me') break;
        }
        expect(repository.page?.contentMd, 'bold me');

        await tester.ensureVisible(find.byTooltip('Redo'));
        await tester.tap(find.byTooltip('Redo'));
        await tester.pump();
        expect(fieldController.text, '**bold me**');
        await tester.pump(const Duration(milliseconds: 700));
        for (var attempt = 0; attempt < 8; attempt++) {
          await tester.pump();
          if (repository.page?.contentMd == '**bold me**') break;
        }
        expect(repository.page?.contentMd, '**bold me**');
      },
    );

    testWidgets(
      'pasting a complete Markdown note keeps one unified source editor',
      (tester) async {
        await openEditor(tester);
        const markdown = '''
# Live preview test

This paragraph contains **bold text** and *italic text*.

| Component | Value |
| --- | ---: |
| Solar | 120 |
| Wind | 80 |

> [!NOTE] Important
> This callout must render as a card.
''';
        final fieldFinder = find.byKey(
          const ValueKey<String>('note-markdown-content-field'),
        );
        final controller = tester.widget<TextField>(fieldFinder).controller!;
        await tester.enterText(fieldFinder, markdown);
        await tester.pump();

        expect(
          controller.text,
          markdown
              .replaceFirst('# Live preview test', 'Live preview test')
              .replaceAll('**bold text**', 'bold text')
              .replaceAll('*italic text*', 'italic text'),
        );
        expect(fieldFinder, findsOneWidget);
        expect(
          find.byKey(
            const ValueKey<String>('note-markdown-unified-editing-surface'),
          ),
          findsOneWidget,
        );
        expect(find.byType(TextField), findsNWidgets(2)); // title + body
      },
    );

    testWidgets(
      'table toolbar insertion edits the canonical source in the unified field',
      (tester) async {
        tester.view.resetViewInsets();
        await openEditor(tester);
        tester.view.viewInsets = const FakeViewPadding(bottom: 300);
        await tester.pump();
        final tableTool = find.byTooltip('Table');
        expect(tableTool, findsOneWidget);
        await tester.ensureVisible(tableTool);
        await tester.tap(tableTool);
        await tester.pump();

        final field = tester.widget<TextField>(
          find.byKey(const ValueKey<String>('note-markdown-content-field')),
        );
        expect(field.controller!.text, contains('| Column | Column |'));
        expect(field.controller!.text, contains('| Value | Value |'));
        expect(find.byType(Table), findsNothing);
      },
    );

    testWidgets(
      'formatting toolbar is absent without the keyboard and visible with it',
      (tester) async {
        tester.view.resetViewInsets();
        await openEditor(tester);
        expect(find.byTooltip('Table'), findsNothing);

        tester.view.viewInsets = const FakeViewPadding(bottom: 300);
        await tester.pump();
        expect(find.byTooltip('Table'), findsOneWidget);

        tester.view.resetViewInsets();
        await tester.pump();
        expect(find.byTooltip('Table'), findsNothing);
      },
    );

    testWidgets(
      'formatting toolbar is the final body row directly above the keyboard',
      (tester) async {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.view.physicalSize = const Size(400, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        tester.view.resetViewInsets();
        await openEditor(tester);

        final toolbar = find.byKey(
          const ValueKey<String>('note-markdown-formatting-toolbar'),
        );
        expect(toolbar, findsNothing);
        expect(
          tester.widget<Scaffold>(find.byType(Scaffold)).bottomNavigationBar,
          isNull,
        );

        tester.view.viewInsets = const FakeViewPadding(bottom: 300);
        await tester.pump();

        final body = find.byKey(
          const ValueKey<String>('note-markdown-editor-body'),
        );
        expect(body, findsOneWidget);
        expect(toolbar, findsOneWidget);
        expect(find.ancestor(of: toolbar, matching: body), findsOneWidget);

        final column = tester.widget<Column>(body);
        expect(column.children.last, isA<SafeArea>());
        final bodyRect = tester.getRect(body);
        final toolbarRect = tester.getRect(toolbar);
        final editorRect = tester.getRect(
          find.byKey(
            const ValueKey<String>('note-markdown-unified-editing-surface'),
          ),
        );
        final keyboardTop = 800.0 - 300.0;
        expect(toolbarRect.bottom, closeTo(bodyRect.bottom, 0.5));
        expect(bodyRect.bottom, closeTo(keyboardTop, 1));
        expect(toolbarRect.bottom, closeTo(keyboardTop, 1));
        expect(toolbarRect.height, closeTo(48, 1));
        expect(editorRect.bottom, lessThanOrEqualTo(toolbarRect.top + 0.5));
      },
    );

    testWidgets('Arabic input resolves the editor direction to RTL', (
      tester,
    ) async {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.rtl,
          child: MaterialApp(
            home: NoteMarkdownEditorScreen(
              category: category,
              repository: repository,
            ),
          ),
        ),
      );
      final fieldFinder = find.byKey(
        const ValueKey<String>('note-markdown-content-field'),
      );
      for (var attempt = 0; attempt < 8; attempt++) {
        await tester.pump();
        if (fieldFinder.evaluate().isNotEmpty) break;
      }
      await tester.enterText(fieldFinder, 'مرحبا Observant');
      await tester.pump();
      final field = tester.widget<TextField>(fieldFinder);
      expect(field.textDirection, TextDirection.rtl);
    });

    testWidgets('lifecycle pause flushes the latest Markdown source', (
      tester,
    ) async {
      await openEditor(tester);
      const markdown = 'Saved on lifecycle pause';
      await tester.enterText(
        find.byKey(const ValueKey<String>('note-markdown-content-field')),
        markdown,
      );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      for (var attempt = 0; attempt < 8; attempt++) {
        await tester.pump();
        if (repository.page?.contentMd == markdown) break;
      }
      expect(repository.page?.contentMd, markdown);
    });

    testWidgets('failed save keeps the editor open with its source intact', (
      tester,
    ) async {
      repository.failMarkdownSave = true;
      final now = DateTime.utc(2026, 12, 10);
      final existingPage = NotePage(
        id: 'markdown-save-failure-page',
        categoryId: category.id,
        title: 'Existing note',
        contentMd: '',
        contentVersion: 1,
        createdAt: now,
        updatedAt: now,
      );
      repository.page = existingPage;
      await openEditor(tester, page: existingPage);
      const markdown = '# Keep this text';
      final fieldFinder = find.byKey(
        const ValueKey<String>('note-markdown-content-field'),
      );
      await tester.enterText(fieldFinder, markdown);
      await tester.pump();
      await tester.tap(find.byTooltip('Exit'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));

      expect(fieldFinder, findsOneWidget);
      expect(tester.widget<TextField>(fieldFinder).controller!.text, markdown);
      expect(
        find.textContaining('The latest changes could not be saved'),
        findsOneWidget,
      );
    });

    testWidgets(
      'revision history restores Markdown without changing metadata',
      (tester) async {
        final now = DateTime.utc(2026, 12, 10, 12);
        final page = NotePage(
          id: 'markdown-revision-page',
          categoryId: category.id,
          title: 'Revision metadata',
          summary: 'Must remain unchanged',
          contentMd: 'Current Markdown source',
          contentVersion: 4,
          createdAt: now,
          updatedAt: now,
        );
        repository.page = page;
        repository.revisions = [
          NoteRevision(
            id: 'markdown-revision-2',
            pageId: page.id,
            revisionNumber: 2,
            contentMd: '# Restored Markdown source',
            createdAt: now.subtract(const Duration(minutes: 5)),
          ),
        ];

        await openEditor(tester, page: page);
        await tester.tap(find.byTooltip('Note options'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Revision history'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Markdown revision 2'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Restore'));
        await tester.pumpAndSettle();

        final field = tester.widget<TextField>(
          find.byKey(const ValueKey<String>('note-markdown-content-field')),
        );
        expect(field.controller!.text, '# Restored Markdown source');
        expect(repository.page!.contentMd, '# Restored Markdown source');
        expect(repository.page!.contentVersion, 5);
        expect(repository.page!.title, 'Revision metadata');
        expect(repository.page!.summary, 'Must remain unchanged');
      },
    );

    testWidgets(
      'image insertion stores a page-owned attachment and Markdown URI',
      (tester) async {
        final now = DateTime.utc(2026, 12, 10);
        final page = NotePage(
          id: 'markdown-image-page',
          categoryId: category.id,
          title: 'Image note',
          contentMd: '',
          contentVersion: 1,
          createdAt: now,
          updatedAt: now,
        );
        repository.page = page;
        String? storedPageId;
        String? storedFolder;
        String? storedName;

        await openEditor(
          tester,
          page: page,
          pickImage: () async =>
              XFile('/picked/diagram.png', name: 'diagram.png'),
          storeImage:
              ({
                required sourcePath,
                required pageId,
                required folder,
                required originalName,
                required maxBytes,
              }) async {
                storedPageId = pageId;
                storedFolder = folder;
                storedName = originalName;
                return StoredNoteFile(
                  path: '/managed/$pageId/$originalName',
                  sizeBytes: 4,
                  mimeType: 'image/png',
                );
              },
        );
        tester.view.viewInsets = const FakeViewPadding(bottom: 300);
        await tester.pump();

        await tester.tap(find.byTooltip('Insert image'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 650));
        for (var attempt = 0; attempt < 8; attempt++) {
          await tester.pump();
          if (repository.page!.contentMd.contains('observant-attachment://')) {
            break;
          }
        }

        expect(storedPageId, page.id);
        expect(storedFolder, 'images');
        expect(storedName, 'diagram.png');
        expect(
          repository.page!.contentMd,
          matches(RegExp(r'!\[diagram\.png\]\(observant-attachment://[^)]+\)')),
        );
        expect(repository.savedAttachments, hasLength(1));
        expect(repository.savedAttachments.single.pageId, page.id);
        expect(repository.savedAttachments.single.fileName, 'diagram.png');
      },
    );

    testWidgets('file insertion stores an attachment and Markdown link URI', (
      tester,
    ) async {
      final now = DateTime.utc(2026, 12, 10);
      final page = NotePage(
        id: 'markdown-file-page',
        categoryId: category.id,
        title: 'File note',
        contentMd: '',
        contentVersion: 1,
        createdAt: now,
        updatedAt: now,
      );
      repository.page = page;
      String? storedPageId;
      String? storedFolder;

      await openEditor(
        tester,
        page: page,
        pickFile: () async => PlatformFile(
          name: 'report.pdf',
          size: 8,
          bytes: Uint8List.fromList([37, 80, 68, 70, 45, 49, 46, 55]),
        ),
        storePlatformFile:
            ({
              required pickedFile,
              required pageId,
              required folder,
              required maxBytes,
            }) async {
              storedPageId = pageId;
              storedFolder = folder;
              return StoredNoteFile(
                path: '/managed/$pageId/${pickedFile.name}',
                sizeBytes: pickedFile.size,
                mimeType: 'application/pdf',
              );
            },
      );
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pump();

      await tester.tap(find.byTooltip('Attach file'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 650));
      for (var attempt = 0; attempt < 8; attempt++) {
        await tester.pump();
        if (repository.page!.contentMd.contains('observant-attachment://')) {
          break;
        }
      }

      expect(storedPageId, page.id);
      expect(storedFolder, 'attachments');
      expect(
        repository.page!.contentMd,
        matches(RegExp(r'\[report\.pdf\]\(observant-attachment://[^)]+\)')),
      );
      expect(repository.savedAttachments, hasLength(1));
      expect(repository.savedAttachments.single.mimeType, 'application/pdf');
    });

    testWidgets('find and replace edits the Markdown source buffer', (
      tester,
    ) async {
      await openEditor(tester);
      final bodyFinder = find.byKey(
        const ValueKey<String>('note-markdown-content-field'),
      );
      await tester.enterText(bodyFinder, 'alpha beta alpha');
      await tester.tap(find.byTooltip('Note options'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Find and replace'));
      await tester.pumpAndSettle();

      final findField = find.byWidgetPredicate(
        (widget) =>
            widget is TextField && widget.decoration?.labelText == 'Find',
      );
      final replaceField = find.byWidgetPredicate(
        (widget) =>
            widget is TextField &&
            widget.decoration?.labelText == 'Replace with',
      );
      await tester.enterText(findField, 'alpha');
      await tester.enterText(replaceField, 'gamma');
      await tester.tap(find.widgetWithText(FilledButton, 'Replace all'));
      await tester.pump();

      expect(
        tester.widget<TextField>(bodyFinder).controller!.text,
        'gamma beta gamma',
      );
    });

    testWidgets('toolbar formats selected source as Markdown', (tester) async {
      await openEditor(tester);
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pump();
      final field = tester.widget<TextField>(
        find.byKey(const ValueKey<String>('note-markdown-content-field')),
      );
      final controller = field.controller!;
      controller.value = const TextEditingValue(
        text: 'selected',
        selection: TextSelection(baseOffset: 0, extentOffset: 8),
      );
      await tester.tap(find.byTooltip('Bold'));
      await tester.pump();
      final updatedController = tester
          .widget<TextField>(
            find.byKey(const ValueKey<String>('note-markdown-content-field')),
          )
          .controller!;
      expect(updatedController.text, '**selected**');
    });

    testWidgets(
      'keeps all Markdown blocks in one source-backed editing surface',
      (tester) async {
        final now = DateTime.utc(2026, 12, 10);
        final page = NotePage(
          id: 'markdown-live-preview-page',
          categoryId: category.id,
          title: 'Live preview',
          contentMd: '# Preview heading\n\n**Bold text**',
          contentVersion: 1,
          createdAt: now,
          updatedAt: now,
        );
        repository.page = page;

        await openEditor(tester, page: page);
        final fieldFinder = find.byKey(
          const ValueKey<String>('note-markdown-content-field'),
        );
        final field = tester.widget<TextField>(fieldFinder);
        expect(
          field.controller!.text,
          page.contentMd.replaceFirst('# Preview heading', 'Preview heading'),
        );
        expect(find.byType(TextField), findsNWidgets(2)); // title + body
        expect(find.byType(Table), findsNothing);

        final controller = field.controller!;
        controller.value = const TextEditingValue(
          text: '# Preview heading\n\n**Updated bold text**',
          selection: TextSelection.collapsed(offset: 34),
        );
        await tester.pump();

        expect(
          tester.widget<TextField>(fieldFinder).controller,
          same(controller),
        );
        expect(controller.text, 'Preview heading\n\n**Updated bold text**');
      },
    );

    testWidgets('keeps the note editor free of summary and save-status rows', (
      tester,
    ) async {
      await openEditor(tester);

      expect(
        find.byKey(const ValueKey<String>('note-markdown-title-field')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('note-markdown-summary-field')),
        findsNothing,
      );
      expect(find.text('Summary (optional)'), findsNothing);
      expect(find.text('Saved'), findsNothing);
      expect(find.text('Write Markdown…'), findsNothing);
      expect(find.byTooltip('Preview'), findsNothing);
      expect(find.byTooltip('Find and replace'), findsNothing);
      expect(find.byTooltip('Revision history'), findsNothing);
      expect(find.byTooltip('Exit'), findsOneWidget);
      expect(find.byTooltip('Note options'), findsOneWidget);
    });

    testWidgets('legacy editor route name delegates to Markdown editor', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: NotePageEditorScreen(
            category: category,
            repository: repository,
          ),
        ),
      );
      final editorFinder = find.byKey(
        const ValueKey<String>('note-markdown-content-field'),
      );
      for (var attempt = 0; attempt < 8; attempt++) {
        await tester.pump();
        if (editorFinder.evaluate().isNotEmpty) break;
      }
      expect(editorFinder, findsOneWidget);
      expect(find.byType(NoteMarkdownEditorScreen), findsOneWidget);
    });
  });

  test('continues Markdown list markers on Enter and exits empty items', () {
    const formatter = MarkdownAutoIndentFormatter();
    final listResult = formatter.formatEditUpdate(
      const TextEditingValue(
        text: '- Item',
        selection: TextSelection.collapsed(offset: 6),
      ),
      const TextEditingValue(
        text: '- Item\n',
        selection: TextSelection.collapsed(offset: 7),
      ),
    );
    expect(listResult.text, '- Item\n- ');

    final exitResult = formatter.formatEditUpdate(
      const TextEditingValue(
        text: '- ',
        selection: TextSelection.collapsed(offset: 2),
      ),
      const TextEditingValue(
        text: '- \n',
        selection: TextSelection.collapsed(offset: 3),
      ),
    );
    expect(exitResult.text, '\n');
    expect(exitResult.selection.extentOffset, 0);
  });
}

class _MemoryNotesRepository extends NotesRepository {
  NotePage? page;
  List<NoteRevision> revisions = <NoteRevision>[];
  bool failMarkdownSave = false;
  final List<String> savedBodies = <String>[];
  final List<NoteAttachment> savedAttachments = <NoteAttachment>[];

  @override
  Future<void> initialize() async {}

  @override
  Future<NotePage?> getPageById(String pageId) async =>
      page?.id == pageId ? page : null;

  @override
  Future<List<NoteRevision>> getPageRevisions(
    String pageId, {
    int limit = 20,
    int offset = 0,
  }) async => revisions
      .where((revision) => revision.pageId == pageId)
      .skip(offset)
      .take(limit)
      .toList(growable: false);

  @override
  Future<void> restorePageRevision({
    required String pageId,
    required String revisionId,
  }) async {
    final current = page;
    if (current == null || current.id != pageId) {
      throw StateError('Test note not found.');
    }
    final revision = revisions.firstWhere(
      (candidate) => candidate.id == revisionId,
    );
    page = current.copyWith(
      contentMd: revision.contentMd,
      contentVersion: current.contentVersion + 1,
      updatedAt: DateTime.utc(2026, 12, 10),
    );
  }

  @override
  Future<NotePage> createPage({
    required String categoryId,
    String title = '',
    String? summary,
    String contentMd = '',
    String propertiesJson =
        '{"version":1,"aliases":[],"properties":[],"tags":[]}',
    String? coverLocalPath,
    DateTime? entryDate,
  }) async {
    final now = DateTime.utc(2026, 12, 10);
    page = NotePage(
      id: 'markdown-editor-test-page',
      categoryId: categoryId,
      title: title.trim(),
      summary: summary,
      propertiesJson: propertiesJson,
      contentMd: contentMd,
      coverLocalPath: coverLocalPath,
      entryDate: entryDate,
      createdAt: now,
      updatedAt: now,
    );
    return page!;
  }

  @override
  Future<NotePage> updatePageMetadata({
    required String pageId,
    required String title,
    String? summary,
  }) async {
    final current = page;
    if (current == null || current.id != pageId) {
      throw StateError('Test note not found.');
    }
    page = current.copyWith(
      title: title.trim(),
      summary: summary,
      clearSummary: summary == null,
      updatedAt: DateTime.utc(2026, 12, 10),
    );
    return page!;
  }

  @override
  Future<NotePage> saveMarkdownContent({
    required String pageId,
    required String contentMd,
    required int expectedContentVersion,
    List<NoteAttachment> attachments = const [],
  }) async {
    if (failMarkdownSave) throw StateError('simulated Markdown save failure');
    final current = page;
    if (current == null || current.id != pageId) {
      throw StateError('Test note not found.');
    }
    if (current.contentMd == contentMd) return current;
    if (current.contentVersion != expectedContentVersion) {
      throw StateError('Unexpected test content version.');
    }
    page = current.copyWith(
      contentMd: contentMd,
      contentVersion: current.contentVersion + 1,
      updatedAt: DateTime.utc(2026, 12, 10),
    );
    savedBodies.add(contentMd);
    savedAttachments
      ..clear()
      ..addAll(attachments);
    return page!;
  }
}
