import '../note_markdown_ast.dart';
import 'note_markdown_line_index.dart';

/// Plans a conservative block-level reparse window for one source edit.
///
/// The planner does not parse Markdown or mutate an AST. It identifies a
/// source window and a point where the old and new structural contexts have
/// demonstrably converged. Callers must still use the full parser until a
/// partial parser can consume this plan and pass differential tests.
class NoteMarkdownReparsePlanner {
  const NoteMarkdownReparsePlanner();

  NoteMarkdownReparsePlan plan({
    required NoteMarkdownStructuralIndex before,
    required NoteMarkdownStructuralIndex after,
    required NoteMarkdownSourceRange editRange,
    required int insertedLength,
  }) {
    final oldSource = before.lineIndex.source;
    final newSource = after.lineIndex.source;
    final oldStart = editRange.start.clamp(0, oldSource.length).toInt();
    final oldEnd = editRange.end.clamp(oldStart, oldSource.length).toInt();
    final inserted = insertedLength.clamp(0, newSource.length).toInt();
    final delta = inserted - (oldEnd - oldStart);
    final oldAffected = before.lineIndex.linesForRange(oldStart, oldEnd);

    final oldStartLine = before.safeBlockStartLine(oldAffected.first);
    var startOffset = before.lineIndex.lines[oldStartLine].start;
    final correspondingNewLine = after.lineIndex.lineNumberAt(startOffset);
    final newSafeStart = after.safeBlockStartLine(correspondingNewLine);
    final newSafeOffset = after.lineIndex.lines[newSafeStart].start;
    if (newSafeOffset < startOffset) startOffset = newSafeOffset;

    final oldReparseStart = before.lineIndex.lineNumberAt(startOffset);
    final newReparseStart = after.lineIndex.lineNumberAt(startOffset);
    final startBoundaryVerified =
        oldSource.substring(0, startOffset) ==
            newSource.substring(0, startOffset) &&
        _isIndependentStartBoundary(before, oldReparseStart, startOffset) &&
        _isIndependentStartBoundary(after, newReparseStart, startOffset) &&
        _sameContext(
          before.contexts[oldReparseStart],
          after.contexts[newReparseStart],
        );
    final newEditEnd = oldStart + inserted;
    final editIsConsistent =
        editRange.start >= 0 &&
        editRange.end >= editRange.start &&
        editRange.end <= oldSource.length &&
        insertedLength >= 0 &&
        insertedLength <= newSource.length &&
        newEditEnd <= newSource.length &&
        oldSource.length - (oldEnd - oldStart) + insertedLength ==
            newSource.length &&
        oldSource.substring(0, oldStart) == newSource.substring(0, oldStart) &&
        oldSource.substring(oldEnd) == newSource.substring(newEditEnd);
    if (!editIsConsistent || !startBoundaryVerified) {
      return NoteMarkdownReparsePlan(
        oldRange: NoteMarkdownSourceRange(startOffset, oldSource.length),
        newRange: NoteMarkdownSourceRange(startOffset, newSource.length),
        oldStartLine: oldReparseStart,
        newStartLine: newReparseStart,
        oldEndLine: before.lineIndex.lineCount - 1,
        newEndLine: after.lineIndex.lineCount - 1,
        converged: false,
        startBoundaryVerified: false,
        endBoundaryVerified: true,
        examinedLinePairs: 0,
      );
    }
    final oldScanFrom = oldAffected.last + 1;
    var examined = 0;

    // A convergence point must be an unchanged block boundary followed by
    // another unchanged line with identical structural context. Requiring two
    // adjacent matches avoids stopping on a coincidental single-line match.
    for (
      var oldLine = oldScanFrom;
      oldLine < before.lineIndex.lineCount;
      oldLine++
    ) {
      final old = before.lineIndex.lines[oldLine];
      if (old.start < oldEnd) continue;
      final mappedOffset = old.start + delta;
      if (mappedOffset < 0 || mappedOffset > newSource.length) continue;
      final newLine = after.lineIndex.lineNumberAt(mappedOffset);
      final current = after.lineIndex.lines[newLine];
      if (current.start != mappedOffset ||
          !_sameLine(before, oldLine, after, newLine) ||
          !_isConvergenceBoundary(before.contexts[oldLine])) {
        examined++;
        continue;
      }
      examined++;
      final oldNext = oldLine + 1;
      final newNext = newLine + 1;
      if (oldNext >= before.lineIndex.lineCount ||
          newNext >= after.lineIndex.lineCount) {
        continue;
      }
      final nextOld = before.lineIndex.lines[oldNext];
      final nextNew = after.lineIndex.lines[newNext];
      if (nextOld.start + delta != nextNew.start ||
          !_sameLine(before, oldNext, after, newNext) ||
          !_isIndependentStartBoundary(before, oldNext, nextOld.start) ||
          !_isIndependentStartBoundary(after, newNext, nextNew.start)) {
        continue;
      }

      return NoteMarkdownReparsePlan(
        oldRange: NoteMarkdownSourceRange(startOffset, nextOld.end),
        newRange: NoteMarkdownSourceRange(startOffset, nextNew.end),
        oldStartLine: oldReparseStart,
        newStartLine: newReparseStart,
        oldEndLine: oldNext,
        newEndLine: newNext,
        converged: true,
        startBoundaryVerified: true,
        endBoundaryVerified: true,
        examinedLinePairs: examined,
      );
    }

    return NoteMarkdownReparsePlan(
      oldRange: NoteMarkdownSourceRange(startOffset, oldSource.length),
      newRange: NoteMarkdownSourceRange(startOffset, newSource.length),
      oldStartLine: oldReparseStart,
      newStartLine: newReparseStart,
      oldEndLine: before.lineIndex.lineCount - 1,
      newEndLine: after.lineIndex.lineCount - 1,
      converged: false,
      startBoundaryVerified: startBoundaryVerified,
      endBoundaryVerified: true,
      examinedLinePairs: examined,
    );
  }

