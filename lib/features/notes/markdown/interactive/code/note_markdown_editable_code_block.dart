import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../editor/note_markdown_document_controller.dart';
import '../../note_markdown_ast.dart';
import 'note_markdown_code_block_controller.dart';
import 'note_markdown_code_block_model.dart';
import 'note_markdown_code_block_source_map.dart';

/// Transient code-block editing UI backed by the shared Markdown document.
///
/// Drafts live only in this widget. Body and language changes are committed
/// independently through the revision-checked interactive transaction path.
class NoteMarkdownEditableCodeBlock extends StatefulWidget {
  const NoteMarkdownEditableCodeBlock({
    super.key,
    required this.node,
    required this.documentController,
    this.onDocumentChanged,
  });

  final NoteMarkdownNode node;
  final NoteMarkdownDocumentController documentController;
  final VoidCallback? onDocumentChanged;

  @override
  State<NoteMarkdownEditableCodeBlock> createState() =>
      _NoteMarkdownEditableCodeBlockState();
}

class _NoteMarkdownEditableCodeBlockState
    extends State<NoteMarkdownEditableCodeBlock> {
  late final NoteMarkdownCodeBlockController _controller;
  late final TextEditingController _bodyDraft;
  late final TextEditingController _languageDraft;
  NoteMarkdownCodeBlockSession? _session;
  NoteMarkdownCodeBlockModel? _model;
  bool _editing = false;
  bool _finished = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    _controller = NoteMarkdownCodeBlockController(widget.documentController);
    _bodyDraft = TextEditingController();
    _languageDraft = TextEditingController();
    _openCurrentSession();
  }

  void _openCurrentSession() {
    try {
      final session = _controller.begin(widget.node);
      _session = session;
      _model = session.model;
      _bodyDraft.text = session.model.contentSnapshot;
      _languageDraft.text = session.model.language;
    } on NoteMarkdownCodeBlockMappingException {
      _session = null;
      _model = null;
    } catch (_) {
      _session = null;
      _model = null;
    }
  }

  bool get _isCurrent {
    final model = _model;
    final state = widget.documentController.state;
    return model != null &&
        model.revision == state.revision &&
        model.blockRange.end <= state.source.length &&
        state.source.substring(model.blockRange.start, model.blockRange.end) ==
            model.sourceSnapshot;
  }

  void _beginEditing() {
    if (!_isCurrent || _session == null) {
      setState(
        () => _message = 'تغير المستند؛ أعد فتح كتلة الشيفرة قبل تعديلها.',
      );
      return;
    }
    setState(() {
      _bodyDraft.text = _model!.contentSnapshot;
      _languageDraft.text = _model!.language;
      _editing = true;
      _message = null;
    });
  }

  void _cancelEditing() {
    setState(() {
      _bodyDraft.text = _model?.contentSnapshot ?? '';
      _languageDraft.text = _model?.language ?? '';
      _editing = false;
      _message = null;
    });
  }

  void _commitBody() {
    final session = _session;
    if (session == null || !_isCurrent) {
      setState(() => _message = 'أصبحت جلسة التحرير قديمة؛ لم يتغير المستند.');
      return;
    }
    final result = _controller.editBody(
      session: session,
      content: _bodyDraft.text,
    );
    if (!result.isApplied) {
      setState(() => _message = result.error?.message ?? 'تعذر تطبيق التعديل.');
      return;
    }
    _finish('تم تطبيق الشيفرة على المستند.');
  }

  void _commitLanguage() {
    final session = _session;
    if (session == null || !_isCurrent) {
      setState(() => _message = 'أصبحت جلسة التحرير قديمة؛ لم تتغير اللغة.');
      return;
    }
    final result = _controller.changeLanguage(
      session: session,
      language: _languageDraft.text,
    );
    if (!result.isApplied) {
      setState(
        () => _message =
            result.error?.message ??
            'تعذر تغيير اللغة. تحقق من المعرّف وأعد المحاولة.',
      );
      return;
    }
    _finish('تم تحديث لغة كتلة الشيفرة.');
  }

  void _finish(String message) {
    setState(() {
      _finished = true;
      _editing = false;
      _message = message;
    });
    widget.onDocumentChanged?.call();
  }

  Future<void> _copySource() async {
    final model = _model;
    if (model == null) return;
    await Clipboard.setData(ClipboardData(text: model.contentSnapshot));
    if (mounted) {
      setState(() => _message = 'تم نسخ محتوى الشيفرة.');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_finished) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final model = _model;
    if (model == null) return const SizedBox.shrink();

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
                  onPressed: _copySource,
                  icon: const Icon(Icons.copy_rounded, size: 19),
                ),
                if (!_editing)
                  TextButton.icon(
                    key: const ValueKey<String>('edit-code-block'),
                    onPressed: _isCurrent ? _beginEditing : null,
                    icon: const Icon(Icons.edit_outlined, size: 18),
                    label: const Text('تحرير'),
                  ),
              ],
            ),
            if (_editing) ...[
              TextField(
                key: const ValueKey<String>('code-block-language-field'),
                controller: _languageDraft,
                textDirection: TextDirection.ltr,
                autocorrect: false,
                enableSuggestions: false,
                decoration: const InputDecoration(
                  labelText: 'لغة الشيفرة (اختياري)',
                  hintText: 'dart',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 8),
              Directionality(
                textDirection: TextDirection.ltr,
                child: TextField(
                  key: const ValueKey<String>('code-block-body-field'),
                  controller: _bodyDraft,
                  minLines: 5,
                  maxLines: 16,
                  keyboardType: TextInputType.multiline,
                  autocorrect: false,
                  enableSuggestions: false,
                  textDirection: TextDirection.ltr,
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 13,
                    height: 1.5,
                  ),
                  decoration: const InputDecoration(
                    labelText: 'محتوى الشيفرة',
                    alignLabelWithHint: true,
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 6,
                children: [
                  TextButton(
                    key: const ValueKey<String>('cancel-code-block'),
                    onPressed: _cancelEditing,
                    child: const Text('إلغاء'),
                  ),
                  OutlinedButton.icon(
                    key: const ValueKey<String>('apply-code-language'),
                    onPressed: _isCurrent ? _commitLanguage : null,
                    icon: const Icon(Icons.translate_rounded, size: 18),
                    label: const Text('تطبيق اللغة'),
                  ),
                  FilledButton.icon(
                    key: const ValueKey<String>('apply-code-body'),
                    onPressed: _isCurrent ? _commitBody : null,
                    icon: const Icon(Icons.check_rounded, size: 18),
                    label: const Text('تطبيق الشيفرة'),
                  ),
                ],
              ),
            ] else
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
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 13,
                        height: 1.5,
                      ),
                    ),
                  ),
                ),
              ),
            if (_message != null)
              Padding(
                padding: const EdgeInsets.only(top: 7),
                child: Text(
                  _message!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: _message!.startsWith('تم')
                        ? colors.primary
                        : colors.error,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    _bodyDraft.dispose();
    _languageDraft.dispose();
    super.dispose();
  }
}
