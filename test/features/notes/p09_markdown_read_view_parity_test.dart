import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/markdown/note_markdown_ast.dart';
import 'package:observant/features/notes/markdown/note_markdown_engine.dart';
import 'package:observant/features/notes/markdown/note_markdown_renderer.dart';

void main() {
  testWidgets(
    'P09.5 renders the shared Observant parity fixture without changing Markdown',
    (tester) async {
      final source = await File(
        'test/fixtures/notes/p09_service_parity.md',
      ).readAsString();
      final document = const NoteMarkdownEngine().parse(source);
      final openedReferences = <NoteMarkdownReference>[];
      final resolvedAttachments = <String>[];
      final renderedEmbeds = <String>[];

      expect(document.source, source);
      expect(
        document.blocks.map((node) => node.type),
        contains(NoteMarkdownNodeType.table),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: NoteMarkdownView(
                document: document,
                onOpenReference: openedReferences.add,
                attachmentBuilder: (context, reference) {
                  resolvedAttachments.add(reference.targetId);
                  return Text('attachment:${reference.targetId}');
                },
                embedBuilder: (context, reference, stack, depth) {
                  renderedEmbeds.add(reference.targetId);
                  return Text('embed:${reference.targetId}');
                },
                mathBuilder: (context, source) => const Text('math-rendered'),
                mermaidBuilder: (context, source) =>
                    const Text('mermaid-rendered'),
              ),
            ),
          ),
        ),
      );
      // This is a static renderer contract; do not wait for unrelated or
      // framework-owned animations to settle before asserting rendered output.
      await tester.pump();

      expect(find.text('P09.5 service parity fixture'), findsOneWidget);
      expect(find.text('Preserve this callout'), findsOneWidget);
      expect(find.text('An open task'), findsOneWidget);
      expect(find.text('A completed task'), findsOneWidget);
      expect(find.text('Name'), findsOneWidget);
      expect(find.text('Value'), findsOneWidget);
      expect(find.text('math-rendered'), findsOneWidget);
      expect(find.text('mermaid-rendered'), findsOneWidget);
      expect(
        resolvedAttachments,
        ['p09-fixture-attachment', 'p09-fixture-attachment'],
      );
      expect(find.text('attachment:p09-fixture-attachment'), findsNWidgets(2));
      expect(renderedEmbeds, ['embedded_note']);
      expect(find.text('embed:embedded_note'), findsOneWidget);

      await tester.tap(find.text('Internal note'));
      await tester.pump();
      expect(openedReferences, hasLength(1));
      expect(openedReferences.single.type, NoteMarkdownReferenceType.note);
      expect(openedReferences.single.targetId, 'target_note');

      expect(document.source, source);
    },
  );
}
