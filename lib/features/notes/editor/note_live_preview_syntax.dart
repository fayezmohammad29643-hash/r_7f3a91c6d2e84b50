import '../models/note_block.dart';

/// Markdown syntax helpers used by the cursor-sensitive Live Preview editor.
///
/// The helpers intentionally operate on the existing NoteBlock model. They do
/// not introduce a second persisted document format or change the Supabase
/// schema. Markdown markers are a temporary editing projection; the canonical
/// block text and marks remain the values saved by the application.
class NoteLivePreviewSyntax {
  const NoteLivePreviewSyntax._();

  /// Returns the block marker that should be exposed while the caret is inside
  /// a text block. Paragraphs and embeds have no line prefix here.
  static String blockPrefix(NoteBlock block) {
    switch (block.type) {
      case 'heading':
        final level = _asInt(block.data['level']).clamp(1, 6).toInt();
        return '${List<String>.filled(level, '#').join()} ';
      case 'bullet':
        return '${_indentPrefix(block)}- ';
      case 'numbered':
        return '${_indentPrefix(block)}1. ';
      case 'checklist':
        return '${_indentPrefix(block)}${block.data['checked'] == true ? '- [x] ' : '- [ ] '}';
      case 'quote':
        return '${_indentPrefix(block)}> ';
      case 'code':
        final language = block.data['code_language']?.toString().trim() ?? '';
        return '${_codeFence(block)}$language\n';
      case 'footnote_definition':
        final label = (block.data['label'] ??
                block.data['reference'] ??
                block.data['footnote_id'] ??
                block.id)
            .toString();
        return '[^$label]: ';
      default:
        return '';
    }
  }

  /// Closing fence for code blocks. It is inserted before the Quill-owned
  /// trailing newline so the editor still keeps the code block as one element.
  static String blockSuffix(NoteBlock block) =>
      block.type == 'code' ? '\n${_codeFence(block)}' : '';

  static String _codeFence(NoteBlock block) {
    final preferred = block.data['code_fence']?.toString() ?? '```';
    final marker = preferred.startsWith('~') ? '~' : '`';
    final preferredLength = preferred.length.clamp(3, 12).toInt();
    final longestRun = RegExp(marker == '`' ? r'`+' : r'~+')
        .allMatches(block.data['text']?.toString() ?? '')
        .map((match) => match.group(0)!.length)
        .fold<int>(0, (a, b) => a > b ? a : b);
    return List<String>.filled(
      preferredLength > longestRun ? preferredLength : longestRun + 1,
      marker,
    ).join();
  }

  /// Returns the Markdown delimiter pair for the most specific inline mark
  /// containing [caretOffset]. Offsets are measured in the block's plain text.
  static NoteInlineSyntax? activeInlineSyntax(
    NoteBlock block,
    int caretOffset,
  ) {
    final rawMarks = block.data['marks'];
    if (rawMarks is! List) return null;

    final candidates = <Map<String, dynamic>>[];
    for (final raw in rawMarks) {
      if (raw is! Map) continue;
      final mark = raw.map((key, value) => MapEntry(key.toString(), value));
      final start = _asInt(mark['start']);
      final end = _asInt(mark['end']);
      if (start < 0 || end <= start || caretOffset < start || caretOffset > end) {
        continue;
      }
      if (_inlineTokens(mark) != null) candidates.add(mark);
    }
    if (candidates.isEmpty) return null;
    candidates.sort((left, right) {
      final leftLength = _asInt(left['end']) - _asInt(left['start']);
      final rightLength = _asInt(right['end']) - _asInt(right['start']);
      return leftLength.compareTo(rightLength);
    });
    final selected = candidates.first;
    final tokens = _inlineTokens(selected);
    if (tokens == null) return null;
    return NoteInlineSyntax(
      start: _asInt(selected['start']),
      end: _asInt(selected['end']),
      open: tokens.$1,
      close: tokens.$2,
      attributes: Map<String, dynamic>.unmodifiable(selected),
    );
  }

  /// Markdown delimiters used by rich embed editors while the embed is active.
  static String richEmbedSource(String type, String source) {
    switch (type) {
      case 'math':
        return '\$\$\n$source\n\$\$';
      case 'diagram':
      case 'chart':
        return '```mermaid\n$source\n```';
      case 'properties':
        return '---\n$source\n---';
      default:
        return source;
    }
  }

