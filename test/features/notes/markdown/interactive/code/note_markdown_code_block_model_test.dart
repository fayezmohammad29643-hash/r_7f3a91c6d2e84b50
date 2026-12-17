import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/markdown/editor/note_markdown_document_controller.dart';
import 'package:observant/features/notes/markdown/interactive/code/note_markdown_code_block_controller.dart';
import 'package:observant/features/notes/markdown/interactive/code/note_markdown_code_block_source_map.dart';
import 'package:observant/features/notes/markdown/note_markdown_ast.dart';

void main() {
  group('Code Block model and source map', () {
    test('captures exact ranges and original info string', () {
      final fence = String.fromCharCode(96);
      final source =
          'Before\n\n  ' +
          fence * 3 +
          'Dart extra=value\nprint(1);\n  ' +
          fence * 3 +
          '\n\nAfter';
      final document = NoteMarkdownDocumentController(source: source);
      addTearDown(document.dispose);
      final node = findCode(document.state.document.blocks);
      final model = NoteMarkdownCodeBlockController(document).begin(node).model;
      expect(model.revision, document.state.revision);
      expect(model.nodeStableId, node.stableId);
      expect(model.fenceCharacter, fence);
      expect(model.fenceLength, 3);
      expect(model.openingIndentation, '  ');
      expect(model.rawInfoString, 'Dart extra=value');
      expect(model.language, 'dart');
      expect(model.contentSnapshot, 'print(1);\n');
      expect(
        source.substring(model.blockRange.start, model.blockRange.end),
        model.sourceSnapshot,
      );
      expect(
        source.substring(model.contentRange.start, model.contentRange.end),
        model.contentSnapshot,
      );
      expect(
        source.substring(
          model.openingFenceTokenRange.start,
          model.openingFenceTokenRange.end,
        ),
        fence * 3,
      );
      expect(
        source.substring(
          model.closingFenceTokenRange.start,
          model.closingFenceTokenRange.end,
        ),
        fence * 3,
      );
    });

    test(
      'keeps UTF-16 offsets correct around Arabic and supplementary characters',
      () {
        final source =
            'مقدمة 👩🏽‍💻\n~~~dart\n// عربي e' +
            String.fromCharCode(0x301) +
            '\nprint(1);\n~~~\nنهاية';
        final document = NoteMarkdownDocumentController(source: source);
        addTearDown(document.dispose);
        final model = NoteMarkdownCodeBlockController(document)
            .begin(findCode(document.state.document.blocks))
            .model;
        expect(
          source.substring(model.contentRange.start, model.contentRange.end),
          '// عربي e' + String.fromCharCode(0x301) + '\nprint(1);\n',
        );
        expect(model.contentRange.start, greaterThan(source.indexOf('👩')));
        expect(model.blockRange.end, lessThan(source.length));
      },
    );

    test('maps tilde fences and longer closing fences', () {
      const source = '~~~python\nprint(1)\n~~~~  ';
      final document = NoteMarkdownDocumentController(source: source);
      addTearDown(document.dispose);
      final model = NoteMarkdownCodeBlockController(document)
          .begin(findCode(document.state.document.blocks))
          .model;
      expect(model.fenceCharacter, '~');
      expect(model.fenceLength, 3);
      expect(
        source.substring(
          model.closingFenceTokenRange.start,
          model.closingFenceTokenRange.end,
        ),
        '~~~~',
      );
    });

    test('maps CRLF without dropping carriage returns', () {
      const source = '~~~dart\r\nprint(1);\r\n~~~';
      final document = NoteMarkdownDocumentController(source: source);
      addTearDown(document.dispose);
      final model = NoteMarkdownCodeBlockController(document)
          .begin(findCode(document.state.document.blocks))
          .model;
      expect(model.lineEnding, '\r\n');
      expect(model.contentSnapshot, 'print(1);\r\n');
      expect(
        source.substring(model.blockRange.start, model.blockRange.end),
        model.sourceSnapshot,
      );
    });

    test('rejects unclosed, wrong, detached and container-prefixed nodes', () {
      final unclosed = NoteMarkdownDocumentController(
        source: '~~~dart\nprint(1);\n',
      );
      addTearDown(unclosed.dispose);
      expect(
        () => NoteMarkdownCodeBlockSourceMap.map(
          state: unclosed.state,
          node: findCode(unclosed.state.document.blocks),
        ),
        throwsA(isA<NoteMarkdownCodeBlockMappingException>()),
      );

      final ordinary = NoteMarkdownDocumentController(source: 'plain text');
      addTearDown(ordinary.dispose);
      expect(
        () => NoteMarkdownCodeBlockSourceMap.map(
          state: ordinary.state,
          node: ordinary.state.document.blocks.single,
        ),
        throwsA(isA<NoteMarkdownCodeBlockMappingException>()),
      );

      final normal = NoteMarkdownDocumentController(
        source: '~~~dart\nprint(1);\n~~~',
      );
      addTearDown(normal.dispose);
      final node = findCode(normal.state.document.blocks);
      expect(
        () => NoteMarkdownCodeBlockSourceMap.map(
          state: normal.state,
          node: node.copyWith(),
        ),
        throwsA(isA<NoteMarkdownCodeBlockMappingException>()),
      );

      final nested = NoteMarkdownDocumentController(
        source: '> ~~~dart\n> print(1);\n> ~~~',
      );
      addTearDown(nested.dispose);
      expect(
        () => NoteMarkdownCodeBlockSourceMap.map(
          state: nested.state,
          node: findCode(nested.state.document.blocks),
        ),
        throwsA(isA<NoteMarkdownCodeBlockMappingException>()),
      );
    });

    test('exposes an insertion point for a genuinely empty info string', () {
      const source = '~~~   \nbody\n~~~';
      final document = NoteMarkdownDocumentController(source: source);
      addTearDown(document.dispose);
      final model = NoteMarkdownCodeBlockController(document)
          .begin(findCode(document.state.document.blocks))
          .model;
      expect(model.language, isEmpty);
      expect(model.languageTokenRange, isNull);
      expect(
        model.languageInsertionOffset,
        greaterThan(model.infoStringRange.start),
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
