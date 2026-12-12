/// Small, loss-conscious helpers for Obsidian-flavoured Markdown features that
/// are shared by Markdown projection and reference extraction.
class NoteMarkdownExtensions {
  NoteMarkdownExtensions._();

  static final RegExp _anchorLine = RegExp(
    r'^\^([A-Za-z][A-Za-z0-9-]{0,63})\s*$',
  );
  static final RegExp _footnoteDefinition = RegExp(
    r'^\[\^([^\]\r\n]+)\]:[ \t]*(.*)$',
  );
  static final RegExp _inlineFootnote = RegExp(r'\^\[([^\]\r\n]*)\]');
  static final RegExp _footnoteReference = RegExp(r'\[\^([^\]\r\n]+)\]');

  /// Removes an explicit anchor from the last non-empty line, if present.
  /// Fenced code is opaque: a `^id` line inside an open fence is not an anchor.
  static NoteAnchorSuffix? parseAnchorSuffix(String markdown) {
    final normalized = markdown.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    final lines = normalized.split('\n');
    var candidate = lines.length - 1;
    while (candidate >= 0 && lines[candidate].trim().isEmpty) {
      candidate--;
    }
    if (candidate < 0) return null;
    final match = _anchorLine.firstMatch(lines[candidate].trim());
    final lineOffset = lines
        .take(candidate)
        .fold<int>(0, (total, line) => total + line.length + 1);
    if (match == null ||
        _isInsideFence(lines, candidate) ||
        isInsideCommentAt(normalized, lineOffset)) {
      return null;
    }

    final id = match.group(1)!;
    final kept = lines.sublist(0, candidate);
    while (kept.isNotEmpty && kept.last.trim().isEmpty) {
      kept.removeLast();
    }
    return NoteAnchorSuffix(id: id, content: kept.join('\n'));
  }

  static bool isValidAnchorId(String value) =>
      RegExp(r'^[A-Za-z][A-Za-z0-9-]{0,63}$').hasMatch(value.trim());

  /// Parses one standard footnote definition, including indented continuation
  /// lines. This convenience entry point is retained for callers with a string.
  static NoteFootnoteDefinition? parseFootnoteDefinition(String markdown) {
    final lines = markdown
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .split('\n');
    return parseFootnoteDefinitionAt(lines, 0);
  }

  /// Parses a footnote directly from an existing line buffer.
  ///
  /// [consumedLines] is relative to [startIndex], so callers that already split
  /// a document can advance without joining and splitting the remaining tail
  /// on every parser iteration.
  static NoteFootnoteDefinition? parseFootnoteDefinitionAt(
    List<String> lines,
    int startIndex,
  ) {
    if (startIndex < 0 || startIndex >= lines.length) return null;
    final match = _footnoteDefinition.firstMatch(lines[startIndex]);
    if (match == null) return null;

    final body = <String>[match.group(2) ?? ''];
    var index = startIndex + 1;
    while (index < lines.length) {
      final line = lines[index];
      if (line.trim().isEmpty) {
        // A blank line is part of the definition only when followed by an
        // indented continuation. Otherwise it separates the next block.
        if (index + 1 < lines.length &&
            RegExp(r'^\s{2,}\S').hasMatch(lines[index + 1])) {
          body.add('');
          index++;
          continue;
        }
        break;
      }
      if (!RegExp(r'^\s{2,}').hasMatch(line)) break;
      body.add(line.replaceFirst(RegExp(r'^ {2,}|^\t'), ''));
      index++;
    }

    return NoteFootnoteDefinition(
      id: match.group(1)!.trim(),
      text: body.join('\n').trimRight(),
      consumedLines: index - startIndex,
    );
  }

  /// Returns a display-safe copy with `%%...%%` comments replaced by zero-width
  /// placeholders. Replacing characters rather than deleting them preserves UTF-16 offsets,
  /// so source selections and footnote positions remain aligned.
  /// Newlines are retained. An unclosed comment hides the remainder and is
  /// reported to the caller for a visible diagnostic.
  /// Returns comment ranges including their opening and closing `%%` markers.
  /// Markers inside inline/fenced code and escaped markers are not comments.
  /// Markdown code fences inside comments are ignored as well.
  static List<(int, int)> commentRanges(String source) =>
      _scanComments(source).ranges;

  static bool isInsideCommentAt(String source, int offset) => _containsOffset(
    commentRanges(source),
    offset.clamp(0, source.length).toInt(),
  );

