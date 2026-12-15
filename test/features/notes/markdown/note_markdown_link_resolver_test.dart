import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/markdown/interactive/links/note_markdown_link_resolver.dart';
import 'package:observant/features/notes/markdown/note_markdown_ast.dart';
import 'package:observant/features/notes/markdown/note_markdown_engine.dart';
import 'package:observant/features/notes/data/notes_repository.dart';

void main() {
  group('NoteMarkdownLinkResolver URI policy', () {
    test('allows HTTP, HTTPS and mailto destinations', () {
      expect(
        NoteMarkdownLinkResolver.isSafeExternalUri(
          Uri.parse('https://example.com/a'),
        ),
        isTrue,
      );
      expect(
        NoteMarkdownLinkResolver.isSafeExternalUri(
          Uri.parse('http://example.com'),
        ),
        isTrue,
      );
      expect(
        NoteMarkdownLinkResolver.isSafeExternalUri(
          Uri.parse('mailto:user@example.com'),
        ),
        isTrue,
      );
    });

    test('rejects credentials, hostless web URIs and active schemes', () {
      expect(
        NoteMarkdownLinkResolver.isSafeExternalUri(
          Uri.parse('https://user:pass@example.com'),
        ),
        isFalse,
      );
      expect(
        NoteMarkdownLinkResolver.isSafeExternalUri(
          Uri.parse('https:example.com'),
        ),
        isFalse,
      );
      expect(
        NoteMarkdownLinkResolver.isSafeExternalUri(
          Uri.parse('javascript:alert(1)'),
        ),
        isFalse,
      );
      expect(
        NoteMarkdownLinkResolver.isSafeExternalUri(
          Uri.parse('file:///etc/passwd'),
        ),
        isFalse,
      );
    });
  });

  group('heading fragments', () {
    test('normalizes Unicode heading text into a stable slug', () {
      expect(
        NoteMarkdownLinkResolver.headingSlug('  مرحبًا بالعالم!  '),
        'مرحبًا-بالعالم',
      );
      expect(
        NoteMarkdownLinkResolver.headingSlug('Getting Started'),
        'getting-started',
      );
    });

    test('duplicate heading slugs are disambiguated in document order', () {
      final document = const NoteMarkdownEngine().parse(
        '# Repeat\n\n# Repeat',
      );

      void dumpNode(NoteMarkdownNode node, [String indent = '']) {
        // Temporary AST diagnostics for heading projection.
        print('$indent${node.type} text=${node.text} label=${node.label} children=${node.children.length}');
        for (final child in node.children) {
          dumpNode(child, '$indent  ');
        }
      }
      for (final block in document.blocks) {
        dumpNode(block);
      }
      expect(
        NoteMarkdownLinkResolver.findHeadingBySlug(document, 'repeat'),
        'Repeat',
      );
      expect(
        NoteMarkdownLinkResolver.findHeadingBySlug(document, 'repeat-1'),
        'Repeat',
      );
    });

    test('resolves heading and block targets against the current AST', () async {
      final document = const NoteMarkdownEngine().parse(
        '# Getting Started\\n\\n'
        '[Jump](#getting-started) and [Block](#^section-1)\\n\\n'
        '^section-1',
      );
      expect(
        NoteMarkdownLinkResolver.findHeadingBySlug(
          document,
          'getting-started',
        ),
        'Getting Started',
      );
      final headingReference = document.references.firstWhere(
        (reference) =>
            reference.type == NoteMarkdownReferenceType.anchor &&
            reference.targetId == 'getting-started' &&
            reference.anchorId.isEmpty,
      );
      final blockReference = document.references.firstWhere(
        (reference) =>
            reference.type == NoteMarkdownReferenceType.anchor &&
            reference.targetId == 'section-1' &&
            reference.anchorId == 'section-1',
      );
      final resolver = NoteMarkdownLinkResolver(
        repository: NotesRepository(),
      );

      final headingTarget = await resolver.resolve(
        headingReference,
        currentDocument: document,
        currentNoteId: 'current-note',
      );
      final blockTarget = await resolver.resolve(
        blockReference,
        currentDocument: document,
        currentNoteId: 'current-note',
      );

      expect(headingTarget.kind, NoteMarkdownLinkTargetKind.heading);
      expect(headingTarget.canNavigate, isTrue);
      expect(headingTarget.anchorId, 'getting-started');
      expect(blockTarget.kind, NoteMarkdownLinkTargetKind.blockAnchor);
      expect(blockTarget.canNavigate, isTrue);
      expect(blockTarget.anchorId, 'section-1');
    });

    test('parser recognizes local heading and block fragments', () {
      final document = const NoteMarkdownEngine().parse(
        '# Getting Started\n\n'
        '[Jump](#getting-started) and [Block](#^section-1)\n\n'
        '^section-1',
      );
      final links = document.references
          .where(
            (reference) =>
                reference.type == NoteMarkdownReferenceType.anchor,
          )
          .toList(growable: false);

      expect(links, hasLength(3));
      expect(
        links.any(
          (reference) =>
              reference.targetId == 'getting-started' &&
              reference.anchorId.isEmpty,
        ),
        isTrue,
      );
      expect(
        links.any(
          (reference) =>
              reference.targetId == 'section-1' &&
              reference.anchorId == 'section-1',
        ),
        isTrue,
      );
    });
  });
}
