import 'package:flutter/material.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:mermaid_flutter/mermaid_flutter.dart';

import 'note_markdown_ast.dart';
import 'note_markdown_safety.dart';

typedef NoteMarkdownReferenceAction = void Function(
  NoteMarkdownReference reference,
);

/// Optional Phase 7 resolver boundary. Phase 3 itself never opens a file path.
typedef NoteMarkdownAttachmentBuilder = Widget Function(
  BuildContext context,
  NoteMarkdownReference reference,
);

typedef NoteMarkdownEmbedBuilder = Widget Function(
  BuildContext context,
  NoteMarkdownReference reference,
  List<String> recursionStack,
  int depth,
);

/// Read-only Flutter renderer for the ephemeral NoteMarkdownDocument AST.
///
/// The widget does not parse source, rewrite Markdown, fetch remote resources,
/// open local paths, or mutate the source document.
class NoteMarkdownView extends StatelessWidget {
  const NoteMarkdownView({
    super.key,
    required this.document,
    this.onOpenReference,
    this.attachmentBuilder,
    this.embedBuilder,
    this.currentNoteId = '',
    this.recursionStack = const [],
    this.embedDepth = 0,
    this.maxEmbedDepth = 4,
  });

  final NoteMarkdownDocument document;
  final NoteMarkdownReferenceAction? onOpenReference;
  final NoteMarkdownAttachmentBuilder? attachmentBuilder;
  final NoteMarkdownEmbedBuilder? embedBuilder;
  final String currentNoteId;
  final List<String> recursionStack;
  final int embedDepth;
  final int maxEmbedDepth;

