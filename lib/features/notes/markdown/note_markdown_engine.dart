import 'package:markdown/markdown.dart' as md;

import '../services/note_link_reference_codec.dart';
import 'note_markdown_ast.dart';
import 'note_markdown_safety.dart';

/// Parses Observant Markdown into one ephemeral AST.
///
/// CommonMark/GFM parsing, Observant extension normalization and reference
/// extraction happen in one pipeline. The AST is in-memory only; the exact
/// input String remains the source of truth.
class NoteMarkdownEngine {
  const NoteMarkdownEngine();

  NoteMarkdownDocument parse(String contentMd) {
    final diagnostics = <NoteMarkdownDiagnostic>[];
    final prepared = _prepare(contentMd, diagnostics);
    final nodes = _parsePrepared(
      prepared,
      rootSource: contentMd,
      diagnostics: diagnostics,
      depth: 0,
    );
    final blocks = _attachAnchors(nodes, diagnostics, contentMd);
    _validateFootnotes(blocks, diagnostics);
    _addMermaidDiagnostics(blocks, diagnostics);
    final references = _extractReferences(blocks);
    return NoteMarkdownDocument(
      source: contentMd,
      blocks: blocks,
      references: references,
      diagnostics: diagnostics,
    );
  }

  List<NoteMarkdownNode> _parsePrepared(
    _PreparedMarkdown prepared, {
    required String rootSource,
    required List<NoteMarkdownDiagnostic> diagnostics,
    required int depth,
  }) {
    if (depth > 12) {
      diagnostics.add(
        NoteMarkdownDiagnostic(
          code: 'markdown-nesting-limit',
          message: 'Markdown nesting exceeded the supported depth.',
          range: NoteMarkdownSourceRange(0, rootSource.length),
          isError: true,
        ),
      );
      return [
        NoteMarkdownNode(
          type: NoteMarkdownNodeType.unknown,
          range: NoteMarkdownSourceRange(0, rootSource.length),
          rawSource: rootSource,
          text: rootSource,
        ),
      ];
    }

    List<md.Node> parsed;
    try {
      final document = md.Document(
        extensionSet: md.ExtensionSet.gitHubFlavored,
        encodeHtml: false,
      );
      parsed = document.parse(prepared.text);
    } catch (_) {
      diagnostics.add(
        NoteMarkdownDiagnostic(
          code: 'markdown-parser-recovery',
          message: 'The Markdown parser could not complete this document; source was preserved.',
          range: NoteMarkdownSourceRange(0, rootSource.length),
          isError: true,
        ),
      );
      return [
        NoteMarkdownNode(
          type: NoteMarkdownNodeType.unknown,
          range: NoteMarkdownSourceRange(0, rootSource.length),
          rawSource: rootSource,
          text: rootSource,
        ),
      ];
    }

    final mapper = _SourceMapper(prepared, rootSource);
    final blocks = <NoteMarkdownNode>[];
    for (final node in parsed) {
      final markerText = node.textContent.trim();
      final special = prepared.specialBlocks[markerText];
      if (special != null) {
        if (special.kind == _SpecialKind.footnoteDefinition) {
          final definitionChildren = special.body.isEmpty
              ? const <NoteMarkdownNode>[]
              : _parsePrepared(
                  _prepareNested(special, diagnostics),
                  rootSource: rootSource,
                  diagnostics: diagnostics,
                  depth: depth + 1,
                );
          blocks.add(
            NoteMarkdownNode(
              type: NoteMarkdownNodeType.footnoteDefinition,
              range: special.range,
              rawSource: _slice(rootSource, special.range),
              referenceId: special.title,
              children: definitionChildren,
            ),
          );
        } else if (special.kind == _SpecialKind.htmlTable) {
          blocks.add(
            _parseHeaderlessHtmlTable(special, rootSource, diagnostics),
          );
        } else if (special.kind == _SpecialKind.anchor) {
          final markerText = '^' + special.title;
          blocks.add(
            NoteMarkdownNode(
              type: NoteMarkdownNodeType.paragraph,
              range: special.range,
              rawSource: _slice(rootSource, special.range),
              children: [
                NoteMarkdownNode(
                  type: NoteMarkdownNodeType.text,
                  range: special.range,
                  rawSource: _slice(rootSource, special.range),
                  text: markerText,
                ),
              ],
            ),
          );
        } else {
          final nested = special.kind == _SpecialKind.toggle
              ? _parsePrepared(
                  _prepareNested(special, diagnostics),
                  rootSource: rootSource,
                  diagnostics: diagnostics,
                  depth: depth + 1,
                )
              : const <NoteMarkdownNode>[];
          blocks.add(
            NoteMarkdownNode(
              type: special.kind == _SpecialKind.toggle
                  ? NoteMarkdownNodeType.toggle
                  : NoteMarkdownNodeType.mathBlock,
              range: special.range,
              rawSource: _slice(rootSource, special.range),
              text: special.body,
              title: special.title,
              initiallyExpanded: special.initiallyExpanded,
              children: nested,
            ),
          );
        }
        continue;
      }

      final range = mapper.blockRange(node);
      final converted = _convertBlock(
        node,
        range,
        mapper,
        rootSource,
        diagnostics,
      );
      if (converted != null) blocks.add(converted);
    }
    return blocks;
  }

  _PreparedMarkdown _prepare(
    String source,
    List<NoteMarkdownDiagnostic> diagnostics, {
    int baseOffset = 0,
  }) {
    final lines = source.split('\n');
    final starts = <int>[];
    var offset = 0;
    for (final line in lines) {
      starts.add(offset);
      offset += line.length + 1;
    }

    final replacements = <_Replacement>[];
    var fenceMarker = '';
    var fenceLength = 0;
    var fenceStart = -1;
    var lineIndex = 0;

    while (lineIndex < lines.length) {
      final line = lines[lineIndex];
      final fence = RegExp(r'^ {0,3}(\x60{3,}|~{3,})').firstMatch(line);
      if (fence != null) {
        final marker = fence.group(1)!;
        if (fenceMarker.isEmpty) {
          fenceMarker = marker.substring(0, 1);
          fenceLength = marker.length;
          fenceStart = baseOffset + starts[lineIndex];
        } else if (marker.startsWith(fenceMarker) &&
            marker.length >= fenceLength) {
          fenceMarker = '';
          fenceLength = 0;
          fenceStart = -1;
        }
        lineIndex++;
        continue;
      }
      if (fenceMarker.isNotEmpty) {
        lineIndex++;
        continue;
      }

      final footnote = RegExp(r'^ {0,3}\[\^([^\]]+)\]:[ \t]*(.*)$')
          .firstMatch(line);
      if (footnote != null) {
        var lastLine = lineIndex;
        var continuation = lineIndex + 1;
        while (continuation < lines.length) {
          final nextLine = lines[continuation];
          if (nextLine.trim().isEmpty) {
            final nextIsIndented =
                continuation + 1 < lines.length &&
                RegExp(r'^(?: {2,}|\t)').hasMatch(lines[continuation + 1]);
            if (nextIsIndented) {
              lastLine = continuation + 1;
              continuation += 2;
              continue;
            }
            break;
          }
          if (RegExp(r'^(?: {2,}|\t)').hasMatch(nextLine)) {
            lastLine = continuation;
            continuation++;
            continue;
          }
          break;
        }

        final bodyText = footnote.group(2) ?? '';
        final bodyStart =
            starts[lineIndex] +
            (bodyText.isEmpty
                ? line.length
                : line.indexOf(bodyText, footnote.start));
        final blockEnd = starts[lastLine] + lines[lastLine].length;
        final body = source.substring(bodyStart, blockEnd);
        replacements.add(
          _Replacement(
            start: starts[lineIndex],
            end: blockEnd,
            special: _SpecialBlock(
              token: _token(replacements.length),
              kind: _SpecialKind.footnoteDefinition,
              range: NoteMarkdownSourceRange(
                baseOffset + starts[lineIndex],
                baseOffset + blockEnd,
              ),
              body: body,
              bodyOffset: baseOffset + bodyStart,
              title: footnote.group(1)!.trim(),
            ),
          ),
        );
        lineIndex = lastLine + 1;
        continue;
      }

      final anchorMarker = RegExp(r'^ {0,3}\^(.+?)\s*$').firstMatch(line);
      if (anchorMarker != null) {
        final blockEnd = starts[lineIndex] + line.length;
        replacements.add(
          _Replacement(
            start: starts[lineIndex],
            end: blockEnd,
            special: _SpecialBlock(
              token: _token(replacements.length),
              kind: _SpecialKind.anchor,
              range: NoteMarkdownSourceRange(
                baseOffset + starts[lineIndex],
                baseOffset + blockEnd,
              ),
              body: '',
              bodyOffset: baseOffset + blockEnd,
              title: anchorMarker.group(1)!.trim(),
            ),
          ),
        );
        lineIndex++;
        continue;
      }

      final tableOpening = RegExp(
        r'^ {0,3}<table>\s*$',
        caseSensitive: false,
      ).hasMatch(line);
      if (tableOpening) {
        var close = lineIndex + 1;
        while (close < lines.length &&
            !RegExp(
              r'^ {0,3}</table>\s*$',
              caseSensitive: false,
            ).hasMatch(lines[close])) {
          close++;
        }
        if (close < lines.length) {
          final blockEnd = starts[close] + lines[close].length;
          replacements.add(
            _Replacement(
              start: starts[lineIndex],
              end: blockEnd,
              special: _SpecialBlock(
                token: _token(replacements.length),
                kind: _SpecialKind.htmlTable,
                range: NoteMarkdownSourceRange(
                  baseOffset + starts[lineIndex],
                  baseOffset + blockEnd,
                ),
                body: source.substring(starts[lineIndex], blockEnd),
                bodyOffset: baseOffset + starts[lineIndex],
              ),
            ),
          );
          lineIndex = close + 1;
          continue;
        }
        diagnostics.add(
          NoteMarkdownDiagnostic(
            code: 'unclosed-html-table',
            message: 'An unclosed HTML table was kept as inert source.',
            range: NoteMarkdownSourceRange(
              baseOffset + starts[lineIndex],
              baseOffset + source.length,
            ),
          ),
        );
      }

      final details = RegExp(
        r'^ {0,3}<details(\s+open)?\s*>\s*$',
        caseSensitive: false,
      ).firstMatch(line);
      if (details != null) {
        final close = _findDetailsClose(lines, lineIndex + 1);
        if (close == null) {
          diagnostics.add(
            NoteMarkdownDiagnostic(
              code: 'unclosed-toggle',
              message: 'An unclosed details block was preserved as source.',
              range: NoteMarkdownSourceRange(
                baseOffset + starts[lineIndex],
                baseOffset + source.length,
              ),
              isError: true,
            ),
          );
          lineIndex++;
          continue;
        }

        final summaryLine = lineIndex + 1;
        final summary = summaryLine < close
            ? RegExp(
                r'^ {0,3}<summary>(.*?)</summary>\s*$',
                caseSensitive: false,
              ).firstMatch(lines[summaryLine])
            : null;
        final blockEnd = starts[close] + lines[close].length;
        if (summary == null ||
            !RegExp(
              r'^ {0,3}</details>\s*$',
              caseSensitive: false,
            ).hasMatch(lines[close])) {
          diagnostics.add(
            NoteMarkdownDiagnostic(
              code: 'toggle-summary-missing',
              message:
                  'A malformed details block was preserved as inert source.',
              range: NoteMarkdownSourceRange(
                baseOffset + starts[lineIndex],
                baseOffset + blockEnd,
              ),
            ),
          );
          lineIndex++;
          continue;
        }

        final bodyStartLine = summaryLine + 1;
        final bodyStart = bodyStartLine < lines.length
            ? starts[bodyStartLine]
            : starts[close];
        final body = source.substring(bodyStart, starts[close]);
        replacements.add(
          _Replacement(
            start: starts[lineIndex],
            end: blockEnd,
            special: _SpecialBlock(
              token: _token(replacements.length),
              kind: _SpecialKind.toggle,
              range: NoteMarkdownSourceRange(
                baseOffset + starts[lineIndex],
                baseOffset + blockEnd,
              ),
              body: body,
              bodyOffset: baseOffset + bodyStart,
              title: _stripHtml(summary.group(1) ?? ''),
              initiallyExpanded: details.group(1) != null,
            ),
          ),
        );
        lineIndex = close + 1;
        continue;
      }

      if (line.trim() == r'$$') {
        var close = lineIndex + 1;
        while (close < lines.length && lines[close].trim() != r'$$') {
          close++;
        }
        if (close == lines.length) {
          diagnostics.add(
            NoteMarkdownDiagnostic(
              code: 'unclosed-display-math',
              message:
                  'An unclosed display-math delimiter was preserved as source.',
              range: NoteMarkdownSourceRange(
                baseOffset + starts[lineIndex],
                baseOffset + starts[lineIndex] + line.length,
              ),
            ),
          );
          lineIndex++;
          continue;
        }
        final bodyStart = lineIndex + 1 < lines.length
            ? starts[lineIndex + 1]
            : starts[close];
        final body = source.substring(bodyStart, starts[close]).trimRight();
        final blockEnd = starts[close] + lines[close].length;
        replacements.add(
          _Replacement(
            start: starts[lineIndex],
            end: blockEnd,
            special: _SpecialBlock(
              token: _token(replacements.length),
              kind: _SpecialKind.math,
              range: NoteMarkdownSourceRange(
                baseOffset + starts[lineIndex],
                baseOffset + blockEnd,
              ),
              body: body,
              bodyOffset: baseOffset + bodyStart,
            ),
          ),
        );
        lineIndex = close + 1;
        continue;
      }

      if (RegExp(r'^ {0,3}<details\b', caseSensitive: false).hasMatch(line)) {
        diagnostics.add(
          NoteMarkdownDiagnostic(
            code: 'unsafe-toggle-attributes',
            message: 'Only the open boolean attribute is allowed on details.',
            range: NoteMarkdownSourceRange(
              baseOffset + starts[lineIndex],
              baseOffset + starts[lineIndex] + line.length,
            ),
          ),
        );
      }
      lineIndex++;
    }

    if (fenceMarker.isNotEmpty && fenceStart >= 0) {
      diagnostics.add(
        NoteMarkdownDiagnostic(
          code: 'unclosed-code-fence',
          message: 'An unclosed code fence was preserved as a code block.',
          range: NoteMarkdownSourceRange(
            fenceStart,
            baseOffset + source.length,
          ),
        ),
      );
    }

    if (replacements.isEmpty) {
      return _PreparedMarkdown.identity(source, baseOffset);
    }

    final output = StringBuffer();
    final offsetMap = <int>[];
    final specials = <String, _SpecialBlock>{};
    var cursor = 0;

    void copySource(int start, int end) {
      for (var index = start; index < end; index++) {
        output.write(source[index]);
        offsetMap.add(baseOffset + index);
      }
    }

    for (final replacement in replacements) {
      if (replacement.start < cursor) continue;
      copySource(cursor, replacement.start);
      final special = replacement.special;
      specials[special.token] = special;
      if (output.isNotEmpty && !output.toString().endsWith('\n')) {
        output.write('\n');
        offsetMap.add(baseOffset + replacement.start);
      }
      output.write(special.token);
      for (var index = 0; index < special.token.length; index++) {
        offsetMap.add(baseOffset + replacement.start);
      }
      output.write('\n\n');
      offsetMap
        ..add(baseOffset + replacement.end)
        ..add(baseOffset + replacement.end);
      cursor = replacement.end;
      if (cursor < source.length && source[cursor] == '\n') cursor++;
    }
    copySource(cursor, source.length);
    offsetMap.add(baseOffset + source.length);
    return _PreparedMarkdown(
      text: output.toString(),
      offsetMap: offsetMap,
      specialBlocks: specials,
      baseOffset: baseOffset,
    );
  }

  _PreparedMarkdown _prepareNested(
    _SpecialBlock special,
    List<NoteMarkdownDiagnostic> diagnostics,
  ) {
    return _prepare(special.body, diagnostics, baseOffset: special.bodyOffset);
  }

