import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;

import 'package:flutter/foundation.dart' show compute, defaultTargetPlatform, TargetPlatform;
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:dart_quill_delta/dart_quill_delta.dart';
import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:flutter_math_fork/flutter_math.dart';

import '../data/note_id_generator.dart';
import '../data/note_media_resolver.dart';
import '../editor/note_quill_document_codec.dart';
import '../editor/note_live_preview_syntax.dart';
import '../models/note_block.dart';
import '../utils/note_table_model.dart';
import '../utils/note_editor_behavior.dart';
import '../utils/note_obsidian_syntax.dart';
import '../utils/note_paired_character_behavior.dart';
import '../utils/note_clipboard_import_parser.dart';
import '../utils/note_text_direction.dart';
import '../utils/note_document_presentation.dart';
import '../utils/note_table_diagnostics.dart';
import '../services/note_log_service.dart';
import 'note_quill_embed_builders.dart';

typedef NoteBlockAction = Future<void> Function(NoteBlock block, int embedOffset);
typedef NoteWikiLinkResolver = Future<NoteBlock?> Function(NoteWikiLink link);

class NoteInlineInternalLink {
  const NoteInlineInternalLink({
    required this.blockId,
    required this.start,
    required this.end,
    required this.url,
    this.displayText,
  });

  final String blockId;
  final int start;
  final int end;
  final String url;
  /// When present, replaces the Obsidian token with its visible alias/title.
  final String? displayText;
}

/// One Quill document and one controller for every persisted note block.
/// Custom blocks are represented as Quill embeds so their edits participate
/// in the same document change stream and undo/redo history as text edits.
class NoteUnifiedEditor extends StatefulWidget {
  const NoteUnifiedEditor({
    super.key,
    required this.pageId,
    required this.blocks,
    this.onChanged,
    this.textDirection,
    this.editable = true,
    this.autoFocus = false,
    this.documentRevision = 0,
    this.padding = const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    this.minHeight,
    this.onDeleteBlock,
    this.onOpenPageLink,
    this.onOpenExternalLink,
    this.onOpenAttachment,
    this.onOpenImage,
    this.onResolveWikiLink,
    this.onLaunchUrl,
    this.onSelectionChanged,
    this.onCaretRectChanged,
    this.mediaResolver,
  });

  final String pageId;
  final List<NoteBlock> blocks;
  final ValueChanged<List<NoteBlock>>? onChanged;
  final TextDirection? textDirection;
  final bool editable;
  final bool autoFocus;
  final int documentRevision;
  final EdgeInsets padding;
  final double? minHeight;
  final NoteBlockAction? onDeleteBlock;
  final NoteBlockAction? onOpenPageLink;
  final NoteBlockAction? onOpenExternalLink;
  final NoteBlockAction? onOpenAttachment;
  final NoteBlockAction? onOpenImage;
  final NoteWikiLinkResolver? onResolveWikiLink;
  final ValueChanged<String>? onLaunchUrl;
  final ValueChanged<int>? onSelectionChanged;
  final ValueChanged<Rect>? onCaretRectChanged;
  final NoteMediaResolver? mediaResolver;

  @override
  NoteUnifiedEditorState createState() => NoteUnifiedEditorState();
}

class NoteUnifiedEditorState extends State<NoteUnifiedEditor> {
  static const MethodChannel _clipboardChannel = MethodChannel('observant/notes_clipboard');
  static const int _clipboardBackgroundParseByteThreshold = 64 * 1024;
  static const int _clipboardBackgroundParseLineThreshold = 1000;
  static const Set<String> _pairedCharacterTriggers = {
    '(', ')', '[', ']', '{', '}', '"', "'", '«', '»', '“', '”', '‘', '’',
  };

  late QuillController _controller;
  late List<NoteBlock> _lastBlocks;
  int _documentGeneration = 0;
  int? _snapshotGeneration;
  List<NoteBlock>? _snapshotCache;
  int? _blockRangesGeneration;
  Map<String, _NoteBlockRange>? _blockRangesCache;
  StreamSubscription<DocChange>? _changeSubscription;
  final FocusNode _editorFocusNode = FocusNode(debugLabel: 'Observant note editor');
  final GlobalKey<EditorState> _quillEditorKey = GlobalKey<EditorState>();
  bool _caretUpdateScheduled = false;
  bool _controllerStateMayNeedFinalSnapshot = false;
  bool _isApplyingChecklistAppearance = false;
  bool _isApplyingMarkdownShortcut = false;
  bool _isApplyingPairedCharacterEdit = false;
  bool _isApplyingAutoDirection = false;
  bool _isApplyingLivePreviewSyntax = false;
  bool _livePreviewSyncScheduled = false;
  _LivePreviewRevealState? _livePreviewReveal;
  bool _isRemovingRange = false;
  bool _isRestoringEmbedSeparator = false;
  String? _pendingBackspaceEmbedId;
  NoteBlock? _pendingBackspaceEmbedBlock;
  int? _pendingBackspaceEmbedOffset;
  String _lastKnownPlainText = '';
  final Set<String> _focusedTableCellIds = <String>{};
  final Map<String, NoteTablePendingFlushCallback> _tablePendingFlushCallbacks = {};
  final Map<String, NoteTablePointerInteractionCallback> _tablePointerInteractionCallbacks = {};
  bool _tableLongPressHandled = false;
  TextSelection? _lastLoggedSelection;
  final Map<int, Stopwatch> _pointerDownTimers = <int, Stopwatch>{};
  int? _focusedTableCellRow;
  int? _focusedTableCellColumn;
  String? _pendingTableAutoFocusBlockId;


  _ActiveEmbedSourceProjection? _activeEmbedSourceProjection;

  bool get isEditingEmbedSource => _activeEmbedSourceProjection != null;

  /// Starts editing an embed's Markdown source in the primary Quill document.
  void editBlockSource(String blockId, {int? sourceCaretOffset}) {
    if (!mounted || !widget.editable) return;
    if (_activeEmbedSourceProjection != null) _hideActiveEmbedSourceProjection();
    final matches = snapshotBlocks().where((item) => item.id == blockId);
    if (matches.isEmpty) return;
    final block = matches.first;
    final offset = _findEmbedOffset(blockId);
    if (offset == null) return;
    _enterEmbedSourceProjection(
      block,
      offset,
      sourceCaretOffset: sourceCaretOffset,
    );
  }

  void _editEmbedSource(
    NoteBlock block, {
    int? sourceCaretOffset,
  }) {
    if (!mounted || !widget.editable) return;
    if (_activeEmbedSourceProjection != null) _hideActiveEmbedSourceProjection();
    final matches = snapshotBlocks().where((item) => item.id == block.id);
    if (matches.isEmpty) return;
    final currentBlock = matches.first;
    final offset = _findEmbedOffset(currentBlock.id);
    if (offset == null) return;
    _enterEmbedSourceProjection(
      currentBlock,
      offset,
      sourceCaretOffset: sourceCaretOffset,
    );
  }

  void _editTableCellSource(NoteBlock block, int row, int column) {
    final rawRows = block.data['table_rows'];
    final rows = rawRows is List
        ? rawRows
            .map((raw) => raw is List
                ? raw.map((cell) => cell?.toString() ?? '').toList()
                : <String>[])
            .toList()
        : <List<String>>[];
    final offset = NoteLivePreviewSyntax.markdownTableCellCaretOffset(
      rows,
      row,
      column,
      hasHeader: block.data['table_has_header'] == true,
    );
    _editEmbedSource(block, sourceCaretOffset: offset);
  }

  void _enterEmbedSourceProjection(
    NoteBlock block,
    int embedOffset, {
    int? sourceCaretOffset,
  }) {
    if (!mounted || !widget.editable || embedOffset < 0) return;
    if (_activeEmbedSourceProjection != null) {
      _hideActiveEmbedSourceProjection();
    }
    if (_livePreviewReveal != null) _hideLivePreviewSyntax();

    final startedAt = Stopwatch()..start();
    final traceId = NoteLogService.instance.nextTraceId();
    final source = NoteLivePreviewSyntax.embedSource(block);
    final caretInSource = (sourceCaretOffset ??
            NoteLivePreviewSyntax.embedSourceCaretOffset(block, source))
        .clamp(0, source.length)
        .toInt();

    _isApplyingLivePreviewSyntax = true;
    try {
      _replaceLivePreviewText(
        embedOffset,
        1,
        source,
        embedOffset + caretInSource,
      );
      final history = _controller.document.history;
      history.lastRecorded = 0;
      _activeEmbedSourceProjection = _ActiveEmbedSourceProjection(
        block: block,
        start: embedOffset,
        end: embedOffset + source.length,
        traceId: traceId,
        historyBaseUndo: List<Delta>.from(history.stack.undo),
        historyBaseRedo: List<Delta>.from(history.stack.redo),
      );
      _invalidateDocumentCaches();
      _lastKnownPlainText = _controller.document.toPlainText();
      _snapshot();
      _editorFocusNode.requestFocus();
      NoteLogService.instance.log(
        level: 'debug',
        scope: 'editor',
        event: 'embed_source_projection_entered',
        message: 'A structured embed was projected into the primary Quill document.',
        traceId: traceId,
        durationMs: startedAt.elapsedMilliseconds,
        metadata: {
          'block_ref': NoteLogService.instance.privateReference('block', block.id),
          'block_type': block.type,
          'controller': 'main_editor',
          'focus_transfer': 'main_editor',
          'same_controller': true,
          'selection_restored': true,
          'source_char_count': source.length,
          'result': 'success',
        },
      );
    } catch (error, stackTrace) {
      _activeEmbedSourceProjection = null;
      NoteLogService.instance.recordCaught(
        scope: 'editor',
        event: 'embed_source_projection_enter_failed',
        message: 'The structured block could not be projected into Markdown source.',
        error: error,
        stackTrace: stackTrace,
        level: 'error',
        traceId: traceId,
      );
      rethrow;
    } finally {
      _isApplyingLivePreviewSyntax = false;
    }
  }

  void _hideActiveEmbedSourceProjection() {
    final projection = _activeEmbedSourceProjection;
    if (projection == null || _isApplyingLivePreviewSyntax) return;

    final stopwatch = Stopwatch()..start();
    final plainText = _controller.document.toPlainText();
    final start = projection.start.clamp(0, plainText.length).toInt();
    final end = projection.end.clamp(start, plainText.length).toInt();
    final source = plainText.substring(start, end);
    final updatedBlock = projection.block.copyWith(
      data: NoteLivePreviewSyntax.projectEmbedSource(projection.block, source),
      updatedAt: DateTime.now(),
    );
    final oldCaret = _controller.selection.isValid
        ? _controller.selection.extentOffset
        : start;
    final projectedLength = end - start;
    final hasSeparator = end < plainText.length &&
        plainText.codeUnitAt(end) == 0x0A;
    final deleteLength = projectedLength + (hasSeparator ? 1 : 0);
    final nextCaret = oldCaret <= start
        ? oldCaret
        : oldCaret >= end
            ? oldCaret - projectedLength + 1
            : start + 1;

    final history = _controller.document.history;
    final currentHistoryDepth = history.stack.undo.length;
    _recordActiveEmbedProjectionState(
      projection,
      currentHistoryDepth,
      updatedBlock,
    );
    final baseDepth = projection.historyBaseUndo.length;
    final hasSourceHistory = projection.maxUndoDepth > baseDepth;

    history.stack.undo
      ..clear()
      ..addAll(projection.historyBaseUndo);
    history.stack.redo
      ..clear()
      ..addAll(hasSourceHistory ? const <Delta>[] : projection.historyBaseRedo);

    _activeEmbedSourceProjection = null;
    _isApplyingLivePreviewSyntax = true;
    try {
      final embed = NoteQuillDocumentCodec.customEmbedInsertJson(
        embedType: NoteQuillDocumentCodec.embedTypeForBlock(updatedBlock.type),
        payload: NoteQuillDocumentCodec.encodeEmbedPayload(updatedBlock),
      );
      final delta = Delta()
        ..retain(start)
        ..delete(deleteLength)
        ..insert(embed)
        ..insert('\n');
      final resultingLength = _controller.document.length - deleteLength + 2;
      final safeCaret = nextCaret
          .clamp(0, (resultingLength - 1).clamp(0, 1 << 30))
          .toInt();

      _composeTransientProjectionDelta(
        delta,
        TextSelection.collapsed(offset: safeCaret),
      );

      if (hasSourceHistory) {
        for (var depth = baseDepth + 1;
            depth <= currentHistoryDepth;
            depth++) {
          final previousBlock =
              projection.blockStatesByUndoDepth[depth - 1] ?? projection.block;
          history.stack.undo.add(_embedProjectionHistoryDelta(start, previousBlock));
        }
        // Redo is LIFO: the shallowest next state must be popped first.
        for (var depth = projection.maxUndoDepth;
            depth > currentHistoryDepth;
            depth--) {
          final nextBlock = projection.blockStatesByUndoDepth[depth];
          if (nextBlock != null) {
            history.stack.redo.add(_embedProjectionHistoryDelta(start, nextBlock));
          }
        }
      }
      history.lastRecorded = 0;

      _invalidateDocumentCaches();
      _lastKnownPlainText = _controller.document.toPlainText();
      final snapshot = _snapshot();
      widget.onChanged?.call(snapshot);
      NoteLogService.instance.log(
        level: 'debug',
        scope: 'editor',
        event: 'embed_source_projection_committed',
        message: 'The edited Markdown source was normalized back to its NoteBlock embed.',
        traceId: projection.traceId,
        durationMs: stopwatch.elapsedMilliseconds,
        metadata: {
          'block_ref': NoteLogService.instance.privateReference('block', updatedBlock.id),
          'block_type': updatedBlock.type,
          'controller': 'main_editor',
          'focus_transfer': 'none',
          'same_controller': true,
          'selection_restored': true,
          'source_char_count': source.length,
          'result': 'success',
        },
      );
    } catch (error, stackTrace) {
      NoteLogService.instance.recordCaught(
        scope: 'editor',
        event: 'embed_source_projection_commit_failed',
        message: 'The Markdown source could not be normalized back to its block.',
        error: error,
        stackTrace: stackTrace,
        level: 'error',
        traceId: projection.traceId,
      );
      rethrow;
    } finally {
      _isApplyingLivePreviewSyntax = false;
    }
  }

  void _recordActiveEmbedProjectionState(
    _ActiveEmbedSourceProjection projection,
    int historyDepth,
    NoteBlock block,
  ) {
    final history = _controller.document.history;
    // Editing after Undo invalidates the abandoned redo branch.
    if (history.stack.redo.isEmpty &&
        projection.maxUndoDepth > historyDepth) {
      projection.blockStatesByUndoDepth.removeWhere(
        (depth, _) => depth > historyDepth,
      );
      projection.maxUndoDepth = historyDepth;
    }
    projection.blockStatesByUndoDepth[historyDepth] = block;
    if (historyDepth > projection.maxUndoDepth) {
      projection.maxUndoDepth = historyDepth;
    }
  }

  Delta _embedProjectionHistoryDelta(int offset, NoteBlock block) {
    return Delta()
      ..retain(offset)
      ..delete(2)
      ..insert(NoteQuillDocumentCodec.customEmbedInsertJson(
        embedType: NoteQuillDocumentCodec.embedTypeForBlock(block.type),
        payload: NoteQuillDocumentCodec.encodeEmbedPayload(block),
      ))
      ..insert('\n');
  }

  List<NoteBlock> _snapshotActiveEmbedProjection() {
    final projection = _activeEmbedSourceProjection;
    if (projection == null) return _snapshot();

    final current = _snapshotCache;
    if (current != null && _snapshotGeneration == _documentGeneration) {
      return current;
    }

    final plainText = _controller.document.toPlainText();
    final start = projection.start.clamp(0, plainText.length).toInt();
    final end = projection.end.clamp(start, plainText.length).toInt();
    final source = plainText.substring(start, end);
    final blockIndex = _lastBlocks.indexWhere(
      (block) => block.id == projection.block.id,
    );
    if (blockIndex < 0) {
      NoteLogService.instance.log(
        level: 'warning',
        scope: 'editor',
        event: 'embed_source_snapshot_block_missing',
        message: 'The active source projection no longer maps to a canonical block.',
        traceId: projection.traceId,
        metadata: {'block_type': projection.block.type},
      );
      _activeEmbedSourceProjection = null;
      _invalidateDocumentCaches();
      return _snapshot();
    }

    // While Markdown is expanded, the only logical NoteBlock that can change
    // is the projected one. Avoid decoding every document line on each key.
    final updatedBlock = projection.block.copyWith(
      data: NoteLivePreviewSyntax.projectEmbedSource(projection.block, source),
      updatedAt: DateTime.now(),
    );
    _recordActiveEmbedProjectionState(
      projection,
      _controller.document.history.stack.undo.length,
      updatedBlock,
    );
    final nextBlocks = List<NoteBlock>.of(_lastBlocks);
    nextBlocks[blockIndex] = updatedBlock;
    final snapshot = List<NoteBlock>.unmodifiable(nextBlocks);
    _lastBlocks = snapshot;
    _snapshotCache = snapshot;
    _snapshotGeneration = _documentGeneration;
    _blockRangesCache = null;
    _blockRangesGeneration = null;
    return snapshot;
  }

  QuillController get controller => _controller;

  /// Returns the active caret rectangle in global screen coordinates.
  Rect? get caretGlobalRect {
    if (_focusedTableCellIds.isNotEmpty) return null;
    final editorState = _quillEditorKey.currentState;
    if (editorState == null || !editorState.mounted) return null;

    final selection = _controller.selection;
    if (!selection.isValid || selection.extentOffset < 0) return null;

    final renderEditor = editorState.renderEditor;
    if (!renderEditor.attached || !renderEditor.hasSize) return null;

    final lastOffset = (_controller.document.length - 1).clamp(0, 1 << 30).toInt();
    final safeOffset = selection.extentOffset.clamp(0, lastOffset).toInt();
    final localCaret = renderEditor.getLocalRectForCaret(
      TextPosition(offset: safeOffset, affinity: selection.affinity),
    );
    final globalTopLeft = renderEditor.localToGlobal(localCaret.topLeft);
    final globalBottomRight = renderEditor.localToGlobal(localCaret.bottomRight);
    return Rect.fromPoints(globalTopLeft, globalBottomRight);
  }

  /// Rechecks caret visibility after the host viewport changes size (for example,
  /// when the software keyboard opens or closes).
  void requestCaretVisibilityUpdate() => _scheduleCaretVisibilityUpdate();

  void unfocusEditor() => _editorFocusNode.unfocus();

