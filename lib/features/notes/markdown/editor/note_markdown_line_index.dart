/// UTF-16 line index and conservative block context for incremental Markdown
/// parsing. The full Markdown parser remains authoritative whenever a line
/// depends on preceding container or multiline-block state.
class NoteMarkdownLineIndex {
  NoteMarkdownLineIndex._(this.source, this.lines);

  factory NoteMarkdownLineIndex.build(String source) {
    final lines = <NoteMarkdownLine>[];
    var start = 0;
    for (var index = 0; index < source.length; index++) {
      if (source.codeUnitAt(index) != 10) continue;
      final crlf = index > start && source.codeUnitAt(index - 1) == 13;
      lines.add(
        NoteMarkdownLine(
          number: lines.length,
          start: start,
          contentEnd: crlf ? index - 1 : index,
          end: index + 1,
        ),
      );
      start = index + 1;
    }
    lines.add(
      NoteMarkdownLine(
        number: lines.length,
        start: start,
        contentEnd: source.length,
        end: source.length,
      ),
    );
    return NoteMarkdownLineIndex._(
      source,
      List<NoteMarkdownLine>.unmodifiable(lines),
    );
  }

  final String source;
  final List<NoteMarkdownLine> lines;
  int get lineCount => lines.length;

  int lineNumberAt(int offset) {
    final target = offset.clamp(0, source.length).toInt();
    var low = 0, high = lines.length - 1;
    while (low <= high) {
      final middle = (low + high) >> 1;
      if (target < lines[middle].start) {
        high = middle - 1;
      } else if (middle < lines.length - 1 &&
          target >= lines[middle + 1].start) {
        low = middle + 1;
      } else {
        return middle;
      }
    }
    return lines.length - 1;
  }

  NoteMarkdownLine lineAtOffset(int offset) => lines[lineNumberAt(offset)];

  String textOf(int lineNumber) {
    final line = lines[lineNumber];
    return source.substring(line.start, line.contentEnd);
  }

  ({int first, int last}) linesForRange(int start, int end) {
    final safeStart = start.clamp(0, source.length).toInt();
    final safeEnd = end.clamp(safeStart, source.length).toInt();
    return (
      first: lineNumberAt(safeStart),
      last: lineNumberAt(safeEnd > safeStart ? safeEnd - 1 : safeEnd),
    );
  }
}

class NoteMarkdownLine {
  const NoteMarkdownLine({
    required this.number,
    required this.start,
    required this.contentEnd,
    required this.end,
  });

  final int number;
  final int start;
  final int contentEnd;
  final int end;
  int get contentLength => contentEnd - start;
}

enum NoteMarkdownLineKind {
  blank,
  paragraph,
  heading,
  setextHeadingUnderline,
  fencedCode,
  blockquote,
  callout,
  listItem,
  tableCandidate,
  thematicBreak,
  htmlBlock,
}

class NoteMarkdownLineContext {
  const NoteMarkdownLineContext({
    required this.lineNumber,
    required this.kind,
    this.fenceCharacter,
    this.fenceLength = 0,
    this.quoteDepth = 0,
    this.listIndent = 0,
    this.listMarker = '',
    this.isFenceOpening = false,
    this.isFenceClosing = false,
    this.isContextDependent = false,
    this.contextSignature = '',
  });

  final int lineNumber;
  final NoteMarkdownLineKind kind;
  final String? fenceCharacter;
  final int fenceLength;
  final int quoteDepth;
  final int listIndent;
  final String listMarker;
  final bool isFenceOpening;
  final bool isFenceClosing;

  /// True when interpreting this line requires parser state from earlier
  /// lines (list/quote continuation, math, HTML, or another open container).
  final bool isContextDependent;

  /// Stable state fingerprint used by the reparse planner at convergence.
  final String contextSignature;

  bool get isInsideFence => kind == NoteMarkdownLineKind.fencedCode;
}

/// A conservative line-level state scanner. It deliberately does not attempt
/// to replace CommonMark parsing. Ambiguous container continuations are marked
/// context-dependent, and callers must use the full parser for such documents.
class NoteMarkdownStructuralIndex {
  NoteMarkdownStructuralIndex._(
    this.lineIndex,
    this.contexts,
    this.requiresFullParse,
  );