  /// Removes only the wrapper belonging to [type]. Other user text is retained
  /// verbatim, including unmatched or intentionally typed Markdown markers.
  static String stripRichEmbedSource(String type, String source) {
    switch (type) {
      case 'math':
        return source
            .replaceFirst(RegExp(r'^\s*\$\$\s*\n?'), '')
            .replaceFirst(RegExp(r'\n?\s*\$\$\s*$'), '');
      case 'diagram':
      case 'chart':
        return source
            .replaceFirst(RegExp(r'^\s*```[A-Za-z0-9_-]*\s*\n'), '')
            .replaceFirst(RegExp(r'\n?\s*```\s*$'), '');
      case 'properties':
        return source
            .replaceFirst(RegExp(r'^\s*---\s*\n'), '')
            .replaceFirst(RegExp(r'\n---\s*$'), '');
      default:
        return source;
    }
  }

  /// Serializes a complex NoteBlock as the temporary Markdown source shown
  /// inside the primary Quill document while the block is being edited.
  /// The original NoteBlock remains the canonical persisted representation.
  static String embedSource(NoteBlock block) {
    final data = block.data;
    switch (block.type) {
      case 'callout':
        return calloutSource(block);
      case 'math':
      case 'diagram':
      case 'chart':
      case 'properties':
        final key = switch (block.type) {
          'math' => 'latex',
          'properties' => 'properties_source',
          _ => 'source',
        };
        return richEmbedSource(
          block.type,
          data[key]?.toString() ?? data['text']?.toString() ?? '',
        );
      case 'table':
        final rawRows = data['table_rows'];
        final rows = rawRows is List
            ? rawRows
                .map((row) => row is List
                    ? row.map((cell) => cell?.toString() ?? '').toList()
                    : <String>[])
                .toList()
            : <List<String>>[];
        return markdownTableSource(
          rows,
          hasHeader: data['table_has_header'] == true,
        );
      case 'link':
        final label = data['text']?.toString() ?? '';
        final url = data['url']?.toString() ?? '';
        return '[$label]($url)';
      case 'tags':
        final rawTags = data['tags'];
        if (rawTags is List) {
          return rawTags.map((tag) => '#$tag').join(' ');
        }
        return data['text']?.toString() ?? '';
      case 'page_link':
      case 'note_embed':
        final title = data['target_page_title']?.toString().trim() ??
            data['text']?.toString().trim() ?? '';
        final heading = data['wiki_heading']?.toString().trim() ?? '';
        final alias = data['text']?.toString().trim() ?? '';
        final destination = heading.isEmpty ? title : '$title#$heading';
        final aliasSuffix = alias.isEmpty || alias == title ? '' : '|$alias';
        final linked = '[[$destination$aliasSuffix]]';
        return block.type == 'note_embed' ? '!$linked' : linked;
      default:
        return data['source']?.toString() ??
            data['text']?.toString() ??
            data.entries
                .where((entry) => !entry.key.startsWith('_'))
                .map((entry) => '${entry.key}: ${entry.value}')
                .join('\n');
    }
  }

  /// Applies edited Markdown source to a copy of the original block. All
  /// fields not represented by Markdown are deliberately retained.
  static Map<String, dynamic> projectEmbedSource(
    NoteBlock block,
    String source,
  ) {
    final data = Map<String, dynamic>.from(block.data);
    switch (block.type) {
      case 'callout':
        final parsed = parseCalloutSource(source, fallback: data);
        final previousType = data['callout_type']?.toString().toLowerCase() ?? 'note';
        final nextType = parsed['callout_type']?.toString().toLowerCase() ?? 'note';
        if (previousType != nextType) {
          parsed['callout_icon'] = _calloutIconKeyForType(nextType);
        }
        return parsed;
      case 'math':
        final latex = stripRichEmbedSource('math', source);
        data
          ..['latex'] = latex
          ..['text'] = latex;
        return data;
      case 'diagram':
      case 'chart':
        final mermaid = stripRichEmbedSource(block.type, source);
        data
          ..['source'] = mermaid
          ..['diagram_kind'] = _inferMermaidKind(mermaid);
        return data;
      case 'properties':
        final propertiesSource = stripRichEmbedSource('properties', source);
        data
          ..['properties_source'] = propertiesSource
          ..['properties'] = _parseSimpleProperties(propertiesSource);
        return data;
      case 'table':
        data['table_rows'] = parseMarkdownTable(
          source,
          hasHeader: data['table_has_header'] == true,
        );
        return data;
      case 'link':
        final match = RegExp(r'^\s*\[([^\]]*)\]\((.*)\)\s*$', dotAll: true)
            .firstMatch(source);
        if (match != null) {
          data
            ..['text'] = match.group(1) ?? ''
            ..['url'] = match.group(2) ?? '';
        } else {
          data
            ..['text'] = source
            ..['url'] = '';
        }
        return data;
      case 'tags':
        final tags = RegExp(r'#([A-Za-z0-9_\u0600-\u06FF/-]+)')
            .allMatches(source)
            .map((match) => match.group(1)!)
            .toList(growable: false);
        data
          ..['tags'] = tags
          ..['text'] = tags.map((tag) => '#$tag').join(' ');
        return data;
      case 'page_link':
      case 'note_embed':
        final trimmed = source.trim();
        final match = RegExp(r'^!?\[\[([^\]|#]+)(?:#([^\]|]+))?(?:\|([^\]]+))?\]\]$')
            .firstMatch(trimmed);
        if (match != null) {
          final title = match.group(1)?.trim() ?? '';
          final heading = match.group(2)?.trim() ?? '';
          final alias = match.group(3)?.trim() ?? '';
          data
            ..['target_page_title'] = title
            ..['wiki_heading'] = heading;
          if (alias.isNotEmpty) {
            data['text'] = alias;
          } else {
            data.remove('text');
          }
          return data;
        }
        data['text'] = trimmed;
        return data;
      default:
        if (data.containsKey('source')) {
          data['source'] = source;
        } else {
          data['text'] = source;
        }
        return data;
    }
  }

