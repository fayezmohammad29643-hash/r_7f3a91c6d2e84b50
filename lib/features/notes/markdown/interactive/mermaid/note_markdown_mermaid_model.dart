import '../../note_markdown_ast.dart';

/// Immutable, revision-bound source map for one Mermaid fenced block.
class NoteMarkdownMermaidModel {
  const NoteMarkdownMermaidModel({
    required this.nodeStableId, required this.revision,
    required this.sourceRange, required this.contentRange,
    required this.sourceSnapshot, required this.originalSource,
    required this.mermaidSource, required this.language,
  });

  final String nodeStableId;
  final int revision;
  final NoteMarkdownSourceRange sourceRange;
  final NoteMarkdownSourceRange contentRange;
  final String sourceSnapshot;
  final String originalSource;
  final String mermaidSource;
  final String language;

  static const _languages = {
    'mermaid','mmd','diagram','chart','flowchart','mindmap','gantt','erd',
    'erdiagram','sequencediagram','classdiagram','statediagram',
  };

  static NoteMarkdownMermaidModel? tryFromNode({
    required String source, required int revision, required NoteMarkdownNode node,
  }) {
    final range = node.range;
    if (revision < 0 || node.type != NoteMarkdownNodeType.mermaidBlock ||
        node.stableId.isEmpty || range.start < 0 || range.end <= range.start ||
        range.end > source.length) return null;
    final original = source.substring(range.start, range.end);
    if (node.rawSource.isNotEmpty && node.rawSource != original) return null;
    final lines = _sourceLines(original);
    if (lines.length < 2) return null;
    final tick = String.fromCharCode(96);
    final opening = RegExp('^ {0,3}(' + tick + r'{3,}|~{3,})[ \t]*([A-Za-z0-9_-]+)\b[^\r\n]*$', caseSensitive: false).firstMatch(lines.first.text);
    if (opening == null) return null;
    final marker = opening.group(1)!;
    final language = opening.group(2)!.toLowerCase();
    if (!_languages.contains(language)) return null;
    final close = RegExp('^ {0,3}' + RegExp.escape(marker[0]) + '{' + marker.length.toString() + r',}[ \t]*$');
    var closingIndex = lines.length - 1;
    while (closingIndex > 0 && lines[closingIndex].text.trim().isEmpty) closingIndex--;
    if (!close.hasMatch(lines[closingIndex].text)) return null;
    final start = range.start + lines.first.endIncludingNewline;
    final end = range.start + lines[closingIndex].start;
    if (end < start) return null;
    final body = source.substring(start, end);
    final normalizedBody = body.replaceAll('\r\n', '\n').replaceFirst(RegExp(r'\n$'), '');
    final normalizedText = node.text.replaceAll('\r\n', '\n').replaceFirst(RegExp(r'\n$'), '');
    if (normalizedBody != normalizedText) return null;
    return NoteMarkdownMermaidModel(nodeStableId: node.stableId, revision: revision,
      sourceRange: range, contentRange: NoteMarkdownSourceRange(start, end),
      sourceSnapshot: original, originalSource: original,
      mermaidSource: node.text, language: language);
  }

  bool isCurrent({required String source, required int revision}) {
    if (revision != this.revision || sourceRange.start < 0 ||
        sourceRange.end <= sourceRange.start || sourceRange.end > source.length ||
        contentRange.start < sourceRange.start || contentRange.end > sourceRange.end) return false;
    return source.substring(sourceRange.start, sourceRange.end) == sourceSnapshot &&
      sourceSnapshot == originalSource;
  }

  /// Keeps the original block's line-ending convention and closing-fence line.
  /// Retains the source block's line-ending convention and closing-fence line.
  String normalizeReplacement(String replacement) {
    final originalBody = originalSource.substring(
      contentRange.start - sourceRange.start,
      contentRange.end - sourceRange.start,
    );
    final lineEnding = originalBody.contains('\r\n') ? '\r\n' : '\n';
    var result = replacement.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    if (lineEnding == '\r\n') result = result.replaceAll('\n', '\r\n');
    if (originalBody.endsWith(lineEnding) && !result.endsWith(lineEnding)) {
      result += lineEnding;
    }
    return result;
  }


