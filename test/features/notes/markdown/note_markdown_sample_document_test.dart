import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/markdown/note_markdown_ast.dart';
import 'package:observant/features/notes/markdown/note_markdown_engine.dart';

void main() {
  const engine = NoteMarkdownEngine();

  test(
    'canonical sample covers the Markdown forms used by the notes editor',
    () {
      const source = r'''# Markdown preview test

**Bold**, *italic*, ***bold italic***, ~~strikethrough~~ and ==highlight==.

| Component | Quantity | Status |
| --- | ---: | :---: |
| Solar panels | 12 | Ready |
| Batteries | 3 | Ready |

> [!NOTE] Correct callout
> Every body line begins with a blockquote marker.

> [!WARNING]- Collapsed warning
> This callout is collapsible and starts closed.

<details>
<summary>Details toggle</summary>

- First item
- Second item

</details>

$$
\frac{a+b}{c}
$$

~~~mermaid
flowchart TD
  A[Collect] --> B[Analyze]
  B --> C[Decide]
~~~

~~~mermaid
pie showData
  "Solar" : 60
  "Wind" : 40
~~~

- [ ] Incomplete task
- [x] Complete task
''';

      final document = engine.parse(source);
      final allNodes = <NoteMarkdownNode>[];

      void collect(NoteMarkdownNode node) {
        allNodes.add(node);
        for (final child in node.children) {
          collect(child);
        }
      }

      for (final block in document.blocks) {
        collect(block);
      }

      bool has(NoteMarkdownNodeType type) =>
          allNodes.any((node) => node.type == type);

      expect(document.source, source);
      expect(has(NoteMarkdownNodeType.heading), isTrue);
      expect(has(NoteMarkdownNodeType.strong), isTrue);
      expect(has(NoteMarkdownNodeType.emphasis), isTrue);
      expect(has(NoteMarkdownNodeType.strikethrough), isTrue);
      expect(has(NoteMarkdownNodeType.highlight), isTrue);
      expect(has(NoteMarkdownNodeType.table), isTrue);
      expect(has(NoteMarkdownNodeType.callout), isTrue);
      expect(has(NoteMarkdownNodeType.toggle), isTrue);
      expect(has(NoteMarkdownNodeType.mathBlock), isTrue);
      expect(
        allNodes.where(
          (node) => node.type == NoteMarkdownNodeType.mermaidBlock,
        ),
        hasLength(2),
      );
      expect(has(NoteMarkdownNodeType.listItem), isTrue);
    },
  );
}
