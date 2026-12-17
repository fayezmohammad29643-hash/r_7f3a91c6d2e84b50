import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';

import '../markdown/note_markdown_renderer.dart';
import '../markdown/editor/note_markdown_document_controller.dart';
import '../markdown/interactive/tables/note_markdown_editable_table.dart';
import '../markdown/interactive/tables/note_markdown_table_controller.dart';
import '../markdown/interactive/tables/note_markdown_table_parser.dart';
import '../markdown/interactive/callouts/note_markdown_editable_callout.dart';
import '../markdown/interactive/code/note_markdown_code_block_source_map.dart';
import '../markdown/interactive/code/note_markdown_code_block_controller.dart';
import '../markdown/interactive/code/note_markdown_code_block_model.dart';
import '../markdown/interactive/code/note_markdown_editable_code_block.dart';
import '../markdown/interactive/math/note_markdown_math_model.dart';
import '../markdown/interactive/math/note_markdown_editable_math.dart';
import '../markdown/interactive/mermaid/note_markdown_mermaid_model.dart';
import '../markdown/interactive/mermaid/note_markdown_mermaid_validator.dart';
import '../markdown/interactive/mermaid/note_markdown_editable_mermaid.dart';
import '../markdown/note_markdown_ast.dart';
import '../utils/note_text_direction.dart';
import '../markdown/editor/note_markdown_decorations.dart';
import '../markdown/editor/note_markdown_live_preview_projection.dart';
import '../markdown/editor/note_markdown_position_map.dart';

/// One source-backed editing surface for the complete Markdown document.
///
/// The TextField displays a transient Live Preview projection while all edits,
/// selections, composing ranges, history and persistence remain source-based.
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
    this.document,
    this.decorations,
    this.attachmentBuilder,
    this.documentController,
    this.onDocumentChanged,
    this.onOpenReference,
    this.openLinkSemanticsLabel = 'Open Markdown link',
  });

  final String source;
  final TextSelection selection;
  final TextRange composingRange;
  final FocusNode focusNode;
  final VoidCallback onUndo;
  final VoidCallback onRedo;
  final List<TextInputFormatter> inputFormatters;
  final ValueChanged<TextEditingValue> onChanged;
  final NoteMarkdownDocument? document;
  final NoteMarkdownDecorations? decorations;
  final NoteMarkdownAttachmentBuilder? attachmentBuilder;
  final NoteMarkdownDocumentController? documentController;
  final VoidCallback? onDocumentChanged;
  final NoteMarkdownReferenceAction? onOpenReference;
  final String openLinkSemanticsLabel;

  @override
  State<NoteMarkdownLiveEditor> createState() => _NoteMarkdownLiveEditorState();
}

class _NoteMarkdownLiveEditorState extends State<NoteMarkdownLiveEditor> {
  late _LivePreviewTextEditingController _controller;
  late NoteMarkdownLivePreviewProjection? _projection;
  late TextEditingValue _sourceValue;
  bool _synchronizing = false;
  NoteMarkdownTableController? _tableController;
  late final NoteMarkdownMermaidValidator _mermaidValidator =
      NoteMarkdownMermaidValidator.forInstalledRenderer();

  @override
  void initState() {
    super.initState();
    _sourceValue = _documentValue();
    _projection = _buildProjection();
    final documentController = widget.documentController;
    if (documentController != null) {
      _tableController = NoteMarkdownTableController(
        documentController: documentController,
      );
    }
    _controller = _LivePreviewTextEditingController(
      value: _displayValue(),
      projection: _projection,
      codeRanges: _codeBlockRanges(),
    )..addListener(_editingValueChanged);
  }

  TextEditingValue _documentValue() => TextEditingValue(
    text: widget.source,
    selection: _safeSelection(widget.selection, widget.source.length),
    composing: _safeComposing(widget.composingRange, widget.source.length),
  );

  NoteMarkdownLivePreviewProjection? _buildProjection() {
    final document = widget.document;
    final decorations = widget.decorations;
    if (document == null ||
        decorations == null ||
        document.source != widget.source) {
      return null;
    }
    return NoteMarkdownLivePreviewProjection(
      document: document,
      decorations: decorations,
      selection: widget.selection,
    );
  }