  void _handleEditorFocusChanged() {
    NoteLogService.instance.log(
      level: 'debug',
      scope: 'editor',
      event: _editorFocusNode.hasFocus ? 'editor_focus_gained' : 'editor_focus_lost',
      message: 'The unified note editor focus state changed.',
      metadata: {'focused_table_count': _focusedTableCellIds.length},
    );
    if (_editorFocusNode.hasFocus && _focusedTableCellIds.isEmpty) {
      _scheduleCaretVisibilityUpdate();
      _scheduleLivePreviewSyntaxSync();
    } else if (!_editorFocusNode.hasFocus &&
        (_livePreviewReveal != null || _activeEmbedSourceProjection != null)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _editorFocusNode.hasFocus) return;
        _hideActiveEmbedSourceProjection();
        _hideLivePreviewSyntax();
      });
    }
  }

  void _consumeTableAutoFocus(String tableId) {
    if (_pendingTableAutoFocusBlockId == tableId) {
      _pendingTableAutoFocusBlockId = null;
    }
  }

  void _handleTableCellFocusChanged(
    String tableId,
    bool hasFocus, {
    int? row,
    int? column,
  }) {
    if (!mounted) {
      NoteTableDiagnostics.log(
        'editor.focus.callback_ignored',
        tableId: tableId,
        details: {'reason': 'editor_not_mounted', 'hasFocus': hasFocus},
      );
      return;
    }
    NoteTableDiagnostics.log(
      'editor.focus.callback',
      tableId: tableId,
      details: {
        'hasFocus': hasFocus,
        'row': row,
        'column': column,
        'focusedTableCountBefore': _focusedTableCellIds.length,
      },
    );
    var changed = false;
    if (hasFocus) {
      // A single table cell owns the active text editor at any moment. Clear
      // stale IDs before registering the new owner so Quill's caret remains
      // suppressed during focus hand-off between adjacent table embeds.
      changed = _focusedTableCellIds.length != 1 ||
          !_focusedTableCellIds.contains(tableId) ||
          _focusedTableCellRow != row ||
          _focusedTableCellColumn != column;
      if (changed) {
        _focusedTableCellIds
          ..clear()
          ..add(tableId);
        _focusedTableCellRow = row;
        _focusedTableCellColumn = column;
      }
    } else {
      changed = _focusedTableCellIds.remove(tableId);
      if (changed && _focusedTableCellIds.isEmpty) {
        _focusedTableCellRow = null;
        _focusedTableCellColumn = null;
      }
    }
    if (!changed) {
      NoteTableDiagnostics.log(
        'editor.focus.unchanged',
        tableId: tableId,
        details: {
          'hasFocus': hasFocus,
          'focusedTableCount': _focusedTableCellIds.length,
          'row': row,
          'column': column,
        },
      );
      return;
    }
    NoteTableDiagnostics.log(
      'editor.focus.updated',
      tableId: tableId,
      details: {
        'hasFocus': hasFocus,
        'focusedTableCount': _focusedTableCellIds.length,
        'focusedRow': _focusedTableCellRow,
        'focusedColumn': _focusedTableCellColumn,
      },
    );
    setState(() {});
    if (_focusedTableCellIds.isEmpty) _scheduleCaretVisibilityUpdate();
  }

  String? get focusedTableId =>
      _focusedTableCellIds.isEmpty ? null : _focusedTableCellIds.first;

  ({String tableId, int row, int column})? get focusedTableCell {
    final tableId = focusedTableId;
    final row = _focusedTableCellRow;
    final column = _focusedTableCellColumn;
    if (tableId == null || row == null || column == null) return null;
    return (tableId: tableId, row: row, column: column);
  }

  void _registerTablePendingFlush(
    String tableId,
    NoteTablePendingFlushCallback? flushCallback,
  ) {
    if (flushCallback == null) {
      _tablePendingFlushCallbacks.remove(tableId);
    } else {
      _tablePendingFlushCallbacks[tableId] = flushCallback;
    }
  }

  void _registerTablePointerInteraction(
    String tableId,
    NoteTablePointerInteractionCallback? pointerCallback,
  ) {
    if (pointerCallback == null) {
      _tablePointerInteractionCallbacks.remove(tableId);
      NoteTableDiagnostics.log(
        'editor.pointer.unregister',
        tableId: tableId,
        details: {'registeredTables': _tablePointerInteractionCallbacks.length},
      );
    } else {
      _tablePointerInteractionCallbacks[tableId] = pointerCallback;
      NoteTableDiagnostics.log(
        'editor.pointer.register',
        tableId: tableId,
        details: {'registeredTables': _tablePointerInteractionCallbacks.length},
      );
    }
  }

  bool _dispatchTablePointerInteraction(
    Offset globalPosition, {
    required bool longPress,
    required bool activateCell,
    required String source,
  }) {
    final traceId = NoteTableDiagnostics.nextTraceId();
    NoteTableDiagnostics.log(
      'editor.pointer.dispatch_begin',
      traceId: traceId,
      details: {
        'source': source,
        'globalX': globalPosition.dx,
        'globalY': globalPosition.dy,
        'longPress': longPress,
        'activateCell': activateCell,
        'registeredTables': _tablePointerInteractionCallbacks.length,
      },
    );
    // The Quill RenderEditor owns the pointer recognizers for WidgetSpan
    // embeds. Its RenderEmbedProxy can prevent a cell's InkWell from receiving
    // the hit even though the cell is visibly rendered. Route the global point
    // to the table embeds, which resolve their own render geometry and cell.
    for (final entry in _tablePointerInteractionCallbacks.entries.toList(
      growable: false,
    )) {
      NoteTableDiagnostics.log(
        'editor.pointer.dispatch_table',
        tableId: entry.key,
        traceId: traceId,
        details: {'source': source},
      );
      final handled = entry.value(
        traceId,
        globalPosition,
        longPress: longPress,
        activateCell: activateCell,
      );
      NoteTableDiagnostics.log(
        'editor.pointer.dispatch_table_result',
        tableId: entry.key,
        traceId: traceId,
        details: {'handled': handled},
      );
      if (handled) {
        NoteTableDiagnostics.log(
          'editor.pointer.dispatch_handled',
          tableId: entry.key,
          traceId: traceId,
          details: {'source': source},
        );
        return true;
      }
    }
    NoteTableDiagnostics.log(
      'editor.pointer.dispatch_unhandled',
      traceId: traceId,
      details: {'source': source},
    );
    return false;
  }

  String _currentDeltaKey() =>
      jsonEncode(NoteQuillDocumentCodec.canonicalDeltaJson(_controller.document));

  void _handleControllerStateChanged() {
    // The controller listener is synchronous while the change stream may be
    // delivered later. This avoids serializing the full Delta on every edit
    // just to detect a pending final snapshot at disposal.
    _controllerStateMayNeedFinalSnapshot = true;
    if (_focusedTableCellIds.isEmpty) _scheduleCaretVisibilityUpdate();
    final selection = _controller.selection;
    final offset = selection.extentOffset;
    if (offset >= 0) widget.onSelectionChanged?.call(offset);
    if (selection.isValid && selection != _lastLoggedSelection) {
      _lastLoggedSelection = selection;
      NoteLogService.instance.log(
        level: 'debug',
        scope: 'editor',
        event: 'selection_changed',
        message: 'The document selection or caret moved.',
        metadata: {
          'selection_base': selection.baseOffset,
          'selection_extent': selection.extentOffset,
          'selection_collapsed': selection.isCollapsed,
          'document_length': _controller.document.length,
          'focused_table_count': _focusedTableCellIds.length,
        },
      );
    }
    _scheduleLivePreviewSyntaxSync();
  }

  void _scheduleCaretVisibilityUpdate() {
    if (!widget.editable ||
        _focusedTableCellIds.isNotEmpty ||
        !_editorFocusNode.hasFocus ||
        _caretUpdateScheduled) {
      return;
    }
    _caretUpdateScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _caretUpdateScheduled = false;
      if (!mounted ||
          !widget.editable ||
          _focusedTableCellIds.isNotEmpty ||
          !_editorFocusNode.hasFocus) {
        return;
      }
      final bounds = caretGlobalRect;
      if (bounds != null) widget.onCaretRectChanged?.call(bounds);
    });
  }

  @override
  void initState() {
    super.initState();
    _editorFocusNode.addListener(_handleEditorFocusChanged);
    _createController();
  }

  @override
  void didUpdateWidget(covariant NoteUnifiedEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.documentRevision != widget.documentRevision) {
      _replaceController();
    } else if (oldWidget.pageId != widget.pageId ||
        oldWidget.mediaResolver != widget.mediaResolver) {
      _invalidateDocumentCaches();
    }
    if (oldWidget.editable != widget.editable) {
      if (!widget.editable) {
        _hideActiveEmbedSourceProjection();
        _hideLivePreviewSyntax();
      }
      _controller.readOnly = !widget.editable;
      if (!widget.editable) {
        _editorFocusNode.unfocus();
      } else {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _scheduleCaretVisibilityUpdate();
        });
      }
    }
  }

  void _createController() {
    _pendingBackspaceEmbedId = null;
    _pendingBackspaceEmbedBlock = null;
    _pendingBackspaceEmbedOffset = null;
    _invalidateDocumentCaches();
    _lastBlocks = List<NoteBlock>.unmodifiable(widget.blocks);
    _controllerStateMayNeedFinalSnapshot = false;
    _controller = QuillController(
      document: NoteQuillDocumentCodec.toDocument(
        widget.blocks,
        ensureTrailingParagraph: true,
      ),
      selection: const TextSelection.collapsed(offset: 0),
      keepStyleOnNewLine: true,
      readOnly: !widget.editable,
      config: QuillControllerConfig(
        requireScriptFontFeatures: true,
        // Quill 11.6 exposes rich clipboard configuration as experimental.
        // Keep this scoped use because every editor paste path shares this importer.
        // ignore: experimental_member_use
        clipboardConfig: QuillClipboardConfig(
          // All editor paste paths (keyboard shortcut, context menu and the
          // Observant toolbar) pass through the same importer. If no textual
          // clipboard content exists, Flutter Quill keeps its native fallback
          // for image and other supported clipboard payloads.
          // Keep Flutter Quill's rich-paste fallback for platforms where raw
          // HTML clipboard access is not exposed by the OS bridge.
          // ignore: experimental_member_use
          enableExternalRichPaste: true,
          // ignore: experimental_member_use
          onClipboardPaste: _handleSmartClipboardPaste,
        ),
      ),
    );
    _lastKnownPlainText = _controller.document.toPlainText();
    _changeSubscription = _controller.changes.listen(_handleControllerChange);
    _controller.addListener(_handleControllerStateChanged);
    _installEmbedDeletionGuard();
  }

  /// Backspace next to a block embed (image, file, table, chart...) works in
  /// two steps: the first press selects the embed, the second deletes it.
  /// Quill exposes onReplaceText (return false to cancel an edit). It is set
  /// dynamically so a Quill version without the hook simply keeps its normal
  /// behaviour instead of failing to compile.
  void _installEmbedDeletionGuard() {
    try {
      (_controller as dynamic).onReplaceText = _handleReplaceTextRequest;
    } catch (_) {
      // Hook unavailable: default Quill deletion behaviour is kept.
    }
  }

  bool _handleReplaceTextRequest(int index, int len, Object? data) {
    if (!widget.editable || _isRemovingRange) return true;
    final isDeletion = data == null || (data is String && data.isEmpty);
    if (!isDeletion || len <= 0) return true;
    final selection = _controller.selection;
    if (!selection.isValid) return true;

    // Second press: the embed is already selected, so delete its whole block.
    final selectedStart = _selectedEmbedStart(selection);
    if (selectedStart != null &&
        index <= selectedStart &&
        index + len >= selectedStart + 1) {
      _deleteEmbedBlockAt(selectedStart);
      return false;
    }

    // First press: caret at the start of the line right below an embed. The
    // deletion would remove that embed line's line break; select it instead.
    if (len == 1 &&
        selection.isCollapsed &&
        selection.baseOffset == index + 1 &&
        index >= 1 &&
        _charAtOffset(index) == 10 &&
        _charAtOffset(index - 1) == -1) {
      _selectEmbedAt(index - 1);
      return false;
    }
    return true;
  }

  /// Returns the source-document offset of a deleted newline whose
  /// preceding UTF-16 position is a Quill embed. This intentionally handles
  /// one-character delete operations only; broader ranges keep Quill's normal
  /// deletion semantics.
  int? _deletedEmbedSeparatorOffset(Delta change, String previousText) {
    var sourceOffset = 0;
    for (final rawOperation in change.toJson()) {
      final retain = rawOperation['retain'];
      if (retain is num) {
        sourceOffset += retain.toInt();
        continue;
      }
      final deleted = rawOperation['delete'];
      if (deleted is num) {
        final length = deleted.toInt();
        if (length == 1 &&
            sourceOffset > 0 &&
            sourceOffset < previousText.length &&
            previousText.codeUnitAt(sourceOffset) == 0x0A &&
            previousText.codeUnitAt(sourceOffset - 1) == 0xFFFC) {
          return sourceOffset;
        }
        sourceOffset += length;
      }
    }
    return null;
  }

  /// Returns the UTF-16 code unit at a document offset, -1 for an embed, and
  /// null when the offset is outside the document.
  int? _charAtOffset(int target) {
    if (target < 0) return null;
    var offset = 0;
    for (final raw in NoteQuillDocumentCodec.canonicalDeltaJson(_controller.document)) {
      if (raw is! Map) continue;
      final insert = raw['insert'];
      if (insert is String) {
        if (target < offset + insert.length) {
          return insert.codeUnitAt(target - offset);
        }
        offset += insert.length;
      } else {
        if (offset == target) return -1;
        offset++;
      }
    }
    return null;
  }

  int? _selectedEmbedStart(TextSelection selection) {
    if (selection.isCollapsed) return null;
    final length = selection.end - selection.start;
    if (length < 1 || length > 2) return null;
    return _charAtOffset(selection.start) == -1 ? selection.start : null;
  }

  void _selectEmbedAt(int embedOffset) {
    _controller.updateSelection(
      TextSelection(baseOffset: embedOffset, extentOffset: embedOffset + 1),
      ChangeSource.local,
    );
  }

  void _clearPendingBackspaceEmbed() {
    _pendingBackspaceEmbedId = null;
    _pendingBackspaceEmbedBlock = null;
    _pendingBackspaceEmbedOffset = null;
  }

  /// Quill emits a retain-only local change when the embed selection is
  /// synchronized after the first Backspace. It does not modify document
  /// content and must not consume the pending second-Backspace action.
  bool _isSelectionOnlyRetainChange(Delta change) {
    final operations = change.toJson();
    return operations.isNotEmpty &&
        operations.every(
          (operation) =>
              operation['retain'] is num &&
              !operation.containsKey('insert') &&
              !operation.containsKey('delete'),
        );
  }

  bool _selectionStillTargetsEmbedAt(int embedOffset) {
    final selection = _controller.selection;
    return selection.isValid &&
        !selection.isCollapsed &&
        selection.start == embedOffset &&
        selection.end == embedOffset + 1 &&
        _charAtOffset(embedOffset) == -1;
  }

  /// A raw soft-keyboard Delta can remove the line separator after a block
  /// embed before the controller listener runs. Restore the canonical embed
  /// and an editable line before handing deletion to the host page. Returning
  /// an offset only after the embed is readable from the live Delta prevents
  /// the page from scheduling attachment cleanup for a stale snapshot block.
  int? _restorePendingBlockEmbedForDelete(
    NoteBlock block,
    int expectedOffset,
  ) {
    final wasRestoring = _isRestoringEmbedSeparator;
    _isRestoringEmbedSeparator = true;
    try {
      var embedOffset = _findEmbedOffset(block.id);
      if (embedOffset == null) {
        final document = _controller.document;
        final plainText = document.toPlainText();
        final lastValidOffset = (document.length - 1)
            .clamp(0, 1 << 30)
            .toInt();
        final safeOffset = expectedOffset.clamp(0, lastValidOffset).toInt();
        final nextCharacter = safeOffset < plainText.length
            ? plainText.codeUnitAt(safeOffset)
            : null;
        final change = Delta()
          ..retain(safeOffset)
          ..insert(NoteQuillDocumentCodec.customEmbedInsertJson(
            embedType: NoteQuillDocumentCodec.embedTypeForBlock(block.type),
            payload: NoteQuillDocumentCodec.encodeEmbedPayload(block),
          ));
        if (nextCharacter == 0x0A) change.delete(1);
        change.insert('\n');
        _composeTransientProjectionDelta(
          change,
          TextSelection.collapsed(offset: safeOffset + 1),
        );
        // Never treat the expected offset as proof that the embed was restored.
        // The host must be able to resolve the original ID from the live Delta.
        embedOffset = _findEmbedOffset(block.id);
      }

      if (embedOffset == null || embeddedBlockById(block.id) == null) {
        return null;
      }

      final currentText = _controller.document.toPlainText();
      final hasEmbedSeparator = embedOffset + 1 < currentText.length &&
          currentText.codeUnitAt(embedOffset + 1) == 0x0A;
      final hasFollowingLine = embedOffset + 2 < currentText.length;
      if (!hasEmbedSeparator || !hasFollowingLine) {
        // If only Quill's mandatory terminal newline follows the embed, insert
        // before that newline. This preserves the final-line invariant and
        // leaves a real empty paragraph below the media block for the caret.
        final insertOffset = embedOffset + 1;
        final restoreEditableLine = Delta()
          ..retain(insertOffset)
          ..insert('\n');
        _composeTransientProjectionDelta(
          restoreEditableLine,
          TextSelection.collapsed(offset: insertOffset + 1),
        );
      }

      final restoredOffset = _findEmbedOffset(block.id);
      if (restoredOffset == null || embeddedBlockById(block.id) == null) {
        return null;
      }
      final restoredText = _controller.document.toPlainText();
      final hasRestoredSeparator = restoredOffset + 1 < restoredText.length &&
          restoredText.codeUnitAt(restoredOffset + 1) == 0x0A;
      final hasRestoredEditableLine = restoredOffset + 2 < restoredText.length;
      if (!hasRestoredSeparator || !hasRestoredEditableLine) return null;
      return restoredOffset;
    } finally {
      _isRestoringEmbedSeparator = wasRestoring;
      _lastKnownPlainText = _controller.document.toPlainText();
    }
  }

  /// Returns true when the incoming change deletes either the pending embed
  /// itself or the line separator immediately following it. This uses source
  /// coordinates from the Delta and remains reliable even when the raw IME
  /// deletion has already caused Quill to merge the terminal line.
  bool _changeDeletesPendingEmbed(Delta change, int embedOffset) {
    var sourceOffset = 0;
    for (final operation in change.toJson()) {
      final retain = operation['retain'];
      if (retain is num) {
        sourceOffset += retain.toInt();
        continue;
      }
      final deleted = operation['delete'];
      if (deleted is! num) continue;
      final deleteEnd = sourceOffset + deleted.toInt();
      final deletesEmbed =
          sourceOffset <= embedOffset && embedOffset < deleteEnd;
      final separatorOffset = embedOffset + 1;
      final deletesSeparator =
          sourceOffset <= separatorOffset && separatorOffset < deleteEnd;
      if (deletesEmbed || deletesSeparator) return true;
      sourceOffset = deleteEnd;
    }
    return false;
  }

  void _deleteEmbedBlockAt(int embedOffset) {
    final block = blockAtEmbedOffset(embedOffset);
    final handler = widget.onDeleteBlock;
    if (block == null) return;

    // blockAtEmbedOffset can intentionally fall back to the last snapshot for
    // recovery/navigation. Deletion callbacks are stricter: media cleanup must
    // only run while the same block is still present in the canonical live Delta.
    final liveBlock = embeddedBlockById(block.id);
    if (handler != null) {
      if (liveBlock == null) return;
      final liveOffset = _findEmbedOffset(liveBlock.id) ?? embedOffset;
      unawaited(handler(liveBlock, liveOffset));
    } else {
      removeBlockAtEmbedOffset(embedOffset);
    }
  }

  /// Gives the editor focus (used after inserting media so the caret shows on
  /// the new line below it).
  void focusEditor() {
    if (mounted && widget.editable) _editorFocusNode.requestFocus();
  }

  void _handleControllerChange(DocChange change) {
    if (change.source != ChangeSource.local) {
      _invalidateDocumentCaches();
      _lastKnownPlainText = _controller.document.toPlainText();
      return;
    }
    final previousBlocks = _snapshotCache ?? _lastBlocks;
    final incrementalEdit = _prepareIncrementalBlockEdit(
      change,
      previousBlocks: previousBlocks,
      previousText: _lastKnownPlainText,
      previousRanges: _blockRangesCache,
    );
    _invalidateDocumentCaches();
    final traceId = NoteLogService.instance.nextTraceId();
    final stopwatch = Stopwatch()..start();
    final operations = change.change.toJson();
    var insertCount = 0;
    var deleteCount = 0;
    var retainCount = 0;
    var insertedLength = 0;
    var deletedLength = 0;
    var attributeChangeCount = 0;
    for (final operation in operations) {
      final inserted = operation['insert'];
      if (operation.containsKey('insert')) {
        insertCount++;
        insertedLength += inserted is String ? inserted.length : inserted is Map ? 1 : 0;
      }
      final deleted = operation['delete'];
      if (deleted is num) {
        deleteCount++;
        deletedLength += deleted.toInt();
      }
      if (operation.containsKey('retain')) retainCount++;
      final attributes = operation['attributes'];
      if (attributes is Map && attributes.isNotEmpty) {
        attributeChangeCount++;
      }
    }
    final previousSelection = _lastLoggedSelection ?? _controller.selection;
    final operationType = insertedLength > 0 && deletedLength > 0
        ? 'mixed'
        : insertedLength > 0
            ? 'insert'
            : deletedLength > 0
                ? 'delete'
                : attributeChangeCount > 0
                    ? 'format'
                    : 'unknown';
    NoteLogService.instance.log(
      level: 'debug',
      scope: 'editor',
      event: 'document_change_received',
      message: 'A Quill document transaction was received.',
      traceId: traceId,
      metadata: {
        'change_source': change.source.name,
        'op_count': operations.length,
        'insert_count': insertCount,
        'delete_count': deleteCount,
        'retain_count': retainCount,
        'attribute_change_count': attributeChangeCount,
        'operation': operationType,
        'inserted_length': insertedLength,
        'deleted_length': deletedLength,
        'previous_caret': previousSelection.extentOffset,
        'current_caret': _controller.selection.extentOffset,
        'previous_selection_base': previousSelection.baseOffset,
        'previous_selection_extent': previousSelection.extentOffset,
        'current_selection_base': _controller.selection.baseOffset,
        'current_selection_extent': _controller.selection.extentOffset,
        'document_length': _controller.document.length,
      },
    );
    try {
      _handleControllerChangeInternal(
        change,
        previousBlocks: previousBlocks,
        incrementalEdit: incrementalEdit,
      );
    } catch (error, stackTrace) {
      NoteLogService.instance.recordCaught(
        scope: 'editor',
        event: 'document_change_handler_failed',
        message: 'The editor failed while processing a document transaction.',
        error: error,
        stackTrace: stackTrace,
        level: 'error',
        traceId: traceId,
      );
      rethrow;
    } finally {
      stopwatch.stop();
      NoteLogService.instance.log(
        level: 'debug',
        scope: 'editor',
        event: 'document_change_processed',
        message: 'Quill document transaction processing finished.',
        traceId: traceId,
        durationMs: stopwatch.elapsedMilliseconds,
        metadata: {
          'document_length': _controller.document.length,
          'change_source': change.source.name,
        },
      );
    }
  }

  void _handleControllerChangeInternal(
    DocChange change, {
    required List<NoteBlock> previousBlocks,
    _IncrementalBlockEdit? incrementalEdit,
  }) {
    // Mobile soft keyboards can send a raw Delta that removes the newline
    // immediately following a block embed. Preserve the two-step Backspace
    // contract even when that edit bypasses Quill's onReplaceText hook.
    if (!_isRestoringEmbedSeparator &&
        !_isRemovingRange &&
        mounted &&
        widget.editable &&
        change.source == ChangeSource.local) {
      final pendingBlock = _pendingBackspaceEmbedBlock;
      final pendingOffset = _pendingBackspaceEmbedOffset;
      final pendingIdMatches = pendingBlock != null &&
          _pendingBackspaceEmbedId == pendingBlock.id;
      final preservesPendingSelection =
          pendingIdMatches &&
          pendingOffset != null &&
          _isSelectionOnlyRetainChange(change.change) &&
          _selectionStillTargetsEmbedAt(pendingOffset);
      if (pendingBlock != null &&
          pendingOffset != null &&
          pendingIdMatches &&
          _changeDeletesPendingEmbed(change.change, pendingOffset)) {
        final liveOffset = _restorePendingBlockEmbedForDelete(
          pendingBlock,
          pendingOffset,
        );
        if (liveOffset != null && embeddedBlockById(pendingBlock.id) != null) {
          _clearPendingBackspaceEmbed();
          _deleteEmbedBlockAt(liveOffset);
        }
        _lastKnownPlainText = _controller.document.toPlainText();
        return;
      }

      final deletedSeparatorOffset = _deletedEmbedSeparatorOffset(
        change.change,
        _lastKnownPlainText,
      );
      if (deletedSeparatorOffset != null) {
        final embedOffset = deletedSeparatorOffset - 1;
        final block = blockAtEmbedOffset(embedOffset);
        if (block != null) {
          _pendingBackspaceEmbedId = block.id;
          _pendingBackspaceEmbedBlock = block;
          _pendingBackspaceEmbedOffset = embedOffset;
          final restoredOffset =
              _restorePendingBlockEmbedForDelete(block, embedOffset);
          final selectedOffset = restoredOffset ?? embedOffset;
          _pendingBackspaceEmbedOffset = selectedOffset;
          _selectEmbedAt(selectedOffset);
          return;
        }
        _clearPendingBackspaceEmbed();
      } else if (!preservesPendingSelection) {
        _clearPendingBackspaceEmbed();
      }
    }

    // Keep the active syntax projection aligned with edits made between its
    // temporary Markdown delimiters. The projection is never persisted as raw
    // marker text; _snapshot normalizes it back to NoteBlock data.
    // Map transient source ranges through every external document change,
    // including undo/redo transactions that Quill may classify as remote.
    // The editor's own projection insert/remove Deltas are excluded by the
    // _isApplyingLivePreviewSyntax guard above, so range coordinates remain
    // attached to the same logical block throughout the full history lifecycle.
    if (!_isApplyingLivePreviewSyntax &&
        _livePreviewReveal != null &&
        change.source == ChangeSource.local) {
      _livePreviewReveal = _livePreviewReveal!.mappedThrough(change.change.toJson());
      if (!_livePreviewMarkersIntact(_livePreviewReveal!)) {
        _livePreviewReveal = null;
      }
    }
    if (!_isApplyingLivePreviewSyntax &&
        _activeEmbedSourceProjection != null &&
        change.source == ChangeSource.local) {
      _activeEmbedSourceProjection = _activeEmbedSourceProjection!
          .mappedThrough(change.change.toJson());
    }
    // Keep the baseline synchronized even for formatting and programmatic
    // changes. Only a local, single-character edit is eligible for pairing.
    final previousText = _lastKnownPlainText;
    final currentText = _controller.document.toPlainText();
    _lastKnownPlainText = currentText;

    if (mounted &&
        !_isApplyingAutoDirection &&
        _controller.document.history.lastRecorded != 0) {
      _syncAutomaticLineDirections(change.change, currentText, previousText);
    }

    if (mounted &&
        change.source == ChangeSource.local &&
        _activeEmbedSourceProjection != null) {
      widget.onChanged?.call(_snapshotActiveEmbedProjection());
      return;
    }

    if (change.source != ChangeSource.local ||
        !mounted ||
        _isApplyingChecklistAppearance ||
        _isApplyingMarkdownShortcut ||
        _isApplyingPairedCharacterEdit ||
        _isApplyingAutoDirection ||
        _isApplyingLivePreviewSyntax) {
      return;
    }

    final hasMarkdownBoundary = _changeContainsMarkdownBoundary(change.change);
    if (hasMarkdownBoundary) {
      _isApplyingMarkdownShortcut = true;
      try {
        _applyLiveMarkdownShortcut(change, plainText: currentText);
      } finally {
        _isApplyingMarkdownShortcut = false;
      }
      // Only shortcut characters need a second plain-text read; normal typing
      // reuses the one string already needed for Backspace/pairing semantics.
      final textAfterMarkdown = _controller.document.toPlainText();
      if (textAfterMarkdown == currentText &&
          _changeMayAffectPairedCharacters(change.change, previousText)) {
        _applyPairedCharacterBehavior(previousText, currentText);
      } else {
        _lastKnownPlainText = textAfterMarkdown;
      }
    } else if (_changeMayAffectPairedCharacters(change.change, previousText)) {
      _applyPairedCharacterBehavior(previousText, currentText);
    }

    var snapshot = incrementalEdit == null
        ? _snapshot()
        : _updateSingleBlockSnapshot(incrementalEdit, previousBlocks);
    final previousById = <String, NoteBlock>{
      for (final block in previousBlocks) block.id: block,
    };
    final transitioned = <NoteBlock>[];
    for (final block in snapshot) {
      if (block.type != 'checklist') continue;
      final previous = previousById[block.id];
      if (previous == null) continue;
      final wasChecked = previous.data['checked'] == true;
      final isChecked = block.data['checked'] == true;
      if (wasChecked != isChecked) transitioned.add(block);
    }

    if (transitioned.isNotEmpty) {
      for (final block in transitioned) {
        final previous = previousById[block.id]!;
        final wasChecked = previous.data['checked'] == true;
        final isChecked = block.data['checked'] == true;
        final previousCaret = _lastLoggedSelection?.extentOffset;
        NoteLogService.instance.log(
          level: 'debug',
          scope: 'editor',
          event: 'checklist_interaction',
          message: 'A checklist item changed its checked state.',
          traceId: NoteLogService.instance.nextTraceId(),
          metadata: {
            'block_ref': NoteLogService.instance.privateReference('block', block.id),
            'previous_state': wasChecked ? 'checked' : 'unchecked',
            'new_state': isChecked ? 'checked' : 'unchecked',
            'caret_moved': previousCaret != null && previousCaret != _controller.selection.extentOffset,
            'direction': block.data['direction']?.toString(),
            'document_length': _controller.document.length,
          },
        );
      }
      _isApplyingChecklistAppearance = true;
      try {
        for (final block in transitioned) {
          _applyChecklistAppearance(block, checked: block.data['checked'] == true);
        }
      } finally {
        _isApplyingChecklistAppearance = false;
      }
      snapshot = _snapshot();
    }
    widget.onChanged?.call(snapshot);
    _controllerStateMayNeedFinalSnapshot = false;
  }

  /// Applies a direction attribute to each Quill line independently.
  /// Delta block attributes live on the newline operation, so mixed Arabic
  /// and English notes retain their intended direction without depending on
  /// the app's current locale.
  bool _isSimpleSingleLineTextEdit(Delta change, String previousText) {
    var oldOffset = 0;
    var changedLength = 0;
    for (final operation in change.toJson()) {
      final retain = operation['retain'];
      if (retain is num) {
        final attributes = operation['attributes'];
        if (attributes is Map && attributes.isNotEmpty) return false;
        oldOffset += retain.toInt();
        continue;
      }

      final deleted = operation['delete'];
      if (deleted is num) {
        final length = deleted.toInt();
        final end = oldOffset + length;
        if (length <= 0 ||
            end > previousText.length ||
            previousText.substring(oldOffset, end).contains('\n') ||
            previousText.substring(oldOffset, end).contains('\uFFFC')) {
          return false;
        }
        changedLength += length;
        oldOffset = end;
        continue;
      }

      if (operation.containsKey('insert')) {
        final insert = operation['insert'];
        if (insert is! String ||
            insert.isEmpty ||
            insert.contains('\n') ||
            insert.contains('\uFFFC')) {
          return false;
        }
        changedLength += insert.length;
      }
    }
    return changedLength > 0 && changedLength <= 2;
  }

  ({int start, int end})? _changedRangeInCurrentDocument(Delta change) {
    var newOffset = 0;
    int? changedStart;
    int? changedEnd;

    for (final operation in change.toJson()) {
      final retain = operation['retain'];
      if (retain is num) {
        final length = retain.toInt();
        final attributes = operation['attributes'];
        if (attributes is Map && attributes.isNotEmpty) {
          changedStart ??= newOffset;
          changedEnd = newOffset + length;
        }
        newOffset += length;
        continue;
      }
      final deleted = operation['delete'];
      if (deleted is num) {
        changedStart ??= newOffset;
        changedEnd ??= newOffset;
        continue;
      }
      if (operation.containsKey('insert')) {
        final insert = operation['insert'];
        final length = insert is String ? insert.length : 1;
        changedStart ??= newOffset;
        newOffset += length;
        changedEnd = newOffset;
      }
    }

    if (changedStart == null) return null;
    return (start: changedStart, end: changedEnd ?? changedStart);
  }

  /// Recomputes only the edited line for ordinary single-line text input.
  /// Structural, multiline, embed and formatting transactions retain the
  /// canonical full-document path to protect Quill block attributes.
  void _syncAutomaticLineDirections(
    Delta change,
    String documentText,
    String previousText,
  ) {
    if (_isApplyingAutoDirection || !widget.editable) return;
    if (!_isSimpleSingleLineTextEdit(change, previousText)) {
      _syncAutomaticLineDirectionsFull();
      return;
    }

    final changedRange = _changedRangeInCurrentDocument(change);
    if (changedRange == null) return;
    final safeStart = changedRange.start.clamp(0, documentText.length).toInt();
    final safeEnd = changedRange.end.clamp(safeStart, documentText.length).toInt();
    final lineStart = safeStart == 0
        ? 0
        : documentText.lastIndexOf('\n', safeStart - 1) + 1;
    final nextLineBreak = documentText.indexOf('\n', safeEnd);
    final lineEnd = nextLineBreak < 0 ? documentText.length : nextLineBreak + 1;
    if (lineEnd <= lineStart) return;

    final fragment = _controller.document.toDelta().slice(lineStart, lineEnd);
    final pending = <(int, String)>[];
    final lineText = StringBuffer();
    var offset = 0;

    for (final raw in fragment.toJson()) {
      final insert = raw['insert'];
      final attributes = raw['attributes'] is Map
          ? (raw['attributes'] as Map).map((key, value) => MapEntry(key.toString(), value))
          : const <String, dynamic>{};
      if (insert is! String) {
        offset++;
        continue;
      }
      for (var index = 0; index < insert.length; index++) {
        final codeUnit = insert.codeUnitAt(index);
        if (codeUnit != 0x0A) {
          lineText.writeCharCode(codeUnit);
          continue;
        }
        final isCode = attributes['code-block'] == true;
        final metadata = NoteQuillDocumentCodec.decodeLineMetadata(attributes['token']);
        final rawData = metadata['data'];
        final codeData = rawData is Map
            ? rawData.map((key, value) => MapEntry(key.toString(), value))
            : const <String, dynamic>{};
        final codeLanguage = codeData['code_language']?.toString().toLowerCase();
        final isTabularCode = codeLanguage == 'csv' || codeLanguage == 'tsv';
        final direction = isCode && !isTabularCode
            ? 'ltr'
            : (resolveNoteTextDirection(
                        lineText.toString(),
                        fallback: widget.textDirection ?? TextDirection.ltr,
                      ) == TextDirection.rtl
                  ? 'rtl'
                  : 'ltr');
        if (attributes['direction']?.toString() != direction) {
          pending.add((lineStart + offset + index, direction));
        }
        lineText.clear();
      }
      offset += insert.length;
    }

    if (pending.isEmpty) return;
    _isApplyingAutoDirection = true;
    try {
      for (final item in pending.reversed) {
        _controller.formatText(item.$1, 1, DirectionAttribute(item.$2));
      }
    } finally {
      _isApplyingAutoDirection = false;
    }
  }

  /// Canonical fallback for operations that can alter block boundaries,
  /// embeds, or newline attributes.
  void _syncAutomaticLineDirectionsFull() {
    if (_isApplyingAutoDirection || !widget.editable) return;
    final operations = NoteQuillDocumentCodec.canonicalDeltaJson(_controller.document);
    final pending = <(int, String)>[];
    final lineText = StringBuffer();
    var offset = 0;

    for (final raw in operations) {
      final insert = raw['insert'];
      final attributes = raw['attributes'] is Map
          ? (raw['attributes'] as Map).map((key, value) => MapEntry(key.toString(), value))
          : const <String, dynamic>{};
      if (insert is! String) {
        offset++;
        continue;
      }
      for (var index = 0; index < insert.length; index++) {
        final codeUnit = insert.codeUnitAt(index);
        if (codeUnit != 0x0A) {
          lineText.writeCharCode(codeUnit);
          continue;
        }
        final isCode = attributes['code-block'] == true;
        final metadata = NoteQuillDocumentCodec.decodeLineMetadata(attributes['token']);
        final rawData = metadata['data'];
        final codeData = rawData is Map
            ? rawData.map((key, value) => MapEntry(key.toString(), value))
            : const <String, dynamic>{};
        final codeLanguage = codeData['code_language']?.toString().toLowerCase();
        final isTabularCode = codeLanguage == 'csv' || codeLanguage == 'tsv';
        final direction = isCode && !isTabularCode
            ? 'ltr'
            : (resolveNoteTextDirection(
                        lineText.toString(),
                        fallback: widget.textDirection ?? TextDirection.ltr,
                      ) == TextDirection.rtl
                  ? 'rtl'
                  : 'ltr');
        if (attributes['direction']?.toString() != direction) {
          pending.add((offset + index, direction));
        }
        lineText.clear();
      }
      offset += insert.length;
    }

    if (pending.isEmpty) return;
    _isApplyingAutoDirection = true;
    try {
      for (final item in pending.reversed) {
        _controller.formatText(item.$1, 1, DirectionAttribute(item.$2));
      }
    } finally {
      _isApplyingAutoDirection = false;
    }
  }

  void _replaceController() {
    // The visible Markdown markers are only a temporary projection of the
    // canonical NoteBlock data. Remove that projection before replacing the
    // Quill controller so a parent revision can never persist marker text or
    // leave a stale reveal state attached to the new document.
    if (_activeEmbedSourceProjection != null) _hideActiveEmbedSourceProjection();
    if (_livePreviewReveal != null) _hideLivePreviewSyntax();
    final oldSelection = _controller.selection;
    final hadFocus = _editorFocusNode.hasFocus;
    unawaited(_changeSubscription?.cancel());
    _controller.removeListener(_handleControllerStateChanged);
    _controller.dispose();
    _createController();
    final lastCaretOffset = (_controller.document.length - 1).clamp(0, 1 << 30).toInt();
    _controller.updateSelection(
      TextSelection(
        baseOffset: oldSelection.baseOffset.clamp(0, lastCaretOffset).toInt(),
        extentOffset: oldSelection.extentOffset.clamp(0, lastCaretOffset).toInt(),
        affinity: oldSelection.affinity,
        isDirectional: oldSelection.isDirectional,
      ),
      ChangeSource.local,
    );
    if (mounted) setState(() {});
    if (hadFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _editorFocusNode.requestFocus();
      });
    }
  }

  void _invalidateDocumentCaches() {
    _documentGeneration++;
    _snapshotGeneration = null;
    _snapshotCache = null;
    _blockRangesGeneration = null;
    _blockRangesCache = null;
  }

  _IncrementalBlockEdit? _prepareIncrementalBlockEdit(
    DocChange change, {
    required List<NoteBlock> previousBlocks,
    required String previousText,
    required Map<String, _NoteBlockRange>? previousRanges,
  }) {
    if (change.source != ChangeSource.local ||
        _livePreviewReveal != null ||
        _activeEmbedSourceProjection != null ||
        _changeContainsMarkdownBoundary(change.change) ||
        _changeMayAffectPairedCharacters(change.change, previousText) ||
        previousRanges == null ||
        _blockRangesGeneration != _documentGeneration) {
      return null;
    }

    var oldOffset = 0;
    int? changedStart;
    var changedEnd = -1;
    var sawChange = false;

    for (final raw in change.change.toJson()) {
      final operation = raw;
      final retain = operation['retain'];
      if (retain is num) {
        final length = retain.toInt();
        final attributes = operation['attributes'];
        if (attributes is Map && attributes.isNotEmpty) {
          changedStart ??= oldOffset;
          final end = oldOffset + length;
          if (end > changedEnd) changedEnd = end;
          sawChange = true;
        }
        oldOffset += length;
        continue;
      }

      final deleted = operation['delete'];
      if (deleted is num) {
        final length = deleted.toInt();
        changedStart ??= oldOffset;
        final end = oldOffset + length;
        if (end > changedEnd) changedEnd = end;
        oldOffset += length;
        sawChange = true;
        continue;
      }

      if (operation.containsKey('insert')) {
        final insert = operation['insert'];
        if (insert is! String ||
            insert.contains('\n') ||
            insert.contains('\uFFFC')) {
          return null;
        }
        changedStart ??= oldOffset;
        if (oldOffset > changedEnd) changedEnd = oldOffset;
        sawChange = true;
      }
    }

    if (!sawChange || changedStart == null) return null;
    final start = changedStart;
    final end = changedEnd < start ? start : changedEnd;
    if (end > previousText.length || start > previousText.length) return null;
    final deletedText = previousText.substring(start, end);
    if (deletedText.contains('\n') || deletedText.contains('\uFFFC')) return null;

    const editableTextTypes = {
      'paragraph',
      'heading',
      'bullet',
      'numbered',
      'checklist',
      'quote',
      'code',
      'footnote_definition',
    };
    var selectedIndex = -1;
    _NoteBlockRange? selectedRange;
    // NoteBlocks and their primary ranges follow document order. Resolve a
    // one-block text edit with binary search instead of scanning every block
    // on every keystroke. Fall back to the defensive scan if a legacy block
    // has no range entry or a non-monotonic range map.
    var low = 0;
    var high = previousBlocks.length - 1;
    var orderedRanges = true;
    while (low <= high) {
      final index = low + ((high - low) >> 1);
      final block = previousBlocks[index];
      final range = previousRanges[block.id];
      if (range == null || range.end < range.start) {
        orderedRanges = false;
        break;
      }
      final contentEnd = range.end - 1; // Exclude the terminating newline.
      if (start < range.start) {
        high = index - 1;
      } else if (start >= contentEnd) {
        low = index + 1;
      } else {
        if (editableTextTypes.contains(block.type) && end <= contentEnd) {
          selectedIndex = index;
          selectedRange = range;
        }
        break;
      }
    }
    if (!orderedRanges) {
      for (var index = 0; index < previousBlocks.length; index++) {
        final block = previousBlocks[index];
        if (!editableTextTypes.contains(block.type)) continue;
        final range = previousRanges[block.id];
        if (range == null || range.end <= range.start) continue;
        final contentEnd = range.end - 1;
        if (start < range.start || start >= contentEnd || end > contentEnd) {
          continue;
        }
        selectedIndex = index;
        selectedRange = range;
        break;
      }
    }
    if (selectedIndex < 0 || selectedRange == null) return null;

    return _IncrementalBlockEdit(
      blockIndex: selectedIndex,
      blockId: previousBlocks[selectedIndex].id,
      previousRange: selectedRange,
      previousRanges: previousRanges,
      changeOperations: change.change.toJson(),
    );
  }

  bool _changeMayAffectPairedCharacters(
    Delta change,
    String previousText,
  ) {
    var oldOffset = 0;
    for (final raw in change.toJson()) {
      final operation = raw;
      final retain = operation['retain'];
      if (retain is num) {
        oldOffset += retain.toInt();
        continue;
      }
      final deleted = operation['delete'];
      if (deleted is num) {
        final length = deleted.toInt();
        if (length == 1 &&
            oldOffset >= 0 &&
            oldOffset < previousText.length &&
            _pairedCharacterTriggers.contains(previousText.substring(oldOffset, oldOffset + 1))) {
          return true;
        }
        oldOffset += length;
        continue;
      }
      final insert = operation['insert'];
      if (insert is String &&
          insert.length == 1 &&
          _pairedCharacterTriggers.contains(insert)) {
        return true;
      }
    }
    return false;
  }

  int _mapDocumentOffset(
    int oldTarget,
    List<dynamic> operations, {
    required bool includeInsertionsAtTarget,
  }) {
    var oldOffset = 0;
    var newOffset = 0;
    for (final raw in operations) {
      final operation = raw;
      final retain = operation['retain'];
      if (retain is num) {
        final length = retain.toInt();
        if (oldTarget < oldOffset + length) {
          return newOffset + (oldTarget - oldOffset);
        }
        oldOffset += length;
        newOffset += length;
        continue;
      }
      final deleted = operation['delete'];
      if (deleted is num) {
        final length = deleted.toInt();
        if (oldTarget < oldOffset + length) return newOffset;
        oldOffset += length;
        continue;
      }
      if (operation.containsKey('insert')) {
        final insert = operation['insert'];
        final length = insert is String ? insert.length : 1;
        if (oldOffset < oldTarget ||
            (oldOffset == oldTarget && includeInsertionsAtTarget)) {
          newOffset += length;
        }
      }
    }
    return (newOffset + oldTarget - oldOffset).clamp(0, 1 << 30).toInt();
  }

  List<NoteBlock> _updateSingleBlockSnapshot(
    _IncrementalBlockEdit edit,
    List<NoteBlock> previousBlocks,
  ) {
    try {
      if (edit.blockIndex < 0 ||
          edit.blockIndex >= previousBlocks.length ||
          previousBlocks[edit.blockIndex].id != edit.blockId) {
        return _snapshot();
      }
      final previousBlock = previousBlocks[edit.blockIndex];
      final operations = edit.changeOperations;
      final newStart = _mapDocumentOffset(
        edit.previousRange.start,
        operations,
        includeInsertionsAtTarget: false,
      );
      final newEnd = _mapDocumentOffset(
        edit.previousRange.end,
        operations,
        includeInsertionsAtTarget: false,
      );
      if (newEnd <= newStart || newEnd > _controller.document.length) {
        return _snapshot();
      }

      final fragmentDelta = _controller.document.toDelta().slice(newStart, newEnd);
      final fragmentDocument = Document.fromJson(fragmentDelta.toJson());
      final decoded = NoteQuillDocumentCodec.toNoteBlocks(
        fragmentDocument,
        fallbackPageId: widget.pageId,
        previousBlocks: [previousBlock],
      );
      if (decoded.length != 1 ||
          decoded.single.id != previousBlock.id ||
          decoded.single.type != previousBlock.type) {
        return _snapshot();
      }

      final hydrated = widget.mediaResolver?.hydrateBlocks(decoded) ?? decoded;
      final updatedBlock = hydrated.single.copyWith(
        orderIndex: previousBlock.orderIndex,
      );
      final nextBlocks = List<NoteBlock>.of(previousBlocks);
      nextBlocks[edit.blockIndex] = updatedBlock;
      final snapshot = List<NoteBlock>.unmodifiable(nextBlocks);
      _lastBlocks = snapshot;
      _snapshotCache = snapshot;
      _snapshotGeneration = _documentGeneration;

      final remappedRanges = <String, _NoteBlockRange>{};
      for (final entry in edit.previousRanges.entries) {
        final isNestedInEditedBlock = entry.key != edit.blockId &&
            entry.value.start >= edit.previousRange.start &&
            entry.value.start < edit.previousRange.end;
        final mappedStart = _mapDocumentOffset(
          entry.value.start,
          operations,
          includeInsertionsAtTarget: isNestedInEditedBlock,
        );
        final mappedEnd = _mapDocumentOffset(
          entry.value.end,
          operations,
          includeInsertionsAtTarget: false,
        );
        if (mappedEnd > mappedStart) {
          remappedRanges[entry.key] = _NoteBlockRange(mappedStart, mappedEnd);
        }
      }
      _blockRangesCache = Map<String, _NoteBlockRange>.unmodifiable(remappedRanges);
      _blockRangesGeneration = _documentGeneration;
      return snapshot;
    } catch (error, stackTrace) {
      NoteLogService.instance.recordCaught(
        scope: 'editor',
        event: 'incremental_snapshot_fallback',
        message: 'A single-block snapshot could not be decoded incrementally; the full snapshot path was used.',
        error: error,
        stackTrace: stackTrace,
        level: 'warning',
      );
      return _snapshot();
    }
  }

  List<NoteBlock> _snapshot() {
    final cached = _snapshotCache;
    if (cached != null && _snapshotGeneration == _documentGeneration) {
      return cached;
    }
    if (_activeEmbedSourceProjection != null) {
      return _snapshotActiveEmbedProjection();
    }
    final decoded = NoteQuillDocumentCodec.toNoteBlocks(
      _controller.document,
      fallbackPageId: widget.pageId,
      previousBlocks: _lastBlocks,
    );
    final hydrated = widget.mediaResolver?.hydrateBlocks(decoded) ?? decoded;
    final reveal = _livePreviewReveal;
    final blocks = reveal == null
        ? hydrated
        : hydrated
            .where((block) =>
                block.id != reveal.prefixMarkerId &&
                block.id != reveal.suffixMarkerId)
            .map((block) => block.id == reveal.blockId
                ? _normalizeLivePreviewBlock(block, reveal)
                : block)
            .toList(growable: false);
    final snapshot = List<NoteBlock>.unmodifiable(blocks);
    _lastBlocks = snapshot;
    _snapshotCache = snapshot;
    _snapshotGeneration = _documentGeneration;
    // Range identity is resolved against the refreshed canonical block list.
    // Rebuild it now so the next ordinary text edit can take the incremental
    // one-block path even when no caret/preview callback has run yet.
    _blockRangesCache = null;
    _blockRangesGeneration = null;
    if (_activeEmbedSourceProjection == null) _blockRanges();
    return snapshot;
  }

  void _scheduleLivePreviewSyntaxSync() {
    if (!widget.editable || _isApplyingLivePreviewSyntax || _livePreviewSyncScheduled) {
      return;
    }
    _livePreviewSyncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _livePreviewSyncScheduled = false;
      if (!mounted || _isApplyingLivePreviewSyntax) return;
      _syncLivePreviewSyntax();
    });
    // Selection-only changes do not always dirty a render object. Explicitly
    // request the frame that drains this post-frame synchronization so source
    // projections never remain visible after the caret has left their range.
    WidgetsBinding.instance.scheduleFrame();
  }

  void _syncLivePreviewSyntax() {
    if (!mounted) return;
    if (!widget.editable || !_editorFocusNode.hasFocus ||
        _focusedTableCellIds.isNotEmpty) {
      _hideActiveEmbedSourceProjection();
      _hideLivePreviewSyntax();
      return;
    }

    final activeProjection = _activeEmbedSourceProjection;
    if (activeProjection != null) {
      final selection = _controller.selection;
      if (!selection.isValid) {
        _hideActiveEmbedSourceProjection();
        return;
      }
      final selectionStart = selection.baseOffset <= selection.extentOffset
          ? selection.baseOffset
          : selection.extentOffset;
      final selectionEnd = selection.baseOffset >= selection.extentOffset
          ? selection.baseOffset
          : selection.extentOffset;
      if (selectionStart >= activeProjection.start &&
          selectionEnd < activeProjection.end) {
        return;
      }
      _hideActiveEmbedSourceProjection();
      return;
    }

    final reveal = _livePreviewReveal;
    final selection = _controller.selection;
    if (!selection.isValid || !selection.isCollapsed || selection.extentOffset < 0) {
      _hideActiveEmbedSourceProjection();
      _hideLivePreviewSyntax();
      return;
    }
    var caret = selection.extentOffset;
    if (reveal != null) {
      if (!_livePreviewMarkersIntact(reveal)) {
        // If a user deliberately edits a delimiter, the changed characters
        // become literal Markdown text instead of being silently restored.
        _livePreviewReveal = null;
      } else if (_livePreviewCaretIsInside(reveal, caret)) {
        return;
      } else {
        _hideLivePreviewSyntax();
        caret = _controller.selection.extentOffset;
      }
    }

    final blocks = _snapshot();
    final ranges = _blockRanges();
    NoteBlock? activeBlock;
    _NoteBlockRange? activeRange;
    for (final block in blocks) {
      final range = ranges[block.id];
      if (range != null && caret >= range.start && caret < range.end) {
        activeBlock = block;
        activeRange = range;
        break;
      }
    }
    if (activeBlock == null || activeRange == null ||
        const {
          'callout', 'math', 'diagram', 'chart', 'properties', 'tags', 'table',
          'image', 'file', 'toggle', 'divider', 'link', 'page_link', 'note_embed',
        }.contains(activeBlock.type)) {
      return;
    }

    final text = activeBlock.data['text']?.toString() ?? '';
    final localCaret = (caret - activeRange.start).clamp(0, text.length).toInt();
    final blockPrefix = NoteLivePreviewSyntax.blockPrefix(activeBlock);
    final inline = NoteLivePreviewSyntax.activeInlineSyntax(activeBlock, localCaret);
    if (blockPrefix.isEmpty && inline == null) return;

    _showLivePreviewSyntax(
      activeBlock,
      activeRange,
      blockPrefix: blockPrefix,
      inline: inline,
      originalCaret: caret,
    );
  }

  bool _livePreviewCaretIsInside(_LivePreviewRevealState reveal, int caret) {
    if (reveal.inlineOpen.isNotEmpty) return reveal.containsCaret(caret);
    if (reveal.blockType == 'code' && reveal.blockSuffixStart >= 0) {
      final end = reveal.blockSuffixStart + reveal.blockSuffix.length;
      return caret >= reveal.lineStart && caret <= end;
    }
    if (reveal.blockPrefix.isEmpty) return false;
    final text = _controller.document.toPlainText();
    if (reveal.lineStart < 0 || reveal.lineStart > text.length) return false;
    final newline = text.indexOf('\n', reveal.lineStart);
    final lineEnd = newline < 0 ? text.length : newline;
    return caret >= reveal.lineStart && caret <= lineEnd;
  }

  void _showLivePreviewSyntax(
    NoteBlock block,
    _NoteBlockRange range, {
    required String blockPrefix,
    required NoteInlineSyntax? inline,
    required int originalCaret,
  }) {
    if (_isApplyingLivePreviewSyntax) return;
    _isApplyingLivePreviewSyntax = true;
    try {
      var caret = originalCaret;
      var inlineOpenStart = -1;
      var contentStart = -1;
      var contentEnd = -1;
      var inlineCloseStart = -1;
      final originalTextLength = (block.data['text']?.toString() ?? '').length;
      final blockSuffix = NoteLivePreviewSyntax.blockSuffix(block);
      var blockSuffixStart = -1;
      String? prefixMarkerId;
      String? suffixMarkerId;
      var suffixOriginalLineAttributes = <String, dynamic>{};
      final isFencedCode = block.type == 'code' && blockPrefix.isNotEmpty && blockSuffix.isNotEmpty;

      if (isFencedCode) {
        final originalTerminator = range.end - 1;
        suffixOriginalLineAttributes = _lineAttributesAtOffset(originalTerminator);
        prefixMarkerId = NoteIdGenerator.create('block');
        suffixMarkerId = NoteIdGenerator.create('block');

        // Opening and closing fences are temporary paragraph lines around the
        // original Quill code group. The code group's own line metadata stays
        // intact, so editing its contents cannot split or re-identify it.
        _replaceLivePreviewText(
          range.start,
          0,
          blockPrefix,
          caret + blockPrefix.length,
        );
        caret += blockPrefix.length;
        final openingFenceTerminator = range.start + blockPrefix.length - 1;
        _setLivePreviewMarkerLine(openingFenceTerminator, block, prefixMarkerId);

        blockSuffixStart = range.end + blockPrefix.length - 1;
        _replaceLivePreviewText(blockSuffixStart, 0, blockSuffix, caret);
        // The newly inserted newline terminates the last original code line.
        // Reapply its exact code-group metadata even if Quill inherited a
        // different line format at the insertion point.
        _replaceLineAttributes(
          blockSuffixStart,
          suffixOriginalLineAttributes,
          source: ChangeSource.remote,
        );
        final closingFenceTerminator = blockSuffixStart + blockSuffix.length;
        _setLivePreviewMarkerLine(closingFenceTerminator, block, suffixMarkerId);
      } else {
        if (blockPrefix.isNotEmpty) {
          _replaceLivePreviewText(
            range.start,
            0,
            blockPrefix,
            caret + blockPrefix.length,
          );
          caret += blockPrefix.length;
        }

        if (blockSuffix.isNotEmpty) {
          blockSuffixStart = range.end - 1 + blockPrefix.length;
          _replaceLivePreviewText(blockSuffixStart, 0, blockSuffix, caret);
        }
      }

      if (inline != null) {
        inlineOpenStart = range.start + blockPrefix.length + inline.start;
        _replaceLivePreviewText(
          inlineOpenStart,
          0,
          inline.open,
          caret + inline.open.length,
        );
        caret += inline.open.length;
        contentStart = inlineOpenStart + inline.open.length;
        contentEnd = contentStart + (inline.end - inline.start);
        inlineCloseStart = contentEnd;
        _replaceLivePreviewText(inlineCloseStart, 0, inline.close, caret);
        // Keep the content's real formatting visible while exposing its
        // Markdown delimiters. Only the delimiters themselves are plain
        // syntax; this matches Live Preview rather than turning the active
        // text into an unformatted source-code selection.
        _clearLivePreviewInlineAttributes(
          inlineOpenStart,
          inline.open.length,
          inline.attributes,
        );
        _clearLivePreviewInlineAttributes(
          inlineCloseStart,
          inline.close.length,
          inline.attributes,
        );
      }

      if (!isFencedCode && blockPrefix.isNotEmpty) {
        final newlineOffset = range.end - 1 + blockPrefix.length +
            blockSuffix.length +
            (inline == null ? 0 : inline.open.length + inline.close.length);
        _clearLivePreviewBlockAttribute(
          newlineOffset,
          block.type,
          clearIndent: _asInt(block.data['indent']) > 0 &&
              const {'bullet', 'numbered', 'checklist', 'quote'}.contains(block.type),
        );
      }

      _livePreviewReveal = _LivePreviewRevealState(
        blockId: block.id,
        blockType: block.type,
        blockLevel: _asInt(block.data['level']),
        blockChecked: block.data['checked'] == true,
        blockIndent: _asInt(block.data['indent']),
        lineStart: range.start,
        originalTextLength: originalTextLength,
        blockPrefix: blockPrefix,
        blockSuffix: blockSuffix,
        blockSuffixStart: blockSuffixStart,
        inlineOpen: inline?.open ?? '',
        inlineClose: inline?.close ?? '',
        inlineOpenStart: inlineOpenStart,
        contentStart: contentStart,
        contentEnd: contentEnd,
        inlineCloseStart: inlineCloseStart,
        prefixMarkerId: prefixMarkerId,
        suffixMarkerId: suffixMarkerId,
        suffixOriginalLineAttributes: suffixOriginalLineAttributes,
      );
      _controller.updateSelection(
        TextSelection.collapsed(offset: caret),
        ChangeSource.remote,
      );
      _lastKnownPlainText = _controller.document.toPlainText();
    } finally {
      _isApplyingLivePreviewSyntax = false;
    }
  }

  void _composeTransientProjectionDelta(
    Delta delta,
    TextSelection selection,
  ) {
    final history = _controller.document.history;
    final wasIgnoringHistory = history.ignoreChange;
    try {
      // QuillController.compose intentionally transforms its existing selection
      // and ignores the supplied selection argument. A projection must place
      // the caret at the source-specific offset (and at the mapped position
      // after removal), so compose the document Delta directly, then set the
      // requested primary-controller selection explicitly.
      history.ignoreChange = true;
      _controller.document.compose(delta, ChangeSource.remote);
    } finally {
      history.ignoreChange = wasIgnoringHistory;
    }
    if (!wasIgnoringHistory) {
      history.transform(delta);
    }
    final maximumOffset = (_controller.document.length - 1)
        .clamp(0, 1 << 30)
        .toInt();
    final safeSelection = selection.copyWith(
      baseOffset: selection.baseOffset.clamp(0, maximumOffset).toInt(),
      extentOffset: selection.extentOffset.clamp(0, maximumOffset).toInt(),
    );
    _controller.updateSelection(safeSelection, ChangeSource.remote);
  }

  /// Applies temporary syntax text without recording an undo item. Existing
  /// history is transformed so its positions remain valid in the live Delta.
  void _replaceLivePreviewText(
    int index,
    int length,
    String replacement,
    int selectionOffset,
  ) {
    final change = Delta()..retain(index);
    if (length > 0) change.delete(length);
    if (replacement.isNotEmpty) change.insert(replacement);
    final projectedLength = _controller.document.length - length + replacement.length;
    final safeSelectionOffset = selectionOffset
        .clamp(0, (projectedLength - 1).clamp(0, 1 << 30))
        .toInt();
    _composeTransientProjectionDelta(
      change,
      TextSelection.collapsed(offset: safeSelectionOffset),
    );
  }

  Map<String, dynamic> _lineAttributesAtOffset(int targetOffset) {
    var offset = 0;
    for (final raw in NoteQuillDocumentCodec.canonicalDeltaJson(_controller.document)) {
      if (raw is! Map) continue;
      final insert = raw['insert'];
      final rawAttributes = raw['attributes'];
      final attributes = rawAttributes is Map
          ? rawAttributes.map((key, value) => MapEntry(key.toString(), value))
          : <String, dynamic>{};
      if (insert is String) {
        for (var index = 0; index < insert.length; index++) {
          if (offset + index == targetOffset && insert.codeUnitAt(index) == 10) {
            return attributes;
          }
        }
        offset += insert.length;
      } else {
        offset++;
      }
    }
    return <String, dynamic>{};
  }

  void _replaceLineAttributes(
    int newlineOffset,
    Map<String, dynamic> attributes, {
    ChangeSource source = ChangeSource.local,
  }) {
    final current = _lineAttributesAtOffset(newlineOffset);
    final replacement = <String, dynamic>{
      for (final key in current.keys)
        if (!attributes.containsKey(key)) key: null,
      ...attributes,
    };
    _composeLineAttributes(newlineOffset, replacement, source: source);
  }

  void _setLivePreviewMarkerLine(
    int newlineOffset,
    NoteBlock owner,
    String markerId,
  ) {
    final now = DateTime.now();
    final marker = NoteBlock(
      id: markerId,
      pageId: owner.pageId,
      type: 'paragraph',
      data: const {'_observant_synthetic': true},
      orderIndex: owner.orderIndex,
      createdAt: now,
      updatedAt: now,
    );
    final attributes = _lineAttributesAtOffset(newlineOffset);
    attributes.remove('code-block');
    attributes.remove('header');
    attributes.remove('list');
    attributes.remove('blockquote');
    attributes['token'] = NoteQuillDocumentCodec.encodeLineMetadata(marker);
    _replaceLineAttributes(
      newlineOffset,
      attributes,
      source: ChangeSource.remote,
    );
  }

  void _clearLivePreviewBlockAttribute(
    int newlineOffset,
    String type, {
    required bool clearIndent,
  }) {
    final attributes = <String, dynamic>{};
    switch (type) {
      case 'heading':
        // Keep the heading's visual hierarchy while its # markers are shown.
        break;
      case 'bullet':
      case 'numbered':
      case 'checklist':
        // The literal Markdown prefix replaces Quill's rendered bullet/task
        // marker while this line is active.
        attributes['list'] = null;
        break;
      case 'quote':
        // Preserve the quote treatment; the visible > marker is additional
        // syntax, not a reason to flatten the block's visual presentation.
        break;
    }
    // List/quote indentation is represented by leading Markdown spaces while
    // the syntax is exposed. Remove Quill's visual indent for this interval
    // to avoid double indentation, then restore it when the caret leaves.
    if (clearIndent) attributes['indent'] = null;
    if (attributes.isNotEmpty) {
      _composeLineAttributes(
        newlineOffset,
        attributes,
        source: ChangeSource.remote,
      );
    }
  }

  void _clearLivePreviewInlineAttributes(
    int start,
    int length,
    Map<String, dynamic> mark,
  ) {
    if (length <= 0) return;
    final attributes = <String, dynamic>{};
    if (mark['bold'] == true) attributes['bold'] = null;
    if (mark['italic'] == true) attributes['italic'] = null;
    if (mark['strikethrough'] == true) attributes['strike'] = null;
    if (mark['highlight'] == true) attributes['background'] = null;
    if (mark['inline_code'] == true) attributes['code'] = null;
    if (mark['underline'] == true) attributes['underline'] = null;
    if (mark['link']?.toString().isNotEmpty == true) attributes['link'] = null;
    if (mark['script'] == 'super' || mark['script'] == 'sub') {
      attributes['script'] = null;
    }
    if (attributes.isEmpty) return;
    final change = Delta()
      ..retain(start)
      ..retain(length, attributes);
    _composeTransientProjectionDelta(change, _controller.selection);
  }

  bool _livePreviewMarkersIntact(_LivePreviewRevealState reveal) {
    final text = _controller.document.toPlainText();
    if (reveal.blockPrefix.isNotEmpty &&
        reveal.blockType != 'footnote_definition') {
      final end = reveal.lineStart + reveal.blockPrefix.length;
      if (reveal.lineStart < 0 || end > text.length ||
          text.substring(reveal.lineStart, end) != reveal.blockPrefix) {
        return false;
      }
    }
    if (reveal.blockSuffix.isNotEmpty) {
      final end = reveal.blockSuffixStart + reveal.blockSuffix.length;
      if (reveal.blockSuffixStart < 0 || end > text.length ||
          text.substring(reveal.blockSuffixStart, end) != reveal.blockSuffix) {
        return false;
      }
    }
    if (reveal.inlineOpen.isNotEmpty) {
      final openEnd = reveal.inlineOpenStart + reveal.inlineOpen.length;
      final closeEnd = reveal.inlineCloseStart + reveal.inlineClose.length;
      if (reveal.inlineOpenStart < 0 || reveal.inlineCloseStart < 0 ||
          openEnd > text.length || closeEnd > text.length ||
          text.substring(reveal.inlineOpenStart, openEnd) != reveal.inlineOpen ||
          text.substring(reveal.inlineCloseStart, closeEnd) != reveal.inlineClose) {
        return false;
      }
    }
    return true;
  }

  NoteBlock _normalizeLivePreviewBlock(
    NoteBlock block,
    _LivePreviewRevealState reveal,
  ) {
    if (reveal.blockType == 'code') return block;
    final rawText = block.data['text']?.toString() ?? '';
    final removals = <(int, int)>[];
    final footnoteSource = reveal.blockType == 'footnote_definition'
        ? RegExp(r'^\[\^([^\]]+)\]:\s*').firstMatch(rawText)
        : null;
    final prefixLength = footnoteSource != null
        ? footnoteSource.group(0)!.length
        : reveal.blockPrefix.isNotEmpty &&
                rawText.startsWith(reveal.blockPrefix)
            ? reveal.blockPrefix.length
            : 0;
    if (prefixLength > 0) removals.add((0, prefixLength));
    final localSuffix = reveal.blockSuffixStart - reveal.lineStart;
    final suffixIsIntact = reveal.blockSuffix.isNotEmpty &&
        localSuffix >= 0 &&
        localSuffix + reveal.blockSuffix.length <= rawText.length &&
        rawText.substring(localSuffix, localSuffix + reveal.blockSuffix.length) ==
            reveal.blockSuffix;
    if (suffixIsIntact) removals.add((localSuffix, reveal.blockSuffix.length));

    final localOpen = reveal.inlineOpenStart - reveal.lineStart;
    final localClose = reveal.inlineCloseStart - reveal.lineStart;
    final inlineIsIntact = reveal.inlineOpen.isNotEmpty &&
        localOpen >= 0 && localClose >= 0 &&
        localOpen + reveal.inlineOpen.length <= rawText.length &&
        localClose + reveal.inlineClose.length <= rawText.length &&
        rawText.substring(localOpen, localOpen + reveal.inlineOpen.length) == reveal.inlineOpen &&
        rawText.substring(localClose, localClose + reveal.inlineClose.length) == reveal.inlineClose;
    if (inlineIsIntact) {
      removals.add((localOpen, reveal.inlineOpen.length));
      removals.add((localClose, reveal.inlineClose.length));
    }

    var normalizedText = rawText;
    for (final removal in removals.toList()..sort((a, b) => b.$1.compareTo(a.$1))) {
      normalizedText = normalizedText.replaceRange(
        removal.$1,
        removal.$1 + removal.$2,
        '',
      );
    }

    int normalizedOffset(int offset) {
      var result = offset;
      for (final removal in removals) {
        if (removal.$1 + removal.$2 <= offset) result -= removal.$2;
      }
      return result.clamp(0, normalizedText.length).toInt();
    }

    final data = Map<String, dynamic>.from(block.data)..['text'] = normalizedText;
    final rawMarks = block.data['marks'];
    var marks = <Map<String, dynamic>>[];
    if (rawMarks is List) {
      for (final raw in rawMarks) {
        if (raw is! Map) continue;
        final mark = raw.map((key, value) => MapEntry(key.toString(), value));
        mark['start'] = normalizedOffset(_asInt(mark['start']));
        mark['end'] = normalizedOffset(_asInt(mark['end']));
        if (_asInt(mark['end']) > _asInt(mark['start'])) marks.add(mark);
      }
    }
    if (reveal.blockType == 'checklist' && reveal.blockChecked) {
      // A checked task uses a synthetic strike-through on every character.
      // The persisted checklist data already stores manual strike ranges in
      // its backup field, so do not serialize the visual task strike as a
      // user-authored Markdown mark while the list attribute is temporarily
      // hidden to reveal `- [x]`.
      marks = marks.map((mark) => Map<String, dynamic>.from(mark)
        ..['strikethrough'] = false).where((mark) {
        return mark['bold'] == true ||
            mark['italic'] == true ||
            mark['highlight'] == true ||
            mark['inline_code'] == true ||
            mark['underline'] == true ||
            mark['script'] != null ||
            mark['link'] != null;
      }).toList(growable: true);
    }

    marks.sort((a, b) => _asInt(a['start']).compareTo(_asInt(b['start'])));
    if (marks.isEmpty) {
      data.remove('marks');
    } else {
      data['marks'] = marks;
    }

    var normalizedType = reveal.blockType;
    final currentPrefix = prefixLength > 0 ? rawText.substring(0, prefixLength) : '';
    if (normalizedType == 'heading' && currentPrefix.isNotEmpty) {
      final level = '#'.allMatches(currentPrefix).length;
      if (level >= 1 && level <= 6) data['level'] = level;
    }
    if (normalizedType == 'checklist') {
      data['checked'] = currentPrefix.contains('[x]') || currentPrefix.contains('[X]');
    }
    if (normalizedType == 'footnote_definition' && footnoteSource != null) {
      data['label'] = footnoteSource.group(1) ?? data['label'];
    }
    return block.copyWith(type: normalizedType, data: data);
  }

  void _hideLivePreviewSyntax() {
    final reveal = _livePreviewReveal;
    if (reveal == null || _isApplyingLivePreviewSyntax) return;
    if (!_livePreviewMarkersIntact(reveal)) {
      _livePreviewReveal = null;
      return;
    }

    _isApplyingLivePreviewSyntax = true;
    try {
      NoteBlock? normalizedFootnote;
      if (reveal.blockType == 'footnote_definition') {
        for (final block in _lastBlocks) {
          if (block.id == reveal.blockId) {
            normalizedFootnote = _normalizeLivePreviewBlock(block, reveal);
            break;
          }
        }
      }
      final oldCaret = _controller.selection.extentOffset;
      var prefixLength = reveal.blockPrefix.length;
      if (reveal.blockType == 'footnote_definition') {
        final currentText = _controller.document.toPlainText();
        final lineStart = reveal.lineStart.clamp(0, currentText.length).toInt();
        final lineEndIndex = currentText.indexOf('\n', lineStart);
        final lineEnd = lineEndIndex < 0 ? currentText.length : lineEndIndex;
        final currentLine = currentText.substring(lineStart, lineEnd);
        final footnoteMarker =
            RegExp(r'^\[\^[^\]]+\]:\s*').firstMatch(currentLine);
        prefixLength = footnoteMarker?.group(0)?.length ?? 0;
      }
      final openLength = reveal.inlineOpen.length;
      final closeLength = reveal.inlineClose.length;
      var caretAfterRemoval = oldCaret;
      if (reveal.blockSuffix.isNotEmpty) {
        final nextCaret = (caretAfterRemoval > reveal.blockSuffixStart
                ? caretAfterRemoval - reveal.blockSuffix.length
                : caretAfterRemoval)
            .clamp(0, _controller.document.length - 1)
            .toInt();
        _replaceLivePreviewText(
          reveal.blockSuffixStart,
          reveal.blockSuffix.length,
          '',
          nextCaret,
        );
        caretAfterRemoval = nextCaret;
        if (reveal.blockType == 'code' &&
            reveal.suffixOriginalLineAttributes.isNotEmpty) {
          _replaceLineAttributes(
            reveal.blockSuffixStart,
            reveal.suffixOriginalLineAttributes,
            source: ChangeSource.remote,
          );
        }
      }
      if (reveal.inlineClose.isNotEmpty) {
        final nextCaret = (caretAfterRemoval > reveal.inlineCloseStart
                ? caretAfterRemoval - closeLength
                : caretAfterRemoval)
            .clamp(0, _controller.document.length - 1)
            .toInt();
        _replaceLivePreviewText(
          reveal.inlineCloseStart,
          closeLength,
          '',
          nextCaret,
        );
        caretAfterRemoval = nextCaret;
      }
      if (reveal.inlineOpen.isNotEmpty) {
        final nextCaret = (caretAfterRemoval > reveal.inlineOpenStart
                ? caretAfterRemoval - openLength
                : caretAfterRemoval)
            .clamp(0, _controller.document.length - 1)
            .toInt();
        _replaceLivePreviewText(
          reveal.inlineOpenStart,
          openLength,
          '',
          nextCaret,
        );
        caretAfterRemoval = nextCaret;
      }
      if (prefixLength > 0) {
        final current = _controller.document.toPlainText();
        final nextCaret = (caretAfterRemoval > reveal.lineStart
                ? caretAfterRemoval - prefixLength
                : caretAfterRemoval)
            .clamp(0, current.length)
            .toInt();
        _replaceLivePreviewText(
          reveal.lineStart,
          prefixLength,
          '',
          nextCaret,
        );
        caretAfterRemoval = nextCaret;
      }

      final prefix = reveal.blockPrefix;
      if (prefix.isNotEmpty) {
        final currentText = _controller.document.toPlainText();
        final lineStart = reveal.lineStart;
        final lineEnd = currentText.indexOf('\n', lineStart);
        final newlineOffset = lineEnd < 0 ? -1 : lineEnd;
        if (newlineOffset >= 0) {
          _restoreLivePreviewBlockAttribute(
            newlineOffset,
            reveal.blockType,
            reveal.blockLevel,
            reveal.blockChecked,
            indent: reveal.blockIndent,
          );
          if (normalizedFootnote != null) {
            _composeLineAttributes(
              newlineOffset,
              {
                'token': NoteQuillDocumentCodec.encodeLineMetadata(
                  normalizedFootnote.copyWith(updatedAt: DateTime.now()),
                ),
              },
              source: ChangeSource.remote,
            );
          }
        }
      }
      _livePreviewReveal = null;
      _invalidateDocumentCaches();
      _lastKnownPlainText = _controller.document.toPlainText();
      _lastBlocks = _snapshot();
      final safeCaret = _controller.selection.extentOffset
          .clamp(0, _controller.document.length - 1)
          .toInt();
      _controller.updateSelection(
        TextSelection.collapsed(offset: safeCaret),
        ChangeSource.remote,
      );
    } finally {
      _isApplyingLivePreviewSyntax = false;
    }
  }

  void _restoreLivePreviewBlockAttribute(
    int newlineOffset,
    String type,
    int level,
    bool checked, {
    required int indent,
  }) {
    final attributes = <String, dynamic>{};
    switch (type) {
      case 'heading':
        attributes['header'] = level.clamp(1, 6).toInt();
        break;
      case 'bullet':
        attributes['list'] = 'bullet';
        break;
      case 'numbered':
        attributes['list'] = 'ordered';
        break;
      case 'checklist':
        attributes['list'] = checked ? 'checked' : 'unchecked';
        break;
      case 'quote':
        attributes['blockquote'] = true;
        break;
    }
    if (indent > 0) attributes['indent'] = indent;
    if (attributes.isNotEmpty) {
      _composeLineAttributes(
        newlineOffset,
        attributes,
        source: ChangeSource.remote,
      );
    }
  }

  List<Map<String, int>> _savedStrikethroughRanges(Object? rawMarks) {
    if (rawMarks is! List) return <Map<String, int>>[];
    final ranges = <Map<String, int>>[];
    for (final raw in rawMarks) {
      if (raw is! Map || raw['strikethrough'] != true) continue;
      final start = int.tryParse(raw['start']?.toString() ?? '');
      final end = int.tryParse(raw['end']?.toString() ?? '');
      if (start == null || end == null || start < 0 || end <= start) continue;
      ranges.add({'start': start, 'end': end});
    }
    return ranges;
  }

  /// Applies attributes to exactly one line terminator without running
  /// Flutter Quill's range-expanding block-format rules. This matters for
  /// TokenAttribute: its AttributeScope.ignore is not accepted by
  /// Document.format(), and the normal line-format rule can also reach the
  /// following newline when given a one-character range.
  void _composeLineAttributes(
    int newlineOffset,
    Map<String, dynamic> attributes, {
    ChangeSource source = ChangeSource.local,
  }) {
    final plainText = _controller.document.toPlainText();
    if (newlineOffset < 0 ||
        newlineOffset >= plainText.length ||
        plainText.codeUnitAt(newlineOffset) != 10) {
      return;
    }
    final change = Delta()
      ..retain(newlineOffset)
      ..retain(1, attributes);
    if (source == ChangeSource.remote) {
      _composeTransientProjectionDelta(change, _controller.selection);
    } else {
      _controller.compose(change, _controller.selection, source);
    }
  }

  void _setLineToken(int newlineOffset, String encodedMetadata) {
    _composeLineAttributes(newlineOffset, {'token': encodedMetadata});
  }

  void _applyChecklistAppearance(NoteBlock block, {required bool checked}) {
    final range = _blockRanges()[block.id];
    if (range == null || range.end <= range.start) return;
    final text = block.data['text']?.toString() ?? '';
    final data = Map<String, dynamic>.from(block.data)
      ..['checked'] = checked;

    if (checked) {
      // Preserve manual strike-through runs so unchecking a task restores the
      // user's original inline formatting rather than clearing it blindly.
      data[NoteQuillDocumentCodec.checklistStrikeBackupKey] = _savedStrikethroughRanges(data['marks']);
      if (text.isNotEmpty) {
        _controller.formatText(range.start, text.length, Attribute.strikeThrough);
      }
    } else {
      final rawBackup = data.remove(NoteQuillDocumentCodec.checklistStrikeBackupKey);
      if (text.isNotEmpty) {
        _controller.formatText(
          range.start,
          text.length,
          Attribute.clone(Attribute.strikeThrough, null),
        );
        if (rawBackup is List) {
          for (final raw in rawBackup) {
            if (raw is! Map) continue;
            final start = int.tryParse(raw['start']?.toString() ?? '');
            final end = int.tryParse(raw['end']?.toString() ?? '');
            if (start == null || end == null) continue;
            final safeStart = start.clamp(0, text.length).toInt();
            final safeEnd = end.clamp(safeStart, text.length).toInt();
            if (safeEnd > safeStart) {
              _controller.formatText(
                range.start + safeStart,
                safeEnd - safeStart,
                Attribute.strikeThrough,
              );
            }
          }
        }
      }
    }

    final updated = block.copyWith(data: data, updatedAt: DateTime.now());
    // Line metadata is attached to its terminating newline. Persist the
    // original strike-through runs with the checked state in the same Delta.
    _setLineToken(
      range.end - 1,
      NoteQuillDocumentCodec.encodeLineMetadata(updated),
    );
  }


  int _lineIndexAt(int offset) {
    final plainText = _controller.document.toPlainText();
    final safeOffset = offset.clamp(0, plainText.length).toInt();
    var line = 0;
    for (var index = 0; index < safeOffset; index++) {
      if (plainText.codeUnitAt(index) == 10) line++;
    }
    return line;
  }


  NoteBlock? get currentBlock {
    final focusedTable = focusedTableId;
    if (focusedTable != null) {
      for (final block in _snapshot()) {
        if (block.id == focusedTable) return block;
      }
    }
    if (_controller.selection.extentOffset < 0) return null;
    final blocks = _snapshot();
    final ranges = _blockRanges();
    final offset = _controller.selection.extentOffset;
    for (final block in blocks) {
      final range = ranges[block.id];
      if (range != null && offset >= range.start && offset < range.end) {
        return block;
      }
    }
    final index = _lineIndexAt(offset);
    if (index < 0 || index >= blocks.length) return null;
    return blocks[index];
  }

  String? get currentBlockId => currentBlock?.id;

  /// Flushes local table-cell edit buffers into the shared Quill document.
  /// Page-level save actions must call this before taking their block snapshot;
  /// otherwise the 350ms cell debounce can leave the save snapshot stale.
  ({bool successful, bool changed}) flushPendingTableEdits() {
    final beforeFlush = _currentDeltaKey();
    var successful = true;
    for (final flush in _tablePendingFlushCallbacks.values.toList()) {
      try {
        if (!flush()) successful = false;
      } catch (error, stackTrace) {
        successful = false;
        FlutterError.reportError(FlutterErrorDetails(
          exception: error,
          stack: stackTrace,
          library: 'Observant note editor',
          context: ErrorDescription('while flushing pending table-cell edits'),
        ));
      }
    }
    return (
      successful: successful,
      changed: beforeFlush != _currentDeltaKey(),
    );
  }

  /// Returns the current Delta snapshot using the persisted NoteBlock model.
  List<NoteBlock> snapshotBlocks() => _snapshot();

  /// Applies tappable internal-link marks to resolved wiki-link ranges while
  /// preserving their original Obsidian text in the document.
  void applyInlineInternalLinks(List<NoteInlineInternalLink> links) {
    if (!widget.editable || links.isEmpty) return;
    final blocks = _snapshot();
    final blocksById = <String, NoteBlock>{for (final block in blocks) block.id: block};
    final ranges = _blockRanges();
    final positioned = <(int, NoteInlineInternalLink)>[];
    for (final link in links) {
      final block = blocksById[link.blockId];
      final range = ranges[link.blockId];
      final text = block?.data['text']?.toString() ?? '';
      if (block == null || range == null || link.url.isEmpty ||
          link.start < 0 || link.end <= link.start || link.end > text.length) {
        continue;
      }
      final existingMarks = block.data['marks'];
      if (link.displayText == null && existingMarks is List && existingMarks.any((raw) {
        if (raw is! Map) return false;
        final start = int.tryParse(raw['start']?.toString() ?? '');
        final end = int.tryParse(raw['end']?.toString() ?? '');
        return raw['link']?.toString() == link.url &&
            start != null && end != null && start <= link.start && end >= link.end;
      })) {
        continue;
      }
      positioned.add((range.start + link.start, link));
    }

    // Keep the user's caret/selection stable even when replacing a wiki-link
    // token with a shorter or longer alias.
    final originalSelection = _controller.selection;

    // Apply edits from the end of the document backwards so changing the
    // visible alias cannot invalidate offsets for earlier links.
    positioned.sort((a, b) => b.$1.compareTo(a.$1));
    var changed = false;
    for (final item in positioned) {
      final absoluteStart = item.$1;
      final link = item.$2;
      final length = link.end - link.start;
      if (absoluteStart < 0 || absoluteStart + length > _controller.document.length - 1) {
        continue;
      }
      var formattedLength = length;
      if (link.displayText != null) {
        final replacement = link.displayText!;
        _controller.replaceText(
          absoluteStart,
          length,
          replacement,
          TextSelection.collapsed(offset: absoluteStart + replacement.length),
          ignoreFocus: true,
        );
        formattedLength = replacement.length;
      }
      if (formattedLength > 0) {
        _controller.formatText(absoluteStart, formattedLength, LinkAttribute(link.url));
      }
      changed = true;
    }
    if (changed) {
      _lastBlocks = _snapshot();
      int remapOffset(int originalOffset) {
        var mapped = originalOffset;
        for (final item in positioned) {
          final start = item.$1;
          final link = item.$2;
          final replacement = link.displayText;
          if (replacement == null) continue;
          final oldEnd = start + link.end - link.start;
          if (originalOffset >= oldEnd) {
            mapped += replacement.length - (link.end - link.start);
          } else if (originalOffset > start) {
            mapped = start + replacement.length;
          }
        }
        return mapped.clamp(0, _controller.document.length - 1).toInt();
      }

      if (originalSelection.isValid) {
        _controller.updateSelection(
          TextSelection(
            baseOffset: remapOffset(originalSelection.baseOffset),
            extentOffset: remapOffset(originalSelection.extentOffset),
            affinity: originalSelection.affinity,
            isDirectional: originalSelection.isDirectional,
          ),
          ChangeSource.local,
        );
      }
    }
  }

  /// Moves the selection to the start of a block and asks the host page to
  /// reveal it. This is used for `[[Page#Heading]]` navigation without
  /// stealing keyboard focus from the destination page.
  void revealBlock(String blockId) {
    final range = _blockRanges()[blockId];
    if (range == null) return;
    _controller.updateSelection(
      TextSelection.collapsed(offset: range.start),
      ChangeSource.local,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final bounds = caretGlobalRect;
      if (bounds != null) widget.onCaretRectChanged?.call(bounds);
    });
  }

  /// Resolves the persisted NoteBlock represented by a specific embed node.
  /// The offset disambiguates copied embeds that temporarily share a source ID.
  NoteBlock? blockAtEmbedOffset(int embedOffset) {
    // Inline images live inside a paragraph's data_json, not as independent
    // top-level NoteBlocks. Resolve the actual embed payload first so rotate,
    // move, open and delete actions still work for both inline and block images.
    final operations = NoteQuillDocumentCodec.canonicalDeltaJson(_controller.document);
    var offset = 0;
    for (final rawOperation in operations) {
      if (rawOperation is! Map) continue;
      final insert = rawOperation['insert'];
      if (insert is String) {
        offset += insert.length;
        continue;
      }
      if (insert is Map) {
        if (offset == embedOffset) {
          final custom = NoteQuillDocumentCodec.normalizeCustom(insert);
          if (custom != null) {
            final embedded = NoteQuillDocumentCodec.decodeEmbedPayload(
              custom['type']?.toString() ?? '',
              custom['data']?.toString() ?? '',
            );
            if (embedded != null) return embedded;
          }
        }
        offset++;
      }
    }
    final blocks = _snapshot();
    final ranges = _blockRanges();
    for (final block in blocks) {
      final range = ranges[block.id];
      if (range != null && range.start == embedOffset) return block;
    }
    return null;
  }

  void removeBlockAtEmbedOffset(int embedOffset) {
    if (!widget.editable) return;
    final block = blockAtEmbedOffset(embedOffset);
    if (block == null) return;
    final range = _blockRanges()[block.id];
    if (range != null) _removeRange(range);
  }

  void replaceBlockAtEmbedOffset(int embedOffset, NoteBlock block) {
    if (!widget.editable) return;
    final current = blockAtEmbedOffset(embedOffset);
    if (current == null || current.type != block.type) return;
    final embedType = NoteQuillDocumentCodec.embedTypeForBlock(block.type);
    final embed = BlockEmbed.custom(
      CustomBlockEmbed(
        embedType,
        NoteQuillDocumentCodec.encodeUpdatedEmbedPayload(
          current.copyWith(
            type: block.type,
            data: block.data,
            updatedAt: block.updatedAt,
          ),
        ),
      ),
    );
    _controller.replaceText(
      embedOffset,
      1,
      embed,
      TextSelection.collapsed(offset: embedOffset + 1),
      ignoreFocus: true,
    );
  }

  void selectCurrentBlock() {
    final block = currentBlock;
    if (block == null) return;
    final range = _blockRanges()[block.id];
    if (range == null) return;
    _controller.updateSelection(
      TextSelection(baseOffset: range.start, extentOffset: range.end - 1),
      ChangeSource.local,
    );
  }

  void clearSelection() {
    final offset = _controller.selection.extentOffset;
    _controller.updateSelection(
      TextSelection.collapsed(offset: offset),
      ChangeSource.local,
    );
  }

  void adjustIndent(bool increase) {
    if (widget.editable) _controller.indentSelection(increase);
  }

  void undo() => _controller.undo();

  void redo() => _controller.redo();

  void _logInlineFormatAction(String action, bool wasActive) {
    NoteLogService.instance.log(
      level: 'debug',
      scope: 'editor',
      event: 'format_action_completed',
      message: 'An inline formatting action was applied.',
      traceId: NoteLogService.instance.nextTraceId(),
      metadata: {
        'action': action,
        'previous_state': wasActive ? 'enabled' : 'disabled',
        'new_state': wasActive ? 'disabled' : 'enabled',
        'result': 'success',
        'selection_base': _controller.selection.baseOffset,
        'selection_extent': _controller.selection.extentOffset,
      },
    );
  }

  void toggleAttribute(String key) {
    if (key == 'superscript' || key == 'subscript') {
      final attribute = ScriptAttribute(
        key == 'superscript' ? ScriptAttributes.sup : ScriptAttributes.sub,
      );
      final currentValue = _controller.getSelectionStyle().attributes[attribute.key]?.value;
      final wasActive = currentValue == attribute.value;
      _controller.formatSelection(
        wasActive ? Attribute.clone(attribute, null) : attribute,
      );
      _logInlineFormatAction(key == 'superscript' ? 'set_superscript' : 'set_subscript', wasActive);
      return;
    }

    final attribute = switch (key) {
      'bold' => Attribute.bold,
      'italic' => Attribute.italic,
      'strikethrough' => Attribute.strikeThrough,
      'inline_code' => Attribute.inlineCode,
      'underline' => const UnderlineAttribute(),
      _ => null,
    };
    if (attribute == null) return;
    final active = _controller.getSelectionStyle().attributes.containsKey(attribute.key);
    _controller.formatSelection(
      active ? Attribute.clone(attribute, null) : attribute,
    );
    final action = switch (key) {
      'bold' => 'set_bold',
      'italic' => 'set_italic',
      'underline' => 'set_underline',
      'strikethrough' => 'set_strikethrough',
      'inline_code' => 'set_inline_code',
      _ => 'set_inline_code',
    };
    _logInlineFormatAction(action, active);
  }

  void toggleHighlight() {
    const color = '#FFF2A8';
    final active = _controller
        .getSelectionStyle()
        .attributes
        .containsKey(Attribute.background.key);
    _controller.formatSelection(
      active ? Attribute.clone(Attribute.background, null) : BackgroundAttribute(color),
    );
    _logInlineFormatAction('set_highlight', active);
  }

  void clearFormatting() {
    final traceId = NoteLogService.instance.nextTraceId();
    for (final attribute in <Attribute>[
      Attribute.bold,
      Attribute.italic,
      Attribute.strikeThrough,
      Attribute.background,
      Attribute.inlineCode,
      const UnderlineAttribute(),
      ScriptAttribute(ScriptAttributes.sup),
      ScriptAttribute(ScriptAttributes.sub),
      Attribute.link,
      Attribute.color,
    ]) {
      _controller.formatSelection(Attribute.clone(attribute, null));
    }
    NoteLogService.instance.log(
      level: 'debug',
      scope: 'editor',
      event: 'format_action_completed',
      message: 'Inline formatting was cleared from the current selection.',
      traceId: traceId,
      metadata: {'action': 'clear_formatting', 'new_state': 'cleared', 'result': 'success'},
    );
  }

  Future<void> formatCurrentBlock(
    String type, {
    int headingLevel = 1,
    bool checklistChecked = false,
    String? codeLanguage,
    String? codeFenceMarker,
    int? indentLevel,
  }) async {
    if (!widget.editable) return;
    final traceId = NoteLogService.instance.nextTraceId();
    final formatWatch = Stopwatch()..start();
    final selectedBlock = currentBlock;
    final previousType = selectedBlock?.type ?? 'unknown';
    final action = switch (type) {
      'heading' => 'set_heading',
      'paragraph' => 'set_paragraph',
      'bullet' => 'set_bullet',
      'numbered' => 'set_numbered',
      'checklist' => 'set_checklist',
      'quote' => 'set_quote',
      'code' => 'set_code',
      'callout' => 'set_callout',
      'toggle' => 'set_toggle',
      _ => 'set_paragraph',
    };
    void finishFormat(String result, {String? reason}) {
      if (formatWatch.isRunning) formatWatch.stop();
      NoteLogService.instance.log(
        level: result == 'success' ? 'debug' : 'warning',
        scope: 'editor',
        event: 'format_action_completed',
        message: 'A block formatting action finished.',
        traceId: traceId,
        durationMs: formatWatch.elapsedMilliseconds,
        metadata: {
          'action': action,
          'previous_block_type': previousType,
          'new_block_type': result == 'success' ? type : previousType,
          'requested_level': type == 'heading' ? headingLevel : null,
          'applied_level': type == 'heading' && result == 'success' ? headingLevel.clamp(1, 6).toInt() : null,
          'selection_base': _controller.selection.baseOffset,
          'selection_extent': _controller.selection.extentOffset,
          'result': result,
          if (reason != null) 'reason': reason,
        },
      );
    }
    if (selectedBlock == null ||
        !const {'paragraph', 'heading', 'bullet', 'numbered', 'checklist', 'quote', 'code'}
            .contains(selectedBlock.type)) {
      finishFormat('failure', reason: 'invalid_selection');
      return;
    }
    if (type == 'callout' || type == 'toggle') {
      _convertCurrentLineToEmbed(type, selectedBlock: selectedBlock);
      finishFormat('success');
      return;
    }

    const textBlockTypes = {
      'paragraph', 'heading', 'bullet', 'numbered', 'checklist', 'quote', 'code'
    };
    if (!textBlockTypes.contains(type)) {
      finishFormat('failure', reason: 'unsupported_block_type');
      return;
    }
    final range = _blockRanges()[selectedBlock.id];
    if (range == null) {
      finishFormat('failure', reason: 'missing_block_range');
      return;
    }
    final plainText = _controller.document.toPlainText();
    final safeEnd = range.end.clamp(0, plainText.length).toInt();
    final newlineOffsets = <int>[];
    for (var offset = range.start; offset < safeEnd; offset++) {
      if (plainText.codeUnitAt(offset) == 10) newlineOffsets.add(offset);
    }
    if (newlineOffsets.isEmpty) {
      finishFormat('failure', reason: 'empty_block_range');
      return;
    }

    final baseData = Map<String, dynamic>.from(selectedBlock.data);
    if (type != 'heading') baseData.remove('level');
    if (type != 'checklist') baseData.remove('checked');
    if (type == 'heading') baseData['level'] = headingLevel.clamp(1, 6).toInt();
    if (type == 'checklist') baseData['checked'] = checklistChecked;
    if (type == 'code' && codeLanguage != null && codeLanguage.isNotEmpty) {
      baseData['code_language'] = codeLanguage;
    }
    if (type == 'code' && codeFenceMarker != null) {
      baseData['code_fence'] = codeFenceMarker;
    }
    if (type != 'code') {
      baseData.remove('code_language');
      baseData.remove('code_fence');
      baseData.remove('code_expanded');
    }

    final supportsIndent = const {'bullet', 'numbered', 'checklist', 'quote'}.contains(type);
    final effectiveIndent = supportsIndent
        ? (indentLevel ?? int.tryParse(baseData['indent']?.toString() ?? '') ?? 0)
            .clamp(0, 5)
            .toInt()
        : 0;
    if (effectiveIndent > 0) {
      baseData['indent'] = effectiveIndent;
    } else {
      baseData.remove('indent');
    }

    final Attribute? nextAttribute = switch (type) {
      'heading' => HeaderAttribute(level: headingLevel.clamp(1, 6).toInt()),
      'bullet' => Attribute.ul,
      'numbered' => Attribute.ol,
      'checklist' => checklistChecked ? Attribute.checked : Attribute.unchecked,
      'quote' => Attribute.blockQuote,
      'code' => Attribute.codeBlock,
      _ => null,
    };

    var lineStart = range.start;
    for (var lineIndex = 0; lineIndex < newlineOffsets.length; lineIndex++) {
      final newlineOffset = newlineOffsets[lineIndex];
      final lineData = Map<String, dynamic>.from(baseData)
        ..['text'] = plainText.substring(lineStart, newlineOffset);
      final updated = selectedBlock.copyWith(
        type: type,
        data: lineData,
        updatedAt: DateTime.now(),
      );
      final extra = type == 'code'
          ? <String, dynamic>{
              '_code_group': selectedBlock.id,
              '_code_part': lineIndex,
            }
          : const <String, dynamic>{};

      // Format only this newline. Using formatText(index, 1, blockAttribute)
      // invokes ResolveLineFormatRule, which can carry the block format onto
      // the next newline as well. A direct retain operation keeps adjacent
      // heading/checklist levels independent and persists the token metadata
      // in the same atomic change.
      final lineAttributes = <String, dynamic>{
        'header': null,
        'list': null,
        'blockquote': null,
        'code-block': null,
        'indent': null,
        'token': NoteQuillDocumentCodec.encodeLineMetadata(updated, extra: extra),
      };
      if (nextAttribute != null) {
        lineAttributes[nextAttribute.key] = nextAttribute.value;
      }
      if (effectiveIndent > 0) lineAttributes['indent'] = effectiveIndent;
      _composeLineAttributes(newlineOffset, lineAttributes);
      lineStart = newlineOffset + 1;
    }
    finishFormat('success');
  }

  void _convertCurrentLineToEmbed(String type, {NoteBlock? selectedBlock}) {
    if (!widget.editable || !{'callout', 'toggle'}.contains(type)) return;
    final existing = selectedBlock ?? currentBlock;
    if (existing == null ||
        !const {'paragraph', 'heading', 'bullet', 'numbered', 'checklist', 'quote', 'code'}
            .contains(existing.type)) {
      return;
    }
    final range = _blockRanges()[existing.id];
    if (range == null) return;
    final plainText = _controller.document.toPlainText();
    final start = range.start;
    final end = range.end.clamp(start, plainText.length).toInt();
    if (start >= end || end <= 0 || plainText.codeUnitAt(end - 1) != 10) return;
    final blockText = existing.data['text']?.toString() ??
        plainText.substring(start, end - 1);
    if (blockText.contains('\uFFFC')) return;

    final data = Map<String, dynamic>.from(existing.data)..['text'] = blockText;
    if (type == 'callout') {
      data.remove('toggle_body');
      data.remove('collapsed');
      data.putIfAbsent('callout_icon', () => 'info');
    } else {
      data.remove('callout_icon');
      data['toggle_body'] = data['toggle_body']?.toString() ?? '';
      data['collapsed'] = data['collapsed'] == true;
    }
    final now = DateTime.now();
    final block = existing.copyWith(
      type: type,
      data: data,
      updatedAt: now,
    );
    final embed = BlockEmbed.custom(
      CustomBlockEmbed(
        NoteQuillDocumentCodec.embedTypeForBlock(type),
        NoteQuillDocumentCodec.encodeEmbedPayload(block),
      ),
    );
    _controller.replaceText(
      start,
      end - start,
      embed,
      TextSelection.collapsed(offset: start + 1),
    );
    _controller.replaceText(
      start + 1,
      0,
      '\n',
      TextSelection.collapsed(offset: start + 1),
    );
  }

  void insertDivider() {
    insertBlock(_newBlock('divider', const {'divider_style': 'solid'}));
  }

  void insertTable() {
    final tableDirection = widget.textDirection ?? Directionality.of(context);
    final block = _newBlock('table', {
      'table_rows': NoteTableModel.empty(rows: 3, columns: 3),
      'table_direction': tableDirection == TextDirection.rtl ? 'rtl' : 'ltr',
    });
    if (insertBlock(block)) _requestTableAutoFocus(block.id);
  }

  void _requestTableAutoFocus(String blockId) {
    // Rebuild QuillEditor with the inserted block ID so the embed builder
    // receives the autofocus request even when insertion only triggers an
    // internal controller rebuild.
    if (!mounted) return;
    setState(() => _pendingTableAutoFocusBlockId = blockId);
  }

  /// Converts the active text block to a table only when its content has a
  /// supported tabular representation (TSV, CSV, or a parsed Markdown/HTML
  /// table). Plain prose is left untouched instead of being replaced by an
  /// empty grid.
  bool convertCurrentBlockToTable() {
    if (!widget.editable) return false;
    final source = currentBlock;
    if (source == null ||
        !const {'paragraph', 'heading', 'bullet', 'numbered', 'checklist', 'quote', 'code'}
            .contains(source.type)) {
      return false;
    }

    // Convert only text that is fully represented by this block's Quill range.
    // Paragraphs with embedded line breaks may be split into separate blocks;
    // requiring an exact match prevents replacing one line while leaving the
    // remaining rows behind. Multi-line code blocks have a grouped range and
    // remain convertible as a whole.
    final range = _blockRanges()[source.id];
    if (range == null) return false;
    final plainText = _controller.document.toPlainText();
    final start = range.start.clamp(0, plainText.length).toInt();
    final end = range.end.clamp(start, plainText.length).toInt();
    if (end <= start || plainText.codeUnitAt(end - 1) != 0x0A) return false;

    final blockText = plainText.substring(start, end - 1);
    final sourceText = source.data['text']?.toString() ?? '';
    if (sourceText.trim().isEmpty || blockText != sourceText) return false;

    final parsed = NoteClipboardImportParser.parse(
      plainText: blockText,
      pageId: widget.pageId,
    );
    if (parsed.blocks.length != 1 || parsed.blocks.single.type != 'table') {
      return false;
    }

    final tableDirection = widget.textDirection ?? Directionality.of(context);
    final tableData = Map<String, dynamic>.from(parsed.blocks.single.data)
      ..['table_direction'] = tableDirection == TextDirection.rtl ? 'rtl' : 'ltr';
    final tableBlock = source.copyWith(
      type: 'table',
      data: tableData,
      updatedAt: DateTime.now(),
    );
    // Replace the source block and its terminating newline in one Delta.
    // A two-step replaceText followed by a newline insertion is invalid when
    // this is the final document block: deleting the complete source range can
    // leave Quill with a one-unit document, so inserting at start + 1 targets
    // the forbidden end index. Reuse the codec's canonical block fragment so
    // the table embed and its metadata-bearing line break are committed
    // atomically and match the representation used when loading notes.
    final fragment = NoteQuillDocumentCodec.toDocument([tableBlock]).toDelta().toJson();
    final change = Delta()
      ..retain(start)
      ..delete(end - start);
    _appendInsertOperations(change, fragment);
    _controller.compose(
      change,
      TextSelection.collapsed(offset: start + 1),
      ChangeSource.local,
    );
    _requestTableAutoFocus(tableBlock.id);
    return true;
  }

  void insertToggle() {
    insertBlock(_newBlock('toggle', const {
      'text': 'عنوان قابل للطي',
      'toggle_body': '',
      'collapsed': false,
    }));
  }

  void insertCallout() {
    insertBlock(_newBlock('callout', const {
      'text': '',
      'callout_icon': 'info',
    }));
  }

  NoteBlock _newBlock(String type, Map<String, dynamic> data) {
    final now = DateTime.now();
    return NoteBlock(
      id: NoteIdGenerator.create('block'),
      pageId: widget.pageId,
      type: type,
      data: data,
      orderIndex: _snapshot().length,
      createdAt: now,
      updatedAt: now,
    );
  }

  /// Inserts a typed block as one Quill Delta transaction.
  /// Returns true only after the raw custom-embed payload can be read back by
  /// block ID; callers must not infer success from a derived snapshot alone.
  bool insertBlock(NoteBlock block) {
    if (!widget.editable) return false;
    _insertBlockEmbed(block);
    // Verify against the JSON-safe Delta representation. This also handles
    // legacy Embeddable instances left by the former direct-compose path.
    return embeddedBlockById(block.id) != null;
  }

  NoteBlock? embeddedBlockById(String blockId) {
    if (blockId.trim().isEmpty) return null;
    for (final rawOperation in NoteQuillDocumentCodec.canonicalDeltaJson(_controller.document)) {
      if (rawOperation is! Map) continue;
      final insert = rawOperation['insert'];
      if (insert == null || insert is String) continue;
      final custom = NoteQuillDocumentCodec.normalizeCustom(insert);
      if (custom == null) continue;
      final block = NoteQuillDocumentCodec.decodeEmbedPayload(
        custom['type']?.toString() ?? '',
        custom['data']?.toString() ?? '',
      );
      if (block?.id == blockId) {
        return widget.mediaResolver?.hydrateBlock(block!) ?? block;
      }
    }
    return null;
  }

  /// Inserts an image at the active text caret instead of forcing it onto a
  /// separate block line. Flutter Quill renders the image as an inline
  /// WidgetSpan, leaving the remaining line width available for adjacent text.
  /// The codec persists that mixed line as one paragraph plus an inline embed
  /// payload, so reopening the note restores the same layout.
  bool insertInlineImageBlock(NoteBlock block) => insertInlineMediaBlock(block);

  bool insertInlineFileBlock(NoteBlock block) => insertInlineMediaBlock(block);

  bool insertInlineMediaBlock(NoteBlock block) {
    if (!widget.editable ||
        !const {'image', 'file'}.contains(block.type) ||
        block.id.trim().isEmpty) {
      return false;
    }
    // Code blocks are monospaced source regions; keep media as a normal
    // block adjacent to them instead of mixing a WidgetSpan into code text.
    if (currentBlock?.type == 'code') return insertBlock(block);

    final inlineData = Map<String, dynamic>.from(block.data)
      ..['_observant_inline_embed'] = true;
    final inlineBlock = block.copyWith(data: inlineData);
    final document = _controller.document;
    final maximumOffset = (document.length - 1).clamp(0, 1 << 30).toInt();
    final selection = _controller.selection;
    final rawStart = selection.start < 0 ? maximumOffset : selection.start;
    final rawEnd = selection.end < 0 ? rawStart : selection.end;
    final start = rawStart.clamp(0, maximumOffset).toInt();
    final end = rawEnd.clamp(start, maximumOffset).toInt();
    final insert = NoteQuillDocumentCodec.customEmbedInsertJson(
      embedType: NoteQuillDocumentCodec.embedTypeForBlock(block.type),
      payload: NoteQuillDocumentCodec.encodeEmbedPayload(inlineBlock),
    );
    final change = Delta()..retain(start);
    if (end > start) change.delete(end - start);
    change.insert(insert);
    _controller.compose(
      change,
      TextSelection.collapsed(offset: start + 1),
      ChangeSource.local,
    );
    final insertedOffset = _findEmbedOffset(block.id);
    if (insertedOffset == null || embeddedBlockById(block.id) == null) {
      return false;
    }

    // The line token declares which custom embeds belong to its paragraph.
    // Without refreshing it, Quill can display the media while block-range
    // resolution mistakes it for a standalone block and may remove adjacent
    // text when the media is deleted.
    _syncInlineMediaLineMetadata(block.id, insertedOffset);
    final committedOffset = _findEmbedOffset(block.id) ?? insertedOffset;
    _controller.updateSelection(
      TextSelection.collapsed(offset: committedOffset + 1),
      ChangeSource.local,
    );
    return embeddedBlockById(block.id) != null;
  }

  void _syncInlineMediaLineMetadata(String mediaBlockId, int mediaOffset) {
    final blocks = _snapshot();
    NoteBlock? parent;
    for (final block in blocks) {
      final rawEntries = block.data['inline_embeds'];
      if (rawEntries is List && rawEntries.whereType<Map>().any(
        (entry) => entry['id']?.toString() == mediaBlockId,
      )) {
        parent = block;
        break;
      }
    }
    if (parent == null) return;

    final plainText = _controller.document.toPlainText();
    final safeOffset = mediaOffset.clamp(0, plainText.length).toInt();
    final newlineOffset = plainText.indexOf('\n', safeOffset);
    if (newlineOffset < 0 || newlineOffset >= _controller.document.length) return;
    final refreshed = parent.copyWith(updatedAt: DateTime.now());
    _setLineToken(
      newlineOffset,
      NoteQuillDocumentCodec.encodeLineMetadata(refreshed),
    );
    _lastBlocks = List<NoteBlock>.unmodifiable(_snapshot());
  }

  /// Returns the number of logical blocks before an embed in document order.
  /// This is used only as a recovery fallback if a malformed neighboring Delta
  /// operation prevents the normal codec snapshot from including that embed.
  int? embeddedBlockOrder(String blockId) {
    final offset = _findEmbedOffset(blockId);
    if (offset == null) return null;
    final ranges = _blockRanges();
    return ranges.values.where((range) => range.start < offset).length;
  }

  void _insertBlockEmbed(NoteBlock block) {
    final document = _controller.document;
    final plainText = document.toPlainText();
    final maximumOffset = (document.length - 1).clamp(0, plainText.length).toInt();
    final selection = _controller.selection;
    final rawStart = selection.start < 0 ? maximumOffset : selection.start;
    final rawEnd = selection.end < 0 ? rawStart : selection.end;
    final safeStart = rawStart.clamp(0, maximumOffset).toInt();
    final safeEnd = rawEnd.clamp(safeStart, maximumOffset).toInt();
    // Start a new line first when the caret is in the middle of a line.
    final needsLineBefore =
        safeStart > 0 && plainText.codeUnitAt(safeStart - 1) != 10;
    // When another embed follows directly, add an empty line for the caret.
    final embedFollows =
        safeEnd < plainText.length && plainText.codeUnitAt(safeEnd) == 0xFFFC;

    final embedInsert = NoteQuillDocumentCodec.customEmbedInsertJson(
      embedType: NoteQuillDocumentCodec.embedTypeForBlock(block.type),
      payload: NoteQuillDocumentCodec.encodeEmbedPayload(block),
    );
    final change = Delta()..retain(safeStart);
    if (safeEnd > safeStart) change.delete(safeEnd - safeStart);
    var caret = safeStart;
    if (needsLineBefore) {
      change.insert('\n');
      caret++;
    }
    change.insert(embedInsert);
    caret++;
    // The embed owns its line (embed + line break). Whatever text or empty
    // line followed the caret now sits below it, and the caret goes there.
    change.insert('\n');
    caret++;
    if (embedFollows) change.insert('\n');

    // A single compose prevents listeners/autosave from observing
    // intermediate states.
    _controller.compose(
      change,
      TextSelection.collapsed(offset: caret),
      ChangeSource.local,
    );

    final insertedOffset = _findEmbedOffset(block.id);
    if (insertedOffset == null) return;
    final committedText = _controller.document.toPlainText();
    final lineBreak = committedText.indexOf('\n', insertedOffset + 1);
    final requestedCaret = lineBreak < 0 ? insertedOffset + 1 : lineBreak + 1;
    final lastValidOffset = (_controller.document.length - 1)
        .clamp(0, 1 << 30)
        .toInt();
    _controller.updateSelection(
      TextSelection.collapsed(
        offset: requestedCaret.clamp(0, lastValidOffset).toInt(),
      ),
      ChangeSource.local,
    );
  }

  void replaceBlock(NoteBlock block) {
    if (!widget.editable) return;
    final range = _blockRanges()[block.id];
    if (range != null) {
      replaceBlockAtEmbedOffset(range.start, block);
      return;
    }
    final offset = _findEmbedOffset(block.id);
    if (offset == null) return;
    final embed = BlockEmbed.custom(
      CustomBlockEmbed(
        NoteQuillDocumentCodec.embedTypeForBlock(block.type),
        NoteQuillDocumentCodec.encodeEmbedPayload(block),
      ),
    );
    _controller.replaceText(
      offset,
      1,
      embed,
      TextSelection.collapsed(offset: offset + 1),
      ignoreFocus: true,
    );
  }

  void removeBlock(String blockId) {
    if (!widget.editable) return;
    final range = _blockRanges()[blockId];
    if (range == null) return;
    _removeRange(range);
  }

  void removeCurrentBlock() {
    final block = currentBlock;
    if (block == null) return;
    final range = _blockRanges()[block.id];
    if (range == null) return;
    _removeRange(range);
  }

  void _removeRange(_NoteBlockRange range) {
    final wasRemoving = _isRemovingRange;
    _isRemovingRange = true;
    try {
      _removeRangeUnguarded(range);
    } finally {
      _isRemovingRange = wasRemoving;
    }
  }

  void _removeRangeUnguarded(_NoteBlockRange range) {
    final documentLength = _controller.document.length;
    final length = (range.end - range.start)
        .clamp(0, documentLength - range.start)
        .toInt();
    if (length <= 0) return;
    final isFinalBlock = range.end >= documentLength;
    if (!isFinalBlock) {
      _controller.replaceText(
        range.start,
        length,
        '',
        TextSelection.collapsed(offset: range.start),
        ignoreFocus: true,
      );
      return;
    }

    // Replace the final block with the codec's marked empty-document line.
    // A plain '\n' would inherit the deleted block's fallback metadata in a
    // snapshot and could recreate a deleted image/file/embed on the next save.
    final placeholder = NoteQuillDocumentCodec.toDocument(const []);
    final change = Delta()
      ..retain(range.start)
      ..delete(length);
    _appendInsertOperations(change, placeholder.toDelta().toJson());
    _controller.compose(
      change,
      TextSelection.collapsed(offset: range.start + 1),
      ChangeSource.local,
    );
  }

  void duplicateCurrentBlock() {
    if (!widget.editable) return;
    final block = currentBlock;
    if (block == null) return;
    final range = _blockRanges()[block.id];
    if (range == null) return;
    final now = DateTime.now();
    final clone = NoteBlock(
      id: NoteIdGenerator.create('block'),
      pageId: block.pageId.isEmpty ? widget.pageId : block.pageId,
      type: block.type,
      data: Map<String, dynamic>.from(block.data),
      orderIndex: block.orderIndex + 1,
      createdAt: now,
      updatedAt: now,
    );
    final fragment = NoteQuillDocumentCodec.toDocument([clone]).toDelta().toJson();
    final change = Delta()..retain(range.end);
    _appendInsertOperations(change, fragment);
    _controller.compose(
      change,
      TextSelection.collapsed(offset: range.end + 1),
      ChangeSource.local,
    );
  }

  void moveCurrentBlock(int direction) {
    if (!widget.editable || direction == 0) return;
    final blocks = _snapshot();
    final current = currentBlock;
    if (current == null) return;
    final index = blocks.indexWhere((item) => item.id == current.id);
    final otherIndex = index + (direction < 0 ? -1 : 1);
    if (index < 0 || otherIndex < 0 || otherIndex >= blocks.length) return;
    final ranges = _blockRanges();
    final currentRange = ranges[current.id];
    final otherRange = ranges[blocks[otherIndex].id];
    if (currentRange == null || otherRange == null) return;

    final movingUp = direction < 0;
    final first = movingUp ? otherRange : currentRange;
    final second = movingUp ? currentRange : otherRange;
    if (first.start >= second.start || first.end > second.start) return;
    final firstFragment = _controller.document.toDelta().slice(first.start, first.end);
    final secondFragment = _controller.document.toDelta().slice(second.start, second.end);
    final change = Delta()
      ..retain(first.start)
      ..delete(second.end - first.start);
    _appendInsertOperations(change, secondFragment.toJson());
    _appendInsertOperations(change, firstFragment.toJson());
    final nextOffset = movingUp
        ? first.start + (second.end - second.start)
        : second.start;
    _controller.compose(
      change,
      TextSelection.collapsed(offset: nextOffset),
      ChangeSource.local,
    );
  }

  void resizeCurrentTable({
    bool addRow = false,
    bool addColumn = false,
    bool removeRow = false,
    bool removeColumn = false,
  }) {
    final block = currentBlock;
    if (block == null || block.type != 'table' || !widget.editable) return;
    var rows = NoteTableModel.normalize(block.data['table_rows']);
    if (addRow) rows = NoteTableModel.addRow(rows);
    if (addColumn) rows = NoteTableModel.addColumn(rows);
    if (removeRow) rows = NoteTableModel.removeLastRow(rows);
    if (removeColumn) rows = NoteTableModel.removeLastColumn(rows);
    final data = Map<String, dynamic>.from(block.data)..['table_rows'] = rows;
    replaceBlock(block.copyWith(data: data, updatedAt: DateTime.now()));
  }

  Map<String, _NoteBlockRange> _blockRanges() {
    final cached = _blockRangesCache;
    if (cached != null && _blockRangesGeneration == _documentGeneration) {
      return cached;
    }
    final ranges = <String, _NoteBlockRange>{};
    final documentDelta = NoteQuillDocumentCodec.canonicalDeltaJson(_controller.document);
    // Inline media IDs may be declared by the containing line's token. Also
    // detect them from the live Delta: legacy image/file blocks can become
    // inline when the user types beside them, before their line metadata has
    // been rewritten by a save/reopen cycle.
    final inlineEmbedIds = <String>{};
    for (final rawOperation in documentDelta) {
      if (rawOperation is! Map || rawOperation['insert'] is! String ||
          !(rawOperation['insert'] as String).contains('\n')) {
        continue;
      }
      final rawAttributes = rawOperation['attributes'];
      if (rawAttributes is! Map) continue;
      final attributes = rawAttributes.map((key, value) => MapEntry(key.toString(), value));
      final metadata = NoteQuillDocumentCodec.decodeLineMetadata(attributes['token']);
      final data = metadata['data'];
      final entries = data is Map ? data['inline_embeds'] : null;
      if (entries is List) {
        for (final entry in entries.whereType<Map>()) {
          final id = entry['id']?.toString() ?? '';
          if (id.isNotEmpty) inlineEmbedIds.add(id);
        }
      }
    }
    final documentPlainText = _controller.document.toPlainText();
    var scanOffset = 0;
    for (final rawOperation in documentDelta) {
      if (rawOperation is! Map) continue;
      final insert = rawOperation['insert'];
      if (insert is String) {
        scanOffset += insert.length;
        continue;
      }
      if (insert is! Map) {
        scanOffset++;
        continue;
      }
      final custom = NoteQuillDocumentCodec.normalizeCustom(insert);
      final block = custom == null
          ? null
          : NoteQuillDocumentCodec.decodeEmbedPayload(
              custom['type']?.toString() ?? '',
              custom['data']?.toString() ?? '',
            );
      if (block != null && const {'image', 'file'}.contains(block.type)) {
        final lineStart = scanOffset == 0
            ? 0
            : documentPlainText.lastIndexOf('\n', scanOffset - 1) + 1;
        final foundLineEnd = documentPlainText.indexOf('\n', scanOffset);
        final lineEnd = foundLineEnd < 0 ? documentPlainText.length : foundLineEnd;
        final lineText = documentPlainText
            .substring(lineStart, lineEnd)
            .replaceAll('\uFFFC', '');
        if (block.data['_observant_inline_embed'] == true || lineText.isNotEmpty) {
          inlineEmbedIds.add(block.id);
        }
      }
      scanOffset++;
    }
    var offset = 0;
    var lineStart = 0;
    var logicalBlockIndex = 0;
    String? activeCodeGroup;
    String? activeCodeBlockId;
    int? activeCodePart;
    String? pendingEmbedId;
    var pendingEmbedStart = 0;

    for (final rawOperation in documentDelta) {
      if (rawOperation is! Map) continue;
      final insert = rawOperation['insert'];
      final rawAttributes = rawOperation['attributes'];
      final attributes = rawAttributes is Map
          ? rawAttributes.map((key, value) => MapEntry(key.toString(), value))
          : <String, dynamic>{};

      if (insert is String) {
        for (var index = 0; index < insert.length; index++) {
          if (insert.codeUnitAt(index) != 10) continue;
          final end = offset + index + 1;
          final lineMetadata = NoteQuillDocumentCodec.decodeLineMetadata(
            attributes['token'],
          );
          final lineId = lineMetadata['id']?.toString();
          final activeReveal = _livePreviewReveal;
          if (activeReveal != null &&
              ((activeReveal.prefixMarkerId != null &&
                      lineId == activeReveal.prefixMarkerId) ||
                  (activeReveal.suffixMarkerId != null &&
                      lineId == activeReveal.suffixMarkerId))) {
            lineStart = end;
            continue;
          }

          if (pendingEmbedId != null) {
            ranges[pendingEmbedId] = _NoteBlockRange(pendingEmbedStart, end);
            pendingEmbedId = null;
            logicalBlockIndex++;
            activeCodeGroup = null;
            activeCodeBlockId = null;
            activeCodePart = null;
          } else {
            final metadata = NoteQuillDocumentCodec.decodeLineMetadata(
              attributes['token'],
            );
            final codeGroup = metadata['_code_group']?.toString();
            if (codeGroup != null && codeGroup.isNotEmpty) {
              final codePart = int.tryParse(metadata['_code_part']?.toString() ?? '');
              final startsNewGroup = activeCodeGroup != codeGroup ||
                  (codePart != null && activeCodePart != null && codePart <= activeCodePart);
              if (!startsNewGroup && activeCodeBlockId != null) {
                final existing = ranges[activeCodeBlockId];
                if (existing != null) {
                  ranges[activeCodeBlockId] = _NoteBlockRange(existing.start, end);
                }
              } else {
                activeCodeGroup = codeGroup;
                final snapshotBlock = logicalBlockIndex < _lastBlocks.length
                    ? _lastBlocks[logicalBlockIndex]
                    : null;
                final id = snapshotBlock?.type == 'code'
                    ? snapshotBlock!.id
                    : metadata['id']?.toString() ?? '';
                activeCodeBlockId = id;
                if (id.isNotEmpty) {
                  ranges[id] = _NoteBlockRange(lineStart, end);
                }
                logicalBlockIndex++;
              }
              activeCodePart = codePart;
            } else {
              activeCodeGroup = null;
              activeCodeBlockId = null;
              activeCodePart = null;
              final snapshotBlock = logicalBlockIndex < _lastBlocks.length
                  ? _lastBlocks[logicalBlockIndex]
                  : null;
              final id = snapshotBlock?.id ?? metadata['id']?.toString() ?? '';
              if (id.isNotEmpty) {
                ranges[id] = _NoteBlockRange(lineStart, end);
              }
              logicalBlockIndex++;
            }
          }

          lineStart = end;
        }
        offset += insert.length;
      } else if (insert is Map) {
        final custom = NoteQuillDocumentCodec.normalizeCustom(insert);
        final block = custom == null
            ? null
            : NoteQuillDocumentCodec.decodeEmbedPayload(
                custom['type']?.toString() ?? '',
                custom['data']?.toString() ?? '',
              );
        if (block != null && inlineEmbedIds.contains(block.id)) {
          ranges[block.id] = _NoteBlockRange(offset, offset + 1);
        } else {
          if (pendingEmbedId != null) {
            ranges[pendingEmbedId] = _NoteBlockRange(pendingEmbedStart, offset);
            pendingEmbedId = null;
            logicalBlockIndex++;
          }
          activeCodeGroup = null;
          activeCodeBlockId = null;
          activeCodePart = null;
          if (block != null) {
            final snapshotBlock = logicalBlockIndex < _lastBlocks.length
                ? _lastBlocks[logicalBlockIndex]
                : null;
            final id = snapshotBlock?.type == block.type
                ? snapshotBlock!.id
                : block.id;
            if (id.isNotEmpty) {
              ranges[id] = _NoteBlockRange(offset, offset + 1);
              pendingEmbedId = id;
              pendingEmbedStart = offset;
            }
          }
        }
        offset++;
      }
    }

    final snapshot = Map<String, _NoteBlockRange>.unmodifiable(ranges);
    _blockRangesCache = snapshot;
    _blockRangesGeneration = _documentGeneration;
    return snapshot;
  }

  void _appendInsertOperations(Delta target, List<dynamic> operations) {
    for (final rawOperation in operations) {
      if (rawOperation is! Map || !rawOperation.containsKey('insert')) continue;
      final attributes = rawOperation['attributes'];
      target.insert(
        rawOperation['insert'],
        attributes is Map
            ? attributes.map((key, value) => MapEntry(key.toString(), value))
            : null,
      );
    }
  }

  int? _findEmbedOffset(String blockId) {
    var offset = 0;
    for (final rawOperation in NoteQuillDocumentCodec.canonicalDeltaJson(_controller.document)) {
      if (rawOperation is! Map) continue;
      final insert = rawOperation['insert'];
      if (insert is String) {
        offset += insert.length;
        continue;
      }
      if (insert is Map) {
        final custom = NoteQuillDocumentCodec.normalizeCustom(insert);
        if (custom != null) {
          final type = custom['type']?.toString() ?? '';
          final block = NoteQuillDocumentCodec.decodeEmbedPayload(
            type,
            custom['data']?.toString() ?? '',
          );
          if (block?.id == blockId) return offset;
        }
        offset++;
      }
    }
    return null;
  }

  /// Replaces a typed wiki/tag token and marks the inserted text with an
  /// internal Quill link so the reference is directly tappable in the editor.
  void replaceTokenWithInternalLink({
    required int start,
    required int end,
    required String text,
    required String url,
    String suffix = '',
  }) {
    if (!widget.editable || start < 0 || end < start || text.isEmpty) return;
    final plainText = _controller.document.toPlainText();
    if (end > plainText.length) return;
    _controller.replaceText(
      start,
      end - start,
      '$text$suffix',
      TextSelection.collapsed(offset: start + text.length + suffix.length),
      ignoreFocus: true,
    );
    _controller.formatText(start, text.length, LinkAttribute(url));
    _controller.updateSelection(
      TextSelection.collapsed(offset: start + text.length + suffix.length),
      ChangeSource.local,
    );
  }

  void insertText(String text) {
    if (!widget.editable || text.isEmpty) return;
    final selection = _controller.selection;
    _controller.replaceText(
      selection.start,
      selection.end - selection.start,
      text,
      TextSelection.collapsed(offset: selection.start + text.length),
    );
  }

  void copySelection() {
    // ignore: experimental_member_use
    _controller.clipboardSelection(true);
  }

  void cutSelection() {
    if (widget.editable) {
      // ignore: experimental_member_use
      _controller.clipboardSelection(false);
    }
  }

  Future<void> pasteAtSelection() async {
    if (!widget.editable) return;
    final handled = await _handleSmartClipboardPaste();
    if (!handled && mounted && widget.editable) {
      // ignore: experimental_member_use
      await _controller.clipboardPaste();
    }
  }

  Future<bool> _handleSmartClipboardPaste() async {
    if (!widget.editable) return true;

    String? clipboardText;
    String? clipboardHtml;
    var nativeClipboardHasUri = false;
    if (defaultTargetPlatform == TargetPlatform.android) {
      try {
        final native = await _clipboardChannel.invokeMapMethod<String, Object?>(
          'readClipboard',
        );
        clipboardText = native?['text']?.toString();
        clipboardHtml = native?['html']?.toString();
        nativeClipboardHasUri = native?['hasUri'] == true;
      } on PlatformException {
        // The public Flutter clipboard API remains the cross-platform fallback.
      } on MissingPluginException {
        // Older or non-Android builds may not expose the native channel.
      }
    }

    if (nativeClipboardHasUri) {
      final nativeText = clipboardText ?? '';
      final nativeHtml = clipboardHtml ?? '';
      NoteLogService.instance.log(
        level: 'debug',
        scope: 'clipboard',
        event: 'clipboard_paste_started',
        message: 'A clipboard paste was requested.',
        metadata: {
          'clipboard_source': 'native_uri',
          'text_bytes': utf8.encode(nativeText).length,
          'html_bytes': utf8.encode(nativeHtml).length,
          'clipboard_line_count': nativeText.isEmpty ? 0 : nativeText.split('\n').length,
        },
      );
      NoteLogService.instance.log(
        level: 'debug',
        scope: 'clipboard',
        event: 'clipboard_paste_delegated',
        message: 'Clipboard contains a native URI and was delegated to Quill.',
        metadata: {'native_clipboard_has_uri': true, 'reason': 'native_uri'},
      );
      // A URI-bearing Android clip may be an image or file. Leave it to
      // Quill's remaining clipboard handlers instead of flattening it to text.
      return false;
    }

    if (clipboardText == null || clipboardText.isEmpty) {
      try {
        clipboardText = (await Clipboard.getData(Clipboard.kTextPlain))?.text ??
            clipboardText;
      } on PlatformException {
        // A clipboard provider may deny access; the native Quill fallback can
        // still handle other clipboard payloads when no text is available.
      }
    }

    final text = clipboardText ?? '';
    final html = clipboardHtml ?? '';
    final clipboardSource = text.isNotEmpty && html.isNotEmpty
        ? 'plain_text_and_html'
        : html.isNotEmpty
            ? 'html'
            : text.isNotEmpty
                ? 'plain_text'
                : 'none';
    NoteLogService.instance.log(
      level: 'debug',
      scope: 'clipboard',
      event: 'clipboard_paste_started',
      message: 'A clipboard paste was requested.',
      metadata: {
        'clipboard_source': clipboardSource,
        'text_bytes': utf8.encode(text).length,
        'html_bytes': utf8.encode(html).length,
        'clipboard_line_count': text.isEmpty ? 0 : text.split('\n').length,
      },
    );
    if (text.trim().isEmpty && html.trim().isEmpty) return false;

    final textBytes = utf8.encode(text).length;
    final htmlBytes = utf8.encode(html).length;
    final clipboardLineCount = text.isEmpty ? 0 : text.split('\n').length;
    final useBackgroundParser =
        textBytes + htmlBytes >= _clipboardBackgroundParseByteThreshold ||
        clipboardLineCount >= _clipboardBackgroundParseLineThreshold;

    final parseStopwatch = Stopwatch()..start();
    late final NoteClipboardImportResult imported;
    if (useBackgroundParser) {
      try {
        final payload = await compute<Map<String, Object?>, Map<String, Object?>>(
          parseNoteClipboardImportInIsolate,
          {
            'plain_text': text,
            'html': html,
            'page_id': widget.pageId,
          },
          debugLabel: 'observant-note-clipboard-parse',
        );
        imported = NoteClipboardImportResult.fromTransferPayload(payload);
      } catch (error, stackTrace) {
        NoteLogService.instance.recordCaught(
          scope: 'clipboard',
          event: 'clipboard_background_parse_failed',
          message: 'Background clipboard parsing failed; the local parser was used as a fallback.',
          error: error,
          stackTrace: stackTrace,
          level: 'warning',
        );
        imported = NoteClipboardImportParser.parse(
          plainText: text,
          html: html,
          pageId: widget.pageId,
        );
      }
    } else {
      imported = NoteClipboardImportParser.parse(
        plainText: text,
        html: html,
        pageId: widget.pageId,
      );
    }
    parseStopwatch.stop();
    NoteLogService.instance.log(
      level: 'debug',
      scope: 'clipboard',
      event: 'clipboard_parse_completed',
      message: 'Clipboard parsing completed without storing clipboard content.',
      durationMs: parseStopwatch.elapsedMilliseconds,
      metadata: {
        'text_bytes': utf8.encode(text).length,
        'html_bytes': utf8.encode(html).length,
        'clipboard_line_count': clipboardLineCount,
        'clipboard_source': clipboardSource,
        'parser_type': html.isNotEmpty ? (text.isNotEmpty ? 'mixed_markdown' : 'html_markdown') : 'markdown_text',
        'parser_execution': useBackgroundParser ? 'background_isolate' : 'ui_isolate',
        'parse_duration_ms': parseStopwatch.elapsedMilliseconds,
        'parse_duration_us': parseStopwatch.elapsedMicroseconds,
        'is_structured': imported.isStructured,
        'block_count': imported.blocks.length,
        'table_count': imported.blocks.where((block) => block.type == 'table').length,
        'math_count': imported.blocks.where((block) => block.type == 'math').length,
        'diagram_count': imported.blocks.where((block) => block.type == 'diagram').length,
        'chart_count': imported.blocks.where((block) => block.type == 'chart').length,
        'callout_count': imported.blocks.where((block) => block.type == 'callout').length,
        'footnote_count': imported.blocks.where((block) => block.type == 'footnote_definition').length,
        'requires_code_confirmation': imported.requiresCodeConfirmation,
        'truncated_table': imported.truncatedTable,
      },
    );

    if (imported.requiresCodeConfirmation) {
      if (!mounted) return true;
      final pasteAsCode = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('تم اكتشاف كود'),
          content: const Text('كيف تريد لصق هذا المحتوى؟'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('كنص عادي'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('كتلة كود'),
            ),
          ],
        ),
      );
      if (!mounted) return true;
      if (pasteAsCode == null) return true;
      if (!pasteAsCode) {
        _insertPlainClipboardText(imported.plainText);
        return true;
      }
    }

    if (!imported.isStructured) {
      NoteLogService.instance.log(
        level: 'debug',
        scope: 'clipboard',
        event: 'clipboard_paste_delegated',
        message: 'Clipboard content was delegated to the native Quill paste path.',
        metadata: {'reason': 'not_structured'},
      );
      // Let Quill perform the ordinary plain/rich paste. This also preserves
      // native formatted clipboard behavior on iOS and desktop platforms.
      return false;
    }

    if (imported.blocks.isEmpty) {
      return false;
    }

    final deltaWatch = Stopwatch()..start();
    _insertClipboardBlocks(imported.blocks);
    deltaWatch.stop();
    NoteLogService.instance.log(
      level: 'debug',
      scope: 'clipboard',
      event: 'clipboard_blocks_inserted',
      message: 'Structured clipboard blocks were inserted into the editor.',
      durationMs: deltaWatch.elapsedMilliseconds,
      metadata: {
        'block_count': imported.blocks.length,
        'table_count': imported.blocks.where((block) => block.type == 'table').length,
        'math_count': imported.blocks.where((block) => block.type == 'math').length,
        'diagram_count': imported.blocks.where((block) => block.type == 'diagram').length,
        'chart_count': imported.blocks.where((block) => block.type == 'chart').length,
        'callout_count': imported.blocks.where((block) => block.type == 'callout').length,
        'footnote_count': imported.blocks.where((block) => block.type == 'footnote_definition').length,
        'caret_offset': _controller.selection.extentOffset,
        'truncated_table': imported.truncatedTable,
      },
    );
    if (imported.truncatedTable && mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(
          content: Text('تم استيراد الجدول ضمن الحد المدعوم: 100 صف و20 عموداً.'),
        ),
      );
    }
    return true;
  }

  void _insertPlainClipboardText(String text) {
    if (text.isEmpty || !widget.editable) return;
    final selection = _controller.selection;
    final start = selection.start.clamp(0, _controller.document.length - 1).toInt();
    final end = selection.end.clamp(start, _controller.document.length - 1).toInt();
    _controller.replaceText(
      start,
      end - start,
      text,
      TextSelection.collapsed(offset: start + text.length),
    );
  }

  void _insertClipboardBlocks(List<NoteBlock> blocks) {
    if (!widget.editable || blocks.isEmpty) return;
    final document = _controller.document;
    final plainText = document.toPlainText();
    final selection = _controller.selection;
    final start = selection.start.clamp(0, document.length - 1).toInt();
    var end = selection.end.clamp(start, document.length - 1).toInt();

    // The imported fragment already ends with a block newline. Consume the
    // selected line break when replacing text at its end so paste does not
    // leave an accidental blank paragraph after a table or code block.
    if (end < plainText.length && plainText.codeUnitAt(end) == 10) end++;
    final needsLeadingBreak = start > 0 && plainText.codeUnitAt(start - 1) != 10;

    final orderedBlocks = List<NoteBlock>.generate(
      blocks.length,
      (index) => blocks[index].copyWith(orderIndex: index),
      growable: false,
    );
    final fragment = NoteQuillDocumentCodec.toDocument(orderedBlocks).toDelta();
    final change = Delta()
      ..retain(start)
      ..delete(end - start);
    var insertedLength = 0;
    if (needsLeadingBreak) {
      change.insert('\n');
      insertedLength++;
    }
    for (final raw in fragment.toJson()) {
      if (!raw.containsKey('insert')) continue;
      final attributes = raw['attributes'];
      change.insert(
        raw['insert'],
        attributes is Map
            ? attributes.map((key, value) => MapEntry(key.toString(), value))
            : null,
      );
      final insert = raw['insert'];
      insertedLength += insert is String ? insert.length : 1;
    }
    _controller.compose(
      change,
      TextSelection.collapsed(offset: start + insertedLength),
      ChangeSource.local,
    );
  }

  void _applyPairedCharacterBehavior(String previousText, String currentText) {
    if (!widget.editable ||
        !_controller.selection.isCollapsed ||
        _focusedTableCellIds.isNotEmpty) {
      return;
    }

    final caret = _controller.selection.extentOffset;
    if (caret < 0) return;

    final block = currentBlock;
    final activeAttributes = _controller.getSelectionStyle().attributes;
    final isCodeContext = block?.type == 'code' ||
        activeAttributes.containsKey(Attribute.inlineCode.key) ||
        activeAttributes.containsKey(Attribute.codeBlock.key);

    final edit = NotePairedCharacterBehavior.detect(
      previousText: previousText,
      currentText: currentText,
      caretOffset: caret,
      isCodeContext: isCodeContext,
    );
    if (edit == null) return;

    _isApplyingPairedCharacterEdit = true;
    try {
      switch (edit.kind) {
        case NotePairedCharacterEditKind.insertClosing:
        case NotePairedCharacterEditKind.wrapSelection:
          _controller.replaceText(
            edit.editOffset,
            0,
            edit.insertedText,
            TextSelection.collapsed(offset: edit.selectionOffset),
            ignoreFocus: true,
          );
          break;
        case NotePairedCharacterEditKind.skipExistingClosing:
        case NotePairedCharacterEditKind.deleteMatchingPair:
          _controller.replaceText(
            edit.editOffset,
            1,
            '',
            TextSelection.collapsed(offset: edit.selectionOffset),
            ignoreFocus: true,
          );
          break;
      }
    } finally {
      _isApplyingPairedCharacterEdit = false;
      _lastKnownPlainText = _controller.document.toPlainText();
    }
  }

  bool _changeContainsMarkdownBoundary(Delta change) {
    for (final raw in change.toJson()) {
      final insert = raw['insert'];
      if (insert is String && RegExp(r'[ \n)=*_~=`^<>]').hasMatch(insert)) return true;
    }
    return false;
  }

  void _applyLiveMarkdownShortcut(DocChange change, {required String plainText}) {
    if (!widget.editable || !_controller.selection.isCollapsed) return;

    final caret = _controller.selection.extentOffset;
    if (caret < 0 || caret > plainText.length) return;
    final lineStart = caret <= 0 ? 0 : plainText.lastIndexOf('\n', caret - 1) + 1;
    final lineBreak = plainText.indexOf('\n', caret);
    final lineEnd = lineBreak < 0 ? plainText.length : lineBreak;
    final currentLine = plainText.substring(lineStart, lineEnd);

    final inlineShortcut = detectNoteInlineMarkdownShortcut(
      currentLine,
      (caret - lineStart).clamp(0, currentLine.length).toInt(),
    );
    if (inlineShortcut != null) {
      if (currentBlock?.type == 'code') return;
      final absoluteStart = lineStart + inlineShortcut.start;
      final replacementLength = inlineShortcut.end - inlineShortcut.start;
      _controller.replaceText(
        absoluteStart,
        replacementLength,
        inlineShortcut.text,
        TextSelection.collapsed(offset: absoluteStart + inlineShortcut.text.length),
        ignoreFocus: true,
      );
      final length = inlineShortcut.text.length;
      final formattedLength = (inlineShortcut.formatLength ?? length)
          .clamp(0, length)
          .toInt();
      switch (inlineShortcut.kind) {
        case 'bold':
          _controller.formatText(absoluteStart, formattedLength, Attribute.bold);
          break;
        case 'italic':
          _controller.formatText(absoluteStart, formattedLength, Attribute.italic);
          break;
        case 'bold_italic':
          _controller.formatText(absoluteStart, formattedLength, Attribute.bold);
          _controller.formatText(absoluteStart, formattedLength, Attribute.italic);
          break;
        case 'strikethrough':
          _controller.formatText(absoluteStart, formattedLength, Attribute.strikeThrough);
          break;
        case 'highlight':
          _controller.formatText(
            absoluteStart,
            formattedLength,
            const BackgroundAttribute('#FFF2A8'),
          );
          break;
        case 'inline_code':
          _controller.formatText(absoluteStart, formattedLength, Attribute.inlineCode);
          break;
        case 'underline':
          _controller.formatText(absoluteStart, formattedLength, const UnderlineAttribute());
          break;
        case 'superscript':
          _controller.formatText(
            absoluteStart,
            formattedLength,
            ScriptAttribute(ScriptAttributes.sup),
          );
          break;
        case 'subscript':
          _controller.formatText(
            absoluteStart,
            formattedLength,
            ScriptAttribute(ScriptAttributes.sub),
          );
          break;
        case 'link':
          final url = inlineShortcut.url;
          if (url != null && url.isNotEmpty) {
            _controller.formatText(absoluteStart, formattedLength, LinkAttribute(url));
          }
          break;
      }
      return;
    }

    // A block prefix is already present as a temporary Live Preview marker.
    // Do not feed that same visible prefix back into the legacy Markdown
    // shortcut detector when the user types inside its content line.
    if (_livePreviewReveal?.blockPrefix.isNotEmpty == true) return;

    final shortcut = detectNoteMarkdownShortcut(currentLine);
    if (shortcut != null) {
      if (shortcut.blockType == 'escaped') {
        final nextCaret = (caret - shortcut.removeLength).clamp(0, plainText.length).toInt();
        _controller.replaceText(
          lineStart,
          shortcut.removeLength,
          '',
          TextSelection.collapsed(offset: nextCaret),
          ignoreFocus: true,
        );
        return;
      }

      final activeBlock = currentBlock;
      if (activeBlock?.type == 'code') return;

      final nextCaret = (caret - shortcut.removeLength).clamp(0, plainText.length).toInt();
      _controller.replaceText(
        lineStart,
        shortcut.removeLength,
        '',
        TextSelection.collapsed(offset: nextCaret),
        ignoreFocus: true,
      );
      unawaited(formatCurrentBlock(
        shortcut.blockType,
        headingLevel: shortcut.headingLevel ?? 1,
        checklistChecked: shortcut.checked,
        indentLevel: shortcut.indentLevel,
      ));
      if (shortcut.blockType == 'checklist' && shortcut.checked) {
        final converted = currentBlock;
        if (converted != null && converted.type == 'checklist') {
          final taskText = converted.data['text']?.toString() ?? '';
          if (taskText.isEmpty) {
            // Apply strike-through as the pending typing style so text entered
            // after `- [x] ` is visibly completed from its first character.
            _controller.formatSelection(Attribute.strikeThrough);
          } else {
            _applyChecklistAppearance(converted, checked: true);
          }
        }
      }
      return;
    }

    // Enter finalizes an Obsidian callout after its quoted block is closed.
    // The callout parser looks for a blank quoted line, so multi-line body
    // content remains editable while the user is typing it.
    if (currentLine.isNotEmpty || caret != lineStart) return;
    if (_convertCompletedMarkdownCallout(lineStart)) return;

    if (!_changeInsertedNewline(change)) return;
    _applySmartEmptyLineBehavior();
    _convertPreviousMarkdownBlock(plainText, lineStart);
  }

  bool _changeInsertedNewline(DocChange change) {
    return change.change.toJson().any((raw) {
      final insert = raw['insert'];
      return insert is String && insert.contains('\n');
    });
  }

  bool _convertCompletedMarkdownCallout(int currentLineStart) {
    if (!widget.editable || currentLineStart <= 0) return false;

    final blocks = _snapshot();
    final ranges = _blockRanges();
    final preceding = <NoteBlock>[];
    for (final block in blocks) {
      final range = ranges[block.id];
      if (range != null && range.end <= currentLineStart) preceding.add(block);
    }
    if (preceding.isEmpty) return false;

    // A blank quote line is the explicit end marker. This lets a writer use
    // several Enter presses for the callout body before converting it.
    var lastIndex = preceding.length - 1;
    final trailing = preceding[lastIndex];
    final trailingText = trailing.data['text']?.toString() ?? '';
    if (trailingText.isNotEmpty ||
        !const {'quote', 'paragraph'}.contains(trailing.type)) {
      return false;
    }
    final trailingRange = ranges[trailing.id];
    if (trailingRange == null) return false;

    // When Quill already changed the empty terminator to a paragraph, it is
    // only a separator and must remain outside the callout embed.
    final includeTrailingBlank = trailing.type == 'quote';
    final quoteEndIndex = lastIndex - 1;
    if (quoteEndIndex < 0 || preceding[quoteEndIndex].type != 'quote') return false;

    var firstIndex = quoteEndIndex;
    while (firstIndex > 0) {
      final current = preceding[firstIndex];
      final previous = preceding[firstIndex - 1];
      final currentRange = ranges[current.id];
      final previousRange = ranges[previous.id];
      if (previous.type != 'quote' ||
          currentRange == null ||
          previousRange == null ||
          previousRange.end != currentRange.start) {
        break;
      }
      firstIndex--;
    }

    final quoteBlocks = preceding.sublist(firstIndex, quoteEndIndex + 1);
    if (quoteBlocks.isEmpty) return false;
    final headerText = quoteBlocks.first.data['text']?.toString() ?? '';
    final shortcut = detectNoteCalloutMarkdownShortcut(headerText);
    if (shortcut == null) return false;

    final bodyLines = quoteBlocks
        .skip(1)
        .map((block) => block.data['text']?.toString() ?? '')
        .toList();
    final icon = switch (shortcut.type) {
      'warning' || 'caution' || 'attention' || 'danger' || 'error' || 'failure' || 'fail' || 'bug' => 'warning',
      'tip' || 'hint' => 'tip',
      'success' || 'check' || 'done' => 'success',
      'question' || 'help' || 'faq' || 'important' => 'question',
      _ => 'info',
    };
    final data = Map<String, dynamic>.from(quoteBlocks.first.data)
      ..remove('marks')
      ..remove('indent')
      ..remove('level')
      ..remove('checked')
      ..['text'] = bodyLines.join('\n')
      ..['callout_type'] = shortcut.type
      ..['callout_title'] = shortcut.title
      ..['callout_icon'] = icon
      ..['callout_foldable'] = shortcut.foldable
      ..['collapsed'] = shortcut.collapsed;
    final source = quoteBlocks.first;
    final callout = source.copyWith(
      type: 'callout',
      data: data,
      updatedAt: DateTime.now(),
    );
    final firstRange = ranges[source.id];
    final lastQuoteRange = ranges[quoteBlocks.last.id];
    if (firstRange == null || lastQuoteRange == null) return false;
    final replaceEnd = includeTrailingBlank ? trailingRange.end : lastQuoteRange.end;
    if (replaceEnd <= firstRange.start) return false;

    final embed = BlockEmbed.custom(
      CustomBlockEmbed(
        NoteQuillDocumentCodec.calloutEmbedType,
        NoteQuillDocumentCodec.encodeEmbedPayload(callout),
      ),
    );
    _controller.replaceText(
      firstRange.start,
      replaceEnd - firstRange.start,
      embed,
      TextSelection.collapsed(offset: firstRange.start + 1),
      ignoreFocus: true,
    );
    _controller.replaceText(
      firstRange.start + 1,
      0,
      '\n',
      TextSelection.collapsed(offset: firstRange.start + 2),
      ignoreFocus: true,
    );
    // The line after the embed may have inherited the quote attribute from
    // the final empty quoted line. Start normal typing in a paragraph instead.
    unawaited(formatCurrentBlock('paragraph'));
    return true;
  }

  void _applySmartEmptyLineBehavior() {
    final selected = currentBlock;
    if (selected == null || (selected.data['text']?.toString() ?? '').isNotEmpty) {
      return;
    }
    final blocks = _snapshot();
    final index = blocks.indexWhere((block) => block.id == selected.id);
    if (index <= 0 || index >= blocks.length) return;
    final previous = blocks[index - 1];
    final shouldExit = switch (selected.type) {
      'heading' => previous.type == 'heading',
      'bullet' || 'numbered' || 'checklist' =>
        previous.type == selected.type && (previous.data['text']?.toString() ?? '').isEmpty,
      'quote' => previous.type == 'quote' && (previous.data['text']?.toString() ?? '').isEmpty,
      _ => false,
    };
    if (shouldExit) unawaited(formatCurrentBlock('paragraph'));
  }

  void _convertPreviousMarkdownBlock(String plainText, int currentLineStart) {
    if (currentLineStart <= 0 || currentLineStart > plainText.length) return;
    final previousLineEnd = currentLineStart - 1;
    final previousLineStart = previousLineEnd <= 0
        ? 0
        : plainText.lastIndexOf('\n', previousLineEnd - 1) + 1;
    final previousLine = plainText.substring(previousLineStart, previousLineEnd);

    final wikiLink = NoteObsidianSyntax.parseStandaloneWikiLink(previousLine);
    if (wikiLink != null &&
        widget.onResolveWikiLink != null &&
        currentBlock?.type != 'code') {
      unawaited(_replaceStandaloneWikiLink(
        start: previousLineStart,
        sourceLine: previousLine,
        wikiLink: wikiLink,
      ));
      return;
    }

    final codeFence = detectNoteCodeFenceShortcut(previousLine);
    if (codeFence != null) {
      final activeCode = currentBlock;
      if (activeCode != null && activeCode.type == 'code') {
        // A matching bare fence closes only the active code group. The marker
        // line is removed without reformatting the preceding code lines.
        final storedMarker = activeCode.data['code_fence']?.toString();
        final openingMarker = storedMarker == null || storedMarker.isEmpty
            ? '`'
            : storedMarker;
        if (codeFence.language.isEmpty &&
            codeFence.marker.codeUnitAt(0) == openingMarker.codeUnitAt(0) &&
            codeFence.length >= openingMarker.length) {
          _closeCurrentMarkdownCodeFence(previousLineStart, previousLine.length);
        }
        return;
      }
      _controller.replaceText(
        previousLineStart,
        previousLine.length,
        '',
        TextSelection.collapsed(offset: previousLineStart),
        ignoreFocus: true,
      );
      unawaited(formatCurrentBlock(
        'code',
        codeLanguage: codeFence.language,
        codeFenceMarker: codeFence.marker,
      ));
      return;
    }

    // Other block markers are literal code while the caret is in a code block.
    if (currentBlock?.type == 'code') return;

    if (isNoteMarkdownHorizontalRule(previousLine)) {
      final block = _newBlock('divider', const {'divider_style': 'solid'});
      final embed = BlockEmbed.custom(
        CustomBlockEmbed(
          NoteQuillDocumentCodec.embedTypeForBlock('divider'),
          NoteQuillDocumentCodec.encodeEmbedPayload(block),
        ),
      );
      _controller.replaceText(
        previousLineStart,
        previousLine.length + 1,
        embed,
        TextSelection.collapsed(offset: previousLineStart + 1),
        ignoreFocus: true,
      );
      _controller.replaceText(
        previousLineStart + 1,
        0,
        '\n',
        TextSelection.collapsed(offset: previousLineStart + 2),
        ignoreFocus: true,
      );
    }
  }

  Future<void> _replaceStandaloneWikiLink({
    required int start,
    required String sourceLine,
    required NoteWikiLink wikiLink,
  }) async {
    final resolver = widget.onResolveWikiLink;
    if (resolver == null || !mounted) return;
    NoteBlock? resolved;
    try {
      resolved = await resolver(wikiLink);
    } catch (_) {
      return;
    }
    if (!mounted || resolved == null || !const {'page_link', 'note_embed'}.contains(resolved.type)) return;

    // The resolver performs a database lookup. Do not replace text if the user
    // edited this line while that lookup was in flight.
    final latestText = _controller.document.toPlainText();
    final end = start + sourceLine.length;
    if (start < 0 || end >= latestText.length ||
        latestText.substring(start, end) != sourceLine ||
        latestText.codeUnitAt(end) != 0x0A) {
      return;
    }

    final embed = BlockEmbed.custom(
      CustomBlockEmbed(
        NoteQuillDocumentCodec.embedTypeForBlock(resolved.type),
        NoteQuillDocumentCodec.encodeEmbedPayload(resolved),
      ),
    );
    _controller.replaceText(
      start,
      sourceLine.length + 1,
      embed,
      TextSelection.collapsed(offset: start + 1),
      ignoreFocus: true,
    );
    _controller.replaceText(
      start + 1,
      0,
      '\n',
      TextSelection.collapsed(offset: start + 2),
      ignoreFocus: true,
    );
  }

  void _closeCurrentMarkdownCodeFence(int markerStart, int markerLength) {
    final current = currentBlock;
    if (current == null || current.type != 'code') return;

    // Remove the fence and its newline, leaving the trailing document newline
    // as a blank paragraph after the code block.
    _controller.replaceText(
      markerStart,
      markerLength + 1,
      '',
      TextSelection.collapsed(offset: markerStart),
      ignoreFocus: true,
    );

    final paragraph = _newBlock('paragraph', const {'text': ''});
    _composeLineAttributes(markerStart, {
      'token': NoteQuillDocumentCodec.encodeLineMetadata(paragraph),
      'code-block': null,
    });
    _controller.updateSelection(
      TextSelection.collapsed(offset: markerStart),
      ChangeSource.local,
    );
  }

  @override
  void dispose() {
    // Table cells keep their local edit buffer between debounced Quill writes.
    // Flush every still-mounted table before disposing the shared controller.
    // Then publish one final snapshot if a controller change was queued but its
    // asynchronous change-stream notification had not reached onChanged yet.
    _editorFocusNode.removeListener(_handleEditorFocusChanged);

    for (final flush in _tablePendingFlushCallbacks.values.toList()) {
      try {
        flush();
      } catch (error, stackTrace) {
        FlutterError.reportError(FlutterErrorDetails(
          exception: error,
          stack: stackTrace,
          library: 'Observant note editor',
          context: ErrorDescription('while flushing a table before editor disposal'),
        ));
      }
    }
    _tablePendingFlushCallbacks.clear();
    _tablePointerInteractionCallbacks.clear();

    unawaited(_changeSubscription?.cancel());
    _controller.removeListener(_handleControllerStateChanged);
    _invalidateDocumentCaches();

    if (_controllerStateMayNeedFinalSnapshot) {
      try {
        widget.onChanged?.call(_snapshot());
        _controllerStateMayNeedFinalSnapshot = false;
      } catch (error, stackTrace) {
        FlutterError.reportError(FlutterErrorDetails(
          exception: error,
          stack: stackTrace,
          library: 'Observant note editor',
          context: ErrorDescription('while publishing the final note snapshot'),
        ));
      }
    }

    _controller.dispose();
    _editorFocusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => developer.Timeline.timeSync(
    'notes.unified_editor.build',
    () => _buildEditorSurface(context),
    arguments: const {'surface': 'quill_editor'},
  );

  Widget _buildEditorSurface(BuildContext context) {
    // Paragraph directions are stored on their own Quill lines. LTR is only
    // the neutral fallback for empty/number-only lines; it must not inherit
    // Arabic UI direction and turn an entire mixed-language document RTL.
    const direction = TextDirection.ltr;
    final editorMinHeight = widget.minHeight != null &&
            widget.minHeight!.isFinite &&
            widget.minHeight! > 0
        ? widget.minHeight!
        : 0.0;

    return Directionality(
      textDirection: direction,
      // QuillEditorConfig.minHeight is only honored when Quill owns scrolling.
      // This editor is intentionally non-scrollable inside the page scroll
      // view, so constrain the render surface externally to keep blank space
      // hit-testable and let taps place the caret on the final available line.
      child: Listener(
        onPointerDown: _recordEditorPointerDown,
        onPointerUp: _recordEditorPointerUp,
        onPointerCancel: _recordEditorPointerCancel,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: editorMinHeight),
          child: QuillEditor.basic(
            controller: _controller,
          focusNode: _editorFocusNode,
          config: QuillEditorConfig(
            scrollable: false,
            customStyles: _buildHeadingStyles(context),
            textSpanBuilder: _buildInlineMathSpan,
            customLinkPrefixes: const [
              'observant-note',
              'observant-tag',
              'observant',
            ],
            autoFocus: widget.autoFocus,
            editorKey: _quillEditorKey,
            // Quill's document caret must not compete with the single active
            // table-cell TextField. The cell reports focus through this state.
            showCursor: widget.editable && _focusedTableCellIds.isEmpty,
            // Keep task checkboxes editable in Live Preview, but disable them
            // whenever this Quill surface is explicitly read-only.
            checkBoxReadOnly: !widget.editable,
            enableInteractiveSelection: true,
            enableSelectionToolbar: true,
            // WidgetSpan embed cells are not consistently hit-testable through
            // Quill's RenderEmbedProxy. Let table embeds resolve the pointer
            // from global coordinates before Quill moves its document caret.
            // Intercept the down event for a table cell before Quill's default
            // text-selection gesture begins. The down callback only claims the
            // hit; activation is deferred until tap-up so a long press opens
            // the table menu without briefly opening the keyboard.
            onTapDown: (details, _) => _dispatchTablePointerInteraction(
              details.globalPosition,
              longPress: false,
              activateCell: false,
              source: 'quill.onTapDown',
            ),
            onTapUp: (details, _) => _dispatchTablePointerInteraction(
              details.globalPosition,
              longPress: false,
              activateCell: true,
              source: 'quill.onTapUp',
            ),
            onSingleLongTapStart: (details, _) {
              final handled = _dispatchTablePointerInteraction(
                details.globalPosition,
                longPress: true,
                activateCell: false,
                source: 'quill.onSingleLongTapStart',
              );
              _tableLongPressHandled = handled;
              NoteTableDiagnostics.log(
                'editor.pointer.long_press_recognizer_result',
                details: {'handled': handled},
              );
              return handled;
            },
            onSingleLongTapMoveUpdate: (details, _) => _tableLongPressHandled,
            onSingleLongTapEnd: (details, _) {
              if (_tableLongPressHandled) {
                _tableLongPressHandled = false;
                NoteTableDiagnostics.log(
                  'editor.pointer.long_press_end',
                  details: {'handled': true},
                );
                return true;
              }
              NoteTableDiagnostics.log(
                'editor.pointer.long_press_end',
                details: {'handled': false},
              );
              return false;
            },
            requestKeyboardFocusOnCheckListChanged: false,
            padding: widget.padding,
            showCodeBlockLineNumbers: false,
            onLaunchUrl: widget.onLaunchUrl,
            // Keep Quill's Markdown-style block shortcuts for headings and lists.
            // These block attributes are represented by the NoteBlock codec.
            // ignore: experimental_member_use
            spaceShortcutEvents: standardSpaceShorcutEvents,
            // ignore: experimental_member_use
            characterShortcutEvents: standardCharactersShortcutEvents,
            enableAlwaysIndentOnTab: true,
            embedBuilders: [
              for (final builder in <EmbedBuilder>[
              NoteTableEmbedBuilder(
                onEditSource: _editTableCellSource,
                onCellFocusChanged: _handleTableCellFocusChanged,
                onRegisterPendingFlush: _registerTablePendingFlush,
                onRegisterPointerInteraction: _registerTablePointerInteraction,
                autoFocusBlockId: _pendingTableAutoFocusBlockId,
                onAutoFocusConsumed: _consumeTableAutoFocus,
                textDirection: widget.textDirection,
              ),
              NoteToggleEmbedBuilder(onDelete: widget.onDeleteBlock),
              NoteDividerEmbedBuilder(),
              NoteLinkEmbedBuilder(
                onOpen: widget.onOpenExternalLink,
                onEditSource: _editEmbedSource,
              ),
              NotePageLinkEmbedBuilder(
                onOpen: widget.onOpenPageLink,
                onEditSource: _editEmbedSource,
              ),
              NotePageEmbedBuilder(
                onOpen: widget.onOpenPageLink,
                onEditSource: _editEmbedSource,
              ),
              NoteCalloutEmbedBuilder(onEditSource: _editEmbedSource),
              NoteRichDocumentEmbedBuilder(
                blockType: 'math',
                onEditSource: _editEmbedSource,
              ),
              NoteRichDocumentEmbedBuilder(
                blockType: 'diagram',
                onEditSource: _editEmbedSource,
              ),
              NoteRichDocumentEmbedBuilder(
                blockType: 'chart',
                onEditSource: _editEmbedSource,
              ),
              NoteRichDocumentEmbedBuilder(
                blockType: 'properties',
                onEditSource: _editEmbedSource,
              ),
              NoteRichDocumentEmbedBuilder(
                blockType: 'tags',
                onEditSource: _editEmbedSource,
              ),
                          ])
                NoteSelectableEmbedBuilder(
                  builder,
                  isolatePaint: builder is NoteTableEmbedBuilder ||
                      builder is NoteCalloutEmbedBuilder ||
                      builder is NoteRichDocumentEmbedBuilder,
                ),
              NoteSelectableEmbedBuilder(
                NoteImageEmbedBuilder(
                  onDelete: widget.onDeleteBlock,
                  onOpen: widget.onOpenImage,
                  mediaResolver: widget.mediaResolver,
                ),
                showSelectionFrame: false,
                isolatePaint: true,
              ),
              NoteSelectableEmbedBuilder(
                NoteFileEmbedBuilder(
                  onDelete: widget.onDeleteBlock,
                  onOpen: widget.onOpenAttachment,
                  onOpenImage: widget.onOpenImage,
                  mediaResolver: widget.mediaResolver,
                ),
                showSelectionFrame: false,
                isolatePaint: true,
              ),
            ],
            unknownEmbedBuilder: NoteUnknownEmbedBuilder(
              onDelete: widget.onDeleteBlock,
              onEditSource: _editEmbedSource,
            ),
          ),
        ),
      ),
    ),
    );
  }

  void _recordEditorPointerDown(PointerDownEvent event) {
    if (_pointerDownTimers.length >= 16) {
      _pointerDownTimers.clear();
    }
    _pointerDownTimers[event.pointer] = Stopwatch()..start();
    NoteLogService.instance.log(
      level: 'debug',
      scope: 'editor_pointer',
      event: 'editor_pointer_down',
      message: 'A pointer press entered the unified editor surface.',
      metadata: {
        'pointer_kind': event.kind.name,
        'source': 'document_surface',
        'enabled': widget.editable,
        'selection_base': _controller.selection.baseOffset,
        'selection_extent': _controller.selection.extentOffset,
        'document_length': _controller.document.length,
      },
    );
  }

  void _recordEditorPointerUp(PointerUpEvent event) {
    final pointerWatch = _pointerDownTimers.remove(event.pointer);
    pointerWatch?.stop();
    final durationMs = pointerWatch?.elapsedMilliseconds;
    NoteLogService.instance.log(
      level: 'debug',
      scope: 'editor_pointer',
      event: 'editor_pointer_up',
      message: 'A pointer press ended on the unified editor surface.',
      durationMs: durationMs,
      metadata: {
        'pointer_kind': event.kind.name,
        'source': 'document_surface',
        'selection_base': _controller.selection.baseOffset,
        'selection_extent': _controller.selection.extentOffset,
        'document_length': _controller.document.length,
      },
    );
  }

  void _recordEditorPointerCancel(PointerCancelEvent event) {
    _pointerDownTimers.remove(event.pointer);
    NoteLogService.instance.log(
      level: 'debug',
      scope: 'editor_pointer',
      event: 'editor_pointer_cancelled',
      message: 'A pointer sequence was cancelled on the editor surface.',
      metadata: {'pointer_kind': event.kind.name},
    );
  }
}

