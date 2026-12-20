import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/note_block.dart';
import '../models/note_page.dart';

/// Exports the canonical Markdown body without projecting legacy block data
/// or injecting page metadata into the document.
class NoteExportService {
  const NoteExportService({this.exportDirectoryProvider});

  final Future<Directory> Function()? exportDirectoryProvider;


  String toMarkdown({required NotePage page}) => page.contentMd;

  /// Projects legacy structured NoteBlocks to a readable Markdown view.
  ///
  /// This compatibility projection is used only by the loss-preserving
  /// NoteMarkdownDocumentCodec. Canonical Notes persistence and export remain
  /// based on NotePage.contentMd; this method never writes to the repository.
  ///
  /// When [sourceProjection] is true, raw Markdown-source blocks are retained
  /// byte-for-byte, and sensitive attachment filesystem metadata is omitted.
  /// [onBlockRendered] receives the isolated projection for each source block
  /// so the codec can compare edited fragments with their original baseline.
  String toMarkdownContent({
    required Iterable<NoteBlock> blocks,
    bool sourceProjection = false,
    void Function(NoteBlock block, String markdown)? onBlockRendered,
  }) {
    final ordered = blocks.toList()
      ..sort((left, right) => left.orderIndex.compareTo(right.orderIndex));
    final renderedBlocks = <String>[];
    var numberedIndex = 0;

    for (final block in ordered) {
      final markdown = _projectBlock(
        block,
        sourceProjection: sourceProjection,
        numberedIndex: block.type == 'numbered'
            ? ++numberedIndex
            : numberedIndex = 0,
      );
      onBlockRendered?.call(block, markdown);
      if (markdown.isNotEmpty) renderedBlocks.add(markdown);
    }

    return renderedBlocks.join('\n\n');
  }

  static String _projectBlock(
    NoteBlock block, {
    required bool sourceProjection,
    required int numberedIndex,
  }) {
    final data = block.data;
    final text = data['text']?.toString() ?? '';
    final indent = (_asInt(data['indent']) ?? 0).clamp(0, 8);
    final indentation = '  ' * indent;

    switch (block.type) {
      case 'paragraph':
      case 'markdown_source':
        return block.type == 'markdown_source' && !sourceProjection
            ? text.trim()
            : text;
      case 'heading':
        final level = (_asInt(data['level']) ?? 1).clamp(1, 6);
        return '${'#' * level} $text';
      case 'bullet':
        return '$indentation- $text';
      case 'numbered':
        return '$indentation$numberedIndex. $text';
      case 'checklist':
        final checked = data['checked'] == true;
        return '$indentation- [${checked ? 'x' : ' '}] $text';
      case 'quote':
        return text
            .split('\n')
            .map((line) => line.isEmpty ? '>' : '> $line')
            .join('\n');
      case 'footnote_definition':
        final id = data['footnote_id']?.toString().trim() ?? '';
        return id.isEmpty ? text : '[^$id]: $text';
      case 'code':
        final rawLanguage = data['code_language']?.toString().trim() ?? '';
        final language = rawLanguage.replaceAll(
          RegExp(r'[^A-Za-z0-9_+-]'),
          '',
        );
        const fence = '\x60\x60\x60';
        return '$fence${language.isEmpty ? '' : language}\n$text\n$fence';
      case 'callout':
        final kind = (data['callout_type']?.toString().trim().isNotEmpty ?? false)
            ? data['callout_type'].toString().trim().toUpperCase()
            : 'NOTE';
        final title = data['callout_title']?.toString().trim() ?? '';
        final header = '> [!$kind]${title.isEmpty ? '' : ' $title'}';
        final body = text
            .split('\n')
            .map((line) => line.isEmpty ? '>' : '> $line')
            .join('\n');
        return body.isEmpty ? header : '$header\n$body';
      case 'math':
        final latex = data['latex']?.toString() ?? text;
        const delimiter = '\x24\x24';
        return latex.isEmpty ? '' : '$delimiter\n$latex\n$delimiter';
      case 'diagram':
        final source = data['source']?.toString() ?? text;
        const fence = '\x60\x60\x60';
        return source.isEmpty ? '' : '${fence}mermaid\n$source\n$fence';
      case 'chart':
        final source = data['source']?.toString() ?? text;
        const fence = '\x60\x60\x60';
        return source.isEmpty ? '' : '${fence}chart\n$source\n$fence';
      case 'properties':
        final rawProperties = data['properties'];
        if (rawProperties is! Map || rawProperties.isEmpty) return '';
        final entries = rawProperties.entries.toList()
          ..sort((left, right) =>
              left.key.toString().compareTo(right.key.toString()));
        return entries
            .map((entry) =>
                '${_yamlKey(entry.key.toString())}: ${_yamlScalar(entry.value)}')
            .join('\n');
      case 'tags':
        final rawTags = data['tags'];
        final tags = rawTags is Iterable
            ? rawTags.map((tag) => tag.toString().trim()).where((tag) => tag.isNotEmpty)
            : const <String>[];
        return tags.map((tag) => '#$tag').join(' ');
      case 'page_link':
      case 'note_embed':
        final blockId = data['wiki_block_id']?.toString().trim() ?? '';
        final alias = (data['wiki_alias']?.toString().trim().isNotEmpty ?? false)
            ? data['wiki_alias'].toString().trim()
            : text;
        final pageTitle = data['target_page_title']?.toString().trim() ?? '';
        final target = data['wiki_self_reference'] == true && blockId.isNotEmpty
            ? '#^$blockId'
            : pageTitle;
        if (target.isEmpty) return alias;
        final destination = alias.isEmpty ? target : '$target|$alias';
        final embed = block.type == 'note_embed' || data['wiki_embed'] == true;
        return embed ? '![[$destination]]' : '[[$destination]]';
      case 'link':
        final label = text.isEmpty
            ? (data['label']?.toString() ?? '')
            : text;
        final uri = data['url']?.toString().trim() ?? '';
        if (label.isEmpty) return '';
        return uri.isEmpty ? label : '[$label]($uri)';
      case 'image':
        // Never serialize local paths, attachment IDs, checksums, or file URLs.
        final name = data['file_name']?.toString().trim() ?? '';
        return name.isEmpty ? '![Image]' : '![$name]';
      case 'file':
        // A filename is a user-visible label; storage metadata stays in Dart.
        final name = data['file_name']?.toString().trim() ?? '';
        return name.isEmpty ? '[Attachment]' : '[$name]';
      case 'divider':
        return '---';
      case 'toggle':
        final title = data['title']?.toString().trim() ?? '';
        return title.isEmpty
            ? text
            : '> $title\n>\n${text.split('\n').map((line) => '> $line').join('\n')}';
      case 'table':
        return _tableMarkdown(data['table_rows']);
      default:
        // Unknown blocks expose only their explicit text field. Arbitrary
        // metadata is not serialized into the Markdown source projection.
        return text;
    }
  }

