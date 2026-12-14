import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/markdown/editor/note_markdown_decorations.dart';
import 'package:observant/features/notes/markdown/editor/note_markdown_live_preview_projection.dart';
import 'package:observant/features/notes/markdown/note_markdown_engine.dart';

void main() {
  const engine = NoteMarkdownEngine();

  NoteMarkdownLivePreviewProjection project(
    String source,
    TextSelection selection,
  ) {
    final document = engine.parse(source);
    return NoteMarkdownLivePreviewProjection(
      document: document,
      decorations: NoteMarkdownDecorations.fromDocument(document),
      selection: selection,
    );
  }

  test('hides inline delimiters when the caret is outside formatting', () {
    const source = 'A **bold** and *italic* word.';
    final result = project(
      source,
      TextSelection.collapsed(offset: source.indexOf('A')),
    );

    expect(result.displayText, 'A bold and italic word.');
    expect(result.activeNodeIds, isEmpty);
  });

  test('reveals only the formatted span containing the caret', () {
    const source = 'A **bold** and *italic* word.';
    final result = project(
      source,
      TextSelection.collapsed(offset: source.indexOf('bold') + 2),
    );

    expect(result.displayText, 'A **bold** and italic word.');
    expect(result.activeNodeIds, hasLength(1));
  });

  test('reveals nested syntax for intersecting formatted selection', () {
    const source = 'A **bold _and italic_** word.';
    final result = project(
      source,
      TextSelection(
        baseOffset: source.indexOf('bold'),
        extentOffset: source.indexOf('italic') + 3,
      ),
    );

    expect(result.displayText, source.replaceFirst('A ', 'A '));
    expect(result.activeNodeIds.length, greaterThanOrEqualTo(2));
  });

  test(
    'maps display edits back to source without losing hidden delimiters',
    () {
      const source = 'A **bold** word.';
      final initial = project(
        source,
        TextSelection.collapsed(offset: source.indexOf('A')),
      );
      const editedDisplay = 'A bright word.';
      final sourceValue = initial.toSourceValue(
        previousSourceValue: TextEditingValue(
          text: source,
          selection: TextSelection.collapsed(offset: source.indexOf('A')),
        ),
        nextDisplayValue: const TextEditingValue(
          text: editedDisplay,
          selection: TextSelection.collapsed(offset: 8),
        ),
      );

      expect(sourceValue.text, 'A **bright** word.');
      expect(sourceValue.selection.extentOffset, 'A **bright**'.length);
    },
  );

  test('maps Arabic, emoji and combining text without splitting graphemes', () {
    const source = 'مرحبا **👩🏽‍💻 e\u0301** بالعالم';
    final caret = source.indexOf('بالعالم');
    final initial = project(source, TextSelection.collapsed(offset: caret));
    expect(initial.displayText, 'مرحبا 👩🏽‍💻 e\u0301 بالعالم');

    final displayOffset = initial.displayText.indexOf('e\u0301') + 1;
    final sourceOffset = initial.positionMap.displayToSource(displayOffset);
    expect(sourceOffset, greaterThan(source.indexOf('e\u0301')));
  });
}
