import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/markdown/editor/note_markdown_document_controller.dart';
import 'package:observant/features/notes/markdown/interactive/code/note_markdown_code_block_controller.dart';
import 'package:observant/features/notes/markdown/interactive/code/note_markdown_code_block_model.dart';
import 'package:observant/features/notes/markdown/interactive/code/note_markdown_code_block_serializer.dart';
import 'package:observant/features/notes/markdown/interactive/code/note_markdown_code_block_source_map.dart';
import 'package:observant/features/notes/markdown/note_markdown_ast.dart';

void main() {
  group('Code Block 6.1 audit acceptance matrix', () {
    test('maps backtick and tilde fences with minimum and longer delimiters', () {
      for (final fixture in [
        ('```dart\nprint(1);\n```', '`', 3),
        ('`````python\nprint(1);\n`````', '`', 5),
        ('~~~dart\nprint(1);\n~~~', '~', 3),
        ('~~~~~python\nprint(1);\n~~~~~~', '~', 5),
      ]) {
        final document = NoteMarkdownDocumentController(source: fixture.$1);
        addTearDown(document.dispose);
        final model = _model(document);
        expect(model.fenceCharacter, fixture.$2);
        expect(model.fenceLength, fixture.$3);
        expect(
          fixture.$1.substring(
            model.openingFenceTokenRange.start,
            model.openingFenceTokenRange.end,
          ),
          List.filled(fixture.$3, fixture.$2).join(),
        );
        expect(
          fixture.$1.substring(
            model.closingFenceTokenRange.start,
            model.closingFenceTokenRange.end,
          ),
          startsWith(List.filled(fixture.$3, fixture.$2).join()),
        );
      }
    });

    test('preserves indentation, info string casing and additional tokens', () {
      const source = '  ```Dart   title=demo linenos\nprint(1);\n  ```';
      final document = NoteMarkdownDocumentController(source: source);
      addTearDown(document.dispose);
      final model = _model(document);
      expect(model.openingIndentation, '  ');
      expect(model.rawInfoString, 'Dart   title=demo linenos');
      expect(model.language, 'dart');
      expect(
        source.substring(
          model.infoStringRange.start,
          model.infoStringRange.end,
        ),
        'Dart   title=demo linenos',
      );
    });

    test('maps empty, one-line, trailing-newline and blank-line bodies', () {
      for (final fixture in [
        ('~~~dart\n\n~~~', '\n'),
        ('~~~dart\nprint(1);\n~~~', 'print(1);\n'),
        ('~~~dart\nfirst\n\nsecond\n\n~~~', 'first\n\nsecond\n\n'),
      ]) {
        final document = NoteMarkdownDocumentController(source: fixture.$1);
        addTearDown(document.dispose);
        final model = _model(document);
        expect(model.contentSnapshot, fixture.$2);
        expect(
          fixture.$1.substring(model.contentRange.start, model.contentRange.end),
          fixture.$2,
        );
      }
    });

    test('maps empty and unknown info strings without inventing a language', () {
      for (final fixture in [
        ('~~~   \nbody\n~~~', ''),
        ('~~~unknown-ext\nbody\n~~~', 'unknown-ext'),
        ('~~~DART\nbody\n~~~', 'dart'),
      ]) {
        final document = NoteMarkdownDocumentController(source: fixture.$1);
        addTearDown(document.dispose);
        final model = _model(document);
        expect(model.language, fixture.$2);
      }
    });

    test('preserves LF and CRLF source offsets and body bytes', () {
      for (final fixture in [
        ('~~~dart\nfirst\nsecond\n~~~', '\n'),
        ('~~~dart\r\nfirst\r\nsecond\r\n~~~', '\r\n'),
      ]) {
        final document = NoteMarkdownDocumentController(source: fixture.$1);
        addTearDown(document.dispose);
        final model = _model(document);
        expect(model.lineEnding, fixture.$2);
        expect(
          fixture.$1.substring(model.contentRange.start, model.contentRange.end),
          'first${fixture.$2}second${fixture.$2}',
        );
      }
    });

    test('maps Arabic, mixed direction, combining marks, emoji, tabs and long lines', () {
      final longLine = List.filled(2048, 'x').join();
      final source =
          'قبل 👩🏽‍💻\n~~~text\n// مرحبا English e' +
          String.fromCharCode(0x301) +
          '\n\tvalue = 1;  \n' +
          longLine +
          '\n~~~\nبعد';
      final document = NoteMarkdownDocumentController(source: source);
      addTearDown(document.dispose);
      final model = _model(document);
      expect(model.contentSnapshot, contains('// مرحبا English'));
      expect(model.contentSnapshot, contains('\tvalue = 1;  '));
      expect(model.contentSnapshot, contains(longLine));
      expect(source.substring(model.blockRange.start, model.blockRange.end),
          model.sourceSnapshot);
    });

    test('does not confuse non-closing backticks or tildes inside the body', () {
      const source = '~~~text\n```\n~~~~ not a close\n~~~x\n~~~';
      final document = NoteMarkdownDocumentController(source: source);
      addTearDown(document.dispose);
      final model = _model(document);
      expect(model.contentSnapshot, '```\n~~~~ not a close\n~~~x\n');
    });

    test('rejects unclosed fences and container-prefixed fenced blocks', () {
      for (final source in [
        '~~~dart\nprint(1);\n',
        '> ```dart\n> print(1);\n> ```',
        '- ```dart\n  print(1);\n  ```',
      ]) {
        final document = NoteMarkdownDocumentController(source: source);
        addTearDown(document.dispose);
        final node = _findCodeOrFirst(document.state.document.blocks);
        expect(
          () => NoteMarkdownCodeBlockSourceMap.map(
            state: document.state,
            node: node,
          ),
          throwsA(isA<NoteMarkdownCodeBlockMappingException>()),
        );
      }
    });

    test('rejects indented code rather than fabricating fence metadata', () {
      const source = '    print(1);';
      final document = NoteMarkdownDocumentController(source: source);
      addTearDown(document.dispose);
      expect(
        () => NoteMarkdownCodeBlockSourceMap.map(
          state: document.state,
          node: document.state.document.blocks.first,
        ),
        throwsA(isA<NoteMarkdownCodeBlockMappingException>()),
      );
    });

    test('body serialization preserves all source outside the body range', () {
      const source = '# قبل\n\n  ```Dart title=x\nprint(1);\n  ```\n\nبعد';
      final document = NoteMarkdownDocumentController(source: source);
      addTearDown(document.dispose);
      final model = _model(document);
      final replacement = NoteMarkdownCodeBlockSerializer.body(
        model: model,
        currentSource: source,
        currentRevision: model.revision,
        newContent: 'print(2);',
      );
      final next = source.replaceRange(
        replacement.range.start,
        replacement.range.end,
        replacement.replacement,
      );
      expect(next, '# قبل\n\n  ```Dart title=x\nprint(2);\n  ```\n\nبعد');
      expect(next, startsWith('# قبل\n\n  ```Dart title=x\n'));
      expect(next, endsWith('  ```\n\nبعد'));
    });

    test('language serialization changes only the language token', () {
      const source = '~~~Dart   title=demo linenos\nprint(1);\n~~~';
      final document = NoteMarkdownDocumentController(source: source);
      addTearDown(document.dispose);
      final model = _model(document);
      final replacement = NoteMarkdownCodeBlockSerializer.language(
        model: model,
        currentSource: source,
        currentRevision: model.revision,
        newLanguage: 'python',
      );
      final next = source.replaceRange(
        replacement.range.start,
        replacement.range.end,
        replacement.replacement,
      );
      expect(next, '~~~python   title=demo linenos\nprint(1);\n~~~');
    });

    test('rejects fence collision without changing document state or history', () {
      const source = '~~~dart\nold\n~~~';
      final document = NoteMarkdownDocumentController(source: source);
      addTearDown(document.dispose);
      final adapter = NoteMarkdownCodeBlockController(document);
      final session = adapter.begin(_findCode(document.state.document.blocks));
      final before = document.state;
      final result = adapter.editBody(
        session: session,
        content: 'safe\n~~~\nunsafe',
      );
      expect(result.isApplied, isFalse);
      expect(document.state.source, before.source);
      expect(document.state.revision, before.revision);
      expect(document.state.selection, before.selection);
      expect(document.undoDepth, 0);
    });

    test('rejects stale source revisions and active IME composition atomically', () {
      const source = '~~~dart\nold\n~~~';
      final document = NoteMarkdownDocumentController(source: source);
      addTearDown(document.dispose);
      final adapter = NoteMarkdownCodeBlockController(document);
      final session = adapter.begin(_findCode(document.state.document.blocks));
      document.apply(
        NoteEditTransaction(
          from: source.length,
          to: source.length,
          insert: '!',
          expectedRevision: document.state.revision,
        ),
      );
      final staleState = document.state;
      final stale = adapter.editBody(session: session, content: 'stale');
      expect(stale.isApplied, isFalse);
      expect(document.state.source, staleState.source);
      expect(document.state.revision, staleState.revision);

      final freshSession = adapter.begin(_findCode(document.state.document.blocks));
      document.updateSelection(
        document.state.selection,
        composingRange: const TextRange(start: 4, end: 6),
      );
      final composingState = document.state;
      final composing = adapter.editBody(
        session: freshSession,
        content: 'during composition',
      );
      expect(composing.isApplied, isFalse);
      expect(document.state.source, composingState.source);
      expect(document.undoDepth, 1);
    });

    test('repeated body edits create ordered shared undo and redo entries', () {
      const source = 'before\n~~~dart\none\n~~~\nafter';
      final document = NoteMarkdownDocumentController(
        source: source,
        selection: const TextSelection.collapsed(offset: 2),
      );
      addTearDown(document.dispose);
      final adapter = NoteMarkdownCodeBlockController(document);
      var session = adapter.begin(_findCode(document.state.document.blocks));
      expect(adapter.editBody(session: session, content: 'two').isApplied, isTrue);
      final once = document.state.source;
      session = adapter.begin(_findCode(document.state.document.blocks));
      expect(adapter.editBody(session: session, content: 'three').isApplied, isTrue);
      final twice = document.state.source;
      expect(document.undoDepth, 2);
      expect(document.undo(), isTrue);
      expect(document.state.source, once);
      expect(document.undo(), isTrue);
      expect(document.state.source, source);
      expect(document.state.selection, const TextSelection.collapsed(offset: 2));
      expect(document.redo(), isTrue);
      expect(document.state.source, once);
      expect(document.redo(), isTrue);
      expect(document.state.source, twice);
    });

    test('a failed serializer operation preserves source, revision and history', () {
      const source = '~~~dart\nold\n~~~';
      final document = NoteMarkdownDocumentController(source: source);
      addTearDown(document.dispose);
      final model = _model(document);
      final before = document.state;
      expect(
        () => NoteMarkdownCodeBlockSerializer.language(
          model: model,
          currentSource: source,
          currentRevision: model.revision,
          newLanguage: 'dart\n~~~',
        ),
        throwsA(isA<NoteMarkdownCodeBlockSerializationException>()),
      );
      expect(document.state.source, before.source);
      expect(document.state.revision, before.revision);
      expect(document.undoDepth, before.undoDepth);
    });

    test('ordinary code editing leaves adjacent Markdown content untouched', () {
      const source =
          '# Heading\n\nParagraph [link](https://example.test)\n\n~~~dart\nold\n~~~\n\n> quote\n\n| a | b |\n| - | - |\n| 1 | 2 |\n\n\$\$x\$\$\n\n```mermaid\ngraph TD\nA-->B\n```';
      final document = NoteMarkdownDocumentController(source: source);
      addTearDown(document.dispose);
      final adapter = NoteMarkdownCodeBlockController(document);
      final session = adapter.begin(_findCode(document.state.document.blocks));
      final result = adapter.editBody(session: session, content: 'new');
      expect(result.isApplied, isTrue);
      final next = document.state.source;
      expect(next, startsWith('# Heading\n\nParagraph [link](https://example.test)'));
      expect(next, contains('> quote'));
      expect(next, contains('| a | b |'));
      expect(next, contains('\$\$x\$\$'));
      expect(next, contains('```mermaid\ngraph TD\nA-->B\n```'));
    });

    test('save baseline and reset simulate exact Markdown close and reopen', () {
      const source = '# title\n\n~~~dart\nprint(1);\n~~~';
      final document = NoteMarkdownDocumentController(source: source);
      addTearDown(document.dispose);
      final adapter = NoteMarkdownCodeBlockController(document);
      final session = adapter.begin(_findCode(document.state.document.blocks));
      expect(adapter.editBody(session: session, content: 'print(2);').isApplied, isTrue);
      final savedMarkdown = document.state.source;
      document.markSaved();
      expect(document.state.isDirty, isFalse);

      document.reset(source);
      expect(document.state.source, source);
      document.reset(savedMarkdown);
      expect(document.state.source, savedMarkdown);
      expect(document.state.isDirty, isFalse);
    });
  });
}

