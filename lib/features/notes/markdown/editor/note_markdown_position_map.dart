import 'package:characters/characters.dart';
import 'package:flutter/services.dart';

import '../note_markdown_ast.dart';
import 'note_markdown_decorations.dart';

enum NoteMarkdownPositionBias { backward, forward }

/// Immutable mapping between canonical Markdown offsets and a syntax-hidden
/// display string. All offsets are UTF-16 code-unit offsets, matching Flutter's
/// TextSelection contract. Public mapping methods additionally snap offsets
/// to extended grapheme-cluster boundaries.
class NoteMarkdownDisplayReplacement {
  const NoteMarkdownDisplayReplacement({
    required this.range,
    required this.text,
  }) : assert(range.length == text.length);

  final NoteMarkdownSourceRange range;
  final String text;
}

class NoteMarkdownPositionMap {
  factory NoteMarkdownPositionMap({
    required String source,
    required Iterable<NoteMarkdownSourceRange> hiddenRanges,
    Iterable<NoteMarkdownDisplayReplacement> displayReplacements = const [],
  }) {
    final normalized = _normalizeRanges(hiddenRanges, source.length);
    final replacements = displayReplacements
        .where(
          (item) =>
              item.range.start >= 0 &&
              item.range.end <= source.length &&
              item.range.length == item.text.length &&
              !normalized.any((range) => range.overlaps(item.range)),
        )
        .toList(growable: false);
    var removed = 0;
    final removedBefore = <int>[];
    final displayStarts = <int>[];
    for (final range in normalized) {
      removedBefore.add(removed);
      displayStarts.add(range.start - removed);
      removed += range.length;
    }
    return NoteMarkdownPositionMap._(
      source,
      normalized,
      List<NoteMarkdownDisplayReplacement>.unmodifiable(replacements),
      _buildDisplayText(source, normalized, replacements),
      List<int>.unmodifiable(removedBefore),
      List<int>.unmodifiable(displayStarts),
    );
  }

  NoteMarkdownPositionMap._(
    this.source,
    this.hiddenRanges,
    this.displayReplacements,
    this.displayText,
    this._removedBefore,
    this._displayStarts,
  ) : _sourceGraphemeBoundaries = _graphemeBoundaries(source),
      _displayGraphemeBoundaries = _graphemeBoundaries(displayText);

  factory NoteMarkdownPositionMap.fromDocument(
    NoteMarkdownDocument document,
    NoteMarkdownDecorations decorations,
  ) {
    return NoteMarkdownPositionMap(
      source: document.source,
      hiddenRanges: decorations.hiddenSyntaxRanges,
    );
  }

  final String source;
  final List<NoteMarkdownSourceRange> hiddenRanges;
  final List<NoteMarkdownDisplayReplacement> displayReplacements;
  final String displayText;
  final List<int> _removedBefore;
  final List<int> _displayStarts;
  final List<int> _sourceGraphemeBoundaries;
  final List<int> _displayGraphemeBoundaries;