DefaultStyles _buildHeadingStyles(BuildContext context) {
  final base = DefaultStyles.getInstance(context);
  // Preserve Quill's six distinct heading font sizes (34/30/24/20/18/16)
  // instead of rebuilding each heading from the same body style. Only adjust
  // weight/line-height so Arabic and Latin headings share the same scale.
  // Keep the hierarchy identical to Reading View.
  DefaultTextBlockStyle styleFor(
    DefaultTextBlockStyle? fallback,
    double fontSize,
  ) {
    final inherited = fallback ?? base.paragraph!;
    return inherited.copyWith(
      style: inherited.style.copyWith(
        fontSize: fontSize,
        fontWeight: FontWeight.w700,
        height: NoteDocumentPresentation.headingLineHeight,
      ),
    );
  }

  final paragraph = base.paragraph!.copyWith(
    style: base.paragraph!.style.copyWith(
      height: NoteDocumentPresentation.bodyLineHeight,
    ),
  );

  return base.merge(DefaultStyles(
    paragraph: paragraph,
    h1: styleFor(base.h1, NoteDocumentPresentation.headingFontSize(1)),
    h2: styleFor(base.h2, NoteDocumentPresentation.headingFontSize(2)),
    h3: styleFor(base.h3, NoteDocumentPresentation.headingFontSize(3)),
    h4: styleFor(base.h4, NoteDocumentPresentation.headingFontSize(4)),
    h5: styleFor(base.h5, NoteDocumentPresentation.headingFontSize(5)),
    h6: styleFor(base.h6, NoteDocumentPresentation.headingFontSize(6)),
  ));
}

