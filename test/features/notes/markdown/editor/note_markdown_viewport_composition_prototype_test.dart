import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/markdown/editor/note_markdown_viewport_composition_plan.dart';
import 'package:observant/features/notes/markdown/editor/note_markdown_viewport_composition_prototype.dart';
import 'package:observant/features/notes/markdown/editor/note_markdown_viewport_layout_index.dart';
import 'package:observant/features/notes/markdown/note_markdown_engine.dart';

void main() {
  testWidgets('renders tappable interactive slots in source order', (
    tester,
  ) async {
    const source =
        'Before text.\n\n~~~mermaid\nflowchart TD\n~~~\n\nAfter text.';
    final document = const NoteMarkdownEngine().parse(source);
    final layout = NoteMarkdownViewportLayoutIndex.fromDocument(
      document: document,
      revision: 8,
      layoutKey: 'prototype',
      estimateHeight: (_) => 36,
    );
    final plan = NoteMarkdownViewportCompositionPlan.fromDocument(
      document: document,
      revision: 8,
      layoutIndex: layout,
    );
    var activated = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: NoteMarkdownViewportCompositionPrototype(
              plan: plan,
              slotBuilder: (context, entry, sourceSlice) => InkWell(
                key: ValueKey('slot-${entry.stableId}'),
                onTap: () => activated++,
                child: Text('Interactive: $sourceSlice'),
              ),
            ),
          ),
        ),
      ),
    );
    final slot = find.byKey(
      ValueKey('slot-${plan.interactiveEntries.single.stableId}'),
    );
    expect(
      tester.getTopLeft(find.textContaining('Before text.')).dy,
      lessThan(tester.getTopLeft(slot).dy),
    );
    expect(
      tester.getTopLeft(slot).dy,
      lessThan(tester.getTopLeft(find.textContaining('After text.')).dy),
    );
    await tester.tap(slot);
    expect(activated, 1);
    expect(plan.reconstructedSource, source);
  });
}
