import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../note_markdown_ast.dart';

enum NoteMarkdownViewportPinReason { caret, selection, composing }

/// A top-level source-backed block plus its current estimated/measured layout.
///
/// [stableId] is the AST's document-local identity. It is not a durable ID and
/// callers must rebuild/reconcile records after every document revision.
class NoteMarkdownViewportSegment {
  const NoteMarkdownViewportSegment({
    required this.stableId,
    required this.type,
    required this.sourceRange,
    required this.order,
    required this.revision,
    required this.fingerprint,
    required this.estimatedHeight,
    required this.top,
    this.actualHeight,
  });

  final String stableId;
  final NoteMarkdownNodeType type;
  final NoteMarkdownSourceRange sourceRange;
  final int order;
  final int revision;
  final String fingerprint;
  final double estimatedHeight;
  final double? actualHeight;
  final double top;

  double get height => actualHeight ?? estimatedHeight;
  double get bottom => top + height;
  bool get isMeasured => actualHeight != null;

  NoteMarkdownViewportSegment withLayout({
    required double top,
    double? actualHeight,
  }) => NoteMarkdownViewportSegment(
    stableId: stableId,
    type: type,
    sourceRange: sourceRange,
    order: order,
    revision: revision,
    fingerprint: fingerprint,
    estimatedHeight: estimatedHeight,
    actualHeight: actualHeight ?? this.actualHeight,
    top: top,
  );
}

class NoteMarkdownViewportSourceLocation {
  const NoteMarkdownViewportSourceLocation({
    required this.segment,
    required this.sourceOffset,
    required this.offsetInSegment,
  });

  final NoteMarkdownViewportSegment segment;
  final int sourceOffset;
  final int offsetInSegment;
}

class NoteMarkdownViewportVerticalLocation {
  const NoteMarkdownViewportVerticalLocation({
    required this.segment,
    required this.offsetWithinSegment,
  });

  final NoteMarkdownViewportSegment segment;
  final double offsetWithinSegment;
}

class NoteMarkdownViewportQueryResult {
  NoteMarkdownViewportQueryResult({
    required List<NoteMarkdownViewportSegment> visible,
    required List<NoteMarkdownViewportSegment> prefetched,
    required List<NoteMarkdownViewportSegment> pinned,
    required List<NoteMarkdownViewportSegment> candidates,
    required Map<String, Set<NoteMarkdownViewportPinReason>> pinReasons,
  }) : visible = List.unmodifiable(visible),
       prefetched = List.unmodifiable(prefetched),
       pinned = List.unmodifiable(pinned),
       candidates = List.unmodifiable(candidates),
       pinReasons = Map.unmodifiable({
         for (final entry in pinReasons.entries)
           entry.key: Set<NoteMarkdownViewportPinReason>.unmodifiable(
             entry.value,
           ),
       });

  final List<NoteMarkdownViewportSegment> visible;
  final List<NoteMarkdownViewportSegment> prefetched;
  final List<NoteMarkdownViewportSegment> pinned;
  final List<NoteMarkdownViewportSegment> candidates;
  final Map<String, Set<NoteMarkdownViewportPinReason>> pinReasons;
}

