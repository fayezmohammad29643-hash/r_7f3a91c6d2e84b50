import 'package:flutter/material.dart';
import 'package:flutter_math_fork/flutter_math.dart';

import '../../editor/note_markdown_document_controller.dart';
import 'note_markdown_math_diagnostic.dart';
import 'note_markdown_math_model.dart';
import 'note_markdown_math_validator.dart';

/// A transient Math editing session bound to one exact Markdown source slice.
///
/// Draft text is kept only in this widget. The canonical document changes
/// exactly once, through a revision-checked NoteEditTransaction, after a valid
/// preview is available. Cancelling never touches document history.
class NoteMarkdownEditableMath extends StatefulWidget {
  const NoteMarkdownEditableMath({
    super.key,
    required this.model,
    required this.documentController,
    this.onDocumentChanged,
  });

  final NoteMarkdownMathModel model;
  final NoteMarkdownDocumentController documentController;
  final VoidCallback? onDocumentChanged;

  @override
  State<NoteMarkdownEditableMath> createState() =>
      _NoteMarkdownEditableMathState();
}

class _NoteMarkdownEditableMathState extends State<NoteMarkdownEditableMath> {
  static const _validator = NoteMarkdownMathValidator();

  late final TextEditingController _draftController;
  late NoteMarkdownMathValidationResult _validation;
  bool _editing = false;
  bool _committed = false;
  String? _sessionMessage;

  @override
  void initState() {
    super.initState();
    _draftController = TextEditingController(text: widget.model.latexSource)
      ..addListener(_draftChanged);
    _validation = _validator.validate(widget.model.latexSource);
  }

  void _draftChanged() {
    final next = _validator.validate(_draftController.text);
    if (!mounted) return;
    setState(() {
      _validation = next;
      _sessionMessage = null;
    });
  }

  bool get _isCurrent => widget.model.isCurrent(
    source: widget.documentController.state.source,
    revision: widget.documentController.state.revision,
  );

  void _beginEditing() {
    if (!_isCurrent) {
      setState(
        () => _sessionMessage =
            'تغير مصدر المعادلة؛ أعد فتحها من المستند قبل التعديل.',
      );
      return;
    }
    setState(() {
      _draftController.text = widget.model.latexSource;
      _validation = _validator.validate(_draftController.text);
      _editing = true;
      _sessionMessage = null;
    });
  }

  void _cancelEditing() {
    setState(() {
      _draftController.text = widget.model.latexSource;
      _validation = _validator.validate(_draftController.text);
      _editing = false;
      _sessionMessage = null;
    });
  }

  void _commit() {
    if (!_validation.isValid || _committed) return;
    final controller = widget.documentController;
    final state = controller.state;
    if (!widget.model.isCurrent(
      source: state.source,
      revision: state.revision,
    )) {
      setState(
        () => _sessionMessage =
            'تغير المستند أثناء التحرير. لم تُطبّق المسودة؛ أعد فتح المعادلة.',
      );
      return;
    }

    final draft = _draftController.text;
    try {
      // Validate the exact source slice before constructing the transaction.
      widget.model.replaceLatex(state.source, draft, revision: state.revision);
      _committed = true;
      controller.apply(
        NoteEditTransaction(
          from: widget.model.contentRange.start,
          to: widget.model.contentRange.end,
          insert: draft,
          selectionAfter: TextSelection.collapsed(
            offset: widget.model.contentRange.start + draft.length,
          ),
          composingRangeAfter: TextRange.empty,
          origin: NoteEditOrigin.interactive,
          expectedRevision: widget.model.revision,
          label: 'edit-math',
        ),
      );
      if (!mounted) return;
      setState(() {
        _editing = false;
        _sessionMessage = 'تم تطبيق المعادلة على المستند.';
      });
      widget.onDocumentChanged?.call();
    } on StateError {
      _committed = false;
      if (!mounted) return;
      setState(
        () => _sessionMessage =
            'تعذر تطبيق التعديل لأن مصدر المستند تغيّر. لم تُفقد المسودة.',
      );
    } on RangeError {
      _committed = false;
      if (!mounted) return;
      setState(
        () =>
            _sessionMessage = 'نطاق المعادلة لم يعد صالحاً. لم يُغيّر المستند.',
      );
    }
  }

