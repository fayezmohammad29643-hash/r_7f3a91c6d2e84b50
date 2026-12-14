import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'note_markdown_ast.dart';

/// Adds source-derived metadata to the parser AST without changing Markdown.
///
/// Parser ranges remain authoritative for semantic content. This pass records
/// syntax delimiters around those ranges and assigns deterministic,
/// document-local node identities. It never rewrites or normalizes source.
class NoteMarkdownAstMetadata {
  const NoteMarkdownAstMetadata._();

  static List<NoteMarkdownNode> annotate(
    String source,
    List<NoteMarkdownNode> nodes, {
    String? previousSource,
    List<NoteMarkdownNode> previousNodes = const [],
    NoteMarkdownSourceRange? previousEditRange,
    int? insertedLength,
  }) {
    final previousIds = _previousStableIds(
      source,
      previousSource,
      previousNodes,
      previousEditRange: previousEditRange,
      insertedLength: insertedLength,
    );
    final usedStableIds = <String>{...previousIds.values};
    return _annotateSiblings(
      source,
      nodes,
      parentStableId: '',
      parentRange: NoteMarkdownSourceRange(0, source.length),
      occupiedSyntaxRanges: const [],
      previousStableIds: previousIds,
      usedStableIds: usedStableIds,
    );
  }

  /// Carries identities only for nodes whose complete source span is outside
  /// the changed interval. When the editor supplies the transaction range,
  /// identical siblings are mapped without relying on occurrence order.
  static Map<String, String> _previousStableIds(
    String source,
    String? previousSource,
    List<NoteMarkdownNode> previousNodes, {
    NoteMarkdownSourceRange? previousEditRange,
    int? insertedLength,
  }) {
    if (previousSource == null || previousNodes.isEmpty) return const {};

    var prefix = 0;
    final sharedLength = source.length < previousSource.length
        ? source.length
        : previousSource.length;
    while (prefix < sharedLength &&
        source.codeUnitAt(prefix) == previousSource.codeUnitAt(prefix)) {
      prefix++;
    }

    var suffix = 0;
    while (suffix < previousSource.length - prefix &&
        suffix < source.length - prefix &&
        previousSource.codeUnitAt(previousSource.length - suffix - 1) ==
            source.codeUnitAt(source.length - suffix - 1)) {
      suffix++;
    }

    final hasValidEditRange =
        previousEditRange != null &&
        insertedLength != null &&
        previousEditRange.end <= previousSource.length &&
        insertedLength >= 0 &&
        previousSource.length - previousEditRange.length + insertedLength ==
            source.length;
    late final int oldEditStart;
    late final int oldEditEnd;
    late final int delta;
    if (hasValidEditRange) {
      oldEditStart = previousEditRange.start;
      oldEditEnd = previousEditRange.end;
      delta = insertedLength - previousEditRange.length;
    } else {
      oldEditStart = prefix;
      oldEditEnd = previousSource.length - suffix;
      delta = source.length - previousSource.length;
    }
    final matches = <String, String>{};

    void visit(List<NoteMarkdownNode> nodes) {
      for (final node in nodes) {
        final range = node.range;
        final NoteMarkdownSourceRange? mapped;
        if (range.end <= oldEditStart) {
          mapped = range;
        } else if (range.start >= oldEditEnd) {
          mapped = NoteMarkdownSourceRange(
            range.start + delta,
            range.end + delta,
          );
        } else {
          mapped = null;
        }
        if (mapped != null &&
            mapped.start >= 0 &&
            mapped.end <= source.length &&
            source.substring(mapped.start, mapped.end) ==
                (node.rawSource.isNotEmpty
                    ? node.rawSource
                    : previousSource.substring(range.start, range.end))) {
          final key = _identityKey(node.type, mapped, source);
          matches.putIfAbsent(key, () => node.stableId);
        }
        visit(node.children);
      }
    }

    visit(previousNodes);
    return matches;
  }

  static String _identityKey(
    NoteMarkdownNodeType type,
    NoteMarkdownSourceRange range,
    String source,
  ) =>
      type.name +
      '|' +
      range.start.toString() +
      '|' +
      range.end.toString() +
      '|' +
      _fingerprint(source.substring(range.start, range.end));

  static List<NoteMarkdownNode> _annotateSiblings(
    String source,
    List<NoteMarkdownNode> nodes, {
    required String parentStableId,
    required NoteMarkdownSourceRange parentRange,
    required List<NoteMarkdownSourceRange> occupiedSyntaxRanges,
    required Map<String, String> previousStableIds,
    required Set<String> usedStableIds,
  }) {
    final occurrences = <String, int>{};
    return [
      for (final node in nodes)
        _annotateNode(
          source,
          node,
          parentStableId: parentStableId,
          parentRange: parentRange,
          occupiedSyntaxRanges: occupiedSyntaxRanges,
          occurrences: occurrences,
          previousStableIds: previousStableIds,
          usedStableIds: usedStableIds,
        ),
    ];
  }

  static NoteMarkdownNode _annotateNode(
    String source,
    NoteMarkdownNode node, {
    required String parentStableId,
    required NoteMarkdownSourceRange parentRange,
    required List<NoteMarkdownSourceRange> occupiedSyntaxRanges,
    required Map<String, int> occurrences,
    required Map<String, String> previousStableIds,
    required Set<String> usedStableIds,
  }) {
    final range = _clampRange(node.range, source.length);
    final raw = node.rawSource.isNotEmpty
        ? node.rawSource
        : source.substring(range.start, range.end);
    final signature = node.type.name + '|' + _fingerprint(raw);
    final occurrence = occurrences.update(
      signature,
      (value) => value + 1,
      ifAbsent: () => 0,
    );
    final identityKey = _identityKey(node.type, range, source);
    final retainedId = previousStableIds[identityKey];
    var stableId =
        retainedId ??
        'md-' +
            _fingerprint(
              parentStableId + '|' + signature + '|' + occurrence.toString(),
            );
    if (retainedId == null && !usedStableIds.add(stableId)) {
      stableId =
          'md-' +
          _fingerprint(
            stableId +
                '|' +
                range.start.toString() +
                '|' +
                range.end.toString(),
          );
      var collision = 0;
      while (!usedStableIds.add(stableId)) {
        collision++;
        stableId = 'md-' + _fingerprint(stableId + '|' + collision.toString());
      }
    }

    final syntaxRanges = <NoteMarkdownSourceRange>[
      ...node.syntaxRanges,
      ..._syntaxRangesFor(
        source,
        node,
        range: range,
        parentRange: _clampRange(parentRange, source.length),
        occupiedSyntaxRanges: occupiedSyntaxRanges,
      ),
      if (node.anchorRange != null)
        _clampRange(node.anchorRange!, source.length),
    ];
    syntaxRanges.sort((a, b) {
      final byStart = a.start.compareTo(b.start);
      return byStart != 0 ? byStart : a.end.compareTo(b.end);
    });

    final uniqueRanges = <NoteMarkdownSourceRange>[];
    for (final item in syntaxRanges) {
      if (item.length == 0) continue;
      if (uniqueRanges.isEmpty || uniqueRanges.last != item) {
        uniqueRanges.add(item);
      }
    }

    final childParentRange = _expandRange(range, uniqueRanges);
    final children = _annotateSiblings(
      source,
      node.children,
      parentStableId: stableId,
      parentRange: childParentRange,
      occupiedSyntaxRanges: [...occupiedSyntaxRanges, ...uniqueRanges],
      previousStableIds: previousStableIds,
      usedStableIds: usedStableIds,
    );

    return node.copyWith(
      stableId: stableId,
      parentStableId: parentStableId,
      syntaxRanges: uniqueRanges,
      children: children,
    );
  }