/// Immutable vertical index for top-level AST blocks.
///
/// The estimator is supplied by the caller because text scale, width, font,
/// renderer style and interactive widget state affect height. This class does
/// not invent a universal height or perform Flutter layout.
class NoteMarkdownViewportLayoutIndex {
  factory NoteMarkdownViewportLayoutIndex.fromDocument({
    required NoteMarkdownDocument document,
    required int revision,
    required double Function(NoteMarkdownNode node) estimateHeight,
    NoteMarkdownViewportLayoutIndex? previousIndex,
    String layoutKey = '',
  }) {
    final segments = <NoteMarkdownViewportSegment>[];
    for (var order = 0; order < document.blocks.length; order++) {
      final node = document.blocks[order];
      if (node.range.length == 0) continue;
      if (node.stableId.isEmpty) {
        throw ArgumentError('AST block at order $order has no stable ID.');
      }
      if (node.range.end > document.source.length) {
        throw ArgumentError('AST block range exceeds the document source.');
      }
      final estimate = estimateHeight(node);
      if (!estimate.isFinite || estimate <= 0) {
        throw ArgumentError.value(
          estimate,
          'estimateHeight',
          'Every rendered block must have a finite positive estimate.',
        );
      }
      final sourceSlice = document.source.substring(
        node.range.start,
        node.range.end,
      );
      final fingerprint = sha256.convert(utf8.encode(sourceSlice)).toString();
      final previous = previousIndex?.segmentById(node.stableId);
      final canReuseMeasurement =
          layoutKey.isNotEmpty &&
          previousIndex != null &&
          previousIndex.layoutKey == layoutKey &&
          previous != null &&
          previous.type == node.type &&
          previous.fingerprint == fingerprint;
      segments.add(
        NoteMarkdownViewportSegment(
          stableId: node.stableId,
          type: node.type,
          sourceRange: node.range,
          order: segments.length,
          revision: revision,
          fingerprint: fingerprint,
          estimatedHeight: estimate,
          actualHeight: canReuseMeasurement ? previous?.actualHeight : null,
          top: 0,
        ),
      );
    }
    return NoteMarkdownViewportLayoutIndex._(
      document.source.length,
      revision,
      layoutKey,
      segments,
    );
  }

  NoteMarkdownViewportLayoutIndex._(
    this.sourceLength,
    this.revision,
    this.layoutKey,
    List<NoteMarkdownViewportSegment> input,
  ) : segments = _reflowAndValidate(input) {
    _segmentsById = {for (final segment in segments) segment.stableId: segment};
  }

  final int sourceLength;
  final int revision;
  final String layoutKey;
  final List<NoteMarkdownViewportSegment> segments;
  late final Map<String, NoteMarkdownViewportSegment> _segmentsById;

  NoteMarkdownViewportSegment? segmentById(String stableId) =>
      _segmentsById[stableId];

  double get estimatedDocumentExtent =>
      segments.isEmpty ? 0 : segments.last.bottom;

  static List<NoteMarkdownViewportSegment> _reflowAndValidate(
    List<NoteMarkdownViewportSegment> input,
  ) {
    final sorted = List<NoteMarkdownViewportSegment>.of(input)
      ..sort((a, b) => a.order.compareTo(b.order));
    final ids = <String>{};
    var previousSourceEnd = 0;
    var top = 0.0;
    final output = <NoteMarkdownViewportSegment>[];
    for (var index = 0; index < sorted.length; index++) {
      final segment = sorted[index];
      if (segment.stableId.isEmpty || !ids.add(segment.stableId)) {
        throw ArgumentError(
          'Viewport segment IDs must be non-empty and unique.',
        );
      }
      if (segment.order != index) {
        throw ArgumentError(
          'Viewport segment order must be contiguous from zero.',
        );
      }
      if (segment.sourceRange.start < previousSourceEnd) {
        throw ArgumentError(
          'Top-level source ranges must be ordered and non-overlapping.',
        );
      }
      if (segment.sourceRange.end < segment.sourceRange.start ||
          !segment.estimatedHeight.isFinite ||
          segment.estimatedHeight <= 0 ||
          (segment.actualHeight != null &&
              (!segment.actualHeight!.isFinite ||
                  segment.actualHeight! <= 0))) {
        throw ArgumentError('Viewport segment range or height is invalid.');
      }
      final placed = NoteMarkdownViewportSegment(
        stableId: segment.stableId,
        type: segment.type,
        sourceRange: segment.sourceRange,
        order: segment.order,
        revision: segment.revision,
        fingerprint: segment.fingerprint,
        estimatedHeight: segment.estimatedHeight,
        actualHeight: segment.actualHeight,
        top: top,
      );
      output.add(placed);
      previousSourceEnd = segment.sourceRange.end;
      top += placed.height;
    }
    return List.unmodifiable(output);
  }

