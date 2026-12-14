import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../markdown/note_markdown_renderer.dart';
import '../utils/note_text_direction.dart';

/// One source-backed editing surface for the complete Markdown document.
///
/// The TextField owns only Flutter's transient editing value. The parent
/// document controller remains the canonical source of truth and receives
/// every text, selection, and composing update through [onChanged]. Keeping a
/// single controller and focus node across the whole source avoids block-local
/// coordinate transforms and preserves native text-input/IME behavior.
class NoteMarkdownLiveEditor extends StatefulWidget {
  const NoteMarkdownLiveEditor({
    super.key,
    required this.source,
    required this.selection,
    required this.focusNode,
    required this.onUndo,
    required this.onRedo,
    required this.inputFormatters,
    required this.onChanged,
    this.composingRange = TextRange.empty,
    this.attachmentBuilder,
  });

  final String source;
  final TextSelection selection;
  final TextRange composingRange;
  final FocusNode focusNode;
  final VoidCallback onUndo;
  final VoidCallback onRedo;
  final List<TextInputFormatter> inputFormatters;
  final ValueChanged<TextEditingValue> onChanged;
  final NoteMarkdownAttachmentBuilder? attachmentBuilder;

  @override
  State<NoteMarkdownLiveEditor> createState() => _NoteMarkdownLiveEditorState();
}

class _NoteMarkdownLiveEditorState extends State<NoteMarkdownLiveEditor> {
  late final TextEditingController _controller;
  bool _synchronizing = false;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController.fromValue(_documentValue());
    _controller.addListener(_editingValueChanged);
  }

  TextEditingValue _documentValue() {
    return TextEditingValue(
      text: widget.source,
      selection: _safeSelection(widget.selection, widget.source.length),
      composing: _safeComposing(widget.composingRange, widget.source.length),
    );
  }

  TextSelection _safeSelection(TextSelection selection, int length) {
    if (!selection.isValid) return TextSelection.collapsed(offset: length);
    return TextSelection(
      baseOffset: selection.baseOffset.clamp(0, length).toInt(),
      extentOffset: selection.extentOffset.clamp(0, length).toInt(),
      affinity: selection.affinity,
      isDirectional: selection.isDirectional,
    );
  }

  TextRange _safeComposing(TextRange range, int length) {
    if (!range.isValid) return TextRange.empty;
    final start = range.start.clamp(0, length).toInt();
    final end = range.end.clamp(start, length).toInt();
    return end > start ? TextRange(start: start, end: end) : TextRange.empty;
  }

  @override
  void didUpdateWidget(covariant NoteMarkdownLiveEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = _documentValue();
    final current = _controller.value;
    if (current.text == next.text &&
        current.selection == next.selection &&
        current.composing == next.composing) {
      return;
    }

    // Keep the same controller/focus client. Replacing the whole controller
    // here would detach the platform text-input connection during typing.
    _synchronizing = true;
    try {
      _controller.value = next;
    } finally {
      _synchronizing = false;
    }
  }

  void _editingValueChanged() {
    if (_synchronizing) return;
    widget.onChanged(_controller.value);
  }

  Widget _editor(BuildContext context) {
    final fallback = Directionality.maybeOf(context) ?? TextDirection.ltr;
    return Shortcuts(
      shortcuts: const <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.keyZ, control: true):
            _UndoMarkdownIntent(),
        SingleActivator(LogicalKeyboardKey.keyZ, meta: true):
            _UndoMarkdownIntent(),
        SingleActivator(LogicalKeyboardKey.keyZ, control: true, shift: true):
            _RedoMarkdownIntent(),
        SingleActivator(LogicalKeyboardKey.keyZ, meta: true, shift: true):
            _RedoMarkdownIntent(),
        SingleActivator(LogicalKeyboardKey.keyY, control: true):
            _RedoMarkdownIntent(),
      },
      child: Actions(
        actions: <Type, Action<Intent>>{
          _UndoMarkdownIntent: CallbackAction<_UndoMarkdownIntent>(
            onInvoke: (_) {
              widget.onUndo();
              return null;
            },
          ),
          _RedoMarkdownIntent: CallbackAction<_RedoMarkdownIntent>(
            onInvoke: (_) {
              widget.onRedo();
              return null;
            },
          ),
        },
        child: Padding(
          key: const ValueKey<String>('note-markdown-unified-editing-surface'),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 5),
          child: TextField(
            key: const ValueKey<String>('note-markdown-content-field'),
            controller: _controller,
            focusNode: widget.focusNode,
            keyboardType: TextInputType.multiline,
            textInputAction: TextInputAction.newline,
            textCapitalization: TextCapitalization.sentences,
            inputFormatters: widget.inputFormatters,
            textDirection: resolveNoteTextDirection(
              _controller.text,
              fallback: fallback,
            ),
            textAlign: TextAlign.start,
            minLines: 1,
            maxLines: null,
            scrollPadding: const EdgeInsets.fromLTRB(18, 18, 18, 100),
            style: const TextStyle(fontSize: 16, height: 1.65),
            decoration: const InputDecoration(
              border: InputBorder.none,
              isDense: true,
              contentPadding: EdgeInsets.zero,
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.only(top: 10, bottom: 24),
      child: _editor(context),
    );
  }

  @override
  void dispose() {
    _controller
      ..removeListener(_editingValueChanged)
      ..dispose();
    super.dispose();
  }
}

class _UndoMarkdownIntent extends Intent {
  const _UndoMarkdownIntent();
}

class _RedoMarkdownIntent extends Intent {
  const _RedoMarkdownIntent();
}