  int? _findDetailsClose(List<String> lines, int start) {
    var nesting = 1;
    var fenceMarker = '';
    var fenceLength = 0;
    for (var index = start; index < lines.length; index++) {
      final line = lines[index];
      final fence = RegExp(r'^ {0,3}(\x60{3,}|~{3,})').firstMatch(line);
      if (fence != null) {
        final marker = fence.group(1)!;
        if (fenceMarker.isEmpty) {
          fenceMarker = marker.substring(0, 1);
          fenceLength = marker.length;
        } else if (marker.startsWith(fenceMarker) &&
            marker.length >= fenceLength) {
          fenceMarker = '';
          fenceLength = 0;
        }
        continue;
      }
      if (fenceMarker.isNotEmpty) continue;
      if (RegExp(
        r'^ {0,3}<details(\s+open)?\s*>',
        caseSensitive: false,
      ).hasMatch(line)) {
        nesting++;
      } else if (RegExp(
        r'^ {0,3}</details>\s*$',
        caseSensitive: false,
      ).hasMatch(line)) {
        nesting--;
        if (nesting == 0) return index;
      }
    }
    return null;
  }

  NoteMarkdownNode? _convertBlock(
    md.Node node,
    NoteMarkdownSourceRange range,
    _SourceMapper mapper,
    String source,
    List<NoteMarkdownDiagnostic> diagnostics,
  ) {
    if (node is! md.Element) {
      return NoteMarkdownNode(
        type: NoteMarkdownNodeType.unknown,
        range: range,
        rawSource: _slice(source, range),
        text: node.textContent,
      );
    }

    final tag = node.tag.toLowerCase();
    final raw = _slice(source, range);
    final children = _convertChildren(
      node.children ?? const <md.Node>[],
      range,
      mapper,
      source,
      diagnostics,
    );

    if (tag.length == 2 && tag.startsWith('h')) {
      final level = int.tryParse(tag.substring(1));
      if (level != null && level >= 1 && level <= 6) {
        return NoteMarkdownNode(
          type: NoteMarkdownNodeType.heading,
          range: range,
          rawSource: raw,
          level: level,
          children: children,
        );
      }
    }

    switch (tag) {
      case 'p':
        return _parseFootnoteDefinition(node, range, raw) ??
            NoteMarkdownNode(
              type: NoteMarkdownNodeType.paragraph,
              range: range,
              rawSource: raw,
              children: children,
            );
      case 'blockquote':
        return _convertBlockquote(range, raw, children);
      case 'ul':
        return NoteMarkdownNode(
          type: NoteMarkdownNodeType.unorderedList,
          range: range,
          rawSource: raw,
          children: children,
        );
      case 'ol':
        return NoteMarkdownNode(
          type: NoteMarkdownNodeType.orderedList,
          range: range,
          rawSource: raw,
          startNumber: int.tryParse(node.attributes['start'] ?? '1') ?? 1,
          children: children,
        );
      case 'li':
        return _convertListItem(range, raw, children);
      case 'pre':
        return _convertCodeBlock(node, range, raw);
      case 'hr':
        return NoteMarkdownNode(
          type: NoteMarkdownNodeType.thematicBreak,
          range: range,
          rawSource: raw,
        );
      case 'table':
        if (node.attributes.isNotEmpty) {
          diagnostics.add(
            NoteMarkdownDiagnostic(
              code: 'html-attributes-not-allowed',
              message: 'HTML table containers do not accept attributes.',
              range: range,
            ),
          );
          final htmlRange = _expandHtmlElementRange(source, range, tag);
          return _rawHtmlNode(htmlRange, _slice(source, htmlRange));
        }
        return NoteMarkdownNode(
          type: NoteMarkdownNodeType.table,
          range: range,
          rawSource: raw,
          children: children,
        );
      case 'thead':
      case 'tbody':
        if (node.attributes.isNotEmpty) {
          diagnostics.add(
            NoteMarkdownDiagnostic(
              code: 'html-attributes-not-allowed',
              message: 'HTML table section elements do not accept attributes.',
              range: range,
            ),
          );
          final htmlRange = _expandHtmlElementRange(source, range, tag);
          return _rawHtmlNode(htmlRange, _slice(source, htmlRange));
        }
        return NoteMarkdownNode(
          type: NoteMarkdownNodeType.unknown,
          range: range,
          rawSource: raw,
          children: children,
        );
      case 'tr':
        if (node.attributes.isNotEmpty) {
          diagnostics.add(
            NoteMarkdownDiagnostic(
              code: 'html-attributes-not-allowed',
              message: 'HTML table rows do not accept attributes.',
              range: range,
            ),
          );
          final htmlRange = _expandHtmlElementRange(source, range, tag);
          return _rawHtmlNode(htmlRange, _slice(source, htmlRange));
        }
        return NoteMarkdownNode(
          type: NoteMarkdownNodeType.tableRow,
          range: range,
          rawSource: raw,
          children: children,
        );
      case 'th':
      case 'td':
        final alignment = node.attributes['align']?.toLowerCase() ?? 'default';
        if (!node.attributes.keys.every((key) => key == 'align') ||
            (node.attributes.containsKey('align') &&
                !const {'left', 'center', 'right'}.contains(alignment))) {
          diagnostics.add(
            NoteMarkdownDiagnostic(
              code: 'html-attributes-not-allowed',
              message: 'HTML table cells only accept left, center, or right alignment.',
              range: range,
            ),
          );
          final htmlRange = _expandHtmlElementRange(source, range, tag);
          return _rawHtmlNode(htmlRange, _slice(source, htmlRange));
        }
        return NoteMarkdownNode(
          type: NoteMarkdownNodeType.tableCell,
          range: range,
          rawSource: raw,
          alignment: const {'left', 'center', 'right'}.contains(alignment)
              ? alignment
              : 'default',
          attributes: {'header': tag == 'th' ? 'true' : 'false'},
          children: children,
        );
      case 'details':
        return _convertHtmlToggle(
          node,
          range,
          raw,
          mapper,
          source,
          diagnostics,
        );
      case 'u':
      case 'sup':
      case 'sub':
        if (node.attributes.isNotEmpty) {
          diagnostics.add(
            NoteMarkdownDiagnostic(
              code: 'html-attributes-not-allowed',
              message: 'Inline HTML extension attributes are not allowed.',
              range: range,
            ),
          );
          final htmlRange = _expandHtmlElementRange(source, range, tag);
          return _rawHtmlNode(htmlRange, _slice(source, htmlRange));
        }
        return NoteMarkdownNode(
          type: tag == 'u'
              ? NoteMarkdownNodeType.underline
              : tag == 'sup'
              ? NoteMarkdownNodeType.superscript
              : NoteMarkdownNodeType.subscript,
          range: range,
          rawSource: raw,
          children: children,
        );
      case 'br':
        if (node.attributes.isNotEmpty) {
          diagnostics.add(
            NoteMarkdownDiagnostic(
              code: 'html-attributes-not-allowed',
              message: 'The br extension does not accept attributes.',
              range: range,
            ),
          );
          final htmlRange = _expandHtmlElementRange(source, range, tag);
          return _rawHtmlNode(htmlRange, _slice(source, htmlRange));
        }
        return NoteMarkdownNode(
          type: NoteMarkdownNodeType.hardBreak,
          range: range,
          rawSource: raw,
        );
      case 'a':
      case 'img':
        if (_isRawHtmlReference(source, range, node.attributes)) {
          diagnostics.add(
            NoteMarkdownDiagnostic(
              code: 'html-link-not-canonical',
              message: 'Raw HTML links and images are inert; use Markdown link syntax.',
              range: range,
            ),
          );
          final htmlRange = _expandHtmlElementRange(source, range, tag);
          return _rawHtmlNode(
            htmlRange,
            _slice(source, htmlRange),
            node.textContent,
          );
        }
        return _convertLinkOrImage(
          node,
          range,
          range,
          mapper,
          raw,
          children,
          diagnostics,
        );
      default:
        if (_isSafeStructuralHtml(tag, node.attributes)) {
          return NoteMarkdownNode(
            type: NoteMarkdownNodeType.unknown,
            range: range,
            rawSource: raw,
            children: children,
          );
        }
        diagnostics.add(
          NoteMarkdownDiagnostic(
            code: 'html-element-not-allowed',
            message: 'An HTML element outside the Observant allowlist was kept inert.',
            range: range,
          ),
        );
        final htmlRange = _expandHtmlElementRange(source, range, tag);
        return _rawHtmlNode(
          htmlRange,
          _slice(source, htmlRange),
          node.textContent,
        );
    }
  }

  List<NoteMarkdownNode> _convertChildren(
    List<md.Node> nodes,
    NoteMarkdownSourceRange parentRange,
    _SourceMapper mapper,
    String source,
    List<NoteMarkdownDiagnostic> diagnostics,
  ) {
    final result = <NoteMarkdownNode>[];
    for (final node in nodes) {
      if (node is md.Text) {
        final range = mapper.inlineRange(node.text, parentRange);
        result.addAll(_parseInlineText(node.text, range, source, diagnostics));
      } else if (node is md.Element && _isBlockTag(node.tag)) {
        final range = mapper.inlineRange(node.textContent, parentRange);
        final converted = _convertBlock(
          node,
          range,
          mapper,
          source,
          diagnostics,
        );
        if (converted != null) result.add(converted);
      } else {
        final range = mapper.inlineRange(node.textContent, parentRange);
        result.add(
          _convertInlineElement(
            node,
            range,
            parentRange,
            mapper,
            source,
            diagnostics,
          ),
        );
      }
    }
    return result;
  }

  bool _isBlockTag(String tag) {
    final value = tag.toLowerCase();
    return const {
          'p',
          'blockquote',
          'ul',
          'ol',
          'li',
          'pre',
          'hr',
          'table',
          'thead',
          'tbody',
          'tr',
          'th',
          'td',
          'details',
        }.contains(value) ||
        (value.length == 2 &&
            value.startsWith('h') &&
            int.tryParse(value.substring(1)) != null);
  }

  NoteMarkdownNode _convertInlineElement(
    md.Node node,
    NoteMarkdownSourceRange range,
    NoteMarkdownSourceRange parentRange,
    _SourceMapper mapper,
    String source,
    List<NoteMarkdownDiagnostic> diagnostics,
  ) {
    if (node is! md.Element) {
      return NoteMarkdownNode(
        type: NoteMarkdownNodeType.text,
        range: range,
        rawSource: _slice(source, range),
        text: node.textContent,
      );
    }
    final tag = node.tag.toLowerCase();
    final raw = _slice(source, range);
    final children = _convertChildren(
      node.children ?? const <md.Node>[],
      range.length == 0 ? parentRange : range,
      mapper,
      source,
      diagnostics,
    );

    switch (tag) {
      case 'strong':
        return NoteMarkdownNode(
          type: NoteMarkdownNodeType.strong,
          range: range,
          rawSource: raw,
          children: children,
        );
      case 'em':
        return NoteMarkdownNode(
          type: NoteMarkdownNodeType.emphasis,
          range: range,
          rawSource: raw,
          children: children,
        );
      case 'del':
        final rawHasSingleTildeMarkers =
            raw.startsWith('~') &&
            !raw.startsWith('~~') &&
            raw.endsWith('~') &&
            !raw.endsWith('~~');
        final sourceHasSingleTildeMarkers =
            range.start > 0 &&
            range.end < source.length &&
            source.codeUnitAt(range.start - 1) == 126 &&
            source.codeUnitAt(range.end) == 126 &&
            (range.start < 2 || source.codeUnitAt(range.start - 2) != 126) &&
            (range.end + 1 >= source.length ||
                source.codeUnitAt(range.end + 1) != 126) &&
            source.substring(range.start, range.end) == node.textContent;
        final singleTilde =
            rawHasSingleTildeMarkers || sourceHasSingleTildeMarkers;
        return NoteMarkdownNode(
          type: singleTilde
              ? NoteMarkdownNodeType.subscript
              : NoteMarkdownNodeType.strikethrough,
          range: range,
          rawSource: raw,
          text: singleTilde ? node.textContent : '',
          children: children,
        );
      case 'code':
        return NoteMarkdownNode(
          type: NoteMarkdownNodeType.inlineCode,
          range: range,
          rawSource: raw,
          text: node.textContent,
        );
      case 'input':
        final attrs = node.attributes;
        final taskCheckbox =
            attrs['type'] == 'checkbox' &&
            attrs.keys.every(
              (key) =>
                  const {'type', 'disabled', 'checked', 'class'}.contains(key),
            );
        if (taskCheckbox) {
          return NoteMarkdownNode(
            type: NoteMarkdownNodeType.unknown,
            range: range,
            rawSource: raw,
            attributes: {
              'taskCheckbox': 'true',
              'checked': attrs.containsKey('checked') ? 'true' : 'false',
            },
          );
        }
        diagnostics.add(
          NoteMarkdownDiagnostic(
            code: 'html-element-not-allowed',
            message: 'An HTML element outside the Observant allowlist was kept inert.',
            range: range,
          ),
        );
        return _rawHtmlNode(range, raw);
      case 'a':
      case 'img':
        if (_isRawHtmlReference(source, parentRange, node.attributes)) {
          diagnostics.add(
            NoteMarkdownDiagnostic(
              code: 'html-link-not-canonical',
              message: 'Raw HTML links and images are inert; use Markdown link syntax.',
              range: range,
            ),
          );
          final htmlRange = _expandHtmlElementRange(source, range, tag);
          return _rawHtmlNode(
            htmlRange,
            _slice(source, htmlRange),
            node.textContent,
          );
        }
        return _convertLinkOrImage(
          node,
          range,
          parentRange,
          mapper,
          raw,
          children,
          diagnostics,
        );
      case 'u':
      case 'sup':
      case 'sub':
        if (node.attributes.isNotEmpty) {
          diagnostics.add(
            NoteMarkdownDiagnostic(
              code: 'html-attributes-not-allowed',
              message: 'Inline HTML extension attributes are not allowed.',
              range: range,
            ),
          );
          final htmlRange = _expandHtmlElementRange(source, range, tag);
          return _rawHtmlNode(htmlRange, _slice(source, htmlRange));
        }
        return NoteMarkdownNode(
          type: tag == 'u'
              ? NoteMarkdownNodeType.underline
              : tag == 'sup'
              ? NoteMarkdownNodeType.superscript
              : NoteMarkdownNodeType.subscript,
          range: range,
          rawSource: raw,
          children: children,
        );
      case 'br':
        if (node.attributes.isNotEmpty) {
          diagnostics.add(
            NoteMarkdownDiagnostic(
              code: 'html-attributes-not-allowed',
              message: 'The br extension does not accept attributes.',
              range: range,
            ),
          );
          final htmlRange = _expandHtmlElementRange(source, range, tag);
          return _rawHtmlNode(htmlRange, _slice(source, htmlRange));
        }
        return NoteMarkdownNode(
          type: NoteMarkdownNodeType.hardBreak,
          range: range,
          rawSource: raw,
        );
      default:
        if (_isSafeInlineHtml(tag, node.attributes)) {
          return NoteMarkdownNode(
            type: NoteMarkdownNodeType.unknown,
            range: range,
            rawSource: raw,
            children: children,
          );
        }
        diagnostics.add(
          NoteMarkdownDiagnostic(
            code: 'html-element-not-allowed',
            message: 'An HTML element outside the Observant allowlist was kept inert.',
            range: range,
          ),
        );
        final htmlRange = _expandHtmlElementRange(source, range, tag);
        return _rawHtmlNode(
          htmlRange,
          _slice(source, htmlRange),
          node.textContent,
        );
    }
  }

  NoteMarkdownNode _convertLinkOrImage(
    md.Element node,
    NoteMarkdownSourceRange range,
    NoteMarkdownSourceRange parentRange,
    _SourceMapper mapper,
    String raw,
    List<NoteMarkdownNode> children,
    List<NoteMarkdownDiagnostic> diagnostics,
  ) {
    final isImage = node.tag.toLowerCase() == 'img';
    final destination = node.attributes[isImage ? 'src' : 'href'] ?? '';
    final label = isImage
        ? (node.attributes['alt'] ?? '')
        : _plainText(children);
    final validation = _validateDestination(destination);
    final destinationRange = mapper.destinationRange(
      destination,
      parentRange,
      range,
    );
    if (!validation.isAllowed) {
      diagnostics.add(
        NoteMarkdownDiagnostic(
          code: validation.code,
          message: 'The link destination is invalid or unsupported and remains inactive.',
          range: destinationRange,
        ),
      );
    }
    return NoteMarkdownNode(
      type: isImage ? NoteMarkdownNodeType.image : NoteMarkdownNodeType.link,
      range: range,
      rawSource: raw,
      label: label,
      destination: destination,
      attributes: _referenceAttributes(validation, isImage, destinationRange),
      children: children,
    );
  }