  /// Initial caret placement for source editing. Table clicks provide their
  /// own row/column-specific offset through [markdownTableCellCaretOffset].
  static int embedSourceCaretOffset(NoteBlock block, String source) {
    switch (block.type) {
      case 'math':
      case 'diagram':
      case 'chart':
      case 'properties':
        final newline = source.indexOf('\n');
        return (newline < 0 ? 0 : newline + 1)
            .clamp(0, source.length)
            .toInt();
      case 'callout':
        final newline = source.indexOf('\n');
        return (newline < 0 ? source.length : newline + 2)
            .clamp(0, source.length)
            .toInt();
      case 'table':
        final rawRows = block.data['table_rows'];
        final rows = rawRows is List
            ? rawRows
                .map((row) => row is List
                    ? row.map((cell) => cell?.toString() ?? '').toList()
                    : <String>[])
                .toList()
            : <List<String>>[];
        return markdownTableCellCaretOffset(
          rows,
          0,
          0,
          hasHeader: block.data['table_has_header'] == true,
        );
      case 'link':
        return source.lastIndexOf(')').clamp(0, source.length).toInt();
      case 'page_link':
      case 'note_embed':
        return (source.endsWith(']]') ? source.length - 2 : source.length)
            .clamp(0, source.length)
            .toInt();
      default:
        return source.length;
    }
  }

  static String _calloutIconKeyForType(String type) => switch (type) {
        'warning' || 'caution' || 'attention' || 'danger' || 'error' ||
        'failure' || 'fail' || 'bug' => 'warning',
        'tip' || 'hint' => 'tip',
        'success' || 'check' || 'done' => 'success',
        'question' || 'help' || 'faq' => 'question',
        'important' => 'important',
        'example' => 'example',
        _ => 'info',
      };

  static String _inferMermaidKind(String source) {
    final value = source.trimLeft().toLowerCase();
    if (value.startsWith('xychart') || value.startsWith('pie')) return 'chart';
    if (value.startsWith('mindmap')) return 'mindmap';
    if (value.startsWith('gantt')) return 'gantt';
    if (value.startsWith('sequencediagram')) return 'sequence';
    if (value.startsWith('erdiagram')) return 'er';
    return 'diagram';
  }

  static Map<String, dynamic> _parseSimpleProperties(String source) {
    final result = <String, dynamic>{};
    String? activeListKey;
    for (final line in source.split('\n')) {
      final item = RegExp(r'^\s+-\s+(.*)$').firstMatch(line);
      if (item != null && activeListKey != null) {
        final values = result[activeListKey] is List
            ? List<dynamic>.from(result[activeListKey] as List)
            : <dynamic>[];
        values.add(item.group(1)?.trim() ?? '');
        result[activeListKey] = values;
        continue;
      }
      final pair = RegExp(r'^\s*([A-Za-z0-9_.-]+)\s*:\s*(.*)$').firstMatch(line);
      if (pair == null) continue;
      final key = pair.group(1)!;
      final value = (pair.group(2) ?? '').trim();
      result[key] = value.isEmpty
          ? <dynamic>[]
          : value.replaceAll(RegExp(r'''^['"]|['"]$'''), '');
      activeListKey = value.isEmpty ? key : null;
    }
    return result;
  }

