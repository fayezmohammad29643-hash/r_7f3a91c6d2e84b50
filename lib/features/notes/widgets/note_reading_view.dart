import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:mermaid_flutter/mermaid_flutter.dart';

import '../data/note_file_store.dart';
import '../data/note_media_resolver.dart';
import '../data/notes_repository.dart';
import '../markdown/note_markdown_ast.dart';
import '../markdown/note_markdown_engine.dart';
import '../markdown/note_markdown_renderer.dart';
import '../editor/note_quill_document_codec.dart';
import '../models/note_block.dart';
import '../models/note_page.dart';
import '../utils/note_table_model.dart';
import '../utils/note_markdown_extensions.dart';
import '../utils/note_text_direction.dart';
import '../utils/note_document_presentation.dart';

typedef NoteReadingBlockAction = Future<void> Function(NoteBlock block);
typedef NoteReadingUrlAction = Future<void> Function(String url);

/// Independent, non-editing renderer for the persisted NoteBlock document.
///
/// This deliberately does not instantiate Flutter Quill. It renders the same
/// block model used by the editor so Reading View cannot mutate the editor's
/// controller or accidentally apply editor-only formatting operations.
class NoteReadingView extends StatelessWidget {
  const NoteReadingView({
    super.key,
    required this.blocks,
    this.summary,
    this.isArabic = false,
    this.onOpenPageLink,
    this.onOpenExternalLink,
    this.onOpenAttachment,
    this.onOpenImage,
    this.onLaunchUrl,
    this.scrollController,
    this.mediaResolver,
  });

  final List<NoteBlock> blocks;
  final String? summary;
  final bool isArabic;
  final NoteReadingBlockAction? onOpenPageLink;
  final NoteReadingBlockAction? onOpenExternalLink;
  final NoteReadingBlockAction? onOpenAttachment;
  final NoteReadingBlockAction? onOpenImage;
  final NoteReadingUrlAction? onLaunchUrl;
  final ScrollController? scrollController;
  final NoteMediaResolver? mediaResolver;

  @override
  Widget build(BuildContext context) {
    final ordered = (mediaResolver?.hydrateBlocks(blocks) ?? blocks).toList()
      ..sort((left, right) => left.orderIndex.compareTo(right.orderIndex));
    final visibleBlocks = ordered;
    final listNumbers = <String, int>{};
    final counters = <int, int>{};
    for (final block in visibleBlocks) {
      final indent = _indent(block);
      if (block.type == 'numbered') {
        counters.removeWhere((level, _) => level > indent);
        listNumbers[block.id] = (counters[indent] ?? 0) + 1;
        counters[indent] = listNumbers[block.id]!;
      } else {
        counters.removeWhere((level, _) => level >= indent);
      }
    }

    final definitions = <String, NoteBlock>{};
    for (final block in ordered.where(
      (item) => item.type == 'footnote_definition',
    )) {
      final id =
          (block.data['footnote_id'] ??
                  block.data['label'] ??
                  block.data['reference'] ??
                  '')
              .toString()
              .trim();
      if (id.isNotEmpty) definitions.putIfAbsent(id, () => block);
    }
    final footnoteNumbers = <String, int>{};
    final inlineFootnoteNumbers = <String, int>{};
    final footnoteItems = <_ReadingFootnoteItem>[];
    var nextFootnoteNumber = 1;
    for (final block in visibleBlocks) {
      final text = block.data['text']?.toString() ?? '';
      for (final token in NoteMarkdownExtensions.extractInlineFootnotes(text)) {
        if (token.isInline) {
          final key = '${block.id}:${token.start}';
          final number = nextFootnoteNumber++;
          inlineFootnoteNumbers[key] = number;
          footnoteItems.add(
            _ReadingFootnoteItem(
              number: number,
              block: block.copyWith(data: {'text': token.content}),
            ),
          );
        } else {
          final id = token.content.trim();
          if (id.isEmpty) continue;
          footnoteNumbers.putIfAbsent(id, () => nextFootnoteNumber++);
        }
      }
    }
    // Allocate numbers to unreferenced definitions as well. Definitions stay
    // in their original document position instead of being moved to a footer.
    for (final id in definitions.keys) {
      footnoteNumbers.putIfAbsent(id, () => nextFootnoteNumber++);
    }
    footnoteItems.sort((left, right) => left.number.compareTo(right.number));

    final hasSummary = summary != null && summary!.trim().isNotEmpty;
    final children = <Widget>[];
    if (hasSummary) {
      children.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: _SummaryCard(summary: summary!.trim(), isArabic: isArabic),
        ),
      );
    }
    if (visibleBlocks.isEmpty && footnoteItems.isEmpty) {
      children.add(
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 36),
          child: Center(
            child: Text(
              isArabic
                  ? 'لا يوجد محتوى في هذه الملاحظة.'
                  : 'This note is empty.',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
      );
    } else {
      children.addAll(
        _buildReadingItems(
          visibleBlocks,
          listNumbers: listNumbers,
          footnoteNumbers: footnoteNumbers,
          inlineFootnoteNumbers: inlineFootnoteNumbers,
          embedDepth: 0,
        ),
      );
      if (footnoteItems.isNotEmpty) {
        children.add(
          _ReadingFootnotesSection(
            items: footnoteItems,
            isArabic: isArabic,
            onLaunchUrl: onLaunchUrl,
            onOpenImage: onOpenImage,
            onOpenAttachment: onOpenAttachment,
          ),
        );
      }
    }

    return SelectionArea(
      child: ListView(
        key: const PageStorageKey<String>('note-reading-view'),
        controller: scrollController,
        primary: false,
        padding: const EdgeInsetsDirectional.fromSTEB(20, 20, 20, 32),
        children: children,
      ),
    );
  }

  List<Widget> _buildReadingItems(
    List<NoteBlock> source, {
    required Map<String, int> listNumbers,
    required Map<String, int> footnoteNumbers,
    required Map<String, int> inlineFootnoteNumbers,
    required int embedDepth,
  }) {
    final result = <Widget>[];
    var index = 0;
    while (index < source.length) {
      final block = source[index];
      var end = index + 1;
      final headingLevel = block.type == 'heading'
          ? ((block.data['level'] as num?)?.toInt() ?? 2).clamp(1, 6).toInt()
          : null;
      if (headingLevel != null) {
        while (end < source.length) {
          final next = source[end];
          if (next.type == 'heading') {
            final nextLevel = ((next.data['level'] as num?)?.toInt() ?? 2)
                .clamp(1, 6)
                .toInt();
            if (nextLevel <= headingLevel) break;
          }
          end++;
        }
      } else if (_isReadingListBlock(block)) {
        final indent = _indent(block);
        while (end < source.length &&
            _isReadingListBlock(source[end]) &&
            _indent(source[end]) > indent) {
          end++;
        }
      }

      final header = _NoteReadingBlock(
        block: block,
        listNumber: listNumbers[block.id],
        embedDepth: embedDepth,
        isArabic: isArabic,
        footnoteNumbers: footnoteNumbers,
        inlineFootnoteNumbers: inlineFootnoteNumbers,
        onOpenPageLink: onOpenPageLink,
        onOpenExternalLink: onOpenExternalLink,
        onOpenAttachment: onOpenAttachment,
        onOpenImage: onOpenImage,
        onLaunchUrl: onLaunchUrl,
      );
      if (end > index + 1) {
        final nested = _buildReadingItems(
          source.sublist(index + 1, end),
          listNumbers: listNumbers,
          footnoteNumbers: footnoteNumbers,
          inlineFootnoteNumbers: inlineFootnoteNumbers,
          embedDepth: embedDepth,
        );
        result.add(
          Padding(
            key: ValueKey('reading-fold-${block.id}'),
            padding: const EdgeInsets.only(bottom: 8),
            child: ExpansionTile(
              key: PageStorageKey<String>('reading-fold-state-${block.id}'),
              initiallyExpanded: true,
              tilePadding: EdgeInsets.zero,
              childrenPadding: const EdgeInsetsDirectional.only(start: 12),
              shape: const RoundedRectangleBorder(),
              collapsedShape: const RoundedRectangleBorder(),
              title: header,
              children: nested,
            ),
          ),
        );
        index = end;
      } else {
        result.add(
          Padding(
            key: ValueKey('reading-block-${block.id}'),
            padding: const EdgeInsets.only(bottom: 10),
            child: header,
          ),
        );
        index++;
      }
    }
    return result;
  }
}

