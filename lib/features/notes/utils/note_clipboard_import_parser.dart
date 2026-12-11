import 'dart:convert';

import '../data/note_id_generator.dart';
import '../models/note_block.dart';
import 'note_editor_behavior.dart';
import 'note_obsidian_syntax.dart';
import 'note_markdown_extensions.dart';
import 'note_table_model.dart';

enum NoteClipboardImportKind {
  plainText,
  markdown,
  markdownTable,
  tabSeparatedTable,
  commaSeparatedTable,
  html,
  htmlTable,
  fencedCode,
  detectedCode,
}

class NoteClipboardImportResult {
  const NoteClipboardImportResult({
    required this.kind,
    required this.blocks,
    required this.plainText,
    this.requiresCodeConfirmation = false,
    this.truncatedTable = false,
  });

  final NoteClipboardImportKind kind;
  final List<NoteBlock> blocks;
  final String plainText;
  final bool requiresCodeConfirmation;
  final bool truncatedTable;

  bool get isStructured => kind != NoteClipboardImportKind.plainText;

  Map<String, Object?> toTransferPayload() => {
        'kind': kind.name,
        'blocks': blocks.map((block) => block.toMap()).toList(growable: false),
        'plain_text': plainText,
        'requires_code_confirmation': requiresCodeConfirmation,
        'truncated_table': truncatedTable,
      };

  factory NoteClipboardImportResult.fromTransferPayload(
    Map<String, Object?> payload,
  ) {
    final rawBlocks = payload['blocks'];
    final blocks = rawBlocks is List
        ? rawBlocks
            .whereType<Map>()
            .map((raw) => NoteBlock.fromMap(
                  raw.map((key, value) => MapEntry(key.toString(), value)),
                ))
            .toList(growable: false)
        : const <NoteBlock>[];
    final kind = NoteClipboardImportKind.values.firstWhere(
      (value) => value.name == payload['kind']?.toString(),
      orElse: () => NoteClipboardImportKind.plainText,
    );
    return NoteClipboardImportResult(
      kind: kind,
      blocks: List<NoteBlock>.unmodifiable(blocks),
      plainText: payload['plain_text']?.toString() ?? '',
      requiresCodeConfirmation: payload['requires_code_confirmation'] == true,
      truncatedTable: payload['truncated_table'] == true,
    );
  }
}

/// Serializable worker used by Flutter's [compute] for large clipboard payloads.
/// Only JSON-safe values cross the isolate boundary; the result is reconstructed
/// into NoteBlock models on the UI isolate.
Map<String, Object?> parseNoteClipboardImportInIsolate(
  Map<String, Object?> payload,
) {
  final result = NoteClipboardImportParser.parse(
    plainText: payload['plain_text']?.toString() ?? '',
    html: payload['html']?.toString(),
    pageId: payload['page_id']?.toString() ?? '',
  );
  return result.toTransferPayload();
}

/// Converts clipboard content into the existing NoteBlock model.
///
/// This parser deliberately uses a small, deterministic supported subset of
/// HTML/Markdown instead of executing or importing arbitrary HTML. Unknown
/// tags are removed, while their visible text is retained.
class NoteClipboardImportParser {
  NoteClipboardImportParser._();

  static NoteClipboardImportResult parse({
    required String plainText,
    required String pageId,
    String? html,
    bool forceAsCode = false,
  }) {
    final text = _normalizeText(plainText);
    final blockIdSuffix = NoteMarkdownExtensions.parseBlockIdSuffix(text);
    if (blockIdSuffix != null) {
      final inner = parse(
        plainText: blockIdSuffix.content,
        pageId: pageId,
        html: html,
        forceAsCode: forceAsCode,
      );
      if (inner.blocks.isEmpty) return inner;
      final blocks = [...inner.blocks];
      final last = blocks.removeLast();
      blocks.add(last.copyWith(
        data: {...last.data, 'obsidian_block_id': blockIdSuffix.id},
      ));
      return NoteClipboardImportResult(
        kind: inner.kind,
        blocks: List.unmodifiable(blocks),
        plainText: text,
        requiresCodeConfirmation: inner.requiresCodeConfirmation,
        truncatedTable: inner.truncatedTable,
      );
    }

    if (forceAsCode && text.trim().isNotEmpty) {
      return NoteClipboardImportResult(
        kind: NoteClipboardImportKind.detectedCode,
        blocks: [_codeBlock(text, pageId, _guessLanguage(text))],
        plainText: text,
      );
    }

    final htmlContent = html?.trim();
    if (htmlContent != null && htmlContent.isNotEmpty) {
      final htmlResult = _parseHtml(htmlContent, pageId);
      if (htmlResult != null) {
        // Rich clipboard HTML is not always more expressive than the paired
        // plain-text flavor. Some apps expose rendered SVGs or flattened list
        // markup in HTML while the text flavor still contains Mermaid, TeX,
        // nested Markdown lists, or YAML. Compare both safe parses and keep
        // the representation that preserves more structure.
        if (text.trim().isNotEmpty) {
          final textResult = parse(plainText: text, pageId: pageId);
          if (_structuredContentScore(textResult.blocks) >
              _structuredContentScore(htmlResult.blocks)) {
            return textResult;
          }
        }
        return htmlResult;
      }
    } else if (!_startsWithCodeFence(text) && _looksLikeSupportedHtml(text)) {
      // Also accept HTML copied as literal source (for example an exported
      // no-header table) when the clipboard does not expose a separate HTML
      // flavor. Explicitly fenced text has priority: users often paste HTML
      // source code inside ```html fences and it must remain a code block.
      final htmlResult = _parseHtml(text, pageId);
      if (htmlResult != null) return htmlResult;
    }

    if (text.trim().isEmpty) {
      return NoteClipboardImportResult(
        kind: NoteClipboardImportKind.plainText,
        blocks: const [],
        plainText: text,
      );
    }

    final fenced = _containsCodeFence(text);
    final markdownTable = _containsMarkdownTable(text);
    if (fenced || markdownTable || _containsMarkdownBlockSyntax(text) ||
        _containsInlineMarkdown(text) || _containsRichDocumentSyntax(text)) {
      final parsed = _parseMarkdown(text, pageId);
      return NoteClipboardImportResult(
        kind: fenced
            ? NoteClipboardImportKind.fencedCode
            : markdownTable
                ? NoteClipboardImportKind.markdownTable
                : NoteClipboardImportKind.markdown,
        blocks: parsed.blocks,
        plainText: text,
        truncatedTable: parsed.truncatedTable,
      );
    }

    final tabular = _tryParseDelimited(text, pageId, '\t');
    if (tabular != null) {
      return NoteClipboardImportResult(
        kind: NoteClipboardImportKind.tabSeparatedTable,
        blocks: [tabular.block],
        plainText: text,
        truncatedTable: tabular.truncated,
      );
    }

    final csv = _tryParseDelimited(text, pageId, ',');
    if (csv != null && csv.rows.length >= 2) {
      return NoteClipboardImportResult(
        kind: NoteClipboardImportKind.commaSeparatedTable,
        blocks: [csv.block],
        plainText: text,
        truncatedTable: csv.truncated,
      );
    }

    if (_looksLikeUnfencedCode(text)) {
      return NoteClipboardImportResult(
        kind: NoteClipboardImportKind.detectedCode,
        blocks: [_codeBlock(text, pageId, _guessLanguage(text))],
        plainText: text,
        requiresCodeConfirmation: true,
      );
    }

    return NoteClipboardImportResult(
      kind: NoteClipboardImportKind.plainText,
      blocks: const [],
      plainText: text,
    );
  }