  static List<NoteMarkdownSourceRange> _syntaxRangesFor(
    String source,
    NoteMarkdownNode node, {
    required NoteMarkdownSourceRange range,
    required NoteMarkdownSourceRange parentRange,
    required List<NoteMarkdownSourceRange> occupiedSyntaxRanges,
  }) {
    final result = <NoteMarkdownSourceRange>[];

    void add(int start, int end) {
      final safeStart = start.clamp(0, source.length).toInt();
      final safeEnd = end.clamp(safeStart, source.length).toInt();
      if (safeEnd > safeStart) {
        result.add(NoteMarkdownSourceRange(safeStart, safeEnd));
      }
    }

    void addDelimitedRuns(
      Set<int> allowedCodeUnits, {
      required int markerCount,
    }) {
      _addNestedDelimitedRuns(
        source,
        range,
        parentRange,
        allowedCodeUnits,
        markerCount,
        occupiedSyntaxRanges,
        add,
      );
    }

    switch (node.type) {
      case NoteMarkdownNodeType.strong:
        addDelimitedRuns({42, 95}, markerCount: 2);
        break;
      case NoteMarkdownNodeType.emphasis:
        addDelimitedRuns({42, 95}, markerCount: 1);
        break;
      case NoteMarkdownNodeType.strikethrough:
        addDelimitedRuns({126}, markerCount: 2);
        break;
      case NoteMarkdownNodeType.subscript:
        if (node.rawSource.startsWith('~') &&
            node.rawSource.endsWith('~') &&
            node.rawSource.length >= 2) {
          add(range.start, range.start + 1);
          add(range.end - 1, range.end);
        } else if (range.length > 0 &&
            range.start > parentRange.start &&
            range.end < parentRange.end &&
            source.codeUnitAt(range.start - 1) == 126 &&
            source.codeUnitAt(range.end) == 126 &&
            !_isEscaped(source, range.start - 1)) {
          add(range.start - 1, range.start);
          add(range.end, range.end + 1);
        } else {
          _addHtmlInlineSyntax(source, range, parentRange, 'sub', add);
        }
        break;
      case NoteMarkdownNodeType.superscript:
        if (node.rawSource.startsWith('^') &&
            node.rawSource.endsWith('^') &&
            node.rawSource.length >= 2) {
          add(range.start, range.start + 1);
          add(range.end - 1, range.end);
        } else if (range.length > 0 &&
            range.start > parentRange.start &&
            range.end < parentRange.end &&
            range.start > 0 &&
            range.end < source.length &&
            source.codeUnitAt(range.start - 1) == 94 &&
            source.codeUnitAt(range.end) == 94 &&
            !_isEscaped(source, range.start - 1) &&
            !_isEscaped(source, range.end)) {
          add(range.start - 1, range.start);
          add(range.end, range.end + 1);
        } else {
          _addHtmlInlineSyntax(source, range, parentRange, 'sup', add);
        }
        break;
      case NoteMarkdownNodeType.underline:
        _addHtmlInlineSyntax(source, range, parentRange, 'u', add);
        break;
      case NoteMarkdownNodeType.inlineCode:
        _addBacktickDelimiters(source, range, parentRange, add);
        break;
      case NoteMarkdownNodeType.link:
      case NoteMarkdownNodeType.image:
        _addLinkSyntax(source, node, range, parentRange, add);
        break;
      case NoteMarkdownNodeType.heading:
        _addHeadingSyntax(source, range, add);
        break;
      case NoteMarkdownNodeType.blockquote:
      case NoteMarkdownNodeType.callout:
        _addLinePrefixSyntax(source, range, RegExp(r'^[ \t]{0,3}>[ \t]?'), add);
        break;
      case NoteMarkdownNodeType.listItem:
        _addLinePrefixSyntax(
          source,
          range,
          RegExp(r'^[ \t]*(?:[-+*]|[0-9]{1,9}[.)])[ \t]+'),
          add,
        );
        _addListItemPrefixBeforeRange(source, range, parentRange, add);
        _addLinePrefixSyntax(
          source,
          range,
          RegExp(r'^[ \t]*\[[ xX]\][ \t]+'),
          add,
        );
        break;
      case NoteMarkdownNodeType.codeBlock:
        _addCodeFenceSyntax(source, range, add);
        break;
      case NoteMarkdownNodeType.table:
        _addTableSyntax(source, range, add);
        _addHtmlTableTags(source, range, add);
        break;
      case NoteMarkdownNodeType.tableRow:
        if (node.rawSource.trimLeft().toLowerCase().startsWith('<tr')) {
          _addHtmlTableTags(source, range, add);
        } else {
          _addPipes(source, range, add);
        }
        break;
      case NoteMarkdownNodeType.tableCell:
        _addHtmlTableTags(source, range, add);
        break;
      case NoteMarkdownNodeType.highlight:
        if (range.length >= 4 &&
            source.startsWith('==', range.start) &&
            source.startsWith('==', range.end - 2)) {
          add(range.start, range.start + 2);
          add(range.end - 2, range.end);
        }
        break;
      case NoteMarkdownNodeType.inlineMath:
        if (range.length >= 2 &&
            source.startsWith(r'$', range.start) &&
            source.startsWith(r'$', range.end - 1)) {
          add(range.start, range.start + 1);
          add(range.end - 1, range.end);
        }
        break;
      case NoteMarkdownNodeType.inlineFootnote:
        if (source.startsWith('^[', range.start) &&
            source.startsWith(']', range.end - 1)) {
          add(range.start, range.start + 2);
          add(range.end - 1, range.end);
        }
        break;
      case NoteMarkdownNodeType.footnoteReference:
        if (source.startsWith('[^', range.start) &&
            source.startsWith(']', range.end - 1)) {
          add(range.start, range.start + 2);
          add(range.end - 1, range.end);
        }
        break;
      case NoteMarkdownNodeType.wikiLink:
        _addWikiLinkSyntax(source, node, range, add);
        break;
      case NoteMarkdownNodeType.comment:
        add(range.start, range.end);
        break;
      case NoteMarkdownNodeType.toggle:
        _addHtmlTagSyntax(source, range, add);
        break;
      case NoteMarkdownNodeType.footnoteDefinition:
        _addFootnoteDefinitionSyntax(source, range, add);
        break;
      default:
        break;
    }

    return result;
  }

  static List<int> _availableDelimiterPositions(
    String source, {
    required int cursor,
    required int boundary,
    required int step,
    required Set<int> allowedCodeUnits,
    required List<NoteMarkdownSourceRange> occupiedSyntaxRanges,
  }) {
    final positions = <int>[];
    for (
      var offset = cursor;
      step < 0 ? offset >= boundary : offset < boundary;
      offset += step
    ) {
      final occupied = occupiedSyntaxRanges.any(
        (range) => range.contains(offset),
      );
      if (occupied) continue;

      final codeUnit = source.codeUnitAt(offset);
      if (!allowedCodeUnits.contains(codeUnit) || _isEscaped(source, offset)) {
        break;
      }
      positions.add(offset);
    }
    return positions;
  }

  static void _addNestedDelimitedRuns(
    String source,
    NoteMarkdownSourceRange range,
    NoteMarkdownSourceRange parentRange,
    Set<int> allowedCodeUnits,
    int markerCount,
    List<NoteMarkdownSourceRange> occupiedSyntaxRanges,
    void Function(int start, int end) add,
  ) {
    if (range.start <= parentRange.start || range.end >= parentRange.end) {
      return;
    }

    final opening = _availableDelimiterPositions(
      source,
      cursor: range.start - 1,
      boundary: parentRange.start,
      step: -1,
      allowedCodeUnits: allowedCodeUnits,
      occupiedSyntaxRanges: occupiedSyntaxRanges,
    );
    final closing = _availableDelimiterPositions(
      source,
      cursor: range.end,
      boundary: parentRange.end,
      step: 1,
      allowedCodeUnits: allowedCodeUnits,
      occupiedSyntaxRanges: occupiedSyntaxRanges,
    );
    if (opening.isEmpty || closing.isEmpty) return;

    final candidates = allowedCodeUnits
        .where((codeUnit) {
          final openingCount = opening
              .where((offset) => source.codeUnitAt(offset) == codeUnit)
              .length;
          final closingCount = closing
              .where((offset) => source.codeUnitAt(offset) == codeUnit)
              .length;
          return openingCount >= markerCount && closingCount >= markerCount;
        })
        .toList(growable: false);
    if (candidates.isEmpty) return;

    int farthestPairDistance(int codeUnit, List<int> offsets) {
      final matches = offsets
          .where((offset) => source.codeUnitAt(offset) == codeUnit)
          .toList(growable: false);
      final selected = matches.skip(matches.length - markerCount);
      return selected.fold<int>(
        0,
        (distance, offset) => distance + (offset - range.start).abs(),
      );
    }

    var selectedCodeUnit = candidates.first;
    var bestDistance = -1;
    for (final candidate in candidates) {
      final distance =
          farthestPairDistance(candidate, opening) +
          farthestPairDistance(candidate, closing);
      if (distance > bestDistance) {
        selectedCodeUnit = candidate;
        bestDistance = distance;
      }
    }

    final openMatches = opening
        .where((offset) => source.codeUnitAt(offset) == selectedCodeUnit)
        .toList(growable: false);
    final closeMatches = closing
        .where((offset) => source.codeUnitAt(offset) == selectedCodeUnit)
        .toList(growable: false);
    if (openMatches.length < markerCount || closeMatches.length < markerCount) {
      return;
    }

    // The scans are nearest-to-farthest. A parent claims the outermost
    // delimiters; descendants receive the unclaimed delimiters closer to
    // their content through occupiedSyntaxRanges.
    final selectedOpen = openMatches.skip(openMatches.length - markerCount);
    final selectedClose = closeMatches.skip(closeMatches.length - markerCount);
    final openOffsets = selectedOpen.toList(growable: false);
    final closeOffsets = selectedClose.toList(growable: false);
    final openStart = openOffsets.reduce((a, b) => a < b ? a : b);
    final openEnd = openOffsets.reduce((a, b) => a > b ? a : b) + 1;
    final closeStart = closeOffsets.reduce((a, b) => a < b ? a : b);
    final closeEnd = closeOffsets.reduce((a, b) => a > b ? a : b) + 1;

    // A marker pair must be contiguous. If another delimiter separates the
    // selected code units, the node is not assigned an approximate span.
    if (openEnd - openStart != markerCount ||
        closeEnd - closeStart != markerCount) {
      return;
    }
    add(openStart, openEnd);
    add(closeStart, closeEnd);
  }

  static NoteMarkdownSourceRange _expandRange(
    NoteMarkdownSourceRange range,
    List<NoteMarkdownSourceRange> syntaxRanges,
  ) {
    var start = range.start;
    var end = range.end;
    for (final syntax in syntaxRanges) {
      if (syntax.start < start) start = syntax.start;
      if (syntax.end > end) end = syntax.end;
    }
    return NoteMarkdownSourceRange(start, end);
  }

  static void _addHtmlInlineSyntax(
    String source,
    NoteMarkdownSourceRange range,
    NoteMarkdownSourceRange parentRange,
    String tag,
    void Function(int start, int end) add,
  ) {
    final openingPattern = RegExp(
      r'<\s*' + RegExp.escape(tag) + r'(?:\s[^<>]*?)?\s*>',
      caseSensitive: false,
    );
    final closingPattern = RegExp(
      r'</\s*' + RegExp.escape(tag) + r'\s*>',
      caseSensitive: false,
    );
    final raw = source.substring(range.start, range.end);
    final fullOpening = openingPattern.matchAsPrefix(raw);
    if (fullOpening != null) {
      final closingTail = raw.substring(fullOpening.end);
      final fullClosing = closingPattern.firstMatch(closingTail);
      if (fullClosing != null &&
          closingTail.substring(fullClosing.end).trim().isEmpty) {
        add(range.start, range.start + fullOpening.end);
        add(
          range.start + fullOpening.end + fullClosing.start,
          range.start + fullOpening.end + fullClosing.end,
        );
        return;
      }
    }

    final safeParent = _clampRange(parentRange, source.length);
    if (safeParent.start <= range.start && safeParent.end >= range.end) {
      final before = source.substring(safeParent.start, range.start);
      final after = source.substring(range.end, safeParent.end);
      final openingMatches = openingPattern.allMatches(before).toList();
      final closingMatch = closingPattern.firstMatch(after);
      if (openingMatches.isNotEmpty && closingMatch != null) {
        final opening = openingMatches.last;
        add(safeParent.start + opening.start, safeParent.start + opening.end);
        add(range.end + closingMatch.start, range.end + closingMatch.end);
        return;
      }
    }

    // Some Markdown parser nodes expose only the text content range, while
    // their parent mapper range may also omit inline HTML tokens. In that
    // case, accept only a directly adjacent opening/closing pair on the same
    // source line. This is deliberately exact: uncertain markers stay visible.
    final lineStart = range.start == 0
        ? 0
        : source.lastIndexOf('\\n', range.start - 1) + 1;
    final newline = source.indexOf('\\n', range.end);
    final lineEnd = newline < 0 ? source.length : newline;
    if (lineStart > range.start || lineEnd < range.end) return;

    final before = source.substring(lineStart, range.start);
    final after = source.substring(range.end, lineEnd);
    final adjacentOpenings = openingPattern
        .allMatches(before)
        .where((match) => match.end == before.length)
        .toList(growable: false);
    final adjacentClosing = closingPattern.matchAsPrefix(after);
    if (adjacentOpenings.length != 1 || adjacentClosing == null) return;

    final opening = adjacentOpenings.single;
    add(lineStart + opening.start, lineStart + opening.end);
    add(range.end, range.end + adjacentClosing.end);
  }