class _ReadingFootnoteItem {
  const _ReadingFootnoteItem({required this.number, required this.block});
  final int number;
  final NoteBlock block;
}

class _ReadingFootnotesSection extends StatelessWidget {
  const _ReadingFootnotesSection({
    required this.items,
    required this.isArabic,
    this.onLaunchUrl,
    this.onOpenImage,
    this.onOpenAttachment,
  });

  final List<_ReadingFootnoteItem> items;
  final bool isArabic;
  final NoteReadingUrlAction? onLaunchUrl;
  final NoteReadingBlockAction? onOpenImage;
  final NoteReadingBlockAction? onOpenAttachment;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Divider(color: colors.outlineVariant),
          Padding(
            padding: const EdgeInsetsDirectional.only(
              start: 2,
              top: 4,
              bottom: 8,
            ),
            child: Text(
              isArabic ? 'الحواشي' : 'Footnotes',
              style: Theme.of(context).textTheme.titleSmall
                  ?.copyWith(fontWeight: FontWeight.w800),
            ),
          ),
          for (final item in items)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 25,
                    child: Text(
                      '${item.number}.',
                      style: TextStyle(
                        color: colors.primary,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  Expanded(
                    child: _ReadingTextBlock(
                      block: item.block,
                      isArabic: isArabic,
                      onLaunchUrl: onLaunchUrl,
                      onOpenImage: onOpenImage,
                      onOpenAttachment: onOpenAttachment,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

bool _isReadingListBlock(NoteBlock block) =>
    const {'bullet', 'numbered', 'checklist'}.contains(block.type);

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({required this.summary, required this.isArabic});

  final String summary;
  final bool isArabic;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsetsDirectional.fromSTEB(14, 11, 14, 11),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest.withValues(alpha: .55),
        borderRadius: BorderRadius.circular(13),
      ),
      child: Text(
        summary,
        textDirection: resolveNoteTextDirection(
          summary,
          fallback: isArabic ? TextDirection.rtl : TextDirection.ltr,
        ),
        style: Theme.of(context).textTheme.bodyMedium
            ?.copyWith(color: colors.onSurfaceVariant, height: 1.55),
      ),
    );
  }
}

class _NoteReadingBlock extends StatelessWidget {
  const _NoteReadingBlock({
    required this.block,
    required this.listNumber,
    required this.embedDepth,
    required this.isArabic,
    this.footnoteNumbers = const {},
    this.inlineFootnoteNumbers = const {},
    this.onOpenPageLink,
    this.onOpenExternalLink,
    this.onOpenAttachment,
    this.onOpenImage,
    this.onLaunchUrl,
  });

  final NoteBlock block;
  final int? listNumber;
  final int embedDepth;
  final bool isArabic;
  final Map<String, int> footnoteNumbers;
  final Map<String, int> inlineFootnoteNumbers;
  final NoteReadingBlockAction? onOpenPageLink;
  final NoteReadingBlockAction? onOpenExternalLink;
  final NoteReadingBlockAction? onOpenAttachment;
  final NoteReadingBlockAction? onOpenImage;
  final NoteReadingUrlAction? onLaunchUrl;

