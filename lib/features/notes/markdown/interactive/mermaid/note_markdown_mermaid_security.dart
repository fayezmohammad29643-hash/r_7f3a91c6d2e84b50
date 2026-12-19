import '../../note_markdown_safety.dart';

/// The Mermaid feature's single security boundary.
///
/// This intentionally delegates to the existing application policy instead
/// of duplicating or weakening its deny-list. Renderer callers must use this
/// gate for every source, including temporary editor drafts.
abstract final class NoteMarkdownMermaidSecurity {
  static bool isSafeSource(String source) =>
      NoteMarkdownSafety.isSafeMermaidSource(source);
}