  TextEditingValue _displayValue() =>
      _projection?.toDisplayValue(_sourceValue) ?? _sourceValue;

  List<TextRange> _codeBlockRanges() {
    final document = widget.document;
    final controller = widget.documentController;
    if (document == null ||
        controller == null ||
        document.source != widget.source ||
        controller.state.source != widget.source) {
      return const [];
    }
    final ranges = <TextRange>[];
    void collect(List<NoteMarkdownNode> nodes) {
      for (final node in nodes) {
        if (node.type == NoteMarkdownNodeType.codeBlock) {
          try {
            final model = NoteMarkdownCodeBlockSourceMap.map(
              state: controller.state,
              node: node,
            );
            ranges.add(
              TextRange(
                start: model.contentRange.start,
                end: model.contentRange.end,
              ),
            );
          } on NoteMarkdownCodeBlockMappingException {
            // Unsupported nested/container forms remain plain Markdown.
          }
        }
        collect(node.children);
      }
    }

    collect(document.blocks);
    return ranges;
  }

  bool _selectionIsInsideCodeBlock() {
    if (_controller.codeRanges.isEmpty) return false;
    final selection =
        _projection?.positionMap.displaySelectionToSource(
          _controller.selection,
        ) ??
        _controller.selection;
    if (!selection.isValid) return false;
    return _controller.codeRanges.any((range) {
      if (selection.isCollapsed) {
        return selection.extentOffset >= range.start &&
            selection.extentOffset <= range.end;
      }
      return selection.start >= range.start && selection.end <= range.end;
    });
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
    if (oldWidget.documentController != widget.documentController) {
      final documentController = widget.documentController;
      _tableController = documentController == null
          ? null
          : NoteMarkdownTableController(documentController: documentController);
    }
    final projectionInputsChanged =
        oldWidget.document != widget.document ||
        oldWidget.decorations != widget.decorations ||
        oldWidget.source != widget.source ||
        oldWidget.selection != widget.selection;
    _sourceValue = _documentValue();
    if (projectionInputsChanged) _projection = _buildProjection();
    final nextDisplayValue = _displayValue();
    _synchronizing = true;
    try {
      _controller
        ..projection = _projection
        ..codeRanges = _codeBlockRanges();
      if (_controller.value != nextDisplayValue) {
        _controller.value = nextDisplayValue;
      }
    } finally {
      _synchronizing = false;
    }
  }

  NoteMarkdownReference? _referenceAtCurrentSelection() {
    final document = widget.document;
    if (document == null) return null;
    final displaySelection = _controller.selection;
    final sourceSelection =
        _projection?.positionMap.displaySelectionToSource(displaySelection) ??
        displaySelection;
    if (!sourceSelection.isValid) return null;
    final offset = sourceSelection.extentOffset;
    NoteMarkdownReference? tappedReference;
    var tappedNodeLength = 1 << 30;

    void visit(List<NoteMarkdownNode> nodes) {
      for (final node in nodes) {
        NoteMarkdownReference? candidate;
        if (node.type == NoteMarkdownNodeType.link ||
            node.type == NoteMarkdownNodeType.image) {
          final referenceStart = int.tryParse(
            node.attributes['referenceRangeStart'] ?? '',
          );
          for (final reference in document.references) {
            if (reference.type != NoteMarkdownReferenceType.tag &&
                reference.range.start == referenceStart &&
                reference.uri == node.destination) {
              candidate = reference;
              break;
            }
          }
        } else if (node.type == NoteMarkdownNodeType.wikiLink) {
          for (final reference in document.references) {
            if (reference.type == NoteMarkdownReferenceType.legacyWikiLink &&
                reference.targetId == node.referenceId &&
                reference.range.start == node.range.start) {
              candidate = reference;
              break;
            }
          }
        }

        // Reference.range points at the destination token in source. Hit
        // testing must use the complete AST node range so visible link labels
        // remain actionable after Markdown syntax has been projected away.
        if (candidate != null &&
            candidate.type != NoteMarkdownReferenceType.attachment &&
            offset >= node.range.start &&
            offset <= node.range.end &&
            node.range.length < tappedNodeLength) {
          tappedReference = candidate;
          tappedNodeLength = node.range.length;
        }
        visit(node.children);
      }
    }

    visit(document.blocks);
    return tappedReference;
  }

