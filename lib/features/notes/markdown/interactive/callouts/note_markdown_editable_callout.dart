import 'package:flutter/material.dart';

import '../../editor/note_markdown_document_controller.dart';
import '../../note_markdown_engine.dart';
import '../../note_markdown_renderer.dart';
import '../../note_markdown_ast.dart';
import '../../../utils/note_text_direction.dart';
import 'note_markdown_callout_controller.dart';
import 'note_markdown_callout_model.dart';
import 'note_markdown_callout_parser.dart';

/// Inline callout interaction surface backed by the canonical document source.
///
/// Draft values remain local until Save. Committing always goes through the
/// revision-bound callout controller and the document transaction pipeline.
class NoteMarkdownEditableCallout extends StatefulWidget {
  const NoteMarkdownEditableCallout({
    super.key,
    required this.node,
    required this.documentController,
    this.onDocumentChanged,
  });

  final NoteMarkdownNode node;
  final NoteMarkdownDocumentController documentController;
  final VoidCallback? onDocumentChanged;

  @override
  State<NoteMarkdownEditableCallout> createState() =>
      _NoteMarkdownEditableCalloutState();
}

enum _CalloutEditMode { preview, title, content, source }

class _NoteMarkdownEditableCalloutState
    extends State<NoteMarkdownEditableCallout> {
  static const _supportedTypes = <String>[
    'NOTE',
    'TIP',
    'IMPORTANT',
    'WARNING',
    'CAUTION',
    'DANGER',
    'ERROR',
    'SUCCESS',
    'QUESTION',
    'ABSTRACT',
    'SUMMARY',
    'EXAMPLE',
  ];

  late TextEditingController _titleController;
  late TextEditingController _bodyController;
  late _CalloutEditMode _mode;
  late int _openedRevision;
  late String _selectedType;
  bool _stale = false;
  String? _errorMessage;

  NoteMarkdownCalloutModel get _model => NoteMarkdownCalloutParser.parse(
    state: widget.documentController.state,
    node: widget.node,
  );

  NoteMarkdownCalloutController get _calloutController =>
      NoteMarkdownCalloutController.fromCurrentNode(
        documentController: widget.documentController,
        node: widget.node,
      );

  @override
  void initState() {
    super.initState();
    final model = _model;
    _titleController = TextEditingController(text: model.title);
    _bodyController = TextEditingController(text: model.body);
    _selectedType = model.calloutType;
    _openedRevision = widget.documentController.state.revision;
    _mode = _CalloutEditMode.preview;
  }

  @override
  void didUpdateWidget(covariant NoteMarkdownEditableCallout oldWidget) {
    super.didUpdateWidget(oldWidget);
    final revision = widget.documentController.state.revision;
    if (revision == _openedRevision) return;
    if (_mode == _CalloutEditMode.preview) {
      _resetDraft();
    } else {
      _stale = true;
    }
  }

  void _resetDraft() {
    final model = _model;
    _titleController.text = model.title;
    _bodyController.text = model.body;
    _selectedType = model.calloutType;
    _openedRevision = widget.documentController.state.revision;
    _stale = false;
    _errorMessage = null;
  }

  void _beginEditing(_CalloutEditMode mode) {
    setState(() {
      _resetDraft();
      _mode = mode;
    });
  }

  void _cancelEditing() {
    setState(() {
      _resetDraft();
      _mode = _CalloutEditMode.preview;
    });
  }

  void _save() {
    if (_stale || widget.documentController.state.revision != _openedRevision) {
      setState(() {
        _stale = true;
        _errorMessage =
            'The note changed while this callout was being edited. '
            'Cancel and reopen the editor to avoid overwriting newer text.';
      });
      return;
    }

    final result = _calloutController.update(
      calloutType: _selectedType,
      title: _titleController.text,
      body: _bodyController.text,
    );
    if (!result.isApplied) {
      setState(() {
        _errorMessage =
            result.error?.message ?? 'The callout could not be updated.';
        _stale = result.error?.code.name == 'staleRevision';
      });
      return;
    }

    setState(() {
      _openedRevision = result.state!.revision;
      _mode = _CalloutEditMode.preview;
      _errorMessage = null;
    });
    widget.onDocumentChanged?.call();
  }

  @override
  Widget build(BuildContext context) {
    final model = _model;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final type = model.calloutType.toLowerCase();
    final accent = switch (type) {
      'warning' || 'caution' || 'danger' || 'error' => colors.error,
      'success' => Colors.green.shade700,
      'tip' => Colors.teal.shade700,
      'important' => colors.primary,
      _ => colors.secondary,
    };

    return Container(
      key: ValueKey<String>('editable-callout-${widget.node.range.start}'),
      margin: const EdgeInsetsDirectional.fromSTEB(12, 4, 12, 10),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest.withValues(alpha: .18),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: accent.withValues(alpha: .55)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.info_outline_rounded, color: accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    model.title.isEmpty
                        ? _labelFor(model.calloutType)
                        : model.title,
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: accent,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (_mode == _CalloutEditMode.preview)
                  PopupMenuButton<_CalloutEditMode>(
                    key: const ValueKey<String>('callout-edit-menu'),
                    tooltip: 'Edit callout',
                    onSelected: _beginEditing,
                    itemBuilder: (context) => const [
                      PopupMenuItem(
                        value: _CalloutEditMode.title,
                        child: Text('Edit title and type'),
                      ),
                      PopupMenuItem(
                        value: _CalloutEditMode.content,
                        child: Text('Edit content'),
                      ),
                      PopupMenuItem(
                        value: _CalloutEditMode.source,
                        child: Text('Edit Markdown source'),
                      ),
                    ],
                    icon: const Icon(Icons.edit_outlined),
                  ),
              ],
            ),
            if (_mode == _CalloutEditMode.preview) ...[
              const SizedBox(height: 8),
              if (model.isCollapsible)
                ExpansionTile(
                  initiallyExpanded: model.initiallyExpanded,
                  title: const Text('Content'),
                  children: [
                    NoteMarkdownView(
                      document: const NoteMarkdownEngine().parse(model.body),
                    ),
                  ],
                )
              else
                NoteMarkdownView(
                  document: const NoteMarkdownEngine().parse(model.body),
                ),
            ] else ...[
              if (_mode == _CalloutEditMode.title) ...[
                TextField(
                  key: const ValueKey<String>('callout-title-field'),
                  controller: _titleController,
                  onChanged: (_) => setState(() {}),
                  textDirection: resolveNoteTextDirection(
                    _titleController.text,
                    fallback: Directionality.of(context),
                  ),
                  decoration: const InputDecoration(
                    labelText: 'Callout title',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  key: const ValueKey<String>('callout-type-field'),
                  initialValue: _selectedType,
                  decoration: const InputDecoration(
                    labelText: 'Callout type',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  items: <String>{..._supportedTypes, _selectedType}
                      .map(
                        (value) =>
                            DropdownMenuItem(value: value, child: Text(value)),
                      )
                      .toList(),
                  onChanged: (value) {
                    if (value != null) {
                      setState(() => _selectedType = value);
                    }
                  },
                ),
              ] else
                TextField(
                  key: ValueKey<String>(
                    _mode == _CalloutEditMode.source
                        ? 'callout-source-field'
                        : 'callout-content-field',
                  ),
                  controller: _bodyController,
                  onChanged: (_) => setState(() {}),
                  minLines: 3,
                  maxLines: 12,
                  keyboardType: TextInputType.multiline,
                  textDirection: resolveNoteTextDirection(
                    _bodyController.text,
                    fallback: Directionality.of(context),
                  ),
                  style: _mode == _CalloutEditMode.source
                      ? const TextStyle(fontFamily: 'monospace')
                      : null,
                  decoration: InputDecoration(
                    labelText: _mode == _CalloutEditMode.source
                        ? 'Markdown source'
                        : 'Callout content',
                    alignLabelWithHint: true,
                    border: const OutlineInputBorder(),
                  ),
                ),
              if (_stale || _errorMessage != null) ...[
                const SizedBox(height: 8),
                Semantics(
                  liveRegion: true,
                  child: Text(
                    _errorMessage ??
                        'This callout has changed. Cancel to reload.',
                    key: const ValueKey<String>('callout-edit-error'),
                    style: TextStyle(color: colors.error),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 8,
                children: [
                  TextButton(
                    key: const ValueKey<String>('callout-cancel'),
                    onPressed: _cancelEditing,
                    child: const Text('Cancel'),
                  ),
                  FilledButton.icon(
                    key: const ValueKey<String>('callout-save'),
                    onPressed: _stale ? null : _save,
                    icon: const Icon(Icons.check),
                    label: const Text('Save'),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  String _labelFor(String value) {
    if (value.isEmpty) return 'Note';
    return value[0].toUpperCase() + value.substring(1).toLowerCase();
  }

  @override
  void dispose() {
    _titleController.dispose();
    _bodyController.dispose();
    super.dispose();
  }
}