  static String _tableMarkdown(Object? rawRows) {
    if (rawRows is! List || rawRows.isEmpty) return '';
    final rows = <List<String>>[];
    for (final rawRow in rawRows) {
      if (rawRow is List) {
        rows.add(rawRow.map(_tableCell).toList(growable: true));
      } else if (rawRow is Map) {
        final rawCells = rawRow['cells'];
        if (rawCells is List) {
          rows.add(rawCells.map(_tableCell).toList(growable: true));
        }
      }
    }
    if (rows.isEmpty) return '';
    final columns = rows.fold<int>(
      0,
      (maximum, row) => row.length > maximum ? row.length : maximum,
    );
    if (columns == 0) return '';
    for (final row in rows) {
      while (row.length < columns) {
        row.add('');
      }
    }
    String renderRow(List<String> row) =>
        '| ${row.map((cell) => cell.replaceAll('|', r'\|').replaceAll('\n', '<br>')).join(' | ')} |';
    return [
      renderRow(rows.first),
      renderRow(List<String>.filled(columns, '---')),
      for (final row in rows.skip(1)) renderRow(row),
    ].join('\n');
  }

  static String _tableCell(Object? value) {
    if (value is Map) {
      return (value['text'] ?? value['content'] ?? '').toString();
    }
    return value?.toString() ?? '';
  }

  static String _yamlKey(String value) {
    if (RegExp(r'^[A-Za-z_][A-Za-z0-9_-]*
  Future<File> writeMarkdown({required NotePage page}) async {
    final directory = await (exportDirectoryProvider ??
        getApplicationDocumentsDirectory)();
    await directory.create(recursive: true);
    final file = File(p.join(directory.path, '${_safeName(page.title)}.md'));
    await file.writeAsString(page.contentMd, encoding: utf8, flush: true);
    return file;
  }

  static String _safeName(String value) {
    final normalized = value.trim().isEmpty ? 'observant-note' : value.trim();
    final safe = normalized
        .replaceAll(RegExp(r'[\\/:*?"<>|\u0000-\u001f]'), '-')
        .replaceAll(RegExp(r'\s+'), '_');
    return safe.length > 70 ? safe.substring(0, 70) : safe;
  }
}
).hasMatch(value)) return value;
    return jsonEncode(value);
  }

  static String _yamlScalar(Object? value) {
    if (value == null) return 'null';
    if (value is String) return jsonEncode(value);
    if (value is num || value is bool) return value.toString();
    return jsonEncode(value);
  }

  static int? _asInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return value == null ? null : int.tryParse(value.toString());
  }

  Future<File> writeMarkdown({required NotePage page}) async {
    final directory = await (exportDirectoryProvider ??
        getApplicationDocumentsDirectory)();
    await directory.create(recursive: true);
    final file = File(p.join(directory.path, '${_safeName(page.title)}.md'));
    await file.writeAsString(page.contentMd, encoding: utf8, flush: true);
    return file;
  }

  static String _safeName(String value) {
    final normalized = value.trim().isEmpty ? 'observant-note' : value.trim();
    final safe = normalized
        .replaceAll(RegExp(r'[\\/:*?"<>|\u0000-\u001f]'), '-')
        .replaceAll(RegExp(r'\s+'), '_');
    return safe.length > 70 ? safe.substring(0, 70) : safe;
  }
}