  String replaceSource(String source, String replacement, {required int revision}) {
    if (!isCurrent(source: source, revision: revision)) {
      throw StateError('The Mermaid source range is stale or no longer valid.');
    }
    return source.replaceRange(contentRange.start, contentRange.end, replacement);
  }
}

class _SourceLine {
  const _SourceLine(this.start, this.endIncludingNewline, this.text);
  final int start; final int endIncludingNewline; final String text;
}

List<_SourceLine> _sourceLines(String source) {
  final result = <_SourceLine>[]; var start = 0;
  while (start <= source.length) {
    final newline = source.indexOf('\n', start);
    final end = newline < 0 ? source.length : newline;
    final textEnd = end > start && source.codeUnitAt(end - 1) == 13 ? end - 1 : end;
    result.add(_SourceLine(start, newline < 0 ? source.length : newline + 1, source.substring(start, textEnd)));
    if (newline < 0) break; start = newline + 1;
  }
  return result;
});
    var closingIndex = lines.length - 1;
    while (closingIndex > 0 && lines[closingIndex].text.trim().isEmpty) closingIndex--;
    if (!close.hasMatch(lines[closingIndex].text)) return null;
    final start = range.start + lines.first.endIncludingNewline;
    final end = range.start + lines[closingIndex].start;
    if (end < start) return null;
    final body = source.substring(start, end);
    final normalizedBody = body.replaceFirst(RegExp(r'(?:\r?\n)$'), '');
    final normalizedText = node.text.replaceFirst(RegExp(r'(?:\r?\n)$'), '');
    if (normalizedBody != normalizedText) return null;
    return NoteMarkdownMermaidModel(nodeStableId: node.stableId, revision: revision,
      sourceRange: range, contentRange: NoteMarkdownSourceRange(start, end),
      sourceSnapshot: original, originalSource: original,
      mermaidSource: node.text, language: language);
  }

  bool isCurrent({required String source, required int revision}) {
    if (revision != this.revision || sourceRange.start < 0 ||
        sourceRange.end <= sourceRange.start || sourceRange.end > source.length ||
        contentRange.start < sourceRange.start || contentRange.end > sourceRange.end) return false;
    return source.substring(sourceRange.start, sourceRange.end) == sourceSnapshot &&
      sourceSnapshot == originalSource;
  }

  String replaceSource(String source, String replacement, {required int revision}) {
    if (!isCurrent(source: source, revision: revision)) {
      throw StateError('The Mermaid source range is stale or no longer valid.');
    }
    return source.replaceRange(contentRange.start, contentRange.end, replacement);
  }
}

class _SourceLine {
  const _SourceLine(this.start, this.endIncludingNewline, this.text);
  final int start; final int endIncludingNewline; final String text;
}

List<_SourceLine> _sourceLines(String source) {
  final result = <_SourceLine>[]; var start = 0;
  while (start <= source.length) {
    final newline = source.indexOf('\n', start);
    final end = newline < 0 ? source.length : newline;
    final textEnd = end > start && source.codeUnitAt(end - 1) == 13 ? end - 1 : end;
    result.add(_SourceLine(start, newline < 0 ? source.length : newline + 1, source.substring(start, textEnd)));
    if (newline < 0) break; start = newline + 1;
  }
  return result;
}), '');
    final normalizedText = node.text.replaceAll('\\r\\n', '\\n').replaceFirst(RegExp(r'\\n
    return NoteMarkdownMermaidModel(nodeStableId: node.stableId, revision: revision,
      sourceRange: range, contentRange: NoteMarkdownSourceRange(start, end),
      sourceSnapshot: original, originalSource: original,
      mermaidSource: node.text, language: language);
  }

  bool isCurrent({required String source, required int revision}) {
    if (revision != this.revision || sourceRange.start < 0 ||
        sourceRange.end <= sourceRange.start || sourceRange.end > source.length ||
        contentRange.start < sourceRange.start || contentRange.end > sourceRange.end) return false;
    return source.substring(sourceRange.start, sourceRange.end) == sourceSnapshot &&
      sourceSnapshot == originalSource;
  }

  String replaceSource(String source, String replacement, {required int revision}) {
    if (!isCurrent(source: source, revision: revision)) {
      throw StateError('The Mermaid source range is stale or no longer valid.');
    }
    return source.replaceRange(contentRange.start, contentRange.end, replacement);
  }
}