  NoteMarkdownNode _convertBlockquote(
    NoteMarkdownSourceRange range,
    String raw,
    List<NoteMarkdownNode> children,
  ) {
    if (children.isEmpty ||
        children.first.type != NoteMarkdownNodeType.paragraph) {
      return NoteMarkdownNode(
        type: NoteMarkdownNodeType.blockquote,
        range: range,
        rawSource: raw,
        children: children,
      );
    }
    final firstText = _plainText([children.first]);
    final header = firstText.split('\n').first;
    final match = RegExp(
      r'^\s*\[!([A-Za-z][A-Za-z0-9_-]*)\]([+-])?(?:[ \t]+(.*))?$',
    ).firstMatch(header);
    if (match == null) {
      return NoteMarkdownNode(
        type: NoteMarkdownNodeType.blockquote,
        range: range,
        rawSource: raw,
        children: children,
      );
    }
    final title = (match.group(3) ?? '').trim();
    final remainder = firstText.length > header.length
        ? firstText.substring(header.length).replaceFirst(RegExp(r'^\n'), '')
        : '';
    final updated = List<NoteMarkdownNode>.of(children);
    final first = children.first;
    final inline = _removeCalloutHeader(
      first.children,
      header.length,
      remainder,
    );
    if (inline.isEmpty) {
      updated.removeAt(0);
    } else {
      updated[0] = first.copyWith(children: inline);
    }
    final fold = match.group(2) ?? '';
    return NoteMarkdownNode(
      type: NoteMarkdownNodeType.callout,
      range: range,
      rawSource: raw,
      calloutType: (match.group(1) ?? 'note').toLowerCase(),
      title: title,
      isCollapsible: fold.isNotEmpty,
      initiallyExpanded: fold == '+',
      children: updated,
    );
  }

  NoteMarkdownNode _convertListItem(
    NoteMarkdownSourceRange range,
    String raw,
    List<NoteMarkdownNode> children,
  ) {
    final checked = _taskCheckboxValue(children);
    var updated = _removeTaskCheckboxNodes(children);
    bool? status = checked;
    if (status == null) {
      final sourceMarker = RegExp(r'^\s*(?:[-+*]|\d+[.)])\s+\[([ xX])\]')
          .firstMatch(raw);
      if (sourceMarker != null) {
        status = sourceMarker.group(1)!.toLowerCase() == 'x';
      }
    }
    if (status == null && updated.isNotEmpty) {
      final text = _plainText([updated.first]);
      final marker = RegExp(r'^\s*\[([ xX])\]\s*').firstMatch(text);
      if (marker != null) {
        status = marker.group(1)!.toLowerCase() == 'x';
        updated[0] = _stripLeadingText(updated[0], marker.end);
      }
    }
    return NoteMarkdownNode(
      type: NoteMarkdownNodeType.listItem,
      range: range,
      rawSource: raw,
      checked: status,
      children: updated,
    );
  }

  bool? _taskCheckboxValue(List<NoteMarkdownNode> nodes) {
    for (final node in nodes) {
      if (node.attributes['taskCheckbox'] == 'true') {
        return node.attributes['checked'] == 'true';
      }
      final nested = _taskCheckboxValue(node.children);
      if (nested != null) return nested;
    }
    return null;
  }

  List<NoteMarkdownNode> _removeTaskCheckboxNodes(
    List<NoteMarkdownNode> nodes,
  ) {
    final result = <NoteMarkdownNode>[];
    for (final node in nodes) {
      if (node.attributes['taskCheckbox'] == 'true') continue;
      if (node.children.isEmpty) {
        result.add(node);
      } else {
        result.add(
          node.copyWith(children: _removeTaskCheckboxNodes(node.children)),
        );
      }
    }
    return result;
  }

  NoteMarkdownNode _stripLeadingText(NoteMarkdownNode node, int count) {
    if (node.type == NoteMarkdownNodeType.text) {
      return node.copyWith(
        text: node.text.substring(count.clamp(0, node.text.length)),
      );
    }
    if (node.children.isEmpty) return node;
    final children = List<NoteMarkdownNode>.of(node.children);
    children[0] = _stripLeadingText(children[0], count);
    return node.copyWith(children: children);
  }

  NoteMarkdownNode _convertCodeBlock(
    md.Element node,
    NoteMarkdownSourceRange range,
    String raw,
  ) {
    final code = (node.children ?? const <md.Node>[])
        .whereType<md.Element>()
        .where((child) => child.tag.toLowerCase() == 'code')
        .toList();
    final codeNode = code.isEmpty ? null : code.first;
    final source = codeNode?.textContent ?? node.textContent;
    final className = codeNode?.attributes['class'] ?? '';
    final language = className.startsWith('language-')
        ? className.substring('language-'.length).toLowerCase()
        : '';
    if (const {'math', 'latex', 'tex', 'katex'}.contains(language)) {
      return NoteMarkdownNode(
        type: NoteMarkdownNodeType.mathBlock,
        range: range,
        rawSource: raw,
        text: source,
        language: language,
      );
    }
    if (language == 'mermaid' ||
        const {
          'mmd',
          'diagram',
          'chart',
          'flowchart',
          'mindmap',
          'gantt',
          'erd',
          'erdiagram',
          'sequencediagram',
          'classdiagram',
          'statediagram',
        }.contains(language)) {
      return NoteMarkdownNode(
        type: NoteMarkdownNodeType.mermaidBlock,
        range: range,
        rawSource: raw,
        text: source,
        language: language,
      );
    }
    return NoteMarkdownNode(
      type: NoteMarkdownNodeType.codeBlock,
      range: range,
      rawSource: raw,
      text: source,
      language: language,
    );
  }

  NoteMarkdownNode? _parseFootnoteDefinition(
    md.Element node,
    NoteMarkdownSourceRange range,
    String raw,
  ) {
    final text = node.textContent;
    final match = RegExp(
      r'^\[\^([^\]]+)\]:\s*(.*)$',
      dotAll: true,
    ).firstMatch(text.trim());
    if (match == null) return null;
    return NoteMarkdownNode(
      type: NoteMarkdownNodeType.footnoteDefinition,
      range: range,
      rawSource: raw,
      referenceId: match.group(1)!.trim(),
      children: [
        NoteMarkdownNode(
          type: NoteMarkdownNodeType.text,
          range: range,
          text: match.group(2) ?? '',
        ),
      ],
    );
  }

  NoteMarkdownNode _convertHtmlToggle(
    md.Element node,
    NoteMarkdownSourceRange range,
    String raw,
    _SourceMapper mapper,
    String source,
    List<NoteMarkdownDiagnostic> diagnostics,
  ) {
    final allowed = node.attributes.keys.every((key) => key == 'open');
    final children = node.children ?? const <md.Node>[];
    final summaryList = children
        .whereType<md.Element>()
        .where((child) => child.tag.toLowerCase() == 'summary')
        .toList();
    if (!allowed || summaryList.isEmpty) {
      diagnostics.add(
        NoteMarkdownDiagnostic(
          code: 'unsafe-toggle-attributes',
          message: 'A malformed details block was kept inert.',
          range: range,
        ),
      );
      return _rawHtmlNode(range, raw, node.textContent);
    }
    final summary = summaryList.first;
    final body = children.where((child) => child != summary).toList();
    return NoteMarkdownNode(
      type: NoteMarkdownNodeType.toggle,
      range: range,
      rawSource: raw,
      title: summary.textContent,
      initiallyExpanded: node.attributes.containsKey('open'),
      children: _convertChildren(body, range, mapper, source, diagnostics),
    );
  }

