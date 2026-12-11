import 'note_markdown_extensions.dart';

/// Parses the Obsidian-style inline references used by the notes editor.
///
/// This intentionally handles only syntax that can be resolved safely without
/// interpreting arbitrary Markdown or YAML. Unresolved page names are kept as
/// plain text by the editor and remain available for a later resolution pass.
class NoteWikiLink {
  const NoteWikiLink({
    required this.target,
    required this.alias,
    required this.heading,
    required this.blockId,
    required this.isSelfReference,
    required this.isEmbed,
    required this.start,
    required this.end,
  });

  final String target;
  final String? alias;
  final String? heading;
  final String? blockId;
  final bool isSelfReference;
  final bool isEmbed;
  final int start;
  final int end;

  String get displayText => alias?.trim().isNotEmpty == true
      ? alias!.trim()
      : (target.isEmpty ? 'Block reference' : target);
}

enum NoteSuggestionKind { wikiLink, tag }

class NoteEditorSuggestionToken {
  const NoteEditorSuggestionToken({
    required this.kind,
    required this.start,
    required this.end,
    required this.query,
  });

  final NoteSuggestionKind kind;
  final int start;
  final int end;
  final String query;
}

class NoteObsidianSyntax {
  NoteObsidianSyntax._();

  static final RegExp _wikiLinkPattern = RegExp(r'(!?)\[\[([^\]\r\n]+)\]\]');

  /// Extracts `[[Page]]`, `[[Page|alias]]`, `[[Page#Heading]]` and `![[Page]]`.
  static List<NoteWikiLink> extractWikiLinks(String text) {
    if (text.isEmpty) return const [];
    final visibleText = NoteMarkdownExtensions.stripComments(text).text;
    final result = <NoteWikiLink>[];
    final codeRanges = NoteMarkdownExtensions.codeRanges(text);
    for (final match in _wikiLinkPattern.allMatches(visibleText)) {
      if (_containsOffset(codeRanges, match.start)) continue;
      if (_isEscapedAt(visibleText, match.start)) continue;
      final raw = match.group(2)?.trim() ?? '';
      if (raw.isEmpty) continue;
      final aliasSeparator = raw.indexOf('|');
      final targetAndHeading = aliasSeparator < 0 ? raw : raw.substring(0, aliasSeparator);
      final alias = aliasSeparator < 0 ? null : raw.substring(aliasSeparator + 1).trim();
      final headingSeparator = targetAndHeading.indexOf('#');
      final target = (headingSeparator < 0
              ? targetAndHeading
              : targetAndHeading.substring(0, headingSeparator))
          .trim();
      final fragment = headingSeparator < 0
          ? null
          : targetAndHeading.substring(headingSeparator + 1).trim();
      final blockId = fragment != null && fragment.startsWith('^')
          ? fragment.substring(1)
          : null;
      final heading = blockId != null ? null : fragment;
      final validBlockId = blockId != null &&
          RegExp(r'^[A-Za-z][A-Za-z0-9-]{0,63}$').hasMatch(blockId)
          ? blockId
          : null;
      final selfReference = target.isEmpty && validBlockId != null;
      if (target.isEmpty && !selfReference) continue;
      result.add(NoteWikiLink(
        target: target,
        alias: alias == null || alias.isEmpty ? null : alias,
        heading: heading == null || heading.isEmpty ? null : heading,
        blockId: validBlockId,
        isSelfReference: selfReference,
        isEmbed: match.group(1) == '!',
        start: match.start,
        end: match.end,
      ));
    }
    return List.unmodifiable(result);
  }

  /// Finds the active `[[page` or `#tag` token immediately around a collapsed
  /// caret. The returned range includes the trigger and any closing `]]`, so a
  /// completion can replace the entire partial token without leaving fragments.
  static NoteEditorSuggestionToken? findSuggestionToken(String text, int caret) {
    if (text.isEmpty || caret < 0 || caret > text.length) return null;
    final wiki = _findWikiLinkSuggestion(text, caret);
    final tag = _findTagSuggestion(text, caret);
    if (wiki == null) return tag;
    if (tag == null) return wiki;
    return wiki.start > tag.start ? wiki : tag;
  }

  static NoteWikiLink? findWikiLinkAtOffset(String text, int offset) {
    for (final link in extractWikiLinks(text)) {
      if (offset >= link.start && offset <= link.end) return link;
    }
    return null;
  }