  void _activateSelectedReference() {
    final reference = _referenceAtCurrentSelection();
    if (reference != null) widget.onOpenReference?.call(reference);
  }

  void _handleReferenceTap() {
    if (widget.onOpenReference == null || widget.document == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _activateSelectedReference();
    });
  }

  void _editingValueChanged() {
    if (_synchronizing || _controller.value == _displayValue()) return;
    final projection = _projection;
    final nextSourceValue = projection == null
        ? _controller.value
        : projection.toSourceValue(
            previousSourceValue: _sourceValue,
            nextDisplayValue: _controller.value,
          );
    final tableSerializedValue = _tableController
        ?.serializeCellTextEditingValue(
          previousValue: _sourceValue,
          nextValue: nextSourceValue,
        );
    final sourceValue = tableSerializedValue ?? nextSourceValue;
    _sourceValue = sourceValue;
    widget.onChanged(sourceValue);
  }

  Widget _editor(BuildContext context) {
    final tableNavigationActive = _tableController?.hasSelectedCell ?? false;
    final fallback = Directionality.maybeOf(context) ?? TextDirection.ltr;
    return Shortcuts(
      shortcuts: <ShortcutActivator, Intent>{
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
        SingleActivator(LogicalKeyboardKey.enter, control: true):
            _OpenMarkdownReferenceIntent(),
        SingleActivator(LogicalKeyboardKey.enter, meta: true):
            _OpenMarkdownReferenceIntent(),
        if (tableNavigationActive)
          const SingleActivator(LogicalKeyboardKey.tab): _NextTableCellIntent(),
        if (tableNavigationActive)
          const SingleActivator(LogicalKeyboardKey.tab, shift: true):
              _PreviousTableCellIntent(),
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
          _OpenMarkdownReferenceIntent:
              CallbackAction<_OpenMarkdownReferenceIntent>(
                onInvoke: (_) {
                  _activateSelectedReference();
                  return null;
                },
              ),
          _NextTableCellIntent: CallbackAction<_NextTableCellIntent>(
            onInvoke: (_) {
              _tableController?.moveSelection(backwards: false);
              return null;
            },
          ),
          _PreviousTableCellIntent: CallbackAction<_PreviousTableCellIntent>(
            onInvoke: (_) {
              _tableController?.moveSelection(backwards: true);
              return null;
            },
          ),
        },
        child: Padding(
          key: const ValueKey<String>('note-markdown-unified-editing-surface'),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 5),
          child: Semantics(
            customSemanticsActions: <CustomSemanticsAction, VoidCallback>{
              CustomSemanticsAction(label: widget.openLinkSemanticsLabel):
                  _activateSelectedReference,
            },
            child: Semantics(
              label: 'Markdown note content',
              child: TextField(
                key: const ValueKey<String>('note-markdown-content-field'),
                controller: _controller,
                focusNode: widget.focusNode,
                onTap: _handleReferenceTap,
                keyboardType: TextInputType.multiline,
                textInputAction: TextInputAction.newline,
                textCapitalization: TextCapitalization.sentences,
                autocorrect: true,
                enableSuggestions: true,
                inputFormatters: widget.inputFormatters,
                // The unified field temporarily uses LTR paragraph direction
                // while the caret/selection is inside a code body. Bidi handling
                // still applies to Unicode text within that body and the source
                // document returns to its normal direction outside the selection.
                textDirection: _selectionIsInsideCodeBlock()
                    ? TextDirection.ltr
                    : resolveNoteTextDirection(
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
        ),
      ),
    );
  }

  List<Widget> _interactiveCallouts() {
    final document = widget.document;
    final documentController = widget.documentController;
    if (document == null ||
        documentController == null ||
        document.source != widget.source) {
      return const [];
    }
    final nodes = <NoteMarkdownNode>[];
    void collect(List<NoteMarkdownNode> current) {
      for (final node in current) {
        if (node.type == NoteMarkdownNodeType.callout) {
          nodes.add(node);
        }
        collect(node.children);
      }
    }

    collect(document.blocks);
    return [
      for (final node in nodes)
        NoteMarkdownEditableCallout(
          key: ValueKey<String>('interactive-callout-${node.range.start}'),
          node: node,
          documentController: documentController,
          onDocumentChanged: widget.onDocumentChanged,
        ),
    ];
  }

  List<Widget> _interactiveTables() {
    final document = widget.document;
    final tableController = _tableController;
    if (document == null ||
        tableController == null ||
        document.source != widget.source) {
      return const [];
    }
    final nodes = <NoteMarkdownNode>[];
    void collect(List<NoteMarkdownNode> current) {
      for (final node in current) {
        if (node.type == NoteMarkdownNodeType.table) {
          nodes.add(node);
        } else {
          collect(node.children);
        }
      }
    }

    collect(document.blocks);
    const parser = NoteMarkdownTableParser();
    final widgets = <Widget>[];
    for (final node in nodes) {
      final parsed = parser.parse(document, node);
      if (!parsed.isSuccess) continue;
      widgets.add(
        NoteMarkdownEditableTable(
          key: ValueKey<String>('interactive-table-${node.range.start}'),
          table: node,
          model: parsed.model!,
          tableController: tableController,
          documentController: widget.documentController!,
          documentFocusNode: widget.focusNode,
          onDocumentChanged: widget.onDocumentChanged ?? () {},
        ),
      );
    }
    return widgets;
  }

  List<Widget> _interactiveMath() {
    final document = widget.document;
    final documentController = widget.documentController;
    if (document == null ||
        documentController == null ||
        document.source != widget.source) {
      return const [];
    }

    final nodes = <NoteMarkdownNode>[];
    void collect(List<NoteMarkdownNode> current) {
      for (final node in current) {
        if (node.type == NoteMarkdownNodeType.inlineMath ||
            node.type == NoteMarkdownNodeType.mathBlock) {
          nodes.add(node);
        }
        collect(node.children);
      }
    }

    collect(document.blocks);
    final revision = documentController.state.revision;
    final widgets = <Widget>[];
    for (final node in nodes) {
      final model = NoteMarkdownMathModel.tryFromNode(
        source: document.source,
        revision: revision,
        node: node,
      );
      if (model == null) continue;
      widgets.add(
        NoteMarkdownEditableMath(
          key: ValueKey<String>('interactive-math-${node.stableId}-$revision'),
          model: model,
          documentController: documentController,
          onDocumentChanged: widget.onDocumentChanged,
        ),
      );
    }
    return widgets;
  }

  List<Widget> _interactiveMermaid() {
    final document = widget.document;
    final controller = widget.documentController;
    if (document == null ||
        controller == null ||
        document.source != widget.source)
      return const [];
    final nodes = <NoteMarkdownNode>[];
    void collect(List<NoteMarkdownNode> current) {
      for (final node in current) {
        if (node.type == NoteMarkdownNodeType.mermaidBlock) nodes.add(node);
        collect(node.children);
      }
    }

    collect(document.blocks);
    final revision = controller.state.revision;
    final widgets = <Widget>[];
    for (final node in nodes) {
      final model = NoteMarkdownMermaidModel.tryFromNode(
        source: document.source,
        revision: revision,
        node: node,
      );
      if (model == null) continue;
      widgets.add(
        NoteMarkdownEditableMermaid(
          key: ValueKey<String>(
            'interactive-mermaid-${node.stableId}-$revision',
          ),
          model: model,
          documentController: controller,
          validator: _mermaidValidator,
          onDocumentChanged: widget.onDocumentChanged,
        ),
      );
    }
    return widgets;
  }

  List<Widget> _interactiveCodeBlocks() {
    final document = widget.document;
    final controller = widget.documentController;
    if (document == null ||
        controller == null ||
        document.source != widget.source) {
      return const [];
    }

    final nodes = <NoteMarkdownNode>[];
    void collect(List<NoteMarkdownNode> current) {
      for (final node in current) {
        if (node.type == NoteMarkdownNodeType.codeBlock) nodes.add(node);
        collect(node.children);
      }
    }

    collect(document.blocks);
    final revision = controller.state.revision;
    final widgets = <Widget>[];
    for (final node in nodes) {
      late final NoteMarkdownCodeBlockModel model;
      try {
        model = NoteMarkdownCodeBlockSourceMap.map(
          state: controller.state,
          node: node,
        );
      } on NoteMarkdownCodeBlockMappingException {
        continue;
      }
      widgets.add(
        NoteMarkdownEditableCodeBlock(
          key: ValueKey<String>(
            'interactive-code-${node.stableId}-${revision}',
          ),
          model: model,
          onEditBody: () {
            if (controller.state.revision != model.revision) return;
            controller.updateSelection(
              TextSelection(
                baseOffset: model.contentRange.start,
                extentOffset: model.contentRange.end,
              ),
            );
            widget.focusNode.requestFocus();
          },
          onChangeLanguage: (language) {
            if (controller.state.revision != model.revision) return;
            final codeController = NoteMarkdownCodeBlockController(controller);
            final session = codeController.begin(node);
            final result = codeController.changeLanguage(
              session: session,
              language: language,
            );
            if (result.isApplied) widget.onDocumentChanged?.call();
          },
        ),
      );
    }
    return widgets;
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: const EdgeInsets.only(top: 10, bottom: 24),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ..._interactiveCallouts(),
        ..._interactiveTables(),
        ..._interactiveMath(),
        ..._interactiveMermaid(),
        ..._interactiveCodeBlocks(),
        _editor(context),
      ],
    ),
  );

  @override
  void dispose() {
    _controller
      ..removeListener(_editingValueChanged)
      ..dispose();
    super.dispose();
  }
}