  factory NoteMarkdownStructuralIndex.build(String source) {
    final lineIndex = NoteMarkdownLineIndex.build(source);
    final rawLines = List<String>.generate(
      lineIndex.lineCount,
      lineIndex.textOf,
      growable: false,
    );
    final contexts = <NoteMarkdownLineContext>[];
    String? fenceCharacter;
    var fenceLength = 0;
    String? mathDelimiter;
    String? htmlTag;
    var htmlComment = false;
    var quoteDepth = 0;
    var listIndent = -1;
    var listContentIndent = 0;
    var listMarker = '';
    var previousWasQuote = false;
    var previousWasList = false;
    var requiresFullParse = false;

    final listMarkerPattern = RegExp(r'^( *)(?:([-+*])|(\d{1,9}[.)]))[ \t]+');
    final fencePattern = RegExp(r'^ {0,3}(\x60{3,}|~{3,})(.*)$');
    final quotePattern = RegExp(r'^(?: {0,3}>[ \t]?)+');
    // Over-classify HTML rather than risk a partial window inside a raw block.
    final htmlOpenPattern = RegExp(
      r'^ {0,3}<([a-zA-Z][a-zA-Z0-9-]*)\b',
      caseSensitive: false,
    );
    const voidHtmlTags = {
      'area',
      'base',
      'br',
      'col',
      'embed',
      'hr',
      'img',
      'input',
      'link',
      'meta',
      'param',
      'source',
      'track',
      'wbr',
    };

    for (var i = 0; i < rawLines.length; i++) {
      final line = rawLines[i];
      final trimmed = line.trim();
      final fence = fencePattern.firstMatch(line);

      if (fenceCharacter != null) {
        final marker = fence?.group(1);
        final closes =
            marker != null &&
            marker[0] == fenceCharacter &&
            marker.length >= fenceLength &&
            fence!.group(2)!.trim().isEmpty;
        contexts.add(
          NoteMarkdownLineContext(
            lineNumber: i,
            kind: NoteMarkdownLineKind.fencedCode,
            fenceCharacter: fenceCharacter,
            fenceLength: fenceLength,
            isFenceClosing: closes,
            isContextDependent: true,
            contextSignature: 'fence:$fenceCharacter:$fenceLength',
          ),
        );
        requiresFullParse = true;
        if (closes) {
          fenceCharacter = null;
          fenceLength = 0;
        }
        continue;
      }

      if (mathDelimiter != null) {
        final closes =
            trimmed == mathDelimiter ||
            (mathDelimiter == r'\[' && trimmed == r'\]') ||
            (mathDelimiter == r'\(' && trimmed == r'\)');
        contexts.add(
          NoteMarkdownLineContext(
            lineNumber: i,
            kind: NoteMarkdownLineKind.paragraph,
            isContextDependent: true,
            contextSignature: 'math:$mathDelimiter',
          ),
        );
        requiresFullParse = true;
        if (closes) mathDelimiter = null;
        continue;
      }

      if (htmlComment || htmlTag != null) {
        final closes = htmlComment
            ? line.contains('-->')
            : RegExp(
                r'</\s*' + htmlTag! + r'\s*>',
                caseSensitive: false,
              ).hasMatch(line);
        contexts.add(
          NoteMarkdownLineContext(
            lineNumber: i,
            kind: NoteMarkdownLineKind.htmlBlock,
            isContextDependent: true,
            contextSignature: htmlComment ? 'html:comment' : 'html:$htmlTag',
          ),
        );
        requiresFullParse = true;
        if (closes) {
          htmlComment = false;
          htmlTag = null;
        }
        continue;
      }

      if (fence != null) {
        fenceCharacter = fence.group(1)![0];
        fenceLength = fence.group(1)!.length;
        contexts.add(
          NoteMarkdownLineContext(
            lineNumber: i,
            kind: NoteMarkdownLineKind.fencedCode,
            fenceCharacter: fenceCharacter,
            fenceLength: fenceLength,
            isFenceOpening: true,
            isContextDependent: true,
            contextSignature: 'fence:$fenceCharacter:$fenceLength',
          ),
        );
        requiresFullParse = true;
        continue;
      }

      if (trimmed == r'$$' || trimmed == r'\[' || trimmed == r'\(') {
        mathDelimiter = trimmed;
        contexts.add(
          NoteMarkdownLineContext(
            lineNumber: i,
            kind: NoteMarkdownLineKind.paragraph,
            isContextDependent: true,
            contextSignature: 'math:$mathDelimiter',
          ),
        );
        requiresFullParse = true;
        continue;
      }

      if (trimmed.isEmpty) {
        // A blank line does not necessarily terminate a list: a following
        // indented block or same-level item can continue the list container.
        final next = i + 1 < rawLines.length ? rawLines[i + 1] : '';
        final nextList = listMarkerPattern.firstMatch(next);
        final nextIndent = RegExp(r'^( *)(\S)')
            .firstMatch(next)
            ?.group(1)!
            .length;
        final continuesList =
            listIndent >= 0 &&
            next.trim().isNotEmpty &&
            ((nextIndent != null && nextIndent >= listContentIndent) ||
                (nextList != null && nextList.group(1)!.length == listIndent));
        final contextDependent =
            quoteDepth > 0 || (listIndent >= 0 && continuesList);
        contexts.add(
          NoteMarkdownLineContext(
            lineNumber: i,
            kind: NoteMarkdownLineKind.blank,
            quoteDepth: quoteDepth,
            listIndent: listIndent < 0 ? 0 : listIndent,
            isContextDependent: contextDependent,
            contextSignature: _signature(
              quoteDepth,
              listIndent,
              listContentIndent,
              listMarker,
            ),
          ),
        );
        if (contextDependent) requiresFullParse = true;
        if (!continuesList) {
          listIndent = -1;
          listContentIndent = 0;
          listMarker = '';
        }
        // An unmarked line after a blank line is outside a blockquote in
        // CommonMark. The blank itself remains dependent on the prior quote.
        quoteDepth = 0;
        previousWasQuote = false;
        previousWasList = continuesList;
        continue;
      }

      final quote = quotePattern.firstMatch(line);
      if (quote != null) {
        quoteDepth = RegExp(r'>').allMatches(quote.group(0)!).length;
        final remainder = line.substring(quote.end);
        final callout = RegExp(
          r'^\[!(NOTE|TIP|IMPORTANT|WARNING|CAUTION)\]',
          caseSensitive: false,
        ).hasMatch(remainder.trimLeft());
        contexts.add(
          NoteMarkdownLineContext(
            lineNumber: i,
            kind: callout
                ? NoteMarkdownLineKind.callout
                : NoteMarkdownLineKind.blockquote,
            quoteDepth: quoteDepth,
            isContextDependent: true,
            contextSignature: 'quote:$quoteDepth',
          ),
        );
        requiresFullParse = true;
        previousWasQuote = true;
        previousWasList = false;
        continue;
      }

      final list = listMarkerPattern.firstMatch(line);
      if (list != null) {
        listIndent = list.group(1)!.length;
        listMarker = list.group(2) ?? list.group(3)!;
        listContentIndent =
            listIndent + list.group(0)!.length - list.group(1)!.length;
        contexts.add(
          NoteMarkdownLineContext(
            lineNumber: i,
            kind: NoteMarkdownLineKind.listItem,
            listIndent: listIndent,
            listMarker: listMarker,
            isContextDependent: true,
            contextSignature: _signature(
              quoteDepth,
              listIndent,
              listContentIndent,
              listMarker,
            ),
          ),
        );
        requiresFullParse = true;
        previousWasList = true;
        previousWasQuote = false;
        continue;
      }

      final leadingIndent = RegExp(r'^ *').firstMatch(line)!.group(0)!.length;
      final isIndentedContinuation =
          listIndent >= 0 && leadingIndent >= listContentIndent;
      final isLazyListContinuation =
          listIndent >= 0 &&
          leadingIndent <= listIndent &&
          previousWasList &&
          !RegExp(r'^ {0,3}(?:#{1,6}[ \t]|>|[-+*][ \t]|\d+[.)][ \t])')
              .hasMatch(line);
      final isLazyQuoteContinuation =
          previousWasQuote &&
          !RegExp(r'^ {0,3}(?:#{1,6}[ \t]|>|[-+*][ \t]|\d+[.)][ \t])')
              .hasMatch(line);
      if (isIndentedContinuation ||
          isLazyListContinuation ||
          isLazyQuoteContinuation) {
        contexts.add(
          NoteMarkdownLineContext(
            lineNumber: i,
            kind: NoteMarkdownLineKind.paragraph,
            quoteDepth: isLazyQuoteContinuation ? quoteDepth : 0,
            listIndent: listIndent < 0 ? 0 : listIndent,
            isContextDependent: true,
            contextSignature: _signature(
              isLazyQuoteContinuation ? quoteDepth : 0,
              listIndent,
              listContentIndent,
              listMarker,
            ),
          ),
        );
        requiresFullParse = true;
        previousWasQuote = isLazyQuoteContinuation;
        previousWasList = isIndentedContinuation || isLazyListContinuation;
        continue;
      }

      if (RegExp(r'^ {0,3}#{1,6}(?:[ \t]+|$)').hasMatch(line)) {
        contexts.add(
          NoteMarkdownLineContext(
            lineNumber: i,
            kind: NoteMarkdownLineKind.heading,
          ),
        );
        quoteDepth = 0;
        listIndent = -1;
        listContentIndent = 0;
        listMarker = '';
        previousWasQuote = false;
        previousWasList = false;
        continue;
      }

      if (RegExp(r'^ {0,3}(?:=+|-+)[ \t]*$').hasMatch(line) &&
          i > 0 &&
          rawLines[i - 1].trim().isNotEmpty) {
        contexts.add(
          NoteMarkdownLineContext(
            lineNumber: i,
            kind: NoteMarkdownLineKind.setextHeadingUnderline,
          ),
        );
        continue;
      }

      if (RegExp(
        r'^ {0,3}(?:(?:\*[ \t]*){3,}|(?:-[ \t]*){3,}|(?:_[ \t]*){3,})$',
      ).hasMatch(line)) {
        contexts.add(
          NoteMarkdownLineContext(
            lineNumber: i,
            kind: NoteMarkdownLineKind.thematicBreak,
          ),
        );
        quoteDepth = 0;
        listIndent = -1;
        listContentIndent = 0;
        listMarker = '';
        previousWasQuote = false;
        previousWasList = false;
        continue;
      }

      if (RegExp(r'^ {0,3}(?:<!--|</?[a-zA-Z])').hasMatch(line)) {
        final commentOpen = line.contains('<!--') && !line.contains('-->');
        final htmlOpen = htmlOpenPattern.firstMatch(line);
        final tag = htmlOpen?.group(1)?.toLowerCase();
        if (commentOpen) htmlComment = true;
        if (tag != null &&
            !voidHtmlTags.contains(tag) &&
            !line.trimRight().endsWith('/>') &&
            !RegExp(
              r'</\s*' + tag + r'\s*>',
              caseSensitive: false,
            ).hasMatch(line)) {
          htmlTag = tag;
        }
        contexts.add(
          NoteMarkdownLineContext(
            lineNumber: i,
            kind: NoteMarkdownLineKind.htmlBlock,
            isContextDependent: true,
            contextSignature: commentOpen
                ? 'html:comment'
                : 'html:${tag ?? 'block'}',
          ),
        );
        requiresFullParse = true;
        previousWasQuote = false;
        previousWasList = false;
        continue;
      }

      if (RegExp(r'^ {0,3}\|?.+\|.*$').hasMatch(line) &&
          i + 1 < rawLines.length &&
          RegExp(r'^ {0,3}\|?[ \t:|-]+\|?[ \t]*$').hasMatch(rawLines[i + 1]) &&
          rawLines[i + 1].contains('-')) {
        contexts.add(
          NoteMarkdownLineContext(
            lineNumber: i,
            kind: NoteMarkdownLineKind.tableCandidate,
            isContextDependent: true,
            contextSignature: 'table-candidate',
          ),
        );
        requiresFullParse = true;
        continue;
      }

      if (RegExp(r'^ {0,3}\|?[ \t:|-]+\|?[ \t]*$').hasMatch(line) &&
          line.contains('-') &&
          i > 0 &&
          rawLines[i - 1].contains('|')) {
        contexts.add(
          NoteMarkdownLineContext(
            lineNumber: i,
            kind: NoteMarkdownLineKind.tableCandidate,
            isContextDependent: true,
            contextSignature: 'table-candidate',
          ),
        );
        requiresFullParse = true;
        continue;
      }

      contexts.add(
        NoteMarkdownLineContext(
          lineNumber: i,
          kind: NoteMarkdownLineKind.paragraph,
        ),
      );
      previousWasQuote = false;
      previousWasList = false;
    }

    return NoteMarkdownStructuralIndex._(
      lineIndex,
      List<NoteMarkdownLineContext>.unmodifiable(contexts),
      requiresFullParse,
    );
  }

