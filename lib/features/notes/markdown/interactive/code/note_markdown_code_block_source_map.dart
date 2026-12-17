import '../../editor/note_markdown_document_controller.dart';
import '../../note_markdown_ast.dart';
import '../core/note_markdown_interactive_helpers.dart';
import 'note_markdown_code_block_model.dart';

enum NoteMarkdownCodeBlockMappingErrorCode {
  wrongNodeType, nodeNotCurrent, invalidNodeRange, sourceSnapshotMismatch,
  unsupportedContainer, invalidOpeningFence, invalidInfoString,
  missingOpeningLineEnding, missingClosingFence, ambiguousClosingFence,
  unsupportedLineEnding, parserLanguageMismatch,
}

class NoteMarkdownCodeBlockMappingException implements Exception {
  const NoteMarkdownCodeBlockMappingException(this.code, this.message);
  final NoteMarkdownCodeBlockMappingErrorCode code;
  final String message;
  @override
  String toString() => 'NoteMarkdownCodeBlockMappingException(${code.name}: $message)';
}

class _SourceLine {
  const _SourceLine(this.start, this.contentEnd, this.end);
  final int start;
  final int contentEnd;
  final int end;
}

/// Source-only mapper. Unsupported or ambiguous forms fail closed.
abstract final class NoteMarkdownCodeBlockSourceMap {
  static NoteMarkdownCodeBlockModel map({
    required NoteMarkdownDocumentState state,
    required NoteMarkdownNode node,
  }) {
    if (node.type != NoteMarkdownNodeType.codeBlock) {
      throw const NoteMarkdownCodeBlockMappingException(
        NoteMarkdownCodeBlockMappingErrorCode.wrongNodeType,
        'Only ordinary codeBlock AST nodes are supported.',
      );
    }
    try {
      NoteMarkdownInteractiveHelpers.beginSession(state: state, node: node);
    } catch (_) {
      throw const NoteMarkdownCodeBlockMappingException(
        NoteMarkdownCodeBlockMappingErrorCode.nodeNotCurrent,
        'The node is not a unique member of the current document.',
      );
    }

    final range = node.range;
    if (range.start < 0 || range.end < range.start ||
        range.end > state.source.length) {
      throw const NoteMarkdownCodeBlockMappingException(
        NoteMarkdownCodeBlockMappingErrorCode.invalidNodeRange,
        'The AST range is outside the canonical source.',
      );
    }
    final raw = state.source.substring(range.start, range.end);
    if (raw.isEmpty || node.rawSource != raw) {
      throw const NoteMarkdownCodeBlockMappingException(
        NoteMarkdownCodeBlockMappingErrorCode.sourceSnapshotMismatch,
        'AST rawSource does not match the canonical source slice.',
      );
    }
    final lines = _readLines(raw);
    if (lines.length < 2) {
      throw const NoteMarkdownCodeBlockMappingException(
        NoteMarkdownCodeBlockMappingErrorCode.invalidOpeningFence,
        'A complete opening and closing fence could not be found.',
      );
    }

    final opening = lines.first;
    final openingText = raw.substring(opening.start, opening.contentEnd);
    final openMatch = RegExp(r'^([ \\t]{0,3})(`{3,}|~{3,})(.*)$')
        .firstMatch(openingText);
    if (openMatch == null) {
      throw const NoteMarkdownCodeBlockMappingException(
        NoteMarkdownCodeBlockMappingErrorCode.unsupportedContainer,
        'Container-prefixed and indented code blocks are not structurally editable.',
      );
    }
    final indent = openMatch.group(1)!;
    final fence = openMatch.group(2)!;
    final char = fence[0];
    final info = openMatch.group(3)!;
    if (char == String.fromCharCode(96) && info.contains(String.fromCharCode(96))) {
      throw const NoteMarkdownCodeBlockMappingException(
        NoteMarkdownCodeBlockMappingErrorCode.invalidInfoString,
        'A backtick-fenced info string cannot contain a backtick.',
      );
    }
    if (opening.end == opening.contentEnd) {
      throw const NoteMarkdownCodeBlockMappingException(
        NoteMarkdownCodeBlockMappingErrorCode.missingOpeningLineEnding,
        'The opening fence must end with LF or CRLF.',
      );
    }
    final eol = raw.substring(opening.contentEnd, opening.end);
    if (eol != '\n' && eol != '\r\n') {
      throw const NoteMarkdownCodeBlockMappingException(
        NoteMarkdownCodeBlockMappingErrorCode.unsupportedLineEnding,
        'Only LF and CRLF line endings are supported.',
      );
    }

    final closePattern = RegExp(
      r'^([ \\t]{0,3})' + RegExp.escape(char) +
      '{' + fence.length.toString() + r',}([ \\t]*)$',
    );
    final candidates = <int>[];
    for (var i = 1; i < lines.length; i++) {
      final line = lines[i];
      if (closePattern.hasMatch(raw.substring(line.start, line.contentEnd))) {
        candidates.add(i);
      }
    }
    if (candidates.isEmpty) {
      throw const NoteMarkdownCodeBlockMappingException(
        NoteMarkdownCodeBlockMappingErrorCode.missingClosingFence,
        'Unclosed fences cannot be edited structurally.',
      );
    }
    if (candidates.length != 1 || candidates.single != lines.length - 1) {
      throw const NoteMarkdownCodeBlockMappingException(
        NoteMarkdownCodeBlockMappingErrorCode.ambiguousClosingFence,
        'The AST range does not isolate one terminal closing fence.',
      );
    }

    final closeLine = lines.last;
    final closeText = raw.substring(closeLine.start, closeLine.contentEnd);
    final closeMatch = closePattern.firstMatch(closeText)!;
    final base = range.start;
    final openingLineRange = NoteMarkdownSourceRange(
      base + opening.start, base + opening.contentEnd);
    final openingFenceStart = base + opening.start + indent.length;
    final openingFenceRange = NoteMarkdownSourceRange(
      openingFenceStart, openingFenceStart + fence.length);
    final infoRange = NoteMarkdownSourceRange(
      openingFenceRange.end, base + opening.contentEnd);
    final closeIndent = closeMatch.group(1)!;
    final closeFence = closeMatch.group(0)!.trimLeft().trimRight();
    final closeFenceStart = base + closeLine.start + closeIndent.length;
    final closeFenceRange = NoteMarkdownSourceRange(
      closeFenceStart, closeFenceStart + closeFence.length);
    final closeLineRange = NoteMarkdownSourceRange(
      base + closeLine.start, base + closeLine.contentEnd);
    final contentRange = NoteMarkdownSourceRange(
      base + opening.end, base + closeLine.start);
    final content = state.source.substring(contentRange.start, contentRange.end);
    final langMatch = RegExp(r'\\S+').firstMatch(info);
    final langRange = langMatch == null ? null : NoteMarkdownSourceRange(
      infoRange.start + langMatch.start, infoRange.start + langMatch.end);
    final insertion = langRange?.start ??
        infoRange.start + (RegExp(r'^[ \\t]*').firstMatch(info)?.end ?? 0);
    final language = langMatch?.group(0).toLowerCase() ?? '';
    if (node.language.isNotEmpty && language.isNotEmpty &&
        node.language.toLowerCase() != language) {
      throw const NoteMarkdownCodeBlockMappingException(
        NoteMarkdownCodeBlockMappingErrorCode.parserLanguageMismatch,
        'The normalized parser language disagrees with the source token.',
      );
    }
    return NoteMarkdownCodeBlockModel.fromSourceMap(
      revision: state.revision, nodeStableId: node.stableId,
      nodeRange: range, blockRange: range,
      openingFenceLineRange: openingLineRange,
      openingFenceTokenRange: openingFenceRange,
      infoStringRange: infoRange, languageTokenRange: langRange,
      languageInsertionOffset: insertion, contentRange: contentRange,
      closingFenceLineRange: closeLineRange,
      closingFenceTokenRange: closeFenceRange,
      fenceCharacter: char, fenceLength: fence.length,
      openingIndentation: indent, rawInfoString: info,
      language: language, sourceSnapshot: raw,
      contentSnapshot: content, lineEnding: eol,
    );
  }

  static List<_SourceLine> _readLines(String source) {
    final result = <_SourceLine>[];
    var cursor = 0;
    while (cursor < source.length) {
      final newline = source.indexOf('\\n', cursor);
      if (newline < 0) {
        if (source.indexOf('\\r', cursor) >= 0) {
          throw const NoteMarkdownCodeBlockMappingException(
            NoteMarkdownCodeBlockMappingErrorCode.unsupportedLineEnding,
            'Bare carriage-return line endings are unsupported.',
          );
        }
        result.add(_SourceLine(cursor, source.length, source.length));
        break;
      }
      final crlf = newline > cursor && source.codeUnitAt(newline - 1) == 13;
      final contentEnd = crlf ? newline - 1 : newline;
      final cr = source.indexOf('\\r', cursor);
      if (cr >= 0 && cr < contentEnd) {
        throw const NoteMarkdownCodeBlockMappingException(
          NoteMarkdownCodeBlockMappingErrorCode.unsupportedLineEnding,
          'Bare carriage-return line endings are unsupported.',
        );
      }
      result.add(_SourceLine(cursor, contentEnd, newline + 1));
      cursor = newline + 1;
    }
    return result;
  }
}
