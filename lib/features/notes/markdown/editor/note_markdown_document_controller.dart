import 'package:characters/characters.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../note_markdown_ast.dart';
import '../note_markdown_engine.dart';
import 'note_markdown_decorations.dart';
import 'note_markdown_position_map.dart';

enum NoteMarkdownParseStatus { current, currentWithDiagnostics }

enum NoteEditOrigin {
  typing,
  deletion,
  paste,
  formatting,
  table,
  interactive,
  history,
  import,
  programmatic,
}

class NoteEditTransaction {
  const NoteEditTransaction({
    required this.from,
    required this.to,
    required this.insert,
    this.selectionAfter,
    this.composingRangeAfter = TextRange.empty,
    this.origin = NoteEditOrigin.programmatic,
    required this.expectedRevision,
    this.invalidatedRanges = const [],
    this.addToHistory = true,
    this.label = '',
  }) : assert(from >= 0),
       assert(to >= from);

  /// UTF-16 offsets in the source before this transaction.
  final int from;
  final int to;
  final String insert;

  /// Selection offsets in the source after the transaction.
  final TextSelection? selectionAfter;
  final TextRange composingRangeAfter;
  final NoteEditOrigin origin;

  /// Explicit post-edit source ranges requiring analysis and rendering.
  /// Empty means the controller invalidates the full document in Phase 1.
  final List<NoteMarkdownSourceRange> invalidatedRanges;
  final int expectedRevision;
  final bool addToHistory;
  final String label;

  int get replacedLength => to - from;
  int get insertedLength => insert.length;
  int get delta => insertedLength - replacedLength;
}

class NoteMarkdownDocumentState {
  NoteMarkdownDocumentState({
    required this.document,
    required this.revision,
    required this.selection,
    required this.composingRange,
    required this.decorations,
    required this.positionMap,
    required List<NoteMarkdownSourceRange> invalidatedRanges,
    required this.parseStatus,
    required this.isDirty,
    required this.undoDepth,
    required this.redoDepth,
    this.lastTransaction,
  }) : invalidatedRanges = List<NoteMarkdownSourceRange>.unmodifiable(
         invalidatedRanges,
       );

  final NoteMarkdownDocument document;
  final int revision;
  final TextSelection selection;
  final TextRange composingRange;
  final NoteMarkdownDecorations decorations;
  final NoteMarkdownPositionMap positionMap;
  final List<NoteMarkdownSourceRange> invalidatedRanges;
  final NoteMarkdownParseStatus parseStatus;
  final bool isDirty;
  final int undoDepth;
  final int redoDepth;
  final NoteEditTransaction? lastTransaction;

  bool get canUndo => undoDepth > 0;
  bool get canRedo => redoDepth > 0;
  bool get isParseValid => !document.hasErrors;
  String get source => document.source;

  NoteMarkdownDocumentState copyWith({
    TextSelection? selection,
    TextRange? composingRange,
    List<NoteMarkdownSourceRange>? invalidatedRanges,
    bool? isDirty,
    int? undoDepth,
    int? redoDepth,
    NoteEditTransaction? lastTransaction,
    bool clearLastTransaction = false,
  }) {
    return NoteMarkdownDocumentState(
      document: document,
      revision: revision,
      selection: selection ?? this.selection,
      composingRange: composingRange ?? this.composingRange,
      decorations: decorations,
      positionMap: positionMap,
      invalidatedRanges: invalidatedRanges ?? this.invalidatedRanges,
      parseStatus: parseStatus,
      isDirty: isDirty ?? this.isDirty,
      undoDepth: undoDepth ?? this.undoDepth,
      redoDepth: redoDepth ?? this.redoDepth,
      lastTransaction: clearLastTransaction
          ? null
          : (lastTransaction ?? this.lastTransaction),
    );
  }
}

class _DocumentHistoryEntry {
  const _DocumentHistoryEntry({
    required this.source,
    required this.selection,
    required this.composingRange,
  });