  bool _sameLine(
    NoteMarkdownStructuralIndex before,
    int oldLine,
    NoteMarkdownStructuralIndex after,
    int newLine,
  ) {
    final oldText = before.lineIndex.textOf(oldLine);
    final newText = after.lineIndex.textOf(newLine);
    return oldText == newText &&
        _sameContext(before.contexts[oldLine], after.contexts[newLine]);
  }

  bool _sameContext(NoteMarkdownLineContext a, NoteMarkdownLineContext b) =>
      a.kind == b.kind &&
      a.fenceCharacter == b.fenceCharacter &&
      a.fenceLength == b.fenceLength &&
      a.quoteDepth == b.quoteDepth &&
      a.listIndent == b.listIndent &&
      a.listMarker == b.listMarker &&
      a.isFenceOpening == b.isFenceOpening &&
      a.isFenceClosing == b.isFenceClosing &&
      a.isContextDependent == b.isContextDependent &&
      a.contextSignature == b.contextSignature;

  bool _isIndependentStartBoundary(
    NoteMarkdownStructuralIndex index,
    int lineNumber,
    int offset,
  ) {
    if (lineNumber < 0 || lineNumber >= index.lineIndex.lineCount) {
      return false;
    }
    final line = index.lineIndex.lines[lineNumber];
    final context = index.contexts[lineNumber];
    if (line.start != offset) return false;
    // The beginning of the document always starts from the parser's root
    // state, even when its first block is itself a container construct.
    if (lineNumber == 0) return true;
    // An opening fence is a self-contained parser entry: the delimiter is
    // present in the window, so the parser can establish its own fence state.
    if (context.isContextDependent && !context.isFenceOpening) return false;
    final previous = index.contexts[lineNumber - 1];
    return !previous.isContextDependent &&
        (previous.kind == NoteMarkdownLineKind.blank ||
            previous.kind == NoteMarkdownLineKind.heading ||
            previous.kind == NoteMarkdownLineKind.thematicBreak);
  }

  bool _isConvergenceBoundary(NoteMarkdownLineContext context) =>
      !context.isContextDependent &&
      (context.kind == NoteMarkdownLineKind.blank ||
          context.kind == NoteMarkdownLineKind.heading ||
          context.kind == NoteMarkdownLineKind.thematicBreak ||
          context.isFenceClosing);
}

/// Source windows are half-open UTF-16 ranges in their respective documents.
class NoteMarkdownReparsePlan {
  const NoteMarkdownReparsePlan({
    required this.oldRange,
    required this.newRange,
    required this.oldStartLine,
    required this.newStartLine,
    required this.oldEndLine,
    required this.newEndLine,
    required this.converged,
    required this.startBoundaryVerified,
    required this.endBoundaryVerified,
    required this.examinedLinePairs,
  });

  final NoteMarkdownSourceRange oldRange;
  final NoteMarkdownSourceRange newRange;
  final int oldStartLine;
  final int newStartLine;
  final int oldEndLine;
  final int newEndLine;
  final bool converged;
  final bool startBoundaryVerified;
  final bool endBoundaryVerified;
  final int examinedLinePairs;

  /// Partial parsing is allowed only when both the entry state and the
  /// convergence/EOF exit boundary have been independently verified.
  bool get boundariesVerified => startBoundaryVerified && endBoundaryVerified;

  /// True means the caller must reparse through EOF; no safe convergence
  /// point was found in the unchanged suffix.
  bool get requiresReparseToEnd => !converged;
}
