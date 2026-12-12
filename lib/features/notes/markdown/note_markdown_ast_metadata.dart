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
    List<NoteMarkdownNode> nodes,
  ) {
    return _annotateSiblings(
      source,
      nodes,
      parentStableId: '',
      parentRange: NoteMarkdownSourceRange(0, source.length),
    );
  }

  static List<NoteMarkdownNode> _annotateSiblings(
    String source,
    List<NoteMarkdownNode> nodes, {
    required String parentStableId,
    required NoteMarkdownSourceRange parentRange,
  }) {
    final occurrences = <String, int>{};
    return [
      for (final node in nodes)
        _annotateNode(
          source,
          node,
          parentStableId: parentStableId,
          parentRange: parentRange,
          occurrences: occurrences,
        ),
    ];
  }

  static NoteMarkdownNode _annotateNode(
    String source,
    NoteMarkdownNode node, {
    required String parentStableId,
    required NoteMarkdownSourceRange parentRange,
    required Map<String, int> occurrences,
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
    final stableId =
        'md-' +
        _fingerprint(
          parentStableId + '|' + signature + '|' + occurrence.toString(),
        );

    final children = _annotateSiblings(
      source,
      node.children,
      parentStableId: stableId,
      parentRange: range,
    );
    final syntaxRanges = <NoteMarkdownSourceRange>[
      ...node.syntaxRanges,
      ..._syntaxRangesFor(
        source,
        node,
        range: range,
        parentRange: _clampRange(parentRange, source.length),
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
  }) {
    final result = <NoteMarkdownSourceRange>[];

    void add(int start, int end) {
      final safeStart = start.clamp(0, source.length).toInt();
      final safeEnd = end.clamp(safeStart, source.length).toInt();
      if (safeEnd > safeStart) {
        result.add(NoteMarkdownSourceRange(safeStart, safeEnd));
      }
    }

    void addDelimitedRuns(Set<int> allowedCodeUnits) {
      if (range.start <= parentRange.start || range.end >= parentRange.end) {
        return;
      }
      final first = source.codeUnitAt(range.start - 1);
      final last = source.codeUnitAt(range.end);
      if (first != last || !allowedCodeUnits.contains(first)) return;
      if (_isEscaped(source, range.start - 1) ||
          _isEscaped(source, range.end)) {
        return;
      }
      var openStart = range.start;
      while (openStart > parentRange.start &&
          source.codeUnitAt(openStart - 1) == first) {
        openStart--;
      }
      var closeEnd = range.end;
      while (closeEnd < parentRange.end &&
          source.codeUnitAt(closeEnd) == last) {
        closeEnd++;
      }
      add(openStart, range.start);
      add(range.end, closeEnd);
    }

    switch (node.type) {
      case NoteMarkdownNodeType.strong:
      case NoteMarkdownNodeType.emphasis:
        addDelimitedRuns({42, 95}); // Asterisk and underscore delimiters.
        break;
      case NoteMarkdownNodeType.strikethrough:
        addDelimitedRuns({126});
        break;
      case NoteMarkdownNodeType.subscript:
        if (range.length > 0 &&
            range.start > parentRange.start &&
            range.end < parentRange.end &&
            source.codeUnitAt(range.start - 1) == 126 &&
            source.codeUnitAt(range.end) == 126 &&
            !_isEscaped(source, range.start - 1)) {
          add(range.start - 1, range.start);
          add(range.end, range.end + 1);
        }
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
        break;
      case NoteMarkdownNodeType.tableRow:
        _addPipes(source, range, add);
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
      default:
        break;
    }

    return result;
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
    final openLength = imagePrefix ? 2 : 1;
    final openStart = range.start - openLength;
    if (openStart >= parentRange.start &&
        (imagePrefix
            ? source.startsWith('![', openStart)
            : source.startsWith('[', openStart))) {
      add(openStart, range.start);
    }

    final closeStart = source.indexOf('](', range.end);
    if (closeStart < 0 ||
        closeStart + 2 > destinationStart ||
        closeStart < parentRange.start) {
      return;
    }
    final closeParen =
        destinationEnd < source.length &&
            source.codeUnitAt(destinationEnd) == 41
        ? destinationEnd + 1
        : destinationEnd;
    if (closeParen > closeStart) add(range.end, closeParen);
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
      if (index == 1 || RegExp(r'^[ \t|:-]+$').hasMatch(line)) {
        final offset = _lineStartOffset(raw, index);
        add(range.start + offset, range.start + offset + line.length);
      } else {
        final offset = _lineStartOffset(raw, index);
        for (var column = 0; column < line.length; column++) {
          if (line.codeUnitAt(column) == 124) {
            add(
              range.start + offset + column,
              range.start + offset + column + 1,
            );
          }
        }
      }
    }
  }

  static void _addPipes(
    String source,
    NoteMarkdownSourceRange range,
    void Function(int start, int end) add,
  ) {
    for (var index = range.start; index < range.end; index++) {
      if (source.codeUnitAt(index) == 124) add(index, index + 1);
    }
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

  static String _fingerprint(String value) {
    var hash = 0x811c9dc5;
    for (final unit in value.codeUnits) {
      hash = ((hash ^ unit) * 0x01000193) & 0xffffffff;
    }
    return hash.toRadixString(16).padLeft(8, '0');
  }
}
