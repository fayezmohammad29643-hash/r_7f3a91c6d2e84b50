/// Small, deterministic parsing helpers shared by the note editor and tests.
///
/// The helpers intentionally operate on UTF-16 offsets because Flutter text
/// Flutter text selections use UTF-16 offsets, so these helpers operate on the same indexing convention.
class SlashCommandToken {
  const SlashCommandToken({
    required this.start,
    required this.end,
    required this.query,
  });

  final int start;
  final int end;
  final String query;
}

class NoteMarkdownShortcut {
  const NoteMarkdownShortcut({
    required this.blockType,
    required this.removeLength,
    this.headingLevel,
    this.checked = false,
    this.indentLevel = 0,
  });

  final String blockType;
  final int removeLength;
  final int? headingLevel;
  final bool checked;

  /// Markdown nesting depth. Zero means the top-level list/quote.
  final int indentLevel;
}

class NoteCalloutMarkdownShortcut {
  const NoteCalloutMarkdownShortcut({
    required this.type,
    required this.title,
    required this.foldable,
    required this.collapsed,
  });

  final String type;
  final String title;
  final bool foldable;
  final bool collapsed;
}

class NoteInlineMarkdownShortcut {
  const NoteInlineMarkdownShortcut({
    required this.kind,
    required this.start,
    required this.end,
    required this.text,
    this.url,
    this.formatLength,
  });

  /// `bold`, `italic`, `bold_italic`, `strikethrough`, `highlight`,
  /// `inline_code`, `underline`, `superscript`, `subscript`, or `link`.
  final String kind;
  final int start;
  final int end;
  final String text;
  final String? url;

  /// Number of leading UTF-16 code units to style when [text] also carries
  /// trailing characters (for example the space after a terminal exponent).
  final int? formatLength;
}

class NoteCodeFenceShortcut {
  const NoteCodeFenceShortcut({
    required this.language,
    required this.marker,
    required this.length,
  });

  final String language;
  final String marker;
  final int length;
}

/// Returns the `/command` token immediately before [caretOffset], but only
/// when the slash begins the block or follows whitespace. Slashes in URLs and
/// ordinary words are therefore left alone.
SlashCommandToken? findSlashCommandToken(String text, int caretOffset) {
  if (caretOffset < 0 || caretOffset > text.length) return null;
  final prefix = text.substring(0, caretOffset);
  final match = RegExp(r'(?:^|\s)/([^\s/]*)$').firstMatch(prefix);
  if (match == null) return null;
  final slash = prefix.lastIndexOf('/');
  if (slash < 0) return null;
  return SlashCommandToken(
    start: slash,
    end: caretOffset,
    query: match.group(1) ?? '',
  );
}

/// Recognizes Markdown block prefixes at the beginning of a line.
///
/// The prefix can be followed by text (for example, pasted `## Heading`).
/// When a block prefix is escaped with a leading backslash, the returned
/// `escaped` shortcut tells the editor to remove only the escape character
/// and leave the Markdown characters as literal text.
NoteMarkdownShortcut? detectNoteMarkdownShortcut(String text) {
  if (text.startsWith('\\')) {
    final unescaped = text.substring(1);
    if (_detectUnescapedBlockShortcut(unescaped) != null) {
      return const NoteMarkdownShortcut(blockType: 'escaped', removeLength: 1);
    }
  }
  return _detectUnescapedBlockShortcut(text);
}