/// Renders single-dollar inline LaTeX without changing the saved Quill text.
/// Code and inline-code leaves are deliberately excluded.
InlineSpan _buildInlineMathSpan(
  BuildContext context,
  Node node,
  int nodeOffset,
  String text,
  TextStyle? style,
  GestureRecognizer? recognizer,
) {
  final attributes = node.style.attributes;
  if (attributes.containsKey(Attribute.inlineCode.key) ||
      attributes.containsKey(Attribute.codeBlock.key)) {
    return defaultSpanBuilder(context, node, nodeOffset, text, style, recognizer);
  }

  final children = <InlineSpan>[];
  var plainStart = 0;
  var index = 0;
  bool isEscaped(int offset) {
    var slashes = 0;
    for (var cursor = offset - 1; cursor >= 0 && text.codeUnitAt(cursor) == 0x5C; cursor--) {
      slashes++;
    }
    return slashes.isOdd;
  }

  while (index < text.length) {
    if (text.codeUnitAt(index) != 0x24 || isEscaped(index) ||
        (index > 0 && text.codeUnitAt(index - 1) == 0x24) ||
        (index + 1 < text.length && text.codeUnitAt(index + 1) == 0x24)) {
      index++;
      continue;
    }
    var close = index + 1;
    while (close < text.length &&
        (text.codeUnitAt(close) != 0x24 || isEscaped(close)) &&
        text.codeUnitAt(close) != 0x0A) {
      close++;
    }
    if (close >= text.length || text.codeUnitAt(close) != 0x24 || close == index + 1 ||
        (close + 1 < text.length && text.codeUnitAt(close + 1) == 0x24)) {
      index++;
      continue;
    }
    if (index > plainStart) {
      children.add(defaultSpanBuilder(
        context, node, nodeOffset + plainStart,
        text.substring(plainStart, index), style, recognizer,
      ));
    }
    final latex = text.substring(index + 1, close);
    try {
      children.add(WidgetSpan(
        alignment: PlaceholderAlignment.middle,
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Math.tex(
            latex,
            mathStyle: MathStyle.text,
            textStyle: style ?? Theme.of(context).textTheme.bodyMedium,
            onErrorFallback: (_) => Text('\$$latex\$', style: style),
          ),
        ),
      ));
    } catch (_) {
      children.add(defaultSpanBuilder(
        context, node, nodeOffset + index,
        text.substring(index, close + 1), style, recognizer,
      ));
    }
    index = close + 1;
    plainStart = index;
  }

  if (plainStart == 0) {
    return defaultSpanBuilder(context, node, nodeOffset, text, style, recognizer);
  }
  if (plainStart < text.length) {
    children.add(defaultSpanBuilder(
      context, node, nodeOffset + plainStart,
      text.substring(plainStart), style, recognizer,
    ));
  }
  return TextSpan(children: children, style: style);
}