  List<NoteMarkdownNode> _parseInlineText(
    String input,
    NoteMarkdownSourceRange range,
    String source,
    List<NoteMarkdownDiagnostic> diagnostics,
  ) {
    if (input.isEmpty) return const [];
    final result = <NoteMarkdownNode>[];
    final buffer = StringBuffer();
    final sourceOffsets = _mapInlineSourceOffsets(input, range, source);

    NoteMarkdownSourceRange mappedRange(int start, int end) {
      final firstIndex = start.clamp(0, input.length).toInt();
      final lastIndex = end.clamp(firstIndex, input.length).toInt();
      final first = sourceOffsets[firstIndex];
      final last = sourceOffsets[lastIndex];
      return NoteMarkdownSourceRange(first, last < first ? first : last);
    }

    bool isEscaped(int offset) =>
        _isEscapedAtAbsolute(source, sourceOffsets[offset]);

    var plainStart = 0;

    void flush(int end) {
      if (buffer.isEmpty) {
        plainStart = end;
        return;
      }
      final text = buffer.toString();
      final tokenRange = mappedRange(plainStart, end);
      result.add(
        NoteMarkdownNode(
          type: NoteMarkdownNodeType.text,
          range: tokenRange,
          rawSource: _slice(source, tokenRange),
          text: text,
        ),
      );
      buffer.clear();
      plainStart = end;
    }

    var index = 0;
    while (index < input.length) {
      if (input[index] == '<' && !isEscaped(index)) {
        final opening = RegExp(r'<([A-Za-z][A-Za-z0-9-]*)(\s+[^<>]*?)?\s*/?>')
            .matchAsPrefix(input, index);
        if (opening != null) {
          final tag = opening.group(1)!.toLowerCase();
          final attributes = (opening.group(2) ?? '').trim();
          final openingText = opening.group(0)!;
          final selfClosing = openingText.endsWith('/>');
          const voidTags = {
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
          const safeInlineTags = {'u', 'sup', 'sub', 'br'};
          final isBareAllowedTag =
              safeInlineTags.contains(tag) && attributes.isEmpty;
          final canClose = !selfClosing && !voidTags.contains(tag);
          final closingPattern = RegExp(
            r'</\s*' + RegExp.escape(tag) + r'\s*>',
            caseSensitive: false,
          );
          final closing = canClose
              ? closingPattern.firstMatch(input.substring(opening.end))
              : null;

          if (isBareAllowedTag && (tag == 'br' || closing != null)) {
            flush(index);
            if (tag == 'br') {
              final tokenRange = mappedRange(index, opening.end);
              result.add(
                NoteMarkdownNode(
                  type: NoteMarkdownNodeType.hardBreak,
                  range: tokenRange,
                  rawSource: _slice(source, tokenRange),
                ),
              );
              index = opening.end;
            } else {
              final closeStart = opening.end + closing!.start;
              final after = opening.end + closing.end;
              final tokenRange = mappedRange(index, after);
              final childSource = input.substring(opening.end, closeStart);
              result.add(
                NoteMarkdownNode(
                  type: switch (tag) {
                    'u' => NoteMarkdownNodeType.underline,
                    'sup' => NoteMarkdownNodeType.superscript,
                    _ => NoteMarkdownNodeType.subscript,
                  },
                  range: tokenRange,
                  rawSource: _slice(source, tokenRange),
                  children: _parseInlineText(
                    childSource,
                    mappedRange(opening.end, closeStart),
                    source,
                    diagnostics,
                  ),
                ),
              );
              index = after;
            }
            plainStart = index;
            continue;
          }

          flush(index);
          var after = opening.end;
          if (closing != null) {
            after = opening.end + closing.end;
          } else if (canClose) {
            after = input.length;
            diagnostics.add(
              NoteMarkdownDiagnostic(
                code: 'unclosed-inline-html-element',
                message:
                    'An unclosed HTML element was preserved as inert source.',
                range: mappedRange(index, after),
              ),
            );
          }
          final tokenRange = mappedRange(index, after);
          final attributesRejected = safeInlineTags.contains(tag);
          diagnostics.add(
            NoteMarkdownDiagnostic(
              code: attributesRejected
                  ? 'html-attributes-not-allowed'
                  : 'html-element-not-allowed',
              message: attributesRejected
                  ? 'Inline HTML extension attributes are not allowed.'
                  : 'An HTML element outside the Observant allowlist was kept inert.',
              range: tokenRange,
            ),
          );
          result.add(
            _rawHtmlNode(
              tokenRange,
              _slice(source, tokenRange),
              input.substring(index, after),
            ),
          );
          index = after;
          plainStart = index;
          continue;
        }
      }

      if (!isEscaped(index) && input.startsWith('%%', index)) {
        final end = input.indexOf('%%', index + 2);
        if (end >= 0) {
          flush(index);
          final after = end + 2;
          final tokenRange = mappedRange(index, after);
          result.add(
            NoteMarkdownNode(
              type: NoteMarkdownNodeType.comment,
              range: tokenRange,
              rawSource: _slice(source, tokenRange),
              text: input.substring(index + 2, end),
            ),
          );
          index = after;
          plainStart = index;
          continue;
        }
        diagnostics.add(
          NoteMarkdownDiagnostic(
            code: 'unclosed-obsidian-comment',
            message: 'An unmatched comment marker is literal text.',
            range: mappedRange(index, index + 2),
          ),
        );
      }

      final isEmbed = input.startsWith('![[', index);
      if (!isEscaped(index) && (isEmbed || input.startsWith('[[', index))) {
        final bodyStart = index + (isEmbed ? 3 : 2);
        final close = input.indexOf(']]', bodyStart);
        if (close > bodyStart) {
          flush(index);
          final body = input.substring(bodyStart, close);
          final segments = body.split('|');
          final target = segments.first.trim();
          final alias = segments.length > 1
              ? segments.skip(1).join('|').trim()
              : '';
          final after = close + 2;
          final tokenRange = mappedRange(index, after);
          result.add(
            NoteMarkdownNode(
              type: NoteMarkdownNodeType.wikiLink,
              range: tokenRange,
              rawSource: _slice(source, tokenRange),
              referenceId: target,
              destination: target,
              label: alias.isEmpty ? target : alias,
              attributes: {'embed': isEmbed ? 'true' : 'false'},
            ),
          );
          index = after;
          plainStart = index;
          continue;
        }
      }

      if (!isEscaped(index) && input.startsWith('^[', index)) {
        final close = _matchingBracket(input, index + 1);
        if (close > index + 2) {
          flush(index);
          final after = close + 1;
          final tokenRange = mappedRange(index, after);
          result.add(
            NoteMarkdownNode(
              type: NoteMarkdownNodeType.inlineFootnote,
              range: tokenRange,
              rawSource: _slice(source, tokenRange),
              text: input.substring(index + 2, close),
            ),
          );
          index = after;
          plainStart = index;
          continue;
        }
      }

      if (!isEscaped(index) && input.startsWith('[^', index)) {
        final close = input.indexOf(']', index + 2);
        if (close > index + 2) {
          flush(index);
          final after = close + 1;
          final tokenRange = mappedRange(index, after);
          result.add(
            NoteMarkdownNode(
              type: NoteMarkdownNodeType.footnoteReference,
              range: tokenRange,
              rawSource: _slice(source, tokenRange),
              referenceId: input.substring(index + 2, close).trim(),
            ),
          );
          index = after;
          plainStart = index;
          continue;
        }
      }

      if (!isEscaped(index) && input.startsWith('==', index)) {
        final close = input.indexOf('==', index + 2);
        if (close > index + 2) {
          flush(index);
          final after = close + 2;
          final tokenRange = mappedRange(index, after);
          result.add(
            NoteMarkdownNode(
              type: NoteMarkdownNodeType.highlight,
              range: tokenRange,
              rawSource: _slice(source, tokenRange),
              children: [
                NoteMarkdownNode(
                  type: NoteMarkdownNodeType.text,
                  range: tokenRange,
                  text: input.substring(index + 2, close),
                ),
              ],
            ),
          );
          index = after;
          plainStart = index;
          continue;
        }
      }

      if (!isEscaped(index) &&
          input[index] == r'$' &&
          !input.startsWith(r'$$', index)) {
        var close = input.indexOf(r'$', index + 1);
        // An escaped dollar is TeX content, not the end of the Observant
        // inline-math range. Match the opening delimiter's escape rule.
        while (close >= 0 && isEscaped(close)) {
          close = input.indexOf(r'$', close + 1);
        }
        if (close > index + 1) {
          final expression = input.substring(index + 1, close);
          if (!expression.contains('\n') && expression.trim().isEmpty) {
            // Keep an empty delimiter pair literal and consume it together.
            // Otherwise its closing '
      }

      final superscript = isEscaped(index)
          ? null
          : _matchDelimited(input, index, '^');
      if (superscript != null) {
        flush(index);
        final tokenRange = mappedRange(index, superscript.$2);
        result.add(
          NoteMarkdownNode(
            type: NoteMarkdownNodeType.superscript,
            range: tokenRange,
            rawSource: _slice(source, tokenRange),
            text: superscript.$1,
          ),
        );
        index = superscript.$2;
        plainStart = index;
        continue;
      }

      final subscript = isEscaped(index)
          ? null
          : _matchDelimited(input, index, '~');
      if (subscript != null && !input.startsWith('~~', index)) {
        flush(index);
        final tokenRange = mappedRange(index, subscript.$2);
        result.add(
          NoteMarkdownNode(
            type: NoteMarkdownNodeType.subscript,
            range: tokenRange,
            rawSource: _slice(source, tokenRange),
            text: subscript.$1,
          ),
        );
        index = subscript.$2;
        plainStart = index;
        continue;
      }

      final tagEnd = isEscaped(index) ? index : _tagEnd(input, index);
      if (tagEnd > index) {
        flush(index);
        final tokenRange = mappedRange(index, tagEnd);
        final tag = input.substring(index + 1, tagEnd);
        result.add(
          NoteMarkdownNode(
            type: NoteMarkdownNodeType.tag,
            range: tokenRange,
            rawSource: _slice(source, tokenRange),
            text: tag,
            label: '#' + tag,
          ),
        );
        index = tagEnd;
        plainStart = index;
        continue;
      }

      buffer.write(input[index]);
      index++;
    }
    flush(input.length);
    return result;
  }

  List<NoteMarkdownNode> _attachAnchors(
    List<NoteMarkdownNode> blocks,
    List<NoteMarkdownDiagnostic> diagnostics,
    String source,
  ) {
    final updated = <int, NoteMarkdownNode>{};
    final markerNodes = <int>{};
    final seen = <String>{};
    final markerPattern = RegExp(r'^ {0,3}\^(.+?)\s*$');
    final idPattern = RegExp(r'^[A-Za-z][A-Za-z0-9-]{0,63}$');

    var lineStart = 0;
    while (lineStart <= source.length) {
      final newline = source.indexOf('\n', lineStart);
      final rawLineEnd = newline < 0 ? source.length : newline;
      final lineEnd =
          rawLineEnd > lineStart && source.codeUnitAt(rawLineEnd - 1) == 13
          ? rawLineEnd - 1
          : rawLineEnd;
      final line = source.substring(lineStart, lineEnd);
      final marker = markerPattern.firstMatch(line);
      if (marker != null) {
        final markerRange = NoteMarkdownSourceRange(lineStart, lineEnd);
        final id = marker.group(1)!.trim();
        var markerNodeIndex = -1;

        for (var index = 0; index < blocks.length; index++) {
          final node = blocks[index];
          if (node.type == NoteMarkdownNodeType.paragraph &&
              node.range.start == lineStart &&
              _plainText([node]).trim() == '^' + id) {
            markerNodeIndex = index;
            markerNodes.add(index);
            break;
          }
        }

        if (!idPattern.hasMatch(id)) {
          diagnostics.add(
            NoteMarkdownDiagnostic(
              code: 'invalid-block-anchor',
              message: 'The explicit anchor does not match the Observant anchor grammar.',
              range: markerRange,
            ),
          );
        } else if (!seen.add(id)) {
          diagnostics.add(
            NoteMarkdownDiagnostic(
              code: 'duplicate-block-anchor',
              message: 'Duplicate explicit anchor IDs are ambiguous.',
              range: markerRange,
              isError: true,
            ),
          );
        } else {
          var targetIndex = -1;

          if (markerNodeIndex >= 0) {
            for (var index = 0; index < blocks.length; index++) {
              if (index == markerNodeIndex || markerNodes.contains(index)) {
                continue;
              }
              final node = blocks[index];
              if (node.range.start < lineStart &&
                  (targetIndex < 0 ||
                      node.range.start >= blocks[targetIndex].range.start)) {
                targetIndex = index;
              }
            }
          } else {
            // Recover when Markdown merges the final anchor line into a paragraph.
            for (var index = 0; index < blocks.length; index++) {
              final node = blocks[index];
              if (node.type == NoteMarkdownNodeType.paragraph &&
                  node.range.start <= lineStart &&
                  node.range.end >= lineEnd) {
                targetIndex = index;
                break;
              }
            }
            if (targetIndex < 0) {
              for (var index = 0; index < blocks.length; index++) {
                final node = blocks[index];
                if (node.range.start < lineStart &&
                    (targetIndex < 0 ||
                        node.range.start >= blocks[targetIndex].range.start)) {
                  targetIndex = index;
                }
              }
            }
          }

          if (targetIndex < 0 || targetIndex == markerNodeIndex) {
            diagnostics.add(
              NoteMarkdownDiagnostic(
                code: 'orphan-block-anchor',
                message: 'An explicit anchor must follow a supported block.',
                range: markerRange,
              ),
            );
          } else {
            var target = updated[targetIndex] ?? blocks[targetIndex];
            if (target.range.end >= markerRange.end &&
                target.range.start < markerRange.start) {
              target = _removeAnchorMarkerSuffix(
                target,
                id,
                markerRange,
                source,
              );
            }
            updated[targetIndex] = target.copyWith(
              anchorId: id,
              anchorRange: markerRange,
            );
          }
        }
      }

      if (newline < 0) break;
      lineStart = newline + 1;
    }

    return [
      for (var index = 0; index < blocks.length; index++)
        if (!markerNodes.contains(index)) updated[index] ?? blocks[index],
    ];
  }

  NoteMarkdownNode _removeAnchorMarkerSuffix(
    NoteMarkdownNode node,
    String id,
    NoteMarkdownSourceRange markerRange,
    String source,
  ) {
    final suffix = RegExp(r'\n?\^' + RegExp.escape(id) + r'\s*$');
    final children = List<NoteMarkdownNode>.of(node.children);
    for (var index = children.length - 1; index >= 0; index--) {
      final child = children[index];
      if (child.type == NoteMarkdownNodeType.text &&
          suffix.hasMatch(child.text)) {
        final cleaned = child.text.replaceFirst(suffix, '');
        if (cleaned.isEmpty) {
          children.removeAt(index);
        } else {
          final childEnd = markerRange.start
              .clamp(child.range.start, child.range.end)
              .toInt();
          children[index] = child.copyWith(
            text: cleaned,
            rawSource: child.range.start <= markerRange.start
                ? source.substring(child.range.start, childEnd)
                : child.rawSource,
            range: NoteMarkdownSourceRange(child.range.start, childEnd),
          );
        }
        break;
      }
    }

    final end = markerRange.start
        .clamp(node.range.start, node.range.end)
        .toInt();
    return node.copyWith(
      range: NoteMarkdownSourceRange(node.range.start, end),
      rawSource: source.substring(node.range.start, end),
      children: children,
    );
  }

  List<NoteMarkdownReference> _extractReferences(
    List<NoteMarkdownNode> blocks,
  ) {
    final result = <NoteMarkdownReference>[];
    void visit(NoteMarkdownNode node, {bool ignoreTags = false}) {
      if (node.anchorId.isNotEmpty) {
        result.add(
          NoteMarkdownReference(
            type: NoteMarkdownReferenceType.anchor,
            status: NoteMarkdownReferenceStatus.validSyntax,
            uri: '',
            targetId: node.anchorId,
            label: node.anchorId,
            range: node.anchorRange ?? node.range,
          ),
        );
      }
      if (node.type == NoteMarkdownNodeType.tag && !ignoreTags) {
        result.add(
          NoteMarkdownReference(
            type: NoteMarkdownReferenceType.tag,
            status: NoteMarkdownReferenceStatus.validSyntax,
            uri: '',
            targetId: node.text,
            label: node.label,
            range: node.range,
          ),
        );
      }
      if (node.type == NoteMarkdownNodeType.wikiLink) {
        result.add(
          NoteMarkdownReference(
            type: NoteMarkdownReferenceType.legacyWikiLink,
            status: NoteMarkdownReferenceStatus.unresolved,
            uri: '',
            targetId: node.referenceId,
            label: node.label,
            range: node.range,
            isEmbed: node.attributes['embed'] == 'true',
          ),
        );
      }
      if (node.type == NoteMarkdownNodeType.link ||
          node.type == NoteMarkdownNodeType.image) {
        final validation = _validateDestination(node.destination);
        final range = _rangeFromAttributes(node.attributes, node.range);
        if (validation.type != NoteMarkdownReferenceType.externalLink ||
            validation.isAllowed) {
          final referenceType =
              validation.type == NoteMarkdownReferenceType.note &&
                  node.type == NoteMarkdownNodeType.image
              ? NoteMarkdownReferenceType.noteEmbed
              : validation.type;
          result.add(
            NoteMarkdownReference(
              type: referenceType,
              status: validation.status,
              uri: node.destination,
              targetId: validation.targetId,
              anchorId: validation.anchorId,
              label: node.label,
              range: range,
              isEmbed: node.type == NoteMarkdownNodeType.image,
            ),
          );
        }
      }

      final skipTags =
          ignoreTags ||
          node.type == NoteMarkdownNodeType.heading ||
          node.type == NoteMarkdownNodeType.codeBlock ||
          node.type == NoteMarkdownNodeType.mathBlock ||
          node.type == NoteMarkdownNodeType.mermaidBlock ||
          node.type == NoteMarkdownNodeType.comment;
      for (final child in node.children) {
        visit(child, ignoreTags: skipTags);
      }
    }

    for (final block in blocks) {
      visit(block);
    }
    return result;
  }

  NoteMarkdownNode _parseHeaderlessHtmlTable(
    _SpecialBlock special,
    String source,
    List<NoteMarkdownDiagnostic> diagnostics,
  ) {
    final outer = RegExp(
      r'^\s*<table>\s*(?:<thead>([\s\S]*?)</thead>\s*)?<tbody>([\s\S]*?)</tbody>\s*</table>\s*$',
      caseSensitive: false,
    ).firstMatch(special.body);
    if (outer == null) {
      diagnostics.add(
        NoteMarkdownDiagnostic(
          code: 'invalid-html-table',
          message: 'Only the safe table, thead, tbody, tr, th and td subset is supported.',
          range: special.range,
        ),
      );
      return _rawHtmlNode(special.range, _slice(source, special.range));
    }

    final tableRows = <NoteMarkdownNode>[];
    final rowPattern = RegExp(
      r'<tr\s*>([\s\S]*?)</tr\s*>',
      caseSensitive: false,
    );

    List<NoteMarkdownNode>? parseRows(String segment, int segmentOffset) {
      final rows = <NoteMarkdownNode>[];
      var segmentCursor = 0;
      final rowMatches = rowPattern.allMatches(segment).toList(growable: false);
      if (rowMatches.isEmpty && segment.trim().isNotEmpty) return null;

      for (final rowMatch in rowMatches) {
        if (segment
            .substring(segmentCursor, rowMatch.start)
            .trim()
            .isNotEmpty) {
          return null;
        }
        final fullRow = rowMatch.group(0)!;
        final rowText = rowMatch.group(1)!;
        final fullRowStart = segment.indexOf(fullRow, segmentCursor);
        if (fullRowStart < 0) return null;
        final contentStartInRow = fullRow.indexOf(rowText);
        if (contentStartInRow < 0) return null;
        final rowTextOffset = segmentOffset + fullRowStart + contentStartInRow;
        final lowerRow = rowText.toLowerCase();
        final cellOpening = RegExp(r'<(th|td)([^>]*)>', caseSensitive: false);
        final cells = <NoteMarkdownNode>[];
        var cellCursor = 0;

        for (final opening in cellOpening.allMatches(rowText)) {
          if (rowText.substring(cellCursor, opening.start).trim().isNotEmpty) {
            return null;
          }

          final tag = opening.group(1)!.toLowerCase();
          final attributes = (opening.group(2) ?? '').trim();
          var alignment = 'default';
          if (attributes.isNotEmpty) {
            final align = RegExp(
              r'''^align\s*=\s*(["'])(left|center|right)\1$''',
              caseSensitive: false,
            ).firstMatch(attributes);
            if (align == null) return null;
            alignment = align.group(2)!.toLowerCase();
          }

          final closingTag = '</$tag>';
          final closingStart = lowerRow.indexOf(closingTag, opening.end);
          if (closingStart < opening.end) return null;
          final closingEnd = closingStart + closingTag.length;
          final cellText = rowText.substring(opening.end, closingStart);
          final cellRange = NoteMarkdownSourceRange(
            rowTextOffset + opening.start,
            rowTextOffset + closingEnd,
          );
          final contentRange = NoteMarkdownSourceRange(
            rowTextOffset + opening.end,
            rowTextOffset + closingStart,
          );

          cells.add(
            NoteMarkdownNode(
              type: NoteMarkdownNodeType.tableCell,
              range: cellRange,
              rawSource: _slice(source, cellRange),
              alignment: alignment,
              attributes: {'header': tag == 'th' ? 'true' : 'false'},
              children: _parseInlineText(
                cellText,
                contentRange,
                source,
                diagnostics,
              ),
            ),
          );
          cellCursor = closingEnd;
        }

        if (cells.isEmpty || rowText.substring(cellCursor).trim().isNotEmpty) {
          return null;
        }
        final rowRange = NoteMarkdownSourceRange(
          segmentOffset + fullRowStart,
          segmentOffset + fullRowStart + fullRow.length,
        );
        rows.add(
          NoteMarkdownNode(
            type: NoteMarkdownNodeType.tableRow,
            range: rowRange,
            rawSource: _slice(source, rowRange),
            children: cells,
          ),
        );
        segmentCursor = rowMatch.end;
      }

      if (segment.substring(segmentCursor).trim().isNotEmpty) return null;
      return rows;
    }

    final header = outer.group(1);
    if (header != null) {
      final headerStart = special.body.indexOf(header);
      if (headerStart < 0) {
        return _rawHtmlNode(special.range, _slice(source, special.range));
      }
      final headerRows = parseRows(header, special.bodyOffset + headerStart);
      if (headerRows == null) {
        diagnostics.add(
          NoteMarkdownDiagnostic(
            code: 'invalid-html-table',
            message: 'The header contains unsupported HTML or attributes.',
            range: special.range,
          ),
        );
        return _rawHtmlNode(special.range, _slice(source, special.range));
      }
      tableRows.addAll(headerRows);
    }

    final body = outer.group(2)!;
    final tbodyOpening = RegExp(
      r'<tbody\s*>',
      caseSensitive: false,
    ).firstMatch(special.body);
    if (tbodyOpening == null) {
      return _rawHtmlNode(special.range, _slice(source, special.range));
    }
    final bodyStart = tbodyOpening.end;
    final bodyRows = parseRows(body, special.bodyOffset + bodyStart);
    if (bodyRows == null) {
      diagnostics.add(
        NoteMarkdownDiagnostic(
          code: 'invalid-html-table',
          message: 'The body contains unsupported HTML or attributes.',
          range: special.range,
        ),
      );
      return _rawHtmlNode(special.range, _slice(source, special.range));
    }
    tableRows.addAll(bodyRows);

    return NoteMarkdownNode(
      type: NoteMarkdownNodeType.table,
      range: special.range,
      rawSource: _slice(source, special.range),
      children: tableRows,
    );
  }

  void _validateFootnotes(
    List<NoteMarkdownNode> blocks,
    List<NoteMarkdownDiagnostic> diagnostics,
  ) {
    final definitions = <String, NoteMarkdownNode>{};
    final references = <NoteMarkdownNode>[];

    void collect(NoteMarkdownNode node) {
      if (node.type == NoteMarkdownNodeType.footnoteDefinition) {
        if (definitions.containsKey(node.referenceId)) {
          diagnostics.add(
            NoteMarkdownDiagnostic(
              code: 'duplicate-footnote-definition',
              message: 'A footnote label is defined more than once.',
              range: node.range,
              isError: true,
            ),
          );
        } else {
          definitions[node.referenceId] = node;
        }
      } else if (node.type == NoteMarkdownNodeType.footnoteReference) {
        references.add(node);
      }

      if (node.type == NoteMarkdownNodeType.codeBlock ||
          node.type == NoteMarkdownNodeType.inlineCode ||
          node.type == NoteMarkdownNodeType.mermaidBlock ||
          node.type == NoteMarkdownNodeType.comment ||
          node.type == NoteMarkdownNodeType.rawHtml) {
        return;
      }
      for (final child in node.children) {
        collect(child);
      }
    }

    for (final block in blocks) {
      collect(block);
    }
    for (final reference in references) {
      if (!definitions.containsKey(reference.referenceId)) {
        diagnostics.add(
          NoteMarkdownDiagnostic(
            code: 'unresolved-footnote-reference',
            message: 'A footnote reference has no matching definition.',
            range: reference.range,
          ),
        );
      }
    }
  }

  void _addMermaidDiagnostics(
    List<NoteMarkdownNode> blocks,
    List<NoteMarkdownDiagnostic> diagnostics,
  ) {
    void visit(NoteMarkdownNode node) {
      if (node.type == NoteMarkdownNodeType.mermaidBlock &&
          !NoteMarkdownSafety.isSafeMermaidSource(node.text)) {
        diagnostics.add(
          NoteMarkdownDiagnostic(
            code: 'unsafe-mermaid-source',
            message: 'The diagram contains syntax disabled in safe preview.',
            range: node.range,
          ),
        );
      }
      for (final child in node.children) {
        visit(child);
      }
    }

    for (final block in blocks) {
      visit(block);
    }
  }

  NoteMarkdownSourceRange _expandHtmlElementRange(
    String source,
    NoteMarkdownSourceRange contentRange,
    String tag,
  ) {
    final escapedTag = RegExp.escape(tag);
    final opening = RegExp(
      '<\\s*' + escapedTag + r'\b[^>]*>',
      caseSensitive: false,
    );
    final candidates = opening
        .allMatches(source)
        .where((match) => match.start <= contentRange.end)
        .toList(growable: false);
    if (candidates.isEmpty) return contentRange;

    final open = candidates.last;
    final closing = RegExp(
      r'</\s*' + escapedTag + r'\s*>',
      caseSensitive: false,
    );
    final close = closing.firstMatch(source.substring(open.end));
    if (close != null) {
      return NoteMarkdownSourceRange(open.start, open.end + close.end);
    }

    const voidElements = {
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
    if (voidElements.contains(tag.toLowerCase())) {
      return NoteMarkdownSourceRange(open.start, open.end);
    }
    return NoteMarkdownSourceRange(open.start, source.length);
  }

  _Validation _validateDestination(String destination) {
    if (destination.isEmpty ||
        RegExp(r'%(?![0-9A-Fa-f]{2})').hasMatch(destination)) {
      return _Validation.invalid('invalid-reference-uri');
    }
    if (destination.startsWith('#')) {
      String fragment;
      try {
        fragment = Uri.decodeComponent(destination.substring(1));
      } on FormatException {
        return _Validation.invalid('invalid-local-anchor');
      }
      if (fragment.startsWith('^')) {
        final anchor = fragment.substring(1);
        if (!RegExp(r'^[A-Za-z][A-Za-z0-9-]{0,63}$').hasMatch(anchor)) {
          return _Validation.invalid('invalid-local-anchor');
        }
        return _Validation(
          type: NoteMarkdownReferenceType.anchor,
          status: NoteMarkdownReferenceStatus.unresolved,
          targetId: anchor,
          anchorId: anchor,
        );
      }
    }

    Uri uri;
    try {
      uri = Uri.parse(destination);
    } on FormatException {
      return _Validation.invalid('invalid-reference-uri');
    }

    final scheme = uri.scheme.toLowerCase();
    if (scheme == 'https' || scheme == 'http' || scheme == 'mailto') {
      final safe = scheme == 'mailto'
          ? uri.path.isNotEmpty && !uri.hasAuthority
          : uri.host.isNotEmpty && uri.userInfo.isEmpty;
      return safe
          ? _Validation(
              type: NoteMarkdownReferenceType.externalLink,
              status: NoteMarkdownReferenceStatus.validSyntax,
              targetId: destination,
            )
          : _Validation.invalid('invalid-external-link');
    }
    if (scheme == 'observant-attachment') {
      final id = uri.host;
      final safe =
          id.isNotEmpty &&
          uri.path.isEmpty &&
          uri.query.isEmpty &&
          uri.fragment.isEmpty &&
          uri.userInfo.isEmpty &&
          !uri.hasPort;
      return safe
          ? _Validation(
              type: NoteMarkdownReferenceType.attachment,
              status: NoteMarkdownReferenceStatus.unresolved,
              targetId: id,
            )
          : _Validation.invalid('invalid-attachment-uri');
    }
    if (scheme == 'observant') {
      if (uri.userInfo.isNotEmpty || uri.query.isNotEmpty || uri.hasPort) {
        return _Validation.invalid('invalid-observant-uri');
      }
      final host = uri.host.toLowerCase();
      final segments = uri.pathSegments;
      if (host == 'note' && segments.length == 1 && _validId(segments.single)) {
        var anchor = '';
        if (uri.fragment.isNotEmpty) {
          String fragment;
          try {
            fragment = Uri.decodeComponent(uri.fragment);
          } on FormatException {
            return _Validation.invalid('invalid-note-anchor');
          }
          if (!RegExp(r'^\^[A-Za-z][A-Za-z0-9-]{0,63}$').hasMatch(fragment)) {
            return _Validation.invalid('invalid-note-anchor');
          }
          anchor = fragment.substring(1);
        }
        return _Validation(
          type: NoteMarkdownReferenceType.note,
          status: NoteMarkdownReferenceStatus.unresolved,
          targetId: segments.single,
          anchorId: anchor,
        );
      }
      if (host == 'quran' && segments.length == 2 && segments.first == 'ayah') {
        final id = segments.last;
        if (NoteLinkReferenceCodec.parseQuranAyahId(id) == null) {
          return _Validation.invalid('invalid-quran-reference');
        }
        return _Validation(
          type: NoteMarkdownReferenceType.quranAyah,
          status: NoteMarkdownReferenceStatus.unresolved,
          targetId: id,
        );
      }
      if (host == 'dhikr' && segments.length == 1) {
        if (NoteLinkReferenceCodec.parseDhikrId(segments.single) == null) {
          return _Validation.invalid('invalid-dhikr-reference');
        }
        return _Validation(
          type: NoteMarkdownReferenceType.dhikr,
          status: NoteMarkdownReferenceStatus.unresolved,
          targetId: segments.single,
        );
      }
      if (host == 'schedule' &&
          segments.length == 2 &&
          segments.first == 'task' &&
          _validId(segments.last)) {
        return _Validation(
          type: NoteMarkdownReferenceType.scheduleTask,
          status: NoteMarkdownReferenceStatus.unresolved,
          targetId: segments.last,
        );
      }
      if (host == 'project' &&
          segments.length == 1 &&
          _validId(segments.single)) {
        return _Validation(
          type: NoteMarkdownReferenceType.project,
          status: NoteMarkdownReferenceStatus.reserved,
          targetId: segments.single,
        );
      }
      if (host == 'notes' &&
          segments.length == 2 &&
          segments.first == 'page' &&
          _validId(segments.last)) {
        return _Validation(
          type: NoteMarkdownReferenceType.note,
          status: NoteMarkdownReferenceStatus.unresolved,
          targetId: segments.last,
        );
      }
      return _Validation.invalid('invalid-observant-uri');
    }
    if (scheme == 'observant-note' &&
        uri.host == 'page' &&
        uri.pathSegments.length == 1 &&
        _validId(uri.pathSegments.single)) {
      return _Validation(
        type: NoteMarkdownReferenceType.note,
        status: NoteMarkdownReferenceStatus.unresolved,
        targetId: uri.pathSegments.single,
      );
    }
    if (scheme == 'observant-tag' &&
        uri.host == 'tag' &&
        uri.pathSegments.length == 1) {
      return _Validation(
        type: NoteMarkdownReferenceType.invalid,
        status: NoteMarkdownReferenceStatus.inert,
        targetId: uri.pathSegments.single,
        code: 'legacy-tag-uri-inert',
      );
    }
    return _Validation.invalid('unsafe-or-unsupported-link-scheme');
  }

  bool _validId(String value) =>
      value.isNotEmpty &&
      !value.contains('/') &&
      !value.contains(r'\') &&
      !value.contains(' ') &&
      !value.contains('?') &&
      !value.contains('#');

  NoteMarkdownNode _rawHtmlNode(
    NoteMarkdownSourceRange range,
    String raw, [
    String text = '',
  ]) => NoteMarkdownNode(
    type: NoteMarkdownNodeType.rawHtml,
    range: range,
    rawSource: raw,
    text: text.isEmpty ? raw : text,
  );

  bool _isRawHtmlReference(
    String source,
    NoteMarkdownSourceRange range,
    Map<String, String> attributes,
  ) {
    final destination = attributes['href'] ?? attributes['src'] ?? '';
    final position = destination.isEmpty
        ? range.start
        : source.indexOf(destination, range.start);
    if (position < 0 || position >= range.end) return false;
    final prefixStart = (position - 32).clamp(range.start, source.length);
    final prefix = source.substring(prefixStart, position).toLowerCase();
    return prefix.contains('<a ') ||
        prefix.contains('<a>') ||
        prefix.contains('<img ') ||
        prefix.contains('<img>');
  }

  bool _isSafeStructuralHtml(String tag, Map<String, String> attributes) {
    if (tag == 'details') return attributes.keys.every((key) => key == 'open');
    if (const {'summary', 'table', 'thead', 'tbody', 'tr'}.contains(tag)) {
      return attributes.isEmpty;
    }
    if (tag == 'th' || tag == 'td') {
      return attributes.keys.every((key) => key == 'align') &&
          const {'left', 'center', 'right'}.contains(attributes['align']);
    }
    return false;
  }

  bool _isSafeInlineHtml(String tag, Map<String, String> attributes) =>
      const {'u', 'sup', 'sub', 'br'}.contains(tag) && attributes.isEmpty;

  List<NoteMarkdownNode> _removeCalloutHeader(
    List<NoteMarkdownNode> nodes,
    int chars,
    String remainder,
  ) {
    var remaining = chars;
    final result = <NoteMarkdownNode>[];
    for (final node in nodes) {
      if (remaining <= 0) {
        result.add(node);
      } else if (node.type == NoteMarkdownNodeType.text) {
        final remove = remaining.clamp(0, node.text.length);
        final left = node.text.substring(remove);
        remaining -= remove;
        if (left.isNotEmpty) result.add(node.copyWith(text: left));
      } else {
        final plain = _plainText([node]);
        if (plain.length <= remaining) {
          remaining -= plain.length;
        } else {
          result.add(node);
          remaining = 0;
        }
      }
    }
    if (remainder.isNotEmpty) {
      result.insert(
        0,
        NoteMarkdownNode(
          type: NoteMarkdownNodeType.text,
          range: nodes.isEmpty
              ? const NoteMarkdownSourceRange(0, 0)
              : nodes.first.range,
          text: remainder,
        ),
      );
    }
    return result;
  }

  bool _isEscapedAtAbsolute(String source, int absolute) {
    var cursor = absolute - 1;
    var backslashes = 0;
    while (cursor >= 0 && source.codeUnitAt(cursor) == 92) {
      backslashes++;
      cursor--;
    }
    return backslashes.isOdd;
  }

  List<int> _mapInlineSourceOffsets(
    String input,
    NoteMarkdownSourceRange range,
    String source,
  ) {
    final start = range.start.clamp(0, source.length).toInt();
    final end = range.end.clamp(start, source.length).toInt();
    final offsets = List<int>.filled(input.length + 1, start);
    var sourceCursor = start;

    for (var index = 0; index < input.length; index++) {
      final character = String.fromCharCode(input.codeUnitAt(index));
      final found = source.indexOf(character, sourceCursor);
      if (found < 0 || found >= end) {
        offsets[index] = sourceCursor.clamp(start, end).toInt();
        continue;
      }
      offsets[index] = found;
      sourceCursor = found + character.length;
    }

    offsets[input.length] = sourceCursor.clamp(start, end).toInt();
    return offsets;
  }

  NoteMarkdownSourceRange _rangeFromAttributes(
    Map<String, String> attributes,
    NoteMarkdownSourceRange fallback,
  ) {
    final start = int.tryParse(attributes['referenceRangeStart'] ?? '');
    final end = int.tryParse(attributes['referenceRangeEnd'] ?? '');
    if (start == null || end == null || end < start) return fallback;
    return NoteMarkdownSourceRange(start, end);
  }

  Map<String, String> _referenceAttributes(
    _Validation validation,
    bool isImage,
    NoteMarkdownSourceRange range,
  ) => {
    'referenceRangeStart': range.start.toString(),
    'referenceRangeEnd': range.end.toString(),
    'embed': isImage ? 'true' : 'false',
  };

  String _token(int index) =>
      '\uE000OBSERVANT_MARKDOWN_BLOCK_' + index.toString() + '\uE001';

  String _stripHtml(String value) =>
      value.replaceAll(RegExp(r'<[^>]*>'), '').trim();

  int _matchingBracket(String text, int start) {
    var depth = 1;
    for (var i = start + 1; i < text.length; i++) {
      if (text[i] == '[' && (i == 0 || text[i - 1] != r'\')) {
        depth++;
      } else if (text[i] == ']' && (i == 0 || text[i - 1] != r'\')) {
        depth--;
        if (depth == 0) return i;
      }
    }
    return -1;
  }

  (String, int)? _matchDelimited(String text, int start, String delimiter) {
    if (text[start] != delimiter || (start > 0 && _word(text[start - 1]))) {
      return null;
    }
    final end = text.indexOf(delimiter, start + 1);
    if (end <= start + 1) return null;
    final value = text.substring(start + 1, end);
    if (value.startsWith(' ') || value.endsWith(' ') || value.contains('\n')) {
      return null;
    }
    return (value, end + 1);
  }

  bool _word(String value) =>
      RegExp(r'[A-Za-z0-9_\u0600-\u06FF]').hasMatch(value);

  int _tagEnd(String text, int start) {
    if (text[start] != '#' || _isInsideUrlToken(text, start)) return start;
    if (start > 0) {
      final previous = text[start - 1];
      if (_word(previous) || previous == '/' || previous == r'\') return start;
    }
    var cursor = start + 1;
    while (cursor < text.length && _tagCharacter(text.codeUnitAt(cursor))) {
      cursor++;
    }
    return cursor > start + 1 ? cursor : start;
  }

  bool _isInsideUrlToken(String text, int offset) {
    var start = offset - 1;
    while (start >= 0 && !RegExp(r'\s').hasMatch(text[start])) {
      start--;
    }
    final token = text.substring(start + 1, offset).toLowerCase();
    return token.contains('://') ||
        token.startsWith('www.') ||
        token.startsWith('mailto:');
  }

  bool _tagCharacter(int value) =>
      (value >= 48 && value <= 57) ||
      (value >= 65 && value <= 90) ||
      (value >= 97 && value <= 122) ||
      value == 95 ||
      value == 45 ||
      value == 47 ||
      (value >= 0x00C0 && value <= 0x02FF) ||
      (value >= 0x0370 && value <= 0x052F) ||
      (value >= 0x0590 && value <= 0x08FF) ||
      (value >= 0x0900 && value <= 0x1FFF);

  String _plainText(List<NoteMarkdownNode> nodes) {
    final buffer = StringBuffer();
    for (final node in nodes) {
      if (node.type == NoteMarkdownNodeType.comment) continue;
      if (node.type == NoteMarkdownNodeType.text ||
          node.type == NoteMarkdownNodeType.inlineCode ||
          node.type == NoteMarkdownNodeType.tag ||
          node.type == NoteMarkdownNodeType.inlineMath ||
          node.type == NoteMarkdownNodeType.inlineFootnote ||
          node.type == NoteMarkdownNodeType.rawHtml) {
        buffer.write(node.text.isEmpty ? node.label : node.text);
      } else if (node.type == NoteMarkdownNodeType.link ||
          node.type == NoteMarkdownNodeType.image ||
          node.type == NoteMarkdownNodeType.wikiLink) {
        buffer.write(node.label);
      } else if (node.type == NoteMarkdownNodeType.hardBreak) {
        buffer.write('\n');
      } else {
        buffer.write(_plainText(node.children));
      }
    }
    return buffer.toString();
  }

  String _slice(String source, NoteMarkdownSourceRange range) {
    final start = range.start.clamp(0, source.length);
    final end = range.end.clamp(start, source.length);
    return source.substring(start, end);
  }
}

class _PreparedMarkdown {
  _PreparedMarkdown({
    required this.text,
    required this.offsetMap,
    required this.specialBlocks,
    this.baseOffset = 0,
  });

  factory _PreparedMarkdown.identity(String source, int baseOffset) {
    return _PreparedMarkdown(
      text: source,
      offsetMap: List<int>.generate(
        source.length + 1,
        (index) => baseOffset + index,
      ),
      specialBlocks: const {},
      baseOffset: baseOffset,
    );
  }

  final String text;
  final List<int> offsetMap;
  final Map<String, _SpecialBlock> specialBlocks;
  final int baseOffset;

  NoteMarkdownSourceRange range(int start, int end) {
    final safeStart = start.clamp(0, text.length);
    final safeEnd = end.clamp(safeStart, text.length);
    return NoteMarkdownSourceRange(offsetMap[safeStart], offsetMap[safeEnd]);
  }
}

class _SourceMapper {
  _SourceMapper(this.prepared, this.source);

  final _PreparedMarkdown prepared;
  final String source;
  int _cursor = 0;
  int _inlineCursor = 0;
  final Map<String, int> _destinationCursors = {};

  NoteMarkdownSourceRange blockRange(md.Node node) {
    final content = node.textContent.trim();
    final sourceHint = content.isNotEmpty ? content : _firstImageDestination(node);
    final special = prepared.specialBlocks[content];
    if (special != null) return special.range;
    final needle = _firstToken(sourceHint);
    if (needle.isEmpty) {
      final start = _cursor.clamp(0, prepared.text.length);
      return prepared.range(start, _lineEnd(prepared.text, start));
    }
    var found = prepared.text.indexOf(needle, _cursor);
    if (found < 0) found = prepared.text.indexOf(needle);
    if (found < 0) {
      return prepared.range(0, prepared.text.length);
    }

    var start = found == 0 ? 0 : prepared.text.lastIndexOf('\n', found - 1) + 1;
    var end = _lineEnd(prepared.text, found + needle.length);
    final tag = node is md.Element ? node.tag.toLowerCase() : '';
    if (const {
      'p',
      'blockquote',
      'ul',
      'ol',
      'table',
      'details',
    }.contains(tag)) {
      var cursor = end;
      while (cursor < prepared.text.length) {
        final nextStart = cursor + 1;
        if (nextStart >= prepared.text.length) break;
        final nextEnd = _lineEnd(prepared.text, nextStart);
        if (prepared.text.substring(nextStart, nextEnd).trim().isEmpty) break;
        cursor = nextEnd;
      }
      end = cursor;
    }
    if (tag == 'pre') {
      final ticks = String.fromCharCode(96) * 3;
      final backtick = prepared.text.lastIndexOf(ticks, found);
      final tilde = prepared.text.lastIndexOf('~~~', found);
      final open = backtick > tilde ? backtick : tilde;
      if (open >= 0) start = prepared.text.lastIndexOf('\n', open) + 1;
      final closeBacktick = prepared.text.indexOf(ticks, found + needle.length);
      final closeTilde = prepared.text.indexOf('~~~', found + needle.length);
      final close = closeBacktick < 0
          ? closeTilde
          : closeTilde < 0
          ? closeBacktick
          : closeBacktick < closeTilde
          ? closeBacktick
          : closeTilde;
      if (close >= 0) end = _lineEnd(prepared.text, close + 3);
    }
    _cursor = end;
    return prepared.range(start, end);
  }

  NoteMarkdownSourceRange destinationRange(
    String destination,
    NoteMarkdownSourceRange parent,
    NoteMarkdownSourceRange hint,
  ) {
    if (destination.isEmpty) return hint;
    final key = parent.start.toString() + ':' + parent.end.toString();
    final cursor = _destinationCursors[key] ?? parent.start;
    final preferred = hint.end.clamp(parent.start, parent.end);
    final candidates = <String>[destination];
    try {
      final decoded = Uri.decodeComponent(destination);
      if (decoded != destination) candidates.add(decoded);
    } on FormatException {
      // Keep the original destination as the only matching candidate.
    }

    for (final candidate in candidates) {
      var found = preferred < parent.end
          ? source.indexOf(candidate, preferred)
          : -1;
      if (found < parent.start || found + candidate.length > parent.end) {
        found = source.indexOf(candidate, cursor);
      }
      if (found < parent.start || found + candidate.length > parent.end) {
        continue;
      }
      _destinationCursors[key] = found + candidate.length;
      return NoteMarkdownSourceRange(found, found + candidate.length);
    }

    // Parser-normalized destinations (for example, encoded URI fragments)
    // may not appear verbatim in the original source. Retain the individual
    // link node range instead of collapsing multiple references to the parent
    // paragraph range, which would make distinct references conflict in the
    // disposable reference index.
    return hint;
  }

  NoteMarkdownSourceRange inlineRange(
    String value,
    NoteMarkdownSourceRange parent,
  ) {
    if (value.isEmpty) return parent;
    final searchFrom = _inlineCursor < parent.start
        ? parent.start
        : _inlineCursor;
    var exact = source.indexOf(value, searchFrom);
    if (exact < parent.start || exact + value.length > parent.end) {
      exact = source.indexOf(value, parent.start);
    }
    if (exact >= parent.start && exact + value.length <= parent.end) {
      _inlineCursor = exact + value.length;
      return NoteMarkdownSourceRange(exact, exact + value.length);
    }
    final needle = _firstToken(value);
    if (needle.isEmpty) return parent;
    var start = source.indexOf(needle, searchFrom);
    if (start < parent.start || start >= parent.end) {
      start = source.indexOf(needle, parent.start);
    }
    if (start < parent.start || start >= parent.end) return parent;
    _inlineCursor = start + needle.length;
    final lineStart = start == 0 ? 0 : source.lastIndexOf('\n', start - 1) + 1;
    final lineEnd = source.indexOf('\n', start + needle.length);
    final end = lineEnd < 0 ? source.length : lineEnd;
    return NoteMarkdownSourceRange(
      lineStart < parent.start ? parent.start : lineStart,
      end > parent.end ? parent.end : end,
    );
  }

  String _firstImageDestination(md.Node node) {
    if (node is! md.Element) return '';
    if (node.tag.toLowerCase() == 'img') {
      return node.attributes['src'] ?? '';
    }
    for (final child in node.children ?? const <md.Node>[]) {
      final destination = _firstImageDestination(child);
      if (destination.isNotEmpty) return destination;
    }
    return '';
  }

  String _firstToken(String value) {
    for (final item in value.split(RegExp(r'\s+'))) {
      if (item.length >= 2 && item != 'true' && item != 'false') return item;
    }
    return value;
  }

  int _lineEnd(String value, int start) {
    final newline = value.indexOf('\n', start);
    return newline < 0 ? value.length : newline;
  }
}

enum _SpecialKind { toggle, math, footnoteDefinition, anchor, htmlTable }

class _SpecialBlock {
  const _SpecialBlock({
    required this.token,
    required this.kind,
    required this.range,
    required this.body,
    required this.bodyOffset,
    this.title = '',
    this.initiallyExpanded = false,
  });

  final String token;
  final _SpecialKind kind;
  final NoteMarkdownSourceRange range;
  final String body;
  final int bodyOffset;
  final String title;
  final bool initiallyExpanded;
}

class _Replacement {
  const _Replacement({
    required this.start,
    required this.end,
    required this.special,
  });

  final int start;
  final int end;
  final _SpecialBlock special;
}

class _Validation {
  const _Validation({
    required this.type,
    required this.status,
    this.targetId = '',
    this.anchorId = '',
    this.code = '',
  });

  factory _Validation.invalid(String code) => _Validation(
    type: NoteMarkdownReferenceType.invalid,
    status: NoteMarkdownReferenceStatus.inert,
    code: code,
  );

  final NoteMarkdownReferenceType type;
  final NoteMarkdownReferenceStatus status;
  final String targetId;
  final String anchorId;
  final String code;

  bool get isAllowed =>
      status == NoteMarkdownReferenceStatus.validSyntax ||
      status == NoteMarkdownReferenceStatus.unresolved ||
      status == NoteMarkdownReferenceStatus.reserved;
}
 could be mistaken for a new opener
            // and absorb unrelated prose up to a later math expression.
            buffer.write(input.substring(index, close + 1));
            index = close + 1;
            continue;
          }
          if (!expression.contains('\n') && expression.trim().isNotEmpty) {
            flush(index);
            final after = close + 1;
            final tokenRange = mappedRange(index, after);
            final rawSource = _slice(source, tokenRange);
            // CommonMark unescapes Markdown punctuation in md.Text. Math
            // needs the original TeX payload, so derive it from source.
            final rawExpression = rawSource.length >= 2
                ? rawSource.substring(1, rawSource.length - 1)
                : expression;
            result.add(
              NoteMarkdownNode(
                type: NoteMarkdownNodeType.inlineMath,
                range: tokenRange,
                rawSource: rawSource,
                text: rawExpression,
              ),
            );
            index = after;
            plainStart = index;
            continue;
          }
        }
      }

      final superscript = isEscaped(index)
          ? null
          : _matchDelimited(input, index, '^');
      if (superscript != null) {
        flush(index);
        final tokenRange = mappedRange(index, superscript.$2);
        result.add(
          NoteMarkdownNode(
            type: NoteMarkdownNodeType.superscript,
            range: tokenRange,
            rawSource: _slice(source, tokenRange),
            text: superscript.$1,
          ),
        );
        index = superscript.$2;
        plainStart = index;
        continue;
      }

      final subscript = isEscaped(index)
          ? null
          : _matchDelimited(input, index, '~');
      if (subscript != null && !input.startsWith('~~', index)) {
        flush(index);
        final tokenRange = mappedRange(index, subscript.$2);
        result.add(
          NoteMarkdownNode(
            type: NoteMarkdownNodeType.subscript,
            range: tokenRange,
            rawSource: _slice(source, tokenRange),
            text: subscript.$1,
          ),
        );
        index = subscript.$2;
        plainStart = index;
        continue;
      }

      final tagEnd = isEscaped(index) ? index : _tagEnd(input, index);
      if (tagEnd > index) {
        flush(index);
        final tokenRange = mappedRange(index, tagEnd);
        final tag = input.substring(index + 1, tagEnd);
        result.add(
          NoteMarkdownNode(
            type: NoteMarkdownNodeType.tag,
            range: tokenRange,
            rawSource: _slice(source, tokenRange),
            text: tag,
            label: '#' + tag,
          ),
        );
        index = tagEnd;
        plainStart = index;
        continue;
      }

      buffer.write(input[index]);
      index++;
    }
    flush(input.length);
    return result;
  }

  List<NoteMarkdownNode> _attachAnchors(
    List<NoteMarkdownNode> blocks,
    List<NoteMarkdownDiagnostic> diagnostics,
    String source,
  ) {
    final updated = <int, NoteMarkdownNode>{};
    final markerNodes = <int>{};
    final seen = <String>{};
    final markerPattern = RegExp(r'^ {0,3}\^(.+?)\s*$');
    final idPattern = RegExp(r'^[A-Za-z][A-Za-z0-9-]{0,63}$');

    var lineStart = 0;
    while (lineStart <= source.length) {
      final newline = source.indexOf('\n', lineStart);
      final rawLineEnd = newline < 0 ? source.length : newline;
      final lineEnd =
          rawLineEnd > lineStart && source.codeUnitAt(rawLineEnd - 1) == 13
          ? rawLineEnd - 1
          : rawLineEnd;
      final line = source.substring(lineStart, lineEnd);
      final marker = markerPattern.firstMatch(line);
      if (marker != null) {
        final markerRange = NoteMarkdownSourceRange(lineStart, lineEnd);
        final id = marker.group(1)!.trim();
        var markerNodeIndex = -1;

        for (var index = 0; index < blocks.length; index++) {
          final node = blocks[index];
          if (node.type == NoteMarkdownNodeType.paragraph &&
              node.range.start == lineStart &&
              _plainText([node]).trim() == '^' + id) {
            markerNodeIndex = index;
            markerNodes.add(index);
            break;
          }
        }

        if (!idPattern.hasMatch(id)) {
          diagnostics.add(
            NoteMarkdownDiagnostic(
              code: 'invalid-block-anchor',
              message: 'The explicit anchor does not match the Observant anchor grammar.',
              range: markerRange,
            ),
          );
        } else if (!seen.add(id)) {
          diagnostics.add(
            NoteMarkdownDiagnostic(
              code: 'duplicate-block-anchor',
              message: 'Duplicate explicit anchor IDs are ambiguous.',
              range: markerRange,
              isError: true,
            ),
          );
        } else {
          var targetIndex = -1;

          if (markerNodeIndex >= 0) {
            for (var index = 0; index < blocks.length; index++) {
              if (index == markerNodeIndex || markerNodes.contains(index)) {
                continue;
              }
              final node = blocks[index];
              if (node.range.start < lineStart &&
                  (targetIndex < 0 ||
                      node.range.start >= blocks[targetIndex].range.start)) {
                targetIndex = index;
              }
            }
          } else {
            // Recover when Markdown merges the final anchor line into a paragraph.
            for (var index = 0; index < blocks.length; index++) {
              final node = blocks[index];
              if (node.type == NoteMarkdownNodeType.paragraph &&
                  node.range.start <= lineStart &&
                  node.range.end >= lineEnd) {
                targetIndex = index;
                break;
              }
            }
            if (targetIndex < 0) {
              for (var index = 0; index < blocks.length; index++) {
                final node = blocks[index];
                if (node.range.start < lineStart &&
                    (targetIndex < 0 ||
                        node.range.start >= blocks[targetIndex].range.start)) {
                  targetIndex = index;
                }
              }
            }
          }

          if (targetIndex < 0 || targetIndex == markerNodeIndex) {
            diagnostics.add(
              NoteMarkdownDiagnostic(
                code: 'orphan-block-anchor',
                message: 'An explicit anchor must follow a supported block.',
                range: markerRange,
              ),
            );
          } else {
            var target = updated[targetIndex] ?? blocks[targetIndex];
            if (target.range.end >= markerRange.end &&
                target.range.start < markerRange.start) {
              target = _removeAnchorMarkerSuffix(
                target,
                id,
                markerRange,
                source,
              );
            }
            updated[targetIndex] = target.copyWith(
              anchorId: id,
              anchorRange: markerRange,
            );
          }
        }
      }

      if (newline < 0) break;
      lineStart = newline + 1;
    }

    return [
      for (var index = 0; index < blocks.length; index++)
        if (!markerNodes.contains(index)) updated[index] ?? blocks[index],
    ];
  }

  NoteMarkdownNode _removeAnchorMarkerSuffix(
    NoteMarkdownNode node,
    String id,
    NoteMarkdownSourceRange markerRange,
    String source,
  ) {
    final suffix = RegExp(r'\n?\^' + RegExp.escape(id) + r'\s*$');
    final children = List<NoteMarkdownNode>.of(node.children);
    for (var index = children.length - 1; index >= 0; index--) {
      final child = children[index];
      if (child.type == NoteMarkdownNodeType.text &&
          suffix.hasMatch(child.text)) {
        final cleaned = child.text.replaceFirst(suffix, '');
        if (cleaned.isEmpty) {
          children.removeAt(index);
        } else {
          final childEnd = markerRange.start
              .clamp(child.range.start, child.range.end)
              .toInt();
          children[index] = child.copyWith(
            text: cleaned,
            rawSource: child.range.start <= markerRange.start
                ? source.substring(child.range.start, childEnd)
                : child.rawSource,
            range: NoteMarkdownSourceRange(child.range.start, childEnd),
          );
        }
        break;
      }
    }

    final end = markerRange.start
        .clamp(node.range.start, node.range.end)
        .toInt();
    return node.copyWith(
      range: NoteMarkdownSourceRange(node.range.start, end),
      rawSource: source.substring(node.range.start, end),
      children: children,
    );
  }

  List<NoteMarkdownReference> _extractReferences(
    List<NoteMarkdownNode> blocks,
  ) {
    final result = <NoteMarkdownReference>[];
    void visit(NoteMarkdownNode node, {bool ignoreTags = false}) {
      if (node.anchorId.isNotEmpty) {
        result.add(
          NoteMarkdownReference(
            type: NoteMarkdownReferenceType.anchor,
            status: NoteMarkdownReferenceStatus.validSyntax,
            uri: '',
            targetId: node.anchorId,
            label: node.anchorId,
            range: node.anchorRange ?? node.range,
          ),
        );
      }
      if (node.type == NoteMarkdownNodeType.tag && !ignoreTags) {
        result.add(
          NoteMarkdownReference(
            type: NoteMarkdownReferenceType.tag,
            status: NoteMarkdownReferenceStatus.validSyntax,
            uri: '',
            targetId: node.text,
            label: node.label,
            range: node.range,
          ),
        );
      }
      if (node.type == NoteMarkdownNodeType.wikiLink) {
        result.add(
          NoteMarkdownReference(
            type: NoteMarkdownReferenceType.legacyWikiLink,
            status: NoteMarkdownReferenceStatus.unresolved,
            uri: '',
            targetId: node.referenceId,
            label: node.label,
            range: node.range,
            isEmbed: node.attributes['embed'] == 'true',
          ),
        );
      }
      if (node.type == NoteMarkdownNodeType.link ||
          node.type == NoteMarkdownNodeType.image) {
        final validation = _validateDestination(node.destination);
        final range = _rangeFromAttributes(node.attributes, node.range);
        if (validation.type != NoteMarkdownReferenceType.externalLink ||
            validation.isAllowed) {
          final referenceType =
              validation.type == NoteMarkdownReferenceType.note &&
                  node.type == NoteMarkdownNodeType.image
              ? NoteMarkdownReferenceType.noteEmbed
              : validation.type;
          result.add(
            NoteMarkdownReference(
              type: referenceType,
              status: validation.status,
              uri: node.destination,
              targetId: validation.targetId,
              anchorId: validation.anchorId,
              label: node.label,
              range: range,
              isEmbed: node.type == NoteMarkdownNodeType.image,
            ),
          );
        }
      }

      final skipTags =
          ignoreTags ||
          node.type == NoteMarkdownNodeType.heading ||
          node.type == NoteMarkdownNodeType.codeBlock ||
          node.type == NoteMarkdownNodeType.mathBlock ||
          node.type == NoteMarkdownNodeType.mermaidBlock ||
          node.type == NoteMarkdownNodeType.comment;
      for (final child in node.children) {
        visit(child, ignoreTags: skipTags);
      }
    }

    for (final block in blocks) {
      visit(block);
    }
    return result;
  }

  NoteMarkdownNode _parseHeaderlessHtmlTable(
    _SpecialBlock special,
    String source,
    List<NoteMarkdownDiagnostic> diagnostics,
  ) {
    final outer = RegExp(
      r'^\s*<table>\s*(?:<thead>([\s\S]*?)</thead>\s*)?<tbody>([\s\S]*?)</tbody>\s*</table>\s*$',
      caseSensitive: false,
    ).firstMatch(special.body);
    if (outer == null) {
      diagnostics.add(
        NoteMarkdownDiagnostic(
          code: 'invalid-html-table',
          message: 'Only the safe table, thead, tbody, tr, th and td subset is supported.',
          range: special.range,
        ),
      );
      return _rawHtmlNode(special.range, _slice(source, special.range));
    }

    final tableRows = <NoteMarkdownNode>[];
    final rowPattern = RegExp(
      r'<tr\s*>([\s\S]*?)</tr\s*>',
      caseSensitive: false,
    );

    List<NoteMarkdownNode>? parseRows(String segment, int segmentOffset) {
      final rows = <NoteMarkdownNode>[];
      var segmentCursor = 0;
      final rowMatches = rowPattern.allMatches(segment).toList(growable: false);
      if (rowMatches.isEmpty && segment.trim().isNotEmpty) return null;

      for (final rowMatch in rowMatches) {
        if (segment
            .substring(segmentCursor, rowMatch.start)
            .trim()
            .isNotEmpty) {
          return null;
        }
        final fullRow = rowMatch.group(0)!;
        final rowText = rowMatch.group(1)!;
        final fullRowStart = segment.indexOf(fullRow, segmentCursor);
        if (fullRowStart < 0) return null;
        final contentStartInRow = fullRow.indexOf(rowText);
        if (contentStartInRow < 0) return null;
        final rowTextOffset = segmentOffset + fullRowStart + contentStartInRow;
        final lowerRow = rowText.toLowerCase();
        final cellOpening = RegExp(r'<(th|td)([^>]*)>', caseSensitive: false);
        final cells = <NoteMarkdownNode>[];
        var cellCursor = 0;

        for (final opening in cellOpening.allMatches(rowText)) {
          if (rowText.substring(cellCursor, opening.start).trim().isNotEmpty) {
            return null;
          }

          final tag = opening.group(1)!.toLowerCase();
          final attributes = (opening.group(2) ?? '').trim();
          var alignment = 'default';
          if (attributes.isNotEmpty) {
            final align = RegExp(
              r'''^align\s*=\s*(["'])(left|center|right)\1$''',
              caseSensitive: false,
            ).firstMatch(attributes);
            if (align == null) return null;
            alignment = align.group(2)!.toLowerCase();
          }

          final closingTag = '</$tag>';
          final closingStart = lowerRow.indexOf(closingTag, opening.end);
          if (closingStart < opening.end) return null;
          final closingEnd = closingStart + closingTag.length;
          final cellText = rowText.substring(opening.end, closingStart);
          final cellRange = NoteMarkdownSourceRange(
            rowTextOffset + opening.start,
            rowTextOffset + closingEnd,
          );
          final contentRange = NoteMarkdownSourceRange(
            rowTextOffset + opening.end,
            rowTextOffset + closingStart,
          );

          cells.add(
            NoteMarkdownNode(
              type: NoteMarkdownNodeType.tableCell,
              range: cellRange,
              rawSource: _slice(source, cellRange),
              alignment: alignment,
              attributes: {'header': tag == 'th' ? 'true' : 'false'},
              children: _parseInlineText(
                cellText,
                contentRange,
                source,
                diagnostics,
              ),
            ),
          );
          cellCursor = closingEnd;
        }

        if (cells.isEmpty || rowText.substring(cellCursor).trim().isNotEmpty) {
          return null;
        }
        final rowRange = NoteMarkdownSourceRange(
          segmentOffset + fullRowStart,
          segmentOffset + fullRowStart + fullRow.length,
        );
        rows.add(
          NoteMarkdownNode(
            type: NoteMarkdownNodeType.tableRow,
            range: rowRange,
            rawSource: _slice(source, rowRange),
            children: cells,
          ),
        );
        segmentCursor = rowMatch.end;
      }

      if (segment.substring(segmentCursor).trim().isNotEmpty) return null;
      return rows;
    }

    final header = outer.group(1);
    if (header != null) {
      final headerStart = special.body.indexOf(header);
      if (headerStart < 0) {
        return _rawHtmlNode(special.range, _slice(source, special.range));
      }
      final headerRows = parseRows(header, special.bodyOffset + headerStart);
      if (headerRows == null) {
        diagnostics.add(
          NoteMarkdownDiagnostic(
            code: 'invalid-html-table',
            message: 'The header contains unsupported HTML or attributes.',
            range: special.range,
          ),
        );
        return _rawHtmlNode(special.range, _slice(source, special.range));
      }
      tableRows.addAll(headerRows);
    }

    final body = outer.group(2)!;
    final tbodyOpening = RegExp(
      r'<tbody\s*>',
      caseSensitive: false,
    ).firstMatch(special.body);
    if (tbodyOpening == null) {
      return _rawHtmlNode(special.range, _slice(source, special.range));
    }
    final bodyStart = tbodyOpening.end;
    final bodyRows = parseRows(body, special.bodyOffset + bodyStart);
    if (bodyRows == null) {
      diagnostics.add(
        NoteMarkdownDiagnostic(
          code: 'invalid-html-table',
          message: 'The body contains unsupported HTML or attributes.',
          range: special.range,
        ),
      );
      return _rawHtmlNode(special.range, _slice(source, special.range));
    }
    tableRows.addAll(bodyRows);

    return NoteMarkdownNode(
      type: NoteMarkdownNodeType.table,
      range: special.range,
      rawSource: _slice(source, special.range),
      children: tableRows,
    );
  }

  void _validateFootnotes(
    List<NoteMarkdownNode> blocks,
    List<NoteMarkdownDiagnostic> diagnostics,
  ) {
    final definitions = <String, NoteMarkdownNode>{};
    final references = <NoteMarkdownNode>[];

    void collect(NoteMarkdownNode node) {
      if (node.type == NoteMarkdownNodeType.footnoteDefinition) {
        if (definitions.containsKey(node.referenceId)) {
          diagnostics.add(
            NoteMarkdownDiagnostic(
              code: 'duplicate-footnote-definition',
              message: 'A footnote label is defined more than once.',
              range: node.range,
              isError: true,
            ),
          );
        } else {
          definitions[node.referenceId] = node;
        }
      } else if (node.type == NoteMarkdownNodeType.footnoteReference) {
        references.add(node);
      }

      if (node.type == NoteMarkdownNodeType.codeBlock ||
          node.type == NoteMarkdownNodeType.inlineCode ||
          node.type == NoteMarkdownNodeType.mermaidBlock ||
          node.type == NoteMarkdownNodeType.comment ||
          node.type == NoteMarkdownNodeType.rawHtml) {
        return;
      }
      for (final child in node.children) {
        collect(child);
      }
    }

    for (final block in blocks) {
      collect(block);
    }
    for (final reference in references) {
      if (!definitions.containsKey(reference.referenceId)) {
        diagnostics.add(
          NoteMarkdownDiagnostic(
            code: 'unresolved-footnote-reference',
            message: 'A footnote reference has no matching definition.',
            range: reference.range,
          ),
        );
      }
    }
  }

  void _addMermaidDiagnostics(
    List<NoteMarkdownNode> blocks,
    List<NoteMarkdownDiagnostic> diagnostics,
  ) {
    void visit(NoteMarkdownNode node) {
      if (node.type == NoteMarkdownNodeType.mermaidBlock &&
          !NoteMarkdownSafety.isSafeMermaidSource(node.text)) {
        diagnostics.add(
          NoteMarkdownDiagnostic(
            code: 'unsafe-mermaid-source',
            message: 'The diagram contains syntax disabled in safe preview.',
            range: node.range,
          ),
        );
      }
      for (final child in node.children) {
        visit(child);
      }
    }

    for (final block in blocks) {
      visit(block);
    }
  }

  NoteMarkdownSourceRange _expandHtmlElementRange(
    String source,
    NoteMarkdownSourceRange contentRange,
    String tag,
  ) {
    final escapedTag = RegExp.escape(tag);
    final opening = RegExp(
      '<\\s*' + escapedTag + r'\b[^>]*>',
      caseSensitive: false,
    );
    final candidates = opening
        .allMatches(source)
        .where((match) => match.start <= contentRange.end)
        .toList(growable: false);
    if (candidates.isEmpty) return contentRange;

    final open = candidates.last;
    final closing = RegExp(
      r'</\s*' + escapedTag + r'\s*>',
      caseSensitive: false,
    );
    final close = closing.firstMatch(source.substring(open.end));
    if (close != null) {
      return NoteMarkdownSourceRange(open.start, open.end + close.end);
    }

    const voidElements = {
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
    if (voidElements.contains(tag.toLowerCase())) {
      return NoteMarkdownSourceRange(open.start, open.end);
    }
    return NoteMarkdownSourceRange(open.start, source.length);
  }

  _Validation _validateDestination(String destination) {
    if (destination.isEmpty ||
        RegExp(r'%(?![0-9A-Fa-f]{2})').hasMatch(destination)) {
      return _Validation.invalid('invalid-reference-uri');
    }
    if (destination.startsWith('#')) {
      String fragment;
      try {
        fragment = Uri.decodeComponent(destination.substring(1));
      } on FormatException {
        return _Validation.invalid('invalid-local-anchor');
      }
      if (fragment.startsWith('^')) {
        final anchor = fragment.substring(1);
        if (!RegExp(r'^[A-Za-z][A-Za-z0-9-]{0,63}$').hasMatch(anchor)) {
          return _Validation.invalid('invalid-local-anchor');
        }
        return _Validation(
          type: NoteMarkdownReferenceType.anchor,
          status: NoteMarkdownReferenceStatus.unresolved,
          targetId: anchor,
          anchorId: anchor,
        );
      }
    }

    Uri uri;
    try {
      uri = Uri.parse(destination);
    } on FormatException {
      return _Validation.invalid('invalid-reference-uri');
    }

    final scheme = uri.scheme.toLowerCase();
    if (scheme == 'https' || scheme == 'http' || scheme == 'mailto') {
      final safe = scheme == 'mailto'
          ? uri.path.isNotEmpty && !uri.hasAuthority
          : uri.host.isNotEmpty && uri.userInfo.isEmpty;
      return safe
          ? _Validation(
              type: NoteMarkdownReferenceType.externalLink,
              status: NoteMarkdownReferenceStatus.validSyntax,
              targetId: destination,
            )
          : _Validation.invalid('invalid-external-link');
    }
    if (scheme == 'observant-attachment') {
      final id = uri.host;
      final safe =
          id.isNotEmpty &&
          uri.path.isEmpty &&
          uri.query.isEmpty &&
          uri.fragment.isEmpty &&
          uri.userInfo.isEmpty &&
          !uri.hasPort;
      return safe
          ? _Validation(
              type: NoteMarkdownReferenceType.attachment,
              status: NoteMarkdownReferenceStatus.unresolved,
              targetId: id,
            )
          : _Validation.invalid('invalid-attachment-uri');
    }
    if (scheme == 'observant') {
      if (uri.userInfo.isNotEmpty || uri.query.isNotEmpty || uri.hasPort) {
        return _Validation.invalid('invalid-observant-uri');
      }
      final host = uri.host.toLowerCase();
      final segments = uri.pathSegments;
      if (host == 'note' && segments.length == 1 && _validId(segments.single)) {
        var anchor = '';
        if (uri.fragment.isNotEmpty) {
          String fragment;
          try {
            fragment = Uri.decodeComponent(uri.fragment);
          } on FormatException {
            return _Validation.invalid('invalid-note-anchor');
          }
          if (!RegExp(r'^\^[A-Za-z][A-Za-z0-9-]{0,63}$').hasMatch(fragment)) {
            return _Validation.invalid('invalid-note-anchor');
          }
          anchor = fragment.substring(1);
        }
        return _Validation(
          type: NoteMarkdownReferenceType.note,
          status: NoteMarkdownReferenceStatus.unresolved,
          targetId: segments.single,
          anchorId: anchor,
        );
      }
      if (host == 'quran' && segments.length == 2 && segments.first == 'ayah') {
        final id = segments.last;
        if (NoteLinkReferenceCodec.parseQuranAyahId(id) == null) {
          return _Validation.invalid('invalid-quran-reference');
        }
        return _Validation(
          type: NoteMarkdownReferenceType.quranAyah,
          status: NoteMarkdownReferenceStatus.unresolved,
          targetId: id,
        );
      }
      if (host == 'dhikr' && segments.length == 1) {
        if (NoteLinkReferenceCodec.parseDhikrId(segments.single) == null) {
          return _Validation.invalid('invalid-dhikr-reference');
        }
        return _Validation(
          type: NoteMarkdownReferenceType.dhikr,
          status: NoteMarkdownReferenceStatus.unresolved,
          targetId: segments.single,
        );
      }
      if (host == 'schedule' &&
          segments.length == 2 &&
          segments.first == 'task' &&
          _validId(segments.last)) {
        return _Validation(
          type: NoteMarkdownReferenceType.scheduleTask,
          status: NoteMarkdownReferenceStatus.unresolved,
          targetId: segments.last,
        );
      }
      if (host == 'project' &&
          segments.length == 1 &&
          _validId(segments.single)) {
        return _Validation(
          type: NoteMarkdownReferenceType.project,
          status: NoteMarkdownReferenceStatus.reserved,
          targetId: segments.single,
        );
      }
      if (host == 'notes' &&
          segments.length == 2 &&
          segments.first == 'page' &&
          _validId(segments.last)) {
        return _Validation(
          type: NoteMarkdownReferenceType.note,
          status: NoteMarkdownReferenceStatus.unresolved,
          targetId: segments.last,
        );
      }
      return _Validation.invalid('invalid-observant-uri');
    }
    if (scheme == 'observant-note' &&
        uri.host == 'page' &&
        uri.pathSegments.length == 1 &&
        _validId(uri.pathSegments.single)) {
      return _Validation(
        type: NoteMarkdownReferenceType.note,
        status: NoteMarkdownReferenceStatus.unresolved,
        targetId: uri.pathSegments.single,
      );
    }
    if (scheme == 'observant-tag' &&
        uri.host == 'tag' &&
        uri.pathSegments.length == 1) {
      return _Validation(
        type: NoteMarkdownReferenceType.invalid,
        status: NoteMarkdownReferenceStatus.inert,
        targetId: uri.pathSegments.single,
        code: 'legacy-tag-uri-inert',
      );
    }
    return _Validation.invalid('unsafe-or-unsupported-link-scheme');
  }

  bool _validId(String value) =>
      value.isNotEmpty &&
      !value.contains('/') &&
      !value.contains(r'\') &&
      !value.contains(' ') &&
      !value.contains('?') &&
      !value.contains('#');

  NoteMarkdownNode _rawHtmlNode(
    NoteMarkdownSourceRange range,
    String raw, [
    String text = '',
  ]) => NoteMarkdownNode(
    type: NoteMarkdownNodeType.rawHtml,
    range: range,
    rawSource: raw,
    text: text.isEmpty ? raw : text,
  );

  bool _isRawHtmlReference(
    String source,
    NoteMarkdownSourceRange range,
    Map<String, String> attributes,
  ) {
    final destination = attributes['href'] ?? attributes['src'] ?? '';
    final position = destination.isEmpty
        ? range.start
        : source.indexOf(destination, range.start);
    if (position < 0 || position >= range.end) return false;
    final prefixStart = (position - 32).clamp(range.start, source.length);
    final prefix = source.substring(prefixStart, position).toLowerCase();
    return prefix.contains('<a ') ||
        prefix.contains('<a>') ||
        prefix.contains('<img ') ||
        prefix.contains('<img>');
  }

  bool _isSafeStructuralHtml(String tag, Map<String, String> attributes) {
    if (tag == 'details') return attributes.keys.every((key) => key == 'open');
    if (const {'summary', 'table', 'thead', 'tbody', 'tr'}.contains(tag)) {
      return attributes.isEmpty;
    }
    if (tag == 'th' || tag == 'td') {
      return attributes.keys.every((key) => key == 'align') &&
          const {'left', 'center', 'right'}.contains(attributes['align']);
    }
    return false;
  }

  bool _isSafeInlineHtml(String tag, Map<String, String> attributes) =>
      const {'u', 'sup', 'sub', 'br'}.contains(tag) && attributes.isEmpty;

  List<NoteMarkdownNode> _removeCalloutHeader(
    List<NoteMarkdownNode> nodes,
    int chars,
    String remainder,
  ) {
    var remaining = chars;
    final result = <NoteMarkdownNode>[];
    for (final node in nodes) {
      if (remaining <= 0) {
        result.add(node);
      } else if (node.type == NoteMarkdownNodeType.text) {
        final remove = remaining.clamp(0, node.text.length);
        final left = node.text.substring(remove);
        remaining -= remove;
        if (left.isNotEmpty) result.add(node.copyWith(text: left));
      } else {
        final plain = _plainText([node]);
        if (plain.length <= remaining) {
          remaining -= plain.length;
        } else {
          result.add(node);
          remaining = 0;
        }
      }
    }
    if (remainder.isNotEmpty) {
      result.insert(
        0,
        NoteMarkdownNode(
          type: NoteMarkdownNodeType.text,
          range: nodes.isEmpty
              ? const NoteMarkdownSourceRange(0, 0)
              : nodes.first.range,
          text: remainder,
        ),
      );
    }
    return result;
  }

  bool _isEscapedAtAbsolute(String source, int absolute) {
    var cursor = absolute - 1;
    var backslashes = 0;
    while (cursor >= 0 && source.codeUnitAt(cursor) == 92) {
      backslashes++;
      cursor--;
    }
    return backslashes.isOdd;
  }

  List<int> _mapInlineSourceOffsets(
    String input,
    NoteMarkdownSourceRange range,
    String source,
  ) {
    final start = range.start.clamp(0, source.length).toInt();
    final end = range.end.clamp(start, source.length).toInt();
    final offsets = List<int>.filled(input.length + 1, start);
    var sourceCursor = start;

    for (var index = 0; index < input.length; index++) {
      final character = String.fromCharCode(input.codeUnitAt(index));
      final found = source.indexOf(character, sourceCursor);
      if (found < 0 || found >= end) {
        offsets[index] = sourceCursor.clamp(start, end).toInt();
        continue;
      }
      offsets[index] = found;
      sourceCursor = found + character.length;
    }

    offsets[input.length] = sourceCursor.clamp(start, end).toInt();
    return offsets;
  }

  NoteMarkdownSourceRange _rangeFromAttributes(
    Map<String, String> attributes,
    NoteMarkdownSourceRange fallback,
  ) {
    final start = int.tryParse(attributes['referenceRangeStart'] ?? '');
    final end = int.tryParse(attributes['referenceRangeEnd'] ?? '');
    if (start == null || end == null || end < start) return fallback;
    return NoteMarkdownSourceRange(start, end);
  }

  Map<String, String> _referenceAttributes(
    _Validation validation,
    bool isImage,
    NoteMarkdownSourceRange range,
  ) => {
    'referenceRangeStart': range.start.toString(),
    'referenceRangeEnd': range.end.toString(),
    'embed': isImage ? 'true' : 'false',
  };

  String _token(int index) =>
      '\uE000OBSERVANT_MARKDOWN_BLOCK_' + index.toString() + '\uE001';

  String _stripHtml(String value) =>
      value.replaceAll(RegExp(r'<[^>]*>'), '').trim();

  int _matchingBracket(String text, int start) {
    var depth = 1;
    for (var i = start + 1; i < text.length; i++) {
      if (text[i] == '[' && (i == 0 || text[i - 1] != r'\')) {
        depth++;
      } else if (text[i] == ']' && (i == 0 || text[i - 1] != r'\')) {
        depth--;
        if (depth == 0) return i;
      }
    }
    return -1;
  }

  (String, int)? _matchDelimited(String text, int start, String delimiter) {
    if (text[start] != delimiter || (start > 0 && _word(text[start - 1]))) {
      return null;
    }
    final end = text.indexOf(delimiter, start + 1);
    if (end <= start + 1) return null;
    final value = text.substring(start + 1, end);
    if (value.startsWith(' ') || value.endsWith(' ') || value.contains('\n')) {
      return null;
    }
    return (value, end + 1);
  }

  bool _word(String value) =>
      RegExp(r'[A-Za-z0-9_\u0600-\u06FF]').hasMatch(value);

  int _tagEnd(String text, int start) {
    if (text[start] != '#' || _isInsideUrlToken(text, start)) return start;
    if (start > 0) {
      final previous = text[start - 1];
      if (_word(previous) || previous == '/' || previous == r'\') return start;
    }
    var cursor = start + 1;
    while (cursor < text.length && _tagCharacter(text.codeUnitAt(cursor))) {
      cursor++;
    }
    return cursor > start + 1 ? cursor : start;
  }

  bool _isInsideUrlToken(String text, int offset) {
    var start = offset - 1;
    while (start >= 0 && !RegExp(r'\s').hasMatch(text[start])) {
      start--;
    }
    final token = text.substring(start + 1, offset).toLowerCase();
    return token.contains('://') ||
        token.startsWith('www.') ||
        token.startsWith('mailto:');
  }

  bool _tagCharacter(int value) =>
      (value >= 48 && value <= 57) ||
      (value >= 65 && value <= 90) ||
      (value >= 97 && value <= 122) ||
      value == 95 ||
      value == 45 ||
      value == 47 ||
      (value >= 0x00C0 && value <= 0x02FF) ||
      (value >= 0x0370 && value <= 0x052F) ||
      (value >= 0x0590 && value <= 0x08FF) ||
      (value >= 0x0900 && value <= 0x1FFF);

  String _plainText(List<NoteMarkdownNode> nodes) {
    final buffer = StringBuffer();
    for (final node in nodes) {
      if (node.type == NoteMarkdownNodeType.comment) continue;
      if (node.type == NoteMarkdownNodeType.text ||
          node.type == NoteMarkdownNodeType.inlineCode ||
          node.type == NoteMarkdownNodeType.tag ||
          node.type == NoteMarkdownNodeType.inlineMath ||
          node.type == NoteMarkdownNodeType.inlineFootnote ||
          node.type == NoteMarkdownNodeType.rawHtml) {
        buffer.write(node.text.isEmpty ? node.label : node.text);
      } else if (node.type == NoteMarkdownNodeType.link ||
          node.type == NoteMarkdownNodeType.image ||
          node.type == NoteMarkdownNodeType.wikiLink) {
        buffer.write(node.label);
      } else if (node.type == NoteMarkdownNodeType.hardBreak) {
        buffer.write('\n');
      } else {
        buffer.write(_plainText(node.children));
      }
    }
    return buffer.toString();
  }

  String _slice(String source, NoteMarkdownSourceRange range) {
    final start = range.start.clamp(0, source.length);
    final end = range.end.clamp(start, source.length);
    return source.substring(start, end);
  }
}

class _PreparedMarkdown {
  _PreparedMarkdown({
    required this.text,
    required this.offsetMap,
    required this.specialBlocks,
    this.baseOffset = 0,
  });

  factory _PreparedMarkdown.identity(String source, int baseOffset) {
    return _PreparedMarkdown(
      text: source,
      offsetMap: List<int>.generate(
        source.length + 1,
        (index) => baseOffset + index,
      ),
      specialBlocks: const {},
      baseOffset: baseOffset,
    );
  }

  final String text;
  final List<int> offsetMap;
  final Map<String, _SpecialBlock> specialBlocks;
  final int baseOffset;

  NoteMarkdownSourceRange range(int start, int end) {
    final safeStart = start.clamp(0, text.length);
    final safeEnd = end.clamp(safeStart, text.length);
    return NoteMarkdownSourceRange(offsetMap[safeStart], offsetMap[safeEnd]);
  }
}

class _SourceMapper {
  _SourceMapper(this.prepared, this.source);

  final _PreparedMarkdown prepared;
  final String source;
  int _cursor = 0;
  int _inlineCursor = 0;
  final Map<String, int> _destinationCursors = {};

  NoteMarkdownSourceRange blockRange(md.Node node) {
    final content = node.textContent.trim();
    final sourceHint = content.isNotEmpty ? content : _firstImageDestination(node);
    final special = prepared.specialBlocks[content];
    if (special != null) return special.range;
    final needle = _firstToken(sourceHint);
    if (needle.isEmpty) {
      final start = _cursor.clamp(0, prepared.text.length);
      return prepared.range(start, _lineEnd(prepared.text, start));
    }
    var found = prepared.text.indexOf(needle, _cursor);
    if (found < 0) found = prepared.text.indexOf(needle);
    if (found < 0) {
      return prepared.range(0, prepared.text.length);
    }

    var start = found == 0 ? 0 : prepared.text.lastIndexOf('\n', found - 1) + 1;
    var end = _lineEnd(prepared.text, found + needle.length);
    final tag = node is md.Element ? node.tag.toLowerCase() : '';
    if (const {
      'p',
      'blockquote',
      'ul',
      'ol',
      'table',
      'details',
    }.contains(tag)) {
      var cursor = end;
      while (cursor < prepared.text.length) {
        final nextStart = cursor + 1;
        if (nextStart >= prepared.text.length) break;
        final nextEnd = _lineEnd(prepared.text, nextStart);
        if (prepared.text.substring(nextStart, nextEnd).trim().isEmpty) break;
        cursor = nextEnd;
      }
      end = cursor;
    }
    if (tag == 'pre') {
      final ticks = String.fromCharCode(96) * 3;
      final backtick = prepared.text.lastIndexOf(ticks, found);
      final tilde = prepared.text.lastIndexOf('~~~', found);
      final open = backtick > tilde ? backtick : tilde;
      if (open >= 0) start = prepared.text.lastIndexOf('\n', open) + 1;
      final closeBacktick = prepared.text.indexOf(ticks, found + needle.length);
      final closeTilde = prepared.text.indexOf('~~~', found + needle.length);
      final close = closeBacktick < 0
          ? closeTilde
          : closeTilde < 0
          ? closeBacktick
          : closeBacktick < closeTilde
          ? closeBacktick
          : closeTilde;
      if (close >= 0) end = _lineEnd(prepared.text, close + 3);
    }
    _cursor = end;
    return prepared.range(start, end);
  }

  NoteMarkdownSourceRange destinationRange(
    String destination,
    NoteMarkdownSourceRange parent,
    NoteMarkdownSourceRange hint,
  ) {
    if (destination.isEmpty) return hint;
    final key = parent.start.toString() + ':' + parent.end.toString();
    final cursor = _destinationCursors[key] ?? parent.start;
    final preferred = hint.end.clamp(parent.start, parent.end);
    final candidates = <String>[destination];
    try {
      final decoded = Uri.decodeComponent(destination);
      if (decoded != destination) candidates.add(decoded);
    } on FormatException {
      // Keep the original destination as the only matching candidate.
    }

    for (final candidate in candidates) {
      var found = preferred < parent.end
          ? source.indexOf(candidate, preferred)
          : -1;
      if (found < parent.start || found + candidate.length > parent.end) {
        found = source.indexOf(candidate, cursor);
      }
      if (found < parent.start || found + candidate.length > parent.end) {
        continue;
      }
      _destinationCursors[key] = found + candidate.length;
      return NoteMarkdownSourceRange(found, found + candidate.length);
    }

    // Parser-normalized destinations (for example, encoded URI fragments)
    // may not appear verbatim in the original source. Retain the individual
    // link node range instead of collapsing multiple references to the parent
    // paragraph range, which would make distinct references conflict in the
    // disposable reference index.
    return hint;
  }

  NoteMarkdownSourceRange inlineRange(
    String value,
    NoteMarkdownSourceRange parent,
  ) {
    if (value.isEmpty) return parent;
    final searchFrom = _inlineCursor < parent.start
        ? parent.start
        : _inlineCursor;
    var exact = source.indexOf(value, searchFrom);
    if (exact < parent.start || exact + value.length > parent.end) {
      exact = source.indexOf(value, parent.start);
    }
    if (exact >= parent.start && exact + value.length <= parent.end) {
      _inlineCursor = exact + value.length;
      return NoteMarkdownSourceRange(exact, exact + value.length);
    }
    final needle = _firstToken(value);
    if (needle.isEmpty) return parent;
    var start = source.indexOf(needle, searchFrom);
    if (start < parent.start || start >= parent.end) {
      start = source.indexOf(needle, parent.start);
    }
    if (start < parent.start || start >= parent.end) return parent;
    _inlineCursor = start + needle.length;
    final lineStart = start == 0 ? 0 : source.lastIndexOf('\n', start - 1) + 1;
    final lineEnd = source.indexOf('\n', start + needle.length);
    final end = lineEnd < 0 ? source.length : lineEnd;
    return NoteMarkdownSourceRange(
      lineStart < parent.start ? parent.start : lineStart,
      end > parent.end ? parent.end : end,
    );
  }

  String _firstImageDestination(md.Node node) {
    if (node is! md.Element) return '';
    if (node.tag.toLowerCase() == 'img') {
      return node.attributes['src'] ?? '';
    }
    for (final child in node.children ?? const <md.Node>[]) {
      final destination = _firstImageDestination(child);
      if (destination.isNotEmpty) return destination;
    }
    return '';
  }

  String _firstToken(String value) {
    for (final item in value.split(RegExp(r'\s+'))) {
      if (item.length >= 2 && item != 'true' && item != 'false') return item;
    }
    return value;
  }

  int _lineEnd(String value, int start) {
    final newline = value.indexOf('\n', start);
    return newline < 0 ? value.length : newline;
  }
}

enum _SpecialKind { toggle, math, footnoteDefinition, anchor, htmlTable }

class _SpecialBlock {
  const _SpecialBlock({
    required this.token,
    required this.kind,
    required this.range,
    required this.body,
    required this.bodyOffset,
    this.title = '',
    this.initiallyExpanded = false,
  });

  final String token;
  final _SpecialKind kind;
  final NoteMarkdownSourceRange range;
  final String body;
  final int bodyOffset;
  final String title;
  final bool initiallyExpanded;
}

class _Replacement {
  const _Replacement({
    required this.start,
    required this.end,
    required this.special,
  });

  final int start;
  final int end;
  final _SpecialBlock special;
}

class _Validation {
  const _Validation({
    required this.type,
    required this.status,
    this.targetId = '',
    this.anchorId = '',
    this.code = '',
  });

  factory _Validation.invalid(String code) => _Validation(
    type: NoteMarkdownReferenceType.invalid,
    status: NoteMarkdownReferenceStatus.inert,
    code: code,
  );

  final NoteMarkdownReferenceType type;
  final NoteMarkdownReferenceStatus status;
  final String targetId;
  final String anchorId;
  final String code;

  bool get isAllowed =>
      status == NoteMarkdownReferenceStatus.validSyntax ||
      status == NoteMarkdownReferenceStatus.unresolved ||
      status == NoteMarkdownReferenceStatus.reserved;
}