  static NoteCommentStripResult stripComments(String source) {
    final scan = _scanComments(source);
    if (scan.ranges.isEmpty) {
      return NoteCommentStripResult(source, hasUnclosedComment: false);
    }

    final output = StringBuffer();
    var rangeIndex = 0;
    var index = 0;
    while (index < source.length) {
      while (rangeIndex < scan.ranges.length &&
          index >= scan.ranges[rangeIndex].$2) {
        rangeIndex++;
      }
      final inComment =
          rangeIndex < scan.ranges.length &&
          index >= scan.ranges[rangeIndex].$1 &&
          index < scan.ranges[rangeIndex].$2;
      final unit = source.codeUnitAt(index);
      if (inComment && unit != 0x0A && unit != 0x0D) {
        // Zero-width placeholders keep UTF-16 offsets stable for stored
        // text offsets without leaving visible comment-sized gaps.
        output.write('\u200B');
      } else if (inComment) {
        output.writeCharCode(unit);
      } else {
        output.write(source.substring(index, index + 1));
      }
      index++;
    }

    return NoteCommentStripResult(
      output.toString(),
      hasUnclosedComment: scan.hasUnclosedComment,
    );
  }

  static _CommentScanResult _scanComments(String source) {
    if (source.isEmpty || !source.contains('%%')) {
      return const _CommentScanResult([], false);
    }

    final ranges = <(int, int)>[];
    int? commentStart;
    String? fenceMarker;
    var fenceLength = 0;
    String? commentFenceMarker;
    var commentFenceLength = 0;
    int? inlineCodeLength;
    var index = 0;

    while (index < source.length) {
      final atLineStart = index == 0 || source.codeUnitAt(index - 1) == 0x0A;

      // Obsidian comments are opaque Markdown regions. A fenced block inside
      // a comment is still opaque, but its fence state is local to the comment:
      // it must not open/close a real code fence outside the comment. Backticks
      // in ordinary comment text are literal and cannot affect comment state.
      if (commentStart != null) {
        if (atLineStart) {
          final lineEnd = source.indexOf('\n', index);
          final end = lineEnd < 0 ? source.length : lineEnd;
          final trimmed = source.substring(index, end).trimLeft();
          if (commentFenceMarker != null) {
            final close = RegExp(
              '^${RegExp.escape(commentFenceMarker)}{$commentFenceLength,}\\s*\$',
            ).hasMatch(trimmed.trim());
            index = lineEnd < 0 ? source.length : lineEnd + 1;
            if (close) {
              commentFenceMarker = null;
              commentFenceLength = 0;
            }
            continue;
          }
          final opening = RegExp(r'^(`{3,}|~{3,})').firstMatch(trimmed);
          final nextLine = lineEnd < 0 ? source.length : lineEnd + 1;
          final marker = opening?.group(1);
          // Only a properly closed fence is opaque inside a comment. An
          // unmatched fence-looking line is ordinary comment text; treating
          // it as an open fence would swallow the actual %% comment closer.
          if (opening != null &&
              marker != null &&
              _hasMatchingFenceLine(
                source,
                nextLine,
                marker[0],
                marker.length,
              )) {
            commentFenceMarker = marker[0];
            commentFenceLength = marker.length;
            index = nextLine;
            continue;
          }
        }

        if (commentFenceMarker != null) {
          index++;
          continue;
        }
        if (source.startsWith('%%', index) && !_isEscapedAt(source, index)) {
          ranges.add((commentStart, index + 2));
          commentStart = null;
          commentFenceMarker = null;
          commentFenceLength = 0;
          index += 2;
        } else {
          index++;
        }
        continue;
      }

      // Outside comments, ordinary fenced and inline code remain opaque to
      // comment markers. Fences are recognized only at the beginning of a
      // line and only when an inline-code span is not open.
      if (atLineStart && inlineCodeLength == null) {
        final lineEnd = source.indexOf('\n', index);
        final end = lineEnd < 0 ? source.length : lineEnd;
        final trimmed = source.substring(index, end).trimLeft();
        if (fenceMarker != null) {
          final close = RegExp(
            '^${RegExp.escape(fenceMarker)}{$fenceLength,}\\s*\$',
          ).hasMatch(trimmed.trim());
          index = lineEnd < 0 ? source.length : lineEnd + 1;
          if (close) {
            fenceMarker = null;
            fenceLength = 0;
          }
          continue;
        }
        final opening = RegExp(r'^(`{3,}|~{3,})').firstMatch(trimmed);
        if (opening != null) {
          fenceMarker = opening.group(1)![0];
          fenceLength = opening.group(1)!.length;
          index = lineEnd < 0 ? source.length : lineEnd + 1;
          continue;
        }
      }

      if (fenceMarker != null) {
        index++;
        continue;
      }

      if (inlineCodeLength == null &&
          source.startsWith('%%', index) &&
          !_isEscapedAt(source, index)) {
        commentStart = index;
        index += 2;
        continue;
      }

      if (source.codeUnitAt(index) == 0x60 &&
          (inlineCodeLength != null || !_isEscapedAt(source, index))) {
        var end = index + 1;
        while (end < source.length && source.codeUnitAt(end) == 0x60) {
          end++;
        }
        final runLength = end - index;
        if (inlineCodeLength == null) {
          // An unmatched backtick is literal Markdown punctuation, not an
          // open code span. Do not let it suppress real comments later in
          // the document. A code span also cannot pair across a fenced block.
          if (_hasMatchingInlineCodeRun(source, end, runLength)) {
            inlineCodeLength = runLength;
          }
        } else if (inlineCodeLength == runLength) {
          inlineCodeLength = null;
        }
        index = end;
        continue;
      }
      index++;
    }

    final unclosed = commentStart != null;
    if (commentStart != null) ranges.add((commentStart, source.length));
    return _CommentScanResult(List.unmodifiable(ranges), unclosed);
  }

