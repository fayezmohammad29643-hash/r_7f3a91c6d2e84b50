/// Conservative checks for extensions that interpret user-authored syntax.
class NoteMarkdownSafety {
  const NoteMarkdownSafety._();

  static final List<RegExp> _unsafeMermaidPatterns = [
    RegExp(r'\b(?:click|callback|href)\b', caseSensitive: false),
    RegExp(r'\b(?:https?|javascript|data|file|ftp)\s*:', caseSensitive: false),
    RegExp(r'\b(?:src|url)\s*[:=(]', caseSensitive: false),
    RegExp(r'\b!include\b', caseSensitive: false),
    RegExp(r'%%\s*\{', caseSensitive: false),
    RegExp(r'<\s*/?[A-Za-z][^>]*>|&lt;|&gt;', caseSensitive: false),
  ];

  /// Only local, non-interactive diagram syntax is previewed. Unsafe or
  /// ambiguous input remains visible as selectable source text.
  static bool isSafeMermaidSource(String source) =>
      !_unsafeMermaidPatterns.any((pattern) => pattern.hasMatch(source));
}