  final String source;
  final TextSelection selection;
  final TextRange composingRange;
}

class NoteMarkdownDocumentCheckpoint {
  NoteMarkdownDocumentCheckpoint._({
    required this.owner,
    required this.source,
    required this.selection,
    required this.composingRange,
    required List<_DocumentHistoryEntry> undoStack,
    required List<_DocumentHistoryEntry> redoStack,
  }) : _undoStack = List.unmodifiable(undoStack),
       _redoStack = List.unmodifiable(redoStack);

  final NoteMarkdownDocumentController owner;
  final String source;
  final TextSelection selection;
  final TextRange composingRange;
  final List<_DocumentHistoryEntry> _undoStack;
  final List<_DocumentHistoryEntry> _redoStack;
}


/// Content-free timings for one synchronous source-edit transaction.
/// Values are diagnostic observations, not performance budgets.
class NoteMarkdownEditDiagnostics {
  int graphemeDiffMicros = 0;
  int validationAndNormalizationMicros = 0;
  int sourceMutationMicros = 0;
  int parseMicros = 0;
  int decorationsMicros = 0;
  int positionMapMicros = 0;
  int stateAssemblyMicros = 0;
  int totalTransactionMicros = 0;
  final NoteMarkdownParseMetrics parse = NoteMarkdownParseMetrics();

  Map<String, Object?> toJson() => <String, Object?>{
    'grapheme_diff_us': graphemeDiffMicros,
    'validation_and_normalization_us': validationAndNormalizationMicros,
    'source_mutation_us': sourceMutationMicros,
    'parse_pipeline_us': parseMicros,
    'parse_path': parse.path,
    'parse_fallback_reason': parse.fallbackReason,
    'parse_indexing_us': parse.indexingMicros,
    'parse_planning_us': parse.planningMicros,
    'semantic_parser_us': parse.semanticParserMicros,
    'source_span_parser_us': parse.sourceSpanParserMicros,
    'semantic_parser_input_utf16_units': parse.semanticParserInputUtf16Units,
    'source_span_parser_input_utf16_units':
        parse.sourceSpanParserInputUtf16Units,
    'semantic_parser_invocations': parse.semanticParserInvocations,
    'source_span_parser_invocations': parse.sourceSpanParserInvocations,
    'parse_derived_and_reconciliation_us': parse.derivedAndReconciliationMicros,
    'reused_ast_nodes': parse.reusedNodeCount,
    'rebuilt_ast_nodes': parse.rebuiltNodeCount,
    'decorations_us': decorationsMicros,
    'position_map_us': positionMapMicros,
    'state_assembly_us': stateAssemblyMicros,
    'total_transaction_us': totalTransactionMicros,
  };
}

/// The single source-centric editing state for a Markdown document.
///
/// Parsing is intentionally full and synchronous in Phase 1. Phase 2 may
/// replace that strategy, but must preserve the same state and transaction
/// contracts and prove equivalence against the full parser.
class NoteMarkdownDocumentController extends ChangeNotifier {
  NoteMarkdownDocumentController({
    required String source,
    TextSelection? selection,
    TextRange composingRange = TextRange.empty,
    NoteMarkdownEngine engine = const NoteMarkdownEngine(),
    this.historyLimit = 100,
  }) : _engine = engine,
       _savedSource = source {
    if (historyLimit < 1) {
      throw ArgumentError.value(historyLimit, 'historyLimit');
    }
    _state = _buildState(
      source: source,
      revision: 0,
      selection: selection ?? TextSelection.collapsed(offset: source.length),
      composingRange: composingRange,
      invalidatedRanges: const [],
      isDirty: false,
    );
  }

  final NoteMarkdownEngine _engine;
  final int historyLimit;
  final List<_DocumentHistoryEntry> _undoStack = [];
  final List<_DocumentHistoryEntry> _redoStack = [];
  _DocumentHistoryEntry? _compositionBaseline;
  late NoteMarkdownDocumentState _state;
  String _savedSource;
  Map<String, Object?> _lastEditDiagnostics = const <String, Object?>{};

