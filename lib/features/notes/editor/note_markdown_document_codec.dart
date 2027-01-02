import 'dart:convert';

import '../data/note_export_service.dart';
import '../data/note_id_generator.dart';
import '../models/note_block.dart';
import '../models/note_document.dart';
import '../models/note_link.dart';
import '../models/note_page.dart';
import '../utils/note_clipboard_import_parser.dart';
import '../utils/note_markdown_extensions.dart';
import '../utils/note_page_metadata_codec.dart';

/// Loss-preserving Markdown source adapter for the canonical [NoteDocument].
///
/// Each source block is preceded by a small HTML-comment anchor containing
/// only its stable block ID. The complete original block remains in the
/// baseline NoteDocument, not in the Markdown text (so local file paths and
/// attachment metadata are not leaked into the source). Unchanged blocks are
/// restored byte-for-byte from that baseline. Changed supported blocks are
/// parsed into NoteBlocks while retaining their IDs and non-Markdown metadata.
/// Syntax that the current parser does not understand is stored as a
/// `markdown_source` block instead of being silently discarded.
class NoteMarkdownDocumentCodec {
  const NoteMarkdownDocumentCodec({
    this.exportService = const NoteExportService(),
  });

  static const int formatVersion = 1;
  static const String blockMarkerPrefix = '<!-- observant:block:v1:';
  static const String _blockMarkerSuffix = ' -->';

  final NoteExportService exportService;

  /// Builds the editable Markdown projection for one document.
  ///
  /// Frontmatter carries the page title/summary, aliases, and simple typed
  /// Properties. Attachment paths, resolved link records, page IDs, and other
  /// private/local metadata remain in the baseline aggregate and are not
  /// serialized into the source text.
  String encode(NoteDocument document) {
    final output = StringBuffer()
      ..writeln('---')
      ..writeln('observant_document: $formatVersion')
      ..writeln('observant_metadata: 1')
      ..writeln('title: ${jsonEncode(document.page.title)}')
      ..writeln('summary: ${document.page.summary == null ? 'null' : jsonEncode(document.page.summary)}');

    final aliases = document.links
        .where((link) => link.targetType == 'obsidian_alias')
        .map((link) => link.metadata['label']?.toString().trim().isNotEmpty == true
            ? link.metadata['label'].toString().trim()
            : link.targetId)
        .where((value) => value.isNotEmpty)
        .toSet()
        .toList(growable: false)
      ..sort((left, right) => left.toLowerCase().compareTo(right.toLowerCase()));
    output.writeln('aliases: ${_encodeYamlValue(aliases)}');

    final properties = document.links
        .where((link) => link.targetType == 'obsidian_property')
        .map((link) => MapEntry(
              link.metadata['label']?.toString().trim().isNotEmpty == true
                  ? link.metadata['label'].toString().trim()
                  : link.targetId,
              link.metadata['value'],
            ))
        .where((entry) => entry.key.isNotEmpty &&
            !const {'observant_document', 'observant_metadata', 'title', 'summary', 'aliases'}
                .contains(entry.key.toLowerCase()))
        .toList(growable: false)
      ..sort((left, right) => left.key.toLowerCase().compareTo(right.key.toLowerCase()));
    for (final property in properties) {
      output.writeln('${_encodeYamlKey(property.key)}: ${_encodeYamlValue(property.value)}');
    }
    output.writeln('---');

    final seenBlockIds = <String>{};
    for (final block in document.blocks) {
      if (block.id.trim().isEmpty || !seenBlockIds.add(block.id)) {
        throw StateError(
          'Markdown source requires a non-empty, unique ID for every block.',
        );
      }
    }

    final projections = <String, String>{};
    exportService.toMarkdownContent(
      blocks: document.blocks,
      sourceProjection: true,
      onBlockRendered: (block, markdown) {
        projections[block.id] = markdown;
      },
    );

    for (final block in document.blocks) {
      final encodedId = base64Url
          .encode(utf8.encode(block.id))
          .replaceAll('=', '');
      output
        ..write(blockMarkerPrefix)
        ..write(encodedId)
        ..writeln(_blockMarkerSuffix);
      final markdown = projections[block.id] ?? '';
      if (markdown.trim().isEmpty) {
        output.writeln('<!-- observant:empty-block:v1 -->');
      } else {
        output
          ..write(markdown)
          // Keep the next block anchor at the beginning of its own line.
          // decode() deliberately recognizes anchors only at line starts.
          ..writeln();
      }
    }
    return output.toString();
  }

