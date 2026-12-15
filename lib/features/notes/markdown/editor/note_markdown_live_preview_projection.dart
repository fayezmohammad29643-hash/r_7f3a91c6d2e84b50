import 'package:flutter/services.dart';

import '../note_markdown_ast.dart';
import 'note_markdown_decorations.dart';
import 'note_markdown_position_map.dart';

/// A transient editing projection for inline and structural Live Preview.
///
/// Markdown source remains canonical. Only inline syntax belonging to an
/// inactive formatted span is omitted from the editable display string.
/// Selection and composing ranges are translated at the TextField boundary.
class NoteMarkdownLivePreviewProjection {
  factory NoteMarkdownLivePreviewProjection({
    required NoteMarkdownDocument document,
    required NoteMarkdownDecorations decorations,
    required TextSelection selection,
  }) {
    final activeNodeIds = <String>{};
    final syntaxByNode = <String, List<NoteMarkdownDecoration>>{};
    for (final decoration in decorations.values) {
      if (decoration.isSyntax) {
        (syntaxByNode[decoration.nodeStableId] ??= []).add(decoration);
      }
    }
    final previewNodes = decorations.values.where(
      (item) =>
          !item.isSyntax &&
          (_isInlineKind(item.kind) || _isStructuralKind(item.kind)),
    );

    for (final item in previewNodes) {
      var activeStart = item.range.start;
      var activeEnd = item.range.end;
      for (final syntax
          in syntaxByNode[item.nodeStableId] ??
              const <NoteMarkdownDecoration>[]) {
        if (syntax.range.start < activeStart) activeStart = syntax.range.start;
        if (syntax.range.end > activeEnd) activeEnd = syntax.range.end;
      }

      if (selection.isCollapsed) {
        final offset = selection.extentOffset;
        if (activeStart <= offset && offset <= activeEnd) {
          activeNodeIds.add(item.nodeStableId);
        }
      } else if (NoteMarkdownSourceRange(
        activeStart,
        activeEnd,
      ).overlaps(NoteMarkdownSourceRange(selection.start, selection.end))) {
        activeNodeIds.add(item.nodeStableId);
      }
    }

    final structuralSyntax = decorations.values.where(
      (item) =>
          item.isSyntax &&
          _isStructuralKind(item.kind) &&
          !activeNodeIds.contains(item.nodeStableId),
    );
    final replacements = <NoteMarkdownDisplayReplacement>[];
    for (final item in structuralSyntax) {
      final raw = document.source.substring(item.range.start, item.range.end);
      String? replacement;
      switch (item.kind) {
        case NoteMarkdownDecorationKind.blockQuote:
          final marker = raw.indexOf('>');
          if (marker >= 0) {
            replacement = raw.replaceRange(marker, marker + 1, '│');
          }
          break;
        case NoteMarkdownDecorationKind.listItem:
          // Ordered numbers are semantic visible content. Keep the explicit
          // source number, while normalizing ')' to the renderer's '.' marker.
          // The replacement remains the same UTF-16 length, so position maps
          // keep exact source/display offsets.
          final orderedMarker = RegExp(r'^[ \t]*[0-9]{1,9}[.)](?=[ \t])')
              .firstMatch(raw);
          if (orderedMarker != null) {
            final punctuation = orderedMarker.end - 1;
            replacement = raw.replaceRange(punctuation, punctuation + 1, '.');
          } else {
            final checkbox = RegExp(r'\[[ xX]\]').firstMatch(raw);
            if (checkbox != null) {
              final checked = raw[checkbox.start + 1].toLowerCase() == 'x';
              replacement = raw.replaceRange(
                checkbox.start,
                checkbox.end,
                checked ? '☑  ' : '☐  ',
              );
            } else {
              final marker = RegExp(r'[-+*]').firstMatch(raw);
              if (marker != null) {
                replacement = raw.replaceRange(marker.start, marker.end, '•');
              }
            }
          }
          break;
        default:
          break;
      }
      if (replacement != null && replacement.length == item.range.length) {
        replacements.add(
          NoteMarkdownDisplayReplacement(range: item.range, text: replacement),
        );
      }
    }

    final replacementKeys = <String>{
      for (final replacement in replacements) _rangeKey(replacement.range),
    };
    final hidden = decorations.values
        .where(
          (item) =>
              item.isSyntax &&
              (_isInlineKind(item.kind) || _isStructuralKind(item.kind)) &&
              !activeNodeIds.contains(item.nodeStableId) &&
              !replacementKeys.contains(_rangeKey(item.range)),
        )
        .map((item) => item.range);

    return NoteMarkdownLivePreviewProjection._(
      document,
      decorations,
      activeNodeIds,
      NoteMarkdownPositionMap(
        source: document.source,
        hiddenRanges: hidden,
        displayReplacements: replacements,
      ),
    );
  }

  const NoteMarkdownLivePreviewProjection._(
    this.document,
    this.decorations,
    this.activeNodeIds,
    this.positionMap,
  );

  final NoteMarkdownDocument document;
  final NoteMarkdownDecorations decorations;
  final Set<String> activeNodeIds;
  final NoteMarkdownPositionMap positionMap;

  String get source => document.source;
  String get displayText => positionMap.displayText;

