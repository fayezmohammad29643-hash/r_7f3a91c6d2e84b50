/// UTF-16 line index and lightweight block context for incremental Markdown
/// parsing. This index is metadata, not an AST or a semantic parser.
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
  bool get isInsideFence => kind == NoteMarkdownLineKind.fencedCode;
}

/// Conservative block classifier. The full Markdown parser stays authoritative.
class NoteMarkdownStructuralIndex {
  NoteMarkdownStructuralIndex._(this.lineIndex, this.contexts);
  factory NoteMarkdownStructuralIndex.build(String source) {
    final lineIndex = NoteMarkdownLineIndex.build(source);
    final rawLines = List<String>.generate(
      lineIndex.lineCount,
      lineIndex.textOf,
      growable: false,
    );
    final contexts = <NoteMarkdownLineContext>[];
    String? fenceCharacter;
    var fenceLength = 0, quoteDepth = 0, listIndent = 0;
    for (var i = 0; i < rawLines.length; i++) {
      final line = rawLines[i];
      final fence = RegExp(r'^ {0,3}(\x60{3,}|~{3,})(.*)$').firstMatch(line);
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
          ),
        );
        if (closes) {
          fenceCharacter = null;
          fenceLength = 0;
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
          ),
        );
        continue;
      }
      if (line.trim().isEmpty) {
        contexts.add(
          NoteMarkdownLineContext(
            lineNumber: i,
            kind: NoteMarkdownLineKind.blank,
          ),
        );
        quoteDepth = 0;
        listIndent = 0;
        continue;
      }
      final quote = RegExp(r'^(?: {0,3}>[ \t]?)+').firstMatch(line);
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
          ),
        );
        continue;
      }
      final list = RegExp(r'^( *)(?:([-+*])|(\d{1,9}[.)]))[ \t]+')
          .firstMatch(line);
      if (list != null) {
        listIndent = list.group(1)!.length;
        contexts.add(
          NoteMarkdownLineContext(
            lineNumber: i,
            kind: NoteMarkdownLineKind.listItem,
            listIndent: listIndent,
            listMarker: list.group(2) ?? list.group(3)!,
          ),
        );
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
        listIndent = 0;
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
        listIndent = 0;
        continue;
      }
      if (RegExp(r'^ {0,3}(?:<!--|</?[a-zA-Z])').hasMatch(line)) {
        contexts.add(
          NoteMarkdownLineContext(
            lineNumber: i,
            kind: NoteMarkdownLineKind.htmlBlock,
          ),
        );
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
          ),
        );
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
          ),
        );
        continue;
      }
      contexts.add(
        NoteMarkdownLineContext(
          lineNumber: i,
          kind: NoteMarkdownLineKind.paragraph,
          quoteDepth: quoteDepth,
          listIndent: listIndent,
        ),
      );
    }
    return NoteMarkdownStructuralIndex._(
      lineIndex,
      List<NoteMarkdownLineContext>.unmodifiable(contexts),
    );
  }
  final NoteMarkdownLineIndex lineIndex;
  final List<NoteMarkdownLineContext> contexts;
  NoteMarkdownLineContext contextAtOffset(int offset) =>
      contexts[lineIndex.lineNumberAt(offset)];

  /// Initial boundary only; context convergence must decide where to stop.
  int safeBlockStartLine(int lineNumber) {
    var line = lineNumber.clamp(0, contexts.length - 1).toInt();
    while (line > 0) {
      final current = contexts[line], previous = contexts[line - 1];
      if (previous.kind == NoteMarkdownLineKind.heading) {
        line--;
        break;
      }
      if (previous.kind == NoteMarkdownLineKind.blank ||
          previous.kind == NoteMarkdownLineKind.fencedCode ||
          previous.kind == NoteMarkdownLineKind.thematicBreak)
        break;
      if (current.kind == NoteMarkdownLineKind.fencedCode &&
          current.isFenceOpening)
        break;
      line--;
    }
    return line;
  }
}