  @override
  Widget build(BuildContext context) {
    final data = block.data;
    final text = data['text']?.toString() ?? '';
    final colors = Theme.of(context).colorScheme;
    final indent = _indent(block);
    switch (block.type) {
      case 'footnote_definition':
        final footnoteId =
            (data['footnote_id'] ?? data['label'] ?? data['reference'] ?? '')
                .toString()
                .trim();
        final number = footnoteNumbers[footnoteId];
        final direction = resolveNoteTextDirection(
          text,
          fallback: isArabic ? TextDirection.rtl : TextDirection.ltr,
          preference: noteTextDirectionPreferenceFromValue(
            data['text_direction'],
          ),
        );
        return Padding(
          padding: EdgeInsetsDirectional.only(
            start: indent * 18.0,
            top: 1,
            bottom: 3,
          ),
          child: Directionality(
            textDirection: direction,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    number == null ? '•' : '$number.',
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: colors.primary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _ReadingTextBlock(
                    block: block,
                    isArabic: isArabic,
                    footnoteNumbers: footnoteNumbers,
                    inlineFootnoteNumbers: inlineFootnoteNumbers,
                    onLaunchUrl: onLaunchUrl,
                    onOpenImage: onOpenImage,
                    onOpenAttachment: onOpenAttachment,
                    style: TextStyle(
                      color: colors.onSurfaceVariant,
                      height: NoteDocumentPresentation.bodyLineHeight,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      case 'heading':
        final level = ((data['level'] as num?)?.toInt() ?? 2)
            .clamp(1, 6)
            .toInt();
        final headingSize = NoteDocumentPresentation.headingFontSize(level);
        return Padding(
          padding: EdgeInsetsDirectional.only(
            start: indent * 16.0,
            top: level == 1 ? 8 : 5,
          ),
          child: _ReadingTextBlock(
            block: block,
            isArabic: isArabic,
            footnoteNumbers: footnoteNumbers,
            inlineFootnoteNumbers: inlineFootnoteNumbers,
            onLaunchUrl: onLaunchUrl,
            onOpenImage: onOpenImage,
            onOpenAttachment: onOpenAttachment,
            style: TextStyle(
              color: colors.onSurface,
              fontSize: headingSize,
              height: NoteDocumentPresentation.headingLineHeight,
              fontWeight: FontWeight.w700,
            ),
          ),
        );
      case 'bullet':
      case 'numbered':
        final marker = block.type == 'bullet' ? '•' : '${listNumber ?? 1}.';
        return Padding(
          padding: EdgeInsetsDirectional.only(start: indent * 18.0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 25,
                child: Text(
                  marker,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: colors.primary,
                    fontWeight: FontWeight.w700,
                    height: NoteDocumentPresentation.bodyLineHeight,
                  ),
                ),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: _ReadingTextBlock(
                  block: block,
                  isArabic: isArabic,
                  footnoteNumbers: footnoteNumbers,
                  inlineFootnoteNumbers: inlineFootnoteNumbers,
                  onLaunchUrl: onLaunchUrl,
                  onOpenImage: onOpenImage,
                  onOpenAttachment: onOpenAttachment,
                ),
              ),
            ],
          ),
        );
      case 'checklist':
        final checked = _asBool(data['checked']);
        return Padding(
          padding: EdgeInsetsDirectional.only(start: indent * 18.0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 29,
                height: 30,
                child: Checkbox(
                  value: checked,
                  onChanged: null,
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: _ReadingTextBlock(
                    block: block,
                    isArabic: isArabic,
                    footnoteNumbers: footnoteNumbers,
                    inlineFootnoteNumbers: inlineFootnoteNumbers,
                    onLaunchUrl: onLaunchUrl,
                    onOpenImage: onOpenImage,
                    onOpenAttachment: onOpenAttachment,
                    style: TextStyle(
                      height: NoteDocumentPresentation.bodyLineHeight,
                      color: checked
                          ? colors.onSurfaceVariant
                          : colors.onSurface,
                      decoration: checked
                          ? TextDecoration.lineThrough
                          : TextDecoration.none,
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      case 'quote':
        return Container(
          margin: EdgeInsetsDirectional.only(start: indent * 12.0),
          padding: const EdgeInsetsDirectional.fromSTEB(14, 7, 10, 7),
          decoration: BoxDecoration(
            color: colors.surfaceContainerHighest.withValues(alpha: .38),
            borderRadius: const BorderRadiusDirectional.horizontal(
              end: Radius.circular(9),
            ),
            border: BorderDirectional(
              start: BorderSide(color: colors.outlineVariant, width: 3),
            ),
          ),
          child: _ReadingTextBlock(
            block: block,
            isArabic: isArabic,
            footnoteNumbers: footnoteNumbers,
            inlineFootnoteNumbers: inlineFootnoteNumbers,
            onLaunchUrl: onLaunchUrl,
            onOpenImage: onOpenImage,
            onOpenAttachment: onOpenAttachment,
            style: TextStyle(
              color: colors.onSurfaceVariant,
              height: NoteDocumentPresentation.bodyLineHeight,
              fontStyle: FontStyle.italic,
            ),
          ),
        );
      case 'code':
        return _CodeReadingBlock(block: block);
      case 'table':
        return _TableReadingBlock(block: block, isArabic: isArabic);
      case 'toggle':
        return _ToggleReadingBlock(block: block, isArabic: isArabic);
      case 'divider':
        return const Padding(
          padding: EdgeInsets.symmetric(vertical: 8),
          child: Divider(height: 1, thickness: 1),
        );
      case 'image':
        return _ImageReadingBlock(
          block: block,
          isArabic: isArabic,
          onOpen: onOpenImage,
        );
      case 'file':
        return _FileReadingBlock(
          block: block,
          isArabic: isArabic,
          onOpen: onOpenAttachment,
        );
      case 'link':
        return _LinkReadingBlock(block: block, onOpen: onOpenExternalLink);
      case 'page_link':
        return _PageLinkReadingBlock(
          block: block,
          onOpen: onOpenPageLink,
          isArabic: isArabic,
        );
      case 'note_embed':
        if (embedDepth >= 1) {
          return _PageLinkReadingBlock(
            block: block,
            onOpen: onOpenPageLink,
            isArabic: isArabic,
          );
        }
        return _EmbeddedNoteReadingBlock(
          block: block,
          isArabic: isArabic,
          depth: embedDepth + 1,
          onOpenPageLink: onOpenPageLink,
          onOpenExternalLink: onOpenExternalLink,
          onOpenAttachment: onOpenAttachment,
          onOpenImage: onOpenImage,
          onLaunchUrl: onLaunchUrl,
        );
      case 'callout':
        return _CalloutReadingBlock(
          block: block,
          isArabic: isArabic,
          onLaunchUrl: onLaunchUrl,
          onOpenImage: onOpenImage,
          onOpenAttachment: onOpenAttachment,
        );
      case 'math':
        return _MathReadingBlock(block: block, isArabic: isArabic);
      case 'diagram':
      case 'chart':
        return _DiagramReadingBlock(block: block, isArabic: isArabic);
      case 'properties':
        return _PropertiesReadingBlock(block: block, isArabic: isArabic);
      case 'tags':
        return _TagsReadingBlock(block: block);
      case 'markdown_source':
        return _RawMarkdownReadingBlock(block: block);
      default:
        if (text.isNotEmpty) {
          return _ReadingTextBlock(
            block: block,
            isArabic: isArabic,
            footnoteNumbers: footnoteNumbers,
            inlineFootnoteNumbers: inlineFootnoteNumbers,
            onLaunchUrl: onLaunchUrl,
            onOpenImage: onOpenImage,
            onOpenAttachment: onOpenAttachment,
          );
        }
        return _UnknownReadingBlock(block: block, isArabic: isArabic);
    }
  }
}

class _ReadingTextBlock extends StatefulWidget {
  const _ReadingTextBlock({
    required this.block,
    required this.isArabic,
    this.footnoteNumbers = const {},
    this.inlineFootnoteNumbers = const {},
    this.style,
    this.onLaunchUrl,
    this.onOpenImage,
    this.onOpenAttachment,
  });

  final NoteBlock block;
  final bool isArabic;
  final Map<String, int> footnoteNumbers;
  final Map<String, int> inlineFootnoteNumbers;
  final TextStyle? style;
  final NoteReadingUrlAction? onLaunchUrl;
  final NoteReadingBlockAction? onOpenImage;
  final NoteReadingBlockAction? onOpenAttachment;

  @override
  State<_ReadingTextBlock> createState() => _ReadingTextBlockState();
}

class _ReadingTextBlockState extends State<_ReadingTextBlock> {
  final List<TapGestureRecognizer> _recognizers = <TapGestureRecognizer>[];

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  void _disposeRecognizers() {
    for (final recognizer in _recognizers) {
      recognizer.dispose();
    }
    _recognizers.clear();
  }

  TextSpan _composeSpan(BuildContext context) {
    _disposeRecognizers();
    final data = widget.block.data;
    final rawText = data['text']?.toString() ?? '';
    final text = NoteMarkdownExtensions.stripComments(rawText).text;
    if (text.isEmpty) return const TextSpan(text: ' ');

    final marks = <Map<String, dynamic>>[];
    final footnoteTokens = NoteMarkdownExtensions.extractInlineFootnotes(text);
    final footnotesByStart = <int, NoteInlineFootnoteToken>{
      for (final token in footnoteTokens) token.start: token,
    };
    final boundaries = <int>{0, text.length};
    for (final token in footnoteTokens) {
      boundaries
        ..add(token.start)
        ..add(token.end);
    }
    final rawMarks = data['marks'];
    if (rawMarks is List) {
      for (final raw in rawMarks.whereType<Map>()) {
        final start = int.tryParse(raw['start']?.toString() ?? '');
        final end = int.tryParse(raw['end']?.toString() ?? '');
        if (start == null || end == null) continue;
        final safeStart = start.clamp(0, text.length).toInt();
        final safeEnd = end.clamp(0, text.length).toInt();
        if (safeEnd <= safeStart) continue;
        marks.add(raw.map((key, value) => MapEntry(key.toString(), value)));
        boundaries
          ..add(safeStart)
          ..add(safeEnd);
      }
    }

    final inlineEmbeds = <int, NoteBlock>{};
    final rawEmbeds = data['inline_embeds'];
    if (rawEmbeds is List) {
      for (final raw in rawEmbeds.whereType<Map>()) {
        final offset = int.tryParse(raw['offset']?.toString() ?? '');
        final payload = raw['payload']?.toString();
        final embedType = raw['embed_type']?.toString() ?? '';
        if (offset == null ||
            payload == null ||
            offset < 0 ||
            offset >= text.length)
          continue;
        final embed = NoteQuillDocumentCodec.decodeEmbedPayload(
          embedType,
          payload,
        );
        if (embed == null || text.codeUnitAt(offset) != 0xFFFC) continue;
        inlineEmbeds[offset] = embed;
        boundaries
          ..add(offset)
          ..add(offset + 1);
      }
    }

    final sorted = boundaries.toList()..sort();
    final spans = <InlineSpan>[];
    for (var index = 0; index < sorted.length - 1; index++) {
      final start = sorted[index];
      final end = sorted[index + 1];
      if (end <= start) continue;
      final footnoteToken = footnotesByStart[start];
      if (footnoteToken != null && end == footnoteToken.end) {
        final number = footnoteToken.isInline
            ? widget.inlineFootnoteNumbers['${widget.block.id}:$start']
            : widget.footnoteNumbers[footnoteToken.content.trim()];
        spans.add(
          WidgetSpan(
            alignment: PlaceholderAlignment.aboveBaseline,
            baseline: TextBaseline.alphabetic,
            child: Transform.translate(
              offset: const Offset(0, -4),
              child: Text(
                number?.toString() ?? '?',
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: Theme.of(context).colorScheme.primary,
                  fontWeight: FontWeight.w800,
                  fontSize: 10,
                ),
              ),
            ),
          ),
        );
        continue;
      }

      final inlineBlock = inlineEmbeds[start];
      if (inlineBlock != null && end == start + 1) {
        spans.add(
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: _InlineReadingMedia(
              block: inlineBlock,
              onOpenImage: widget.onOpenImage,
              onOpenAttachment: widget.onOpenAttachment,
            ),
          ),
        );
        continue;
      }

      final active = marks
          .where((mark) {
            final markStart =
                int.tryParse(mark['start']?.toString() ?? '') ?? -1;
            final markEnd = int.tryParse(mark['end']?.toString() ?? '') ?? -1;
            return markStart <= start && markEnd >= end;
          })
          .toList(growable: false);
      var style =
          widget.style ??
          Theme.of(context).textTheme.bodyLarge ??
          const TextStyle(fontSize: 16);
      String? link;
      String? script;
      var highlighted = false;
      var inlineCode = false;
      var hasStrike = false;
      var hasUnderline = false;
      for (final mark in active) {
        if (mark['bold'] == true)
          style = style.copyWith(fontWeight: FontWeight.w700);
        if (mark['italic'] == true)
          style = style.copyWith(fontStyle: FontStyle.italic);
        hasStrike = hasStrike || mark['strikethrough'] == true;
        hasUnderline = hasUnderline || mark['underline'] == true;
        highlighted = highlighted || mark['highlight'] == true;
        inlineCode = inlineCode || mark['inline_code'] == true;
        final candidateScript = mark['script']?.toString();
        if (candidateScript == 'super' || candidateScript == 'sub') {
          script ??= candidateScript;
        }
        final candidate = mark['link']?.toString();
        if (candidate != null && candidate.isNotEmpty) link ??= candidate;
      }
      if (inlineCode) {
        style = style.copyWith(
          fontFamily: 'monospace',
          backgroundColor: Theme.of(context)
              .colorScheme
              .surfaceContainerHighest,
        );
      }
      if (highlighted && !inlineCode) {
        style = style.copyWith(
          backgroundColor: NoteDocumentPresentation.highlightColor,
        );
      }
      final decorations = <TextDecoration>[
        if (style.decoration != null) style.decoration!,
        if (hasStrike) TextDecoration.lineThrough,
        if (hasUnderline || link != null) TextDecoration.underline,
      ];
      if (decorations.isNotEmpty) {
        style = style.copyWith(decoration: TextDecoration.combine(decorations));
      }
      if (link != null) {
        style = style.copyWith(color: Theme.of(context).colorScheme.primary);
      }
      TapGestureRecognizer? recognizer;
      if (script == null && link != null && widget.onLaunchUrl != null) {
        final target = link;
        recognizer = TapGestureRecognizer()
          ..onTap = () => unawaited(widget.onLaunchUrl!(target));
        _recognizers.add(recognizer);
      }
      final segment = text.substring(start, end);
      if (script != null) {
        final baseSize = style.fontSize ?? 16.0;
        final scriptText = Text(
          segment,
          style: style.copyWith(fontSize: baseSize * .72, height: 1),
        );
        spans.add(
          WidgetSpan(
            alignment: PlaceholderAlignment.aboveBaseline,
            baseline: TextBaseline.alphabetic,
            child: Transform.translate(
              offset: Offset(0, script == 'super' ? -4 : 3),
              child: link == null
                  ? scriptText
                  : GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onTap: widget.onLaunchUrl == null
                          ? null
                          : () => unawaited(widget.onLaunchUrl!(link!)),
                      child: scriptText,
                    ),
            ),
          ),
        );
      } else {
        spans.add(
          TextSpan(text: segment, style: style, recognizer: recognizer),
        );
      }
    }

    return TextSpan(children: spans, style: widget.style);
  }

  @override
  Widget build(BuildContext context) {
    final rawText = widget.block.data['text']?.toString() ?? '';
    final commentResult = NoteMarkdownExtensions.stripComments(rawText);
    final visibleText = commentResult.text;
    // Zero-width placeholders preserve stored Quill offsets, but a comment-only
    // block should not leave an otherwise empty line in Reading View.
    final hasVisibleText = visibleText
        .replaceAll('\u200B', '')
        .trim()
        .isNotEmpty;
    if (!hasVisibleText && !commentResult.hasUnclosedComment) {
      return const SizedBox.shrink();
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (hasVisibleText)
          Text.rich(
            _composeSpan(context),
            key: ValueKey('note-reading-rich-text-${widget.block.id}'),
            textDirection: resolveNoteTextDirection(
              visibleText,
              fallback: widget.isArabic ? TextDirection.rtl : TextDirection.ltr,
              preference: noteTextDirectionPreferenceFromValue(
                widget.block.data['text_direction'],
              ),
            ),
            style:
                widget.style ??
                Theme.of(context).textTheme.bodyLarge
                    ?.copyWith(height: NoteDocumentPresentation.bodyLineHeight),
          ),
        if (commentResult.hasUnclosedComment)
          Padding(
            padding: const EdgeInsets.only(top: 5),
            child: Text(
              widget.isArabic
                  ? 'تعليق Obsidian غير مغلق؛ أُخفيت بقية الملاحظة في وضع القراءة.'
                  : 'Unclosed Obsidian comment: the remaining note content is hidden in Reading View.',
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: Theme.of(context).colorScheme.error),
            ),
          ),
      ],
    );
  }
}

class _InlineReadingMedia extends StatelessWidget {
  const _InlineReadingMedia({
    required this.block,
    this.onOpenImage,
    this.onOpenAttachment,
  });