  final NoteMarkdownLineIndex lineIndex;
  final List<NoteMarkdownLineContext> contexts;

  /// True whenever the document contains constructs whose continuation state
  /// this lightweight scanner cannot safely serialize into a parse window.
  final bool requiresFullParse;

  NoteMarkdownLineContext contextAtOffset(int offset) =>
      contexts[lineIndex.lineNumberAt(offset)];

  static String _signature(
    int quoteDepth,
    int listIndent,
    int listContentIndent,
    String listMarker,
  ) => 'quote:$quoteDepth|list:$listIndent:$listContentIndent:$listMarker';

  /// Walks back to a definitely independent block boundary. If the preceding
  /// region is ambiguous, keep walking rather than starting inside a container.
  int safeBlockStartLine(int lineNumber) {
    var line = lineNumber.clamp(0, contexts.length - 1).toInt();
    while (line > 0) {
      final current = contexts[line];
      final previous = contexts[line - 1];
      if (previous.kind == NoteMarkdownLineKind.heading &&
          !previous.isContextDependent) {
        line--;
        break;
      }
      if (previous.kind == NoteMarkdownLineKind.blank &&
          !previous.isContextDependent) {
        break;
      }
      if (previous.kind == NoteMarkdownLineKind.thematicBreak &&
          !previous.isContextDependent) {
        break;
      }
      if (current.isContextDependent || previous.isContextDependent) {
        line--;
        continue;
      }
      if (previous.kind == NoteMarkdownLineKind.fencedCode ||
          previous.kind == NoteMarkdownLineKind.htmlBlock) {
        line--;
        continue;
      }
      line--;
    }
    return line;
  }
}