class _SourceLine {
  const _SourceLine(this.start, this.endIncludingNewline, this.text);
  final int start; final int endIncludingNewline; final String text;
}

List<_SourceLine> _sourceLines(String source) {
  final result = <_SourceLine>[]; var start = 0;
  while (start <= source.length) {
    final newline = source.indexOf('\n', start);
    final end = newline < 0 ? source.length : newline;
    final textEnd = end > start && source.codeUnitAt(end - 1) == 13 ? end - 1 : end;
    result.add(_SourceLine(start, newline < 0 ? source.length : newline + 1, source.substring(start, textEnd)));
    if (newline < 0) break; start = newline + 1;
  }
  return result;
});
    var closingIndex = lines.length - 1;
    while (closingIndex > 0 && lines[closingIndex].text.trim().isEmpty) closingIndex--;
    if (!close.hasMatch(lines[closingIndex].text)) return null;
    final start = range.start + lines.first.endIncludingNewline;
    final end = range.start + lines[closingIndex].start;
    if (end < start) return null;
    final body = source.substring(start, end);
    final normalizedBody = body.replaceFirst(RegExp(r'(?:\r?\n)$'), '');
    final normalizedText = node.text.replaceFirst(RegExp(r'(?:\r?\n)$'), '');
    if (normalizedBody != normalizedText) return null;
    return NoteMarkdownMermaidModel(nodeStableId: node.stableId, revision: revision,
      sourceRange: range, contentRange: NoteMarkdownSourceRange(start, end),
      sourceSnapshot: original, originalSource: original,
      mermaidSource: node.text, language: language);
  }

  bool isCurrent({required String source, required int revision}) {
    if (revision != this.revision || sourceRange.start < 0 ||
        sourceRange.end <= sourceRange.start || sourceRange.end > source.length ||
        contentRange.start < sourceRange.start || contentRange.end > sourceRange.end) return false;
    return source.substring(sourceRange.start, sourceRange.end) == sourceSnapshot &&
      sourceSnapshot == originalSource;
  }

  String replaceSource(String source, String replacement, {required int revision}) {
    if (!isCurrent(source: source, revision: revision)) {
      throw StateError('The Mermaid source range is stale or no longer valid.');
    }
    return source.replaceRange(contentRange.start, contentRange.end, replacement);
  }
}

class _SourceLine {
  const _SourceLine(this.start, this.endIncludingNewline, this.text);
  final int start; final int endIncludingNewline; final String text;
}

