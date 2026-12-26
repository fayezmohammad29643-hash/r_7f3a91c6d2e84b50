import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/markdown/note_markdown_ast.dart';
import 'package:observant/features/notes/markdown/note_markdown_engine.dart';
import 'package:observant/features/notes/markdown/note_markdown_renderer.dart';

void main() {
  testWidgets(
    'P09.5 renders the shared fixture reading section without changing Markdown',
    (tester) async {
      final source = await File(
        'test/fixtures/notes/p09_service_parity.md',
      ).readAsString();
      const engine = NoteMarkdownEngine();
      final document = engine.parse(source);
      expect(document.source, source);
      expect(
        document.blocks.map((node) => node.type),
        contains(NoteMarkdownNodeType.table),
      );
      expect(
        document.references.map((reference) => reference.type),
        containsAll([
          NoteMarkdownReferenceType.note,
          NoteMarkdownReferenceType.noteEmbed,
          NoteMarkdownReferenceType.attachment,
          NoteMarkdownReferenceType.quranAyah,
          NoteMarkdownReferenceType.scheduleTask,
          NoteMarkdownReferenceType.project,
          NoteMarkdownReferenceType.tag,
          NoteMarkdownReferenceType.anchor,
        ]),
      );

      // Keep this widget contract focused on the static reading surface.
      // Link, embed, attachment, Math and Mermaid callbacks have dedicated
      // renderer tests; the shared fixture's full AST is asserted above.
      final readingSource = source.substring(
        0,
        source.indexOf('## Internal references'),
      );
      final readingDocument = engine.parse(readingSource);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: NoteMarkdownView(document: readingDocument),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('P09.5 service parity fixture'), findsOneWidget);
      expect(find.text('Preserve this callout'), findsOneWidget);
      expect(find.text('An open task'), findsOneWidget);
      expect(find.text('A completed task'), findsOneWidget);
      expect(find.text('Name'), findsOneWidget);
      expect(find.text('Value'), findsOneWidget);
      expect(readingDocument.source, readingSource);
      expect(document.source, source);
    },
  );
}
