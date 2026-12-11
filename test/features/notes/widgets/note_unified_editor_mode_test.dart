import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart' show ChangeSource;
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/models/note_block.dart';
import 'package:observant/features/notes/models/note_attachment.dart';
import 'package:observant/features/notes/data/note_media_resolver.dart';
import 'package:observant/features/notes/widgets/note_reading_view.dart';
import 'package:observant/features/notes/widgets/note_unified_editor.dart';

void main() {
  final createdAt = DateTime.utc(2026, 11, 20);
  final noteBlocks = <NoteBlock>[
    NoteBlock(
      id: 'paragraph-1',
      pageId: 'page-1',
      type: 'paragraph',
      data: const {'text': 'A note that can be previewed.'},
      orderIndex: 0,
      createdAt: createdAt,
      updatedAt: createdAt,
    ),
  ];

  testWidgets('switches between edit and preview without replacing content', (
    tester,
  ) async {
    final editorKey = GlobalKey<NoteUnifiedEditorState>();

    Widget buildEditor({required bool editable}) {
      return MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 600,
            child: NoteUnifiedEditor(
              key: editorKey,
              pageId: 'page-1',
              blocks: noteBlocks,
              editable: editable,
              minHeight: 500,
            ),
          ),
        ),
      );
    }

    await tester.pumpWidget(buildEditor(editable: true));
    await tester.pump();
    expect(editorKey.currentState, isNotNull);
    expect(editorKey.currentState!.controller.readOnly, isFalse);
    expect(editorKey.currentState!.caretGlobalRect, isNotNull);
    expect(
      editorKey.currentState!.controller.document.toPlainText(),
      contains('A note that can be previewed.'),
    );

    await tester.pumpWidget(buildEditor(editable: false));
    await tester.pump();
    expect(editorKey.currentState!.controller.readOnly, isTrue);
    expect(
      editorKey.currentState!.controller.document.toPlainText(),
      contains('A note that can be previewed.'),
    );

    await tester.pumpWidget(buildEditor(editable: true));
    await tester.pump();
    expect(editorKey.currentState!.controller.readOnly, isFalse);
    expect(
      editorKey.currentState!.controller.document.toPlainText(),
      contains('A note that can be previewed.'),
    );
  });

  testWidgets('reuses the decoded snapshot when only the caret moves', (
    tester,
  ) async {
    final editorKey = GlobalKey<NoteUnifiedEditorState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 600,
            child: NoteUnifiedEditor(
              key: editorKey,
              pageId: 'page-1',
              blocks: noteBlocks,
              editable: true,
              minHeight: 500,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final state = editorKey.currentState!;
    final initialSnapshot = state.snapshotBlocks();
    expect(identical(initialSnapshot, state.snapshotBlocks()), isTrue);

    state.focusEditor();
    await tester.pump();
    state.controller.updateSelection(
      const TextSelection.collapsed(offset: 5),
      ChangeSource.local,
    );
    await tester.pumpAndSettle();

    expect(identical(initialSnapshot, state.snapshotBlocks()), isTrue);
  });

  testWidgets(
    'updates one edited block without recreating unchanged snapshots',
    (tester) async {
      final editorKey = GlobalKey<NoteUnifiedEditorState>();
      final largeBlocks = List<NoteBlock>.generate(
        160,
        (index) => NoteBlock(
          id: 'paragraph-$index',
          pageId: 'page-1',
          type: 'paragraph',
          data: {'text': 'Paragraph $index'},
          orderIndex: index,
          createdAt: createdAt,
          updatedAt: createdAt,
        ),
        growable: false,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              height: 600,
              child: NoteUnifiedEditor(
                key: editorKey,
                pageId: 'page-1',
                blocks: largeBlocks,
                editable: true,
                minHeight: 500,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final state = editorKey.currentState!;
      final before = state.snapshotBlocks();
      state.controller.replaceText(
        3,
        0,
        'X',
        const TextSelection.collapsed(offset: 4),
      );
      await tester.pumpAndSettle();

      final after = state.snapshotBlocks();
      expect(after, hasLength(160));
      expect(after.first.data['text'], 'ParXagraph 0');
      expect(identical(after.first, before.first), isFalse);
      for (var index = 1; index < after.length; index++) {
        expect(
          identical(after[index], before[index]),
          isTrue,
          reason: 'Unchanged block $index should be reused.',
        );
      }
    },
  );

  testWidgets('formats H1 through H6 independently in the live editor', (
    tester,
  ) async {
    final editorKey = GlobalKey<NoteUnifiedEditorState>();
    final headings = [
      for (var level = 1; level <= 6; level++)
        NoteBlock(
          id: 'heading-$level',
          pageId: 'page-1',
          type: 'paragraph',
          data: {'text': 'Heading $level'},
          orderIndex: level - 1,
          createdAt: createdAt,
          updatedAt: createdAt,
        ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 700,
            child: NoteUnifiedEditor(
              key: editorKey,
              pageId: 'page-1',
              blocks: headings,
              editable: true,
              minHeight: 650,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    var lineStart = 0;
    for (var level = 1; level <= 6; level++) {
      editorKey.currentState!.controller.updateSelection(
        TextSelection.collapsed(offset: lineStart),
        ChangeSource.local,
      );
      await editorKey.currentState!.formatCurrentBlock(
        'heading',
        headingLevel: level,
      );
      await tester.pumpAndSettle();
      lineStart += 'Heading $level'.length + 1;
    }

    final restored = editorKey.currentState!.snapshotBlocks();
    expect(restored.map((block) => block.type), everyElement('heading'));
    expect(restored.map((block) => block.data['level']), [1, 2, 3, 4, 5, 6]);
    final headerAttributes = editorKey.currentState!.controller.document
        .toDelta()
        .toJson()
        .whereType<Map>()
        .where(
          (operation) =>
              operation['insert'] is String &&
              (operation['insert'] as String).contains('\n'),
        )
        .map((operation) => operation['attributes'])
        .whereType<Map>()
        .map((attributes) => attributes['header'])
        .whereType<num>()
        .map((level) => level.toInt())
        .toList(growable: false);
    expect(headerAttributes, [1, 2, 3, 4, 5, 6]);
  });

  testWidgets('keeps checklist controls read-only in Preview', (tester) async {
    final checklistBlocks = <NoteBlock>[
      NoteBlock(
        id: 'task-checked',
        pageId: 'page-1',
        type: 'checklist',
        data: const {'text': 'Initially checked', 'checked': true},
        orderIndex: 0,
        createdAt: createdAt,
        updatedAt: createdAt,
      ),
      NoteBlock(
        id: 'task-unchecked',
        pageId: 'page-1',
        type: 'checklist',
        data: const {'text': 'Initially unchecked', 'checked': false},
        orderIndex: 1,
        createdAt: createdAt,
        updatedAt: createdAt,
      ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: NoteReadingView(blocks: checklistBlocks)),
      ),
    );
    await tester.pumpAndSettle();

    final checkboxes = tester
        .widgetList<Checkbox>(find.byType(Checkbox))
        .toList();
    expect(checkboxes, hasLength(2));
    expect(checkboxes.map((checkbox) => checkbox.value), [true, false]);
    expect(checkboxes.every((checkbox) => checkbox.onChanged == null), isTrue);
    await tester.tap(find.byType(Checkbox).first);
    await tester.pumpAndSettle();
    final afterTap = tester
        .widgetList<Checkbox>(find.byType(Checkbox))
        .toList();
    expect(afterTap.map((checkbox) => checkbox.value), [true, false]);
  });

  testWidgets('edits Callout Markdown through the primary Quill controller', (
    tester,
  ) async {
    final editorKey = GlobalKey<NoteUnifiedEditorState>();
    final callout = NoteBlock(
      id: 'callout-inline',
      pageId: 'page-1',
      type: 'callout',
      data: const {'text': 'Original callout text', 'callout_type': 'note'},
      orderIndex: 0,
      createdAt: createdAt,
      updatedAt: createdAt,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 500,
            child: NoteUnifiedEditor(
              key: editorKey,
              pageId: 'page-1',
              blocks: [callout],
              editable: true,
              minHeight: 400,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final state = editorKey.currentState!;
    final mainController = state.controller;
    expect(find.text('Original callout text'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);

    await tester.tap(
      find.byKey(const ValueKey('note-callout-open-callout-inline')),
    );
    await tester.pumpAndSettle();

    expect(state.isEditingEmbedSource, isTrue);
    expect(identical(state.controller, mainController), isTrue);
    expect(state.controller.document.toPlainText(), contains('> [!note]'));
    expect(
      find.byKey(const ValueKey('note-callout-source-callout-inline')),
      findsNothing,
    );

    final source = state.controller.document.toPlainText();
    final sourceOffset = source.indexOf('Original callout text');
    expect(sourceOffset, isNonNegative);
    state.controller.replaceText(
      sourceOffset,
      'Original callout text'.length,
      'Updated directly inside the Callout',
      TextSelection.collapsed(
        offset: sourceOffset + 'Updated directly inside the Callout'.length,
      ),
    );
    await tester.pumpAndSettle();

    var updated = state.snapshotBlocks().singleWhere(
      (block) => block.id == callout.id,
    );
    expect(updated.type, 'callout');
    expect(updated.data['text'], 'Updated directly inside the Callout');
    expect(
      state.snapshotBlocks().where((block) => block.id == callout.id),
      hasLength(1),
    );

    state.controller.updateSelection(
      TextSelection.collapsed(offset: state.controller.document.length - 1),
      ChangeSource.local,
    );
    await tester.pumpAndSettle();

    expect(state.isEditingEmbedSource, isFalse);
    expect(identical(state.controller, mainController), isTrue);
    expect(
      state.controller.document.toPlainText(),
      isNot(contains('> [!note]')),
    );
    updated = state.snapshotBlocks().singleWhere(
      (block) => block.id == callout.id,
    );
    expect(updated.data['text'], 'Updated directly inside the Callout');

    state.controller.undo();
    await tester.pumpAndSettle();
    updated = state.snapshotBlocks().singleWhere(
      (block) => block.id == callout.id,
    );
    expect(updated.data['text'], 'Original callout text');
    state.controller.redo();
    await tester.pumpAndSettle();
    updated = state.snapshotBlocks().singleWhere(
      (block) => block.id == callout.id,
    );
    expect(updated.data['text'], 'Updated directly inside the Callout');
  });

  testWidgets('edits LaTeX inside the primary Quill document', (tester) async {
    final editorKey = GlobalKey<NoteUnifiedEditorState>();
    final math = NoteBlock(
      id: 'math-inline',
      pageId: 'page-1',
      type: 'math',
      data: const {'latex': '', 'text': ''},
      orderIndex: 0,
      createdAt: createdAt,
      updatedAt: createdAt,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 500,
            child: NoteUnifiedEditor(
              key: editorKey,
              pageId: 'page-1',
              blocks: [math],
              editable: true,
              minHeight: 400,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final state = editorKey.currentState!;
    final mainController = state.controller;
    await tester.tap(find.byKey(const ValueKey('note-rich-open-math-inline')));
    await tester.pumpAndSettle();

    expect(state.isEditingEmbedSource, isTrue);
    expect(identical(state.controller, mainController), isTrue);
    expect(state.controller.document.toPlainText(), contains(r'$$'));

    final source = state.controller.document.toPlainText();
    final openingFence = source.indexOf('\$\$');
    final insertionOffset = source.indexOf('\n', openingFence) + 1;
    const latex = r'\frac{1}{2}';
    state.controller.replaceText(
      insertionOffset,
      0,
      latex,
      TextSelection.collapsed(offset: insertionOffset + latex.length),
    );
    await tester.pumpAndSettle();

    final updated = state.snapshotBlocks().singleWhere(
      (block) => block.id == math.id,
    );
    expect(updated.type, 'math');
    expect(updated.data['latex'], latex);
    expect(updated.data['text'], latex);
    expect(
      state.snapshotBlocks().where((block) => block.id == math.id),
      hasLength(1),
    );
    expect(identical(state.controller, mainController), isTrue);
  });

  testWidgets('edits Mermaid source inside the primary Quill document', (
    tester,
  ) async {
    final editorKey = GlobalKey<NoteUnifiedEditorState>();
    final diagram = NoteBlock(
      id: 'diagram-inline',
      pageId: 'page-1',
      type: 'diagram',
      data: const {'source': 'flowchart TD\nA[Start] --> B[End]'},
      orderIndex: 0,
      createdAt: createdAt,
      updatedAt: createdAt,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 600,
            child: NoteUnifiedEditor(
              key: editorKey,
              pageId: 'page-1',
              blocks: [diagram],
              editable: true,
              minHeight: 500,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final state = editorKey.currentState!;
    final mainController = state.controller;
    await tester.tap(
      find.byKey(const ValueKey('note-rich-open-diagram-inline')),
    );
    await tester.pumpAndSettle();

    final fence =
        String.fromCharCode(96) +
        String.fromCharCode(96) +
        String.fromCharCode(96);
    expect(state.isEditingEmbedSource, isTrue);
    expect(identical(state.controller, mainController), isTrue);
    expect(
      state.controller.document.toPlainText(),
      contains('${fence}mermaid'),
    );

    final source = state.controller.document.toPlainText();
    final sourceOffset = source.indexOf('flowchart TD');
    state.controller.replaceText(
      sourceOffset,
      'flowchart TD'.length,
      'flowchart LR',
      TextSelection.collapsed(offset: sourceOffset + 'flowchart LR'.length),
    );
    await tester.pumpAndSettle();

    final updated = state.snapshotBlocks().singleWhere(
      (block) => block.id == diagram.id,
    );
    expect(updated.type, 'diagram');
    expect(updated.data['source'], 'flowchart LR\nA[Start] --> B[End]');
    expect(
      state.snapshotBlocks().where((block) => block.id == diagram.id),
      hasLength(1),
    );
    expect(identical(state.controller, mainController), isTrue);
  });

  testWidgets('projects table Markdown and preserves the stable block ID', (
    tester,
  ) async {
    final editorKey = GlobalKey<NoteUnifiedEditorState>();
    final table = NoteBlock(
      id: 'table-source',
      pageId: 'page-1',
      type: 'table',
      data: const {
        'table_rows': [
          ['Name', 'Value'],
          ['One', 'Two'],
        ],
        'table_has_header': true,
        'table_alignments': ['left', 'right'],
        'custom_metadata': 'keep',
      },
      orderIndex: 0,
      createdAt: createdAt,
      updatedAt: createdAt,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 600,
            child: NoteUnifiedEditor(
              key: editorKey,
              pageId: 'page-1',
              blocks: [table],
              editable: true,
              minHeight: 500,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final state = editorKey.currentState!;
    final mainController = state.controller;
    state.editBlockSource(table.id, sourceCaretOffset: 3);
    await tester.pumpAndSettle();

    expect(state.isEditingEmbedSource, isTrue);
    expect(identical(state.controller, mainController), isTrue);
    expect(find.byType(TextField), findsNothing);
    expect(
      state.controller.document.toPlainText(),
      contains('| Name | Value |'),
    );
    final source = state.controller.document.toPlainText();
    final valueOffset = source.lastIndexOf('Two');
    state.controller.replaceText(
      valueOffset,
      3,
      'Updated',
      TextSelection.collapsed(offset: valueOffset + 'Updated'.length),
    );
    await tester.pumpAndSettle();

    final updated = state.snapshotBlocks().singleWhere(
      (block) => block.id == table.id,
    );
    expect(updated.type, 'table');
    expect(updated.data['table_rows'], [
      ['Name', 'Value'],
      ['One', 'Updated'],
    ]);
    expect(updated.data['table_alignments'], ['left', 'right']);
    expect(updated.data['custom_metadata'], 'keep');
    expect(
      state.snapshotBlocks().where((block) => block.id == table.id),
      hasLength(1),
    );
    expect(identical(state.controller, mainController), isTrue);
  });

  testWidgets(
    'reveals footnote definition Markdown as an ordinary editor paragraph',
    (tester) async {
      final editorKey = GlobalKey<NoteUnifiedEditorState>();
      final footnote = NoteBlock(
        id: 'footnote-live-preview',
        pageId: 'page-1',
        type: 'footnote_definition',
        data: const {'label': 'reference', 'text': 'Footnote body'},
        orderIndex: 0,
        createdAt: createdAt,
        updatedAt: createdAt,
      );
      final followingParagraph = NoteBlock(
        id: 'footnote-following-paragraph',
        pageId: 'page-1',
        type: 'paragraph',
        data: const {'text': 'Next paragraph'},
        orderIndex: 1,
        createdAt: createdAt,
        updatedAt: createdAt,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              height: 500,
              child: NoteUnifiedEditor(
                key: editorKey,
                pageId: 'page-1',
                blocks: [footnote, followingParagraph],
                editable: true,
                minHeight: 400,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final state = editorKey.currentState!;
      final mainController = state.controller;
      expect(
        state.controller.document.toPlainText(),
        'Footnote body\nNext paragraph\n',
      );
      state.focusEditor();
      state.controller.updateSelection(
        const TextSelection.collapsed(offset: 0),
        ChangeSource.local,
      );
      await tester.pumpAndSettle();
      expect(
        state.controller.document.toPlainText(),
        startsWith('[^reference]: '),
      );
      expect(identical(state.controller, mainController), isTrue);
      expect(
        state
            .snapshotBlocks()
            .singleWhere((block) => block.id == footnote.id)
            .data['text'],
        'Footnote body',
      );
      expect(
        state
            .snapshotBlocks()
            .singleWhere((block) => block.id == followingParagraph.id)
            .data['text'],
        'Next paragraph',
      );

      final source = state.controller.document.toPlainText();
      final labelOffset = source.indexOf('reference');
      state.controller.replaceText(
        labelOffset,
        'reference'.length,
        'source',
        TextSelection.collapsed(offset: labelOffset + 'source'.length),
      );
      await tester.pumpAndSettle();
      expect(
        state
            .snapshotBlocks()
            .singleWhere((block) => block.id == footnote.id)
            .data['label'],
        'source',
      );
      expect(
        state
            .snapshotBlocks()
            .singleWhere((block) => block.id == footnote.id)
            .data['text'],
        'Footnote body',
      );

      final followingOffset = state.controller.document.toPlainText().indexOf(
        'Next paragraph',
      );
      state.controller.updateSelection(
        TextSelection.collapsed(offset: followingOffset + 1),
        ChangeSource.local,
      );
      await tester.pumpAndSettle();
      expect(
        state.controller.document.toPlainText(),
        'Footnote body\nNext paragraph\n',
      );
      expect(state.isEditingEmbedSource, isFalse);
      final persistedFootnote = state.snapshotBlocks().singleWhere(
        (block) => block.id == footnote.id,
      );
      expect(persistedFootnote.type, 'footnote_definition');
      expect(persistedFootnote.data['label'], 'source');
      expect(persistedFootnote.data['text'], 'Footnote body');
    },
  );

  testWidgets(
    'file attachment cards show the filename and adapt to the available width',
    (tester) async {
      const longName =
          'quarterly-financial-report-2026-archive-final-version.pdf';
      final shortFile = NoteBlock(
        id: 'short-file',
        pageId: 'page-1',
        type: 'file',
        data: const {
          'attachment_id': 'attachment-short-file',
          'local_path': '/does/not/exist/design.pdf',
          'file_name': 'design.pdf',
          'mime_type': 'application/pdf',
        },
        orderIndex: 0,
        createdAt: createdAt,
        updatedAt: createdAt,
      );
      final longFile = NoteBlock(
        id: 'long-file',
        pageId: 'page-1',
        type: 'file',
        data: const {
          'attachment_id': 'attachment-long-file',
          'local_path': '/does/not/exist/$longName',
          'file_name': longName,
          'mime_type': 'application/pdf',
          'size_bytes': 123456,
        },
        orderIndex: 1,
        createdAt: createdAt,
        updatedAt: createdAt,
      );

      final mediaResolver = NoteMediaResolver(
        attachments: [
          NoteAttachment(
            id: 'attachment-short-file',
            pageId: 'page-1',
            fileName: 'design.pdf',
            mimeType: 'application/pdf',
            localPath: '/does/not/exist/design.pdf',
            createdAt: createdAt,
            updatedAt: createdAt,
          ),
          NoteAttachment(
            id: 'attachment-long-file',
            pageId: 'page-1',
            fileName: longName,
            mimeType: 'application/pdf',
            localPath: '/does/not/exist/$longName',
            sizeBytes: 123456,
            createdAt: createdAt,
            updatedAt: createdAt,
          ),
        ],
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 240,
              height: 360,
              child: NoteUnifiedEditor(
                pageId: 'page-1',
                blocks: [shortFile, longFile],
                editable: false,
                minHeight: 300,
                mediaResolver: mediaResolver,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('design.pdf'), findsOneWidget);
      expect(find.text(longName), findsOneWidget);
      expect(find.byIcon(Icons.picture_as_pdf_rounded), findsNWidgets(2));
      expect(find.text('123.5 KB'), findsNothing);

      final shortCard = find.byKey(
        const ValueKey('note-file-attachment-short-file'),
      );
      final longCard = find.byKey(
        const ValueKey('note-file-attachment-long-file'),
      );
      final shortSize = tester.getSize(shortCard);
      final longSize = tester.getSize(longCard);
      expect(longSize.width, greaterThan(shortSize.width));
      expect(longSize.width, lessThanOrEqualTo(240));
      expect(longSize.height, greaterThan(shortSize.height));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('tags render as inline hashtags without a card or title', (
    tester,
  ) async {
    final editorKey = GlobalKey<NoteUnifiedEditorState>();
    final tagsBlock = NoteBlock(
      id: 'tags-1',
      pageId: 'page-1',
      type: 'tags',
      data: const {
        'text': '#projects #knowledge',
        'tags': ['projects', 'knowledge'],
      },
      orderIndex: 0,
      createdAt: createdAt,
      updatedAt: createdAt,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 500,
            child: NoteUnifiedEditor(
              key: editorKey,
              pageId: 'page-1',
              blocks: [tagsBlock],
              editable: false,
              minHeight: 400,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(Card), findsNothing);
    expect(find.text('الوسوم'), findsNothing);
    expect(find.byType(SelectableText), findsNWidgets(2));
  });

  testWidgets(
    'callout header enters source editing on the primary controller',
    (tester) async {
      final editorKey = GlobalKey<NoteUnifiedEditorState>();
      final callout = NoteBlock(
        id: 'callout-header-source',
        pageId: 'page-1',
        type: 'callout',
        data: const {
          'text': 'Folded content',
          'callout_type': 'warning',
          'callout_title': 'Warning',
          'callout_foldable': true,
          'collapsed': true,
        },
        orderIndex: 0,
        createdAt: createdAt,
        updatedAt: createdAt,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              height: 500,
              child: NoteUnifiedEditor(
                key: editorKey,
                pageId: 'page-1',
                blocks: [callout],
                editable: true,
                minHeight: 400,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final state = editorKey.currentState!;
      final controller = state.controller;
      expect(find.text('Folded content'), findsNothing);
      expect(find.byType(Card), findsNothing);

      await tester.tap(
        find.byKey(const ValueKey('note-callout-header-callout-header-source')),
      );
      await tester.pumpAndSettle();

      expect(state.isEditingEmbedSource, isTrue);
      expect(identical(state.controller, controller), isTrue);
      expect(
        state.controller.document.toPlainText(),
        contains('> [!warning]- Warning'),
      );
      expect(
        state.controller.document.toPlainText(),
        contains('Folded content'),
      );
    },
  );

  testWidgets(
    'foldable callouts retain their collapse interaction in the main editor',
    (tester) async {
      final editorKey = GlobalKey<NoteUnifiedEditorState>();
      final callout = NoteBlock(
        id: 'foldable-callout-control',
        pageId: 'page-1',
        type: 'callout',
        data: const {
          'text': 'Foldable body',
          'callout_type': 'note',
          'callout_foldable': true,
          'collapsed': true,
        },
        orderIndex: 0,
        createdAt: createdAt,
        updatedAt: createdAt,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              height: 500,
              child: NoteUnifiedEditor(
                key: editorKey,
                pageId: 'page-1',
                blocks: [callout],
                editable: true,
                minHeight: 400,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final state = editorKey.currentState!;
      final controller = state.controller;
      expect(find.text('Foldable body'), findsNothing);
      expect(find.byTooltip('توسيع التنبيه'), findsOneWidget);

      await tester.tap(find.byTooltip('توسيع التنبيه'));
      await tester.pumpAndSettle();
      expect(
        state
            .snapshotBlocks()
            .singleWhere((block) => block.id == callout.id)
            .data['collapsed'],
        isFalse,
      );
      expect(find.text('Foldable body'), findsOneWidget);
      expect(identical(state.controller, controller), isTrue);

      await tester.tap(find.byTooltip('طي التنبيه'));
      await tester.pumpAndSettle();
      expect(
        state
            .snapshotBlocks()
            .singleWhere((block) => block.id == callout.id)
            .data['collapsed'],
        isTrue,
      );
      expect(find.text('Foldable body'), findsNothing);
      expect(identical(state.controller, controller), isTrue);
    },
  );

  testWidgets('callout types use distinct theme-aware surface colors', (
    tester,
  ) async {
    final warning = NoteBlock(
      id: 'warning-1',
      pageId: 'page-1',
      type: 'callout',
      data: const {
        'text': 'Warning body',
        'callout_type': 'warning',
        'callout_title': 'Warning title',
      },
      orderIndex: 0,
      createdAt: createdAt,
      updatedAt: createdAt,
    );
    final success = NoteBlock(
      id: 'success-1',
      pageId: 'page-1',
      type: 'callout',
      data: const {
        'text': 'Success body',
        'callout_type': 'success',
        'callout_title': 'Success title',
      },
      orderIndex: 1,
      createdAt: createdAt,
      updatedAt: createdAt,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 500,
            child: NoteUnifiedEditor(
              pageId: 'page-1',
              blocks: [warning, success],
              editable: false,
              minHeight: 400,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final warningRoot = find
        .ancestor(
          of: find.text('Warning title'),
          matching: find.byType(Container),
        )
        .first;
    final successRoot = find
        .ancestor(
          of: find.text('Success title'),
          matching: find.byType(Container),
        )
        .first;
    final warningDecoration =
        tester.widget<Container>(warningRoot).decoration as BoxDecoration;
    final successDecoration =
        tester.widget<Container>(successRoot).decoration as BoxDecoration;

    final warningBorder = warningDecoration.border as BorderDirectional;
    final successBorder = successDecoration.border as BorderDirectional;
    expect(warningBorder.start.color, isNot(successBorder.start.color));
    expect(warningDecoration.color, Colors.transparent);
    expect(successDecoration.color, Colors.transparent);
    expect(find.byType(Card), findsNothing);
  });

  testWidgets(
    'page links, note embeds and external links reveal Markdown in the main editor',
    (tester) async {
      final editorKey = GlobalKey<NoteUnifiedEditorState>();
      final pageLink = NoteBlock(
        id: 'page-link-source',
        pageId: 'page-1',
        type: 'page_link',
        data: const {
          'target_page_id': 'target-page',
          'target_page_title': 'Research',
          'text': 'Research',
        },
        orderIndex: 0,
        createdAt: createdAt,
        updatedAt: createdAt,
      );
      final noteEmbed = NoteBlock(
        id: 'note-embed-source',
        pageId: 'page-1',
        type: 'note_embed',
        data: const {
          'target_page_id': 'embedded-page',
          'target_page_title': 'Meeting',
        },
        orderIndex: 1,
        createdAt: createdAt,
        updatedAt: createdAt,
      );
      final externalLink = NoteBlock(
        id: 'external-link-source',
        pageId: 'page-1',
        type: 'link',
        data: const {'text': 'Docs', 'url': 'https://docs.example.com'},
        orderIndex: 2,
        createdAt: createdAt,
        updatedAt: createdAt,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              height: 600,
              child: NoteUnifiedEditor(
                key: editorKey,
                pageId: 'page-1',
                blocks: [pageLink, noteEmbed, externalLink],
                editable: true,
                minHeight: 500,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final state = editorKey.currentState!;
      final mainController = state.controller;

      await tester.longPress(
        find.byKey(const ValueKey('note-page-link-page-link-source')),
      );
      await tester.pumpAndSettle();
      expect(state.isEditingEmbedSource, isTrue);
      expect(identical(state.controller, mainController), isTrue);
      expect(state.controller.document.toPlainText(), contains('[[Research]]'));
      expect(
        state.snapshotBlocks().where((block) => block.id == pageLink.id),
        hasLength(1),
      );

      state.controller.updateSelection(
        TextSelection.collapsed(offset: state.controller.document.length - 1),
        ChangeSource.local,
      );
      await tester.pumpAndSettle();
      expect(state.isEditingEmbedSource, isFalse);

      await tester.longPress(
        find.byKey(const ValueKey('note-embed-link-note-embed-source')),
      );
      await tester.pumpAndSettle();
      expect(state.isEditingEmbedSource, isTrue);
      expect(state.controller.document.toPlainText(), contains('![[Meeting]]'));
      expect(
        state.snapshotBlocks().where((block) => block.id == noteEmbed.id),
        hasLength(1),
      );

      state.controller.updateSelection(
        TextSelection.collapsed(offset: state.controller.document.length - 1),
        ChangeSource.local,
      );
      await tester.pumpAndSettle();
      expect(state.isEditingEmbedSource, isFalse);

      await tester.longPress(
        find.byKey(const ValueKey('note-link-external-link-source')),
      );
      await tester.pumpAndSettle();
      expect(state.isEditingEmbedSource, isTrue);
      expect(
        state.controller.document.toPlainText(),
        contains('[Docs](https://docs.example.com)'),
      );
      expect(
        state.snapshotBlocks().where((block) => block.id == externalLink.id),
        hasLength(1),
      );
      expect(identical(state.controller, mainController), isTrue);
    },
  );

  testWidgets(
    'switching directly between unknown embeds keeps source in one controller',
    (tester) async {
      final editorKey = GlobalKey<NoteUnifiedEditorState>();
      final first = NoteBlock(
        id: 'future-embed',
        pageId: 'page-1',
        type: 'future_widget',
        data: const {
          'source': 'future: value',
          'custom_metadata': {'retain': true},
        },
        orderIndex: 0,
        createdAt: createdAt,
        updatedAt: createdAt,
      );
      final second = NoteBlock(
        id: 'future-embed-2',
        pageId: 'page-1',
        type: 'future_widget',
        data: const {'source': 'second: value'},
        orderIndex: 1,
        createdAt: createdAt,
        updatedAt: createdAt,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              height: 600,
              child: NoteUnifiedEditor(
                key: editorKey,
                pageId: 'page-1',
                blocks: [first, second],
                editable: true,
                minHeight: 500,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final state = editorKey.currentState!;
      final mainController = state.controller;
      expect(find.byType(Card), findsNothing);

      await tester.tap(
        find.byKey(const ValueKey('note-unknown-open-future-embed')),
      );
      await tester.pumpAndSettle();
      expect(state.isEditingEmbedSource, isTrue);

      var source = state.controller.document.toPlainText();
      var offset = source.indexOf('future: value');
      state.controller.replaceText(
        offset,
        'future: value'.length,
        'future: updated',
        TextSelection.collapsed(offset: offset + 'future: updated'.length),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const ValueKey('note-unknown-open-future-embed-2')),
      );
      await tester.pumpAndSettle();

      expect(state.isEditingEmbedSource, isTrue);
      expect(identical(state.controller, mainController), isTrue);
      source = state.controller.document.toPlainText();
      expect(source, contains('second: value'));

      final firstSnapshot = state.snapshotBlocks().singleWhere(
        (block) => block.id == first.id,
      );
      expect(firstSnapshot.type, first.type);
      expect(firstSnapshot.data['source'], 'future: updated');
      expect(firstSnapshot.data['custom_metadata'], {'retain': true});
      expect(
        state.snapshotBlocks().where((block) => block.id == first.id),
        hasLength(1),
      );
      expect(
        state.snapshotBlocks().where((block) => block.id == second.id),
        hasLength(1),
      );
    },
  );
}