  /// Applies a measured height only to the exact document revision queried.
  /// A stale layout callback must be discarded by its caller.
  NoteMarkdownViewportLayoutIndex withMeasuredHeight({
    required String stableId,
    required int expectedRevision,
    required double height,
  }) {
    if (expectedRevision != revision) {
      throw StateError(
        'Cannot apply layout measurement from a stale revision.',
      );
    }
    if (!height.isFinite || height <= 0) {
      throw ArgumentError.value(
        height,
        'height',
        'Height must be finite and positive.',
      );
    }
    final old = segmentById(stableId);
    if (old == null) throw StateError('Unknown viewport segment: $stableId');
    final updated = List<NoteMarkdownViewportSegment>.of(segments);
    final index = old.order;
    updated[index] = NoteMarkdownViewportSegment(
      stableId: old.stableId,
      type: old.type,
      sourceRange: old.sourceRange,
      order: old.order,
      revision: old.revision,
      fingerprint: old.fingerprint,
      estimatedHeight: old.estimatedHeight,
      actualHeight: height,
      top: old.top,
    );
    return NoteMarkdownViewportLayoutIndex._(
      sourceLength,
      revision,
      layoutKey,
      updated,
    );
  }

  /// Maps a document UTF-16 offset to its containing source segment.
  /// At a shared boundary the downstream segment wins; EOF maps to the last.
  NoteMarkdownViewportSourceLocation? locateSourceOffset(int offset) {
    final safe = offset.clamp(0, sourceLength).toInt();
    if (segments.isEmpty) return null;

    // Find the first segment whose end is strictly after the requested offset.
    // At a shared boundary this chooses the downstream segment.
    var low = 0;
    var high = segments.length;
    while (low < high) {
      final middle = (low + high) >> 1;
      if (segments[middle].sourceRange.end <= safe) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }

    final next = low < segments.length ? segments[low] : null;
    if (next != null && next.sourceRange.contains(safe)) {
      return NoteMarkdownViewportSourceLocation(
        segment: next,
        sourceOffset: safe,
        offsetInSegment: safe - next.sourceRange.start,
      );
    }

    // AST ranges may omit blank separators or trailing whitespace. Anchor an
    // offset in a gap to its nearest source segment; ties go downstream.
    final previous = low > 0 ? segments[low - 1] : null;
    if (previous == null && next == null) return null;
    if (previous == null || next == null) {
      final only = previous ?? next!;
      final mapped = safe
          .clamp(only.sourceRange.start, only.sourceRange.end)
          .toInt();
      return NoteMarkdownViewportSourceLocation(
        segment: only,
        sourceOffset: mapped,
        offsetInSegment: mapped - only.sourceRange.start,
      );
    }
    final previousDistance = (safe - previous.sourceRange.end).abs().toDouble();
    final nextDistance = (next.sourceRange.start - safe).abs().toDouble();
    final nearest = nextDistance <= previousDistance ? next : previous;
    final mapped = safe
        .clamp(nearest.sourceRange.start, nearest.sourceRange.end)
        .toInt();
    return NoteMarkdownViewportSourceLocation(
      segment: nearest,
      sourceOffset: mapped,
      offsetInSegment: mapped - nearest.sourceRange.start,
    );
  }