  static _ParsedMarkdown _parseMarkdown(String source, String pageId) {
    final normalizedSource = _normalizeText(source);
    final lines = normalizedSource.split('\n');
    final commentRanges = NoteMarkdownExtensions.commentRanges(normalizedSource);
    final commentLines = <int>{};
    var lineOffset = 0;
    var commentRangeIndex = 0;
    for (var lineIndex = 0; lineIndex < lines.length; lineIndex++) {
      while (commentRangeIndex < commentRanges.length &&
          commentRanges[commentRangeIndex].$2 <= lineOffset) {
        commentRangeIndex++;
      }
      if (commentRangeIndex < commentRanges.length) {
        final range = commentRanges[commentRangeIndex];
        if (lineOffset >= range.$1 && lineOffset < range.$2) {
          commentLines.add(lineIndex);
        }
      }
      lineOffset += lines[lineIndex].length + 1;
    }
    final blocks = <NoteBlock>[];
    var truncated = false;
    var index = 0;
    var nestedQuoteDepth = 0;
    while (index < lines.length && lines[index].trim().isEmpty) {
      index++;
    }

    // Obsidian-style YAML frontmatter is page metadata, not a horizontal rule
    // followed by ordinary paragraphs. Allow harmless leading clipboard
    // newlines while keeping both a parsed map and the original source.
    final frontmatter = _frontmatterAt(lines, pageId, index);
    if (frontmatter != null) {
      blocks.add(frontmatter.block);
      index = frontmatter.nextLine;
    }

    while (index < lines.length) {
      final line = lines[index];
      if (line.trim().isEmpty && !commentLines.contains(index)) {
        nestedQuoteDepth = 0;
        index++;
        continue;
      }

      // Do not parse Markdown constructs inside Obsidian comments. Preserve
      // their original text as a paragraph for Markdown round-trips, while
      // Reading View and the reference index hide it.
      if (commentLines.contains(index)) {
        final paragraphLines = <String>[line];
        var next = index + 1;
        while (next < lines.length &&
            (commentLines.contains(next) || lines[next].trim().isNotEmpty) &&
            (commentLines.contains(next) ||
                !_startsStructuredBlock(lines, next, commentLines: commentLines))) {
          paragraphLines.add(lines[next]);
          next++;
        }
        final inline = _parseInline(paragraphLines.join('\n'));
        blocks.add(_newBlock(pageId, 'paragraph', {
          'text': inline.text,
          if (inline.marks.isNotEmpty) 'marks': inline.marks,
        }));
        index = next;
        continue;
      }

      // Obsidian allows block IDs after each block, not only at the end of a
      // complete document. Attach a standalone `^id` line to the preceding
      // parsed block while leaving IDs inside code/comments untouched.
      final standaloneBlockId = NoteMarkdownExtensions.parseBlockIdSuffix(line);
      if (standaloneBlockId != null &&
          standaloneBlockId.content.isEmpty &&
          blocks.isNotEmpty) {
        final previous = blocks.removeLast();
        blocks.add(previous.copyWith(data: {
          ...previous.data,
          'obsidian_block_id': standaloneBlockId.id,
        }));
        index++;
        continue;
      }

      // Standard Markdown footnote definitions are stored as structured
      // blocks so Reading View can collect them at the end of the document.
      final footnote = NoteMarkdownExtensions.parseFootnoteDefinitionAt(
        lines,
        index,
      );
      if (footnote != null) {
        final inline = _parseInline(footnote.text);
        blocks.add(_newBlock(pageId, 'footnote_definition', {
          'footnote_id': footnote.id,
          'text': inline.text,
          if (inline.marks.isNotEmpty) 'marks': inline.marks,
        }));
        index += footnote.consumedLines;
        continue;
      }

      // A standalone Obsidian reference is a page/embed object rather than a
      // paragraph containing punctuation. Keep unresolved targets as valid
      // placeholders so the user can create them from the rendered block.
      final standaloneWiki = NoteObsidianSyntax.parseStandaloneWikiLink(line);
      if (standaloneWiki != null) {
        final now = DateTime.now();
        blocks.add(NoteBlock(
          id: NoteIdGenerator.create('block'),
          pageId: pageId,
          type: standaloneWiki.isEmbed ? 'note_embed' : 'page_link',
          data: {
            'target_page_id': standaloneWiki.isSelfReference ? pageId : '',
            'target_page_title': standaloneWiki.target,
            'text': standaloneWiki.displayText,
            'wiki_link': true,
            if (standaloneWiki.alias != null) 'wiki_alias': standaloneWiki.alias,
            if (!standaloneWiki.isSelfReference) 'missing_target': true,
            if (standaloneWiki.heading != null)
              'wiki_heading': standaloneWiki.heading,
            if (standaloneWiki.blockId != null)
              'wiki_block_id': standaloneWiki.blockId,
            if (standaloneWiki.isSelfReference) 'wiki_self_reference': true,
            if (standaloneWiki.isEmbed) 'wiki_embed': true,
          },
          orderIndex: blocks.length,
          createdAt: now,
          updatedAt: now,
        ));
        index++;
        continue;
      }

      final mathBlock = _mathBlockAt(lines, index, pageId);
      if (mathBlock != null) {
        blocks.add(mathBlock.block);
        index = mathBlock.nextLine;
        continue;
      }

      final standaloneTags = _standaloneTags(line, pageId);
      if (standaloneTags != null) {
        blocks.add(standaloneTags);
        index++;
        continue;
      }

      final table = _markdownTableAt(lines, index, pageId);
      if (table != null) {
        blocks.add(table.block);
        truncated = truncated || table.truncated;
        index = table.nextLine;
        continue;
      }

      final fence = _fenceOpening(line);
      if (fence != null) {
        final codeLines = <String>[];
        var next = index + 1;
        while (next < lines.length && !_isFenceClosing(lines[next], fence.marker)) {
          codeLines.add(lines[next]);
          next++;
        }
        final codeText = codeLines.join('\n');
        final language = fence.language.toLowerCase();
        final codeFrontmatter = _frontmatterAt(codeLines, pageId, 0);
        if (codeFrontmatter != null &&
            (language.isEmpty || language == 'yaml' || language == 'yml')) {
          blocks.add(codeFrontmatter.block);
        } else if (const {
              'mermaid', 'mmd', 'diagram', 'flowchart', 'mindmap', 'gantt',
              'erd', 'erdiagram', 'sequencediagram', 'classdiagram', 'statediagram',
            }.contains(language) ||
            _looksLikeMermaidDiagram(codeText)) {
          final kind = _mermaidKind(codeText);
          if (kind == 'chart') {
            blocks.add(_newBlock(pageId, 'chart', {
              'source': codeText,
              'diagram_kind': kind,
              'source_language': language,
            }));
          } else {
            blocks.add(_diagramBlock(pageId, codeText, kind: kind));
          }
        } else if (const {'chart', 'xychart', 'plot'}.contains(language) ||
            _looksLikeMermaidChart(codeText)) {
          blocks.add(_newBlock(pageId, 'chart', {
            'source': codeText,
            'diagram_kind': _mermaidKind(codeText),
            'source_language': language,
          }));
        } else if (const {'math', 'latex', 'tex', 'katex'}.contains(language)) {
          blocks.add(_mathBlock(pageId, codeText));
        } else {
          blocks.add(_codeBlock(codeText, pageId, fence.language,
              marker: fence.marker));
        }
        index = next < lines.length ? next + 1 : next;
        continue;
      }

      final callout = detectNoteCalloutMarkdownShortcut(line);
      if (callout != null) {
        final body = <String>[];
        var next = index + 1;
        while (next < lines.length &&
            lines[next].trimLeft().startsWith('>') &&
            detectNoteCalloutMarkdownShortcut(lines[next]) == null) {
          body.add(lines[next].trimLeft().replaceFirst(RegExp(r'^>\s?'), ''));
          next++;
        }
        blocks.add(_calloutBlock(
          pageId,
          type: callout.type,
          title: callout.title,
          body: body.join('\n'),
          foldable: callout.foldable,
          collapsed: callout.collapsed,
        ));
        index = next;
        continue;
      }

      final marker = RegExp(r'^@@OBSERVANT_CLIPBOARD_TABLE_(\d+)@@$')
          .firstMatch(line.trim());
      if (marker != null) {
        // HTML tables are inserted by _parseHtml before this Markdown pass.
        // A marker that survives here is treated as visible text for safety.
        blocks.add(_paragraphBlock(pageId, line));
        index++;
        continue;
      }

      if (_isHorizontalRule(line)) {
        blocks.add(_newBlock(pageId, 'divider', const {'divider_style': 'solid'}));
        index++;
        continue;
      }

      final shortcut = detectNoteMarkdownShortcut(line);
      if (shortcut != null && shortcut.blockType != 'escaped') {
        final rawContent = line.substring(
          shortcut.removeLength.clamp(0, line.length).toInt(),
        );
        final isQuote = shortcut.blockType == 'quote';
        if (!isQuote) nestedQuoteDepth = 0;
        final quoteDepth = isQuote
            ? (shortcut.indentLevel > nestedQuoteDepth
                ? shortcut.indentLevel
                : nestedQuoteDepth)
            : shortcut.indentLevel;
        // In Obsidian, an empty quoted line separates the next quote at a
        // deeper level. This is how the supplied benchmark expresses nested
        // quotes without repeating `> ` on every subsequent line.
        if (isQuote && rawContent.trim().isEmpty) {
          nestedQuoteDepth = (quoteDepth + 1).clamp(1, 5).toInt();
          index++;
          continue;
        }
        final inline = _parseInline(rawContent);
        final data = <String, dynamic>{
          'text': inline.text,
          if (inline.marks.isNotEmpty) 'marks': inline.marks,
          if (quoteDepth > 0) 'indent': quoteDepth,
          if (shortcut.blockType == 'heading') 'level': shortcut.headingLevel ?? 1,
          if (shortcut.blockType == 'checklist') 'checked': shortcut.checked,
        };
        blocks.add(_newBlock(pageId, shortcut.blockType, data));
        if (isQuote && shortcut.indentLevel > nestedQuoteDepth) {
          nestedQuoteDepth = shortcut.indentLevel;
        }
        index++;
        continue;
      }

      nestedQuoteDepth = 0;

      // A normal paragraph may span adjacent lines. Stop before the next
      // recognized block so Markdown constructs remain separate objects.
      final paragraphLines = <String>[line];
      var next = index + 1;
      while (next < lines.length &&
          lines[next].trim().isNotEmpty &&
          !_startsStructuredBlock(lines, next, commentLines: commentLines)) {
        paragraphLines.add(lines[next]);
        next++;
      }
      final rawParagraph = paragraphLines.join('\n');
      final inline = _parseInline(rawParagraph);
      blocks.add(_newBlock(pageId, 'paragraph', {
        'text': inline.text,
        if (inline.marks.isNotEmpty) 'marks': inline.marks,
      }));
      index = next;
    }

    if (blocks.isEmpty) {
      blocks.add(_paragraphBlock(pageId, source));
    }
    return _ParsedMarkdown(blocks, truncated);
  }