  /// Last content-free edit breakdown for an opt-in performance capture.
  Map<String, Object?> get lastEditDiagnostics => _lastEditDiagnostics;

  NoteMarkdownDocumentState get state => _state;
  bool get canUndo => _state.canUndo;
  bool get canRedo => _state.canRedo;
  int get undoDepth => _state.undoDepth;
  int get redoDepth => _state.redoDepth;

  /// Applies a source edit and rebuilds all derived Phase 1 state atomically.
  NoteMarkdownDocumentState apply(NoteEditTransaction transaction) {
    _finishComposition();
    return _apply(
      transaction,
      recordHistory: transaction.addToHistory,
      clearRedo: true,
    );
  }

  /// Converts a complete Flutter editing value into one minimal source edit.
  /// The diff is performed on grapheme clusters so it cannot split a surrogate
  /// pair, combining sequence, or joined emoji sequence.
  NoteMarkdownDocumentState applyTextEditingValue(
    TextEditingValue value, {
    NoteEditOrigin origin = NoteEditOrigin.typing,
    String label = '',
  }) {
    final current = _state.source;
    final isComposing = _hasComposition(value.composing);
    if (isComposing) _compositionBaseline ??= _snapshot();
    if (value.text == current) {
      updateSelection(value.selection, composingRange: value.composing);
      return _state;
    }

    final diffWatch = Stopwatch()..start();
    final diagnostics = NoteMarkdownEditDiagnostics();
    final oldClusters = current.characters.toList(growable: false);
    final newClusters = value.text.characters.toList(growable: false);
    var prefixCount = 0;
    while (prefixCount < oldClusters.length &&
        prefixCount < newClusters.length &&
        oldClusters[prefixCount] == newClusters[prefixCount]) {
      prefixCount++;
    }

    var suffixCount = 0;
    while (suffixCount < oldClusters.length - prefixCount &&
        suffixCount < newClusters.length - prefixCount &&
        oldClusters[oldClusters.length - suffixCount - 1] ==
            newClusters[newClusters.length - suffixCount - 1]) {
      suffixCount++;
    }

    final from = _clusterOffset(oldClusters, prefixCount);
    final oldTo = _clusterOffset(oldClusters, oldClusters.length - suffixCount);
    final newFrom = _clusterOffset(newClusters, prefixCount);
    final newTo = _clusterOffset(newClusters, newClusters.length - suffixCount);
    final inserted = value.text.substring(newFrom, newTo);
    diffWatch.stop();
    diagnostics.graphemeDiffMicros = diffWatch.elapsedMicroseconds;

    final transaction = NoteEditTransaction(
      from: from,
      to: oldTo,
      insert: inserted,
      selectionAfter: value.selection,
      composingRangeAfter: value.composing,
      origin: origin,
      expectedRevision: _state.revision,
      addToHistory: !isComposing && _compositionBaseline == null,
      label: label,
    );
    if (isComposing || _compositionBaseline != null) {
      final nextState = _apply(
        transaction,
        recordHistory: false,
        clearRedo: false,
        diagnostics: diagnostics,
      );
      if (!isComposing) _finishComposition();
      return nextState;
    }
    return _apply(
      transaction,
      recordHistory: transaction.addToHistory,
      clearRedo: true,
      diagnostics: diagnostics,
    );
  }

  /// Updates caret, selection, and IME composition without changing source or
  /// revision. Selection remains in source-space UTF-16 offsets.
  void updateSelection(
    TextSelection selection, {
    TextRange composingRange = TextRange.empty,
  }) {
    final hasComposition = _hasComposition(composingRange);
    if (hasComposition) _compositionBaseline ??= _snapshot();
    final normalizedSelection = _normalizeSelection(_state.source, selection);
    final normalizedComposing = _normalizeRange(_state.source, composingRange);
    if (normalizedSelection == _state.selection &&
        normalizedComposing == _state.composingRange) {
      return;
    }
    _state = _state.copyWith(
      selection: normalizedSelection,
      composingRange: normalizedComposing,
      invalidatedRanges: const [],
      clearLastTransaction: true,
    );
    notifyListeners();
    if (!hasComposition) _finishComposition();
  }