class _NoteBlockRange {
  const _NoteBlockRange(this.start, this.end);

  final int start;
  final int end;
}

class _IncrementalBlockEdit {
  const _IncrementalBlockEdit({
    required this.blockIndex,
    required this.blockId,
    required this.previousRange,
    required this.previousRanges,
    required this.changeOperations,
  });

  final int blockIndex;
  final String blockId;
  final _NoteBlockRange previousRange;
  final Map<String, _NoteBlockRange> previousRanges;
  final List<dynamic> changeOperations;
}


class _ActiveEmbedSourceProjection {
  _ActiveEmbedSourceProjection({
    required this.block,
    required this.start,
    required this.end,
    required this.traceId,
    required this.historyBaseUndo,
    required this.historyBaseRedo,
  })  : blockStatesByUndoDepth = {
          historyBaseUndo.length: block,
        },
        maxUndoDepth = historyBaseUndo.length;

  final NoteBlock block;
  int start;
  int end;
  final int traceId;
  final List<Delta> historyBaseUndo;
  final List<Delta> historyBaseRedo;
  final Map<int, NoteBlock> blockStatesByUndoDepth;
  int maxUndoDepth;

  _ActiveEmbedSourceProjection mappedThrough(List<dynamic> operations) {
    start = _mapLivePreviewOffset(start, operations, forward: false);
    end = _mapLivePreviewOffset(end, operations, forward: true);
    return this;
  }
}