  /// Converts edited Markdown back into a canonical document.
  ///
  /// [baseline] is the document from which the source was created. It is used
  /// to recover block IDs, timestamps, custom block fields, attachment records,
  /// and links. Source text without Observant anchors is still accepted as a
  /// normal Markdown import, with new block IDs generated by the importer.
  NoteMarkdownDecodeResult decode(
    String source, {
    required NoteDocument baseline,
    DateTime? updatedAt,
    String? generatedBlockIdPrefix,
  }) {
    final now = updatedAt ?? DateTime.now();
    final normalizedSource = source.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    final frontmatter = _extractFrontmatter(normalizedSource, pageId: baseline.page.id);
    final page = _updatedPageFromFrontmatter(
      baseline.page,
      frontmatter.values,
      updatedAt: now,
    );
    final body = frontmatter.body;
    final markerPattern = RegExp(
      r'^<!-- observant:block:v1:([A-Za-z0-9_-]+) -->[ \t]*\n?',
      multiLine: true,
    );
    final matches = markerPattern.allMatches(body).toList(growable: false);
    final outputBlocks = <NoteBlock>[];
    final warnings = <String>[];
    if (frontmatter.unknownYaml.trim().isNotEmpty) {
      outputBlocks.add(_rawMarkdownBlock(
        '---\n${frontmatter.unknownYaml}\n---',
        pageId: page.id,
        orderIndex: 0,
        updatedAt: now,
        sourceFormat: 'yaml-frontmatter',
      ));
      warnings.add(
        'Nested or unsupported YAML frontmatter was retained as source instead of being flattened or discarded.',
      );
    }
    final usedBaselineIds = <String>{};
    final baselineById = <String, NoteBlock>{};
    for (final block in baseline.blocks) {
      if (block.id.trim().isEmpty || baselineById.containsKey(block.id)) {
        throw StateError(
          'Markdown source requires a baseline with non-empty, unique block IDs.',
        );
      }
      baselineById[block.id] = block;
    }
    final baselineProjections = <String, String>{};
    exportService.toMarkdownContent(
      blocks: baseline.blocks,
      sourceProjection: true,
      onBlockRendered: (block, markdown) {
        baselineProjections[block.id] = markdown;
      },
    );

    // In an Observant-authored source document, block anchors are the stable
    // identity boundary for stored NoteBlocks and their related metadata. A
    // partially removed anchor would otherwise merge the following content
    // into the previous block; removing every anchor could silently rebuild
    // all blocks with new IDs. Require anchors to remain present while users
    // edit content. A block can still be intentionally removed by clearing
    // its anchored fragment, which is unambiguous.
    if (matches.isEmpty && baseline.blocks.isNotEmpty) {
      throw const FormatException(
        'All Observant block anchors are missing. Restore the markers; clear block content while keeping each marker to remove it safely.',
      );
    }
    if (matches.isNotEmpty) {
      final anchoredIds = matches
          .map((match) => _decodeBlockId(match.group(1)!))
          .toList(growable: false);
      final anchoredIdSet = anchoredIds.toSet();
      if (anchoredIds.length != anchoredIdSet.length) {
        throw const FormatException('Duplicate Observant block anchors were found.');
      }
      final unknownIds = anchoredIdSet.difference(baselineById.keys.toSet());
      if (unknownIds.isNotEmpty) {
        throw FormatException(
          'Markdown source refers to unknown Observant block IDs: ${unknownIds.join(', ')}',
        );
      }
      final missingIds = baselineById.keys.toSet().difference(anchoredIdSet);
      if (missingIds.isNotEmpty) {
        throw FormatException(
          'Observant block anchors are missing for: ${missingIds.join(', ')}. Keep each marker in place and clear its content to remove a block safely.',
        );
      }
    }

    if (matches.isEmpty) {
      _appendUnanchoredMarkdown(
        body,
        pageId: page.id,
        output: outputBlocks,
        warnings: warnings,
        updatedAt: now,
      );
    } else {
      final leading = body.substring(0, matches.first.start);
      _appendUnanchoredMarkdown(
        leading,
        pageId: page.id,
        output: outputBlocks,
        warnings: warnings,
        updatedAt: now,
      );

      for (var index = 0; index < matches.length; index++) {
        final match = matches[index];
        final id = _decodeBlockId(match.group(1)!);
        if (!usedBaselineIds.add(id)) {
          throw FormatException('Duplicate Observant block anchor: $id');
        }
        final original = baselineById[id];
        if (original == null) {
          throw FormatException(
            'Markdown source refers to a block that is not in the baseline: $id',
          );
        }

        final nextStart = index + 1 < matches.length
            ? matches[index + 1].start
            : body.length;
        final rawFragment = body.substring(match.end, nextStart);
        final fragment = _withoutTrailingLineBreaks(rawFragment);
        final originalProjection = _withoutTrailingLineBreaks(
          baselineProjections[id] ?? '',
        );
        final expectedFragment = originalProjection.isEmpty
            ? '<!-- observant:empty-block:v1 -->'
            : originalProjection;

        if (fragment == expectedFragment) {
          outputBlocks.add(original);
          continue;
        }
        if (fragment.trim().isEmpty) {
          // An empty anchored fragment means the user intentionally removed
          // this block's visible source content.
          continue;
        }

        _appendEditedFragment(
          fragment,
          pageId: page.id,
          original: original,
          output: outputBlocks,
          warnings: warnings,
          updatedAt: now,
        );
      }
    }

    final usedOutputIds = <String>{};
    final reindexed = <NoteBlock>[];
    for (var index = 0; index < outputBlocks.length; index++) {
      final block = outputBlocks[index];
      var stableId = block.id;
      if (generatedBlockIdPrefix != null &&
          !baselineById.containsKey(block.id)) {
        stableId = '${generatedBlockIdPrefix}_$index';
        var collisionIndex = 0;
        while (usedOutputIds.contains(stableId) || baselineById.containsKey(stableId)) {
          collisionIndex++;
          stableId = '${generatedBlockIdPrefix}_${index}_$collisionIndex';
        }
      }
      usedOutputIds.add(stableId);
      reindexed.add(_withOrder(block, index, id: stableId));
    }
    final pageChanged = page.title != baseline.page.title ||
        page.summary != baseline.page.summary;
    final links = frontmatter.hasManagedMetadata
        ? _updatedMetadataLinks(baseline, frontmatter.parsedValues, page: page, updatedAt: now)
        : baseline.links;
    return NoteMarkdownDecodeResult(
      document: baseline.copyWith(
        page: pageChanged ? page : baseline.page,
        blocks: reindexed,
        links: links,
      ),
      warnings: List.unmodifiable(warnings),
      preservedRawMarkdown: warnings.isNotEmpty,
    );
  }