  /// Resets the model after loading or restoring a canonical saved document.
  /// This intentionally clears transient history and establishes a new save
  /// baseline; it never changes persistent storage itself.
  void reset(
    String source, {
    TextSelection? selection,
    TextRange composingRange = TextRange.empty,
    bool markAsSaved = true,
  }) {
    final previousState = _state;
    final nextSavedSource = markAsSaved ? source : _savedSource;
    final nextState = _buildState(
      source: source,
      revision: previousState.revision + 1,
      selection: selection ?? TextSelection.collapsed(offset: source.length),
      composingRange: composingRange,
      invalidatedRanges: [
        if (source.isNotEmpty) NoteMarkdownSourceRange(0, source.length),
      ],
      isDirty: source != nextSavedSource,
      undoDepth: 0,
      redoDepth: 0,
    );
    if (!identical(_state, previousState)) {
      throw StateError(
        'Markdown document changed while the replacement revision was being parsed; '
        'the stale reset result was discarded.',
      );
    }
    _undoStack.clear();
    _redoStack.clear();
    _compositionBaseline = null;
    _savedSource = nextSavedSource;
    _state = nextState;
    notifyListeners();
  }

  /// Captures source and history so a transient interactive edit can cancel
  /// without consuming or corrupting the user's existing undo/redo history.
  NoteMarkdownDocumentCheckpoint createCheckpoint() =>
      NoteMarkdownDocumentCheckpoint._(
        owner: this,
        source: _state.source,
        selection: _state.selection,
        composingRange: _state.composingRange,
        undoStack: _undoStack,
        redoStack: _redoStack,
      );

  /// Restores a checkpoint while keeping revisions monotonic.
  void rollbackToCheckpoint(NoteMarkdownDocumentCheckpoint checkpoint) {
    if (!identical(checkpoint.owner, this)) {
      throw ArgumentError.value(checkpoint, 'checkpoint');
    }
    final before = _state;
    if (before.source == checkpoint.source) {
      _undoStack
        ..clear()
        ..addAll(checkpoint._undoStack);
      _redoStack
        ..clear()
        ..addAll(checkpoint._redoStack);
      _compositionBaseline = null;
      _state = before.copyWith(
        selection: checkpoint.selection,
        composingRange: checkpoint.composingRange,
        invalidatedRanges: const [],
        undoDepth: checkpoint._undoStack.length,
        redoDepth: checkpoint._redoStack.length,
        clearLastTransaction: true,
      );
      notifyListeners();
      return;
    }
    final nextState = _buildState(
      source: checkpoint.source,
      revision: before.revision + 1,
      selection: checkpoint.selection,
      composingRange: checkpoint.composingRange,
      invalidatedRanges: [
        if (checkpoint.source.isNotEmpty)
          NoteMarkdownSourceRange(0, checkpoint.source.length),
      ],
      isDirty: checkpoint.source != _savedSource,
      undoDepth: checkpoint._undoStack.length,
      redoDepth: checkpoint._redoStack.length,
    );
    if (!identical(_state, before)) {
      throw StateError(
        'Markdown document changed while an interactive checkpoint was restored.',
      );
    }
    _undoStack
      ..clear()
      ..addAll(checkpoint._undoStack);
    _redoStack
      ..clear()
      ..addAll(checkpoint._redoStack);
    _compositionBaseline = null;
    _state = nextState;
    notifyListeners();
  }