  static String calloutSource(NoteBlock block) {
    final data = block.data;
    final type = (data['callout_type']?.toString().trim().isNotEmpty ?? false)
        ? data['callout_type'].toString().trim()
        : 'note';
    final title = data['callout_title']?.toString().trim() ?? '';
    final foldable = data['callout_foldable'] == true;
    final collapsed = data['collapsed'] == true;
    final marker = foldable ? (collapsed ? '-' : '+') : '';
    final titlePart = title.isEmpty ? '' : ' $title';
    final body = data['text']?.toString() ?? '';
    final lines = body.split('\n');
    return '> [!$type]$marker$titlePart\n${lines.map((line) => '> $line').join('\n')}';
  }

  /// Parses the visible Obsidian callout source back into structured fields.
  /// If the first line is no longer a callout header, the source is preserved
  /// as body text instead of being silently discarded.
  static Map<String, dynamic> parseCalloutSource(
    String source, {
    required Map<String, dynamic> fallback,
  }) {
    final normalized = source.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    final lines = normalized.split('\n');
    final header = RegExp(
      r'^\s*>\s*\[!([A-Za-z0-9_-]+)\]([+-])?\s*(.*)$',
    ).firstMatch(lines.isEmpty ? '' : lines.first);
    if (header == null) {
      return <String, dynamic>{
        ...fallback,
        'text': normalized,
      };
    }

    final type = header.group(1)!.toLowerCase();
    final foldMarker = header.group(2);
    final title = header.group(3)?.trim() ?? '';
    final bodyLines = lines.skip(1).map((line) {
      final match = RegExp(r'^\s*> ?(.*)$').firstMatch(line);
      return match?.group(1) ?? line;
    }).toList(growable: false);
    return <String, dynamic>{
      ...fallback,
      'callout_type': type,
      'callout_title': title,
      'callout_foldable': foldMarker != null,
      'collapsed': foldMarker == '-',
      'text': bodyLines.join('\n'),
    };
  }


  /// Serializes the existing structured table data to the Markdown table form
  /// displayed while the table embed has focus. Cell values are escaped so a
  /// pipe inside a cell does not become an accidental column boundary.
  static String markdownTableSource(
    List<List<String>> rows, {
    bool hasHeader = true,
  }) {
    if (rows.isEmpty) return '';
    final columnCount = rows.map((row) => row.length).fold<int>(0, (a, b) => a > b ? a : b);
    if (columnCount == 0) return '';
    final output = <String>[_renderTableRow(rows.first, columnCount)];
    // Pipe-table syntax requires a separator only when the first row is a
    // real header. Headerless tables (for example imported spreadsheets)
    // keep their original semantics instead of promoting row one silently.
    if (hasHeader) {
      output.add(_renderTableSeparator(columnCount));
    }
    for (final row in rows.skip(1)) {
      output.add(_renderTableRow(row, columnCount));
    }
    return output.join('\n');
  }

  /// Returns a safe caret position at the end of a chosen cell in the
  /// serialized table source, so tapping a cell opens the inline Markdown
  /// editor at that cell rather than jumping to the end of the whole table.
  static int markdownTableCellCaretOffset(
    List<List<String>> rows,
    int rowIndex,
    int columnIndex, {
    bool hasHeader = true,
  }) {
    if (rows.isEmpty) return 0;
    final columnCount = rows
        .map((row) => row.length)
        .fold<int>(0, (a, b) => a > b ? a : b);
    if (columnCount == 0) return 0;
    final row = rowIndex.clamp(0, rows.length - 1).toInt();
    final column = columnIndex.clamp(0, columnCount - 1).toInt();
    var offset = 0;
    if (row > 0) {
      offset += _renderTableRow(rows.first, columnCount).length + 1;
      if (hasHeader && rows.length > 1) {
        offset += _renderTableSeparator(columnCount).length + 1;
      }
      for (var index = 1; index < row; index++) {
        offset += _renderTableRow(rows[index], columnCount).length + 1;
      }
    }
    offset += 2; // Initial "| " before the first cell.
    for (var index = 0; index < column; index++) {
      offset += _escapeTableCell(index < rows[row].length ? rows[row][index] : '').length + 3;
    }
    return offset + _escapeTableCell(
      column < rows[row].length ? rows[row][column] : '',
    ).length;
  }

  static String _renderTableRow(List<String> row, int columnCount) =>
      '| ${List<String>.generate(columnCount, (index) => _escapeTableCell(index < row.length ? row[index] : '')).join(' | ')} |';