  void _appendUnanchoredMarkdown(
    String raw, {
    required String pageId,
    required List<NoteBlock> output,
    required List<String> warnings,
    required DateTime updatedAt,
  }) {
    final fragment = _withoutTrailingLineBreaks(raw);
    if (fragment.trim().isEmpty) return;
    _appendEditedFragment(
      fragment,
      pageId: pageId,
      output: output,
      warnings: warnings,
      updatedAt: updatedAt,
    );
  }

  void _appendEditedFragment(
    String fragment, {
    required String pageId,
    required List<NoteBlock> output,
    required List<String> warnings,
    required DateTime updatedAt,
    NoteBlock? original,
  }) {
    final blockIdSuffix = NoteMarkdownExtensions.parseBlockIdSuffix(fragment);
    final sourceFragment = blockIdSuffix?.content ?? fragment;

    final footnote = NoteMarkdownExtensions.parseFootnoteDefinition(sourceFragment);
    if (footnote != null) {
      final parsedInline = NoteClipboardImportParser.parse(
        plainText: footnote.text,
        pageId: pageId,
      );
      final parsedText = parsedInline.blocks.length == 1
          ? parsedInline.blocks.single.data['text']?.toString() ?? footnote.text
          : footnote.text;
      final managed = Map<String, dynamic>.from(original?.data ?? const {})
        ..remove('text')
        ..remove('marks')
        ..remove('footnote_id')
        ..remove('obsidian_block_id');
      final inlineMarks = parsedInline.blocks.length == 1
          ? parsedInline.blocks.single.data['marks']
          : null;
      final data = <String, dynamic>{
        ...managed,
        'footnote_id': footnote.id,
        'text': parsedText,
        if (inlineMarks is List && inlineMarks.isNotEmpty) 'marks': inlineMarks,
        if (blockIdSuffix != null) 'obsidian_block_id': blockIdSuffix.id,
      };
      output.add(NoteBlock(
        id: original?.id ?? NoteIdGenerator.create('block'),
        pageId: pageId,
        type: 'footnote_definition',
        data: data,
        orderIndex: output.length,
        createdAt: original?.createdAt ?? updatedAt,
        updatedAt: updatedAt,
      ));
      return;
    }

    if (_requiresRawMarkdownPreservation(sourceFragment)) {
      final rawBlock = _rawMarkdownBlock(
        sourceFragment,
        pageId: pageId,
        original: original,
        orderIndex: output.length,
        updatedAt: updatedAt,
      );
      output.add(blockIdSuffix == null
          ? rawBlock
          : rawBlock.copyWith(data: {
              ...rawBlock.data,
              'obsidian_block_id': blockIdSuffix.id,
            }));
      warnings.add(
        'A Markdown fragment was preserved as source because it contains syntax not yet supported by the current parser.',
      );
      return;
    }

    final parsed = NoteClipboardImportParser.parse(
      plainText: sourceFragment,
      pageId: pageId,
    );
    if (parsed.requiresCodeConfirmation) {
      final rawBlock = _rawMarkdownBlock(
        sourceFragment,
        pageId: pageId,
        original: original,
        orderIndex: output.length,
        updatedAt: updatedAt,
      );
      output.add(blockIdSuffix == null
          ? rawBlock
          : rawBlock.copyWith(data: {
              ...rawBlock.data,
              'obsidian_block_id': blockIdSuffix.id,
            }));
      warnings.add(
        'Code-like Markdown was kept as source text rather than guessed as a code block.',
      );
      return;
    }

    final parsedBlocks = parsed.blocks.isNotEmpty
        ? parsed.blocks
        : <NoteBlock>[
            _paragraphBlock(
              fragment,
              pageId: pageId,
              orderIndex: output.length,
              updatedAt: updatedAt,
            ),
          ];

    final firstOutputIndex = output.length;
    for (var index = 0; index < parsedBlocks.length; index++) {
      final parsedBlock = parsedBlocks[index];
      if (index == 0 && original != null) {
        output.add(_mergeEditedBlock(
          original,
          parsedBlock,
          orderIndex: output.length,
          updatedAt: updatedAt,
        ));
      } else {
        output.add(NoteBlock(
          id: parsedBlock.id.isEmpty ? NoteIdGenerator.create('block') : parsedBlock.id,
          pageId: pageId,
          type: parsedBlock.type,
          data: Map<String, dynamic>.from(parsedBlock.data),
          orderIndex: output.length,
          createdAt: parsedBlock.createdAt,
          updatedAt: updatedAt,
        ));
      }
    }
    if (blockIdSuffix != null && output.length > firstOutputIndex) {
      final last = output.removeLast();
      output.add(last.copyWith(data: {
        ...last.data,
        'obsidian_block_id': blockIdSuffix.id,
      }));
    }
  }