  final NoteBlock block;
  final NoteReadingBlockAction? onOpenImage;
  final NoteReadingBlockAction? onOpenAttachment;

  @override
  Widget build(BuildContext context) {
    final path = NoteFileStore.existingPath(
      block.data['local_path']?.toString(),
    );
    if (block.type == 'image' ||
        _isImageMime(block.data['mime_type']?.toString())) {
      if (path == null)
        return _inlineMissing(context, Icons.broken_image_outlined);
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3),
        child: GestureDetector(
          onTap: onOpenImage == null
              ? null
              : () => unawaited(onOpenImage!(block)),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(7),
            child: Image.file(
              File(path),
              width: 92,
              height: 54,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) =>
                  _inlineMissing(context, Icons.broken_image_outlined),
            ),
          ),
        ),
      );
    }
    final colors = Theme.of(context).colorScheme;
    final label = block.data['file_name']?.toString().trim() ?? '';
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 3),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(7),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(7),
        onTap: path == null || onOpenAttachment == null
            ? null
            : () => unawaited(onOpenAttachment!(block)),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.attach_file_rounded,
                size: 15,
                color: colors.onSurfaceVariant,
              ),
              if (label.isNotEmpty) ...[
                const SizedBox(width: 4),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 120),
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _inlineMissing(BuildContext context, IconData icon) => Container(
    width: 54,
    height: 34,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(7),
    ),
    child: Icon(icon, size: 18),
  );
}