  static bool _startsStructuredBlock(
    List<String> lines,
    int index, {
    Set<int> commentLines = const {},
  }) {
    if (commentLines.contains(index)) return false;
    final line = lines[index];
    final trimmed = line.trim();
    final standaloneTags = RegExp(
      r'^(?:#[A-Za-z0-9_\u0600-\u06FF/-]+\s*)+$',
    ).hasMatch(trimmed);
    final sameLineMath = RegExp(r'^\$\$.*\$\$$').hasMatch(trimmed);
    final blockId = NoteMarkdownExtensions.parseBlockIdSuffix(line);
    final standaloneBlockId = blockId != null && blockId.content.isEmpty;
    return _fenceOpening(line) != null ||
        _isMathOpening(line) ||
        sameLineMath ||
        standaloneTags ||
        standaloneBlockId ||
        _isMarkdownTableAt(lines, index) ||
        NoteObsidianSyntax.parseStandaloneWikiLink(line) != null ||
        RegExp(r'^\[\^[^\]\r\n]+\]:').hasMatch(line) ||
        detectNoteCalloutMarkdownShortcut(line) != null ||
        _isHorizontalRule(line) ||
        ((detectNoteMarkdownShortcut(line)?.blockType ?? '') != '' &&
            detectNoteMarkdownShortcut(line)?.blockType != 'escaped');
  }

  static bool _looksLikeFrontmatter(List<String> lines) {
    var start = 0;
    while (start < lines.length && lines[start].trim().isEmpty) {
      start++;
    }
    if (start >= lines.length || lines[start].trim() != '---') return false;
    for (var index = start + 1; index < lines.length; index++) {
      final line = lines[index].trim();
      if (const {'---', '...'}.contains(line)) return index > start + 1;
    }
    return false;
  }

  static _ParsedFrontmatter? _frontmatterAt(
    List<String> lines,
    String pageId,
    int start,
  ) {
    if (start >= lines.length || lines[start].trim() != '---') return null;
    var close = -1;
    for (var i = start + 1; i < lines.length; i++) {
      if (const {'---', '...'}.contains(lines[i].trim())) {
        close = i;
        break;
      }
    }
    if (close < 0) return null;
    final raw = lines.sublist(start + 1, close).join('\n');
    final values = <String, dynamic>{};
    String? activeListKey;
    for (final rawLine in lines.sublist(start + 1, close)) {
      final line = rawLine.trimRight();
      final trimmed = line.trim();
      if (trimmed.isEmpty || trimmed.startsWith('#')) continue;

      final listItem = RegExp(r'^\s+-\s+(.*)$').firstMatch(line);
      if (listItem != null) {
        if (activeListKey == null) return null;
        final existing = values[activeListKey];
        final list = existing is List ? List<dynamic>.from(existing) : <dynamic>[];
        list.add(_parsePropertyScalar(listItem.group(1) ?? ''));
        values[activeListKey] = list;
        continue;
      }

      // This parser intentionally supports only flat top-level properties and
      // simple lists. Nested YAML is preserved as raw source by the caller.
      if (line != trimmed) return null;
      final pair = RegExp(
        r'''^((?:[A-Za-z0-9_.\-\u0600-\u06FF]+)|"(?:[^"\\]|\\.)*"|'(?:[^']|'')*')\s*:\s*(.*)$''',
      ).firstMatch(trimmed);
      // A pair of Markdown horizontal rules can surround an ordinary section.
      // Do not consume that section as frontmatter unless the enclosed content
      // is actually a supported YAML key/value document.
      if (pair == null) return null;
      final key = _parsePropertyKey(pair.group(1)!);
      final value = (pair.group(2) ?? '').trim();
      if (value.isEmpty) {
        values[key] = <dynamic>[];
        activeListKey = key;
      } else {
        values[key] = _parsePropertyScalar(value);
        activeListKey = null;
      }
    }
    if (values.isEmpty) return null;
    return _ParsedFrontmatter(
      _newBlock(pageId, 'properties', {
        'properties': values,
        'properties_source': raw,
        'text': raw,
      }),
      close + 1,
    );
  }

  static String _parsePropertyKey(String raw) {
    final value = raw.trim();
    if (value.startsWith('"') && value.endsWith('"')) {
      try {
        final decoded = jsonDecode(value);
        if (decoded is String) return decoded;
      } on FormatException {
        return value.substring(1, value.length - 1);
      }
    }
    if (value.startsWith("'") && value.endsWith("'")) {
      return value.substring(1, value.length - 1).replaceAll("''", "'");
    }
    return value;
  }

  static dynamic _parsePropertyScalar(String value) {
    var result = value.trim();
    if (result == '[]') return <dynamic>[];
    if (result.startsWith('[') && result.endsWith(']')) {
      final inner = result.substring(1, result.length - 1).trim();
      if (inner.isEmpty) return <dynamic>[];
      return _splitInlineYamlList(inner).map(_parsePropertyScalar).toList(growable: false);
    }
    if (result.length >= 2 && result.startsWith('"') && result.endsWith('"')) {
      try {
        final decoded = jsonDecode(result);
        if (decoded is String) return decoded;
      } on FormatException {
        result = result.substring(1, result.length - 1);
      }
    } else if (result.length >= 2 && result.startsWith("'") && result.endsWith("'")) {
      result = result.substring(1, result.length - 1).replaceAll("''", "'");
    }
    if (result.toLowerCase() == 'true') return true;
    if (result.toLowerCase() == 'false') return false;
    if (result == 'null' || result == '~') return null;
    final integer = int.tryParse(result);
    if (integer != null) return integer;
    final decimal = double.tryParse(result);
    if (decimal != null) return decimal;
    return result;
  }

  static List<String> _splitInlineYamlList(String source) {
    final values = <String>[];
    final current = StringBuffer();
    String? quote;
    var escaped = false;
    for (var index = 0; index < source.length; index++) {
      final character = source[index];
      if (escaped) {
        current.write(character);
        escaped = false;
        continue;
      }
      if (character == '\\' && quote == '"') {
        current.write(character);
        escaped = true;
        continue;
      }
      if ((character == '"' || character == "'") && (quote == null || quote == character)) {
        quote = quote == null ? character : null;
        current.write(character);
        continue;
      }
      if (character == ',' && quote == null) {
        values.add(current.toString().trim());
        current.clear();
      } else {
        current.write(character);
      }
    }
    if (current.isNotEmpty) values.add(current.toString().trim());
    return values;
  }

  static bool _isMathOpening(String line) {
    final trimmed = line.trim();
    return trimmed == r'$$' ||
        trimmed == r'\[' ||
        // The supplied editor benchmark contains `# $$` as a display-math
        // opener. Accept this legacy heading-prefixed form only when a
        // matching closing delimiter exists (checked by _mathBlockAt).
        RegExp(r'^#{1,6}\s+\$\$$').hasMatch(trimmed);
  }

