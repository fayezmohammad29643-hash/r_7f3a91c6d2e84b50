import '../../editor/note_markdown_document_controller.dart';
import '../../note_markdown_ast.dart';
import 'note_markdown_callout_model.dart';

/// Builds exact source mappings for parsed callout AST nodes.
abstract final class NoteMarkdownCalloutParser {
  static final RegExp _headerPattern = RegExp(
    r'^([ \t]*>[ \t]*)(\[!)([A-Za-z][A-Za-z0-9_-]*)(\])([+-])?([ \t]+)?(.*)$',
  );
  static final RegExp _outerQuotePrefix = RegExp(r'^([ \t]*>[ \t]?)');

  static NoteMarkdownCalloutModel parse({
    required NoteMarkdownDocumentState state,
    required NoteMarkdownNode node,
    NoteMarkdownSourceRange? sourceRange,
  }) {
    if (node.type != NoteMarkdownNodeType.callout) {
      throw const FormatException(
        'The selected Markdown node is not a callout.',
      );
    }
    final range = sourceRange ?? node.range;
    final source = state.source;
    if (range.start < 0 ||
        range.end < range.start ||
        range.end > source.length) {
      throw const FormatException('The callout source range is invalid.');
    }

    final raw = source.substring(range.start, range.end);
    final physicalLines = _splitPhysicalLines(raw, range.start);
    if (physicalLines.isEmpty) {
      throw const FormatException('The callout source is empty.');
    }

    final header = physicalLines.first;
    final match = _headerPattern.firstMatch(header.text);
    if (match == null) {
      throw const FormatException(
        'The callout header is not a supported blockquote form.',
      );
    }

    final type = match.group(3)!;
    final fold = match.group(5) ?? '';
    final separator = match.group(6) ?? '';
    final title = (match.group(7) ?? '').trim();
    final typeStart = header.start + match.start(3);
    final typeEnd = header.start + match.end(3);
    final titleStart = header.start +
        (match.group(7) == null ? header.text.length : match.start(7));
    final titleEnd = header.start +
        (match.group(7) == null ? header.text.length : match.end(7));

    final lines = physicalLines.skip(1).toList();
    // A terminal empty parser record represents the final line ending, not a
    // separate empty Markdown body line.
    if (raw.endsWith('\n') &&
        lines.isNotEmpty &&
        lines.last.text.isEmpty &&
        lines.last.lineEnding.isEmpty) {
      lines.removeLast();
    }

    final bodyLines = <NoteMarkdownCalloutBodyLine>[];
    for (final line in lines) {
      final prefix = _outerQuotePrefix.firstMatch(line.text)?.group(1) ?? '';
      final prefixEnd = line.start + prefix.length;
      final contentEnd = line.start + line.text.length;
      bodyLines.add(
        NoteMarkdownCalloutBodyLine(
          lineRange: NoteMarkdownSourceRange(
            line.start,
            contentEnd + line.lineEnding.length,
          ),
          prefixRange: NoteMarkdownSourceRange(line.start, prefixEnd),
          contentRange: NoteMarkdownSourceRange(prefixEnd, contentEnd),
          prefix: prefix,
          content: line.text.substring(prefix.length),
          lineEnding: line.lineEnding,
        ),
      );
    }

    final bodyNewline = lines
        .map((line) => line.lineEnding)
        .firstWhere((value) => value.isNotEmpty, orElse: () => '\n');
    final newline = header.lineEnding.isNotEmpty
        ? header.lineEnding
        : bodyNewline;
    final bodyStart =
        range.start + header.text.length + header.lineEnding.length;
    final headerLength = header.text.length + header.lineEnding.length;
    final bodyRaw = raw.substring(headerLength.clamp(0, raw.length).toInt());

    return NoteMarkdownCalloutModel(
      sourceRange: range,
      rawSource: raw,
      bodyRaw: bodyRaw,
      calloutType: type,
      title: title,
      isCollapsible: fold.isNotEmpty,
      initiallyExpanded: fold == '+',
      headerRange: NoteMarkdownSourceRange(
        header.start,
        header.start + header.text.length,
      ),
      typeRange: NoteMarkdownSourceRange(typeStart, typeEnd),
      titleRange: NoteMarkdownSourceRange(titleStart, titleEnd),
      bodyRange: NoteMarkdownSourceRange(bodyStart, range.end),
      headerPrefix: match.group(1)!,
      titleSeparator: separator,
      headerLineEnding: header.lineEnding,
      bodyLines: List.unmodifiable(bodyLines),
      lineEnding: newline,
      hasFinalLineEnding: raw.endsWith('\n') || raw.endsWith('\r'),
    );
  }

  static List<_PhysicalLine> _splitPhysicalLines(
    String source,
    int offset,
  ) {
    if (source.isEmpty) return const [];
    final result = <_PhysicalLine>[];
    var start = 0;
    while (start < source.length) {
      final newline = source.indexOf('\n', start);
      if (newline < 0) {
        final text = source.substring(start);
        final hasCarriageReturn = text.endsWith('\r');
        result.add(
          _PhysicalLine(
            start: offset + start,
            text: hasCarriageReturn
                ? text.substring(0, text.length - 1)
                : text,
            lineEnding: hasCarriageReturn ? '\r' : '',
          ),
        );
        start = source.length;
      } else {
        var contentEnd = newline;
        var ending = '\n';
        if (contentEnd > start &&
            source.codeUnitAt(contentEnd - 1) == 13) {
          contentEnd--;
          ending = '\r\n';
        }
        result.add(
          _PhysicalLine(
            start: offset + start,
            text: source.substring(start, contentEnd),
            lineEnding: ending,
          ),
        );
        start = newline + 1;
        if (start == source.length) {
          result.add(
            _PhysicalLine(
              start: offset + start,
              text: '',
              lineEnding: '',
            ),
          );
        }
      }
    }
    return result;
  }
}

class _PhysicalLine {
  const _PhysicalLine({
    required this.start,
    required this.text,
    required this.lineEnding,
  });

  final int start;
  final String text;
  final String lineEnding;
}