  /// Finds inline footnote markers and references outside inline code spans.
  static List<NoteInlineFootnoteToken> extractInlineFootnotes(String source) {
    final visibleSource = stripComments(source).text;
    // Use the original text to find fences so fake fences inside comments do
    // not hide visible footnotes that follow the comment.
    final ranges = codeRanges(source);
    final tokens = <NoteInlineFootnoteToken>[];
    for (final match in _inlineFootnote.allMatches(visibleSource)) {
      if (_containsOffset(ranges, match.start) ||
          _isEscapedAt(visibleSource, match.start))
        continue;
      tokens.add(
        NoteInlineFootnoteToken(
          start: match.start,
          end: match.end,
          content: match.group(1) ?? '',
          isInline: true,
        ),
      );
    }
    for (final match in _footnoteReference.allMatches(visibleSource)) {
      if (_containsOffset(ranges, match.start) ||
          _isEscapedAt(visibleSource, match.start))
        continue;
      tokens.add(
        NoteInlineFootnoteToken(
          start: match.start,
          end: match.end,
          content: match.group(1) ?? '',
          isInline: false,
        ),
      );
    }
    tokens.sort((left, right) => left.start.compareTo(right.start));
    return List.unmodifiable(tokens);
  }

  static bool _hasMatchingFenceLine(
    String source,
    int start,
    String marker,
    int minimumLength,
  ) {
    var lineStart = start;
    final closingPattern = RegExp(
      '^${RegExp.escape(marker)}{$minimumLength,}\\s*\$',
    );
    while (lineStart < source.length) {
      final lineEnd = source.indexOf('\n', lineStart);
      final end = lineEnd < 0 ? source.length : lineEnd;
      final line = source.substring(lineStart, end).trimLeft().trim();
      if (closingPattern.hasMatch(line)) return true;
      if (lineEnd < 0) break;
      lineStart = lineEnd + 1;
    }
    return false;
  }

  static bool _isInsideFence(List<String> lines, int targetLine) {
    final prefix = lines.take(targetLine + 1).join('\n');
    final comments = commentRanges(prefix);
    String? fenceMarker;
    var fenceLength = 0;
    var offset = 0;
    for (var index = 0; index < targetLine; index++) {
      if (_containsOffset(comments, offset)) {
        offset += lines[index].length + 1;
        continue;
      }
      final line = lines[index].trimLeft();
      if (fenceMarker == null) {
        final open = RegExp(r'^(`{3,}|~{3,})').firstMatch(line);
        if (open != null) {
          fenceMarker = open.group(1)![0];
          fenceLength = open.group(1)!.length;
        }
      } else {
        final close = RegExp(
          '^${RegExp.escape(fenceMarker)}{$fenceLength,}\\s*\$',
        ).firstMatch(line.trim());
        if (close != null) {
          fenceMarker = null;
          fenceLength = 0;
        }
      }
      offset += lines[index].length + 1;
    }
    return fenceMarker != null;
  }

  static List<(int, int)> _fencedCodeRanges(
    String text, {
    List<(int, int)> ignoredRanges = const [],
  }) {
    final ranges = <(int, int)>[];
    final lines = text.split('\n');
    var offset = 0;
    String? marker;
    var markerLength = 0;
    var start = 0;
    for (var index = 0; index < lines.length; index++) {
      final line = lines[index];
      final lineWithEndingLength =
          line.length + (index < lines.length - 1 ? 1 : 0);
      final trimmed = line.trimLeft();
      // A fence-looking line inside an Obsidian comment is comment content,
      // not a Markdown code fence.
      if (_containsOffset(ignoredRanges, offset)) {
        offset += lineWithEndingLength;
        continue;
      }
      if (marker == null) {
        final open = RegExp(r'^(`{3,}|~{3,})').firstMatch(trimmed);
        if (open != null) {
          marker = open.group(1)![0];
          markerLength = open.group(1)!.length;
          start = offset;
        }
      } else {
        final close = RegExp('^${RegExp.escape(marker)}{$markerLength,}\\s*\$')
            .firstMatch(trimmed.trim());
        if (close != null) {
          ranges.add((start, offset + lineWithEndingLength));
          marker = null;
          markerLength = 0;
        }
      }
      offset += lineWithEndingLength;
    }
    if (marker != null) ranges.add((start, text.length));
    return ranges;
  }