NoteMarkdownShortcut? _detectUnescapedBlockShortcut(String text) {
  // Count leading spaces/tabs as Markdown nesting. Two spaces or one tab
  // correspond to one list indentation level; the editor clamps nesting to 5.
  final indentation = RegExp(r'^[ \t]*').firstMatch(text)!.group(0)!;
  final indentLevel = _markdownIndentLevel(indentation);
  final content = text.substring(indentation.length);

  // Task prefixes must be checked before generic bullet prefixes.
  final task = RegExp(r'^([-*+] )\[([ xX])\] ').firstMatch(content);
  if (task != null) {
    return NoteMarkdownShortcut(
      blockType: 'checklist',
      removeLength: indentation.length + task.end,
      checked: task.group(2)!.toLowerCase() == 'x',
      indentLevel: indentLevel,
    );
  }

  final directTask = RegExp(r'^\[([ xX])\] ').firstMatch(content);
  if (directTask != null) {
    return NoteMarkdownShortcut(
      blockType: 'checklist',
      removeLength: indentation.length + directTask.end,
      checked: directTask.group(1)!.toLowerCase() == 'x',
      indentLevel: indentLevel,
    );
  }

  final emptyTask = RegExp(r'^\[\] ').firstMatch(content);
  if (emptyTask != null) {
    return NoteMarkdownShortcut(
      blockType: 'checklist',
      removeLength: indentation.length + emptyTask.end,
      indentLevel: indentLevel,
    );
  }

  // Headings are not nested in Markdown; retain leading whitespace as literal
  // text instead of silently changing a nested paragraph into a heading.
  final heading = RegExp(r'^(#{1,6}) ').firstMatch(content);
  if (heading != null && indentation.isEmpty) {
    return NoteMarkdownShortcut(
      blockType: 'heading',
      removeLength: heading.end,
      headingLevel: heading.group(1)!.length,
    );
  }

  final numbered = RegExp(r'^(\d+[.)] )').firstMatch(content);
  if (numbered != null) {
    return NoteMarkdownShortcut(
      blockType: 'numbered',
      removeLength: indentation.length + numbered.end,
      indentLevel: indentLevel,
    );
  }

  final bullet = RegExp(r'^[-*+] ').firstMatch(content);
  if (bullet != null) {
    return NoteMarkdownShortcut(
      blockType: 'bullet',
      removeLength: indentation.length + bullet.end,
      indentLevel: indentLevel,
    );
  }

  // Repeated quote markers represent nested blockquotes. A normal `> ` still
  // maps to a quote block, while `> > ` adds another indent level.
  final quote = RegExp(r'^((?:>\s*)+)').firstMatch(content);
  if (quote != null && quote.group(1)!.contains('>')) {
    final quoteDepth = RegExp(r'>').allMatches(quote.group(1)!).length;
    return NoteMarkdownShortcut(
      blockType: 'quote',
      removeLength: indentation.length + quote.end,
      indentLevel: (indentLevel + quoteDepth - 1).clamp(0, 5).toInt(),
    );
  }
  return null;
}

int _markdownIndentLevel(String whitespace) {
  var columns = 0;
  for (final codeUnit in whitespace.codeUnits) {
    columns += codeUnit == 9 ? 2 : 1;
  }
  return (columns ~/ 2).clamp(0, 5).toInt();
}

/// Parses an Obsidian callout header, optionally prefixed by Markdown quote
/// markers. The parser deliberately accepts custom callout names as well as
/// Obsidian's built-in names so unknown types remain round-trippable.
NoteCalloutMarkdownShortcut? detectNoteCalloutMarkdownShortcut(String line) {
  var value = line.trimLeft();
  value = value.replaceFirst(RegExp(r'^(?:>\s*)+'), '');
  final match = RegExp(r'^\[!([A-Za-z][A-Za-z0-9_-]*)\]([+-])?(?:[ \t]+(.*))?$')
      .firstMatch(value.trimRight());
  if (match == null) return null;
  final foldMarker = match.group(2);
  return NoteCalloutMarkdownShortcut(
    type: match.group(1)!.toLowerCase(),
    title: (match.group(3) ?? '').trim(),
    foldable: foldMarker != null,
    collapsed: foldMarker == '-',
  );
}