  NoteBlock _mergeEditedBlock(
    NoteBlock original,
    NoteBlock edited, {
    required int orderIndex,
    required DateTime updatedAt,
  }) {
    if (original.type != edited.type) {
      return NoteBlock(
        id: original.id,
        pageId: original.pageId,
        type: edited.type,
        data: {
          ...edited.data,
          '_observant_original_block': _blockSnapshot(original),
        },
        orderIndex: orderIndex,
        createdAt: original.createdAt,
        updatedAt: updatedAt,
      );
    }

    final data = Map<String, dynamic>.from(original.data)
      ..removeWhere((key, _) => _markdownManagedFields.contains(key))
      ..addAll(edited.data);

    // A changed Wiki target must not retain the old resolved page ID.
    if (const {'page_link', 'note_embed'}.contains(original.type) &&
        original.data['target_page_title']?.toString() !=
            edited.data['target_page_title']?.toString()) {
      data.remove('target_page_id');
      data['missing_target'] = true;
    }

    return NoteBlock(
      id: original.id,
      pageId: original.pageId,
      type: edited.type,
      data: data,
      orderIndex: orderIndex,
      createdAt: original.createdAt,
      updatedAt: updatedAt,
    );
  }

  NoteBlock _rawMarkdownBlock(
    String source, {
    required String pageId,
    required int orderIndex,
    required DateTime updatedAt,
    NoteBlock? original,
    String sourceFormat = 'markdown',
  }) {
    return NoteBlock(
      id: original?.id ?? NoteIdGenerator.create('block'),
      pageId: pageId,
      type: 'markdown_source',
      data: {
        'text': source,
        'source_format': sourceFormat,
        '_observant_raw_markdown': true,
        if (original != null) '_observant_original_block': _blockSnapshot(original),
      },
      orderIndex: orderIndex,
      createdAt: original?.createdAt ?? updatedAt,
      updatedAt: updatedAt,
    );
  }