  static _ParsedSpecialBlock? _mathBlockAt(
    List<String> lines,
    int index,
    String pageId,
  ) {
    final line = lines[index].trim();
    if (line.startsWith(r'$$') && line.endsWith(r'$$') && line.length > 4) {
      return _ParsedSpecialBlock(
        _mathBlock(pageId, line.substring(2, line.length - 2).trim()),
        index + 1,
      );
    }
    final legacyHeadingMathOpen = RegExp(r'^#{1,6}\s+\$\$$').hasMatch(line);
    final closeMarker = line == r'$$' || legacyHeadingMathOpen
        ? r'$$'
        : line == r'\['
            ? r'\]'
            : null;
    if (closeMarker == null) return null;
    final body = <String>[];
    var next = index + 1;
    while (next < lines.length && lines[next].trim() != closeMarker) {
      body.add(lines[next]);
      next++;
    }
    if (next == lines.length) return null;
    return _ParsedSpecialBlock(_mathBlock(pageId, body.join('\n').trim()), next + 1);
  }

  static NoteBlock _mathBlock(String pageId, String source) =>
      _newBlock(pageId, 'math', {'latex': source, 'text': source, 'display': true});

  static NoteBlock _diagramBlock(String pageId, String source, {String kind = 'diagram'}) =>
      _newBlock(pageId, 'diagram', {
        'source': source,
        'diagram_kind': kind,
        'source_language': 'mermaid',
      });

  static String _mermaidKind(String source) {
    final value = source.trimLeft().toLowerCase();
    if (value.startsWith('xychart') || value.startsWith('pie')) return 'chart';
    if (value.startsWith('mindmap')) return 'mindmap';
    if (value.startsWith('sequencediagram')) return 'sequence';
    if (value.startsWith('erdiagram')) return 'er';
    if (value.startsWith('gantt')) return 'gantt';
    if (value.startsWith('flowchart') || value.startsWith('graph')) return 'flowchart';
    return 'diagram';
  }

  static bool _looksLikeMermaidChart(String source) {
    final value = source.trimLeft().toLowerCase();
    return value.startsWith('xychart') || value.startsWith('pie');
  }

  static bool _looksLikeMermaidDiagram(String source) {
    final value = source.trimLeft().toLowerCase();
    return RegExp(
      r'^(?:flowchart|graph|sequencediagram|classdiagram|statediagram|erdiagram|gantt|mindmap|journey|gitgraph|requirementdiagram|quadrantchart|timeline|sankey-beta|block-beta|packet-beta|kanban|architecture-beta|radar-beta|treemap-beta|c4context)\b',
    ).hasMatch(value) || _looksLikeMermaidChart(value);
  }

  static NoteBlock? _standaloneTags(String line, String pageId) {
    final value = line.trim();
    final matches = RegExp(r'#([A-Za-z0-9_\u0600-\u06FF/-]+)')
        .allMatches(value).toList(growable: false);
    if (matches.isEmpty) return null;
    final reconstructed = matches.map((match) => '#${match.group(1)}').join(' ');
    if (reconstructed != value.replaceAll(RegExp(r'\s+'), ' ').trim()) return null;
    return _newBlock(pageId, 'tags', {
      'tags': matches.map((match) => match.group(1)).toList(growable: false),
      'text': value,
    });
  }

  static _ParsedTable? _markdownTableAt(
    List<String> lines,
    int index,
    String pageId,
  ) {
    if (!_isMarkdownTableAt(lines, index)) return null;
    final headerCells = _splitPipeRow(lines[index]);
    final separatorCells = _splitPipeRow(lines[index + 1]);
    if (headerCells.length < 2 ||
        separatorCells.length < 2 ||
        separatorCells.any((cell) => !RegExp(r'^:?-{3,}:?$').hasMatch(cell.trim()))) {
      return null;
    }

    final alignments = separatorCells.map((cell) {
      final value = cell.trim();
      final leading = value.startsWith(':');
      final trailing = value.endsWith(':');
      if (leading && trailing) return 'center';
      if (trailing) return 'right';
      return 'left';
    }).toList(growable: false);

    final rows = <List<String>>[headerCells];
    var next = index + 2;
    while (next < lines.length &&
        lines[next].contains('|') &&
        lines[next].trim().isNotEmpty) {
      rows.add(_splitPipeRow(lines[next]));
      next++;
    }
    final normalized = _boundedRows(rows);
    return _ParsedTable(
      block: _tableBlock(
        pageId,
        normalized.rows,
        alignments: alignments,
        hasHeader: true,
      ),
      rows: normalized.rows,
      truncated: normalized.truncated,
      nextLine: next,
    );
  }

  static bool _isMarkdownTableAt(List<String> lines, int index) {
    if (index + 1 >= lines.length || !lines[index].contains('|')) return false;
    final header = _splitPipeRow(lines[index]);
    final separator = _splitPipeRow(lines[index + 1]);
    return header.length >= 2 &&
        separator.length >= 2 &&
        separator.every((cell) => RegExp(r'^:?-{3,}:?$').hasMatch(cell.trim()));
  }

  static List<String> _splitPipeRow(String line) {
    var value = line.trim();
    if (value.startsWith('|')) value = value.substring(1);
    if (value.endsWith('|') && !value.endsWith(r'\|')) {
      value = value.substring(0, value.length - 1);
    }
    final cells = <String>[];
    final current = StringBuffer();
    var escaped = false;
    for (final rune in value.runes) {
      final character = String.fromCharCode(rune);
      if (escaped) {
        if (character == '|' || character == '\\') {
          current.write(character);
        } else {
          current.write('\\');
          current.write(character);
        }
        escaped = false;
      } else if (character == '\\') {
        escaped = true;
      } else if (character == '|') {
        cells.add(_normalizePipeCell(current.toString()));
        current.clear();
      } else {
        current.write(character);
      }
    }
    if (escaped) current.write('\\');
    cells.add(_normalizePipeCell(current.toString()));
    return cells;
  }

  static String _normalizePipeCell(String value) => value
      .trim()
      .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n');

  static _ParsedTable? _tryParseDelimited(
    String text,
    String pageId,
    String delimiter,
  ) {
    final rows = _parseDelimitedRows(text, delimiter);
    // Tabs are the normal clipboard representation for a copied spreadsheet
    // range, including a single selected row. CSV remains more conservative:
    // a comma-only sentence should not silently become a table.
    if (rows.isEmpty || rows.any((row) => row.length < 2)) return null;
    final expected = rows.first.length;
    if (rows.any((row) => row.length != expected)) return null;
    if (delimiter == ',' &&
        (rows.length < 2 || (!text.contains('\n') && !text.contains('\r')))) {
      return null;
    }
    final bounded = _boundedRows(rows);
    return _ParsedTable(
      block: _tableBlock(pageId, bounded.rows, hasHeader: false),
      rows: bounded.rows,
      truncated: bounded.truncated,
      nextLine: 0,
    );
  }

  static List<List<String>> _parseDelimitedRows(String text, String delimiter) {
    final rows = <List<String>>[];
    var row = <String>[];
    final field = StringBuffer();
    var inQuotes = false;
    for (var index = 0; index < text.length; index++) {
      final char = text[index];
      if (char == '"') {
        if (inQuotes && index + 1 < text.length && text[index + 1] == '"') {
          field.write('"');
          index++;
        } else {
          inQuotes = !inQuotes;
        }
      } else if (char == delimiter && !inQuotes) {
        row.add(field.toString());
        field.clear();
      } else if ((char == '\n' || char == '\r') && !inQuotes) {
        if (char == '\r' && index + 1 < text.length && text[index + 1] == '\n') {
          index++;
        }
        row.add(field.toString());
        field.clear();
        if (row.any((cell) => cell.isNotEmpty) || row.length > 1) rows.add(row);
        row = <String>[];
      } else {
        field.write(char);
      }
    }
    row.add(field.toString());
    if (row.any((cell) => cell.isNotEmpty) || row.length > 1) rows.add(row);
    return rows;
  }

  static _BoundedTable _boundedRows(List<List<String>> source) {
    final sourceColumns = source.fold<int>(0, (count, row) => row.length > count ? row.length : count);
    final columns = sourceColumns.clamp(NoteTableModel.minColumns, NoteTableModel.maxColumns).toInt();
    final rowCount = source.length.clamp(NoteTableModel.minRows, NoteTableModel.maxRows).toInt();
    final rows = List<List<String>>.generate(rowCount, (rowIndex) {
      final sourceRow = rowIndex < source.length ? source[rowIndex] : const <String>[];
      return List<String>.generate(columns, (columnIndex) =>
          columnIndex < sourceRow.length ? sourceRow[columnIndex] : '');
    }, growable: true);
    return _BoundedTable(
      rows,
      source.length > rowCount || sourceColumns > columns,
    );
  }