  /// Marks the current source as persisted after the repository save succeeds.
  void markSaved() {
    _savedSource = _state.source;
    if (_state.isDirty) {
      _state = _state.copyWith(isDirty: false);
      notifyListeners();
    }
  }

  bool undo() {
    _finishComposition();
    if (_undoStack.isEmpty) return false;
    final previous = _undoStack.removeLast();
    _redoStack.add(_snapshot());
    _trim(_redoStack);
    try {
      _restore(previous, NoteEditOrigin.history, 'undo');
      return true;
    } catch (_) {
      _redoStack.removeLast();
      _undoStack.add(previous);
      rethrow;
    }
  }

  bool redo() {
    _finishComposition();
    if (_redoStack.isEmpty) return false;
    final next = _redoStack.removeLast();
    _undoStack.add(_snapshot());
    _trim(_undoStack);
    try {
      _restore(next, NoteEditOrigin.history, 'redo');
      return true;
    } catch (_) {
      _undoStack.removeLast();
      _redoStack.add(next);
      rethrow;
    }
  }

  void clearHistory() {
    _undoStack.clear();
    _redoStack.clear();
    _compositionBaseline = null;
    _state = _state.copyWith(undoDepth: 0, redoDepth: 0);
    notifyListeners();
  }

  static bool _hasComposition(TextRange range) =>
      range.isValid && !range.isCollapsed;

  void _finishComposition() {
    final baseline = _compositionBaseline;
    if (baseline == null) return;
    _compositionBaseline = null;
    if (baseline.source == _state.source) return;

    _undoStack.add(baseline);
    _trim(_undoStack);
    _redoStack.clear();
    _state = _state.copyWith(undoDepth: _undoStack.length, redoDepth: 0);
    notifyListeners();
  }

  NoteMarkdownDocumentState _apply(
    NoteEditTransaction transaction, {
    required bool recordHistory,
    required bool clearRedo,
    NoteMarkdownEditDiagnostics? diagnostics,
  }) {
    final transactionWatch = Stopwatch()..start();
    final editDiagnostics = diagnostics ?? NoteMarkdownEditDiagnostics();
    final validationWatch = Stopwatch()..start();
    final before = _state;
    if (transaction.expectedRevision != before.revision) {
      throw StateError(
        'Stale Markdown transaction: expected revision ' +
            transaction.expectedRevision.toString() +
            ', current revision ' +
            before.revision.toString() +
            '.',
      );
    }
    if (transaction.from < 0 ||
        transaction.to < 0 ||
        transaction.from > before.source.length ||
        transaction.to > before.source.length ||
        transaction.to < transaction.from) {
      throw RangeError(
        'Markdown transaction range is outside the current source.',
      );
    }

    validationWatch.stop();
    editDiagnostics.validationAndNormalizationMicros +=
        validationWatch.elapsedMicroseconds;
    final mutationWatch = Stopwatch()..start();
    final replaced = NoteMarkdownPositionMap.snapRangeToGraphemes(
      before.source,
      NoteMarkdownSourceRange(transaction.from, transaction.to),
    );
    final nextSource = before.source.replaceRange(
      replaced.start,
      replaced.end,
      transaction.insert,
    );

    mutationWatch.stop();
    editDiagnostics.sourceMutationMicros = mutationWatch.elapsedMicroseconds;
    final nextUndoDepth = recordHistory
        ? (_undoStack.length < historyLimit
              ? _undoStack.length + 1
              : historyLimit)
        : _undoStack.length;
    final nextRedoDepth = clearRedo ? 0 : _redoStack.length;

    final fallbackCursor = replaced.start + transaction.insert.length;
    final selection =
        transaction.selectionAfter ??
        TextSelection.collapsed(offset: fallbackCursor);
    final nextInvalidated = transaction.invalidatedRanges.isEmpty
        ? [
            if (nextSource.isNotEmpty)
              NoteMarkdownSourceRange(0, nextSource.length),
          ]
        : _normalizeInvalidatedRanges(
            transaction.invalidatedRanges,
            nextSource.length,
          );

    final nextState = _buildState(
      source: nextSource,
      revision: before.revision + 1,
      selection: selection,
      composingRange: transaction.composingRangeAfter,
      invalidatedRanges: nextInvalidated,
      isDirty: nextSource != _savedSource,
      undoDepth: nextUndoDepth,
      redoDepth: nextRedoDepth,
      lastTransaction: transaction,
      previousDocument: before.document,
      previousEditRange: NoteMarkdownSourceRange(replaced.start, replaced.end),
      insertedLength: transaction.insert.length,
      editDiagnostics: editDiagnostics,
    );
    if (!identical(_state, before)) {
      throw StateError(
        'Markdown document changed while revision '
        '${before.revision + 1} was being parsed; the stale parse result was discarded.',
      );
    }

    if (recordHistory) {
      _undoStack.add(_snapshot());
      _trim(_undoStack);
    }
    if (clearRedo) _redoStack.clear();
    _state = nextState;
    transactionWatch.stop();
    editDiagnostics.totalTransactionMicros =
        transactionWatch.elapsedMicroseconds;
    _lastEditDiagnostics = Map<String, Object?>.unmodifiable(
      editDiagnostics.toJson(),
    );
    notifyListeners();
    return _state;
  }