class _LivePreviewTextEditingController extends TextEditingController {
  _LivePreviewTextEditingController({
    required TextEditingValue value,
    required this.projection,
    required this.codeRanges,
  }) : super.fromValue(value);

  NoteMarkdownLivePreviewProjection? projection;
  List<TextRange> codeRanges;

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final current = projection;
    if (current == null || text.isEmpty) {
      return TextSpan(style: style, text: text);
    }

    final mappedDecorations = <_MappedPreviewDecoration>[];
    final boundaries = <int>{0, text.length};
    var order = 0;
    for (final decoration in current.decorations.values) {
      if (decoration.isSyntax ||
          !NoteMarkdownLivePreviewProjectionStyle.isPreviewStyle(
            decoration.kind,
          )) {
        continue;
      }
      final mapped = current.positionMap.sourceRangeToDisplay(
        TextRange(start: decoration.range.start, end: decoration.range.end),
        startBias: NoteMarkdownPositionBias.backward,
        endBias: NoteMarkdownPositionBias.forward,
      );
      final start = mapped.start.clamp(0, text.length).toInt();
      final end = mapped.end.clamp(0, text.length).toInt();
      if (end <= start) continue;
      mappedDecorations.add(
        _MappedPreviewDecoration(decoration, start, end, order++),
      );
      boundaries
        ..add(start)
        ..add(end);
    }
    final mappedCodeRanges = <TextRange>[];
    for (final range in codeRanges) {
      final mapped = current.positionMap.sourceRangeToDisplay(
        range,
        startBias: NoteMarkdownPositionBias.backward,
        endBias: NoteMarkdownPositionBias.forward,
      );
      final start = mapped.start.clamp(0, text.length).toInt();
      final end = mapped.end.clamp(0, text.length).toInt();
      if (end <= start) continue;
      mappedCodeRanges.add(TextRange(start: start, end: end));
      boundaries
        ..add(start)
        ..add(end);
    }
    mappedDecorations.sort((a, b) {
      final byStart = a.start.compareTo(b.start);
      return byStart != 0 ? byStart : a.order.compareTo(b.order);
    });
    final sorted = boundaries.toList()..sort();
    final spans = <InlineSpan>[];
    final active = <_MappedPreviewDecoration>[];
    var nextDecoration = 0;
    for (var index = 0; index < sorted.length - 1; index++) {
      final start = sorted[index];
      final end = sorted[index + 1];
      if (end <= start) continue;
      while (nextDecoration < mappedDecorations.length &&
          mappedDecorations[nextDecoration].start <= start) {
        active.add(mappedDecorations[nextDecoration++]);
      }
      active.removeWhere((item) => item.end <= start);
      final sourceOffset = current.positionMap.displayToSource(
        start,
        bias: NoteMarkdownPositionBias.forward,
      );
      var segmentStyle = style ?? const TextStyle();
      for (final mappedDecoration in active) {
        final item = mappedDecoration.decoration;
        if (item.range.start > sourceOffset || item.range.end <= sourceOffset) {
          continue;
        }
        segmentStyle = segmentStyle.merge(switch (item.kind) {
          NoteMarkdownDecorationKind.strong => const TextStyle(
            fontWeight: FontWeight.bold,
          ),
          NoteMarkdownDecorationKind.emphasis => const TextStyle(
            fontStyle: FontStyle.italic,
          ),
          NoteMarkdownDecorationKind.strikethrough => const TextStyle(
            decoration: TextDecoration.lineThrough,
          ),
          NoteMarkdownDecorationKind.inlineCode => const TextStyle(
            fontFamily: 'monospace',
          ),
          NoteMarkdownDecorationKind.link => const TextStyle(
            decoration: TextDecoration.underline,
          ),
          NoteMarkdownDecorationKind.heading => TextStyle(
            fontWeight: FontWeight.w700,
            fontSize: switch (item.level) {
              1 => 30,
              2 => 26,
              3 => 23,
              4 => 20,
              5 => 18,
              _ => 16,
            },
          ),
          NoteMarkdownDecorationKind.blockQuote => TextStyle(
            fontStyle: FontStyle.italic,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
          _ => const TextStyle(),
        });
      }
      if (mappedCodeRanges.any(
        (range) => range.start <= start && range.end >= end,
      )) {
        segmentStyle = segmentStyle.merge(
          const TextStyle(fontFamily: 'monospace'),
        );
      }
      if (withComposing &&
          value.composing.isValid &&
          value.composing.start < end &&
          value.composing.end > start) {
        segmentStyle = segmentStyle.merge(
          const TextStyle(decoration: TextDecoration.underline),
        );
      }
      spans.add(
        TextSpan(text: text.substring(start, end), style: segmentStyle),
      );
    }
    return TextSpan(style: style, children: spans);
  }
}