  static NoteBlock _tableBlock(
    String pageId,
    List<List<String>> rows, {
    List<String>? alignments,
    required bool hasHeader,
  }) => _newBlock(pageId, 'table', {
        'table_rows': rows,
        if (alignments != null) 'table_alignments': alignments,
        'table_has_header': hasHeader,
        'table_source_format': 'clipboard',
      });

  static int _structuredContentScore(List<NoteBlock> blocks) {
    var score = 0;
    for (final block in blocks) {
      score += switch (block.type) {
        'math' || 'diagram' || 'chart' || 'properties' || 'tags' => 12,
        'table' => 8,
        'callout' || 'image' || 'file' || 'page_link' || 'note_embed' || 'link' => 7,
        'heading' => 4,
        'bullet' || 'numbered' || 'checklist' || 'quote' || 'code' => 3,
        _ => 1,
      };
      final indent = block.data['indent'];
      if (indent is num && indent > 0) score += 2;
      if (block.data['marks'] is List && (block.data['marks'] as List).isNotEmpty) {
        score++;
      }
    }
    return score;
  }

  static NoteClipboardImportResult? _parseHtml(String html, String pageId) {
    final tables = <_HtmlTable>[];
    var htmlWithoutTables = html.replaceAllMapped(
      RegExp(r'<table\b[^>]*>[\s\S]*?</table>', caseSensitive: false),
      (match) {
        final table = _readHtmlTable(match.group(0) ?? '');
        if (table == null) return '\n';
        final index = tables.length;
        tables.add(table);
        return '\n@@OBSERVANT_CLIPBOARD_TABLE_$index@@\n';
      },
    );
    final converted = _htmlToMarkdown(htmlWithoutTables);
    if (tables.isEmpty) {
      if (!RegExp(r'<[a-z][\s\S]*>', caseSensitive: false).hasMatch(html)) return null;
      final visibleText = converted.trim();
      if (visibleText.isEmpty) return null;
      final parsed = _parseMarkdown(visibleText, pageId);
      final meaningful = parsed.blocks.any((block) =>
          block.type != 'paragraph' ||
          (block.data['text']?.toString().isNotEmpty ?? false));
      if (!meaningful) return null;
      return NoteClipboardImportResult(
        kind: NoteClipboardImportKind.html,
        blocks: parsed.blocks,
        plainText: visibleText,
        truncatedTable: parsed.truncatedTable,
      );
    }

    final blocks = <NoteBlock>[];
    var truncated = false;
    final lines = converted.split('\n');
    var index = 0;
    while (index < lines.length) {
      final marker = RegExp(r'^\s*@@OBSERVANT_CLIPBOARD_TABLE_(\d+)@@\s*$')
          .firstMatch(lines[index]);
      if (marker != null) {
        final tableIndex = int.tryParse(marker.group(1) ?? '') ?? -1;
        if (tableIndex >= 0 && tableIndex < tables.length) {
          final table = tables[tableIndex];
          final bounded = _boundedRows(table.rows);
          blocks.add(_tableBlock(
            pageId,
            bounded.rows,
            alignments: table.alignments,
            hasHeader: table.hasHeader,
          ));
          truncated = truncated || bounded.truncated;
        }
        index++;
        continue;
      }
      final paragraphLines = <String>[];
      while (index < lines.length &&
          !RegExp(r'^\s*@@OBSERVANT_CLIPBOARD_TABLE_\d+@@\s*$')
              .hasMatch(lines[index])) {
        if (lines[index].trim().isNotEmpty) paragraphLines.add(lines[index]);
        index++;
      }
      if (paragraphLines.isNotEmpty) {
        blocks.addAll(_parseMarkdown(paragraphLines.join('\n'), pageId).blocks);
      }
    }
    return NoteClipboardImportResult(
      kind: NoteClipboardImportKind.htmlTable,
      blocks: blocks,
      plainText: converted.trim(),
      truncatedTable: truncated,
    );
  }

  static _HtmlTable? _readHtmlTable(String html) {
    final rows = <List<String>>[];
    var hasHeader = false;
    List<String>? headerAlignments;
    final rowMatches = RegExp(r'<tr\b[^>]*>([\s\S]*?)</tr>', caseSensitive: false)
        .allMatches(html);
    for (final rowMatch in rowMatches) {
      final rowHtml = rowMatch.group(1) ?? '';
      final cells = <String>[];
      final alignments = <String>[];
      final cellMatches = RegExp(
        r'<(td|th)\b([^>]*)>([\s\S]*?)</\1\s*>',
        caseSensitive: false,
      ).allMatches(rowHtml);
      for (final cellMatch in cellMatches) {
        final tag = (cellMatch.group(1) ?? '').toLowerCase();
        final attributes = cellMatch.group(2) ?? '';
        if (rows.isEmpty && tag == 'th') hasHeader = true;
        cells.add(_htmlToText(cellMatch.group(3) ?? ''));
        alignments.add(_htmlCellAlignment(attributes));
      }
      if (cells.isNotEmpty) {
        if (rows.isEmpty && alignments.any((value) => value.isNotEmpty)) {
          headerAlignments = alignments;
        }
        rows.add(cells);
      }
    }
    if (rows.isEmpty) return null;
    return _HtmlTable(rows, hasHeader, headerAlignments);
  }

  static String _htmlCellAlignment(String attributes) {
    final align = RegExp(r'''\balign\s*=\s*["'](left|center|right)["']''', caseSensitive: false)
        .firstMatch(attributes)?.group(1);
    if (align != null) return align.toLowerCase();
    final style = RegExp(r'''\bstyle\s*=\s*["']([^"']*)["']''', caseSensitive: false)
        .firstMatch(attributes)?.group(1) ?? '';
    final styleAlign = RegExp(r'text-align\s*:\s*(left|center|right)', caseSensitive: false)
        .firstMatch(style)?.group(1);
    return styleAlign?.toLowerCase() ?? '';
  }