  @override
  Widget build(BuildContext context) {
    final stack = <String>[
      ...recursionStack,
      if (currentNoteId.isNotEmpty && !recursionStack.contains(currentNoteId))
        currentNoteId,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var index = 0; index < document.blocks.length; index++)
          Padding(
            key: document.blocks[index].type == NoteMarkdownNodeType.toggle
                ? ValueKey<String>(_toggleWidgetKey(document.blocks, index))
                : null,
            padding: const EdgeInsets.only(bottom: 8),
            child: _buildBlock(context, document.blocks[index], stack),
          ),
      ],
    );
  }

  Widget _buildBlock(
    BuildContext context,
    NoteMarkdownNode node,
    List<String> stack,
  ) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    switch (node.type) {
      case NoteMarkdownNodeType.paragraph:
        if (_isVisuallyEmpty(node)) return const SizedBox.shrink();
        return Directionality(
          textDirection: _directionFor(_plain(node)),
          child: Text.rich(
            TextSpan(children: _inlineSpans(context, node.children, stack)),
            style: theme.textTheme.bodyMedium,
          ),
        );
      case NoteMarkdownNodeType.heading:
        final base =
            theme.textTheme.headlineSmall ?? const TextStyle(fontSize: 22);
        final sizes = <double>[30, 26, 23, 20, 18, 16];
        final size = sizes[(node.level - 1).clamp(0, 5)];
        return Semantics(
          header: true,
          child: Directionality(
            textDirection: _directionFor(_plain(node)),
            child: Text.rich(
              TextSpan(children: _inlineSpans(context, node.children, stack)),
              style: base.copyWith(
                fontSize: size,
                fontWeight: FontWeight.w700,
                color: colors.onSurface,
              ),
            ),
          ),
        );
      case NoteMarkdownNodeType.blockquote:
        return Container(
          width: double.infinity,
          padding: const EdgeInsetsDirectional.only(
            start: 12,
            top: 5,
            bottom: 5,
          ),
          decoration: BoxDecoration(
            border: BorderDirectional(
              start: BorderSide(color: colors.outlineVariant, width: 3),
            ),
          ),
          child: _buildBlocks(context, node.children, stack),
        );
      case NoteMarkdownNodeType.callout:
        return _buildCallout(context, node, stack);
      case NoteMarkdownNodeType.toggle:
        return Container(
          decoration: BoxDecoration(
            border: Border.all(color: colors.outlineVariant),
            borderRadius: BorderRadius.circular(10),
          ),
          child: ExpansionTile(
            initiallyExpanded: node.initiallyExpanded,
            title: Text(node.title.isEmpty ? 'Details' : node.title),
            childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            children: [_buildBlocks(context, node.children, stack)],
          ),
        );
      case NoteMarkdownNodeType.unorderedList:
      case NoteMarkdownNodeType.orderedList:
        return _buildList(
          context,
          node,
          stack,
          ordered: node.type == NoteMarkdownNodeType.orderedList,
        );
      case NoteMarkdownNodeType.listItem:
        return _buildBlocks(context, node.children, stack);
      case NoteMarkdownNodeType.codeBlock:
        return _buildCode(context, node.text);
      case NoteMarkdownNodeType.mathBlock:
        return _buildMath(context, node.text);
      case NoteMarkdownNodeType.mermaidBlock:
        return _buildMermaid(context, node.text);
      case NoteMarkdownNodeType.table:
        return _buildTable(context, node, stack);
      case NoteMarkdownNodeType.tableRow:
        return _buildTableRow(context, node, stack);
      case NoteMarkdownNodeType.tableCell:
        return _buildBlocks(context, node.children, stack);
      case NoteMarkdownNodeType.thematicBreak:
        return const Divider(height: 18);
      case NoteMarkdownNodeType.footnoteDefinition:
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.all(9),
          decoration: BoxDecoration(
            color: colors.surfaceContainerHighest.withValues(alpha: .35),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: '[^' + node.referenceId + '] ',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                ..._inlineSpans(context, node.children, stack),
              ],
            ),
          ),
        );
      case NoteMarkdownNodeType.rawHtml:
        final source = node.rawSource.isNotEmpty ? node.rawSource : node.text;
        return SelectableText(
          source,
          style: theme.textTheme.bodySmall?.copyWith(
            fontFamily: 'monospace',
            color: colors.onSurfaceVariant,
          ),
        );
      case NoteMarkdownNodeType.document:
      case NoteMarkdownNodeType.unknown:
        if (node.children.isNotEmpty) {
          return _buildBlocks(context, node.children, stack);
        }
        final source = node.rawSource.isNotEmpty ? node.rawSource : node.text;
        return source.isEmpty
            ? const SizedBox.shrink()
            : SelectableText(source);
      default:
        return Text.rich(
          TextSpan(children: _inlineSpans(context, [node], stack)),
        );
    }
  }

  Widget _buildBlocks(
    BuildContext context,
    List<NoteMarkdownNode> nodes,
    List<String> stack,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var index = 0; index < nodes.length; index++)
          KeyedSubtree(
            key: nodes[index].type == NoteMarkdownNodeType.toggle
                ? ValueKey<String>(_toggleWidgetKey(nodes, index))
                : null,
            child: _buildBlock(context, nodes[index], stack),
          ),
      ],
    );
  }

  /// Keeps ExpansionTile state attached to its Toggle across document
  /// reparses and body edits. The sibling occurrence disambiguates repeated
  /// summary titles without coupling identity to mutable body source.
  String _toggleWidgetKey(List<NoteMarkdownNode> siblings, int index) {
    final node = siblings[index];
    var occurrence = 0;
    for (var previous = 0; previous < index; previous++) {
      final sibling = siblings[previous];
      if (sibling.type == NoteMarkdownNodeType.toggle &&
          sibling.title == node.title) {
        occurrence++;
      }
    }
    return 'toggle:${node.title}:$occurrence';
  }

  Widget _buildCallout(
    BuildContext context,
    NoteMarkdownNode node,
    List<String> stack,
  ) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final type = node.calloutType.toLowerCase();
    final icon = switch (type) {
      'warning' ||
      'caution' ||
      'danger' ||
      'error' => Icons.warning_amber_rounded,
      'tip' => Icons.lightbulb_outline_rounded,
      'success' => Icons.check_circle_outline_rounded,
      'question' => Icons.help_outline_rounded,
      'important' => Icons.priority_high_rounded,
      'abstract' || 'summary' => Icons.summarize_outlined,
      'example' => Icons.code_rounded,
      _ => Icons.info_outline_rounded,
    };
    final accent = switch (type) {
      'warning' || 'caution' || 'danger' || 'error' => colors.error,
      'success' => Colors.green.shade700,
      'tip' => Colors.teal.shade700,
      'important' => colors.primary,
      _ => colors.secondary,
    };

    final body = Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest.withValues(alpha: .22),
        borderRadius: BorderRadius.circular(9),
        border: BorderDirectional(start: BorderSide(color: accent, width: 3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (node.title.isNotEmpty || node.calloutType.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 7),
              child: Row(
                children: [
                  Icon(icon, size: 18, color: accent),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      node.title.isEmpty ? _calloutLabel(type) : node.title,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: accent,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          _buildBlocks(context, node.children, stack),
        ],
      ),
    );

    if (!node.isCollapsible) return body;
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: accent.withValues(alpha: .35)),
      ),
      child: ExpansionTile(
        initiallyExpanded: node.initiallyExpanded,
        leading: Icon(icon, color: accent),
        title: Text(
          node.title.isEmpty ? _calloutLabel(type) : node.title,
          style: TextStyle(color: accent, fontWeight: FontWeight.w700),
        ),
        childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        children: [_buildBlocks(context, node.children, stack)],
      ),
    );
  }

  String _calloutLabel(String type) {
    if (type.isEmpty) return 'Note';
    return type[0].toUpperCase() + type.substring(1);
  }

  Widget _buildList(
    BuildContext context,
    NoteMarkdownNode node,
    List<String> stack, {
    required bool ordered,
  }) {
    final theme = Theme.of(context);
    final items = node.children
        .where((child) => child.type == NoteMarkdownNodeType.listItem)
        .toList(growable: false);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var index = 0; index < items.length; index++)
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 8, bottom: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 28,
                  child: items[index].checked == null
                      ? Text(
                          ordered
                              ? (node.startNumber + index).toString() + '.'
                              : '•',
                          style: theme.textTheme.bodyMedium,
                          textAlign: TextAlign.end,
                        )
                      : Icon(
                          items[index].checked == true
                              ? Icons.check_box_rounded
                              : Icons.check_box_outline_blank_rounded,
                          size: 18,
                        ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _buildBlocks(context, items[index].children, stack),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildCode(BuildContext context, String source) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest.withValues(alpha: .45),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: SelectableText(
          source,
          style: const TextStyle(
            fontFamily: 'monospace',
            fontSize: 13,
            height: 1.5,
          ),
        ),
      ),
    );
  }

  Widget _buildMath(BuildContext context, String source) {
    final theme = Theme.of(context);
    return Directionality(
      textDirection: TextDirection.ltr,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Math.tex(
          source.trim(),
          mathStyle: MathStyle.text,
          textStyle: theme.textTheme.bodyMedium,
          onErrorFallback: (_) =>
              SelectableText(source, textDirection: TextDirection.ltr),
        ),
      ),
    );
  }

  Widget _buildMermaid(BuildContext context, String source) {
    final colors = Theme.of(context).colorScheme;
    if (!_isSafeMermaidSource(source)) {
      return _buildCode(context, source);
    }
    return SizedBox(
      height: 320,
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: MermaidView(
          source: source,
          theme: MaterialMermaidTheme.fromTheme(Theme.of(context)),
          keepLastGoodSceneOnError: true,
          errorBuilder: (context, error) => Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: colors.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(8),
            ),
            child: SelectableText(source, textDirection: TextDirection.ltr),
          ),
        ),
      ),
    );
  }

  bool _isSafeMermaidSource(String source) {
    return NoteMarkdownSafety.isSafeMermaidSource(source);
  }

  Widget _buildTable(
    BuildContext context,
    NoteMarkdownNode node,
    List<String> stack,
  ) {
    final rows = <NoteMarkdownNode>[];
    void collect(NoteMarkdownNode current) {
      if (current.type == NoteMarkdownNodeType.tableRow) {
        rows.add(current);
        return;
      }
      for (final child in current.children) {
        collect(child);
      }
    }

    collect(node);
    if (rows.isEmpty) return const SizedBox.shrink();
    final colors = Theme.of(context).colorScheme;
    var columnCount = 0;
    for (final row in rows) {
      if (row.children.length > columnCount) {
        columnCount = row.children.length;
      }
    }
    if (columnCount == 0) return const SizedBox.shrink();

    // A horizontally scrolling child receives unbounded width. Flutter's
    // default FlexColumnWidth therefore has no useful width to distribute and
    // can collapse cells to the width of a single glyph (the vertical-letter
    // table reported on phones). Give every column a real minimum width and
    // let the outer scroll view handle tables wider than the viewport.
    return LayoutBuilder(
      builder: (context, constraints) {
        final viewportWidth =
            constraints.maxWidth.isFinite && constraints.maxWidth > 0
            ? constraints.maxWidth
            : 320.0;
        final columnWidth = (viewportWidth / columnCount)
            .clamp(120.0, 280.0)
            .toDouble();
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Table(
            defaultColumnWidth: FixedColumnWidth(columnWidth),
            defaultVerticalAlignment: TableCellVerticalAlignment.middle,
            border: TableBorder.all(color: colors.outlineVariant, width: .7),
            children: [
              for (final row in rows)
                TableRow(
                  decoration:
                      row.children.any(
                        (cell) => cell.attributes['header'] == 'true',
                      )
                      ? BoxDecoration(
                          color: colors.surfaceContainerHighest.withValues(
                            alpha: .4,
                          ),
                        )
                      : null,
                  // Normalize malformed/uneven rows for layout only. The
                  // canonical Markdown source is untouched and remains
                  // available in the editor.
                  children: List<Widget>.generate(columnCount, (index) {
                    if (index >= row.children.length) {
                      return const SizedBox.shrink();
                    }
                    final cell = row.children[index];
                    return Padding(
                      padding: const EdgeInsets.all(8),
                      child: Align(
                        alignment: _tableAlignment(cell.alignment),
                        child: Directionality(
                          textDirection: _directionFor(_plain(cell)),
                          child: Text.rich(
                            TextSpan(
                              children: _inlineSpans(
                                context,
                                cell.children,
                                stack,
                              ),
                            ),
                            softWrap: true,
                            textAlign: switch (cell.alignment) {
                              'center' => TextAlign.center,
                              'right' => TextAlign.end,
                              _ => TextAlign.start,
                            },
                          ),
                        ),
                      ),
                    );
                  }),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildTableRow(
    BuildContext context,
    NoteMarkdownNode node,
    List<String> stack,
  ) {
    return Row(
      children: [
        for (final cell in node.children)
          Expanded(child: _buildBlock(context, cell, stack)),
      ],
    );
  }

  AlignmentGeometry _tableAlignment(String alignment) => switch (alignment) {
    'left' => AlignmentDirectional.centerStart,
    'center' => Alignment.center,
    'right' => AlignmentDirectional.centerEnd,
    _ => AlignmentDirectional.centerStart,
  };

  List<InlineSpan> _inlineSpans(
    BuildContext context,
    List<NoteMarkdownNode> nodes,
    List<String> stack,
  ) {
    final result = <InlineSpan>[];
    for (final node in nodes) {
      result.add(_inlineSpan(context, node, stack));
    }
    return result;
  }

  InlineSpan _inlineSpan(
    BuildContext context,
    NoteMarkdownNode node,
    List<String> stack,
  ) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final baseStyle = theme.textTheme.bodyMedium ?? const TextStyle();
    switch (node.type) {
      case NoteMarkdownNodeType.text:
        return TextSpan(text: node.text);
      case NoteMarkdownNodeType.strong:
        return TextSpan(
          style: const TextStyle(fontWeight: FontWeight.w700),
          children: _inlineSpans(context, node.children, stack),
        );
      case NoteMarkdownNodeType.emphasis:
        return TextSpan(
          style: const TextStyle(fontStyle: FontStyle.italic),
          children: _inlineSpans(context, node.children, stack),
        );
      case NoteMarkdownNodeType.strikethrough:
        return TextSpan(
          style: const TextStyle(decoration: TextDecoration.lineThrough),
          children: _inlineSpans(context, node.children, stack),
        );
      case NoteMarkdownNodeType.inlineCode:
        return WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: colors.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(3),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 1),
                child: Text(
                  node.text,
                  textDirection: TextDirection.ltr,
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: (baseStyle.fontSize ?? 14) * .9,
                  ),
                ),
              ),
            ),
          ),
        );
      case NoteMarkdownNodeType.underline:
        return TextSpan(
          style: const TextStyle(decoration: TextDecoration.underline),
          children: _inlineSpans(context, node.children, stack),
        );
      case NoteMarkdownNodeType.superscript:
        return TextSpan(
          text: node.text.isNotEmpty ? node.text : _plain(node),
          style: TextStyle(fontSize: (baseStyle.fontSize ?? 14) * .72),
        );
      case NoteMarkdownNodeType.subscript:
        return TextSpan(
          text: node.text.isNotEmpty ? node.text : _plain(node),
          style: TextStyle(fontSize: (baseStyle.fontSize ?? 14) * .72),
        );
      case NoteMarkdownNodeType.highlight:
        return TextSpan(
          style: TextStyle(
            backgroundColor: colors.tertiaryContainer,
            color: colors.onTertiaryContainer,
          ),
          children: _inlineSpans(context, node.children, stack),
        );
      case NoteMarkdownNodeType.inlineMath:
        return WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Math.tex(
              node.text,
              mathStyle: MathStyle.text,
              textStyle: baseStyle,
              onErrorFallback: (_) => Text(node.text),
            ),
          ),
        );
      case NoteMarkdownNodeType.link:
        final reference = _referenceForNode(node);
        if (reference?.type == NoteMarkdownReferenceType.attachment) {
          final builder = attachmentBuilder;
          if (builder != null) {
            return WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: builder(context, reference!),
            );
          }
          return TextSpan(
            text: '[Attachment: ${node.label}]',
            style: TextStyle(color: colors.onSurfaceVariant),
          );
        }
        final openReference = onOpenReference;
        final canOpen =
            reference != null &&
            _isOpenableReference(reference) &&
            openReference != null;
        return WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: Semantics(
            link: true,
            label: node.label,
            onTap: canOpen ? () => openReference(reference) : null,
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: canOpen ? () => openReference(reference) : null,
              child: Text.rich(
                TextSpan(children: _inlineSpans(context, node.children, stack)),
                style: TextStyle(
                  color: canOpen ? colors.primary : colors.onSurface,
                  decoration: canOpen ? TextDecoration.underline : null,
                ),
              ),
            ),
          ),
        );
      case NoteMarkdownNodeType.image:
        return _imageSpan(context, node, stack);
      case NoteMarkdownNodeType.wikiLink:
        final label = node.label.isEmpty ? node.referenceId : node.label;
        final reference = document.references
            .cast<NoteMarkdownReference?>()
            .firstWhere(
              (item) =>
                  item?.type == NoteMarkdownReferenceType.legacyWikiLink &&
                  item?.targetId == node.referenceId &&
                  item?.range.start == node.range.start,
              orElse: () => null,
            );
        final openReference = onOpenReference;
        final canOpen =
            reference != null &&
            _isOpenableReference(reference) &&
            openReference != null;
        return WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: Semantics(
            link: true,
            label: label,
            onTap: canOpen ? () => openReference(reference) : null,
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: canOpen ? () => openReference(reference) : null,
              child: Text(
                label,
                style: TextStyle(
                  color: colors.primary,
                  decoration: TextDecoration.underline,
                ),
              ),
            ),
          ),
        );
      case NoteMarkdownNodeType.tag:
        return TextSpan(
          text: node.label,
          style: TextStyle(color: colors.secondary),
        );
      case NoteMarkdownNodeType.footnoteReference:
        return TextSpan(
          text: '[' + node.referenceId + ']',
          style: TextStyle(
            fontSize: (baseStyle.fontSize ?? 14) * .78,
            color: colors.secondary,
          ),
        );
      case NoteMarkdownNodeType.inlineFootnote:
        return TextSpan(
          text: '[' + node.text + ']',
          style: TextStyle(
            fontSize: (baseStyle.fontSize ?? 14) * .85,
            color: colors.secondary,
          ),
        );
      case NoteMarkdownNodeType.comment:
        return const TextSpan(text: '');
      case NoteMarkdownNodeType.hardBreak:
        return const TextSpan(text: '\n');
      case NoteMarkdownNodeType.rawHtml:
        return TextSpan(
          text: node.rawSource.isNotEmpty ? node.rawSource : node.text,
          style: TextStyle(color: colors.onSurfaceVariant),
        );
      default:
        return TextSpan(children: _inlineSpans(context, node.children, stack));
    }
  }

  InlineSpan _imageSpan(
    BuildContext context,
    NoteMarkdownNode node,
    List<String> stack,
  ) {
    final reference = _referenceForNode(node);
    if (reference?.type == NoteMarkdownReferenceType.attachment) {
      final builder = attachmentBuilder;
      if (builder != null) {
        return WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: builder(context, reference!),
        );
      }
      final colors = Theme.of(context).colorScheme;
      return WidgetSpan(
        alignment: PlaceholderAlignment.middle,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          decoration: BoxDecoration(
            color: colors.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(7),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.attach_file_rounded,
                size: 16,
                color: colors.onSurfaceVariant,
              ),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  node.label.isEmpty ? 'Attachment unavailable' : node.label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      );
    }
    if (reference?.type == NoteMarkdownReferenceType.note ||
        reference?.type == NoteMarkdownReferenceType.noteEmbed) {
      final targetId = reference!.targetId;
      final cycle =
          stack.contains(targetId) ||
          (currentNoteId.isNotEmpty && targetId == currentNoteId);
      final tooDeep = embedDepth >= maxEmbedDepth;
      if (cycle) return _fallbackEmbedSpan(context, reference, 'Cycle');
      if (tooDeep) return _fallbackEmbedSpan(context, reference, 'Embed limit');
      if (embedBuilder == null) {
        return _fallbackEmbedSpan(context, reference, 'Preview unavailable');
      }
      final nextStack = <String>[...stack, targetId];
      return WidgetSpan(
        alignment: PlaceholderAlignment.middle,
        child: embedBuilder!(context, reference, nextStack, embedDepth + 1),
      );
    }

    final label = node.label.isEmpty ? 'Image' : node.label;
    final openReference = onOpenReference;
    final canOpen =
        reference != null &&
        _isOpenableReference(reference) &&
        openReference != null;
    return WidgetSpan(
      alignment: PlaceholderAlignment.middle,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: canOpen ? () => openReference(reference) : null,
        child: Text(
          '[' + label + ']',
          style: TextStyle(
            color: canOpen
                ? Theme.of(context).colorScheme.primary
                : Theme.of(context).colorScheme.onSurfaceVariant,
            decoration: canOpen ? TextDecoration.underline : null,
          ),
        ),
      ),
    );
  }

  InlineSpan _fallbackEmbedSpan(
    BuildContext context,
    NoteMarkdownReference reference,
    String reason,
  ) {
    final colors = Theme.of(context).colorScheme;
    final openReference = onOpenReference;
    return WidgetSpan(
      alignment: PlaceholderAlignment.middle,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: openReference == null || !_isOpenableReference(reference)
            ? null
            : () => openReference(reference),
        child: Text(
          '[Embedded note: ' + reference.label + ' — ' + reason + ']',
          style: TextStyle(color: colors.onSurfaceVariant),
        ),
      ),
    );
  }

  /// Reserved Project refs must remain inert until a Project model and adapter exist.
  bool _isOpenableReference(NoteMarkdownReference reference) =>
      reference.status == NoteMarkdownReferenceStatus.validSyntax ||
      reference.status == NoteMarkdownReferenceStatus.unresolved;

  NoteMarkdownReference? _referenceForNode(NoteMarkdownNode node) {
    final expectedStart = int.tryParse(
      node.attributes['referenceRangeStart'] ?? '',
    );
    if (expectedStart != null) {
      for (final reference in document.references) {
        if (reference.range.start == expectedStart &&
            reference.uri == node.destination) {
          return reference;
        }
      }
    }
    for (final reference in document.references) {
      if (reference.uri == node.destination &&
          reference.range.start >= node.range.start &&
          reference.range.end <= node.range.end + 512) {
        return reference;
      }
    }
    for (final reference in document.references) {
      if (reference.uri == node.destination) return reference;
    }
    return null;
  }

  bool _isVisuallyEmpty(NoteMarkdownNode node) =>
      _plain(node).replaceAll('\u200B', '').trim().isEmpty;

  String _plain(NoteMarkdownNode node) {
    if (node.type == NoteMarkdownNodeType.text ||
        node.type == NoteMarkdownNodeType.inlineCode ||
        node.type == NoteMarkdownNodeType.inlineMath ||
        node.type == NoteMarkdownNodeType.tag) {
      return node.text;
    }
    if (node.type == NoteMarkdownNodeType.link ||
        node.type == NoteMarkdownNodeType.image ||
        node.type == NoteMarkdownNodeType.wikiLink) {
      return node.label;
    }
    if (node.type == NoteMarkdownNodeType.comment) return '';
    return node.children.map(_plain).join();
  }

  TextDirection _directionFor(String text) {
    final firstStrong = RegExp(r'[\u0590-\u08FF]').firstMatch(text);
    final firstLatin = RegExp(r'[A-Za-z]').firstMatch(text);
    if (firstStrong == null) return TextDirection.ltr;
    if (firstLatin == null) return TextDirection.rtl;
    return firstStrong.start < firstLatin.start
        ? TextDirection.rtl
        : TextDirection.ltr;
  }
}