  static bool isInsideInlineCodeAt(String text, int offset) =>
      _containsOffset(NoteMarkdownExtensions.codeRanges(text), offset.clamp(0, text.length).toInt());

  static NoteEditorSuggestionToken? _findWikiLinkSuggestion(String text, int caret) {
    if (caret < 2) return null;
    final lineStart = text.lastIndexOf('\n', caret - 1) + 1;
    final start = text.lastIndexOf('[[', caret - 1);
    if (start < lineStart || start < 0 || _isEscapedAt(text, start)) return null;
    final query = text.substring(start + 2, caret);
    if (query.contains(']') || query.contains('[') || query.contains('|') ||
        query.contains('\n')) {
      return null;
    }
    if (_containsOffset(NoteMarkdownExtensions.codeRanges(text), start) ||
        NoteMarkdownExtensions.isInsideCommentAt(text, start)) {
      return null;
    }
    final lineEnd = text.indexOf('\n', caret);
    final closing = text.indexOf(']]', caret);
    final hasClosing = closing >= caret && (lineEnd < 0 || closing < lineEnd);
    final end = hasClosing ? closing + 2 : caret;
    return NoteEditorSuggestionToken(
      kind: NoteSuggestionKind.wikiLink,
      start: start,
      end: end,
      query: query,
    );
  }

  static NoteEditorSuggestionToken? _findTagSuggestion(String text, int caret) {
    if (caret < 1) return null;
    final lineStart = text.lastIndexOf('\n', caret - 1) + 1;
    final start = text.lastIndexOf('#', caret - 1);
    if (start < lineStart || start < 0 || _isEscapedAt(text, start)) return null;
    if (_containsOffset(NoteMarkdownExtensions.codeRanges(text), start) ||
        NoteMarkdownExtensions.isInsideCommentAt(text, start)) {
      return null;
    }
    if (_isInsideUnclosedWikiLink(text, start)) return null;
    if (start > 0) {
      final previous = text.codeUnitAt(start - 1);
      if (_isTagWord(previous) || previous == 0x2F) return null;
    }
    final query = text.substring(start + 1, caret);
    if (query.contains('\n') || query.contains(' ') || query.contains('\t') || query.contains('#')) {
      return null;
    }
    if (query.codeUnits.any((unit) => !_isTagCharacter(unit))) return null;
    if (query.startsWith('/')) return null;
    var end = caret;
    while (end < text.length && _isTagCharacter(text.codeUnitAt(end))) {
      end++;
    }
    if (query.isEmpty && end == caret && caret < text.length &&
        !_isTagCharacter(text.codeUnitAt(caret))) {
      return null;
    }
    return NoteEditorSuggestionToken(
      kind: NoteSuggestionKind.tag,
      start: start,
      end: end,
      query: query,
    );
  }


  static bool _isInsideUnclosedWikiLink(String text, int offset) {
    if (offset <= 0) return false;
    final lineStart = text.lastIndexOf('\n', offset - 1) + 1;
    final open = text.lastIndexOf('[[', offset - 1);
    if (open < lineStart || open < 0 || _isEscapedAt(text, open)) return false;
    final close = text.lastIndexOf(']]', offset - 1);
    return open > close;
  }

  /// Returns a wiki link only when the complete trimmed line is the link.
  /// This is the safe form that can be promoted to a standalone page-link card.
  static NoteWikiLink? parseStandaloneWikiLink(String line) {
    final trimmed = line.trim();
    if (trimmed.isEmpty) return null;
    final links = extractWikiLinks(trimmed);
    if (links.length != 1 || links.single.start != 0 || links.single.end != trimmed.length) {
      return null;
    }
    return links.single;
  }

