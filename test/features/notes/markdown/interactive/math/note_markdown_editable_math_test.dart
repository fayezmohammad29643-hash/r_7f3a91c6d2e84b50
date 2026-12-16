import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/markdown/editor/note_markdown_document_controller.dart';
import 'package:observant/features/notes/markdown/interactive/math/note_markdown_editable_math.dart';
import 'package:observant/features/notes/markdown/interactive/math/note_markdown_math_model.dart';
import 'package:observant/features/notes/markdown/note_markdown_ast.dart';
import 'package:observant/features/notes/markdown/note_markdown_engine.dart';

NoteMarkdownNode _findMathNode(List<NoteMarkdownNode> nodes) {
  for (final node in nodes) {
    if (node.type == NoteMarkdownNodeType.inlineMath ||
        node.type == NoteMarkdownNodeType.mathBlock) {
      return node;
    }
    try {
      return _findMathNode(node.children);
    } on StateError {
      // Continue through sibling branches.
    }
  }
  throw StateError('No math node found.');
}

NoteMarkdownMathModel _modelFor(NoteMarkdownDocumentController controller) {
  final state = controller.state;
  return NoteMarkdownMathModel.tryFromNode(
    source: state.source,
    revision: state.revision,
    node: _findMathNode(state.document.blocks),
  )!;
}

Widget _host(
  NoteMarkdownDocumentController controller,
  NoteMarkdownMathModel model,
) {
  return MaterialApp(
    home: Scaffold(
      body: SingleChildScrollView(
        child: NoteMarkdownEditableMath(
          model: model,
          documentController: controller,
        ),
      ),
    ),
  );
}

void main() {
  group('NoteMarkdownEditableMath', () {
    testWidgets('cancel discards the draft without changing source or history', (
      tester,
    ) async {
      final controller = NoteMarkdownDocumentController(
        source: r'Value: $x^2$',
      );
      addTearDown(controller.dispose);
      final model = _modelFor(controller);
      await tester.pumpWidget(_host(controller, model));

      await tester.tap(find.text('تحرير'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'x^3');
      await tester.pumpAndSettle();
      await tester.tap(find.text('إلغاء'));
      await tester.pumpAndSettle();

      expect(controller.state.source, r'Value: $x^2$');
      expect(controller.undoDepth, 0);
      expect(controller.redoDepth, 0);
      expect(find.text('تحرير'), findsOneWidget);
    });

    testWidgets('commit applies one revision-checked interactive transaction', (
      tester,
    ) async {
      final controller = NoteMarkdownDocumentController(
        source: r'Value: $x^2$',
      );
      addTearDown(controller.dispose);
      final model = _modelFor(controller);
      await tester.pumpWidget(_host(controller, model));

      await tester.tap(find.text('تحرير'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'x^3');
      await tester.pumpAndSettle();

      expect(find.text('صالحة للمعاينة'), findsOneWidget);
      await tester.tap(find.text('تطبيق'));
      await tester.pumpAndSettle();

      expect(controller.state.source, r'Value: $x^3$');
      expect(controller.undoDepth, 1);
      expect(controller.state.lastTransaction?.origin, NoteEditOrigin.interactive);
      expect(controller.undo(), isTrue);
      expect(controller.state.source, r'Value: $x^2$');
    });

    testWidgets('stale session refuses to overwrite a newer document edit', (
      tester,
    ) async {
      final controller = NoteMarkdownDocumentController(
        source: r'Value: $x^2$',
      );
      addTearDown(controller.dispose);
      final model = _modelFor(controller);
      await tester.pumpWidget(_host(controller, model));

      await tester.tap(find.text('تحرير'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'x^3');
      await tester.pumpAndSettle();

      final current = controller.state;
      controller.apply(
        NoteEditTransaction(
          from: current.source.length,
          to: current.source.length,
          insert: '!',
          expectedRevision: current.revision,
        ),
      );
      await tester.tap(find.text('تطبيق'));
      await tester.pumpAndSettle();

      expect(controller.state.source, r'Value: $x^2$!');
      expect(controller.undoDepth, 1);
      expect(
        find.textContaining('تغير المستند أثناء التحرير'),
        findsOneWidget,
      );
    });
  });
}
