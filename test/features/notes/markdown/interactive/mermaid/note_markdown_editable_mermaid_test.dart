import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/markdown/editor/note_markdown_document_controller.dart';
import 'package:observant/features/notes/markdown/interactive/mermaid/note_markdown_editable_mermaid.dart';
import 'package:observant/features/notes/markdown/interactive/mermaid/note_markdown_mermaid_model.dart';
import 'package:observant/features/notes/markdown/interactive/mermaid/note_markdown_mermaid_validator.dart';
import 'package:observant/features/notes/markdown/note_markdown_ast.dart';

void main() {
  const initial =
      'before\n\n~~~mermaid title=demo\nflowchart TD\n  A --> B\n~~~\n\nafter';
  NoteMarkdownMermaidModel modelFor(NoteMarkdownDocumentController controller) {
    final document = controller.state.document;
    final node = document.blocks.singleWhere(
      (n) => n.type == NoteMarkdownNodeType.mermaidBlock,
    );
    return NoteMarkdownMermaidModel.tryFromNode(
      source: document.source,
      revision: controller.state.revision,
      node: node,
    )!;
  }

  Widget host(
    NoteMarkdownDocumentController c,
    NoteMarkdownMermaidModel m, {
    VoidCallback? changed,
    NoteMarkdownMermaidValidator? validator,
  }) => MaterialApp(
    home: Scaffold(
      body: NoteMarkdownEditableMermaid(
        model: m,
        documentController: c,
        validator:
            validator ?? NoteMarkdownMermaidValidator.forInstalledRenderer(),
        onDocumentChanged: changed,
      ),
    ),
  );

  testWidgets(
    'draft edits preview without changing canonical source until commit',
    (tester) async {
      final c = NoteMarkdownDocumentController(source: initial);
      final model = modelFor(c);
      var changed = 0;
      await tester.pumpWidget(host(c, model, changed: () => changed++));
      expect(find.text('مخطط Mermaid'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('edit-mermaid')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('mermaid-source-field')),
        'flowchart TD\n  A --> C',
      );
      await tester.pumpAndSettle();
      expect(c.state.source, initial);
      expect(c.undoDepth, 0);
      expect(find.byKey(const ValueKey('commit-mermaid')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('commit-mermaid')));
      await tester.pumpAndSettle();
      expect(
        c.state.source,
        contains('~~~mermaid title=demo\nflowchart TD\n  A --> C\n~~~'),
      );
      expect(c.state.source, startsWith('before\n\n'));
      expect(c.state.source, endsWith('\n\nafter'));
      expect(c.undoDepth, 1);
      expect(changed, 1);
      expect(c.undo(), isTrue);
      expect(c.state.source, initial);
      c.dispose();
    },
  );

  testWidgets(
    'preserves CRLF, four-character fences and surrounding source on commit',
    (tester) async {
      const crlfSource =
          'before\r\n\r\n~~~~mermaid title=demo\r\nflowchart TD\r\n'
          '  A --> B\r\n~~~~\r\n\r\nafter';
      final c = NoteMarkdownDocumentController(source: crlfSource);
      final model = modelFor(c);
      await tester.pumpWidget(host(c, model));
      await tester.tap(find.byKey(const ValueKey('edit-mermaid')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('mermaid-source-field')),
        'flowchart TD\n  A --> C',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('commit-mermaid')));
      await tester.pumpAndSettle();

      expect(c.state.source, contains('~~~~mermaid title=demo\r\n'));
      expect(c.state.source, contains('flowchart TD\r\n  A --> C\r\n~~~~'));
      expect(c.state.source, endsWith('\r\n\r\nafter'));
      expect(RegExp(r'(?<!\r)\n').hasMatch(c.state.source), isFalse);
      expect(c.undoDepth, 1);
      expect(c.undo(), isTrue);
      expect(c.state.source, crlfSource);
      expect(c.redo(), isTrue);
      expect(c.state.source, contains('A --> C\r\n~~~~'));
      c.dispose();
    },
  );

  testWidgets('cancel discards draft and leaves source and history untouched', (
    tester,
  ) async {
    final c = NoteMarkdownDocumentController(source: initial);
    final model = modelFor(c);
    await tester.pumpWidget(host(c, model));
    await tester.tap(find.byKey(const ValueKey('edit-mermaid')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('mermaid-source-field')),
      'flowchart TD\nA --> C',
    );
    await tester.tap(find.byKey(const ValueKey('cancel-mermaid')));
    await tester.pumpAndSettle();
    expect(c.state.source, initial);
    expect(c.undoDepth, 0);
    c.dispose();
  });

  testWidgets('unsafe draft is never committable', (tester) async {
    final c = NoteMarkdownDocumentController(source: initial);
    final model = modelFor(c);
    await tester.pumpWidget(host(c, model));
    await tester.tap(find.byKey(const ValueKey('edit-mermaid')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('mermaid-source-field')),
      'flowchart TD\nA --> B\nclick A "https://bad.test"',
    );
    await tester.pumpAndSettle();
    final button = tester.widget<FilledButton>(
      find.byKey(const ValueKey('commit-mermaid')),
    );
    expect(button.onPressed, isNull);
    expect(c.state.source, initial);
    c.dispose();
  });

  testWidgets('stale revision disables editing and preserves source', (
    tester,
  ) async {
    final c = NoteMarkdownDocumentController(source: initial);
    final model = modelFor(c);
    c.apply(
      NoteEditTransaction(
        from: 0,
        to: 0,
        insert: 'new\n',
        expectedRevision: c.state.revision,
      ),
    );
    await tester.pumpWidget(host(c, model));
    final button = tester.widget<TextButton>(
      find.byKey(const ValueKey('edit-mermaid')),
    );
    expect(button.onPressed, isNull);
    expect(c.state.source, startsWith('new\n'));
    c.dispose();
  });

  testWidgets(
    'renderer failures reveal source instead of retaining old scene',
    (tester) async {
      final c = NoteMarkdownDocumentController(source: initial);
      final model = modelFor(c);
      final permissiveValidator = NoteMarkdownMermaidValidator(
        supportedDiagramTypes:
            NoteMarkdownMermaidValidator.installedSupportedDiagramTypes,
        syntaxValidator: (_) => true,
      );
      await tester.pumpWidget(host(c, model, validator: permissiveValidator));
      await tester.tap(find.byKey(const ValueKey('edit-mermaid')));
      await tester.pumpAndSettle();
      const invalidRendererSource = 'flowchart TD\nA -->';
      await tester.enterText(
        find.byKey(const ValueKey('mermaid-source-field')),
        invalidRendererSource,
      );
      await tester.pumpAndSettle();

      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is SelectableText && widget.data == invalidRendererSource,
        ),
        findsOneWidget,
      );
      expect(c.state.source, initial);
      expect(c.undoDepth, 0);
      c.dispose();
    },
  );

  testWidgets('reuses initial validation across unrelated widget rebuilds', (
    tester,
  ) async {
    final c = NoteMarkdownDocumentController(source: initial);
    final model = modelFor(c);
    var parserCalls = 0;
    final validator = NoteMarkdownMermaidValidator(
      supportedDiagramTypes:
          NoteMarkdownMermaidValidator.installedSupportedDiagramTypes,
      syntaxValidator: (_) {
        parserCalls++;
        return true;
      },
    );
    await tester.pumpWidget(host(c, model, validator: validator));
    expect(parserCalls, 1);
    await tester.pumpWidget(host(c, model, validator: validator));
    expect(parserCalls, 1);
    c.dispose();
  });
}
