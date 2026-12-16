import '../../note_markdown_ast.dart';

enum NoteMarkdownMathDelimiterType { inlineDollar, displayDollar, fenced }

/// Source-backed description of one parsed Math node.
///
/// All offsets are UTF-16 offsets into the canonical Markdown source. The
/// model is ephemeral and must be rebuilt after the document revision changes.
class NoteMarkdownMathModel {
  NoteMarkdownMathModel({
    required this.nodeStableId,
    required this.revision,
    required this.sourceRange,
    required this.contentRange,
    required List<NoteMarkdownSourceRange> delimiterRanges,
    required this.delimiterType,
    required this.originalSource,
    required this.latexSource,
    required this.language,
  }) : delimiterRanges = List<NoteMarkdownSourceRange>.unmodifiable(
         delimiterRanges,
       );

  final String nodeStableId;
  final int revision;
  final NoteMarkdownSourceRange sourceRange;
  final NoteMarkdownSourceRange contentRange;
  final List<NoteMarkdownSourceRange> delimiterRanges;
  final NoteMarkdownMathDelimiterType delimiterType;
  final String originalSource;
  final String latexSource;
  final String language;

  /// Returns null when the AST node cannot be mapped to an exact source form.
  ///
  /// This deliberately refuses to guess delimiter positions. In particular,
  /// a renderer-ready [NoteMarkdownNode.text] is never used to reconstruct
  /// Markdown delimiters.
  static NoteMarkdownMathModel? tryFromNode({
    required String source,
    required int revision,
    required NoteMarkdownNode node,
  }) {
    if (revision < 0 ||
        node.stableId.isEmpty ||
        node.range.end > source.length ||
        node.range.start < 0 ||
        node.range.end <= node.range.start) {
      return null;
    }

    final original = source.substring(node.range.start, node.range.end);
    if (node.rawSource.isNotEmpty && node.rawSource != original) return null;

    if (node.type == NoteMarkdownNodeType.inlineMath) {
      if (original.length < 3 ||
          !original.startsWith(r'$') ||
          !original.endsWith(r'$') ||
          original.startsWith(r'$$') ||
          original.endsWith(r'$$')) {
        return null;
      }
      return NoteMarkdownMathModel(
        nodeStableId: node.stableId,
        revision: revision,
        sourceRange: node.range,
        contentRange: NoteMarkdownSourceRange(
          node.range.start + 1,
          node.range.end - 1,
        ),
        delimiterRanges: [
          NoteMarkdownSourceRange(node.range.start, node.range.start + 1),
          NoteMarkdownSourceRange(node.range.end - 1, node.range.end),
        ],
        delimiterType: NoteMarkdownMathDelimiterType.inlineDollar,
        originalSource: original,
        latexSource: original.substring(1, original.length - 1),
        language: '',
      );
    }

    if (node.type != NoteMarkdownNodeType.mathBlock) return null;
    final lines = _sourceLines(original, node.range.start);
    if (lines.length < 3) return null;
    var closingIndex = lines.length - 1;
    while (closingIndex > 0 && lines[closingIndex].text.isEmpty) {
      closingIndex--;
    }
    final closingLine = lines[closingIndex];

    if (lines.first.text.trim() == r'$' && closingLine.text.trim() == r'$') {
      final contentStart = lines.first.endIncludingNewline;
      final contentEnd = _contentEndBeforeClosingLine(
        source,
        closingLine.start,
        contentStart,
      );
      if (contentEnd < contentStart) return null;
      final contentRange = NoteMarkdownSourceRange(contentStart, contentEnd);
      return NoteMarkdownMathModel(
        nodeStableId: node.stableId,
        revision: revision,
        sourceRange: node.range,
        contentRange: contentRange,
        delimiterRanges: [
          NoteMarkdownSourceRange(lines.first.start, lines.first.end),
          NoteMarkdownSourceRange(closingLine.start, closingLine.end),
        ],
        delimiterType: NoteMarkdownMathDelimiterType.displayDollar,
        originalSource: original,
        latexSource: source.substring(contentRange.start, contentRange.end),
        language: '',
      );
    }

    final tick = String.fromCharCode(96);
    final opening = RegExp(
      r'^ {0,3}(' +
          RegExp.escape(tick) +
          r'{3,}|~{3,})[ \t]*(math|latex|tex|katex)\b[^\r\n]*$',
      caseSensitive: false,
    ).firstMatch(lines.first.text);
    if (opening == null) return null;
    final marker = opening.group(1)!;
    final language = opening.group(2)!.toLowerCase();
    final closing = closingLine.text.trim();
    final closingPattern = RegExp(
      '^' + RegExp.escape(marker[0]) + '{' + marker.length.toString() + r',}$',
    );
    if (!closingPattern.hasMatch(closing)) return null;
    final contentStart = lines.first.endIncludingNewline;
    final contentEnd = _contentEndBeforeClosingLine(
      source,
      closingLine.start,
      contentStart,
    );
    if (contentEnd < contentStart) return null;
    final contentRange = NoteMarkdownSourceRange(contentStart, contentEnd);
    return NoteMarkdownMathModel(
      nodeStableId: node.stableId,
      revision: revision,
      sourceRange: node.range,
      contentRange: contentRange,
      delimiterRanges: [
        NoteMarkdownSourceRange(lines.first.start, lines.first.end),
        NoteMarkdownSourceRange(closingLine.start, closingLine.end),
      ],
      delimiterType: NoteMarkdownMathDelimiterType.fenced,
      originalSource: original,
      latexSource: source.substring(contentRange.start, contentRange.end),
      language: language,
    );
  }

