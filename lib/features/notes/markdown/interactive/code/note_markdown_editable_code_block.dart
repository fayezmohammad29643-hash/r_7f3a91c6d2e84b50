import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../note_markdown_ast.dart';
import 'note_markdown_code_block_model.dart';

/// Read-only code-block preview that delegates all editing to the one
/// document-wide Markdown TextField. It owns no editing controller or focus.
class NoteMarkdownEditableCodeBlock extends StatelessWidget {
  const NoteMarkdownEditableCodeBlock({
    super.key,
    required this.model,
    required this.onEditBody,
    required this.onEditLanguage,
  });

  final NoteMarkdownCodeBlockModel model;
  final VoidCallback onEditBody;
  final VoidCallback onEditLanguage;

  Future<void> _copySource(BuildContext context) async {
    await Clipboard.setData(ClipboardData(text: model.contentSnapshot));
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('تم نسخ محتوى الشيفرة.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Card(
      key: ValueKey<String>('interactive-code-block-${model.nodeStableId}'),
      margin: const EdgeInsetsDirectional.fromSTEB(18, 5, 18, 8),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.code_rounded, color: colors.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    model.language.isEmpty
                        ? 'كتلة شيفرة'
                        : 'كتلة شيفرة · ${model.language}',
                    style: theme.textTheme.titleSmall,
                  ),
                ),
                IconButton(
                  key: const ValueKey<String>('copy-code-block'),
                  tooltip: 'نسخ الشيفرة',
                  onPressed: () => _copySource(context),
                  icon: const Icon(Icons.copy_rounded, size: 19),
                ),
                TextButton.icon(
                  key: const ValueKey<String>('edit-code-block'),
                  onPressed: onEditBody,
                  icon: const Icon(Icons.edit_outlined, size: 18),
                  label: const Text('تحرير'),
                ),
                IconButton(
                  key: const ValueKey<String>('edit-code-language'),
                  tooltip: 'تحرير لغة الشيفرة',
                  onPressed: onEditLanguage,
                  icon: const Icon(Icons.translate_rounded, size: 19),
                ),
              ],
            ),
            Container(
              width: double.infinity,
              constraints: const BoxConstraints(maxHeight: 260),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: colors.surfaceContainerHighest.withValues(alpha: .35),
                borderRadius: BorderRadius.circular(8),
              ),
              child: SingleChildScrollView(
                child: Directionality(
                  textDirection: TextDirection.ltr,
                  child: SelectableText(
                    model.contentSnapshot.isEmpty
                        ? 'كتلة شيفرة فارغة'
                        : model.contentSnapshot,
                    semanticsLabel: 'معاينة كتلة الشيفرة',
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 13,
                      height: 1.5,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