  /// Extracts unique Obsidian tags such as `#ideas`, `#قراءة`, and
  /// `#work/projects`. Tags in ordinary URLs/fragments and headings like
  /// `# Heading` are ignored. Fenced code blocks are excluded by the caller.
  static List<String> extractTags(String text) {
    if (text.isEmpty) return const [];
    final visibleText = NoteMarkdownExtensions.stripComments(text).text;
    final result = <String>[];
    final seen = <String>{};
    final codeRanges = NoteMarkdownExtensions.codeRanges(text);
    final wikiRanges = extractWikiLinks(text)
        .map((link) => (link.start, link.end))
        .toList(growable: false);
    for (var index = 0; index < visibleText.length; index++) {
      if (visibleText.codeUnitAt(index) != 0x23 ||
          _containsOffset(codeRanges, index) ||
          _containsOffset(wikiRanges, index) ||
          _isEscapedAt(visibleText, index)) {
        continue;
      }
      if (index > 0) {
        final previous = visibleText.codeUnitAt(index - 1);
        if (_isTagWord(previous) || previous == 0x2F) continue;
      }

      var end = index + 1;
      while (end < visibleText.length && _isTagCharacter(visibleText.codeUnitAt(end))) {
        end++;
      }
      while (end > index + 1 &&
          (visibleText.codeUnitAt(end - 1) == 0x2F || visibleText.codeUnitAt(end - 1) == 0x2D)) {
        end--;
      }
      if (end <= index + 1) continue;
      final tag = visibleText.substring(index + 1, end);
      if (tag.startsWith('/') || tag.endsWith('/')) continue;
      final normalized = tag.toLowerCase();
      if (seen.add(normalized)) result.add(tag);
      index = end - 1;
    }
    return List.unmodifiable(result);
  }


  /// Returns every inline tag with its exact UTF-16 source range.
  /// Tags inside code, escaped tags, headings, and URL fragments are skipped.
  static List<NoteEditorSuggestionToken> extractTagTokens(String text) {
    if (text.isEmpty) return const [];
    final visibleText = NoteMarkdownExtensions.stripComments(text).text;
    final result = <NoteEditorSuggestionToken>[];
    final codeRanges = NoteMarkdownExtensions.codeRanges(text);
    final wikiRanges = extractWikiLinks(text)
        .map((link) => (link.start, link.end))
        .toList(growable: false);
    for (var index = 0; index < visibleText.length; index++) {
      if (visibleText.codeUnitAt(index) != 0x23 ||
          _containsOffset(codeRanges, index) ||
          _containsOffset(wikiRanges, index) ||
          _isEscapedAt(visibleText, index)) {
        continue;
      }
      if (index > 0) {
        final previous = visibleText.codeUnitAt(index - 1);
        if (_isTagWord(previous) || previous == 0x2F) continue;
      }
      var end = index + 1;
      while (end < visibleText.length && _isTagCharacter(visibleText.codeUnitAt(end))) {
        end++;
      }
      while (end > index + 1 &&
          (visibleText.codeUnitAt(end - 1) == 0x2F || visibleText.codeUnitAt(end - 1) == 0x2D)) {
        end--;
      }
      if (end <= index + 1) continue;
      final value = visibleText.substring(index + 1, end);
      if (value.startsWith('/') || value.endsWith('/')) continue;
      result.add(NoteEditorSuggestionToken(
        kind: NoteSuggestionKind.tag,
        start: index,
        end: end,
        query: value,
      ));
      index = end - 1;
    }
    return List.unmodifiable(result);
  }

  static bool _containsOffset(List<(int, int)> ranges, int offset) {
    for (final range in ranges) {
      if (offset >= range.$1 && offset < range.$2) return true;
    }
    return false;
  }

  static bool _isEscapedAt(String text, int index) {
    var slashes = 0;
    for (var cursor = index - 1;
        cursor >= 0 && text.codeUnitAt(cursor) == 0x5C;
        cursor--) {
      slashes++;
    }
    return slashes.isOdd;
  }

  static bool _isTagWord(int unit) {
    return (unit >= 0x30 && unit <= 0x39) ||
        (unit >= 0x41 && unit <= 0x5A) ||
        (unit >= 0x61 && unit <= 0x7A) ||
        unit == 0x5F ||
        unit >= 0x80;
  }

  static bool _isTagCharacter(int unit) {
    if ((unit >= 0x30 && unit <= 0x39) ||
        (unit >= 0x41 && unit <= 0x5A) ||
        (unit >= 0x61 && unit <= 0x7A) ||
        unit == 0x5F || unit == 0x2D || unit == 0x2F) {
      return true;
    }
    if (unit < 0x80) return false;
    // Unicode spaces and punctuation terminate tags; letters in Arabic and
    // other scripts are retained without requiring locale-specific ranges.
    if ((unit >= 0x2000 && unit <= 0x206F) ||
        (unit >= 0x3000 && unit <= 0x303F) ||
        const {0x060C, 0x061B, 0x061F, 0x066A, 0x066B, 0x066C}.contains(unit)) {
      return false;
    }
    return unit != 0x00A0 && unit != 0xFEFF && unit != 0x2028 && unit != 0x2029;
  }
}
