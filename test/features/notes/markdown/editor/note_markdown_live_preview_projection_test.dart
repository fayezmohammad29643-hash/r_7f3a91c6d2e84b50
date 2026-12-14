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

  test(
    'hides heading markers and styles structural blocks outside the caret',
    () {
      const source = '# Heading\n\nTail';
      final result = project(
        source,
        TextSelection.collapsed(offset: source.indexOf('Tail')),
      );

      expect(result.displayText, 'Heading\n\nTail');
      expect(result.activeNodeIds, isEmpty);
    },
  );

  test(
    'renders nested list markers and quote bars without changing source',
    () {
      const source =
          '# Heading\n\n- First\n  - Nested\n\n> Quoted\n> second line\n\nTail';
      final result = project(
        source,
        TextSelection.collapsed(offset: source.indexOf('Tail')),
      );

      expect(
        result.displayText,
        'Heading\n\n• First\n  • Nested\n\n│ Quoted\n│ second line\n\nTail',
      );
      expect(result.source, source);
      expect(result.positionMap.displayText.length, source.length - 2);
    },
  );

  test('reveals only the structural syntax whose block contains the caret', () {
    const source =
        '# Heading\n\n- First\n  - Nested\n\n> Quoted\n> second line';
    final result = project(
      source,
      TextSelection.collapsed(offset: source.indexOf('Nested') + 2),
    );

    expect(
      result.displayText,
      'Heading\n\n- First\n  - Nested\n\n│ Quoted\n│ second line',
    );
  });

  test('selection crossing list items reveals their Markdown prefixes', () {
    const source = '- First\n- Second\n\nTail';
    final result = project(
      source,
      TextSelection(
        baseOffset: source.indexOf('First'),
        extentOffset: source.indexOf('Second') + 'Second'.length,
      ),
    );

    expect(result.displayText, source);
  });

  test(
    'editing projected list text preserves the original Markdown marker',
    () {
      const source = '- First item\n\nTail';
      final initial = project(
        source,
        TextSelection.collapsed(offset: source.indexOf('Tail')),
      );
      const editedDisplay = '• Updated item\n\nTail';
      final sourceValue = initial.toSourceValue(
        previousSourceValue: TextEditingValue(
          text: source,
          selection: TextSelection.collapsed(offset: source.indexOf('Tail')),
        ),
        nextDisplayValue: const TextEditingValue(
          text: editedDisplay,
          selection: TextSelection.collapsed(offset: 14),
        ),
      );

      expect(sourceValue.text, '- Updated item\n\nTail');
    },
  );

  test(
    'replacing the complete projected document replaces leading hidden syntax',
    () {
      const source = '# Old heading\n\nBody';
      final initial = project(
        source,
        TextSelection.collapsed(offset: source.length),
      );
      const replacement = '# New heading\n\nReplacement body';
      final updated = initial.toSourceValue(
        previousSourceValue: TextEditingValue(
          text: source,
          selection: TextSelection.collapsed(offset: source.length),
        ),
        nextDisplayValue: const TextEditingValue(
          text: replacement,
          selection: TextSelection.collapsed(offset: 31),
        ),
      );

      expect(updated.text, replacement);
    },
  );

  test(
    'preserves a multi-line selection across different inline formats',
    () {
      const source = 'First **bold** line\nsecond *italic* line\nthird';
      final start = source.indexOf('**');
      final italicClose = source.indexOf('*', source.indexOf('italic') + 6);
      final selection = TextSelection(
        baseOffset: start,
        extentOffset: italicClose + 1,
      );
      final result = project(source, selection);
      final sourceValue = TextEditingValue(text: source, selection: selection);

      expect(result.displayText, source);
      expect(result.activeNodeIds, hasLength(2));
      final displayValue = result.toDisplayValue(sourceValue);
      expect(displayValue.selection, selection);
      final roundTrip = result.toSourceValue(
        previousSourceValue: sourceValue,
        nextDisplayValue: displayValue,
      );
      expect(roundTrip.text, source);
      expect(roundTrip.selection, selection);
    },
  );

  test('deleting a multi-line selection removes complete formatted spans', () {
    const source = 'قبل **مرحبا** وبعد\nثم *نص* أخير';
    final start = source.indexOf('**');
    final italicClose = source.indexOf('*', source.indexOf('نص') + 2);
    final selection = TextSelection(
      baseOffset: start,
      extentOffset: italicClose + 1,
    );
    final projection = project(source, selection);
    final sourceValue = TextEditingValue(text: source, selection: selection);
    final displayValue = projection.toDisplayValue(sourceValue);
    final nextText = displayValue.text.replaceRange(
      displayValue.selection.start,
      displayValue.selection.end,
      '',
    );
    final updated = projection.toSourceValue(
      previousSourceValue: sourceValue,
      nextDisplayValue: TextEditingValue(
        text: nextText,
        selection: TextSelection.collapsed(offset: displayValue.selection.start),
      ),
    );

    expect(updated.text, 'قبل  أخير');
    expect(updated.selection.extentOffset, 'قبل '.length);
  });

  test('replacing a multi-line selection keeps surrounding Markdown valid', () {
    const source = 'قبل **مرحبا** وبعد\nثم *نص* أخير';
    final start = source.indexOf('**');
    final italicClose = source.indexOf('*', source.indexOf('نص') + 2);
    final selection = TextSelection(
      baseOffset: start,
      extentOffset: italicClose + 1,
    );
    final projection = project(source, selection);
    final sourceValue = TextEditingValue(text: source, selection: selection);
    final displayValue = projection.toDisplayValue(sourceValue);
    final nextText = displayValue.text.replaceRange(
      displayValue.selection.start,
      displayValue.selection.end,
      'بديل',
    );
    final updated = projection.toSourceValue(
      previousSourceValue: sourceValue,
      nextDisplayValue: TextEditingValue(
        text: nextText,
        selection: TextSelection.collapsed(
          offset: displayValue.selection.start + 'بديل'.length,
        ),
      ),
    );

    expect(updated.text, 'قبل بديل أخير');
    expect(updated.selection.extentOffset, 'قبل بديل'.length);
  });

  test('preserves Arabic IME composing ranges after hidden syntax', () {
    const source = '**مرحبا** mixed English\nsecond *سطر*';
    final caret = source.indexOf('mixed') + 2;
    final composing = TextRange(
      start: source.indexOf('mixed') + 1,
      end: source.indexOf('mixed') + 4,
    );
    final sourceValue = TextEditingValue(
      text: source,
      selection: TextSelection.collapsed(offset: caret),
      composing: composing,
    );
    final projection = project(source, sourceValue.selection);
    final displayValue = projection.toDisplayValue(sourceValue);

    expect(displayValue.text, 'مرحبا mixed English\nsecond سطر');
    expect(
      displayValue.selection.extentOffset,
      displayValue.text.indexOf('mixed') + 2,
    );
    expect(
      displayValue.composing,
      TextRange(
        start: displayValue.text.indexOf('mixed') + 1,
        end: displayValue.text.indexOf('mixed') + 4,
      ),
    );

    final roundTrip = projection.toSourceValue(
      previousSourceValue: sourceValue,
      nextDisplayValue: displayValue,
    );
    expect(roundTrip.selection, sourceValue.selection);
    expect(roundTrip.composing, composing);
    expect(roundTrip.text, source);
  });

  test('inserts text inside formatted Arabic without dropping delimiters', () {
    const source = 'قبل **مرحبا** وبعد';
    final caret = source.indexOf('مرحبا') + 'مرحبا'.length;
    final projection = project(
      source,
      TextSelection.collapsed(offset: caret),
    );
    final display = projection.toDisplayValue(
      TextEditingValue(
        text: source,
        selection: TextSelection.collapsed(offset: caret),
      ),
    );
    final updatedDisplay = display.text.replaceRange(caret, caret, ' بك');
    final updated = projection.toSourceValue(
      previousSourceValue: TextEditingValue(
        text: source,
        selection: TextSelection.collapsed(offset: caret),
      ),
      nextDisplayValue: TextEditingValue(
        text: updatedDisplay,
        selection: TextSelection.collapsed(offset: caret + ' بك'.length),
      ),
    );

    expect(updated.text, 'قبل **مرحبا بك** وبعد');
    expect(updated.selection.extentOffset, caret + ' بك'.length);
  });
}