  void _restore(
    _DocumentHistoryEntry entry,
    NoteEditOrigin origin,
    String label,
  ) {
    final currentLength = _state.source.length;
    _apply(
      NoteEditTransaction(
        from: 0,
        to: currentLength,
        insert: entry.source,
        selectionAfter: entry.selection,
        composingRangeAfter: entry.composingRange,
        origin: origin,
        expectedRevision: _state.revision,
        addToHistory: false,
        label: label,
      ),
      recordHistory: false,
      clearRedo: false,
    );
  }

  _DocumentHistoryEntry _snapshot() {
    return _DocumentHistoryEntry(
      source: _state.source,
      selection: _state.selection,
      composingRange: _state.composingRange,
    );
  }

  NoteMarkdownDocumentState _buildState({
    required String source,
    required int revision,
    required TextSelection selection,
    required TextRange composingRange,
    required List<NoteMarkdownSourceRange> invalidatedRanges,
    required bool isDirty,
    int? undoDepth,
    int? redoDepth,
    NoteEditTransaction? lastTransaction,
    NoteMarkdownDocument? previousDocument,
    NoteMarkdownSourceRange? previousEditRange,
    int? insertedLength,
    NoteMarkdownEditDiagnostics? editDiagnostics,
  }) {
    final parseWatch = Stopwatch()..start();
    final document = _engine.parse(
      source,
      previousDocument: previousDocument,
      previousEditRange: previousEditRange,
      insertedLength: insertedLength,
      metrics: editDiagnostics?.parse,
    );
    parseWatch.stop();
    if (editDiagnostics != null) {
      editDiagnostics.parseMicros = parseWatch.elapsedMicroseconds;
    }
    if (document.source != source) {
      throw StateError(
        'Markdown parse result source does not match the requested document revision.',
      );
    }
    final decorationsWatch = Stopwatch()..start();
    final decorations = NoteMarkdownDecorations.fromDocument(document);
    decorationsWatch.stop();
    if (editDiagnostics != null) {
      editDiagnostics.decorationsMicros = decorationsWatch.elapsedMicroseconds;
    }
    final positionMapWatch = Stopwatch()..start();
    final positionMap = NoteMarkdownPositionMap.fromDocument(
      document,
      decorations,
    );
    positionMapWatch.stop();
    if (editDiagnostics != null) {
      editDiagnostics.positionMapMicros = positionMapWatch.elapsedMicroseconds;
    }
    if (editDiagnostics != null) {
      editDiagnostics.stateAssemblyMicros =
          editDiagnostics.parseMicros +
          editDiagnostics.decorationsMicros +
          editDiagnostics.positionMapMicros;
    }
    return NoteMarkdownDocumentState(
      document: document,
      revision: revision,
      selection: _normalizeSelection(source, selection),
      composingRange: _normalizeRange(source, composingRange),
      decorations: decorations,
      positionMap: positionMap,
      invalidatedRanges: invalidatedRanges,
      parseStatus: document.hasErrors
          ? NoteMarkdownParseStatus.currentWithDiagnostics
          : NoteMarkdownParseStatus.current,
      isDirty: isDirty,
      undoDepth: undoDepth ?? _undoStack.length,
      redoDepth: redoDepth ?? _redoStack.length,
      lastTransaction: lastTransaction,
    );
  }