  int sourceToDisplay(
    int sourceOffset, {
    NoteMarkdownPositionBias bias = NoteMarkdownPositionBias.forward,
  }) {
    final safeOffset = _snap(
      source,
      _sourceGraphemeBoundaries,
      sourceOffset,
      bias,
    );
    var low = 0;
    var high = hiddenRanges.length;
    while (low < high) {
      final middle = (low + high) >> 1;
      if (hiddenRanges[middle].end <= safeOffset) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    if (low < hiddenRanges.length && safeOffset >= hiddenRanges[low].start) {
      return _snap(
        displayText,
        _displayGraphemeBoundaries,
        _displayStarts[low],
        bias,
      );
    }
    final removed = low == 0
        ? 0
        : _removedBefore[low - 1] + hiddenRanges[low - 1].length;
    return _snap(
      displayText,
      _displayGraphemeBoundaries,
      (safeOffset - removed).clamp(0, displayText.length).toInt(),
      bias,
    );
  }

  int displayToSource(
    int displayOffset, {
    NoteMarkdownPositionBias bias = NoteMarkdownPositionBias.forward,
  }) {
    final safeOffset = _snap(
      displayText,
      _displayGraphemeBoundaries,
      displayOffset,
      bias,
    );
    var low = 0;
    var high = _displayStarts.length;
    while (low < high) {
      final middle = (low + high) >> 1;
      if (_displayStarts[middle] < safeOffset) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    if (low < _displayStarts.length && _displayStarts[low] == safeOffset) {
      final hidden = hiddenRanges[low];
      return _snap(
        source,
        _sourceGraphemeBoundaries,
        bias == NoteMarkdownPositionBias.backward ? hidden.start : hidden.end,
        bias,
      );
    }
    final removed = low == 0
        ? 0
        : _removedBefore[low - 1] + hiddenRanges[low - 1].length;
    return _snap(
      source,
      _sourceGraphemeBoundaries,
      (safeOffset + removed).clamp(0, source.length).toInt(),
      bias,
    );
  }

  TextSelection sourceSelectionToDisplay(
    TextSelection selection, {
    NoteMarkdownPositionBias? baseBias,
    NoteMarkdownPositionBias? extentBias,
  }) {
    if (!selection.isValid) return selection;
    final isForward = selection.baseOffset <= selection.extentOffset;
    final resolvedBaseBias =
        baseBias ??
        (selection.isCollapsed
            ? NoteMarkdownPositionBias.forward
            : isForward
            ? NoteMarkdownPositionBias.forward
            : NoteMarkdownPositionBias.backward);
    final resolvedExtentBias =
        extentBias ??
        (selection.isCollapsed
            ? NoteMarkdownPositionBias.forward
            : isForward
            ? NoteMarkdownPositionBias.backward
            : NoteMarkdownPositionBias.forward);
    return TextSelection(
      baseOffset: sourceToDisplay(selection.baseOffset, bias: resolvedBaseBias),
      extentOffset: sourceToDisplay(
        selection.extentOffset,
        bias: resolvedExtentBias,
      ),
      affinity: selection.affinity,
      isDirectional: selection.isDirectional,
    );
  }

  TextSelection displaySelectionToSource(
    TextSelection selection, {
    NoteMarkdownPositionBias? baseBias,
    NoteMarkdownPositionBias? extentBias,
  }) {
    if (!selection.isValid) return selection;
    final isForward = selection.baseOffset <= selection.extentOffset;
    final resolvedBaseBias =
        baseBias ??
        (selection.isCollapsed
            ? NoteMarkdownPositionBias.forward
            : isForward
            ? NoteMarkdownPositionBias.forward
            : NoteMarkdownPositionBias.backward);
    final resolvedExtentBias =
        extentBias ??
        (selection.isCollapsed
            ? NoteMarkdownPositionBias.forward
            : isForward
            ? NoteMarkdownPositionBias.backward
            : NoteMarkdownPositionBias.forward);
    return TextSelection(
      baseOffset: displayToSource(selection.baseOffset, bias: resolvedBaseBias),
      extentOffset: displayToSource(
        selection.extentOffset,
        bias: resolvedExtentBias,
      ),
      affinity: selection.affinity,
      isDirectional: selection.isDirectional,
    );
  }

  TextRange sourceRangeToDisplay(
    TextRange range, {
    NoteMarkdownPositionBias startBias = NoteMarkdownPositionBias.backward,
    NoteMarkdownPositionBias endBias = NoteMarkdownPositionBias.forward,
  }) {
    if (!range.isValid) return range;
    return TextRange(
      start: sourceToDisplay(range.start, bias: startBias),
      end: sourceToDisplay(range.end, bias: endBias),
    );
  }

  TextRange displayRangeToSource(
    TextRange range, {
    NoteMarkdownPositionBias startBias = NoteMarkdownPositionBias.backward,
    NoteMarkdownPositionBias endBias = NoteMarkdownPositionBias.forward,
  }) {
    if (!range.isValid) return range;
    return TextRange(
      start: displayToSource(range.start, bias: startBias),
      end: displayToSource(range.end, bias: endBias),
    );
  }

  static int _snap(
    String text,
    List<int> boundaries,
    int requestedOffset,
    NoteMarkdownPositionBias bias,
  ) {
    final offset = requestedOffset.clamp(0, text.length).toInt();
    var low = 0;
    var high = boundaries.length;
    while (low < high) {
      final middle = (low + high) >> 1;
      if (boundaries[middle] < offset) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    if (low < boundaries.length && boundaries[low] == offset) return offset;
    if (low == 0) return 0;
    if (low >= boundaries.length) return text.length;
    return bias == NoteMarkdownPositionBias.backward
        ? boundaries[low - 1]
        : boundaries[low];
  }

  static List<int> _graphemeBoundaries(String text) {
    final boundaries = <int>[0];
    var offset = 0;
    for (final cluster in text.characters) {
      offset += cluster.length;
      boundaries.add(offset);
    }
    return List<int>.unmodifiable(boundaries);
  }

  static int snapToGraphemeBoundary(
    String text,
    int requestedOffset, {
    NoteMarkdownPositionBias bias = NoteMarkdownPositionBias.forward,
  }) {
    final offset = requestedOffset.clamp(0, text.length).toInt();
    if (offset == 0 || offset == text.length) return offset;

    var cursor = 0;
    for (final cluster in text.characters) {
      final next = cursor + cluster.length;
      if (offset == cursor || offset == next) return offset;
      if (offset > cursor && offset < next) {
        return bias == NoteMarkdownPositionBias.backward ? cursor : next;
      }
      cursor = next;
    }
    return text.length;
  }

  static NoteMarkdownSourceRange snapRangeToGraphemes(
    String text,
    NoteMarkdownSourceRange range,
  ) {
    final start = snapToGraphemeBoundary(
      text,
      range.start,
      bias: NoteMarkdownPositionBias.backward,
    );
    final end = snapToGraphemeBoundary(
      text,
      range.end,
      bias: NoteMarkdownPositionBias.forward,
    );
    return NoteMarkdownSourceRange(start, end < start ? start : end);
  }

  static List<NoteMarkdownSourceRange> _normalizeRanges(
    Iterable<NoteMarkdownSourceRange> ranges,
    int sourceLength,
  ) {
    final sorted =
        ranges
            .map((range) {
              final start = range.start.clamp(0, sourceLength).toInt();
              final end = range.end.clamp(start, sourceLength).toInt();
              return NoteMarkdownSourceRange(start, end);
            })
            .where((range) => range.length > 0)
            .toList()
          ..sort((a, b) {
            final byStart = a.start.compareTo(b.start);
            return byStart != 0 ? byStart : a.end.compareTo(b.end);
          });

    final merged = <NoteMarkdownSourceRange>[];
    for (final range in sorted) {
      if (merged.isEmpty || range.start > merged.last.end) {
        merged.add(range);
      } else {
        final previous = merged.removeLast();
        merged.add(
          NoteMarkdownSourceRange(
            previous.start,
            range.end > previous.end ? range.end : previous.end,
          ),
        );
      }
    }
    return List<NoteMarkdownSourceRange>.unmodifiable(merged);
  }

  static String _buildDisplayText(
    String source,
    List<NoteMarkdownSourceRange> ranges,
    List<NoteMarkdownDisplayReplacement> replacements,
  ) {
    var renderedSource = source;
    if (replacements.isNotEmpty) {
      final units = source.codeUnits.toList();
      for (final replacement in replacements) {
        units.replaceRange(
          replacement.range.start,
          replacement.range.end,
          replacement.text.codeUnits,
        );
      }
      renderedSource = String.fromCharCodes(units);
    }
    if (ranges.isEmpty) return renderedSource;
    final visible = StringBuffer();
    var cursor = 0;
    for (final range in ranges) {
      visible.write(renderedSource.substring(cursor, range.start));
      cursor = range.end;
    }
    visible.write(renderedSource.substring(cursor));
    return visible.toString();
  }
}