  /// Maps a vertical coordinate to a segment and local Y offset. Character
  /// hit-testing remains the responsibility of that segment's laid-out child.
  NoteMarkdownViewportVerticalLocation? locateVerticalOffset(double offset) {
    if (!offset.isFinite || offset < 0 || segments.isEmpty) return null;
    var low = 0;
    var high = segments.length;
    while (low < high) {
      final middle = (low + high) >> 1;
      if (segments[middle].bottom <= offset) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    if (low >= segments.length || offset < segments[low].top) return null;
    final segment = segments[low];
    return NoteMarkdownViewportVerticalLocation(
      segment: segment,
      offsetWithinSegment: offset - segment.top,
    );
  }

  int _firstBottomAfter(double offset) {
    var low = 0;
    var high = segments.length;
    while (low < high) {
      final middle = (low + high) >> 1;
      if (segments[middle].bottom <= offset) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    return low;
  }

  int _firstSourceEndAfter(int offset) {
    var low = 0;
    var high = segments.length;
    while (low < high) {
      final middle = (low + high) >> 1;
      if (segments[middle].sourceRange.end <= offset) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    return low;
  }

  NoteMarkdownViewportQueryResult query({
    required double scrollOffset,
    required double viewportExtent,
    double prefetchMargin = 0,
    int? caretOffset,
    NoteMarkdownSourceRange? selectionRange,
    NoteMarkdownSourceRange? composingRange,
  }) {
    if (!scrollOffset.isFinite ||
        !viewportExtent.isFinite ||
        !prefetchMargin.isFinite ||
        scrollOffset < 0 ||
        viewportExtent <= 0 ||
        prefetchMargin < 0) {
      throw ArgumentError('Viewport geometry must be finite and non-negative.');
    }
    final viewportStart = scrollOffset;
    final viewportEnd = scrollOffset + viewportExtent;
    final expandedStart = (viewportStart - prefetchMargin).clamp(
      0.0,
      double.infinity,
    );
    final expandedEnd = viewportEnd + prefetchMargin;

    final visible = <NoteMarkdownViewportSegment>[];
    final prefetched = <NoteMarkdownViewportSegment>[];
    var candidateIndex = _firstBottomAfter(expandedStart);
    while (candidateIndex < segments.length &&
        segments[candidateIndex].top < expandedEnd) {
      final segment = segments[candidateIndex++];
      if (segment.top < viewportEnd && segment.bottom > viewportStart) {
        visible.add(segment);
      } else {
        prefetched.add(segment);
      }
    }

    final reasons = <String, Set<NoteMarkdownViewportPinReason>>{};
    void pin(
      NoteMarkdownViewportSegment segment,
      NoteMarkdownViewportPinReason reason,
    ) {
      (reasons[segment.stableId] ??= <NoteMarkdownViewportPinReason>{}).add(
        reason,
      );
    }

    if (caretOffset != null) {
      final location = locateSourceOffset(caretOffset);
      if (location != null) {
        pin(location.segment, NoteMarkdownViewportPinReason.caret);
      }
    }
    void pinRange(
      NoteMarkdownSourceRange range,
      NoteMarkdownViewportPinReason reason,
    ) {
      if (range.length <= 0) return;
      var index = _firstSourceEndAfter(range.start);
      while (index < segments.length &&
          segments[index].sourceRange.start < range.end) {
        final segment = segments[index++];
        if (segment.sourceRange.overlaps(range)) pin(segment, reason);
      }
    }

    if (selectionRange != null)
      pinRange(selectionRange, NoteMarkdownViewportPinReason.selection);
    if (composingRange != null)
      pinRange(composingRange, NoteMarkdownViewportPinReason.composing);
    final pinned = <NoteMarkdownViewportSegment>[
      for (final id in reasons.keys)
        if (_segmentsById[id] != null) _segmentsById[id]!,
    ]..sort((a, b) => a.order.compareTo(b.order));
    final candidatesById = <String, NoteMarkdownViewportSegment>{
      for (final segment in [...visible, ...prefetched, ...pinned])
        segment.stableId: segment,
    };
    final candidates = candidatesById.values.toList()
      ..sort((a, b) => a.order.compareTo(b.order));

    return NoteMarkdownViewportQueryResult(
      visible: visible,
      prefetched: prefetched,
      pinned: pinned,
      candidates: candidates,
      pinReasons: reasons,
    );
  }
}