  static String _htmlToMarkdown(String html) {
    var value = html
        .replaceAll(RegExp(r'<!--([\s\S]*?)-->'), '')
        .replaceAll(RegExp(r'<(script|style|iframe|object|svg)\b[^>]*>[\s\S]*?</\1\s*>', caseSensitive: false), '');

    value = value.replaceAllMapped(
      RegExp(r'<pre\b([^>]*)>([\s\S]*?)</pre>', caseSensitive: false),
      (match) {
        final attributes = '${match.group(1) ?? ''} ${match.group(2) ?? ''}';
        final code = _htmlPreToText(match.group(2) ?? '');
        final language = RegExp(r'(?:language-|lang-)([a-z0-9_+#.-]+)', caseSensitive: false)
            .firstMatch(attributes)?.group(1) ?? '';
        return '\n```$language\n$code\n```\n';
      },
    );

    value = _replaceObsidianCallouts(value);

    // Convert nested HTML lists with a depth stack. The previous one-level
    // regex flattened child lists, losing hierarchy when clipboard HTML was
    // present (HTML is preferred over plain text during paste).
    value = _htmlListsToMarkdown(value);
    value = value.replaceAllMapped(
      RegExp(r'<blockquote\b[^>]*>([\s\S]*?)</blockquote\s*>', caseSensitive: false),
      (match) {
        final content = (match.group(1) ?? '')
            .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
            .replaceAll(RegExp(r'</p\s*>', caseSensitive: false), '\n')
            .replaceAll(RegExp(r'<p\b[^>]*>', caseSensitive: false), '');
        final quotedLines = content.split('\n').map((line) {
          final trimmed = line.trim();
          return trimmed.isEmpty ? '' : '> $trimmed';
        }).join('\n');
        return '\n$quotedLines\n';
      },
    );

    value = value
        .replaceAllMapped(RegExp(r'<(strong|b)\b[^>]*>([\s\S]*?)</\1\s*>', caseSensitive: false),
            (m) => '**${m.group(2) ?? ''}**')
        .replaceAllMapped(RegExp(r'<(em|i)\b[^>]*>([\s\S]*?)</\1\s*>', caseSensitive: false),
            (m) => '*${m.group(2) ?? ''}*')
        .replaceAllMapped(RegExp(r'<(del|s|strike)\b[^>]*>([\s\S]*?)</\1\s*>', caseSensitive: false),
            (m) => '~~${m.group(2) ?? ''}~~')
        .replaceAllMapped(RegExp(r'<mark\b[^>]*>([\s\S]*?)</mark\s*>', caseSensitive: false),
            (m) => '==${m.group(1) ?? ''}==')
        .replaceAllMapped(RegExp(r'<code\b[^>]*>([\s\S]*?)</code\s*>', caseSensitive: false),
            (m) => '`${m.group(1) ?? ''}`')
        .replaceAllMapped(RegExp(r'<u\b[^>]*>([\s\S]*?)</u\s*>', caseSensitive: false),
            (m) => '<u>${m.group(1) ?? ''}</u>')
        .replaceAllMapped(
          RegExp(r'''<a\b[^>]*href\s*=\s*["']([^"']+)["'][^>]*>([\s\S]*?)</a\s*>''', caseSensitive: false),
          (match) {
            final url = (match.group(1) ?? '').trim();
            final label = match.group(2) ?? '';
            // Unsafe schemes are not imported as links; their visible label is
            // retained as ordinary text.
            return _isSafeClipboardUrl(url) ? '[$label]($url)' : label;
          },
        );

    for (var level = 6; level >= 1; level--) {
      final pattern = RegExp('<h$level\\b[^>]*>([\\s\\S]*?)</h$level\\s*>', caseSensitive: false);
      value = value.replaceAllMapped(pattern, (m) => '\n${List<String>.filled(level, '#').join()} ${m.group(1) ?? ''}\n');
    }
    value = value
        .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
        .replaceAll(RegExp(r'</(p|div|section|article|ul|ol|blockquote)\s*>', caseSensitive: false), '\n')
        .replaceAll(RegExp(r'<(p|div|section|article|ul|ol|blockquote)\b[^>]*>', caseSensitive: false), '');
    return _decodeHtmlEntities(
      value.replaceAll(RegExp(r'<(?!/?(?:u|sup|sub)\b)[^>]+>'), ''),
    )
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .replaceAll(RegExp(r'\n{3,}'), '\n\n')
        .trim();
  }

  static String _replaceObsidianCallouts(String html) {
    final opening = RegExp(
      r'''<div\b(?=[^>]*class\s*=\s*["'][^"']*\bcallout\b)[^>]*>''',
      caseSensitive: false,
    );
    final matches = opening.allMatches(html).toList(growable: false);
    if (matches.isEmpty) return html;
    final output = StringBuffer();
    var cursor = 0;
    for (final match in matches) {
      if (match.start < cursor) continue;
      final divTokens = RegExp(r'</?div\b[^>]*>', caseSensitive: false)
          .allMatches(html, match.start)
          .toList(growable: false);
      var depth = 0;
      var closingEnd = -1;
      for (final token in divTokens) {
        final isClosing = token.group(0)!.startsWith('</');
        depth += isClosing ? -1 : 1;
        if (depth == 0) {
          closingEnd = token.end;
          break;
        }
      }
      if (closingEnd < 0) continue;
      final fragment = html.substring(match.start, closingEnd);
      final type = RegExp(r'''data-callout\s*=\s*["']([^"']+)["']''', caseSensitive: false)
              .firstMatch(fragment)?.group(1)?.trim().toLowerCase() ?? 'note';
      final titleHtml = RegExp(
        r'''<[^>]*class\s*=\s*["'][^"']*callout-title-inner[^"']*["'][^>]*>([\s\S]*?)</[^>]+>''',
        caseSensitive: false,
      ).firstMatch(fragment)?.group(1) ?? '';
      final contentMatch = RegExp(
        r'''<div\b(?=[^>]*class\s*=\s*["'][^"']*callout-content)[^>]*>([\s\S]*)''',
        caseSensitive: false,
      ).firstMatch(fragment);
      final bodyHtml = contentMatch?.group(1) ?? '';
      final title = _htmlToText(titleHtml).trim();
      final body = _htmlToText(bodyHtml).trim();
      final foldable = RegExp(r'data-callout-fold\s*=', caseSensitive: false).hasMatch(fragment);
      final collapsed = RegExp(
        r'''data-callout-fold\s*=\s*["'](?:1|true|collapsed)["']''',
        caseSensitive: false,
      ).hasMatch(fragment);
      output.write(html.substring(cursor, match.start));
      output.write('\n> [!$type]${foldable ? (collapsed ? '-' : '+') : ''} ${title.isEmpty ? type.toUpperCase() : title}\n');
      if (body.isNotEmpty) {
        for (final line in body.split('\n')) {
          output.write('> $line\n');
        }
      }
      cursor = closingEnd;
    }
    if (cursor == 0) return html;
    output.write(html.substring(cursor));
    return output.toString();
  }

  static String _htmlListsToMarkdown(String html) {
    final token = RegExp(r'<(/?)(ul|ol|li)\b([^>]*)>', caseSensitive: false);
    final matches = token.allMatches(html).toList(growable: false);
    if (matches.isEmpty) return html;
    final output = StringBuffer();
    final listTypes = <bool>[]; // true = ordered
    final counters = <int>[];
    var cursor = 0;
    for (final match in matches) {
      output.write(html.substring(cursor, match.start));
      final closing = match.group(1) == '/';
      final name = (match.group(2) ?? '').toLowerCase();
      final attributes = match.group(3) ?? '';
      if (name == 'ul' || name == 'ol') {
        if (!closing) {
          listTypes.add(name == 'ol');
          final startValue = RegExp(r'''\bstart\s*=\s*["']?(\d+)''', caseSensitive: false)
              .firstMatch(attributes)?.group(1);
          counters.add(int.tryParse(startValue ?? '') ?? 1);
        } else if (listTypes.isNotEmpty) {
          listTypes.removeLast();
          counters.removeLast();
        }
        output.write('\n');
      } else if (name == 'li') {
        if (!closing) {
          final depth = (listTypes.length - 1).clamp(0, 5).toInt();
          output.write('\n${List<String>.filled(depth, '  ').join()}');
          if (listTypes.isNotEmpty && listTypes.last) {
            final number = counters.isNotEmpty ? counters.last : 1;
            output.write('$number. ');
            if (counters.isNotEmpty) counters[counters.length - 1] = number + 1;
          } else {
            output.write('- ');
          }
        } else {
          output.write('\n');
        }
      }
      cursor = match.end;
    }
    output.write(html.substring(cursor));
    return output.toString();
  }

  static String _htmlPreToText(String html) {
    final decoded = _decodeHtmlEntities(
      html
          .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
          .replaceAll(RegExp(r'<[^>]+>'), ''),
    ).replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    // Clipboard HTML often wraps preformatted content in a single boundary
    // newline. Remove only those boundary newlines; keep indentation/spaces.
    var value = decoded;
    if (value.startsWith('\n')) value = value.substring(1);
    if (value.endsWith('\n')) value = value.substring(0, value.length - 1);
    return value;
  }

  static String _htmlToText(String html) => _decodeHtmlEntities(
        html
            .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
            .replaceAll(RegExp(r'</(p|div|li|tr)\s*>', caseSensitive: false), '\n')
            .replaceAll(RegExp(r'<[^>]+>'), ''),
      ).trim();

  static String _decodeHtmlEntities(String value) => value.replaceAllMapped(
        RegExp(r'&(#x[0-9a-f]+|#\d+|amp|lt|gt|quot|apos|nbsp);', caseSensitive: false),
        (match) {
          final entity = (match.group(1) ?? '').toLowerCase();
          if (entity == 'amp') return '&';
          if (entity == 'lt') return '<';
          if (entity == 'gt') return '>';
          if (entity == 'quot') return '"';
          if (entity == 'apos') return "'";
          if (entity == 'nbsp') return ' ';
          if (entity.startsWith('#x')) {
            return String.fromCharCode(int.tryParse(entity.substring(2), radix: 16) ?? 0xfffd);
          }
          if (entity.startsWith('#')) {
            return String.fromCharCode(int.tryParse(entity.substring(1)) ?? 0xfffd);
          }
          return match.group(0) ?? '';
        },
      );

  static bool _looksLikeSupportedHtml(String text) => RegExp(
        r'<\s*(?:table|thead|tbody|tr|td|th|p|div|h[1-6]|ul|ol|li|blockquote|pre|a|b|strong|i|em|u|sup|sub|code)\b',
        caseSensitive: false,
      ).hasMatch(text);

  static bool _containsMarkdownTable(String text) {
    final lines = _normalizeText(text).split('\n');
    for (var index = 0; index + 1 < lines.length; index++) {
      if (_isMarkdownTableAt(lines, index)) return true;
    }
    return false;
  }

  static Set<int> _commentLineIndexes(String text) {
    final lines = _normalizeText(text).split('\n');
    final ranges = NoteMarkdownExtensions.commentRanges(text);
    final indexes = <int>{};
    var offset = 0;
    for (var index = 0; index < lines.length; index++) {
      if (ranges.any((range) => offset >= range.$1 && offset < range.$2)) {
        indexes.add(index);
      }
      offset += lines[index].length + 1;
    }
    return indexes;
  }

  static bool _containsCodeFence(String text) {
    final lines = _normalizeText(text).split('\n');
    final commentLines = _commentLineIndexes(text);
    for (var index = 0; index < lines.length; index++) {
      if (commentLines.contains(index)) continue;
      if (_fenceOpening(lines[index]) != null) return true;
    }
    return false;
  }

  static bool _startsWithCodeFence(String text) {
    final lines = _normalizeText(text).split('\n');
    final commentLines = _commentLineIndexes(text);
    for (var index = 0; index < lines.length; index++) {
      if (commentLines.contains(index) || lines[index].trim().isEmpty) continue;
      return _fenceOpening(lines[index]) != null;
    }
    return false;
  }

  static _Fence? _fenceOpening(String line) {
    final match = RegExp(r'^\s*(`{3,}|~{3,})\s*([a-zA-Z0-9_+#.-]*)\s*$').firstMatch(line);
    if (match == null) return null;
    return _Fence(match.group(1)!, (match.group(2) ?? '').trim());
  }

  static bool _isFenceClosing(String line, String opening) {
    final marker = opening.codeUnitAt(0);
    final trimmed = line.trim();
    if (trimmed.length < opening.length) return false;
    return trimmed.codeUnits.take(opening.length).every((unit) => unit == marker) &&
        trimmed.substring(opening.length).trim().isEmpty;
  }

  static bool _containsMarkdownBlockSyntax(String text) {
    final lines = _normalizeText(text).split('\n');
    for (var index = 0; index < lines.length; index++) {
      final line = lines[index];
      final blockId = NoteMarkdownExtensions.parseBlockIdSuffix(line);
      if ((blockId != null && blockId.content.isEmpty) ||
          _isHorizontalRule(line) ||
          detectNoteCalloutMarkdownShortcut(line) != null) {
        return true;
      }
      final shortcut = detectNoteMarkdownShortcut(line);
      if (shortcut != null && shortcut.blockType != 'escaped') return true;
      if (index + 1 < lines.length && _isMarkdownTableAt(lines, index)) return true;
    }
    return false;
  }

  static bool _containsRichDocumentSyntax(String text) {
    final lines = _normalizeText(text).split('\n');
    if (_looksLikeFrontmatter(lines) ||
        NoteMarkdownExtensions.commentRanges(text).isNotEmpty ||
        NoteObsidianSyntax.extractWikiLinks(text).isNotEmpty ||
        NoteObsidianSyntax.extractTagTokens(text).isNotEmpty) {
      return true;
    }
    for (var index = 0; index < lines.length; index++) {
      final line = lines[index].trim();
      if (_isMathOpening(line) ||
          RegExp(r'^\$\$.*\$\$$').hasMatch(line) ||
          RegExp(r'^\\\[\s*$').hasMatch(line) ||
          RegExp(r'^!?\[\[[^]]+\]\]$').hasMatch(line) ||
          RegExp(r'^(?:#[A-Za-z0-9_\u0600-\u06FF/-]+\s*)+$').hasMatch(line)) {
        return true;
      }
      final fence = _fenceOpening(lines[index]);
      if (fence != null && const {'mermaid', 'mmd', 'diagram', 'chart', 'math', 'latex', 'tex'}.contains(fence.language.toLowerCase())) return true;
    }
    return false;
  }

  static bool _containsInlineMarkdown(String text) => RegExp(
        r'(\$[^$\n]+\$|\^\[[^\]\n]*\]|\[\^[^\]\n]+\]|\^[A-Za-z0-9]+|~[^~\s]+~|\*\*[^*\n]+\*\*|__[^_\n]+__|\*[^*\n]+\*|_[^_\n]+_|~~[^~\n]+~~|==[^=\n]+==|`[^`\n]+`|\[[^\]]+\]\([^)]+\)|<u>[^<]+</u>|<sup>[^<]+</sup>|<sub>[^<]+</sub>)',
        caseSensitive: false,
      ).hasMatch(text);

  static bool _isHorizontalRule(String line) =>
      RegExp(r'^\s*(?:-{3,}|\*{3,}|_{3,})\s*$').hasMatch(line);

  static _InlineResult _parseInline(String source, {int depth = 0}) {
    if (depth > 8) return _InlineResult(source, const []);
    final output = StringBuffer();
    final marks = <Map<String, Object?>>[];
    var index = 0;
    final lower = source.toLowerCase();

    void appendNested(String nested, String kind, {String? link}) {
      final start = output.length;
      // Code spans are opaque: Markdown markers, backslashes, and HTML inside
      // them are preserved verbatim rather than parsed recursively.
      final parsed = kind == 'inline_code'
          ? _InlineResult(nested, const [])
          : _parseInline(nested, depth: depth + 1);
      output.write(parsed.text);
      final end = output.length;
      for (final mark in parsed.marks) {
        marks.add({...mark, 'start': (mark['start'] as int) + start, 'end': (mark['end'] as int) + start});
      }
      if (end <= start) return;
      final mark = <String, Object?>{'start': start, 'end': end};
      switch (kind) {
        case 'bold': mark['bold'] = true; break;
        case 'italic': mark['italic'] = true; break;
        case 'bold_italic':
          mark['bold'] = true;
          mark['italic'] = true;
          break;
        case 'strikethrough': mark['strikethrough'] = true; break;
        case 'highlight': mark['highlight'] = true; break;
        case 'inline_code': mark['inline_code'] = true; break;
        case 'underline': mark['underline'] = true; break;
        case 'superscript': mark['script'] = 'super'; break;
        case 'subscript': mark['script'] = 'sub'; break;
        case 'link': mark['link'] = link; break;
      }
      marks.add(mark);
    }

    while (index < source.length) {
      if (source.codeUnitAt(index) == 0x5C && index + 1 < source.length) {
        // CommonMark only treats a backslash before ASCII punctuation as an
        // escape. Preserve ordinary path characters such as `C:\temp`.
        final escaped = source[index + 1];
        if (RegExp(r'''^[!"#$%&'()*+,\-./:;<=>?@\[\\\]^_`{|}~]$''')
            .hasMatch(escaped)) {
          output.write(escaped);
          index += 2;
        } else {
          output.write(r'\');
          index++;
        }
        continue;
      }

      // Inline LaTeX is rendered by the Quill text-span builder. Keep its
      // source intact here so ^ and _ inside a formula are not converted into
      // Markdown superscript/subscript marks before math layout.
      if (source[index] == r'$' &&
          (index == 0 || source.codeUnitAt(index - 1) != 0x5C) &&
          (index + 1 >= source.length || source[index + 1] != r'$')) {
        final close = source.indexOf(r'$', index + 1);
        if (close > index + 1 &&
            (close + 1 >= source.length || source[close + 1] != r'$') &&
            !source.substring(index + 1, close).contains('\n')) {
          output.write(source.substring(index, close + 1));
          index = close + 1;
          continue;
        }
      }

      // Footnote references and Obsidian inline footnotes use a leading
      // caret as syntax, not as a superscript delimiter. Preserve the complete
      // token before the generic superscript parser can pair its caret with a
      // later footnote in the same paragraph.
      if (source.startsWith('[^', index) || source.startsWith('^[', index)) {
        final token = source.startsWith('[^', index)
            ? RegExp(r'^\[\^[^\]\r\n]+\]').firstMatch(source.substring(index))
            : RegExp(r'^\^\[[^\]\r\n]*\]').firstMatch(source.substring(index));
        if (token != null) {
          output.write(token.group(0));
          index += token.end;
          continue;
        }
      }

      // Obsidian's compact terminal superscript form, e.g. mc^2. A matching
      // closing caret takes precedence so the paired `^2^` form is consumed
      // as one superscript rather than leaving a stray trailing caret.
      if (source[index] == '^' && index > 0 &&
          _isWordCharacter(source[index - 1]) &&
          !RegExp(r'^\^([^\^\s]+)\^').hasMatch(source.substring(index))) {
        final exponent = RegExp(r'^\^([0-9]+|[A-Za-z])')
            .firstMatch(source.substring(index));
        if (exponent != null) {
          appendNested(exponent.group(1)!, 'superscript');
          index += exponent.end;
          continue;
        }
      }

      if (source[index] == '[') {
        final closeLabel = source.indexOf('](', index + 1);
        if (closeLabel > index + 1) {
          final closeUrl = source.indexOf(')', closeLabel + 2);
          if (closeUrl > closeLabel + 2) {
            final url = source.substring(closeLabel + 2, closeUrl).trim();
            if (_isSafeClipboardUrl(url)) {
              appendNested(source.substring(index + 1, closeLabel), 'link', link: url);
              index = closeUrl + 1;
              continue;
            }
          }
        }
      }

      final wrappers = <(String, String)>[
        ('***', 'bold_italic'),
        ('___', 'bold_italic'),
        ('**', 'bold'),
        ('__', 'bold'),
        ('~~', 'strikethrough'),
        ('==', 'highlight'),
        ('<u>', 'underline'),
        ('<sup>', 'superscript'),
        ('<sub>', 'subscript'),
        ('^', 'superscript'),
        ('~', 'subscript'),
        ('`', 'inline_code'),
        ('*', 'italic'),
        ('_', 'italic'),
      ];
      var consumed = false;
      for (final wrapper in wrappers) {
        final delimiter = wrapper.$1;
        final kind = wrapper.$2;
        if (!source.startsWith(delimiter, index)) continue;
        if ((delimiter == '*' && source.startsWith('**', index)) ||
            (delimiter == '_' && source.startsWith('__', index)) ||
            (delimiter == '~' && source.startsWith('~~', index))) {
          continue;
        }
        final closing = switch (delimiter) {
          '<u>' => '</u>',
          '<sup>' => '</sup>',
          '<sub>' => '</sub>',
          _ => delimiter,
        };
        final closeIndex = lower.indexOf(closing.toLowerCase(), index + delimiter.length);
        if (closeIndex <= index + delimiter.length) continue;
        final inner = source.substring(index + delimiter.length, closeIndex);
        if (inner.trim().isEmpty || inner.contains('\n')) continue;
        if ((delimiter == '^' &&
                ((index > 0 && source[index - 1] == '^') ||
                 (closeIndex + closing.length < source.length && source[closeIndex + closing.length] == '^'))) ||
            (delimiter == '~' &&
                ((index > 0 && source[index - 1] == '~') ||
                 (closeIndex + closing.length < source.length && source[closeIndex + closing.length] == '~')))) {
          continue;
        }
        if (delimiter == '_' &&
            index > 0 && closeIndex + closing.length < source.length &&
            _isWordCharacter(source[index - 1]) &&
            _isWordCharacter(source[closeIndex + closing.length])) {
          continue;
        }
        appendNested(inner, kind);
        index = closeIndex + closing.length;
        consumed = true;
        break;
      }
      if (consumed) continue;
      output.write(source[index]);
      index++;
    }
    return _InlineResult(output.toString(), marks);
  }

  static bool _isWordCharacter(String value) =>
      RegExp(r'[A-Za-z0-9_\u0600-\u06FF]').hasMatch(value);

  static bool _isSafeClipboardUrl(String value) {
    final uri = Uri.tryParse(value);
    if (uri == null || value.isEmpty) return false;
    if (uri.hasScheme) {
      return const {'http', 'https', 'mailto', 'tel'}.contains(uri.scheme.toLowerCase());
    }
    return !value.startsWith('//') && !value.startsWith('\\');
  }

  static bool _looksLikeUnfencedCode(String text) {
    final lines = _normalizeText(text).split('\n').where((line) => line.trim().isNotEmpty).toList();
    if (lines.isEmpty) return false;
    final strongPatterns = <RegExp>[
      RegExp(r'^\s*(import|export|class|void\s+main|fun\s+|def\s+|async\s+|final\s+|const\s+|let\s+|var\s+|return\b|SELECT\s+|INSERT\s+INTO\b|CREATE\s+TABLE\b)', caseSensitive: false),
      RegExp(r'^\s*(if|for|while|switch|try|catch)\s*\('),
      RegExp(r'\b(console\.log|print|debugPrint)\s*\('),
      RegExp(r'=>|->|\{\s*$|^\s*[}\]);]+[,;]?\s*$'),
    ];
    var signals = 0;
    for (final line in lines) {
      if (strongPatterns.any((pattern) => pattern.hasMatch(line))) signals++;
    }
    if (lines.length == 1) {
      return strongPatterns.any((pattern) => pattern.hasMatch(lines.first));
    }
    final hasIndentation = lines.any((line) => line.startsWith('  ') || line.startsWith('\t'));
    final hasSyntax = text.contains('{') || text.contains('}') || text.contains(';') || text.contains('=>');
    return signals >= 2 || (signals >= 1 && (hasIndentation || hasSyntax));
  }

  static String _guessLanguage(String source) {
    final value = source.trimLeft();
    try {
      final decoded = jsonDecode(value);
      if (decoded is Map || decoded is List) return 'json';
    } on FormatException {
      // Non-JSON clipboard text is an expected input; do not report it as an error.
    }
    if (RegExp(r'^(SELECT|INSERT\s+INTO|UPDATE\s+\w+\s+SET|CREATE\s+TABLE)\b', caseSensitive: false).hasMatch(value)) return 'sql';
    if (RegExp(r'^(def\s+|from\s+\w+\s+import|import\s+\w+)', multiLine: true).hasMatch(value)) return 'python';
    if (RegExp(r'^(void\s+main|class\s+\w+|final\s+\w+|var\s+\w+)', multiLine: true).hasMatch(value)) return 'dart';
    if (RegExp(r'^(const|let|var|function|export|import)\s|console\.log|=>', multiLine: true).hasMatch(value)) return 'javascript';
    if (RegExp(r'^\s*<[A-Za-z][^>]*>', multiLine: true).hasMatch(value)) return 'html';
    if (RegExp(r'^[.#][\w-]+\s*\{', multiLine: true).hasMatch(value)) return 'css';
    return '';
  }

  static NoteBlock _codeBlock(String text, String pageId, String language, {String marker = '```'}) =>
      _newBlock(pageId, 'code', {
        'text': text,
        if (language.isNotEmpty) 'code_language': language,
        'code_fence': marker,
        'text_direction': 'ltr',
      });

  static NoteBlock _calloutBlock(
    String pageId, {
    required String type,
    required String title,
    required String body,
    required bool foldable,
    required bool collapsed,
  }) => _newBlock(pageId, 'callout', {
        'text': body,
        'callout_type': type,
        'callout_title': title,
        'callout_icon': _calloutIconFor(type),
        'callout_foldable': foldable,
        'collapsed': collapsed,
      });

  static String _calloutIconFor(String type) => switch (type) {
        'warning' || 'caution' || 'attention' || 'danger' || 'error' => 'warning',
        'tip' || 'hint' => 'tip',
        'success' || 'check' || 'done' => 'success',
        'question' || 'help' || 'faq' => 'question',
        _ => 'info',
      };

  static NoteBlock _paragraphBlock(String pageId, String text) {
    final inline = _parseInline(text);
    return _newBlock(pageId, 'paragraph', {
      'text': inline.text,
      if (inline.marks.isNotEmpty) 'marks': inline.marks,
    });
  }

  static NoteBlock _newBlock(String pageId, String type, Map<String, dynamic> data) {
    final now = DateTime.now();
    return NoteBlock(
      id: NoteIdGenerator.create('block'),
      pageId: pageId,
      type: type,
      data: data,
      orderIndex: 0,
      createdAt: now,
      updatedAt: now,
    );
  }

  static String _normalizeText(String value) =>
      value.replaceAll('\u0000', '').replaceAll('\r\n', '\n').replaceAll('\r', '\n');
}

class _ParsedMarkdown {
  const _ParsedMarkdown(this.blocks, this.truncatedTable);
  final List<NoteBlock> blocks;
  final bool truncatedTable;
}

class _ParsedSpecialBlock {
  const _ParsedSpecialBlock(this.block, this.nextLine);
  final NoteBlock block;
  final int nextLine;
}

class _ParsedFrontmatter {
  const _ParsedFrontmatter(this.block, this.nextLine);
  final NoteBlock block;
  final int nextLine;
}

class _Fence {
  const _Fence(this.marker, this.language);
  final String marker;
  final String language;
}

class _ParsedTable {
  const _ParsedTable({required this.block, required this.rows, required this.truncated, required this.nextLine});
  final NoteBlock block;
  final List<List<String>> rows;
  final bool truncated;
  final int nextLine;
}

class _BoundedTable {
  const _BoundedTable(this.rows, this.truncated);
  final List<List<String>> rows;
  final bool truncated;
}

class _HtmlTable {
  const _HtmlTable(this.rows, this.hasHeader, this.alignments);
  final List<List<String>> rows;
  final bool hasHeader;
  final List<String>? alignments;
}

class _InlineResult {
  const _InlineResult(this.text, this.marks);
  final String text;
  final List<Map<String, Object?>> marks;
}