  TextEditingValue toDisplayValue(TextEditingValue sourceValue) {
    final safeSelection = _safeSelection(sourceValue.selection, source.length);
    final safeComposing = _safeRange(sourceValue.composing, source.length);
    return TextEditingValue(
      text: displayText,
      selection: positionMap.sourceSelectionToDisplay(safeSelection),
      composing: positionMap.sourceRangeToDisplay(safeComposing),
    );
  }

  /// Applies one TextField display edit to canonical Markdown source.
  ///
  /// The changed display interval is expanded through hidden syntax so deleting
  /// or replacing across a formatted span cannot leave orphan delimiters.
  TextEditingValue toSourceValue({
    required TextEditingValue previousSourceValue,
    required TextEditingValue nextDisplayValue,
  }) {
    final oldDisplay = displayText;
    final nextDisplay = nextDisplayValue.text;
    if (oldDisplay == nextDisplay) {
      return TextEditingValue(
        text: source,
        selection: positionMap.displaySelectionToSource(
          nextDisplayValue.selection,
        ),
        composing: positionMap.displayRangeToSource(nextDisplayValue.composing),
      );
    }

    var prefix = 0;
    final shortest = oldDisplay.length < nextDisplay.length
        ? oldDisplay.length
        : nextDisplay.length;
    while (prefix < shortest &&
        oldDisplay.codeUnitAt(prefix) == nextDisplay.codeUnitAt(prefix)) {
      prefix++;
    }

    var oldSuffix = oldDisplay.length;
    var newSuffix = nextDisplay.length;
    while (oldSuffix > prefix &&
        newSuffix > prefix &&
        oldDisplay.codeUnitAt(oldSuffix - 1) ==
            nextDisplay.codeUnitAt(newSuffix - 1)) {
      oldSuffix--;
      newSuffix--;
    }

    prefix = NoteMarkdownPositionMap.snapToGraphemeBoundary(
      oldDisplay,
      prefix,
      bias: NoteMarkdownPositionBias.backward,
    );
    oldSuffix = NoteMarkdownPositionMap.snapToGraphemeBoundary(
      oldDisplay,
      oldSuffix,
      bias: NoteMarkdownPositionBias.forward,
    );
    newSuffix = NoteMarkdownPositionMap.snapToGraphemeBoundary(
      nextDisplay,
      newSuffix,
      bias: NoteMarkdownPositionBias.forward,
    );

    final sourceStart = positionMap.displayToSource(
      prefix,
      bias: prefix == 0
          ? NoteMarkdownPositionBias.backward
          : NoteMarkdownPositionBias.forward,
    );
    final sourceEnd = positionMap.displayToSource(
      oldSuffix,
      bias: oldSuffix == oldDisplay.length
          ? NoteMarkdownPositionBias.forward
          : NoteMarkdownPositionBias.backward,
    );
    final inserted = nextDisplay.substring(prefix, newSuffix);
    final nextSource = source.replaceRange(sourceStart, sourceEnd, inserted);
    final delta = inserted.length - (sourceEnd - sourceStart);

    final shiftedHidden = <NoteMarkdownSourceRange>[];
    for (final range in positionMap.hiddenRanges) {
      if (range.end <= sourceStart) {
        shiftedHidden.add(range);
      } else if (range.start >= sourceEnd) {
        shiftedHidden.add(
          NoteMarkdownSourceRange(range.start + delta, range.end + delta),
        );
      }
    }
    final nextMap = NoteMarkdownPositionMap(
      source: nextSource,
      hiddenRanges: shiftedHidden,
    );

    return TextEditingValue(
      text: nextSource,
      selection: nextMap.displaySelectionToSource(nextDisplayValue.selection),
      composing: nextMap.displayRangeToSource(nextDisplayValue.composing),
    );
  }

  static String _rangeKey(NoteMarkdownSourceRange range) =>
      range.start.toString() + ':' + range.end.toString();

  static bool _isStructuralKind(NoteMarkdownDecorationKind kind) =>
      switch (kind) {
        NoteMarkdownDecorationKind.heading ||
        NoteMarkdownDecorationKind.listItem ||
        NoteMarkdownDecorationKind.blockQuote => true,
        _ => false,
      };

  static bool _isInlineKind(NoteMarkdownDecorationKind kind) => switch (kind) {
    NoteMarkdownDecorationKind.strong ||
    NoteMarkdownDecorationKind.emphasis ||
    NoteMarkdownDecorationKind.strikethrough ||
    NoteMarkdownDecorationKind.inlineCode ||
    NoteMarkdownDecorationKind.link => true,
    _ => false,
  };

  static TextSelection _safeSelection(TextSelection selection, int length) {
    if (!selection.isValid) return TextSelection.collapsed(offset: length);
    return TextSelection(
      baseOffset: selection.baseOffset.clamp(0, length).toInt(),
      extentOffset: selection.extentOffset.clamp(0, length).toInt(),
      affinity: selection.affinity,
      isDirectional: selection.isDirectional,
    );
  }

  static TextRange _safeRange(TextRange range, int length) {
    if (!range.isValid) return TextRange.empty;
    final start = range.start.clamp(0, length).toInt();
    final end = range.end.clamp(start, length).toInt();
    return end > start ? TextRange(start: start, end: end) : TextRange.empty;
  }
}