NoteMarkdownCodeBlockModel _model(NoteMarkdownDocumentController document) {
  return NoteMarkdownCodeBlockSourceMap.map(
    state: document.state,
    node: _findCode(document.state.document.blocks),
  );
}

NoteMarkdownNode _findCode(List<NoteMarkdownNode> nodes) {
  for (final node in nodes) {
    if (node.type == NoteMarkdownNodeType.codeBlock) return node;
    final nested = _findCodeOrNull(node.children);
    if (nested != null) return nested;
  }
  throw StateError('Expected a fenced code block in the test fixture.');
}

NoteMarkdownNode? _findCodeOrNull(List<NoteMarkdownNode> nodes) {
  for (final node in nodes) {
    if (node.type == NoteMarkdownNodeType.codeBlock) return node;
    final nested = _findCodeOrNull(node.children);
    if (nested != null) return nested;
  }
  return null;
}

NoteMarkdownNode _findCodeOrFirst(List<NoteMarkdownNode> nodes) {
  if (nodes.isEmpty) throw StateError('Expected an AST node.');
  return _findCodeOrNull(nodes) ?? nodes.first;
}
));
      expect(next, contains('\$\$x\$\$'));
    });

    test('save baseline and reset simulate exact Markdown close and reopen', () {
      const source = '# title\n\n~~~dart\nprint(1);\n~~~';
      final document = NoteMarkdownDocumentController(source: source);
      addTearDown(document.dispose);
      final adapter = NoteMarkdownCodeBlockController(document);
      final session = adapter.begin(_findCode(document.state.document.blocks));
      expect(adapter.editBody(session: session, content: 'print(2);').isApplied, isTrue);
      final savedMarkdown = document.state.source;
      document.markSaved();
      expect(document.state.isDirty, isFalse);

      document.reset(source);
      expect(document.state.source, source);
      document.reset(savedMarkdown);
      expect(document.state.source, savedMarkdown);
      expect(document.state.isDirty, isFalse);
    });
  });
}

NoteMarkdownCodeBlockModel _model(NoteMarkdownDocumentController document) {
  return NoteMarkdownCodeBlockSourceMap.map(
    state: document.state,
    node: _findCode(document.state.document.blocks),
  );
}

NoteMarkdownNode _findCode(List<NoteMarkdownNode> nodes) {
  for (final node in nodes) {
    if (node.type == NoteMarkdownNodeType.codeBlock) return node;
    final nested = _findCodeOrNull(node.children);
    if (nested != null) return nested;
  }
  throw StateError('Expected a fenced code block in the test fixture.');
}

NoteMarkdownNode? _findCodeOrNull(List<NoteMarkdownNode> nodes) {
  for (final node in nodes) {
    if (node.type == NoteMarkdownNodeType.codeBlock) return node;
    final nested = _findCodeOrNull(node.children);
    if (nested != null) return nested;
  }
  return null;
}

NoteMarkdownNode _findCodeOrFirst(List<NoteMarkdownNode> nodes) {
  if (nodes.isEmpty) throw StateError('Expected an AST node.');
  return _findCodeOrNull(nodes) ?? nodes.first;
}