class _LivePreviewRevealState {
  const _LivePreviewRevealState({
    required this.blockId,
    required this.blockType,
    required this.blockLevel,
    required this.blockChecked,
    required this.blockIndent,
    required this.lineStart,
    required this.originalTextLength,
    required this.blockPrefix,
    required this.blockSuffix,
    required this.blockSuffixStart,
    required this.inlineOpen,
    required this.inlineClose,
    required this.inlineOpenStart,
    required this.contentStart,
    required this.contentEnd,
    required this.inlineCloseStart,
    required this.prefixMarkerId,
    required this.suffixMarkerId,
    required this.suffixOriginalLineAttributes,
  });

  final String blockId;
  final String blockType;
  final int blockLevel;
  final bool blockChecked;
  final int blockIndent;
  final int lineStart;
  final int originalTextLength;
  final String blockPrefix;
  final String blockSuffix;
  final int blockSuffixStart;
  final String inlineOpen;
  final String inlineClose;
  final int inlineOpenStart;
  final int contentStart;
  final int contentEnd;
  final int inlineCloseStart;
  final String? prefixMarkerId;
  final String? suffixMarkerId;
  final Map<String, dynamic> suffixOriginalLineAttributes;

  bool containsCaret(int offset) {
    if (inlineOpen.isNotEmpty) {
      return offset >= contentStart - 1 && offset <= inlineCloseStart + inlineClose.length;
    }
    return offset >= lineStart && offset <= lineStart + blockPrefix.length + originalTextLength;
  }