class _MappedPreviewDecoration {
  const _MappedPreviewDecoration(
    this.decoration,
    this.start,
    this.end,
    this.order,
  );
  final NoteMarkdownDecoration decoration;
  final int start;
  final int end;
  final int order;
}

class NoteMarkdownLivePreviewProjectionStyle {
  static bool isInline(NoteMarkdownDecorationKind kind) => switch (kind) {
    NoteMarkdownDecorationKind.strong ||
    NoteMarkdownDecorationKind.emphasis ||
    NoteMarkdownDecorationKind.strikethrough ||
    NoteMarkdownDecorationKind.inlineCode ||
    NoteMarkdownDecorationKind.link => true,
    _ => false,
  };

  static bool isStructural(NoteMarkdownDecorationKind kind) => switch (kind) {
    NoteMarkdownDecorationKind.heading ||
    NoteMarkdownDecorationKind.listItem ||
    NoteMarkdownDecorationKind.blockQuote => true,
    _ => false,
  };

  static bool isPreviewStyle(NoteMarkdownDecorationKind kind) =>
      isInline(kind) || isStructural(kind);
}

class _OpenMarkdownReferenceIntent extends Intent {
  const _OpenMarkdownReferenceIntent();
}

class _UndoMarkdownIntent extends Intent {
  const _UndoMarkdownIntent();
}

class _RedoMarkdownIntent extends Intent {
  const _RedoMarkdownIntent();
}

class _NextTableCellIntent extends Intent {
  const _NextTableCellIntent();
}

class _PreviousTableCellIntent extends Intent {
  const _PreviousTableCellIntent();
}