  static String _renderTableSeparator(int columnCount) =>
      '| ${List<String>.filled(columnCount, '---').join(' | ')} |';

  /// Parses the Markdown table projection back into rows without touching the
  /// persisted table schema. Alignment and header settings remain in the
  /// existing block data and are therefore preserved by the caller.
  static List<List<String>> parseMarkdownTable(
    String source, {
    bool hasHeader = true,
  }) {
    final rows = <List<String>>[];
    var separatorSkipped = false;
    for (final rawLine in source.split('\n')) {
      var line = rawLine.trim();
      if (line.isEmpty || !line.contains('|')) continue;
      if (line.startsWith('|')) line = line.substring(1);
      if (line.endsWith('|') && !_isEscapedPipeAtEnd(line)) {
        line = line.substring(0, line.length - 1);
      }
      final cells = _splitTableCells(line).map((cell) => cell.trim()).toList();
      if (cells.isEmpty) continue;
      final isSeparator = cells.every(
        (cell) => RegExp(r'^:?-{3,}:?$').hasMatch(cell),
      );
      if (hasHeader && rows.length == 1 && !separatorSkipped && isSeparator) {
        separatorSkipped = true;
        continue;
      }
      rows.add(cells);
    }
    if (rows.isEmpty) return <List<String>>[];
    final columnCount = rows.map((row) => row.length).fold<int>(0, (a, b) => a > b ? a : b).clamp(1, 20).toInt();
    return rows.take(100).map((row) => List<String>.generate(
      columnCount,
      (index) => index < row.length ? row[index].replaceAll('<br>', '\n') : '',
      growable: false,
    )).toList(growable: true);
  }

  static String _indentPrefix(NoteBlock block) {
    final raw = block.data['indent'];
    final indent = raw is num ? raw.toInt() : int.tryParse(raw?.toString() ?? '') ?? 0;
    return List<String>.filled(indent.clamp(0, 8).toInt(), '  ').join();
  }

  static String _escapeTableCell(String value) =>
      value.replaceAll('\\', '\\\\').replaceAll('|', '\\|').replaceAll('\n', '<br>');

  static bool _isEscapedPipeAtEnd(String line) {
    var backslashes = 0;
    for (var index = line.length - 2; index >= 0 && line[index] == '\\'; index--) {
      backslashes++;
    }
    return backslashes.isOdd;
  }

  static List<String> _splitTableCells(String line) {
    final cells = <String>[];
    final current = StringBuffer();
    var index = 0;
    while (index < line.length) {
      final character = line[index];
      if (character == '\\' && index + 1 < line.length) {
        final next = line[index + 1];
        if (next == '|' || next == '\\') {
          current.write(next);
          index += 2;
          continue;
        }
        current.write(character);
      } else if (character == '|') {
        cells.add(current.toString());
        current.clear();
        index++;
        continue;
      } else {
        current.write(character);
      }
      index++;
    }
    cells.add(current.toString());
    return cells;
  }

  static (String, String)? _inlineTokens(Map<String, dynamic> mark) {
    if (mark['inline_code'] == true) return ('`', '`');

    final wrappers = <(String, String)>[];
    final link = mark['link']?.toString();
    if (link != null && link.isNotEmpty) {
      wrappers.add(('[', ']($link)'));
    }
    if (mark['highlight'] == true) wrappers.add(('==', '=='));
    if (mark['strikethrough'] == true) wrappers.add(('~~', '~~'));
    if (mark['bold'] == true && mark['italic'] == true) {
      wrappers.add(('***', '***'));
    } else if (mark['bold'] == true) {
      wrappers.add(('**', '**'));
    } else if (mark['italic'] == true) {
      wrappers.add(('*', '*'));
    }
    if (mark['underline'] == true) wrappers.add(('<u>', '</u>'));
    if (mark['script'] == 'super') wrappers.add(('<sup>', '</sup>'));
    if (mark['script'] == 'sub') wrappers.add(('<sub>', '</sub>'));
    if (wrappers.isEmpty) return null;

    final open = wrappers.map((wrapper) => wrapper.$1).join();
    final close = wrappers.reversed.map((wrapper) => wrapper.$2).join();
    return (open, close);
  }

  static int _asInt(Object? value) =>
      value is int ? value : int.tryParse(value?.toString() ?? '') ?? 0;
}

class NoteInlineSyntax {
  const NoteInlineSyntax({
    required this.start,
    required this.end,
    required this.open,
    required this.close,
    required this.attributes,
  });

  final int start;
  final int end;
  final String open;
  final String close;
  final Map<String, dynamic> attributes;
}
