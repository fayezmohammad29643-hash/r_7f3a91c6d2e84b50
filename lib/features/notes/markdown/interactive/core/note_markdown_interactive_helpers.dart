import 'package:flutter/services.dart';

import '../../editor/note_markdown_document_controller.dart';
import '../../editor/note_markdown_position_map.dart';
import '../../note_markdown_ast.dart';
import 'note_markdown_interactive_edit_result.dart';
import 'note_markdown_interactive_element.dart';
import 'note_markdown_interactive_error.dart';
import 'note_markdown_interactive_session.dart';

/// Shared, source-only operations used by all interactive Markdown features.
///
/// Widgets collect intent and values; this helper validates the revision and
/// target, then routes the replacement through the document controller.
abstract final class NoteMarkdownInteractiveHelpers {
  static NoteMarkdownInteractiveSession beginSession({
    required NoteMarkdownDocumentState state,
    required NoteMarkdownNode node,
  }) {
    try {
      final element = NoteMarkdownInteractiveElement.fromCurrentNode(
        state: state,
        node: node,
      );
      return NoteMarkdownInteractiveSession.start(
        state: state,
        element: element,
      );
    } on RangeError {
      throw const NoteMarkdownInteractiveError(
        code: NoteMarkdownInteractiveErrorCode.invalidRange,
        message: 'The interactive target has an invalid source range.',
      );
    } on StateError {
      throw const NoteMarkdownInteractiveError(
        code: NoteMarkdownInteractiveErrorCode.targetNotFound,
        message: 'The interactive target is not part of the current document.',
      );
    }
  }

  /// Applies a replacement to the complete element, or to a validated
  /// subrange contained by it. [expectedSource] is an optional exact
  /// precondition for that subrange; it is never included in an error.
  static NoteMarkdownInteractiveEditResult commit({
    required NoteMarkdownDocumentController controller,
    required NoteMarkdownInteractiveSession session,
    required String replacement,
    NoteMarkdownSourceRange? range,
    String? expectedSource,
    TextSelection? selectionAfter,
    String label = 'interactive markdown edit',
  }) {
    final state = controller.state;
    final element = session.element;

    if (state.revision != session.revision) {
      return NoteMarkdownInteractiveEditResult.rejected(
        NoteMarkdownInteractiveError(
          code: NoteMarkdownInteractiveErrorCode.staleRevision,
          message: 'The document changed while this interactive session was open.',
          expectedRevision: session.revision,
          actualRevision: state.revision,
        ),
      );
    }

    if (state.composingRange.isValid && !state.composingRange.isCollapsed) {
      return NoteMarkdownInteractiveEditResult.rejected(
        const NoteMarkdownInteractiveError(
          code: NoteMarkdownInteractiveErrorCode.compositionActive,
          message: 'Finish text composition before applying an interactive edit.',
        ),
      );
    }

    final matches = <NoteMarkdownNode>[];
    _collectCurrentMatches(state.document.blocks, element, matches);
    if (matches.isEmpty) {
      return _reject(
        NoteMarkdownInteractiveErrorCode.targetNotFound,
        'The interactive target no longer exists in the current AST.',
      );
    }
    if (matches.length != 1) {
      return _reject(
        NoteMarkdownInteractiveErrorCode.ambiguousTarget,
        'The interactive target cannot be resolved uniquely.',
      );
    }

    final targetRange = element.sourceRange;
    if (targetRange.start < 0 ||
        targetRange.end < targetRange.start ||
        targetRange.end > state.source.length) {
      return _reject(
        NoteMarkdownInteractiveErrorCode.invalidRange,
        'The interactive target range is outside the current source.',
      );
    }
    if (state.source.substring(targetRange.start, targetRange.end) !=
        element.sourceSnapshot) {
      return _reject(
        NoteMarkdownInteractiveErrorCode.sourceMismatch,
        'The source no longer matches the interactive target snapshot.',
      );
    }

    final requestedRange = range ?? targetRange;
    if (requestedRange.start < targetRange.start ||
        requestedRange.end > targetRange.end ||
        requestedRange.end < requestedRange.start) {
      return _reject(
        NoteMarkdownInteractiveErrorCode.invalidRange,
        'The replacement range must be contained by the interactive target.',
      );
    }

    final safeRange = NoteMarkdownPositionMap.snapRangeToGraphemes(
      state.source,
      requestedRange,
    );
    if (safeRange.start < targetRange.start ||
        safeRange.end > targetRange.end) {
      return _reject(
        NoteMarkdownInteractiveErrorCode.invalidRange,
        'The grapheme-safe replacement range exceeds the interactive target.',
      );
    }

    final currentSlice = state.source.substring(safeRange.start, safeRange.end);
    if (expectedSource != null && currentSlice != expectedSource) {
      return _reject(
        NoteMarkdownInteractiveErrorCode.sourceMismatch,
        'The replacement source precondition no longer matches.',
      );
    }

    final nextSourceLength =
        state.source.length - safeRange.length + replacement.length;
    final cursor = safeRange.start + replacement.length;
    final nextSelection = _normalizeSelection(
      selectionAfter ?? TextSelection.collapsed(offset: cursor),
      nextSourceLength,
    );
    if (nextSelection == null) {
      return _reject(
        NoteMarkdownInteractiveErrorCode.invalidRange,
        'The post-edit selection is outside the resulting source.',
      );
    }

    try {
      final nextState = controller.apply(
        NoteEditTransaction(
          from: safeRange.start,
          to: safeRange.end,
          insert: replacement,
          selectionAfter: nextSelection,
          composingRangeAfter: TextRange.empty,
          origin: NoteEditOrigin.interactive,
          expectedRevision: session.revision,
          addToHistory: true,
          label: label,
        ),
      );
      return NoteMarkdownInteractiveEditResult.applied(nextState);
    } on StateError {
      final currentRevision = controller.state.revision;
      return NoteMarkdownInteractiveEditResult.rejected(
        NoteMarkdownInteractiveError(
          code: currentRevision == session.revision
              ? NoteMarkdownInteractiveErrorCode.transactionFailed
              : NoteMarkdownInteractiveErrorCode.staleRevision,
          message: 'The interactive transaction could not be applied.',
          expectedRevision: session.revision,
          actualRevision: currentRevision,
        ),
      );
    } on RangeError {
      return _reject(
        NoteMarkdownInteractiveErrorCode.invalidRange,
        'The interactive transaction range was rejected.',
      );
    } catch (_) {
      return _reject(
        NoteMarkdownInteractiveErrorCode.transactionFailed,
        'The interactive transaction failed without changing the source.',
      );
    }
  }