  /// Checks both the document revision and the exact source slice.
  bool isCurrent({required String source, required int revision}) {
    if (revision != this.revision ||
        sourceRange.end > source.length ||
        sourceRange.start < 0) {
      return false;
    }
    return source.substring(sourceRange.start, sourceRange.end) ==
        originalSource;
  }

  /// Replaces only the TeX body, leaving the original delimiters untouched.
  String replaceLatex(
    String source,
    String replacement, {
    required int revision,
  }) {
    if (revision != this.revision ||
        sourceRange.end > source.length ||
        source.substring(sourceRange.start, sourceRange.end) !=
            originalSource ||
        contentRange.start < sourceRange.start ||
        contentRange.end > sourceRange.end) {
      throw StateError('The Math source range is stale or no longer valid.');
    }
    return source.replaceRange(
      contentRange.start,
      contentRange.end,
      replacement,
    );
  }
}

class _MathSourceLine {
  const _MathSourceLine({
    required this.start,
    required this.endIncludingNewline,
    required this.text,
  });

  final int start;
  final int endIncludingNewline;
  final String text;
}

List<_MathSourceLine> _sourceLines(String source, int absoluteStart) {
  final result = <_MathSourceLine>[];
  var lineStart = 0;
  while (lineStart <= source.length) {
    final newline = source.indexOf('\n', lineStart);
    final lineEnd = newline < 0 ? source.length : newline;
    final textEnd = lineEnd > lineStart && source.codeUnitAt(lineEnd - 1) == 13
        ? lineEnd - 1
        : lineEnd;
    result.add(
      _MathSourceLine(
        start: absoluteStart + lineStart,
        endIncludingNewline:
            absoluteStart + (newline < 0 ? source.length : newline + 1),
        text: source.substring(lineStart, textEnd),
      ),
    );
    if (newline < 0) break;
    lineStart = newline + 1;
  }
  return result;
}

int _contentEndBeforeClosingLine(
  String source,
  int closingLineStart,
  int contentStart,
) {
  var end = closingLineStart;
  if (end > contentStart && source.codeUnitAt(end - 1) == 10) {
    end--;
    if (end > contentStart && source.codeUnitAt(end - 1) == 13) end--;
  } else if (end > contentStart && source.codeUnitAt(end - 1) == 13) {
    end--;
  }
  return end;
}
,
    );
    if (!closingPattern.hasMatch(closing)) return null;
    final contentStart = lines.first.endIncludingNewline;
    final contentEnd = _contentEndBeforeClosingLine(
      source,
      closingLine.start,
      contentStart,
    );
    if (contentEnd < contentStart) return null;
    final contentRange = NoteMarkdownSourceRange(contentStart, contentEnd);
    return NoteMarkdownMathModel(
      nodeStableId: node.stableId,
      revision: revision,
      sourceRange: node.range,
      contentRange: contentRange,
      delimiterRanges: [
        NoteMarkdownSourceRange(lines.first.start, lines.first.end),
        NoteMarkdownSourceRange(closingLine.start, closingLine.end),
      ],
      delimiterType: NoteMarkdownMathDelimiterType.fenced,
      originalSource: original,
      latexSource: source.substring(contentRange.start, contentRange.end),
      language: language,
    );
  }

  /// Checks both the document revision and the exact source slice.
  bool isCurrent({
    required String source,
    required int revision,
  }) {
    if (revision != this.revision ||
        sourceRange.end > source.length ||
        sourceRange.start < 0) {
      return false;
    }
    return source.substring(sourceRange.start, sourceRange.end) ==
        originalSource;
  }

  /// Replaces only the TeX body, leaving the original delimiters untouched.
  String replaceLatex(
    String source,
    String replacement, {
    required int revision,
  }) {
    if (revision != this.revision ||
        sourceRange.end > source.length ||
        source.substring(sourceRange.start, sourceRange.end) !=
            originalSource ||
        contentRange.start < sourceRange.start ||
        contentRange.end > sourceRange.end) {
      throw StateError('The Math source range is stale or no longer valid.');
    }
    return source.replaceRange(
      contentRange.start,
      contentRange.end,
      replacement,
    );
  }
}

class _MathSourceLine {
  const _MathSourceLine({
    required this.start,
    required this.endIncludingNewline,
    required this.text,
  });

  final int start;
  final int endIncludingNewline;
  final String text;
}

List<_MathSourceLine> _sourceLines(String source, int absoluteStart) {
  final result = <_MathSourceLine>[];
  var lineStart = 0;
  while (lineStart <= source.length) {
    final newline = source.indexOf('\n', lineStart);
    final lineEnd = newline < 0 ? source.length : newline;
    final textEnd = lineEnd > lineStart && source.codeUnitAt(lineEnd - 1) == 13
        ? lineEnd - 1
        : lineEnd;
    result.add(
      _MathSourceLine(
        start: absoluteStart + lineStart,
        endIncludingNewline: absoluteStart +
            (newline < 0 ? source.length : newline + 1),
        text: source.substring(lineStart, textEnd),
      ),
    );
    if (newline < 0) break;
    lineStart = newline + 1;
  }
  return result;
}

int _contentEndBeforeClosingLine(
  String source,
  int closingLineStart,
  int contentStart,
) {
  var end = closingLineStart;
  if (end > contentStart && source.codeUnitAt(end - 1) == 10) {
    end--;
    if (end > contentStart && source.codeUnitAt(end - 1) == 13) end--;
  } else if (end > contentStart && source.codeUnitAt(end - 1) == 13) {
    end--;
  }
  return end;
}