  static NoteBlock _paragraphBlock(
    String text, {
    required String pageId,
    required int orderIndex,
    required DateTime updatedAt,
  }) => NoteBlock(
        id: NoteIdGenerator.create('block'),
        pageId: pageId,
        type: 'paragraph',
        data: {'text': text},
        orderIndex: orderIndex,
        createdAt: updatedAt,
        updatedAt: updatedAt,
      );

  static NoteBlock _withOrder(
    NoteBlock block,
    int orderIndex, {
    String? id,
  }) =>
      NoteBlock(
        id: id ?? block.id,
        pageId: block.pageId,
        type: block.type,
        data: block.data,
        orderIndex: orderIndex,
        createdAt: block.createdAt,
        updatedAt: block.updatedAt,
      );

  static Map<String, Object?> _blockSnapshot(NoteBlock block) => {
        'id': block.id,
        'page_id': block.pageId,
        'block_type': block.type,
        'data': block.data,
        'order_index': block.orderIndex,
        'created_at': block.createdAt.toIso8601String(),
        'updated_at': block.updatedAt.toIso8601String(),
      };

  static String _decodeBlockId(String raw) {
    try {
      return utf8.decode(base64Url.decode(base64Url.normalize(raw)));
    } on FormatException {
      throw const FormatException('Invalid Observant Markdown block anchor.');
    }
  }

  static String _withoutTrailingLineBreaks(String value) =>
      value.replaceAll(RegExp(r'\n+$'), '');

  static bool _requiresRawMarkdownPreservation(String source) {
    final unsupportedSyntax = RegExp(
      r'!\[\[[^\]]+\]\]|!\[[^\]]*\]\([^)]+\)|<!--',
    );
    if (unsupportedSyntax.hasMatch(source)) return true;

    // Preserve unknown HTML instead of relying on the clipboard parser's
    // intentionally conservative HTML-to-text behavior.
    final unknownHtml = RegExp(
      r'<\/?(?!u\b|sup\b|sub\b|br\b|table\b|tbody\b|tr\b|th\b|td\b|details\b|summary\b)[A-Za-z][^>]*>',
      caseSensitive: false,
    );
    return unknownHtml.hasMatch(source);
  }

  static const Set<String> _markdownManagedFields = {
    'text',
    'marks',
    'level',
    'checked',
    'indent',
    'indent_level',
    'code_language',
    'code_fence',
    'table_rows',
    'table_alignments',
    'table_has_header',
    'callout_type',
    'callout_title',
    'callout_icon',
    'callout_foldable',
    'collapsed',
    'toggle_body',
    'source',
    'diagram_kind',
    'url',
    'target_page_title',
    'wiki_heading',
    'wiki_link',
    'wiki_embed',
    'properties',
    'tags',
    'aliases',
    'footnote_id',
    'obsidian_block_id',
  };

