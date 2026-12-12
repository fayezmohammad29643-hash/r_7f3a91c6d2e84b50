import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../markdown/note_markdown_ast.dart';
import '../markdown/note_markdown_engine.dart';
import '../markdown/note_markdown_renderer.dart';
import '../utils/note_text_direction.dart';

/// A source-preserving, block-oriented Markdown editor.
///
/// Blocks away from the caret are rendered with the normal Markdown renderer.
/// Tapping a rendered block opens that block's original source in a TextField;
/// the canonical document remains one Markdown string owned by the parent.
/// This keeps selection offsets, undo history and autosave in source space
/// instead of trying to edit a lossy rendered copy.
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
    this.attachmentBuilder,
  });

  final String source;
  final TextSelection selection;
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
  final NoteMarkdownEngine _engine = const NoteMarkdownEngine();

  TextEditingController _activeController = TextEditingController();
  late String _workingSource;
  late String _lastActiveText;
  int _activeStart = 0;
  int _activeEnd = 0;

  @override
  void initState() {
    super.initState();
    _workingSource = widget.source;
    _activateForOffset(
      widget.selection.extentOffset,
      requestFocus: false,
      notifyParent: false,
      rebuild: false,
    );
  }

  @override
  void didUpdateWidget(covariant NoteMarkdownLiveEditor oldWidget) {
    super.didUpdateWidget(oldWidget);

    // A local edit has already updated _workingSource before notifying the
    // parent. Any other source change (undo/redo, revision restore, toolbar
    // transformation, import) is external and must reselect the block at the
    // new source caret without losing the canonical text.
    if (widget.source != _workingSource) {
      _workingSource = widget.source;
      _activateForOffset(
        widget.selection.extentOffset,
        requestFocus: false,
        notifyParent: false,
        rebuild: false,
      );
      return;
    }

    // Pasting a complete Markdown document replaces the current source
    // window with many top-level blocks. Without re-segmenting here, that
    // entire document remains trapped in one TextField and none of its
    // headings, tables, callouts or diagrams can render. Activate only the
    // block at the caret after IME composition has finished.
    if (widget.focusNode.hasFocus &&
        !_activeController.value.composing.isValid &&
        _activeRangeSpansMultipleBlocks()) {
      _activateForOffset(
        widget.selection.extentOffset,
        requestFocus: false,
        notifyParent: false,
        rebuild: false,
      );
      return;
    }

    // A caret moved beyond the active source range by keyboard navigation or
    // a toolbar operation. Switch the editable source window to that block.
    if (widget.selection != oldWidget.selection &&
        widget.focusNode.hasFocus &&
        !_selectionWithinActiveRange(widget.selection)) {
      _activateForOffset(
        widget.selection.extentOffset,
        requestFocus: false,
        notifyParent: false,
        rebuild: false,
      );
    }
  }

  void _replaceActiveController(String text, int localCursor) {
    _activeController
      ..removeListener(_activeControllerChanged)
      ..dispose();
    _activeController = TextEditingController(text: text);
    final safeCursor = localCursor.clamp(0, text.length).toInt();
    _activeController.selection = TextSelection.collapsed(offset: safeCursor);
    _lastActiveText = text;
    _activeController.addListener(_activeControllerChanged);
  }

  void _activateForOffset(
    int requestedOffset, {
    required bool requestFocus,
    required bool notifyParent,
    required bool rebuild,
  }) {
    final sourceLength = _workingSource.length;
    final offset = requestedOffset.clamp(0, sourceLength).toInt();
    final blocks = _engine.parse(_workingSource).blocks;
    NoteMarkdownNode? selected;

    // A caret exactly at the end of a note belongs to the editable empty
    // paragraph after the last block. This is important for block insertion:
    // a toolbar-created table/callout/diagram should render immediately while
    // the user can continue typing in the paragraph that follows it.
    final lastBlockNeedsRenderedBoundary =
        blocks.isNotEmpty &&
        switch (blocks.last.type) {
          NoteMarkdownNodeType.callout ||
          NoteMarkdownNodeType.toggle ||
          NoteMarkdownNodeType.table ||
          NoteMarkdownNodeType.codeBlock ||
          NoteMarkdownNodeType.mathBlock ||
          NoteMarkdownNodeType.mermaidBlock ||
          NoteMarkdownNodeType.thematicBreak => true,
          _ => false,
        };
    if (blocks.isNotEmpty &&
        offset == sourceLength &&
        (offset > blocks.last.range.end || lastBlockNeedsRenderedBoundary)) {
      _activateRange(
        sourceLength,
        sourceLength,
        sourceLength,
        requestFocus: requestFocus,
        notifyParent: notifyParent,
        rebuild: rebuild,
      );
      return;
    }

    for (final block in blocks) {
      if (block.range.contains(offset)) {
        selected = block;
        break;
      }
    }

    if (selected == null && blocks.isNotEmpty) {
      final nextBlockIndex = blocks.indexWhere(
        (block) => block.range.start > offset,
      );
      if (nextBlockIndex >= 0) {
        selected = blocks[nextBlockIndex];
      } else if (offset > blocks.last.range.end) {
        // Source-only markers such as explicit block anchors are deliberately
        // omitted from the reading AST. Keep their global cursor position by
        // opening an empty editor after the final rendered block rather than
        // jumping backwards into that block.
        _activateRange(
          offset,
          offset,
          offset,
          requestFocus: requestFocus,
          notifyParent: notifyParent,
          rebuild: rebuild,
        );
        return;
      } else {
        selected = blocks.last;
      }
    }

    if (selected == null) {
      _activateRange(
        sourceLength,
        sourceLength,
        sourceLength,
        requestFocus: requestFocus,
        notifyParent: notifyParent,
        rebuild: rebuild,
      );
      return;
    }

    _activateRange(
      selected.range.start,
      selected.range.end,
      offset.clamp(selected.range.start, selected.range.end).toInt(),
      requestFocus: requestFocus,
      notifyParent: notifyParent,
      rebuild: rebuild,
    );
  }

  void _activateRange(
    int requestedStart,
    int requestedEnd,
    int requestedCursor, {
    required bool requestFocus,
    required bool notifyParent,
    required bool rebuild,
  }) {
    final start = requestedStart.clamp(0, _workingSource.length).toInt();
    final end = requestedEnd.clamp(start, _workingSource.length).toInt();
    _activeStart = start;
    _activeEnd = end;
    final source = _workingSource.substring(start, end);
    _replaceActiveController(source, requestedCursor - start);

    if (notifyParent) {
      widget.onChanged(
        TextEditingValue(
          text: _workingSource,
          selection: TextSelection.collapsed(
            offset: (start + _activeController.selection.extentOffset)
                .clamp(0, _workingSource.length)
                .toInt(),
          ),
        ),
      );
    }
    if (rebuild && mounted) setState(() {});
    if (requestFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.focusNode.requestFocus();
      });
    }
  }

  bool _activeRangeSpansMultipleBlocks() {
    final document = _engine.parse(_workingSource);
    var overlappingBlocks = 0;
    for (final block in document.blocks) {
      final overlaps = _activeStart == _activeEnd
          ? block.range.contains(_activeStart)
          : block.range.start < _activeEnd && _activeStart < block.range.end;
      if (overlaps && ++overlappingBlocks > 1) return true;
    }
    return false;
  }

  bool _selectionWithinActiveRange(TextSelection selection) {
    if (!selection.isValid) return false;
    return selection.start >= _activeStart && selection.end <= _activeEnd;
  }

  void _activeControllerChanged() {
    final value = _activeController.value;
    final start = _activeStart.clamp(0, _workingSource.length).toInt();
    final end = _activeEnd.clamp(start, _workingSource.length).toInt();

    if (value.text != _lastActiveText) {
      _workingSource = _workingSource.replaceRange(start, end, value.text);
      _activeEnd = start + value.text.length;
      _lastActiveText = value.text;
    }

    final localSelection = value.selection;
    final globalSelection = localSelection.isValid
        ? TextSelection(
            baseOffset: (start + localSelection.baseOffset)
                .clamp(0, _workingSource.length)
                .toInt(),
            extentOffset: (start + localSelection.extentOffset)
                .clamp(0, _workingSource.length)
                .toInt(),
            affinity: localSelection.affinity,
            isDirectional: localSelection.isDirectional,
          )
        : TextSelection.collapsed(offset: _activeEnd);
    final composing = value.composing.isValid
        ? TextRange(
            start: (start + value.composing.start)
                .clamp(0, _workingSource.length)
                .toInt(),
            end: (start + value.composing.end)
                .clamp(0, _workingSource.length)
                .toInt(),
          )
        : TextRange.empty;

    widget.onChanged(
      TextEditingValue(
        text: _workingSource,
        selection: globalSelection,
        composing: composing,
      ),
    );
  }

  bool _overlapsActiveRange(NoteMarkdownNode node) {
    if (_activeStart == _activeEnd) {
      // SourceRange.contains is inclusive at its end. An empty editor placed
      // immediately after a block must not hide that preceding block.
      return (node.range.start <= _activeStart &&
              _activeStart < node.range.end) ||
          node.range.start == _activeStart;
    }
    return node.range.start < _activeEnd && _activeStart < node.range.end;
  }

  Widget _activeEditor(BuildContext context) {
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
          key: const ValueKey<String>('note-markdown-active-source'),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 5),
          child: TextField(
            key: const ValueKey<String>('note-markdown-content-field'),
            controller: _activeController,
            focusNode: widget.focusNode,
            keyboardType: TextInputType.multiline,
            textInputAction: TextInputAction.newline,
            textCapitalization: TextCapitalization.sentences,
            inputFormatters: widget.inputFormatters,
            textDirection: resolveNoteTextDirection(
              _activeController.text,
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

  Widget _renderedBlock(
    BuildContext context,
    NoteMarkdownDocument document,
    NoteMarkdownNode block,
  ) {
    final references = document.references
        .where(
          (reference) =>
              reference.range.start >= block.range.start &&
              reference.range.end <= block.range.end,
        )
        .toList(growable: false);
    final diagnostics = document.diagnostics
        .where(
          (diagnostic) =>
              diagnostic.range.start < block.range.end &&
              block.range.start < diagnostic.range.end,
        )
        .toList(growable: false);
    final blockDocument = NoteMarkdownDocument(
      source: _workingSource,
      blocks: [block],
      references: references,
      diagnostics: diagnostics,
    );

    return GestureDetector(
      behavior: HitTestBehavior.deferToChild,
      onTap: () => _activateRange(
        block.range.start,
        block.range.end,
        block.range.end,
        requestFocus: true,
        notifyParent: true,
        rebuild: true,
      ),
      // Selectable code blocks, collapsible regions and embedded diagrams may
      // consume a normal tap. Long-press remains an unambiguous edit gesture.
      onLongPress: () => _activateRange(
        block.range.start,
        block.range.end,
        block.range.end,
        requestFocus: true,
        notifyParent: true,
        rebuild: true,
      ),
      child: Padding(
        key: ValueKey<Object>((block.range.start, block.range.end, block.type)),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 5),
        child: NoteMarkdownView(
          document: blockDocument,
          attachmentBuilder: widget.attachmentBuilder,
        ),
      ),
    );
  }

  void _activateAtEnd() {
    _activateRange(
      _workingSource.length,
      _workingSource.length,
      _workingSource.length,
      requestFocus: true,
      notifyParent: true,
      rebuild: true,
    );
  }

  @override
  Widget build(BuildContext context) {
    final document = _engine.parse(_workingSource);
    final children = <Widget>[];
    var activeEditorInserted = false;

    void insertActiveEditor() {
      if (activeEditorInserted) return;
      activeEditorInserted = true;
      children.add(_activeEditor(context));
    }

    for (final block in document.blocks) {
      if (!activeEditorInserted && block.range.start >= _activeStart) {
        insertActiveEditor();
      }
      if (_overlapsActiveRange(block)) {
        insertActiveEditor();
        continue;
      }
      children.add(_renderedBlock(context, document, block));
    }

    if (!activeEditorInserted) insertActiveEditor();

    children.add(
      GestureDetector(
        key: const ValueKey<String>('note-markdown-live-editor-end'),
        behavior: HitTestBehavior.opaque,
        onTap: _activateAtEnd,
        child: const SizedBox(height: 36, width: double.infinity),
      ),
    );

    return SingleChildScrollView(
      padding: const EdgeInsets.only(top: 10, bottom: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }

  @override
  void dispose() {
    _activeController
      ..removeListener(_activeControllerChanged)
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
