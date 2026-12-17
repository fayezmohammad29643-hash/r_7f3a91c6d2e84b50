import 'package:flutter/material.dart';
import 'package:mermaid_flutter/mermaid_flutter.dart';

import '../../editor/note_markdown_document_controller.dart';
import 'note_markdown_mermaid_model.dart';
import 'note_markdown_mermaid_validator.dart';

/// Transient Mermaid source editor; canonical Markdown changes only on commit.
class NoteMarkdownEditableMermaid extends StatefulWidget {
  const NoteMarkdownEditableMermaid({
    super.key,
    required this.model,
    required this.documentController,
    required this.validator,
    this.onDocumentChanged,
  });
  final NoteMarkdownMermaidModel model;
  final NoteMarkdownDocumentController documentController;
  final NoteMarkdownMermaidValidator validator;
  final VoidCallback? onDocumentChanged;
  @override
  State<NoteMarkdownEditableMermaid> createState() =>
      _NoteMarkdownEditableMermaidState();
}

class _NoteMarkdownEditableMermaidState
    extends State<NoteMarkdownEditableMermaid> {
  late final TextEditingController _draft;
  late NoteMarkdownMermaidValidationResult _validation;
  bool _editing = false, _committed = false;
  String? _message;
  @override
  void initState() {
    super.initState();
    _draft = TextEditingController(text: widget.model.mermaidSource)
      ..addListener(_draftChanged);
    _validation = widget.validator.validate(widget.model);
  }

  bool get _current {
    final s = widget.documentController.state;
    return widget.model.isCurrent(source: s.source, revision: s.revision);
  }

  void _draftChanged() {
    final v = widget.validator.validateSource(
      _draft.text,
      range: widget.model.sourceRange,
    );
    if (mounted) {
      setState(() {
        _validation = v;
        _message = null;
      });
    }
  }

  void _begin() {
    if (!_current) {
      setState(() => _message = 'تغير مصدر المخطط؛ أعد فتحه قبل التعديل.');
      return;
    }
    setState(() {
      _draft.text = widget.model.mermaidSource;
      _validation = widget.validator.validate(widget.model);
      _editing = true;
      _message = null;
    });
  }

  void _cancel() {
    setState(() {
      _draft.text = widget.model.mermaidSource;
      _validation = widget.validator.validate(widget.model);
      _editing = false;
      _message = null;
    });
  }

  void _commit() {
    if (!_validation.isValid || !_current || _committed) return;
    final c = widget.documentController;
    final s = c.state;
    final draft = _draft.text;
    final replacement = widget.model.normalizeReplacement(draft);
    try {
      widget.model.replaceSource(s.source, replacement, revision: s.revision);
      c.apply(
        NoteEditTransaction(
          from: widget.model.contentRange.start,
          to: widget.model.contentRange.end,
          insert: replacement,
          selectionAfter: TextSelection.collapsed(
            offset: widget.model.contentRange.start + replacement.length,
          ),
          composingRangeAfter: TextRange.empty,
          origin: NoteEditOrigin.interactive,
          expectedRevision: widget.model.revision,
          label: 'edit-mermaid',
        ),
      );
      _committed = true;
      if (!mounted) return;
      setState(() {
        _editing = false;
        _message = 'تم تطبيق المخطط على المستند.';
      });
      widget.onDocumentChanged?.call();
    } on StateError {
      if (mounted) {
        setState(() => _message = 'تغير المستند؛ لم تُطبّق المسودة ولم تُفقد.');
      }
    } on RangeError {
      if (mounted) {
        setState(() => _message = 'نطاق المخطط غير صالح؛ لم يتغير المستند.');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_committed) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Card(
      key: ValueKey('interactive-mermaid-${widget.model.nodeStableId}'),
      margin: const EdgeInsetsDirectional.fromSTEB(18, 5, 18, 8),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.account_tree_outlined, color: colors.primary),
                const SizedBox(width: 8),
                const Expanded(child: Text('مخطط Mermaid')),
                if (!_editing)
                  TextButton.icon(
                    key: const ValueKey('edit-mermaid'),
                    onPressed: _current ? _begin : null,
                    icon: const Icon(Icons.edit_outlined),
                    label: const Text('تحرير المصدر'),
                  ),
              ],
            ),
            if (_editing) ...[
              Directionality(
                textDirection: TextDirection.ltr,
                child: TextField(
                  key: const ValueKey('mermaid-source-field'),
                  controller: _draft,
                  minLines: 4,
                  maxLines: 12,
                  keyboardType: TextInputType.multiline,
                  autocorrect: false,
                  enableSuggestions: false,
                  textDirection: TextDirection.ltr,
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
                  decoration: const InputDecoration(
                    labelText: 'مصدر Mermaid',
                    border: OutlineInputBorder(),
                    alignLabelWithHint: true,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              _status(context),
              const SizedBox(height: 8),
              _preview(context, _draft.text),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    key: const ValueKey('cancel-mermaid'),
                    onPressed: _cancel,
                    child: const Text('إلغاء'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    key: const ValueKey('commit-mermaid'),
                    onPressed: _validation.isValid && _current ? _commit : null,
                    icon: const Icon(Icons.check),
                    label: const Text('تطبيق'),
                  ),
                ],
              ),
            ] else if (_validation.isValid)
              _preview(context, widget.model.mermaidSource)
            else
              _source(context, widget.model.mermaidSource),
            if (_message != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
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

  Widget _status(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final s = _validation.status;
    final color = s == NoteMarkdownMermaidValidationStatus.valid
        ? colors.primary
        : (s == NoteMarkdownMermaidValidationStatus.empty
              ? colors.onSurfaceVariant
              : colors.error);
    final label = switch (s) {
      NoteMarkdownMermaidValidationStatus.valid => 'صالحة للمعاينة',
      NoteMarkdownMermaidValidationStatus.empty => 'المخطط فارغ',
      NoteMarkdownMermaidValidationStatus.invalid => 'صياغة غير صالحة',
      NoteMarkdownMermaidValidationStatus.unsafe =>
        'مصدر غير آمن؛ المعاينة محظورة',
      NoteMarkdownMermaidValidationStatus.unsupported => 'نوع غير مدعوم',
    };
    return Row(
      children: [
        Icon(
          _validation.isValid ? Icons.check_circle_outline : Icons.info_outline,
          size: 17,
          color: color,
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Semantics(
            liveRegion: true,
            label: label,
            child: ExcludeSemantics(
              child: Text(label, style: TextStyle(color: color)),
            ),
          ),
        ),
      ],
    );
  }

  Widget _preview(BuildContext context, String source) {
    if (!_validation.isValid && _editing) return _source(context, source);
    return SizedBox(
      height: 320,
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: MermaidView(
          source: source,
          theme: MaterialMermaidTheme.fromTheme(Theme.of(context)),
          // A stale successful scene is misleading after the current source
          // fails during layout/painting. Always fall back to the exact source.
          keepLastGoodSceneOnError: false,
          errorBuilder: (context, error) => _source(context, source),
        ),
      ),
    );
  }

  Widget _source(BuildContext context, String source) {
    final colors = Theme.of(context).colorScheme;
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: colors.surfaceContainerHighest.withValues(alpha: .35),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: SelectableText(
            source,
            style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _draft
      ..removeListener(_draftChanged)
      ..dispose();
    super.dispose();
  }
}