  _LivePreviewRevealState mappedThrough(List<dynamic> operations) {
    int map(int offset, {required bool forward}) =>
        _mapLivePreviewOffset(offset, operations, forward: forward);
    return _LivePreviewRevealState(
      blockId: blockId,
      blockType: blockType,
      blockLevel: blockLevel,
      blockChecked: blockChecked,
      blockIndent: blockIndent,
      lineStart: map(lineStart, forward: false),
      originalTextLength: originalTextLength,
      blockPrefix: blockPrefix,
      blockSuffix: blockSuffix,
      blockSuffixStart: blockSuffixStart < 0 ? -1 : map(blockSuffixStart, forward: true),
      inlineOpen: inlineOpen,
      inlineClose: inlineClose,
      inlineOpenStart: inlineOpenStart < 0 ? -1 : map(inlineOpenStart, forward: true),
      contentStart: contentStart < 0 ? -1 : map(contentStart, forward: false),
      contentEnd: contentEnd < 0 ? -1 : map(contentEnd, forward: true),
      inlineCloseStart: inlineCloseStart < 0 ? -1 : map(inlineCloseStart, forward: true),
      prefixMarkerId: prefixMarkerId,
      suffixMarkerId: suffixMarkerId,
      suffixOriginalLineAttributes: suffixOriginalLineAttributes,
    );
  }
}

int _mapLivePreviewOffset(
  int offset,
  List<dynamic> operations, {
  required bool forward,
}) {
  var oldOffset = 0;
  var newOffset = 0;
  for (final raw in operations) {
    if (raw is! Map) continue;
    final operation = raw.map((key, value) => MapEntry(key.toString(), value));
    if (operation['retain'] is num) {
      final length = (operation['retain'] as num).toInt();
      if (offset < oldOffset + length) {
        return newOffset + (offset - oldOffset);
      }
      oldOffset += length;
      newOffset += length;
    } else if (operation['delete'] is num) {
      final length = (operation['delete'] as num).toInt();
      if (offset < oldOffset + length) return newOffset;
      oldOffset += length;
    } else if (operation.containsKey('insert')) {
      final insert = operation['insert'];
      final length = insert is String ? insert.length : 1;
      if (offset > oldOffset || (offset == oldOffset && forward)) {
        newOffset += length;
      }
    }
  }
  return (newOffset + (offset - oldOffset)).clamp(0, 1 << 30).toInt();
}

int _asInt(Object? value) =>
    value is int ? value : int.tryParse(value?.toString() ?? '') ?? 0;