/// Detects an inline Markdown wrapper that has just been closed at [caretOffset].
/// The returned offsets are relative to [text] and can be passed directly to
/// TextEditingController replacement and selection operations.
///
/// The detector deliberately prefers longer delimiters before shorter ones:
/// `***bold italic***` must not be mistaken for `**bold**` or `*italic*`.
/// Escaped wrappers, incomplete wrappers, and emphasis with surrounding
/// whitespace are kept as literal text.
NoteInlineMarkdownShortcut? detectNoteInlineMarkdownShortcut(
  String text,
  int caretOffset,
) {
  if (caretOffset < 0 || caretOffset > text.length) return null;
  final prefix = text.substring(0, caretOffset);

  NoteInlineMarkdownShortcut? create(
    RegExp expression,
    String kind, {
    int contentGroup = 1,
    int? urlGroup,
    String? delimiter,
  }) {
    final match = expression.firstMatch(prefix);
    if (match == null || _isEscaped(prefix, match.start)) return null;
    final content = match.group(contentGroup);
    if (content == null || content.isEmpty) return null;
    if (delimiter != null &&
        !_hasExactDelimiterRun(text, match.start, caretOffset, delimiter)) {
      return null;
    }
    return NoteInlineMarkdownShortcut(
      kind: kind,
      start: match.start,
      end: caretOffset,
      text: content,
      url: urlGroup == null ? null : match.group(urlGroup),
    );
  }

  // Obsidian's HTML inline forms. These are intentionally limited to the
  // simple formatting tags documented for underline and scripts.
  final underlineTag = create(
    RegExp(r'<u>(.+?)</u>$', caseSensitive: false),
    'underline',
  );
  if (underlineTag != null) return underlineTag;

  final superscriptTag = create(
    RegExp(r'<sup>(.+?)</sup>$', caseSensitive: false),
    'superscript',
  );
  if (superscriptTag != null) return superscriptTag;

  final subscriptTag = create(
    RegExp(r'<sub>(.+?)</sub>$', caseSensitive: false),
    'subscript',
  );
  if (subscriptTag != null) return subscriptTag;

  final caretSuperscript = create(
    RegExp(r'\^([^\^\s]+)\^$'),
    'superscript',
    delimiter: '^',
  );
  if (caretSuperscript != null) return caretSuperscript;

  final tildeSubscript = create(
    RegExp(r'(?<!~)~([^~\s]+)~$'),
    'subscript',
    delimiter: '~',
  );
  if (tildeSubscript != null) return tildeSubscript;

  // Obsidian accepts a terminal exponent such as mc^2 without a closing ^.
  // If the user commits it by typing Space, include that whitespace in the
  // replacement so the caret remains after the space instead of jumping back
  // in front of it. (The harmless trailing space receives the same script
  // style as the exponent.)
  final trimmedPrefix = prefix.trimRight();
  final exponent = RegExp(r'\^([0-9]+|[A-Za-z])$').firstMatch(trimmedPrefix);
  if (exponent != null &&
      !_isEscaped(trimmedPrefix, exponent.start) &&
      exponent.start > 0 &&
      _isWordCharacter(trimmedPrefix[exponent.start - 1])) {
    final trailingWhitespace = prefix.substring(trimmedPrefix.length);
    return NoteInlineMarkdownShortcut(
      kind: 'superscript',
      start: exponent.start,
      end: caretOffset,
      text: '${exponent.group(1)!}$trailingWhitespace',
      formatLength: exponent.group(1)!.length,
    );
  }

  final highlight = create(RegExp(r'==([^=\n]+)==$'), 'highlight');
  if (highlight != null) return highlight;

  final link = create(
    RegExp(r'\[([^\]\n]+)\]\(([^()\s]+)\)$'),
    'link',
    urlGroup: 2,
  );
  if (link != null && link.url != null && link.url!.isNotEmpty) return link;

  // Inline code is checked before emphasis so Markdown characters inside its
  // content remain literal when the delimiters are removed.
  final inlineCode = create(
    RegExp(r'`([^`\n]+)`$'),
    'inline_code',
    delimiter: '`',
  );
  if (inlineCode != null) return inlineCode;

  final strike = create(
    RegExp(r'~~(\S(?:.*?\S)?)~~$'),
    'strikethrough',
    delimiter: '~~',
  );
  if (strike != null) return strike;

  // Triple delimiters must be resolved before bold and italic.
  final boldItalic = create(
    RegExp(r'(\*{3}|_{3})(\S(?:.*?\S)?)\1$'),
    'bold_italic',
    contentGroup: 2,
  );
  if (boldItalic != null) {
    final delimiter = prefix.substring(boldItalic.start, boldItalic.start + 3);
    if (delimiter.startsWith('_') &&
        !_isValidUnderscoreBoundary(text, boldItalic.start, caretOffset)) {
      return null;
    }
    if (!_hasExactDelimiterRun(text, boldItalic.start, caretOffset, delimiter))
      return null;
    return boldItalic;
  }

  final bold = create(
    RegExp(r'(\*{2}|_{2})(\S(?:.*?\S)?)\1$'),
    'bold',
    contentGroup: 2,
  );
  if (bold != null) {
    final delimiter = prefix.substring(bold.start, bold.start + 2);
    if (delimiter.startsWith('_') &&
        !_isValidUnderscoreBoundary(text, bold.start, caretOffset)) {
      return null;
    }
    if (!_hasExactDelimiterRun(text, bold.start, caretOffset, delimiter))
      return null;
    return bold;
  }

  final asteriskItalic = create(
    RegExp(r'(\*)(\S(?:.*?\S)?)\1$'),
    'italic',
    contentGroup: 2,
    delimiter: '*',
  );
  if (asteriskItalic != null) return asteriskItalic;

  final underscoreItalic = create(
    RegExp(r'(_)(\S(?:.*?\S)?)\1$'),
    'italic',
    contentGroup: 2,
    delimiter: '_',
  );
  if (underscoreItalic != null &&
      _isValidUnderscoreBoundary(text, underscoreItalic.start, caretOffset)) {
    return underscoreItalic;
  }

  return null;
}