  static List<(int, int)> _inlineCodeRanges(
    String text, {
    List<(int, int)> fencedCodeRanges = const [],
    List<(int, int)> ignoredRanges = const [],
  }) {
    final ranges = <(int, int)>[];
    var index = 0;
    int? openLength;
    var openStart = -1;
    while (index < text.length) {
      if (_containsOffset(fencedCodeRanges, index) ||
          _containsOffset(ignoredRanges, index)) {
        // Inline code cannot pair through a fenced code block or an Obsidian
        // comment. Both are opaque regions for inline tokenization.
        openLength = null;
        openStart = -1;
        index++;
        continue;
      }
      if (text.codeUnitAt(index) != 0x60 ||
          (openLength == null && _isEscapedAt(text, index))) {
        index++;
        continue;
      }
      var end = index + 1;
      while (end < text.length && text.codeUnitAt(end) == 0x60) {
        end++;
      }
      final length = end - index;
      if (openLength == null) {
        // Treat an unmatched backtick run as literal punctuation. This keeps
        // later WikiLinks/tags visible when a note contains a stray delimiter.
        if (_hasMatchingInlineCodeRun(text, end, length)) {
          openLength = length;
          openStart = index;
        }
      } else if (length == openLength) {
        ranges.add((openStart, end));
        openLength = null;
        openStart = -1;
      }
      index = end;
    }
    return ranges;
  }

  /// Returns source ranges occupied by inline and fenced code spans.
  static List<(int, int)> codeRanges(String text) {
    final comments = commentRanges(text);
    final fenced = _fencedCodeRanges(text, ignoredRanges: comments);
    return List.unmodifiable([
      ..._inlineCodeRanges(
        text,
        fencedCodeRanges: fenced,
        ignoredRanges: comments,
      ),
      ...fenced,
    ]);
  }

  static bool _hasMatchingInlineCodeRun(
    String source,
    int start,
    int runLength,
  ) {
    var index = start;
    while (index < source.length) {
      final atLineStart = index == 0 || source.codeUnitAt(index - 1) == 0x0A;
      if (atLineStart) {
        final lineEnd = source.indexOf('\n', index);
        final end = lineEnd < 0 ? source.length : lineEnd;
        final trimmed = source.substring(index, end).trimLeft();
        // Do not match an opener with a delimiter that happens to occur in a
        // fenced block later in the file.
        if (RegExp(r'^(`{3,}|~{3,})').hasMatch(trimmed)) return false;
      }
      // This scan is looking for a matching closer, so backslash escaping
      // does not suppress a backtick once we are inside an existing code span.
      if (source.codeUnitAt(index) != 0x60) {
        index++;
        continue;
      }
      var end = index + 1;
      while (end < source.length && source.codeUnitAt(end) == 0x60) {
        end++;
      }
      if (end - index == runLength) return true;
      index = end;
    }
    return false;
  }

  /// True when [offset] falls inside Markdown inline or fenced code.
  static bool isInsideCodeAt(String text, int offset) =>
      isOffsetInsideCodeRanges(codeRanges(text), offset);

  static bool isOffsetInsideCodeRanges(List<(int, int)> ranges, int offset) =>
      _containsOffset(ranges, offset);

  static bool _containsOffset(List<(int, int)> ranges, int offset) =>
      ranges.any((range) => offset >= range.$1 && offset < range.$2);

  static bool _isEscapedAt(String text, int index) {
    var slashes = 0;
    for (
      var cursor = index - 1;
      cursor >= 0 && text.codeUnitAt(cursor) == 0x5C;
      cursor--
    ) {
      slashes++;
    }
    return slashes.isOdd;
  }
}

class _CommentScanResult {
  const _CommentScanResult(this.ranges, this.hasUnclosedComment);
  final List<(int, int)> ranges;
  final bool hasUnclosedComment;
}

class NoteAnchorSuffix {
  const NoteAnchorSuffix({required this.id, required this.content});
  final String id;
  final String content;
}

class NoteFootnoteDefinition {
  const NoteFootnoteDefinition({
    required this.id,
    required this.text,
    required this.consumedLines,
  });
  final String id;
  final String text;
  final int consumedLines;
}

class NoteCommentStripResult {
  const NoteCommentStripResult(this.text, {required this.hasUnclosedComment});
  final String text;
  final bool hasUnclosedComment;
}

class NoteInlineFootnoteToken {
  const NoteInlineFootnoteToken({
    required this.start,
    required this.end,
    required this.content,
    required this.isInline,
  });
  final int start;
  final int end;
  final String content;
  final bool isInline;
}
