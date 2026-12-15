import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/markdown/note_markdown_ast.dart';
import 'package:observant/features/notes/markdown/note_markdown_engine.dart';
import 'package:observant/features/notes/markdown/editor/note_markdown_document_controller.dart';
import 'package:observant/features/notes/markdown/note_markdown_renderer.dart';

void main() {
  const engine = NoteMarkdownEngine();

  testWidgets('renders Markdown AST without changing its source', (
    tester,
  ) async {
    const source =
        '# Heading\n\nA **bold** paragraph.\n\n> [!NOTE] Detail\n> Callout body.';
    final document = engine.parse(source);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: NoteMarkdownView(document: document),
          ),
        ),
      ),
    );

    expect(find.byType(RichText), findsWidgets);
    expect(document.source, source);
  });

  testWidgets('uses inert placeholders for remote images and unsafe HTML', (
    tester,
  ) async {
    const source =
        '![Remote diagram](https://example.com/diagram.png)\n\n'
        '<script>run()</script>';
    final document = engine.parse(source);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: NoteMarkdownView(document: document),
          ),
        ),
      ),
    );

    expect(find.byType(Image), findsNothing);
    expect(find.byType(RichText), findsWidgets);
    expect(find.textContaining('Remote diagram'), findsWidgets);
  });

  testWidgets('isolates inline code as LTR inside an RTL paragraph', (
    tester,
  ) async {
    const source = 'مرحبا بك في الملاحظة `code_value`.';
    final document = engine.parse(source);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: NoteMarkdownView(document: document),
          ),
        ),
      ),
    );

    final directions = tester
        .widgetList<Directionality>(find.byType(Directionality))
        .map((widget) => widget.textDirection)
        .toSet();
    expect(directions, contains(TextDirection.rtl));
    expect(directions, contains(TextDirection.ltr));
    expect(find.text('code_value'), findsOneWidget);
  });

  testWidgets('stops recursive self-embeds and shows a finite fallback', (
    tester,
  ) async {
    const source = '![Self](observant://note/note_self)';
    final document = engine.parse(source);
    var embedBuilderCalls = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NoteMarkdownView(
            document: document,
            currentNoteId: 'note_self',
            embedBuilder: (context, reference, stack, depth) {
              embedBuilderCalls++;
              return const Text('Should not be built');
            },
          ),
        ),
      ),
    );

    expect(embedBuilderCalls, 0);
    expect(find.textContaining('Cycle'), findsOneWidget);
    expect(find.text('Should not be built'), findsNothing);
  });

  testWidgets('dispatches only validated Markdown link references', (
    tester,
  ) async {
    const source = '[Target](observant://note/page_42)';
    final document = engine.parse(source);
    final opened = <String>[];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NoteMarkdownView(
            document: document,
            onOpenReference: (reference) => opened.add(reference.targetId),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Target'));
    expect(opened, ['page_42']);
  });

  testWidgets('renders collapsible callout and toggle affordances', (
    tester,
  ) async {
    const source =
        '> [!WARNING]- Review\n> Callout body.\n\n'
        '<details>\n<summary>More</summary>\n\nToggle body.\n\n</details>';
    final document = engine.parse(source);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: NoteMarkdownView(document: document),
          ),
        ),
      ),
    );

    expect(find.byType(ExpansionTile), findsNWidgets(2));
    expect(find.text('Review'), findsOneWidget);
    expect(find.text('More'), findsOneWidget);
  });
  testWidgets(
    'keeps Toggle expansion while the Markdown document is reparsed',
    (tester) async {
      const firstSource =
          '<details>\n<summary>More</summary>\n\nOriginal body.\n\n</details>';
      const updatedSource =
          '<details>\n<summary>More</summary>\n\nUpdated body.\n\n</details>';

      Widget buildView(String source) => MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: NoteMarkdownView(document: engine.parse(source)),
          ),
        ),
      );

      await tester.pumpWidget(buildView(firstSource));
      expect(find.text('More'), findsOneWidget);
      expect(find.text('Original body.'), findsNothing);

      await tester.tap(find.text('More'));
      await tester.pumpAndSettle();
      expect(find.text('Original body.'), findsOneWidget);

      await tester.pumpWidget(buildView(updatedSource));
      await tester.pumpAndSettle();
      expect(find.text('Updated body.'), findsOneWidget);
      expect(find.text('Original body.'), findsNothing);
    },
  );

  testWidgets(
    'keeps independent Toggle open and closed states across document reparses',
    (tester) async {
      const firstSource =
          '<details>\n<summary>First</summary>\n\nFirst body v1.\n\n</details>\n\n'
          '<details>\n<summary>Second</summary>\n\nSecond body v1.\n\n</details>';
      const secondSource =
          '<details>\n<summary>First</summary>\n\nFirst body v2.\n\n</details>\n\n'
          '<details>\n<summary>Second</summary>\n\nSecond body v2.\n\n</details>';
      const thirdSource =
          '<details>\n<summary>First</summary>\n\nFirst body v3.\n\n</details>\n\n'
          '<details>\n<summary>Second</summary>\n\nSecond body v3.\n\n</details>';

      Widget buildView(String source) => MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: NoteMarkdownView(document: engine.parse(source)),
          ),
        ),
      );

      await tester.pumpWidget(buildView(firstSource));
      expect(find.text('First body v1.'), findsNothing);
      expect(find.text('Second body v1.'), findsNothing);

      await tester.tap(find.text('First'));
      await tester.pumpAndSettle();
      expect(find.text('First body v1.'), findsOneWidget);
      expect(find.text('Second body v1.'), findsNothing);

      final updatedDocument = engine.parse(secondSource);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: NoteMarkdownView(document: updatedDocument),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(updatedDocument.source, secondSource);
      expect(find.text('First body v2.'), findsOneWidget);
      expect(find.text('First body v1.'), findsNothing);
      expect(find.text('Second body v2.'), findsNothing);

      await tester.tap(find.text('First'));
      await tester.pumpAndSettle();
      expect(find.text('First body v2.'), findsNothing);

      await tester.tap(find.text('Second'));
      await tester.pumpAndSettle();
      expect(find.text('Second body v2.'), findsOneWidget);

      final latestDocument = engine.parse(thirdSource);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: NoteMarkdownView(document: latestDocument),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(latestDocument.source, thirdSource);
      expect(find.text('First body v3.'), findsNothing);
      expect(find.text('Second body v3.'), findsOneWidget);
      expect(find.text('Second body v2.'), findsNothing);
    },
  );

  testWidgets(
    'keeps Toggle state through unified document edits, Decorations, undo and redo',
    (tester) async {
      const source =
          '<details>\n<summary>First</summary>\n\nFirst body.\n\n</details>\n\n'
          '<details>\n<summary>Second</summary>\n\nSecond body.\n\n</details>';
      final controller = NoteMarkdownDocumentController(source: source);
      addTearDown(controller.dispose);

      Widget buildHarness() => MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: AnimatedBuilder(
              animation: controller,
              builder: (context, _) {
                final state = controller.state;
                expect(state.decorations.values, isNotEmpty);
                return NoteMarkdownView(document: state.document);
              },
            ),
          ),
        ),
      );

      await tester.pumpWidget(buildHarness());
      expect(find.text('First body.'), findsNothing);
      expect(find.text('Second body.'), findsNothing);

      await tester.tap(find.text('Second'));
      await tester.pumpAndSettle();
      expect(find.text('Second body.'), findsOneWidget);
      expect(find.text('First body.'), findsNothing);

      final prefixedSource = 'Intro before the toggles.\n\n' + source;
      controller.applyTextEditingValue(
        TextEditingValue(
          text: prefixedSource,
          selection: TextSelection.collapsed(offset: prefixedSource.length),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Second body.'), findsOneWidget);
      expect(find.text('First body.'), findsNothing);

      final editedSource = prefixedSource.replaceFirst(
        'Second body.',
        'Second body edited.',
      );
      controller.applyTextEditingValue(
        TextEditingValue(
          text: editedSource,
          selection: TextSelection.collapsed(
            offset:
                editedSource.indexOf('Second body edited.') +
                'Second body edited.'.length,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Second body edited.'), findsOneWidget);
      expect(find.text('First body.'), findsNothing);

      expect(controller.undo(), isTrue);
      await tester.pumpAndSettle();
      expect(find.text('Second body.'), findsOneWidget);
      expect(find.text('Second body edited.'), findsNothing);

      expect(controller.redo(), isTrue);
      await tester.pumpAndSettle();
      expect(find.text('Second body edited.'), findsOneWidget);
      expect(find.text('First body.'), findsNothing);
      expect(controller.state.document.source, editedSource);
    },
  );

  testWidgets('honors the HTML details open attribute without changing source', (
    tester,
  ) async {
    const source =
        '<details open>\n<summary>Initially open</summary>\n\nVisible body.\n\n</details>\n\n'
        '<details>\n<summary>Initially closed</summary>\n\nHidden body.\n\n</details>';
    final document = engine.parse(source);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: NoteMarkdownView(document: document),
          ),
        ),
      ),
    );

    expect(find.text('Visible body.'), findsOneWidget);
    expect(find.text('Hidden body.'), findsNothing);
    expect(document.source, source);

    await tester.tap(find.text('Initially open'));
    await tester.pumpAndSettle();
    expect(find.text('Visible body.'), findsNothing);

    await tester.tap(find.text('Initially closed'));
    await tester.pumpAndSettle();
    expect(find.text('Hidden body.'), findsOneWidget);
    expect(document.source, source);
  });

  testWidgets('does not activate reserved Project references', (tester) async {
    const source =
        '[Project](observant://project/project_1) and ![Project embed](observant://project/project_2)';
    final document = engine.parse(source);
    final opened = <String>[];
    expect(
      document.references.every(
        (reference) => reference.status == NoteMarkdownReferenceStatus.reserved,
      ),
      isTrue,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NoteMarkdownView(
            document: document,
            onOpenReference: (reference) => opened.add(reference.targetId),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Project'));
    await tester.tap(find.text('[Project embed]'));
    expect(opened, isEmpty);
  });

  testWidgets('delegates attachment links and embeds to injected resolver', (
    tester,
  ) async {
    const source =
        '![Diagram](observant-attachment://asset_image) and '
        '[PDF](observant-attachment://asset_pdf)';
    final document = engine.parse(source);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NoteMarkdownView(
            document: document,
            attachmentBuilder: (context, reference) =>
                Text('resolved:${reference.targetId}'),
          ),
        ),
      ),
    );
    expect(find.text('resolved:asset_image'), findsOneWidget);
    expect(find.text('resolved:asset_pdf'), findsOneWidget);
  });
  testWidgets('keeps table columns readable in narrow LTR and RTL layouts', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const source =
        '| Column 1 | Column 2 | Column 3 | Column 4 |\n'
        '| --- | --- | --- | --- |\n'
        '| Value one | Value two | Value three | Value four |';
    final document = engine.parse(source);

    for (final direction in [TextDirection.ltr, TextDirection.rtl]) {
      await tester.pumpWidget(
        MaterialApp(
          home: Directionality(
            textDirection: direction,
            child: Scaffold(
              body: SingleChildScrollView(
                child: NoteMarkdownView(document: document),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final tableFinder = find.byType(Table);
      expect(tableFinder, findsOneWidget);
      final table = tester.widget<Table>(tableFinder);
      expect(table.defaultColumnWidth, isA<FixedColumnWidth>());
      expect(
        (table.defaultColumnWidth as FixedColumnWidth).value,
        greaterThanOrEqualTo(120),
      );
      expect(tester.getSize(tableFinder).width, greaterThan(360));
      expect(tester.takeException(), isNull);
    }
  });
}