  String get _statusLabel => switch (_validation.status) {
    NoteMarkdownMathValidationStatus.valid => 'صالحة للمعاينة',
    NoteMarkdownMathValidationStatus.empty => 'المعادلة فارغة',
    NoteMarkdownMathValidationStatus.invalid => 'صياغة TeX غير صالحة',
  };

  Color _statusColor(ColorScheme colors) => switch (_validation.status) {
    NoteMarkdownMathValidationStatus.valid => colors.primary,
    NoteMarkdownMathValidationStatus.empty => colors.onSurfaceVariant,
    NoteMarkdownMathValidationStatus.invalid => colors.error,
  };

  @override
  Widget build(BuildContext context) {
    if (_committed) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final current = _isCurrent;
    return Card(
      margin: const EdgeInsetsDirectional.fromSTEB(18, 5, 18, 8),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.functions_rounded, color: colors.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    widget.model.delimiterType ==
                            NoteMarkdownMathDelimiterType.inlineDollar
                        ? 'معادلة رياضية'
                        : 'كتلة رياضية',
                    style: theme.textTheme.titleSmall,
                  ),
                ),
                if (!_editing)
                  TextButton.icon(
                    onPressed: current ? _beginEditing : null,
                    icon: const Icon(Icons.edit_outlined, size: 18),
                    label: const Text('تحرير'),
                  ),
              ],
            ),
            if (!_editing)
              _buildReadOnlyPreview(context)
            else ...[
              Directionality(
                textDirection: TextDirection.ltr,
                child: TextField(
                  controller: _draftController,
                  minLines: 2,
                  maxLines: 6,
                  keyboardType: TextInputType.multiline,
                  autocorrect: false,
                  enableSuggestions: false,
                  textDirection: TextDirection.ltr,
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 14),
                  decoration: const InputDecoration(
                    labelText: 'مصدر TeX',
                    border: OutlineInputBorder(),
                    alignLabelWithHint: true,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Icon(
                    _validation.isValid
                        ? Icons.check_circle_outline
                        : Icons.error_outline,
                    size: 17,
                    color: _statusColor(colors),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Semantics(
                      liveRegion: true,
                      label: _statusLabel,
                      child: ExcludeSemantics(
                        child: Text(
                          _statusLabel,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: _statusColor(colors),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              if (_validation.diagnostic case final diagnostic?)
                Padding(
                  padding: const EdgeInsets.only(top: 5),
                  child: Text(
                    diagnostic.message,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color:
                          diagnostic.severity ==
                              NoteMarkdownMathDiagnosticSeverity.error
                          ? colors.error
                          : colors.onSurfaceVariant,
                    ),
                  ),
                ),
              const SizedBox(height: 10),
              _buildPreview(context),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: _cancelEditing,
                    child: const Text('إلغاء'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    onPressed: _validation.isValid && current ? _commit : null,
                    icon: const Icon(Icons.check_rounded, size: 18),
                    label: const Text('تطبيق'),
                  ),
                ],
              ),
            ],
            if (_sessionMessage case final message?)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  message,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: message.startsWith('تم')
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

  Widget _buildReadOnlyPreview(BuildContext context) {
    if (_validation.isValid) return _buildPreview(context);
    final colors = Theme.of(context).colorScheme;
    return Text(
      widget.model.latexSource,
      textDirection: TextDirection.ltr,
      style: TextStyle(fontFamily: 'monospace', color: colors.onSurfaceVariant),
    );
  }

  Widget _buildPreview(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    if (!_validation.isValid) {
      return Text(
        'ستظهر المعاينة بعد تصحيح صياغة TeX.',
        style: TextStyle(color: colors.onSurfaceVariant),
      );
    }
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest.withValues(alpha: .28),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Math.tex(
            _draftController.text,
            mathStyle: MathStyle.text,
            textStyle: Theme.of(context).textTheme.bodyMedium,
            onErrorFallback: (error) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'تعذر عرض المعادلة في محرك الرسم.',
                  style: TextStyle(color: colors.error),
                ),
                SelectableText(
                  _draftController.text,
                  textDirection: TextDirection.ltr,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _draftController
      ..removeListener(_draftChanged)
      ..dispose();
    super.dispose();
  }
}
