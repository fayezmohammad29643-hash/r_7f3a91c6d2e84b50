import 'note_markdown_table_model.dart';

/// One serialized cell value plus its source-to-output UTF-16 offset map.
class NoteMarkdownTableCellSerialization {
  NoteMarkdownTableCellSerialization({
    required this.source,
    required List<int> sourceOffsetMap,
  }) : sourceOffsetMap = List<int>.unmodifiable(sourceOffsetMap) {
    if (this.sourceOffsetMap.isEmpty) {
      throw ArgumentError.value(sourceOffsetMap, 'sourceOffsetMap');
    }
  }

  final String source;
  final List<int> sourceOffsetMap;

  int mapOffset(int sourceOffset) {
    final safeOffset = sourceOffset
        .clamp(0, sourceOffsetMap.length - 1)
        .toInt();
    return sourceOffsetMap[safeOffset];
  }
}

/// Serializes a validated pipe-table model into the Markdown source consumed
/// by the existing parser. The Markdown document remains the sole source of
/// truth; this class only produces source replacements.
class NoteMarkdownTableSerializer {
  const NoteMarkdownTableSerializer();

  String serializeModel(NoteMarkdownTableModel model) {
    _requireMarkdownTable(model);
    return serializeRows(
      rows: [
        for (final row in model.rows)
          [for (final cell in row.cells) cell.source],
      ],
      columnAlignments: model.columnAlignments,
      lineEnding: lineEndingFor(model),
    );
  }

  /// Serializes table rows and regenerates the mandatory header separator.
  ///
  /// Input cells are Markdown source fragments, not rendered/plain text.
  /// Pipes and line breaks are normalized so each physical table row remains
  /// one source line while retaining the cell's Markdown meaning.
  String serializeRows({
    required List<List<String>> rows,
    required List<NoteMarkdownTableAlignment> columnAlignments,
    String lineEnding = '\n',
  }) {
    if (lineEnding != '\n' && lineEnding != '\r\n') {
      throw ArgumentError.value(lineEnding, 'lineEnding');
    }
    if (rows.isEmpty ||
        columnAlignments.isEmpty ||
        rows.any((row) => row.length != columnAlignments.length)) {
      throw StateError('A table requires a header and equal-width rows.');
    }

    final normalizedRows = [
      for (final row in rows)
        [for (final cell in row) serializeCellContent(cell)],
    ];
    final separator = [
      for (final alignment in columnAlignments)
        switch (alignment) {
          NoteMarkdownTableAlignment.left => ':---',
          NoteMarkdownTableAlignment.center => ':---:',
          NoteMarkdownTableAlignment.right => '---:',
          NoteMarkdownTableAlignment.defaultAlignment => '---',
        },
    ];
    return [
      _row(normalizedRows.first),
      _row(separator),
      ...normalizedRows.skip(1).map(_row),
    ].join(lineEnding);
  }

  /// Converts user-authored cell content to one physical Markdown table cell.
  ///
  /// Unescaped pipes outside matching code spans are escaped. Already-escaped
  /// pipes and pipes inside matching backtick spans remain unchanged.
  /// Newlines become the engine-supported, attribute-free `<br>` extension;
  /// line breaks inside code spans follow CommonMark's space normalization.
  String serializeCellContent(String source) =>
      serializeCellContentWithOffsets(source).source;

  /// Serializes cell content and retains a mapping from every source UTF-16
  /// boundary to its serialized UTF-16 boundary.
  ///
  /// The mapping lets the unified document TextField keep its caret/selection
  /// accurate when a typed pipe gains an escape or a newline becomes `<br>`.
  NoteMarkdownTableCellSerialization serializeCellContentWithOffsets(
    String source,
  ) {
    final output = StringBuffer();
    final offsetMap = List<int>.filled(source.length + 1, 0);
    var codeTicks = 0;
    var index = 0;

    while (index < source.length) {
      final unit = source.codeUnitAt(index);
      if (unit == 13 || unit == 10) {
        final outputStart = output.length;
        offsetMap[index] = outputStart;
        if (unit == 13 &&
            index + 1 < source.length &&
            source.codeUnitAt(index + 1) == 10) {
          offsetMap[index + 1] = outputStart;
          index += 2;
        } else {
          index++;
        }
        output.write(codeTicks == 0 ? '<br>' : ' ');
        offsetMap[index] = output.length;
        continue;
      }

      if (unit == 96 && !_isEscaped(source, index)) {
        var runEnd = index + 1;
        while (runEnd < source.length && source.codeUnitAt(runEnd) == 96) {
          runEnd++;
        }
        final runLength = runEnd - index;
        if (codeTicks == 0) {
          if (_hasMatchingBacktickRun(source, runEnd, runLength)) {
            codeTicks = runLength;
          }
        } else if (runLength == codeTicks) {
          codeTicks = 0;
        }
        final outputStart = output.length;
        for (var boundary = index; boundary <= runEnd; boundary++) {
          offsetMap[boundary] = outputStart + boundary - index;
        }
        output.write(source.substring(index, runEnd));
        index = runEnd;
        offsetMap[index] = output.length;
        continue;
      }

      offsetMap[index] = output.length;
      if (unit == 124 && codeTicks == 0 && !_isEscaped(source, index)) {
        output.write('\\|');
      } else {
        output.write(source.substring(index, index + 1));
      }
      index++;
      offsetMap[index] = output.length;
    }

    offsetMap[source.length] = output.length;
    return NoteMarkdownTableCellSerialization(
      source: output.toString(),
      sourceOffsetMap: offsetMap,
    );
  }

  /// Keeps the existing table's newline convention when a structural edit
  /// replaces the table range.
  String lineEndingFor(NoteMarkdownTableModel model) {
    _requireMarkdownTable(model);
    final tableSource = model.source.substring(
      model.sourceRange.start,
      model.sourceRange.end,
    );
    return tableSource.contains('\r\n') ? '\r\n' : '\n';
  }

  String _row(List<String> cells) => '| ${cells.join(' | ')} |';

  bool _isEscaped(String source, int offset) {
    var slashCount = 0;
    for (
      var index = offset - 1;
      index >= 0 && source.codeUnitAt(index) == 92;
      index--
    ) {
      slashCount++;
    }
    return slashCount.isOdd;
  }

  bool _hasMatchingBacktickRun(String source, int start, int expectedLength) {
    var index = start;
    while (index < source.length) {
      if (source.codeUnitAt(index) != 96 || _isEscaped(source, index)) {
        index++;
        continue;
      }
      var runEnd = index + 1;
      while (runEnd < source.length && source.codeUnitAt(runEnd) == 96) {
        runEnd++;
      }
      if (runEnd - index == expectedLength) return true;
      index = runEnd;
    }
    return false;
  }

  void _requireMarkdownTable(NoteMarkdownTableModel model) {
    if (model.sourceKind != NoteMarkdownTableSourceKind.markdown) {
      throw UnsupportedError(
        'Pipe-table serialization is not supported for HTML tables.',
      );
    }
    if (model.rows.isEmpty || model.columnCount == 0 || !model.hasHeader) {
      throw StateError(
        'The table must contain a header and at least one column.',
      );
    }
  }
}
