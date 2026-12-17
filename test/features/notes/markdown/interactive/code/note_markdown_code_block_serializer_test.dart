import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/markdown/editor/note_markdown_document_controller.dart';
import 'package:observant/features/notes/markdown/interactive/code/note_markdown_code_block_controller.dart';
import 'package:observant/features/notes/markdown/interactive/code/note_markdown_code_block_serializer.dart';
import 'package:observant/features/notes/markdown/note_markdown_ast.dart';

void main() {
  group('Code Block serializer', () {
    test('body replacement preserves fence, info string, and surroundings', () {
      final fence = String.fromCharCode(96);
      final source =
          'before\n' +
          fence * 3 +
          'Dart extra=1\nprint(1);\n' +
          fence * 3 +
          '\nafter';
      final document = NoteMarkdownDocumentController(source: source);
      addTearDown(document.dispose);
      final model = NoteMarkdownCodeBlockController(document)
          .begin(findCode(document.state.document.blocks))
          .model;
      final edit = NoteMarkdownCodeBlockSerializer.body(
        model: model,
        currentSource: source,
        currentRevision: document.state.revision,
        newContent: 'print(2);',
      );
      final next = source.replaceRange(
        edit.range.start,
        edit.range.end,
        edit.replacement,
      );
      expect(
        next,
        'before\n' +
            fence * 3 +
            'Dart extra=1\nprint(2);\n' +
            fence * 3 +
            '\nafter',
      );
    });

    test('normalizes inserted LF to original LF or CRLF style', () {
      for (final item in [
        ('~~~dart\nold\n~~~', 'one\ntwo', 'one\ntwo\n'),
        ('~~~dart\r\nold\r\n~~~', 'one\ntwo', 'one\r\ntwo\r\n'),
      ]) {
        final document = NoteMarkdownDocumentController(source: item.$1);
        addTearDown(document.dispose);
        final model = NoteMarkdownCodeBlockController(document)
            .begin(findCode(document.state.document.blocks))
            .model;
        final edit = NoteMarkdownCodeBlockSerializer.body(
          model: model,
          currentSource: item.$1,
          currentRevision: document.state.revision,
          newContent: item.$2,
        );
        expect(edit.replacement, item.$3);
      }
    });

    test('rejects fence collision instead of resizing delimiters', () {
      const source = '~~~dart\nold\n~~~';
      final document = NoteMarkdownDocumentController(source: source);
      addTearDown(document.dispose);
      final model = NoteMarkdownCodeBlockController(document)
          .begin(findCode(document.state.document.blocks))
          .model;
      expect(
        () => NoteMarkdownCodeBlockSerializer.body(
          model: model,
          currentSource: source,
          currentRevision: model.revision,
          newContent: 'safe\n~~~\nunsafe',
        ),
        throwsA(isA<NoteMarkdownCodeBlockSerializationException>()),
      );
    });

    test('language edit changes only token and preserves metadata spacing', () {
      final fence = String.fromCharCode(96);
      final source = fence * 3 + 'Dart   title=sample\nprint(1);\n' + fence * 3;
      final document = NoteMarkdownDocumentController(source: source);
      addTearDown(document.dispose);
      final model = NoteMarkdownCodeBlockController(document)
          .begin(findCode(document.state.document.blocks))
          .model;
      final edit = NoteMarkdownCodeBlockSerializer.language(
        model: model,
        currentSource: source,
        currentRevision: model.revision,
        newLanguage: 'python',
      );
      expect(
        source.replaceRange(edit.range.start, edit.range.end, edit.replacement),
        fence * 3 + 'python   title=sample\nprint(1);\n' + fence * 3,
      );
    });

    test(
      'inserts language into an empty info string and preserves metadata',
      () {
        final fence = String.fromCharCode(96);
        final source = fence * 3 + '   \nbody\n' + fence * 3;
        final document = NoteMarkdownDocumentController(source: source);
        addTearDown(document.dispose);
        final model = NoteMarkdownCodeBlockController(document)
            .begin(findCode(document.state.document.blocks))
            .model;
        final edit = NoteMarkdownCodeBlockSerializer.language(
          model: model,
          currentSource: source,
          currentRevision: model.revision,
          newLanguage: 'dart',
        );
        expect(
          source.replaceRange(
            edit.range.start,
            edit.range.end,
            edit.replacement,
          ),
          fence * 3 + '   dart\nbody\n' + fence * 3,
        );
      },
    );

    test('accepts common language identifiers containing hash', () {
      const source = '~~~dart\\nold\\n~~~';
      final document = NoteMarkdownDocumentController(source: source);
      addTearDown(document.dispose);
      final model = NoteMarkdownCodeBlockController(document)
          .begin(findCode(document.state.document.blocks))
          .model;
      final edit = NoteMarkdownCodeBlockSerializer.language(
        model: model,
        currentSource: source,
        currentRevision: model.revision,
        newLanguage: 'C#',
      );
      expect(
        source.replaceRange(edit.range.start, edit.range.end, edit.replacement),
        '~~~C#\\nold\\n~~~',
      );
    });

    test('rejects language aliases owned by Math and Mermaid features', () {
      const source = '~~~dart\nold\n~~~';
      final document = NoteMarkdownDocumentController(source: source);
      addTearDown(document.dispose);
      final model = NoteMarkdownCodeBlockController(document)
          .begin(findCode(document.state.document.blocks))
          .model;
      for (final language in [
        'math',
        'latex',
        'tex',
        'katex',
        'mermaid',
        'mmd',
        'diagram',
        'chart',
        'flowchart',
        'mindmap',
        'gantt',
        'erd',
        'erdiagram',
        'sequencediagram',
        'classdiagram',
        'statediagram',
      ]) {
        expect(
          () => NoteMarkdownCodeBlockSerializer.language(
            model: model,
            currentSource: source,
            currentRevision: model.revision,
            newLanguage: language,
          ),
          throwsA(isA<NoteMarkdownCodeBlockSerializationException>()),
          reason: language,
        );
      }
    });

    test('rejects stale model and invalid language identifiers', () {
      const source = '~~~dart\nold\n~~~';
      final document = NoteMarkdownDocumentController(source: source);
      addTearDown(document.dispose);
      final model = NoteMarkdownCodeBlockController(document)
          .begin(findCode(document.state.document.blocks))
          .model;
      expect(
        () => NoteMarkdownCodeBlockSerializer.body(
          model: model,
          currentSource: source + '!',
          currentRevision: model.revision + 1,
          newContent: 'new',
        ),
        throwsA(isA<NoteMarkdownCodeBlockSerializationException>()),
      );
      expect(
        () => NoteMarkdownCodeBlockSerializer.language(
          model: model,
          currentSource: source,
          currentRevision: model.revision,
          newLanguage: 'dart\n~~~',
        ),
        throwsA(isA<NoteMarkdownCodeBlockSerializationException>()),
      );
    });
  });
}

NoteMarkdownNode findCode(List<NoteMarkdownNode> nodes) {
  for (final node in nodes) {
    if (node.type == NoteMarkdownNodeType.codeBlock) return node;
    final nested = findCodeOrNull(node.children);
    if (nested != null) return nested;
  }
  throw StateError('Code block test fixture did not parse.');
}

NoteMarkdownNode? findCodeOrNull(List<NoteMarkdownNode> nodes) {
  for (final node in nodes) {
    if (node.type == NoteMarkdownNodeType.codeBlock) return node;
    final nested = findCodeOrNull(node.children);
    if (nested != null) return nested;
  }
  return null;
}
