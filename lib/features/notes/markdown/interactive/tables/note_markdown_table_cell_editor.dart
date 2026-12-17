import 'package:flutter/material.dart';

import 'note_markdown_table_model.dart';

/// Cell selection affordance for the document-wide Markdown TextField.
///
/// This intentionally contains no TextField: the live editor's one source
/// field remains the only keyboard and IME editing surface.
class NoteMarkdownTableCellEditor extends StatelessWidget {
  const NoteMarkdownTableCellEditor({
    super.key,
    required this.cell,
    required this.isSelected,
    required this.semanticsLabel,
    required this.onSelect,
  });

  final NoteMarkdownTableCellModel cell;
  final bool isSelected;
  final String semanticsLabel;
  final VoidCallback onSelect;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      label: semanticsLabel,
      button: true,
      selected: isSelected,
      onTap: onSelect,
      child: ExcludeSemantics(
        child: InkWell(
          onTap: onSelect,
          child: Container(
            constraints: const BoxConstraints(minHeight: 46, minWidth: 96),
            padding: const EdgeInsets.all(9),
            decoration: BoxDecoration(
              color: isSelected
                  ? colors.primaryContainer.withValues(alpha: .55)
                  : Colors.transparent,
              border: Border.all(
                color: isSelected ? colors.primary : colors.outlineVariant,
              ),
            ),
            alignment: AlignmentDirectional.centerStart,
            child: Text(
              cell.source.isEmpty ? ' ' : cell.source,
              maxLines: 5,
              overflow: TextOverflow.ellipsis,
              textDirection: _direction(cell.source, context),
              style: cell.isHeader
                  ? const TextStyle(fontWeight: FontWeight.w700)
                  : null,
            ),
          ),
        ),
      ),
    );
  }

  TextDirection _direction(String value, BuildContext context) {
    for (final rune in value.runes) {
      if ((rune >= 0x0590 && rune <= 0x08ff) ||
          (rune >= 0xfb1d && rune <= 0xfdff) ||
          (rune >= 0xfe70 && rune <= 0xfefc)) {
        return TextDirection.rtl;
      }
      if ((rune >= 0x0041 && rune <= 0x005a) ||
          (rune >= 0x0061 && rune <= 0x007a)) {
        return TextDirection.ltr;
      }
    }
    return Directionality.maybeOf(context) ?? TextDirection.ltr;
  }
}
