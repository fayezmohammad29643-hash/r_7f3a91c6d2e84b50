import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'note_markdown_code_block_model.dart';

/// Read-only code-block preview that delegates body editing to the one
/// document-wide Markdown TextField. It owns no editing controller or focus.
class NoteMarkdownEditableCodeBlock extends StatelessWidget {
  const NoteMarkdownEditableCodeBlock({
    super.key,
    required this.model,
    required this.onEditBody,
    required this.onChangeLanguage,
  });

  final NoteMarkdownCodeBlockModel model;
  final VoidCallback onEditBody;
  final ValueChanged<String> onChangeLanguage;

  static const _languages = <(String, String)>[
    ('dart', 'Dart'),
    ('python', 'Python'),
    ('javascript', 'JavaScript'),
    ('typescript', 'TypeScript'),
    ('java', 'Java'),
    ('kotlin', 'Kotlin'),
    ('swift', 'Swift'),
    ('rust', 'Rust'),
    ('go', 'Go'),
    ('c', 'C'),
    ('cpp', 'C++'),
    ('csharp', 'C#'),
    ('sql', 'SQL'),
    ('json', 'JSON'),
    ('yaml', 'YAML'),
    ('bash', 'Bash'),
    ('text', 'Text'),
  ];

  Future<void> _copySource(BuildContext context) async {
    await Clipboard.setData(ClipboardData(text: model.contentSnapshot));
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(const SnackBar(content: Text('تم نسخ محتوى الشيفرة.')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final known = _languages.any((item) => item.$1 == model.language);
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
                PopupMenuButton<String>(
                  key: const ValueKey<String>('edit-code-language'),
                  tooltip: 'تغيير لغة الشيفرة',
                  onSelected: onChangeLanguage,
                  itemBuilder: (context) => [
                    if (model.language.isNotEmpty && !known)
                      PopupMenuItem<String>(
                        value: model.language,
                        child: Text('الحالية · ${model.language}'),
                      ),
                    for (final language in _languages)
                      PopupMenuItem<String>(
                        value: language.$1,
                        child: Text(language.$2),
                      ),
                  ],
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