  static List<NoteMarkdownSourceRange> _normalizeInvalidatedRanges(
    List<NoteMarkdownSourceRange> ranges,
    int sourceLength,
  ) {
    final normalized =
        ranges
            .map((range) {
              final start = range.start.clamp(0, sourceLength).toInt();
              final end = range.end.clamp(start, sourceLength).toInt();
              return NoteMarkdownSourceRange(start, end);
            })
            .where((range) => range.length > 0)
            .toList()
          ..sort((a, b) {
            final byStart = a.start.compareTo(b.start);
            return byStart != 0 ? byStart : a.end.compareTo(b.end);
          });

    final merged = <NoteMarkdownSourceRange>[];
    for (final range in normalized) {
      if (merged.isEmpty || range.start > merged.last.end) {
        merged.add(range);
      } else {
        final previous = merged.removeLast();
        merged.add(
          NoteMarkdownSourceRange(
            previous.start,
            range.end > previous.end ? range.end : previous.end,
          ),
        );
      }
    }
    return List<NoteMarkdownSourceRange>.unmodifiable(merged);
  }

  static TextSelection _normalizeSelection(
    String source,
    TextSelection selection,
  ) {
    if (!selection.isValid) {
      return TextSelection.collapsed(offset: source.length);
    }
    if (selection.isCollapsed) {
      final bias = selection.affinity == TextAffinity.upstream
          ? NoteMarkdownPositionBias.backward
          : NoteMarkdownPositionBias.forward;
      final offset = NoteMarkdownPositionMap.snapToGraphemeBoundary(
        source,
        selection.extentOffset,
        bias: bias,
      );
      return TextSelection.collapsed(
        offset: offset,
        affinity: selection.affinity,
      );
    }
    final forward = selection.baseOffset <= selection.extentOffset;
    final base = NoteMarkdownPositionMap.snapToGraphemeBoundary(
      source,
      selection.baseOffset,
      bias: forward
          ? NoteMarkdownPositionBias.backward
          : NoteMarkdownPositionBias.forward,
    );
    final extent = NoteMarkdownPositionMap.snapToGraphemeBoundary(
      source,
      selection.extentOffset,
      bias: forward
          ? NoteMarkdownPositionBias.forward
          : NoteMarkdownPositionBias.backward,
    );
    return TextSelection(
      baseOffset: base,
      extentOffset: extent,
      affinity: selection.affinity,
      isDirectional: selection.isDirectional,
    );
  }

  static TextRange _normalizeRange(String source, TextRange range) {
    if (!range.isValid) return TextRange.empty;
    final start = range.start.clamp(0, source.length).toInt();
    final end = range.end.clamp(start, source.length).toInt();
    final safe = NoteMarkdownPositionMap.snapRangeToGraphemes(
      source,
      NoteMarkdownSourceRange(start, end),
    );
    return TextRange(start: safe.start, end: safe.end);
  }

  static int _clusterOffset(List<String> clusters, int count) {
    var offset = 0;
    for (var index = 0; index < count; index++) {
      offset += clusters[index].length;
    }
    return offset;
  }

  void _trim(List<_DocumentHistoryEntry> stack) {
    if (stack.length > historyLimit) {
      stack.removeRange(0, stack.length - historyLimit);
    }
  }
}