List<_SourceLine> _sourceLines(String source) {
  final result = <_SourceLine>[]; var start = 0;
  while (start <= source.length) {
    final newline = source.indexOf('\n', start);
    final end = newline < 0 ? source.length : newline;
    final textEnd = end > start && source.codeUnitAt(end - 1) == 13 ? end - 1 : end;
    result.add(_SourceLine(start, newline < 0 ? source.length : newline + 1, source.substring(start, textEnd)));
    if (newline < 0) break; start = newline + 1;
  }
  return result;
}), '');
    if (normalizedBody != normalizedText) return null;
    return NoteMarkdownMermaidModel(nodeStableId: node.stableId, revision: revision,
      sourceRange: range, contentRange: NoteMarkdownSourceRange(start, end),
      sourceSnapshot: original, originalSource: original,
      mermaidSource: node.text, language: language);
  }

  bool isCurrent({required String source, required int revision}) {
    if (revision != this.revision || sourceRange.start < 0 ||
        sourceRange.end <= sourceRange.start || sourceRange.end > source.length ||
        contentRange.start < sourceRange.start || contentRange.end > sourceRange.end) return false;
    return source.substring(sourceRange.start, sourceRange.end) == sourceSnapshot &&
      sourceSnapshot == originalSource;
  }

  String replaceSource(String source, String replacement, {required int revision}) {
    if (!isCurrent(source: source, revision: revision)) {
      throw StateError('The Mermaid source range is stale or no longer valid.');
    }
    return source.replaceRange(contentRange.start, contentRange.end, replacement);
  }
}

class _SourceLine {
  const _SourceLine(this.start, this.endIncludingNewline, this.text);
  final int start; final int endIncludingNewline; final String text;
}

List<_SourceLine> _sourceLines(String source) {
  final result = <_SourceLine>[]; var start = 0;
  while (start <= source.length) {
    final newline = source.indexOf('\n', start);
    final end = newline < 0 ? source.length : newline;
    final textEnd = end > start && source.codeUnitAt(end - 1) == 13 ? end - 1 : end;
    result.add(_SourceLine(start, newline < 0 ? source.length : newline + 1, source.substring(start, textEnd)));
    if (newline < 0) break; start = newline + 1;
  }
  return result;
});
    var closingIndex = lines.length - 1;
    while (closingIndex > 0 && lines[closingIndex].text.trim().isEmpty) closingIndex--;
    if (!close.hasMatch(lines[closingIndex].text)) return null;
    final start = range.start + lines.first.endIncludingNewline;
    final end = range.start + lines[closingIndex].start;
    if (end < start) return null;
    final body = source.substring(start, end);
    final normalizedBody = body.replaceFirst(RegExp(r'(?:\r?\n)$'), '');
    final normalizedText = node.text.replaceFirst(RegExp(r'(?:\r?\n)$'), '');
    if (normalizedBody != normalizedText) return null;
    return NoteMarkdownMermaidModel(nodeStableId: node.stableId, revision: revision,
      sourceRange: range, contentRange: NoteMarkdownSourceRange(start, end),
      sourceSnapshot: original, originalSource: original,
      mermaidSource: node.text, language: language);
  }

  bool isCurrent({required String source, required int revision}) {
    if (revision != this.revision || sourceRange.start < 0 ||
        sourceRange.end <= sourceRange.start || sourceRange.end > source.length ||
        contentRange.start < sourceRange.start || contentRange.end > sourceRange.end) return false;
    return source.substring(sourceRange.start, sourceRange.end) == sourceSnapshot &&
      sourceSnapshot == originalSource;
  }

  String replaceSource(String source, String replacement, {required int revision}) {
    if (!isCurrent(source: source, revision: revision)) {
      throw StateError('The Mermaid source range is stale or no longer valid.');
    }
    return source.replaceRange(contentRange.start, contentRange.end, replacement);
  }
}

class _SourceLine {
  const _SourceLine(this.start, this.endIncludingNewline, this.text);
  final int start; final int endIncludingNewline; final String text;
}

List<_SourceLine> _sourceLines(String source) {
  final result = <_SourceLine>[]; var start = 0;
  while (start <= source.length) {
    final newline = source.indexOf('\n', start);
    final end = newline < 0 ? source.length : newline;
    final textEnd = end > start && source.codeUnitAt(end - 1) == 13 ? end - 1 : end;
    result.add(_SourceLine(start, newline < 0 ? source.length : newline + 1, source.substring(start, textEnd)));
    if (newline < 0) break; start = newline + 1;
  }
  return result;
}