  static _ExtractedFrontmatter _extractFrontmatter(
    String source, {
    required String pageId,
  }) {
    final lines = source.split('\n');
    if (lines.isEmpty || lines.first.trim() != '---') {
      return _ExtractedFrontmatter(const {}, source, '', rawYaml: '');
    }

    var closingIndex = -1;
    for (var index = 1; index < lines.length; index++) {
      if (const {'---', '...'}.contains(lines[index].trim())) {
        closingIndex = index;
        break;
      }
    }
    if (closingIndex < 0) return _ExtractedFrontmatter(const {}, source, '', rawYaml: '');

    final headerLines = lines.sublist(1, closingIndex);
    final rawYaml = headerLines.join('\n');
    final values = <String, String>{};
    for (final line in headerLines) {
      final separator = line.indexOf(':');
      if (separator <= 0) continue;
      values[line.substring(0, separator).trim()] =
          line.substring(separator + 1).trim();
    }
    if (values['observant_document'] != formatVersion.toString()) {
      return _ExtractedFrontmatter(const {}, source, '', rawYaml: rawYaml);
    }

    final metadataResult = NoteClipboardImportParser.parse(
      plainText: '---\n$rawYaml\n---',
      pageId: pageId,
    );
    Map<String, dynamic>? parsedValues;
    for (final block in metadataResult.blocks) {
      if (block.type != 'properties') continue;
      final raw = block.data['properties'];
      if (raw is Map) {
        parsedValues = raw.map((key, value) => MapEntry(key.toString(), value));
      }
      break;
    }
    final hasManagedMetadata = parsedValues?['observant_metadata']?.toString() == '1';
    final unknownLines = <String>[];
    if (!hasManagedMetadata) {
      const mappedKeys = {'observant_document', 'title', 'summary'};
      var keepContinuation = false;
      for (final line in headerLines) {
        final trimmed = line.trim();
        final separator = line.indexOf(':');
        if (separator > 0 && !line.startsWith(' ') && !line.startsWith('\t')) {
          final key = line.substring(0, separator).trim();
          keepContinuation = !mappedKeys.contains(key);
          if (keepContinuation) unknownLines.add(line);
        } else if (trimmed.isEmpty || trimmed.startsWith('#')) {
          unknownLines.add(line);
        } else if (line.startsWith(' ') || line.startsWith('\t')) {
          if (keepContinuation) unknownLines.add(line);
        } else {
          unknownLines.add(line);
        }
      }
    }

    return _ExtractedFrontmatter(
      values,
      lines.skip(closingIndex + 1).join('\n').replaceFirst(RegExp(r'^\n'), ''),
      unknownLines.join('\n'),
      rawYaml: rawYaml,
      parsedValues: parsedValues ?? const {},
      hasManagedMetadata: hasManagedMetadata,
    );
  }

  static List<NoteLink> _updatedMetadataLinks(
    NoteDocument baseline,
    Map<String, dynamic> values, {
    required NotePage page,
    required DateTime updatedAt,
  }) {
    final existingMetadata = baseline.links.where((link) =>
        link.targetType == 'obsidian_alias' || link.targetType == 'obsidian_property');
    final existingByKey = <String, NoteLink>{
      for (final link in existingMetadata) '${link.targetType}|${link.targetId}': link,
    };
    final aliasesValue = values['aliases'];
    final aliases = aliasesValue is List
        ? aliasesValue.map((value) => value.toString())
        : aliasesValue is String && aliasesValue.trim().isNotEmpty
            ? aliasesValue.split(',').map((value) => value.trim())
            : const <String>[];
    final normalizedAliases = NotePageMetadataCodec.normalizeAliases(
      aliases,
      title: page.title,
    );
    final properties = <NotePagePropertyValue>[];
    const reserved = {
      'observant_document',
      'observant_metadata',
      'title',
      'summary',
      'aliases',
    };
    for (final entry in values.entries) {
      if (reserved.contains(entry.key.toLowerCase())) continue;
      final value = entry.value;
      final type = _frontmatterType(entry.key, value);
      if (value == null) continue;
      properties.add(NotePagePropertyValue(key: entry.key, type: type, value: value));
    }
    final normalizedProperties = NotePageMetadataCodec.normalizeTypedProperties(properties);

    final links = <NoteLink>[
      ...baseline.links.where((link) =>
          link.targetType != 'obsidian_alias' && link.targetType != 'obsidian_property'),
    ];
    for (final alias in normalizedAliases) {
      final targetId = NotePageMetadataCodec.normalizeIdentifier(alias);
      final previous = existingByKey['obsidian_alias|$targetId'];
      links.add(NoteLink(
        id: previous?.id ?? NoteIdGenerator.create('link'),
        pageId: page.id,
        targetType: 'obsidian_alias',
        targetId: targetId,
        metadata: {'label': alias, 'source': 'page_alias'},
        createdAt: previous?.createdAt ?? updatedAt,
      ));
    }
    for (final property in normalizedProperties) {
      final targetId = NotePageMetadataCodec.normalizeIdentifier(property.key);
      final previous = existingByKey['obsidian_property|$targetId'];
      links.add(NoteLink(
        id: previous?.id ?? NoteIdGenerator.create('link'),
        pageId: page.id,
        targetType: 'obsidian_property',
        targetId: targetId,
        metadata: {
          'label': property.key,
          'value': property.value,
          'value_type': property.type,
          'source': 'page_property',
        },
        createdAt: previous?.createdAt ?? updatedAt,
      ));
    }
    return List.unmodifiable(links);
  }