bool _hasExactDelimiterRun(String text, int start, int end, String delimiter) {
  final marker = delimiter.codeUnitAt(0);
  final contentStart = start + delimiter.length;
  final contentEnd = end - delimiter.length;
  if (contentStart >= contentEnd ||
      text.codeUnitAt(contentStart) == marker ||
      text.codeUnitAt(contentEnd - 1) == marker) {
    return false;
  }
  var before = 0;
  for (
    var index = start - 1;
    index >= 0 && text.codeUnitAt(index) == marker;
    index--
  ) {
    before++;
  }
  var after = 0;
  for (
    var index = end;
    index < text.length && text.codeUnitAt(index) == marker;
    index++
  ) {
    after++;
  }
  return before == 0 && after == 0;
}

bool _isValidUnderscoreBoundary(String text, int start, int end) {
  final before = start > 0 ? text[start - 1] : '';
  final after = end < text.length ? text[end] : '';
  return !_isWordCharacter(before) && !_isWordCharacter(after);
}

bool _isWordCharacter(String value) {
  if (value.isEmpty) return false;
  final rune = value.runes.first;
  if ((rune >= 0x30 && rune <= 0x39) ||
      (rune >= 0x41 && rune <= 0x5A) ||
      (rune >= 0x61 && rune <= 0x7A)) {
    return true;
  }
  // `toLowerCase` catches cased scripts; the explicit ranges cover Arabic,
  // Hebrew, Indic, CJK, and other uncased scripts used in mixed-language notes.
  if (value.toLowerCase() != value.toUpperCase()) return true;
  return (rune >= 0x0590 && rune <= 0x08FF) ||
      (rune >= 0x0900 && rune <= 0x0DFF) ||
      (rune >= 0x0E00 && rune <= 0x0EFF) ||
      (rune >= 0x1000 && rune <= 0x109F) ||
      (rune >= 0x2E80 && rune <= 0xA4CF) ||
      (rune >= 0xAC00 && rune <= 0xD7AF) ||
      (rune >= 0xF900 && rune <= 0xFAFF) ||
      (rune >= 0xFB50 && rune <= 0xFEFF) ||
      (rune >= 0x10000 && rune <= 0x2FA1F);
}

/// Recognizes an opening or closing fenced code marker immediately before
/// Enter. Both backticks and tildes are accepted, including longer fences.
NoteCodeFenceShortcut? detectNoteCodeFenceShortcut(String line) {
  final match = RegExp(r'^ {0,3}(`{3,}|~{3,})([A-Za-z0-9_+#.-]*)$')
      .firstMatch(line);
  if (match == null) return null;
  return NoteCodeFenceShortcut(
    language: match.group(2) ?? '',
    marker: match.group(1)!,
    length: match.group(1)!.length,
  );
}

/// Recognizes Markdown horizontal rules with optional spaces between markers.
bool isNoteMarkdownHorizontalRule(String line) {
  final value = line.trim();
  return RegExp(r'^(?:\*\s*){3,}$').hasMatch(value) ||
      RegExp(r'^(?:-\s*){3,}$').hasMatch(value) ||
      RegExp(r'^(?:_\s*){3,}$').hasMatch(value);
}

bool _isEscaped(String text, int offset) {
  var slashCount = 0;
  for (
    var index = offset - 1;
    index >= 0 && text.codeUnitAt(index) == 0x5C;
    index--
  ) {
    slashCount++;
  }
  return slashCount.isOdd;
}