  static void _addLinkSyntax(
    String source,
    NoteMarkdownNode node,
    NoteMarkdownSourceRange range,
    NoteMarkdownSourceRange parentRange,
    void Function(int start, int end) add,
  ) {
    final destinationStart = int.tryParse(
      node.attributes['referenceRangeStart'] ?? '',
    );
    final destinationEnd = int.tryParse(
      node.attributes['referenceRangeEnd'] ?? '',
    );
    if (destinationStart == null ||
        destinationEnd == null ||
        destinationStart < 0 ||
        destinationEnd < destinationStart ||
        destinationEnd > source.length) {
      return;
    }

    final imagePrefix = node.type == NoteMarkdownNodeType.image;
    var openBracket = range.start - 1;
    while (openBracket >= parentRange.start &&
        _isInlineDelimiter(source.codeUnitAt(openBracket))) {
      openBracket--;
    }
    if (openBracket >= parentRange.start &&
        source.codeUnitAt(openBracket) == 91) {
      final openStart =
          imagePrefix &&
              openBracket > parentRange.start &&
              source.codeUnitAt(openBracket - 1) == 33
          ? openBracket - 1
          : openBracket;
      add(openStart, openBracket + 1);
    }

    final closeStart = destinationStart - 2;
    if (closeStart < parentRange.start ||
        closeStart < range.end ||
        !source.startsWith('](', closeStart)) {
      return;
    }
    final closeParen =
        destinationEnd < source.length &&
            source.codeUnitAt(destinationEnd) == 41
        ? destinationEnd + 1
        : destinationEnd;
    if (closeParen > closeStart) add(closeStart, closeParen);
  }

  static void _addHeadingSyntax(
    String source,
    NoteMarkdownSourceRange range,
    void Function(int start, int end) add,
  ) {
    final raw = source.substring(range.start, range.end);
    final prefix = RegExp(r'^[ \t]{0,3}#{1,6}(?:[ \t]+|$)').firstMatch(raw);
    if (prefix != null) add(range.start, range.start + prefix.end);
    final suffix = RegExp(r'[ \t]+#+[ \t]*$').firstMatch(raw);
    if (suffix != null && suffix.start > (prefix?.end ?? 0)) {
      add(range.start + suffix.start, range.end);
    }
  }

  static void _addLinePrefixSyntax(
    String source,
    NoteMarkdownSourceRange range,
    RegExp expression,
    void Function(int start, int end) add,
  ) {
    var cursor = range.start;
    while (cursor < range.end) {
      final newline = source.indexOf('\n', cursor);
      final lineEnd = newline < 0 || newline > range.end ? range.end : newline;
      final line = source.substring(cursor, lineEnd);
      final match = expression.firstMatch(line);
      if (match != null && match.end > 0) {
        add(cursor + match.start, cursor + match.end);
      }
      if (newline < 0 || newline >= range.end) break;
      cursor = newline + 1;
    }
  }

  /// Some source-span parser versions begin a list item's range at its
  /// content, excluding the list marker that precedes it on the same line.
  /// Recover only that exact adjacent prefix, bounded by the matched parent
  /// list. This keeps syntax ranges source-derived and avoids searching for
  /// a marker elsewhere in the document.
  static void _addListItemPrefixBeforeRange(
    String source,
    NoteMarkdownSourceRange range,
    NoteMarkdownSourceRange parentRange,
    void Function(int start, int end) add,
  ) {
    if (range.start <= 0 || range.start > parentRange.end) return;
    final lineStart = source.lastIndexOf('\n', range.start - 1) + 1;
    if (lineStart < parentRange.start) return;

    final prefix = source.substring(lineStart, range.start);
    final marker = RegExp(
      r'^[ \t]*(?:[-+*]|[0-9]{1,9}[.)])[ \t]+,
    ).firstMatch(prefix);
    if (marker != null) {
      add(lineStart + marker.start, lineStart + marker.end);
    }
  }

  static void _addCodeFenceSyntax(
    String source,
    NoteMarkdownSourceRange range,
    void Function(int start, int end) add,
  ) {
    final raw = source.substring(range.start, range.end);
    final lines = raw.split('\n');
    if (lines.isEmpty) return;
    final tick = String.fromCharCode(96);
    final openingPattern = RegExp(
      r'^[ \t]{0,3}(' + RegExp.escape(tick) + r'{3,}|~{3,})[^\r\n]*$',
    );
    final opening = openingPattern.firstMatch(lines.first);
    if (opening == null) return;
    add(range.start, range.start + lines.first.length);
    final fence = opening.group(1)!;
    if (lines.length < 2) return;
    final closingPattern = RegExp(
      r'^[ \t]{0,3}' +
          RegExp.escape(fence[0]) +
          '{' +
          fence.length.toString() +
          r',}[ \t]*$',
    );
    for (var index = lines.length - 1; index > 0; index--) {
      if (closingPattern.hasMatch(lines[index])) {
        final offset = _lineStartOffset(raw, index);
        add(range.start + offset, range.start + offset + lines[index].length);
        break;
      }
    }
  }

  static void _addTableSyntax(
    String source,
    NoteMarkdownSourceRange range,
    void Function(int start, int end) add,
  ) {
    final raw = source.substring(range.start, range.end);
    final lines = raw.split('\n');
    if (lines.length < 2) return;
    for (var index = 0; index < lines.length; index++) {
      final line = lines[index];
      final lineOffset = _lineStartOffset(raw, index);
      if (index == 1 || RegExp(r'^[ \t|:-]+$').hasMatch(line)) {
        add(range.start + lineOffset, range.start + lineOffset + line.length);
      } else {
        _addTablePipeSeparators(
          source,
          range.start + lineOffset,
          range.start + lineOffset + line.length,
          add,
          lineStart: range.start + lineOffset,
        );
      }
    }
  }

  static void _addPipes(
    String source,
    NoteMarkdownSourceRange range,
    void Function(int start, int end) add,
  ) {
    _addTablePipeSeparators(source, range.start, range.end, add);
  }

  static void _addTablePipeSeparators(
    String source,
    int start,
    int end,
    void Function(int start, int end) add, {
    int? lineStart,
  }) {
    final scanStart =
        lineStart ?? (start == 0 ? 0 : source.lastIndexOf('\n', start - 1) + 1);
    for (var index = start; index < end; index++) {
      if (source.codeUnitAt(index) != 124 ||
          _isEscaped(source, index) ||
          _isInsideInlineCode(source, scanStart, index)) {
        continue;
      }
      add(index, index + 1);
    }
  }

  static bool _isInsideInlineCode(String source, int start, int end) {
    var delimiterLength = 0;
    var index = start;
    while (index < end) {
      if (source.codeUnitAt(index) != 96 || _isEscaped(source, index)) {
        index++;
        continue;
      }

      var runEnd = index + 1;
      while (runEnd < end && source.codeUnitAt(runEnd) == 96) {
        runEnd++;
      }
      final runLength = runEnd - index;
      if (delimiterLength == 0) {
        delimiterLength = runLength;
      } else if (runLength >= delimiterLength) {
        delimiterLength = 0;
      }
      index = runEnd;
    }
    return delimiterLength > 0;
  }

  static void _addWikiLinkSyntax(
    String source,
    NoteMarkdownNode node,
    NoteMarkdownSourceRange range,
    void Function(int start, int end) add,
  ) {
    final raw = source.substring(range.start, range.end);
    if (!raw.startsWith('[[') || !raw.endsWith(']]')) return;
    add(range.start, range.start + 2);
    add(range.end - 2, range.end);
    final separator = raw.indexOf('|', 2);
    if (separator >= 0 && node.label.isNotEmpty) {
      add(range.start + 2, range.start + separator + 1);
    }
  }

  static void _addHtmlTagSyntax(
    String source,
    NoteMarkdownSourceRange range,
    void Function(int start, int end) add,
  ) {
    final raw = source.substring(range.start, range.end);
    final expression = RegExp(
      r'</?(?:details|summary)\b[^>]*>',
      caseSensitive: false,
    );
    for (final match in expression.allMatches(raw)) {
      add(range.start + match.start, range.start + match.end);
    }
  }

  static void _addBacktickDelimiters(
    String source,
    NoteMarkdownSourceRange range,
    NoteMarkdownSourceRange parentRange,
    void Function(int start, int end) add,
  ) {
    if (range.start <= parentRange.start || range.end >= parentRange.end) {
      return;
    }
    var openStart = range.start;
    while (openStart > parentRange.start &&
        source.codeUnitAt(openStart - 1) == 96) {
      openStart--;
    }
    var closeEnd = range.end;
    while (closeEnd < parentRange.end && source.codeUnitAt(closeEnd) == 96) {
      closeEnd++;
    }
    if (openStart < range.start && closeEnd > range.end) {
      add(openStart, range.start);
      add(range.end, closeEnd);
    }
  }

  static NoteMarkdownSourceRange _clampRange(
    NoteMarkdownSourceRange range,
    int sourceLength,
  ) {
    final start = range.start.clamp(0, sourceLength).toInt();
    final end = range.end.clamp(start, sourceLength).toInt();
    return NoteMarkdownSourceRange(start, end);
  }