  static String _frontmatterType(String key, Object? value) {
    if (value is bool) return 'checkbox';
    if (value is num) return 'number';
    if (value is List) return key.toLowerCase() == 'tags' ? 'tags' : 'list';
    final text = value?.toString().trim() ?? '';
    if (RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(text) &&
        DateTime.tryParse(text) != null) {
      return 'date';
    }
    if (text.contains('T') && DateTime.tryParse(text) != null) return 'datetime';
    return 'text';
  }

  static String _encodeYamlKey(String value) =>
      RegExp(r'^[A-Za-z0-9_.\-\u0600-\u06FF]+$').hasMatch(value)
          ? value
          : jsonEncode(value);

  static String _encodeYamlValue(Object? value) {
    if (value == null) return 'null';
    if (value is bool || value is num) return value.toString();
    if (value is List) {
      return '[${value.map(_encodeYamlValue).join(', ')}]';
    }
    if (value is DateTime) return jsonEncode(value.toIso8601String());
    return jsonEncode(value.toString());
  }

  static NotePage _updatedPageFromFrontmatter(
    NotePage baseline,
    Map<String, String> values, {
    required DateTime updatedAt,
  }) {
    if (values.isEmpty) return baseline;
    final titleValue = values.containsKey('title')
        ? _decodeScalar(values['title']!)?.toString() ?? ''
        : baseline.title;
    final summaryValue = values.containsKey('summary')
        ? _decodeScalar(values['summary']!)?.toString()
        : baseline.summary;
    final summaryWasCleared = values.containsKey('summary') &&
        _decodeScalar(values['summary']!) == null;
    if (titleValue == baseline.title && summaryValue == baseline.summary) {
      return baseline;
    }
    return baseline.copyWith(
      title: titleValue,
      summary: summaryValue,
      clearSummary: summaryWasCleared,
      updatedAt: updatedAt,
    );
  }

  static Object? _decodeScalar(String raw) {
    if (raw == 'null' || raw == '~') return null;
    if (raw.startsWith('"') && raw.endsWith('"')) {
      try {
        return jsonDecode(raw);
      } on FormatException {
        return raw.substring(1, raw.length - 1);
      }
    }
    if (raw.startsWith("'") && raw.endsWith("'")) {
      return raw.substring(1, raw.length - 1).replaceAll("''", "'");
    }
    return raw;
  }
}

class NoteMarkdownDecodeResult {
  const NoteMarkdownDecodeResult({
    required this.document,
    this.warnings = const [],
    this.preservedRawMarkdown = false,
  });

  final NoteDocument document;
  final List<String> warnings;
  final bool preservedRawMarkdown;

  /// True when no changed fragment had to remain as raw Markdown source.
  bool get isFullyStructured => !preservedRawMarkdown;
}

class _ExtractedFrontmatter {
  const _ExtractedFrontmatter(
    this.values,
    this.body,
    this.unknownYaml, {
    this.rawYaml = '',
    this.parsedValues = const {},
    this.hasManagedMetadata = false,
  });

  final Map<String, String> values;
  final String body;
  final String unknownYaml;
  final String rawYaml;
  final Map<String, dynamic> parsedValues;
  final bool hasManagedMetadata;
}