  static NoteMarkdownInteractiveEditResult _reject(
    NoteMarkdownInteractiveErrorCode code,
    String message,
  ) {
    return NoteMarkdownInteractiveEditResult.rejected(
      NoteMarkdownInteractiveError(code: code, message: message),
    );
  }

  static TextSelection? _normalizeSelection(
    TextSelection selection,
    int sourceLength,
  ) {
    if (!selection.isValid ||
        selection.baseOffset < 0 ||
        selection.extentOffset < 0 ||
        selection.baseOffset > sourceLength ||
        selection.extentOffset > sourceLength) {
      return null;
    }
    final isForward = selection.baseOffset <= selection.extentOffset;
    final base = NoteMarkdownPositionMap.snapToGraphemeBoundary(
      _selectionSource!,
      selection.baseOffset,
      bias: isForward
          ? NoteMarkdownPositionBias.backward
          : NoteMarkdownPositionBias.forward,
    );
    final extent = NoteMarkdownPositionMap.snapToGraphemeBoundary(
      _selectionSource!,
      selection.extentOffset,
      bias: isForward
          ? NoteMarkdownPositionBias.forward
          : NoteMarkdownPositionBias.backward,
    );
    return TextSelection(
      baseOffset: base,
      extentOffset: extent,
      affinity: selection.affinity,
      isDirectional: selection.isDirectional,
    );
  }

  static String? _selectionSource;

  static void _collectCurrentMatches(
    List<NoteMarkdownNode> nodes,
    NoteMarkdownInteractiveElement element,
    List<NoteMarkdownNode> matches,
  ) {
    for (final node in nodes) {
      final sameIdentity = element.nodeStableId.isNotEmpty
          ? node.stableId == element.nodeStableId
          : node.type == element.nodeType && node.range == element.sourceRange;
      if (sameIdentity &&
          node.type == element.nodeType &&
          node.range == element.sourceRange) {
        matches.add(node);
      }
      _collectCurrentMatches(node.children, element, matches);
    }
  }
}