  static int _lineStartOffset(String raw, int lineIndex) {
    var offset = 0;
    for (var index = 0; index < lineIndex; index++) {
      final newline = raw.indexOf('\n', offset);
      if (newline < 0) return raw.length;
      offset = newline + 1;
    }
    return offset;
  }

  static bool _isInlineDelimiter(int codeUnit) =>
      const {42, 95, 126, 96, 61, 94}.contains(codeUnit);

  static void _addFootnoteDefinitionSyntax(
    String source,
    NoteMarkdownSourceRange range,
    void Function(int start, int end) add,
  ) {
    final raw = source.substring(range.start, range.end);
    final prefix = RegExp(r'^[ \t]*\[\^[^\]]+\]:[ \t]*').firstMatch(raw);
    if (prefix != null) {
      add(range.start + prefix.start, range.start + prefix.end);
    }
  }

  static void _addHtmlTableTags(
    String source,
    NoteMarkdownSourceRange range,
    void Function(int start, int end) add,
  ) {
    final raw = source.substring(range.start, range.end);
    final expression = RegExp(
      r'</?\s*(?:table|thead|tbody|tr|th|td)\b[^>]*>',
      caseSensitive: false,
    );
    for (final match in expression.allMatches(raw)) {
      add(range.start + match.start, range.start + match.end);
    }
  }

  static bool _isEscaped(String source, int offset) {
    var slashes = 0;
    for (
      var index = offset - 1;
      index >= 0 && source.codeUnitAt(index) == 92;
      index--
    ) {
      slashes++;
    }
    return slashes.isOdd;
  }