class _CodeReadingBlock extends StatelessWidget {
  const _CodeReadingBlock({required this.block});
  final NoteBlock block;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final language = block.data['code_language']?.toString().trim() ?? '';
    final source = block.data['text']?.toString() ?? '';
    return Container(
      width: double.infinity,
      padding: const EdgeInsetsDirectional.fromSTEB(13, 10, 13, 12),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest.withValues(alpha: .62),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colors.outlineVariant.withValues(alpha: .6)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (language.isNotEmpty) ...[
            Text(
              language,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: colors.primary,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 7),
          ],
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SelectableText(
              source,
              textDirection: TextDirection.ltr,
              style: TextStyle(
                fontFamily: 'monospace',
                fontSize: 13,
                height: 1.55,
                color: colors.onSurface,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TableReadingBlock extends StatelessWidget {
  const _TableReadingBlock({required this.block, required this.isArabic});
  final NoteBlock block;
  final bool isArabic;

  TextAlign _alignmentForColumn(int column) {
    final raw = block.data['table_alignments'];
    if (raw is! List || column < 0 || column >= raw.length) {
      return TextAlign.start;
    }
    return switch (raw[column]?.toString().toLowerCase()) {
      'left' => TextAlign.left,
      'center' => TextAlign.center,
      'right' => TextAlign.right,
      _ => TextAlign.start,
    };
  }

  @override
  Widget build(BuildContext context) {
    final rows = NoteTableModel.normalize(block.data['table_rows']);
    final colors = Theme.of(context).colorScheme;
    final hasHeader = block.data['table_has_header'] == true;
    final storedDirection = block.data['table_direction']
        ?.toString()
        .toLowerCase();
    final tableDirection = storedDirection == 'rtl'
        ? TextDirection.rtl
        : storedDirection == 'ltr'
        ? TextDirection.ltr
        : (isArabic ? TextDirection.rtl : TextDirection.ltr);

    return Directionality(
      textDirection: tableDirection,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 320),
          child: Table(
            textDirection: tableDirection,
            defaultVerticalAlignment: TableCellVerticalAlignment.top,
            border: TableBorder.all(
              color: colors.outlineVariant.withValues(alpha: .7),
              width: .8,
            ),
            children: [
              for (var rowIndex = 0; rowIndex < rows.length; rowIndex++)
                TableRow(
                  decoration: hasHeader && rowIndex == 0
                      ? BoxDecoration(color: colors.surfaceContainerHighest)
                      : null,
                  children: [
                    for (
                      var column = 0;
                      column < rows[rowIndex].length;
                      column++
                    )
                      Padding(
                        padding: const EdgeInsets.all(9),
                        child: Text(
                          rows[rowIndex][column],
                          key: ValueKey(
                            'note-reading-table-cell-${block.id}-$rowIndex-$column',
                          ),
                          textAlign: _alignmentForColumn(column),
                          textDirection: resolveNoteTextDirection(
                            rows[rowIndex][column],
                            fallback: tableDirection,
                          ),
                          style: TextStyle(
                            fontWeight: hasHeader && rowIndex == 0
                                ? FontWeight.w700
                                : FontWeight.normal,
                            height: 1.45,
                          ),
                        ),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ToggleReadingBlock extends StatefulWidget {
  const _ToggleReadingBlock({required this.block, required this.isArabic});
  final NoteBlock block;
  final bool isArabic;

  @override
  State<_ToggleReadingBlock> createState() => _ToggleReadingBlockState();
}

class _ToggleReadingBlockState extends State<_ToggleReadingBlock> {
  late bool _expanded;

  @override
  void initState() {
    super.initState();
    _expanded = widget.block.data['collapsed'] != true;
  }

  @override
  void didUpdateWidget(covariant _ToggleReadingBlock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.block.data['collapsed'] != widget.block.data['collapsed']) {
      _expanded = widget.block.data['collapsed'] != true;
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final title = widget.block.data['text']?.toString().trim() ?? '';
    final body = widget.block.data['toggle_body']?.toString() ?? '';
    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: colors.outlineVariant),
        borderRadius: BorderRadius.circular(11),
      ),
      child: Column(
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(11),
            onTap: () => setState(() => _expanded = !_expanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      title.isEmpty
                          ? (widget.isArabic ? 'تفاصيل' : 'Details')
                          : title,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                  Icon(
                    _expanded
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    color: colors.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
          if (_expanded && body.trim().isNotEmpty)
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(12, 0, 12, 12),
              child: Text(
                body,
                style: const TextStyle(
                  height: NoteDocumentPresentation.bodyLineHeight,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _ImageReadingBlock extends StatelessWidget {
  const _ImageReadingBlock({
    required this.block,
    required this.isArabic,
    this.onOpen,
  });
  final NoteBlock block;
  final bool isArabic;
  final NoteReadingBlockAction? onOpen;

  @override
  Widget build(BuildContext context) {
    final path = NoteFileStore.existingPath(
      block.data['local_path']?.toString(),
    );
    final width = (MediaQuery.sizeOf(context).width - 48)
        .clamp(1.0, 1200.0)
        .toDouble();
    final rawWidth = (block.data['canvas_width'] as num?)?.toDouble();
    final targetWidth = rawWidth == null
        ? width
        : rawWidth.clamp(1.0, width).toDouble();
    final colors = Theme.of(context).colorScheme;
    if (path == null) {
      return _MissingMediaCard(
        label: block.data['file_name']?.toString() ?? '',
        isImage: true,
        isArabic: isArabic,
      );
    }
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: width),
        child: GestureDetector(
          onTap: onOpen == null ? null : () => unawaited(onOpen!(block)),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Container(
              color: colors.surfaceContainerHighest.withValues(alpha: .35),
              child: Image.file(
                File(path),
                width: targetWidth,
                fit: BoxFit.contain,
                errorBuilder: (_, __, ___) => _MissingMediaCard(
                  label: path.split(Platform.pathSeparator).last,
                  isImage: true,
                  isArabic: isArabic,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FileReadingBlock extends StatelessWidget {
  const _FileReadingBlock({
    required this.block,
    required this.isArabic,
    this.onOpen,
  });
  final NoteBlock block;
  final bool isArabic;
  final NoteReadingBlockAction? onOpen;

  @override
  Widget build(BuildContext context) {
    final name = block.data['file_name']?.toString().trim().isNotEmpty == true
        ? block.data['file_name'].toString()
        : (block.data['local_path']
                  ?.toString()
                  .split(Platform.pathSeparator)
                  .last ??
              '');
    final exists =
        NoteFileStore.existingPath(block.data['local_path']?.toString()) !=
        null;
    final size = int.tryParse(block.data['size_bytes']?.toString() ?? '');
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.surfaceContainerHighest.withValues(alpha: .42),
      borderRadius: BorderRadius.circular(11),
      child: InkWell(
        borderRadius: BorderRadius.circular(11),
        onTap: exists && onOpen != null
            ? () => unawaited(onOpen!(block))
            : null,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Icon(
                exists
                    ? Icons.insert_drive_file_outlined
                    : Icons.file_present_outlined,
                color: colors.primary,
                size: 28,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name.isEmpty ? (isArabic ? 'مرفق' : 'Attachment') : name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      !exists
                          ? (isArabic
                                ? 'الملف غير متاح على هذا الجهاز'
                                : 'File unavailable on this device')
                          : (size == null
                                ? (isArabic ? 'اضغط للفتح' : 'Tap to open')
                                : _formatBytes(size)),
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(color: colors.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              Icon(
                exists
                    ? Icons.open_in_new_rounded
                    : Icons.warning_amber_rounded,
                size: 18,
                color: colors.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LinkReadingBlock extends StatelessWidget {
  const _LinkReadingBlock({required this.block, this.onOpen});
  final NoteBlock block;
  final NoteReadingBlockAction? onOpen;

  @override
  Widget build(BuildContext context) {
    final data = block.data;
    final title = data['text']?.toString().trim().isNotEmpty == true
        ? data['text'].toString()
        : data['url']?.toString() ?? '';
    final url = data['url']?.toString() ?? '';
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.surfaceContainerHighest.withValues(alpha: .4),
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onOpen == null ? null : () => unawaited(onOpen!(block)),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Icon(Icons.link_rounded, color: colors.primary),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        color: colors.primary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (url.isNotEmpty)
                      Text(
                        url,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(color: colors.onSurfaceVariant),
                      ),
                  ],
                ),
              ),
              const Icon(Icons.open_in_new_rounded, size: 17),
            ],
          ),
        ),
      ),
    );
  }
}

class _PageLinkReadingBlock extends StatelessWidget {
  const _PageLinkReadingBlock({
    required this.block,
    required this.onOpen,
    required this.isArabic,
  });
  final NoteBlock block;
  final NoteReadingBlockAction? onOpen;
  final bool isArabic;

  @override
  Widget build(BuildContext context) {
    final data = block.data;
    final title = data['text']?.toString().trim().isNotEmpty == true
        ? data['text'].toString()
        : data['target_page_title']?.toString() ??
              (isArabic ? 'صفحة مرتبطة' : 'Linked note');
    final missing =
        data['missing_target'] == true ||
        (data['target_page_id']?.toString().isEmpty ?? true);
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.secondaryContainer.withValues(alpha: .4),
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onOpen == null ? null : () => unawaited(onOpen!(block)),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Icon(
                block.type == 'note_embed'
                    ? Icons.notes_rounded
                    : Icons.article_outlined,
                color: colors.primary,
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        color: colors.primary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (missing)
                      Text(
                        isArabic
                            ? 'الرابط لم يُحل بعد'
                            : 'Link has not been resolved yet',
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(color: colors.onSurfaceVariant),
                      ),
                  ],
                ),
              ),
              const Icon(Icons.arrow_forward_rounded, size: 17),
            ],
          ),
        ),
      ),
    );
  }
}

class _EmbeddedNoteReadingBlock extends StatefulWidget {
  const _EmbeddedNoteReadingBlock({
    required this.block,
    required this.isArabic,
    required this.depth,
    this.onOpenPageLink,
    this.onOpenExternalLink,
    this.onOpenAttachment,
    this.onOpenImage,
    this.onLaunchUrl,
  });

  final NoteBlock block;
  final bool isArabic;
  final int depth;
  final NoteReadingBlockAction? onOpenPageLink;
  final NoteReadingBlockAction? onOpenExternalLink;
  final NoteReadingBlockAction? onOpenAttachment;
  final NoteReadingBlockAction? onOpenImage;
  final NoteReadingUrlAction? onLaunchUrl;

  @override
  State<_EmbeddedNoteReadingBlock> createState() =>
      _EmbeddedNoteReadingBlockState();
}

class _EmbeddedNoteReadingBlockState extends State<_EmbeddedNoteReadingBlock> {
  final NotesRepository _repository = NotesRepository();
  late Future<_EmbeddedNoteContent?> _contentFuture;

  String get _targetId =>
      widget.block.data['target_page_id']?.toString().trim() ?? '';

  @override
  void initState() {
    super.initState();
    _contentFuture = _loadContent();
  }

  @override
  void didUpdateWidget(covariant _EmbeddedNoteReadingBlock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.block.data['target_page_id'] !=
        widget.block.data['target_page_id']) {
      _contentFuture = _loadContent();
    }
  }

  Future<_EmbeddedNoteContent?> _loadContent() async {
    final id = _targetId;
    if (id.isEmpty) return null;
    final page = await _repository.getPageById(id);
    if (page == null) return null;
    return _EmbeddedNoteContent(
      page: page,
      document: const NoteMarkdownEngine().parse(page.contentMd),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return FutureBuilder<_EmbeddedNoteContent?>(
      future: _contentFuture,
      builder: (context, snapshot) {
        final content = snapshot.data;
        if (snapshot.connectionState != ConnectionState.done) {
          return Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: colors.surfaceContainerHighest.withValues(alpha: .35),
              borderRadius: BorderRadius.circular(11),
            ),
            child: const Center(
              child: SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          );
        }
        if (snapshot.hasError || content == null) {
          return _PageLinkReadingBlock(
            block: widget.block,
            onOpen: widget.onOpenPageLink,
            isArabic: widget.isArabic,
          );
        }

        final document = content.document;
        return Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: colors.surfaceContainerHighest.withValues(alpha: .28),
            border: Border.all(
              color: colors.outlineVariant.withValues(alpha: .8),
            ),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.notes_rounded, color: colors.primary, size: 19),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      content.page.title.isEmpty
                          ? (widget.isArabic ? 'ملاحظة مضمنة' : 'Embedded note')
                          : content.page.title,
                      style: TextStyle(
                        color: colors.primary,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: widget.isArabic ? 'فتح الملاحظة' : 'Open note',
                    visualDensity: VisualDensity.compact,
                    onPressed: widget.onOpenPageLink == null
                        ? null
                        : () => unawaited(widget.onOpenPageLink!(widget.block)),
                    icon: const Icon(Icons.open_in_new_rounded, size: 17),
                  ),
                ],
              ),
              if ((content.page.summary ?? '').trim().isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    content.page.summary!,
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: colors.onSurfaceVariant, height: 1.4),
                  ),
                ),
              if (document.blocks.isEmpty)
                Text(
                  widget.isArabic ? 'لا يوجد محتوى.' : 'No content.',
                  style: Theme.of(context).textTheme.bodySmall,
                )
              else
                NoteMarkdownView(
                  document: document,
                  currentNoteId: content.page.id,
                ),
            ],
          ),
        );
      },
    );
  }
}

class _EmbeddedNoteContent {
  const _EmbeddedNoteContent({required this.page, required this.document});

  final NotePage page;
  final NoteMarkdownDocument document;
}

class _CalloutReadingBlock extends StatefulWidget {
  const _CalloutReadingBlock({
    required this.block,
    required this.isArabic,
    this.onLaunchUrl,
    this.onOpenImage,
    this.onOpenAttachment,
  });
  final NoteBlock block;
  final bool isArabic;
  final NoteReadingUrlAction? onLaunchUrl;
  final NoteReadingBlockAction? onOpenImage;
  final NoteReadingBlockAction? onOpenAttachment;

  @override
  State<_CalloutReadingBlock> createState() => _CalloutReadingBlockState();
}

class _CalloutReadingBlockState extends State<_CalloutReadingBlock> {
  late bool _expanded;

  @override
  void initState() {
    super.initState();
    _expanded = widget.block.data['collapsed'] != true;
  }

  @override
  void didUpdateWidget(covariant _CalloutReadingBlock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.block.data['collapsed'] != widget.block.data['collapsed']) {
      _expanded = widget.block.data['collapsed'] != true;
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.block.data;
    final type = (data['callout_type']?.toString().trim().isNotEmpty ?? false)
        ? data['callout_type'].toString().trim().toLowerCase()
        : 'note';
    final foldable = data['callout_foldable'] == true;
    final title = data['callout_title']?.toString().trim().isNotEmpty == true
        ? data['callout_title'].toString().trim()
        : _calloutTitle(type, widget.isArabic);
    final accent = _calloutAccent(type, Theme.of(context).colorScheme);
    final colors = Theme.of(context).colorScheme;
    final iconKey = data['callout_icon']?.toString().trim().isNotEmpty == true
        ? data['callout_icon'].toString().trim()
        : type;

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 4),
      padding: const EdgeInsetsDirectional.fromSTEB(10, 4, 4, 4),
      decoration: BoxDecoration(
        color: Colors.transparent,
        border: BorderDirectional(start: BorderSide(color: accent, width: 2)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: foldable
                ? () => setState(() => _expanded = !_expanded)
                : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  Icon(_calloutIcon(iconKey), color: accent, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      title,
                      style: TextStyle(
                        color: accent,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  if (foldable)
                    Icon(
                      _expanded
                          ? Icons.expand_less_rounded
                          : Icons.expand_more_rounded,
                      color: accent,
                      size: 19,
                    ),
                ],
              ),
            ),
          ),
          if (_expanded)
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(26, 0, 0, 4),
              child: _ReadingTextBlock(
                block: widget.block,
                isArabic: widget.isArabic,
                onLaunchUrl: widget.onLaunchUrl,
                onOpenImage: widget.onOpenImage,
                onOpenAttachment: widget.onOpenAttachment,
                style: TextStyle(
                  color: colors.onSurface,
                  height: NoteDocumentPresentation.bodyLineHeight,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _MathReadingBlock extends StatelessWidget {
  const _MathReadingBlock({required this.block, required this.isArabic});
  final NoteBlock block;
  final bool isArabic;

  @override
  Widget build(BuildContext context) {
    final latex =
        block.data['latex']?.toString() ?? block.data['text']?.toString() ?? '';
    if (latex.trim().isEmpty) return const SizedBox.shrink();
    return Directionality(
      textDirection: TextDirection.ltr,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Center(
          child: Math.tex(
            latex,
            mathStyle: MathStyle.text,
            textStyle: Theme.of(context).textTheme.bodyMedium
                ?.copyWith(color: Theme.of(context).colorScheme.onSurface),
            onErrorFallback: (error) => SelectableText(
              isArabic
                  ? 'تعذر عرض المعادلة: ${error.messageWithType}'
                  : 'Unable to render equation: ${error.messageWithType}',
              textDirection: TextDirection.ltr,
            ),
          ),
        ),
      ),
    );
  }
}

class _DiagramReadingBlock extends StatelessWidget {
  const _DiagramReadingBlock({required this.block, required this.isArabic});
  final NoteBlock block;
  final bool isArabic;

  @override
  Widget build(BuildContext context) {
    final source =
        block.data['source']?.toString() ??
        block.data['text']?.toString() ??
        '';
    if (source.trim().isEmpty) {
      return Text(isArabic ? 'مصدر المخطط فارغ.' : 'Diagram source is empty.');
    }
    return SizedBox(
      height: 360,
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: MermaidView(
          source: source,
          theme: MaterialMermaidTheme.fromTheme(Theme.of(context)),
          keepLastGoodSceneOnError: true,
          errorBuilder: (context, error) => Padding(
            padding: const EdgeInsets.all(12),
            child: SelectableText(
              '${isArabic ? 'تعذر عرض المخطط.' : 'Unable to render diagram.'}\n$error',
              textDirection: TextDirection.ltr,
            ),
          ),
        ),
      ),
    );
  }
}

class _PropertiesReadingBlock extends StatelessWidget {
  const _PropertiesReadingBlock({required this.block, required this.isArabic});
  final NoteBlock block;
  final bool isArabic;

  @override
  Widget build(BuildContext context) {
    final raw = block.data['properties'];
    final properties = raw is Map
        ? raw.map((key, value) => MapEntry(key.toString(), value))
        : <String, dynamic>{};
    if (properties.isEmpty) {
      final source =
          block.data['properties_source']?.toString() ??
          block.data['text']?.toString() ??
          '';
      return source.isEmpty
          ? const SizedBox.shrink()
          : _RawMarkdownReadingBlock(block: block);
    }
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest.withValues(alpha: .35),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        children: [
          for (final entry in properties.entries)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 104,
                    child: Text(
                      entry.key,
                      style: TextStyle(
                        color: colors.primary,
                        fontWeight: FontWeight.w700,
                      ),
                      textDirection: TextDirection.ltr,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: entry.value is bool
                        ? Row(
                            children: [
                              Icon(
                                entry.value == true
                                    ? Icons.check_circle_rounded
                                    : Icons.cancel_outlined,
                                size: 17,
                                color: entry.value == true
                                    ? colors.primary
                                    : colors.onSurfaceVariant,
                              ),
                              const SizedBox(width: 5),
                              Text(
                                entry.value == true
                                    ? (isArabic ? 'نعم' : 'Yes')
                                    : (isArabic ? 'لا' : 'No'),
                              ),
                            ],
                          )
                        : entry.value is List &&
                              entry.key.toLowerCase() == 'tags'
                        ? Wrap(
                            spacing: 5,
                            runSpacing: 4,
                            children: (entry.value as List)
                                .map(
                                  (tag) => Chip(
                                    label: Text(tag.toString()),
                                    visualDensity: VisualDensity.compact,
                                    materialTapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                    labelStyle: const TextStyle(fontSize: 11),
                                  ),
                                )
                                .toList(growable: false),
                          )
                        : Text(
                            entry.value is List
                                ? (entry.value as List).join(', ')
                                : entry.value?.toString() ?? '—',
                            style: const TextStyle(height: 1.4),
                          ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _TagsReadingBlock extends StatelessWidget {
  const _TagsReadingBlock({required this.block});
  final NoteBlock block;

  @override
  Widget build(BuildContext context) {
    final raw = block.data['tags'];
    final tags = raw is List
        ? raw.map((value) => value.toString()).toList(growable: false)
        : <String>[];
    if (tags.isEmpty) return const SizedBox.shrink();
    return Wrap(
      spacing: 7,
      runSpacing: 7,
      children: [
        for (final tag in tags)
          Chip(
            avatar: const Icon(Icons.tag_rounded, size: 15),
            label: Text(tag),
            visualDensity: VisualDensity.compact,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
      ],
    );
  }
}

class _RawMarkdownReadingBlock extends StatelessWidget {
  const _RawMarkdownReadingBlock({required this.block});
  final NoteBlock block;

  @override
  Widget build(BuildContext context) {
    final raw =
        block.data['source']?.toString() ??
        block.data['text']?.toString() ??
        '';
    final stripped = NoteMarkdownExtensions.stripComments(raw);
    final visible = stripped.text;
    if (visible.trim().isEmpty && !stripped.hasUnclosedComment) {
      return const SizedBox.shrink();
    }
    final colors = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest.withValues(alpha: .46),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (visible.trim().isNotEmpty)
            SelectableText(
              visible,
              textDirection: TextDirection.ltr,
              style: const TextStyle(
                fontFamily: 'monospace',
                height: 1.5,
                fontSize: 13,
              ),
            ),
          if (stripped.hasUnclosedComment) ...[
            if (visible.trim().isNotEmpty) const SizedBox(height: 8),
            Row(
              children: [
                Icon(Icons.info_outline_rounded, size: 16, color: colors.error),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Unclosed Obsidian comment: the remaining source is hidden in Reading View.',
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: colors.error),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _UnknownReadingBlock extends StatelessWidget {
  const _UnknownReadingBlock({required this.block, required this.isArabic});
  final NoteBlock block;
  final bool isArabic;

  @override
  Widget build(BuildContext context) {
    final label = block.type.trim().isEmpty ? 'unknown' : block.type;
    return Container(
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(9),
      ),
      child: Row(
        children: [
          const Icon(Icons.extension_outlined, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              isArabic
                  ? 'نوع محتوى غير مدعوم: $label'
                  : 'Unsupported note block: $label',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ],
      ),
    );
  }
}

class _MissingMediaCard extends StatelessWidget {
  const _MissingMediaCard({
    required this.label,
    required this.isImage,
    required this.isArabic,
  });
  final String label;
  final bool isImage;
  final bool isArabic;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest.withValues(alpha: .4),
        borderRadius: BorderRadius.circular(11),
      ),
      child: Row(
        children: [
          Icon(
            isImage ? Icons.broken_image_outlined : Icons.file_present_outlined,
            color: colors.onSurfaceVariant,
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              label.isEmpty
                  ? (isArabic
                        ? 'الملف غير متاح على هذا الجهاز'
                        : 'Media unavailable on this device')
                  : (isArabic
                        ? '$label — غير متاح على هذا الجهاز'
                        : '$label — unavailable on this device'),
              style: TextStyle(color: colors.onSurfaceVariant),
            ),
          ),
        ],
      ),
    );
  }
}

int _indent(NoteBlock block) {
  final value =
      (block.data['indent_level'] as num?)?.toInt() ??
      (block.data['indent'] as num?)?.toInt() ??
      0;
  return value.clamp(0, 8).toInt();
}

bool _asBool(Object? value) => value == true || value == 1 || value == '1';

bool _isImageMime(String? value) =>
    value?.toLowerCase().startsWith('image/') ?? false;

String _formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

String _calloutTitle(String type, bool isArabic) {
  if (!isArabic) return type.toUpperCase();
  return switch (type) {
    'note' || 'info' => 'ملاحظة',
    'abstract' || 'summary' || 'tldr' => 'ملخص',
    'todo' => 'للتنفيذ',
    'tip' || 'hint' => 'نصيحة',
    'important' => 'مهم',
    'success' || 'check' || 'done' => 'نجاح',
    'question' || 'help' || 'faq' => 'سؤال',
    'warning' || 'caution' || 'attention' => 'تحذير',
    'failure' || 'fail' || 'missing' => 'إخفاق',
    'danger' || 'error' || 'bug' => 'خطر',
    'example' => 'مثال',
    'quote' || 'cite' => 'اقتباس',
    _ => type.toUpperCase(),
  };
}

Color _calloutAccent(String type, ColorScheme colors) {
  final dark = colors.brightness == Brightness.dark;
  return switch (type) {
    'note' || 'info' => colors.primary,
    'abstract' || 'summary' || 'tldr' => colors.secondary,
    'todo' => colors.tertiary,
    'tip' || 'hint' => dark ? Colors.teal.shade200 : Colors.teal.shade800,
    'important' =>
      dark ? Colors.deepOrange.shade200 : Colors.deepOrange.shade800,
    'success' ||
    'check' ||
    'done' => dark ? Colors.green.shade200 : Colors.green.shade800,
    'question' ||
    'help' ||
    'faq' => dark ? Colors.deepPurple.shade200 : Colors.deepPurple.shade800,
    'warning' ||
    'caution' ||
    'attention' => dark ? Colors.orange.shade200 : Colors.orange.shade800,
    'failure' ||
    'fail' ||
    'missing' ||
    'danger' ||
    'error' ||
    'bug' => colors.error,
    'example' => dark ? Colors.indigo.shade200 : Colors.indigo.shade800,
    'quote' ||
    'cite' => dark ? Colors.blueGrey.shade200 : Colors.blueGrey.shade800,
    _ => colors.primary,
  };
}

IconData _calloutIcon(String type) => switch (type) {
  'warning' ||
  'caution' ||
  'attention' ||
  'danger' ||
  'error' ||
  'failure' ||
  'fail' ||
  'bug' => Icons.warning_amber_rounded,
  'tip' || 'hint' => Icons.lightbulb_outline_rounded,
  'success' || 'check' || 'done' => Icons.check_circle_outline_rounded,
  'question' || 'help' || 'faq' => Icons.help_outline_rounded,
  'important' => Icons.priority_high_rounded,
  'example' => Icons.science_outlined,
  _ => Icons.info_outline_rounded,
};