  static String _fingerprint(String value) =>
      sha256.convert(utf8.encode(value)).toString();
}
,
    ).firstMatch(prefix);
    if (marker != null) add(lineStart + marker.start, lineStart + marker.end);
  }

  static void _addCodeFenceSyntax(
    String source,
    NoteMarkdownSourceRange range,
    void Function(int start, int end) add,
  ) {
    final raw = source.substring(range.start, range.end);
    final lines = raw.split('\n');
    if (lines.isEmpty) return;
    final tick = String.fromCharCode(96);
    final openingPattern = RegExp(
      r'^[ \t]{0,3}(' + RegExp.escape(tick) + r'{3,}|~{3,})[^\r\n]*$',
    );
    final opening = openingPattern.firstMatch(lines.first);
    if (opening == null) return;
    add(range.start, range.start + lines.first.length);
    final fence = opening.group(1)!;
    if (lines.length < 2) return;
    final closingPattern = RegExp(
      r'^[ \t]{0,3}' +
          RegExp.escape(fence[0]) +
          '{' +
          fence.length.toString() +
          r',}[ \t]*$',
    );
    for (var index = lines.length - 1; index > 0; index--) {
      if (closingPattern.hasMatch(lines[index])) {
        final offset = _lineStartOffset(raw, index);
        add(range.start + offset, range.start + offset + lines[index].length);
        break;
      }
    }
  }

  static void _addTableSyntax(
    String source,
    NoteMarkdownSourceRange range,
    void Function(int start, int end) add,
  ) {
    final raw = source.substring(range.start, range.end);
    final lines = raw.split('\n');
    if (lines.length < 2) return;
    for (var index = 0; index < lines.length; index++) {
      final line = lines[index];
      final lineOffset = _lineStartOffset(raw, index);
      if (index == 1 || RegExp(r'^[ \t|:-]+$').hasMatch(line)) {
        add(range.start + lineOffset, range.start + lineOffset + line.length);
      } else {
        _addTablePipeSeparators(
          source,
          range.start + lineOffset,
          range.start + lineOffset + line.length,
          add,
          lineStart: range.start + lineOffset,
        );
      }
    }
  }

  static void _addPipes(
    String source,
    NoteMarkdownSourceRange range,
    void Function(int start, int end) add,
  ) {
    _addTablePipeSeparators(source, range.start, range.end, add);
  }

  static void _addTablePipeSeparators(
    String source,
    int start,
    int end,
    void Function(int start, int end) add, {
    int? lineStart,
  }) {
    final scanStart =
        lineStart ?? (start == 0 ? 0 : source.lastIndexOf('\n', start - 1) + 1);
    for (var index = start; index < end; index++) {
      if (source.codeUnitAt(index) != 124 ||
          _isEscaped(source, index) ||
          _isInsideInlineCode(source, scanStart, index)) {
        continue;
      }
      add(index, index + 1);
    }
  }

  static bool _isInsideInlineCode(String source, int start, int end) {
    var delimiterLength = 0;
    var index = start;
    while (index < end) {
      if (source.codeUnitAt(index) != 96 || _isEscaped(source, index)) {
        index++;
        continue;
      }

      var runEnd = index + 1;
      while (runEnd < end && source.codeUnitAt(runEnd) == 96) {
        runEnd++;
      }
      final runLength = runEnd - index;
      if (delimiterLength == 0) {
        delimiterLength = runLength;
      } else if (runLength >= delimiterLength) {
        delimiterLength = 0;
      }
      index = runEnd;
    }
    return delimiterLength > 0;
  }

  static void _addWikiLinkSyntax(
    String source,
    NoteMarkdownNode node,
    NoteMarkdownSourceRange range,
    void Function(int start, int end) add,
  ) {
    final raw = source.substring(range.start, range.end);
    if (!raw.startsWith('[[') || !raw.endsWith(']]')) return;
    add(range.start, range.start + 2);
    add(range.end - 2, range.end);
    final separator = raw.indexOf('|', 2);
    if (separator >= 0 && node.label.isNotEmpty) {
      add(range.start + 2, range.start + separator + 1);
    }
  }

  static void _addHtmlTagSyntax(
    String source,
    NoteMarkdownSourceRange range,
    void Function(int start, int end) add,
  ) {
    final raw = source.substring(range.start, range.end);
    final expression = RegExp(
      r'</?(?:details|summary)\b[^>]*>',
      caseSensitive: false,
    );
    for (final match in expression.allMatches(raw)) {
      add(range.start + match.start, range.start + match.end);
    }
  }

  static void _addBacktickDelimiters(
    String source,
    NoteMarkdownSourceRange range,
    NoteMarkdownSourceRange parentRange,
    void Function(int start, int end) add,
  ) {
    if (range.start <= parentRange.start || range.end >= parentRange.end) {
      return;
    }
    var openStart = range.start;
    while (openStart > parentRange.start &&
        source.codeUnitAt(openStart - 1) == 96) {
      openStart--;
    }
    var closeEnd = range.end;
    while (closeEnd < parentRange.end && source.codeUnitAt(closeEnd) == 96) {
      closeEnd++;
    }
    if (openStart < range.start && closeEnd > range.end) {
      add(openStart, range.start);
      add(range.end, closeEnd);
    }
  }

  static NoteMarkdownSourceRange _clampRange(
    NoteMarkdownSourceRange range,
    int sourceLength,
  ) {
    final start = range.start.clamp(0, sourceLength).toInt();
    final end = range.end.clamp(start, sourceLength).toInt();
    return NoteMarkdownSourceRange(start, end);
  }

  static int _lineStartOffset(String raw, int lineIndex) {
    var offset = 0;
    for (var index = 0; index < lineIndex; index++) {
      final newline = raw.indexOf('\n', offset);
      if (newline < 0) return raw.length;
      offset = newline + 1;
    }
    return offset;
  }

  static bool _isInlineDelimiter(int codeUnit) =>
      const {42, 95, 126, 96, 61, 94}.contains(codeUnit);

  static void _addFootnoteDefinitionSyntax(
    String source,
    NoteMarkdownSourceRange range,
    void Function(int start, int end) add,
  ) {
    final raw = source.substring(range.start, range.end);
    final prefix = RegExp(r'^[ \t]*\[\^[^\]]+\]:[ \t]*').firstMatch(raw);
    if (prefix != null) {
      add(range.start + prefix.start, range.start + prefix.end);
    }
  }

  static void _addHtmlTableTags(
    String source,
    NoteMarkdownSourceRange range,
    void Function(int start, int end) add,
  ) {
    final raw = source.substring(range.start, range.end);
    final expression = RegExp(
      r'</?\s*(?:table|thead|tbody|tr|th|td)\b[^>]*>',
      caseSensitive: false,
    );
    for (final match in expression.allMatches(raw)) {
      add(range.start + match.start, range.start + match.end);
    }
  }

  static bool _isEscaped(String source, int offset) {
    var slashes = 0;
    for (
      var index = offset - 1;
      index >= 0 && source.codeUnitAt(index) == 92;
      index--
    ) {
      slashes++;
    }
    return slashes.isOdd;
  }

  static String _fingerprint(String value) =>
      sha256.convert(utf8.encode(value)).toString();
}
,
    ).firstMatch(prefix);
    if (marker != null) {
      add(lineStart + marker.start, lineStart + marker.end);
    }
  }

  static void _addCodeFenceSyntax(
    String source,
    NoteMarkdownSourceRange range,
    void Function(int start, int end) add,
  ) {
    final raw = source.substring(range.start, range.end);
    final lines = raw.split('\n');
    if (lines.isEmpty) return;
    final tick = String.fromCharCode(96);
    final openingPattern = RegExp(
      r'^[ \t]{0,3}(' + RegExp.escape(tick) + r'{3,}|~{3,})[^\r\n]*$',
    );
    final opening = openingPattern.firstMatch(lines.first);
    if (opening == null) return;
    add(range.start, range.start + lines.first.length);
    final fence = opening.group(1)!;
    if (lines.length < 2) return;
    final closingPattern = RegExp(
      r'^[ \t]{0,3}' +
          RegExp.escape(fence[0]) +
          '{' +
          fence.length.toString() +
          r',}[ \t]*$',
    );
    for (var index = lines.length - 1; index > 0; index--) {
      if (closingPattern.hasMatch(lines[index])) {
        final offset = _lineStartOffset(raw, index);
        add(range.start + offset, range.start + offset + lines[index].length);
        break;
      }
    }
  }

  static void _addTableSyntax(
    String source,
    NoteMarkdownSourceRange range,
    void Function(int start, int end) add,
  ) {
    final raw = source.substring(range.start, range.end);
    final lines = raw.split('\n');
    if (lines.length < 2) return;
    for (var index = 0; index < lines.length; index++) {
      final line = lines[index];
      final lineOffset = _lineStartOffset(raw, index);
      if (index == 1 || RegExp(r'^[ \t|:-]+$').hasMatch(line)) {
        add(range.start + lineOffset, range.start + lineOffset + line.length);
      } else {
        _addTablePipeSeparators(
          source,
          range.start + lineOffset,
          range.start + lineOffset + line.length,
          add,
          lineStart: range.start + lineOffset,
        );
      }
    }
  }

  static void _addPipes(
    String source,
    NoteMarkdownSourceRange range,
    void Function(int start, int end) add,
  ) {
    _addTablePipeSeparators(source, range.start, range.end, add);
  }

  static void _addTablePipeSeparators(
    String source,
    int start,
    int end,
    void Function(int start, int end) add, {
    int? lineStart,
  }) {
    final scanStart =
        lineStart ?? (start == 0 ? 0 : source.lastIndexOf('\n', start - 1) + 1);
    for (var index = start; index < end; index++) {
      if (source.codeUnitAt(index) != 124 ||
          _isEscaped(source, index) ||
          _isInsideInlineCode(source, scanStart, index)) {
        continue;
      }
      add(index, index + 1);
    }
  }

  static bool _isInsideInlineCode(String source, int start, int end) {
    var delimiterLength = 0;
    var index = start;
    while (index < end) {
      if (source.codeUnitAt(index) != 96 || _isEscaped(source, index)) {
        index++;
        continue;
      }

      var runEnd = index + 1;
      while (runEnd < end && source.codeUnitAt(runEnd) == 96) {
        runEnd++;
      }
      final runLength = runEnd - index;
      if (delimiterLength == 0) {
        delimiterLength = runLength;
      } else if (runLength >= delimiterLength) {
        delimiterLength = 0;
      }
      index = runEnd;
    }
    return delimiterLength > 0;
  }

  static void _addWikiLinkSyntax(
    String source,
    NoteMarkdownNode node,
    NoteMarkdownSourceRange range,
    void Function(int start, int end) add,
  ) {
    final raw = source.substring(range.start, range.end);
    if (!raw.startsWith('[[') || !raw.endsWith(']]')) return;
    add(range.start, range.start + 2);
    add(range.end - 2, range.end);
    final separator = raw.indexOf('|', 2);
    if (separator >= 0 && node.label.isNotEmpty) {
      add(range.start + 2, range.start + separator + 1);
    }
  }

  static void _addHtmlTagSyntax(
    String source,
    NoteMarkdownSourceRange range,
    void Function(int start, int end) add,
  ) {
    final raw = source.substring(range.start, range.end);
    final expression = RegExp(
      r'</?(?:details|summary)\b[^>]*>',
      caseSensitive: false,
    );
    for (final match in expression.allMatches(raw)) {
      add(range.start + match.start, range.start + match.end);
    }
  }

  static void _addBacktickDelimiters(
    String source,
    NoteMarkdownSourceRange range,
    NoteMarkdownSourceRange parentRange,
    void Function(int start, int end) add,
  ) {
    if (range.start <= parentRange.start || range.end >= parentRange.end) {
      return;
    }
    var openStart = range.start;
    while (openStart > parentRange.start &&
        source.codeUnitAt(openStart - 1) == 96) {
      openStart--;
    }
    var closeEnd = range.end;
    while (closeEnd < parentRange.end && source.codeUnitAt(closeEnd) == 96) {
      closeEnd++;
    }
    if (openStart < range.start && closeEnd > range.end) {
      add(openStart, range.start);
      add(range.end, closeEnd);
    }
  }

  static NoteMarkdownSourceRange _clampRange(
    NoteMarkdownSourceRange range,
    int sourceLength,
  ) {
    final start = range.start.clamp(0, sourceLength).toInt();
    final end = range.end.clamp(start, sourceLength).toInt();
    return NoteMarkdownSourceRange(start, end);
  }

  static int _lineStartOffset(String raw, int lineIndex) {
    var offset = 0;
    for (var index = 0; index < lineIndex; index++) {
      final newline = raw.indexOf('\n', offset);
      if (newline < 0) return raw.length;
      offset = newline + 1;
    }
    return offset;
  }

  static bool _isInlineDelimiter(int codeUnit) =>
      const {42, 95, 126, 96, 61, 94}.contains(codeUnit);

  static void _addFootnoteDefinitionSyntax(
    String source,
    NoteMarkdownSourceRange range,
    void Function(int start, int end) add,
  ) {
    final raw = source.substring(range.start, range.end);
    final prefix = RegExp(r'^[ \t]*\[\^[^\]]+\]:[ \t]*').firstMatch(raw);
    if (prefix != null) {
      add(range.start + prefix.start, range.start + prefix.end);
    }
  }

  static void _addHtmlTableTags(
    String source,
    NoteMarkdownSourceRange range,
    void Function(int start, int end) add,
  ) {
    final raw = source.substring(range.start, range.end);
    final expression = RegExp(
      r'</?\s*(?:table|thead|tbody|tr|th|td)\b[^>]*>',
      caseSensitive: false,
    );
    for (final match in expression.allMatches(raw)) {
      add(range.start + match.start, range.start + match.end);
    }
  }

  static bool _isEscaped(String source, int offset) {
    var slashes = 0;
    for (
      var index = offset - 1;
      index >= 0 && source.codeUnitAt(index) == 92;
      index--
    ) {
      slashes++;
    }
    return slashes.isOdd;
  }

  static String _fingerprint(String value) =>
      sha256.convert(utf8.encode(value)).toString();
}
,
    ).firstMatch(prefix);
    if (marker != null) add(lineStart + marker.start, lineStart + marker.end);
  }

  static void _addCodeFenceSyntax(
    String source,
    NoteMarkdownSourceRange range,
    void Function(int start, int end) add,
  ) {
    final raw = source.substring(range.start, range.end);
    final lines = raw.split('\n');
    if (lines.isEmpty) return;
    final tick = String.fromCharCode(96);
    final openingPattern = RegExp(
      r'^[ \t]{0,3}(' + RegExp.escape(tick) + r'{3,}|~{3,})[^\r\n]*$',
    );
    final opening = openingPattern.firstMatch(lines.first);
    if (opening == null) return;
    add(range.start, range.start + lines.first.length);
    final fence = opening.group(1)!;
    if (lines.length < 2) return;
    final closingPattern = RegExp(
      r'^[ \t]{0,3}' +
          RegExp.escape(fence[0]) +
          '{' +
          fence.length.toString() +
          r',}[ \t]*$',
    );
    for (var index = lines.length - 1; index > 0; index--) {
      if (closingPattern.hasMatch(lines[index])) {
        final offset = _lineStartOffset(raw, index);
        add(range.start + offset, range.start + offset + lines[index].length);
        break;
      }
    }
  }

  static void _addTableSyntax(
    String source,
    NoteMarkdownSourceRange range,
    void Function(int start, int end) add,
  ) {
    final raw = source.substring(range.start, range.end);
    final lines = raw.split('\n');
    if (lines.length < 2) return;
    for (var index = 0; index < lines.length; index++) {
      final line = lines[index];
      final lineOffset = _lineStartOffset(raw, index);
      if (index == 1 || RegExp(r'^[ \t|:-]+$').hasMatch(line)) {
        add(range.start + lineOffset, range.start + lineOffset + line.length);
      } else {
        _addTablePipeSeparators(
          source,
          range.start + lineOffset,
          range.start + lineOffset + line.length,
          add,
          lineStart: range.start + lineOffset,
        );
      }
    }
  }

  static void _addPipes(
    String source,
    NoteMarkdownSourceRange range,
    void Function(int start, int end) add,
  ) {
    _addTablePipeSeparators(source, range.start, range.end, add);
  }

  static void _addTablePipeSeparators(
    String source,
    int start,
    int end,
    void Function(int start, int end) add, {
    int? lineStart,
  }) {
    final scanStart =
        lineStart ?? (start == 0 ? 0 : source.lastIndexOf('\n', start - 1) + 1);
    for (var index = start; index < end; index++) {
      if (source.codeUnitAt(index) != 124 ||
          _isEscaped(source, index) ||
          _isInsideInlineCode(source, scanStart, index)) {
        continue;
      }
      add(index, index + 1);
    }
  }

  static bool _isInsideInlineCode(String source, int start, int end) {
    var delimiterLength = 0;
    var index = start;
    while (index < end) {
      if (source.codeUnitAt(index) != 96 || _isEscaped(source, index)) {
        index++;
        continue;
      }

      var runEnd = index + 1;
      while (runEnd < end && source.codeUnitAt(runEnd) == 96) {
        runEnd++;
      }
      final runLength = runEnd - index;
      if (delimiterLength == 0) {
        delimiterLength = runLength;
      } else if (runLength >= delimiterLength) {
        delimiterLength = 0;
      }
      index = runEnd;
    }
    return delimiterLength > 0;
  }

  static void _addWikiLinkSyntax(
    String source,
    NoteMarkdownNode node,
    NoteMarkdownSourceRange range,
    void Function(int start, int end) add,
  ) {
    final raw = source.substring(range.start, range.end);
    if (!raw.startsWith('[[') || !raw.endsWith(']]')) return;
    add(range.start, range.start + 2);
    add(range.end - 2, range.end);
    final separator = raw.indexOf('|', 2);
    if (separator >= 0 && node.label.isNotEmpty) {
      add(range.start + 2, range.start + separator + 1);
    }
  }

  static void _addHtmlTagSyntax(
    String source,
    NoteMarkdownSourceRange range,
    void Function(int start, int end) add,
  ) {
    final raw = source.substring(range.start, range.end);
    final expression = RegExp(
      r'</?(?:details|summary)\b[^>]*>',
      caseSensitive: false,
    );
    for (final match in expression.allMatches(raw)) {
      add(range.start + match.start, range.start + match.end);
    }
  }

  static void _addBacktickDelimiters(
    String source,
    NoteMarkdownSourceRange range,
    NoteMarkdownSourceRange parentRange,
    void Function(int start, int end) add,
  ) {
    if (range.start <= parentRange.start || range.end >= parentRange.end) {
      return;
    }
    var openStart = range.start;
    while (openStart > parentRange.start &&
        source.codeUnitAt(openStart - 1) == 96) {
      openStart--;
    }
    var closeEnd = range.end;
    while (closeEnd < parentRange.end && source.codeUnitAt(closeEnd) == 96) {
      closeEnd++;
    }
    if (openStart < range.start && closeEnd > range.end) {
      add(openStart, range.start);
      add(range.end, closeEnd);
    }
  }

  static NoteMarkdownSourceRange _clampRange(
    NoteMarkdownSourceRange range,
    int sourceLength,
  ) {
    final start = range.start.clamp(0, sourceLength).toInt();
    final end = range.end.clamp(start, sourceLength).toInt();
    return NoteMarkdownSourceRange(start, end);
  }

  static int _lineStartOffset(String raw, int lineIndex) {
    var offset = 0;
    for (var index = 0; index < lineIndex; index++) {
      final newline = raw.indexOf('\n', offset);
      if (newline < 0) return raw.length;
      offset = newline + 1;
    }
    return offset;
  }

  static bool _isInlineDelimiter(int codeUnit) =>
      const {42, 95, 126, 96, 61, 94}.contains(codeUnit);

  static void _addFootnoteDefinitionSyntax(
    String source,
    NoteMarkdownSourceRange range,
    void Function(int start, int end) add,
  ) {
    final raw = source.substring(range.start, range.end);
    final prefix = RegExp(r'^[ \t]*\[\^[^\]]+\]:[ \t]*').firstMatch(raw);
    if (prefix != null) {
      add(range.start + prefix.start, range.start + prefix.end);
    }
  }

  static void _addHtmlTableTags(
    String source,
    NoteMarkdownSourceRange range,
    void Function(int start, int end) add,
  ) {
    final raw = source.substring(range.start, range.end);
    final expression = RegExp(
      r'</?\s*(?:table|thead|tbody|tr|th|td)\b[^>]*>',
      caseSensitive: false,
    );
    for (final match in expression.allMatches(raw)) {
      add(range.start + match.start, range.start + match.end);
    }
  }

  static bool _isEscaped(String source, int offset) {
    var slashes = 0;
    for (
      var index = offset - 1;
      index >= 0 && source.codeUnitAt(index) == 92;
      index--
    ) {
      slashes++;
    }
    return slashes.isOdd;
  }

  static String _fingerprint(String value) =>
      sha256.convert(utf8.encode(value)).toString();
}
,
    ).firstMatch(prefix);
    if (marker != null) {
      add(lineStart + marker.start, lineStart + marker.end);
    }
  }

  static void _addCodeFenceSyntax(
    String source,
    NoteMarkdownSourceRange range,
    void Function(int start, int end) add,
  ) {
    final raw = source.substring(range.start, range.end);
    final lines = raw.split('\n');
    if (lines.isEmpty) return;
    final tick = String.fromCharCode(96);
    final openingPattern = RegExp(
      r'^[ \t]{0,3}(' + RegExp.escape(tick) + r'{3,}|~{3,})[^\r\n]*$',
    );
    final opening = openingPattern.firstMatch(lines.first);
    if (opening == null) return;
    add(range.start, range.start + lines.first.length);
    final fence = opening.group(1)!;
    if (lines.length < 2) return;
    final closingPattern = RegExp(
      r'^[ \t]{0,3}' +
          RegExp.escape(fence[0]) +
          '{' +
          fence.length.toString() +
          r',}[ \t]*$',
    );
    for (var index = lines.length - 1; index > 0; index--) {
      if (closingPattern.hasMatch(lines[index])) {
        final offset = _lineStartOffset(raw, index);
        add(range.start + offset, range.start + offset + lines[index].length);
        break;
      }
    }
  }

  static void _addTableSyntax(
    String source,
    NoteMarkdownSourceRange range,
    void Function(int start, int end) add,
  ) {
    final raw = source.substring(range.start, range.end);
    final lines = raw.split('\n');
    if (lines.length < 2) return;
    for (var index = 0; index < lines.length; index++) {
      final line = lines[index];
      final lineOffset = _lineStartOffset(raw, index);
      if (index == 1 || RegExp(r'^[ \t|:-]+$').hasMatch(line)) {
        add(range.start + lineOffset, range.start + lineOffset + line.length);
      } else {
        _addTablePipeSeparators(
          source,
          range.start + lineOffset,
          range.start + lineOffset + line.length,
          add,
          lineStart: range.start + lineOffset,
        );
      }
    }
  }

  static void _addPipes(
    String source,
    NoteMarkdownSourceRange range,
    void Function(int start, int end) add,
  ) {
    _addTablePipeSeparators(source, range.start, range.end, add);
  }

  static void _addTablePipeSeparators(
    String source,
    int start,
    int end,
    void Function(int start, int end) add, {
    int? lineStart,
  }) {
    final scanStart =
        lineStart ?? (start == 0 ? 0 : source.lastIndexOf('\n', start - 1) + 1);
    for (var index = start; index < end; index++) {
      if (source.codeUnitAt(index) != 124 ||
          _isEscaped(source, index) ||
          _isInsideInlineCode(source, scanStart, index)) {
        continue;
      }
      add(index, index + 1);
    }
  }

  static bool _isInsideInlineCode(String source, int start, int end) {
    var delimiterLength = 0;
    var index = start;
    while (index < end) {
      if (source.codeUnitAt(index) != 96 || _isEscaped(source, index)) {
        index++;
        continue;
      }

      var runEnd = index + 1;
      while (runEnd < end && source.codeUnitAt(runEnd) == 96) {
        runEnd++;
      }
      final runLength = runEnd - index;
      if (delimiterLength == 0) {
        delimiterLength = runLength;
      } else if (runLength >= delimiterLength) {
        delimiterLength = 0;
      }
      index = runEnd;
    }
    return delimiterLength > 0;
  }

  static void _addWikiLinkSyntax(
    String source,
    NoteMarkdownNode node,
    NoteMarkdownSourceRange range,
    void Function(int start, int end) add,
  ) {
    final raw = source.substring(range.start, range.end);
    if (!raw.startsWith('[[') || !raw.endsWith(']]')) return;
    add(range.start, range.start + 2);
    add(range.end - 2, range.end);
    final separator = raw.indexOf('|', 2);
    if (separator >= 0 && node.label.isNotEmpty) {
      add(range.start + 2, range.start + separator + 1);
    }
  }

  static void _addHtmlTagSyntax(
    String source,
    NoteMarkdownSourceRange range,
    void Function(int start, int end) add,
  ) {
    final raw = source.substring(range.start, range.end);
    final expression = RegExp(
      r'</?(?:details|summary)\b[^>]*>',
      caseSensitive: false,
    );
    for (final match in expression.allMatches(raw)) {
      add(range.start + match.start, range.start + match.end);
    }
  }

  static void _addBacktickDelimiters(
    String source,
    NoteMarkdownSourceRange range,
    NoteMarkdownSourceRange parentRange,
    void Function(int start, int end) add,
  ) {
    if (range.start <= parentRange.start || range.end >= parentRange.end) {
      return;
    }
    var openStart = range.start;
    while (openStart > parentRange.start &&
        source.codeUnitAt(openStart - 1) == 96) {
      openStart--;
    }
    var closeEnd = range.end;
    while (closeEnd < parentRange.end && source.codeUnitAt(closeEnd) == 96) {
      closeEnd++;
    }
    if (openStart < range.start && closeEnd > range.end) {
      add(openStart, range.start);
      add(range.end, closeEnd);
    }
  }

  static NoteMarkdownSourceRange _clampRange(
    NoteMarkdownSourceRange range,
    int sourceLength,
  ) {
    final start = range.start.clamp(0, sourceLength).toInt();
    final end = range.end.clamp(start, sourceLength).toInt();
    return NoteMarkdownSourceRange(start, end);
  }

  static int _lineStartOffset(String raw, int lineIndex) {
    var offset = 0;
    for (var index = 0; index < lineIndex; index++) {
      final newline = raw.indexOf('\n', offset);
      if (newline < 0) return raw.length;
      offset = newline + 1;
    }
    return offset;
  }

  static bool _isInlineDelimiter(int codeUnit) =>
      const {42, 95, 126, 96, 61, 94}.contains(codeUnit);

  static void _addFootnoteDefinitionSyntax(
    String source,
    NoteMarkdownSourceRange range,
    void Function(int start, int end) add,
  ) {
    final raw = source.substring(range.start, range.end);
    final prefix = RegExp(r'^[ \t]*\[\^[^\]]+\]:[ \t]*').firstMatch(raw);
    if (prefix != null) {
      add(range.start + prefix.start, range.start + prefix.end);
    }
  }

  static void _addHtmlTableTags(
    String source,
    NoteMarkdownSourceRange range,
    void Function(int start, int end) add,
  ) {
    final raw = source.substring(range.start, range.end);
    final expression = RegExp(
      r'</?\s*(?:table|thead|tbody|tr|th|td)\b[^>]*>',
      caseSensitive: false,
    );
    for (final match in expression.allMatches(raw)) {
      add(range.start + match.start, range.start + match.end);
    }
  }

  static bool _isEscaped(String source, int offset) {
    var slashes = 0;
    for (
      var index = offset - 1;
      index >= 0 && source.codeUnitAt(index) == 92;
      index--
    ) {
      slashes++;
    }
    return slashes.isOdd;
  }

  static String _fingerprint(String value) =>
      sha256.convert(utf8.encode(value)).toString();
}
,
    ).firstMatch(prefix);
    if (marker != null) add(lineStart + marker.start, lineStart + marker.end);
  }

  static void _addCodeFenceSyntax(
    String source,
    NoteMarkdownSourceRange range,
    void Function(int start, int end) add,
  ) {
    final raw = source.substring(range.start, range.end);
    final lines = raw.split('\n');
    if (lines.isEmpty) return;
    final tick = String.fromCharCode(96);
    final openingPattern = RegExp(
      r'^[ \t]{0,3}(' + RegExp.escape(tick) + r'{3,}|~{3,})[^\r\n]*$',
    );
    final opening = openingPattern.firstMatch(lines.first);
    if (opening == null) return;
    add(range.start, range.start + lines.first.length);
    final fence = opening.group(1)!;
    if (lines.length < 2) return;
    final closingPattern = RegExp(
      r'^[ \t]{0,3}' +
          RegExp.escape(fence[0]) +
          '{' +
          fence.length.toString() +
          r',}[ \t]*$',
    );
    for (var index = lines.length - 1; index > 0; index--) {
      if (closingPattern.hasMatch(lines[index])) {
        final offset = _lineStartOffset(raw, index);
        add(range.start + offset, range.start + offset + lines[index].length);
        break;
      }
    }
  }

  static void _addTableSyntax(
    String source,
    NoteMarkdownSourceRange range,
    void Function(int start, int end) add,
  ) {
    final raw = source.substring(range.start, range.end);
    final lines = raw.split('\n');
    if (lines.length < 2) return;
    for (var index = 0; index < lines.length; index++) {
      final line = lines[index];
      final lineOffset = _lineStartOffset(raw, index);
      if (index == 1 || RegExp(r'^[ \t|:-]+$').hasMatch(line)) {
        add(range.start + lineOffset, range.start + lineOffset + line.length);
      } else {
        _addTablePipeSeparators(
          source,
          range.start + lineOffset,
          range.start + lineOffset + line.length,
          add,
          lineStart: range.start + lineOffset,
        );
      }
    }
  }

  static void _addPipes(
    String source,
    NoteMarkdownSourceRange range,
    void Function(int start, int end) add,
  ) {
    _addTablePipeSeparators(source, range.start, range.end, add);
  }

  static void _addTablePipeSeparators(
    String source,
    int start,
    int end,
    void Function(int start, int end) add, {
    int? lineStart,
  }) {
    final scanStart =
        lineStart ?? (start == 0 ? 0 : source.lastIndexOf('\n', start - 1) + 1);
    for (var index = start; index < end; index++) {
      if (source.codeUnitAt(index) != 124 ||
          _isEscaped(source, index) ||
          _isInsideInlineCode(source, scanStart, index)) {
        continue;
      }
      add(index, index + 1);
    }
  }

  static bool _isInsideInlineCode(String source, int start, int end) {
    var delimiterLength = 0;
    var index = start;
    while (index < end) {
      if (source.codeUnitAt(index) != 96 || _isEscaped(source, index)) {
        index++;
        continue;
      }

      var runEnd = index + 1;
      while (runEnd < end && source.codeUnitAt(runEnd) == 96) {
        runEnd++;
      }
      final runLength = runEnd - index;
      if (delimiterLength == 0) {
        delimiterLength = runLength;
      } else if (runLength >= delimiterLength) {
        delimiterLength = 0;
      }
      index = runEnd;
    }
    return delimiterLength > 0;
  }

  static void _addWikiLinkSyntax(
    String source,
    NoteMarkdownNode node,
    NoteMarkdownSourceRange range,
    void Function(int start, int end) add,
  ) {
    final raw = source.substring(range.start, range.end);
    if (!raw.startsWith('[[') || !raw.endsWith(']]')) return;
    add(range.start, range.start + 2);
    add(range.end - 2, range.end);
    final separator = raw.indexOf('|', 2);
    if (separator >= 0 && node.label.isNotEmpty) {
      add(range.start + 2, range.start + separator + 1);
    }
  }

  static void _addHtmlTagSyntax(
    String source,
    NoteMarkdownSourceRange range,
    void Function(int start, int end) add,
  ) {
    final raw = source.substring(range.start, range.end);
    final expression = RegExp(
      r'</?(?:details|summary)\b[^>]*>',
      caseSensitive: false,
    );
    for (final match in expression.allMatches(raw)) {
      add(range.start + match.start, range.start + match.end);
    }
  }

  static void _addBacktickDelimiters(
    String source,
    NoteMarkdownSourceRange range,
    NoteMarkdownSourceRange parentRange,
    void Function(int start, int end) add,
  ) {
    if (range.start <= parentRange.start || range.end >= parentRange.end) {
      return;
    }
    var openStart = range.start;
    while (openStart > parentRange.start &&
        source.codeUnitAt(openStart - 1) == 96) {
      openStart--;
    }
    var closeEnd = range.end;
    while (closeEnd < parentRange.end && source.codeUnitAt(closeEnd) == 96) {
      closeEnd++;
    }
    if (openStart < range.start && closeEnd > range.end) {
      add(openStart, range.start);
      add(range.end, closeEnd);
    }
  }

  static NoteMarkdownSourceRange _clampRange(
    NoteMarkdownSourceRange range,
    int sourceLength,
  ) {
    final start = range.start.clamp(0, sourceLength).toInt();
    final end = range.end.clamp(start, sourceLength).toInt();
    return NoteMarkdownSourceRange(start, end);
  }

  static int _lineStartOffset(String raw, int lineIndex) {
    var offset = 0;
    for (var index = 0; index < lineIndex; index++) {
      final newline = raw.indexOf('\n', offset);
      if (newline < 0) return raw.length;
      offset = newline + 1;
    }
    return offset;
  }

  static bool _isInlineDelimiter(int codeUnit) =>
      const {42, 95, 126, 96, 61, 94}.contains(codeUnit);

  static void _addFootnoteDefinitionSyntax(
    String source,
    NoteMarkdownSourceRange range,
    void Function(int start, int end) add,
  ) {
    final raw = source.substring(range.start, range.end);
    final prefix = RegExp(r'^[ \t]*\[\^[^\]]+\]:[ \t]*').firstMatch(raw);
    if (prefix != null) {
      add(range.start + prefix.start, range.start + prefix.end);
    }
  }

  static void _addHtmlTableTags(
    String source,
    NoteMarkdownSourceRange range,
    void Function(int start, int end) add,
  ) {
    final raw = source.substring(range.start, range.end);
    final expression = RegExp(
      r'</?\s*(?:table|thead|tbody|tr|th|td)\b[^>]*>',
      caseSensitive: false,
    );
    for (final match in expression.allMatches(raw)) {
      add(range.start + match.start, range.start + match.end);
    }
  }

  static bool _isEscaped(String source, int offset) {
    var slashes = 0;
    for (
      var index = offset - 1;
      index >= 0 && source.codeUnitAt(index) == 92;
      index--
    ) {
      slashes++;
    }
    return slashes.isOdd;
  }

  static String _fingerprint(String value) =>
      sha256.convert(utf8.encode(value)).toString();
}
,
    ).firstMatch(prefix);
    if (marker != null) {
      add(lineStart + marker.start, lineStart + marker.end);
    }
  }

  static void _addCodeFenceSyntax(
    String source,
    NoteMarkdownSourceRange range,
    void Function(int start, int end) add,
  ) {
    final raw = source.substring(range.start, range.end);
    final lines = raw.split('\n');
    if (lines.isEmpty) return;
    final tick = String.fromCharCode(96);
    final openingPattern = RegExp(
      r'^[ \t]{0,3}(' + RegExp.escape(tick) + r'{3,}|~{3,})[^\r\n]*$',
    );
    final opening = openingPattern.firstMatch(lines.first);
    if (opening == null) return;
    add(range.start, range.start + lines.first.length);
    final fence = opening.group(1)!;
    if (lines.length < 2) return;
    final closingPattern = RegExp(
      r'^[ \t]{0,3}' +
          RegExp.escape(fence[0]) +
          '{' +
          fence.length.toString() +
          r',}[ \t]*$',
    );
    for (var index = lines.length - 1; index > 0; index--) {
      if (closingPattern.hasMatch(lines[index])) {
        final offset = _lineStartOffset(raw, index);
        add(range.start + offset, range.start + offset + lines[index].length);
        break;
      }
    }
  }

  static void _addTableSyntax(
    String source,
    NoteMarkdownSourceRange range,
    void Function(int start, int end) add,
  ) {
    final raw = source.substring(range.start, range.end);
    final lines = raw.split('\n');
    if (lines.length < 2) return;
    for (var index = 0; index < lines.length; index++) {
      final line = lines[index];
      final lineOffset = _lineStartOffset(raw, index);
      if (index == 1 || RegExp(r'^[ \t|:-]+$').hasMatch(line)) {
        add(range.start + lineOffset, range.start + lineOffset + line.length);
      } else {
        _addTablePipeSeparators(
          source,
          range.start + lineOffset,
          range.start + lineOffset + line.length,
          add,
          lineStart: range.start + lineOffset,
        );
      }
    }
  }

  static void _addPipes(
    String source,
    NoteMarkdownSourceRange range,
    void Function(int start, int end) add,
  ) {
    _addTablePipeSeparators(source, range.start, range.end, add);
  }

  static void _addTablePipeSeparators(
    String source,
    int start,
    int end,
    void Function(int start, int end) add, {
    int? lineStart,
  }) {
    final scanStart =
        lineStart ?? (start == 0 ? 0 : source.lastIndexOf('\n', start - 1) + 1);
    for (var index = start; index < end; index++) {
      if (source.codeUnitAt(index) != 124 ||
          _isEscaped(source, index) ||
          _isInsideInlineCode(source, scanStart, index)) {
        continue;
      }
      add(index, index + 1);
    }
  }

  static bool _isInsideInlineCode(String source, int start, int end) {
    var delimiterLength = 0;
    var index = start;
    while (index < end) {
      if (source.codeUnitAt(index) != 96 || _isEscaped(source, index)) {
        index++;
        continue;
      }

      var runEnd = index + 1;
      while (runEnd < end && source.codeUnitAt(runEnd) == 96) {
        runEnd++;
      }
      final runLength = runEnd - index;
      if (delimiterLength == 0) {
        delimiterLength = runLength;
      } else if (runLength >= delimiterLength) {
        delimiterLength = 0;
      }
      index = runEnd;
    }
    return delimiterLength > 0;
  }

  static void _addWikiLinkSyntax(
    String source,
    NoteMarkdownNode node,
    NoteMarkdownSourceRange range,
    void Function(int start, int end) add,
  ) {
    final raw = source.substring(range.start, range.end);
    if (!raw.startsWith('[[') || !raw.endsWith(']]')) return;
    add(range.start, range.start + 2);
    add(range.end - 2, range.end);
    final separator = raw.indexOf('|', 2);
    if (separator >= 0 && node.label.isNotEmpty) {
      add(range.start + 2, range.start + separator + 1);
    }
  }

  static void _addHtmlTagSyntax(
    String source,
    NoteMarkdownSourceRange range,
    void Function(int start, int end) add,
  ) {
    final raw = source.substring(range.start, range.end);
    final expression = RegExp(
      r'</?(?:details|summary)\b[^>]*>',
      caseSensitive: false,
    );
    for (final match in expression.allMatches(raw)) {
      add(range.start + match.start, range.start + match.end);
    }
  }

  static void _addBacktickDelimiters(
    String source,
    NoteMarkdownSourceRange range,
    NoteMarkdownSourceRange parentRange,
    void Function(int start, int end) add,
  ) {
    if (range.start <= parentRange.start || range.end >= parentRange.end) {
      return;
    }
    var openStart = range.start;
    while (openStart > parentRange.start &&
        source.codeUnitAt(openStart - 1) == 96) {
      openStart--;
    }
    var closeEnd = range.end;
    while (closeEnd < parentRange.end && source.codeUnitAt(closeEnd) == 96) {
      closeEnd++;
    }
    if (openStart < range.start && closeEnd > range.end) {
      add(openStart, range.start);
      add(range.end, closeEnd);
    }
  }

  static NoteMarkdownSourceRange _clampRange(
    NoteMarkdownSourceRange range,
    int sourceLength,
  ) {
    final start = range.start.clamp(0, sourceLength).toInt();
    final end = range.end.clamp(start, sourceLength).toInt();
    return NoteMarkdownSourceRange(start, end);
  }

  static int _lineStartOffset(String raw, int lineIndex) {
    var offset = 0;
    for (var index = 0; index < lineIndex; index++) {
      final newline = raw.indexOf('\n', offset);
      if (newline < 0) return raw.length;
      offset = newline + 1;
    }
    return offset;
  }

  static bool _isInlineDelimiter(int codeUnit) =>
      const {42, 95, 126, 96, 61, 94}.contains(codeUnit);

  static void _addFootnoteDefinitionSyntax(
    String source,
    NoteMarkdownSourceRange range,
    void Function(int start, int end) add,
  ) {
    final raw = source.substring(range.start, range.end);
    final prefix = RegExp(r'^[ \t]*\[\^[^\]]+\]:[ \t]*').firstMatch(raw);
    if (prefix != null) {
      add(range.start + prefix.start, range.start + prefix.end);
    }
  }

  static void _addHtmlTableTags(
    String source,
    NoteMarkdownSourceRange range,
    void Function(int start, int end) add,
  ) {
    final raw = source.substring(range.start, range.end);
    final expression = RegExp(
      r'</?\s*(?:table|thead|tbody|tr|th|td)\b[^>]*>',
      caseSensitive: false,
    );
    for (final match in expression.allMatches(raw)) {
      add(range.start + match.start, range.start + match.end);
    }
  }

  static bool _isEscaped(String source, int offset) {
    var slashes = 0;
    for (
      var index = offset - 1;
      index >= 0 && source.codeUnitAt(index) == 92;
      index--
    ) {
      slashes++;
    }
    return slashes.isOdd;
  }

  static String _fingerprint(String value) =>
      sha256.convert(utf8.encode(value)).toString();
}
,
    ).firstMatch(prefix);
    if (marker != null) add(lineStart + marker.start, lineStart + marker.end);
  }

  static void _addCodeFenceSyntax(
    String source,
    NoteMarkdownSourceRange range,
    void Function(int start, int end) add,
  ) {
    final raw = source.substring(range.start, range.end);
    final lines = raw.split('\n');
    if (lines.isEmpty) return;
    final tick = String.fromCharCode(96);
    final openingPattern = RegExp(
      r'^[ \t]{0,3}(' + RegExp.escape(tick) + r'{3,}|~{3,})[^\r\n]*$',
    );
    final opening = openingPattern.firstMatch(lines.first);
    if (opening == null) return;
    add(range.start, range.start + lines.first.length);
    final fence = opening.group(1)!;
    if (lines.length < 2) return;
    final closingPattern = RegExp(
      r'^[ \t]{0,3}' +
          RegExp.escape(fence[0]) +
          '{' +
          fence.length.toString() +
          r',}[ \t]*$',
    );
    for (var index = lines.length - 1; index > 0; index--) {
      if (closingPattern.hasMatch(lines[index])) {
        final offset = _lineStartOffset(raw, index);
        add(range.start + offset, range.start + offset + lines[index].length);
        break;
      }
    }
  }

  static void _addTableSyntax(
    String source,
    NoteMarkdownSourceRange range,
    void Function(int start, int end) add,
  ) {
    final raw = source.substring(range.start, range.end);
    final lines = raw.split('\n');
    if (lines.length < 2) return;
    for (var index = 0; index < lines.length; index++) {
      final line = lines[index];
      final lineOffset = _lineStartOffset(raw, index);
      if (index == 1 || RegExp(r'^[ \t|:-]+$').hasMatch(line)) {
        add(range.start + lineOffset, range.start + lineOffset + line.length);
      } else {
        _addTablePipeSeparators(
          source,
          range.start + lineOffset,
          range.start + lineOffset + line.length,
          add,
          lineStart: range.start + lineOffset,
        );
      }
    }
  }

  static void _addPipes(
    String source,
    NoteMarkdownSourceRange range,
    void Function(int start, int end) add,
  ) {
    _addTablePipeSeparators(source, range.start, range.end, add);
  }

  static void _addTablePipeSeparators(
    String source,
    int start,
    int end,
    void Function(int start, int end) add, {
    int? lineStart,
  }) {
    final scanStart =
        lineStart ?? (start == 0 ? 0 : source.lastIndexOf('\n', start - 1) + 1);
    for (var index = start; index < end; index++) {
      if (source.codeUnitAt(index) != 124 ||
          _isEscaped(source, index) ||
          _isInsideInlineCode(source, scanStart, index)) {
        continue;
      }
      add(index, index + 1);
    }
  }

  static bool _isInsideInlineCode(String source, int start, int end) {
    var delimiterLength = 0;
    var index = start;
    while (index < end) {
      if (source.codeUnitAt(index) != 96 || _isEscaped(source, index)) {
        index++;
        continue;
      }

      var runEnd = index + 1;
      while (runEnd < end && source.codeUnitAt(runEnd) == 96) {
        runEnd++;
      }
      final runLength = runEnd - index;
      if (delimiterLength == 0) {
        delimiterLength = runLength;
      } else if (runLength >= delimiterLength) {
        delimiterLength = 0;
      }
      index = runEnd;
    }
    return delimiterLength > 0;
  }

  static void _addWikiLinkSyntax(
    String source,
    NoteMarkdownNode node,
    NoteMarkdownSourceRange range,
    void Function(int start, int end) add,
  ) {
    final raw = source.substring(range.start, range.end);
    if (!raw.startsWith('[[') || !raw.endsWith(']]')) return;
    add(range.start, range.start + 2);
    add(range.end - 2, range.end);
    final separator = raw.indexOf('|', 2);
    if (separator >= 0 && node.label.isNotEmpty) {
      add(range.start + 2, range.start + separator + 1);
    }
  }

  static void _addHtmlTagSyntax(
    String source,
    NoteMarkdownSourceRange range,
    void Function(int start, int end) add,
  ) {
    final raw = source.substring(range.start, range.end);
    final expression = RegExp(
      r'</?(?:details|summary)\b[^>]*>',
      caseSensitive: false,
    );
    for (final match in expression.allMatches(raw)) {
      add(range.start + match.start, range.start + match.end);
    }
  }

  static void _addBacktickDelimiters(
    String source,
    NoteMarkdownSourceRange range,
    NoteMarkdownSourceRange parentRange,
    void Function(int start, int end) add,
  ) {
    if (range.start <= parentRange.start || range.end >= parentRange.end) {
      return;
    }
    var openStart = range.start;
    while (openStart > parentRange.start &&
        source.codeUnitAt(openStart - 1) == 96) {
      openStart--;
    }
    var closeEnd = range.end;
    while (closeEnd < parentRange.end && source.codeUnitAt(closeEnd) == 96) {
      closeEnd++;
    }
    if (openStart < range.start && closeEnd > range.end) {
      add(openStart, range.start);
      add(range.end, closeEnd);
    }
  }

  static NoteMarkdownSourceRange _clampRange(
    NoteMarkdownSourceRange range,
    int sourceLength,
  ) {
    final start = range.start.clamp(0, sourceLength).toInt();
    final end = range.end.clamp(start, sourceLength).toInt();
    return NoteMarkdownSourceRange(start, end);
  }

  static int _lineStartOffset(String raw, int lineIndex) {
    var offset = 0;
    for (var index = 0; index < lineIndex; index++) {
      final newline = raw.indexOf('\n', offset);
      if (newline < 0) return raw.length;
      offset = newline + 1;
    }
    return offset;
  }

  static bool _isInlineDelimiter(int codeUnit) =>
      const {42, 95, 126, 96, 61, 94}.contains(codeUnit);

  static void _addFootnoteDefinitionSyntax(
    String source,
    NoteMarkdownSourceRange range,
    void Function(int start, int end) add,
  ) {
    final raw = source.substring(range.start, range.end);
    final prefix = RegExp(r'^[ \t]*\[\^[^\]]+\]:[ \t]*').firstMatch(raw);
    if (prefix != null) {
      add(range.start + prefix.start, range.start + prefix.end);
    }
  }

  static void _addHtmlTableTags(
    String source,
    NoteMarkdownSourceRange range,
    void Function(int start, int end) add,
  ) {
    final raw = source.substring(range.start, range.end);
    final expression = RegExp(
      r'</?\s*(?:table|thead|tbody|tr|th|td)\b[^>]*>',
      caseSensitive: false,
    );
    for (final match in expression.allMatches(raw)) {
      add(range.start + match.start, range.start + match.end);
    }
  }

  static bool _isEscaped(String source, int offset) {
    var slashes = 0;
    for (
      var index = offset - 1;
      index >= 0 && source.codeUnitAt(index) == 92;
      index--
    ) {
      slashes++;
    }
    return slashes.isOdd;
  }

  static String _fingerprint(String value) =>
      sha256.convert(utf8.encode(value)).toString();
}
