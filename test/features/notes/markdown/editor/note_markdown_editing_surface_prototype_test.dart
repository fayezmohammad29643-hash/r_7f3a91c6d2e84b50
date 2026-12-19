import 'package:characters/characters.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/markdown/note_markdown_ast.dart';
import 'package:observant/features/notes/markdown/editor/note_markdown_document_controller.dart';
import 'package:observant/features/notes/markdown/editor/note_markdown_position_map.dart';

/// Test-only spike for translating one display-projection edit into the
/// canonical source. It deliberately does not create a production editor.
NoteEditTransaction? projectedEditToTransaction({
  required NoteMarkdownDocumentController document,
  required NoteMarkdownPositionMap baselineMap,
  required String baselineDisplay,
  required TextEditingValue incoming,
}) {
  // A composing projection is transient. Do not commit it while the platform
  // IME may still replace or extend the composing text.
  if (incoming.composing.isValid || incoming.text == baselineDisplay) {
    return null;
  }

  final oldClusters = baselineDisplay.characters.toList(growable: false);
  final newClusters = incoming.text.characters.toList(growable: false);
  var prefix = 0;
  while (prefix < oldClusters.length &&
      prefix < newClusters.length &&
      oldClusters[prefix] == newClusters[prefix]) {
    prefix++;
  }

  var suffix = 0;
  while (suffix < oldClusters.length - prefix &&
      suffix < newClusters.length - prefix &&
      oldClusters[oldClusters.length - suffix - 1] ==
          newClusters[newClusters.length - suffix - 1]) {
    suffix++;
  }

  int clusterOffset(List<String> clusters, int count) {
    var offset = 0;
    for (var index = 0; index < count; index++) {
      offset += clusters[index].length;
    }
    return offset;
  }

  final displayFrom = clusterOffset(oldClusters, prefix);
  final displayTo = clusterOffset(oldClusters, oldClusters.length - suffix);
  final insertFrom = clusterOffset(newClusters, prefix);
  final insertTo = clusterOffset(newClusters, newClusters.length - suffix);
  final inserted = incoming.text.substring(insertFrom, insertTo);

  final sourceRange = displayFrom == displayTo
      ? NoteMarkdownSourceRange(
          baselineMap.displayToSource(
            displayFrom,
            bias: NoteMarkdownPositionBias.forward,
          ),
          baselineMap.displayToSource(
            displayFrom,
            bias: NoteMarkdownPositionBias.forward,
          ),
        )
      : (() {
          final mapped = baselineMap.displayRangeToSource(
            TextRange(start: displayFrom, end: displayTo),
            startBias: NoteMarkdownPositionBias.forward,
            endBias: NoteMarkdownPositionBias.backward,
          );
          return NoteMarkdownSourceRange(mapped.start, mapped.end);
        })();

  final sourceDelta = inserted.length - sourceRange.length;

  int mapIncomingOffset(int offset) {
    if (offset <= insertFrom) {
      return baselineMap.displayToSource(
        offset,
        bias: NoteMarkdownPositionBias.forward,
      );
    }
    if (offset == insertTo) {
      return sourceRange.start + inserted.length;
    }
    if (offset > insertTo) {
      final oldOffset = displayTo + offset - insertTo;
      return (baselineMap.displayToSource(
                oldOffset,
                bias: NoteMarkdownPositionBias.forward,
              ) +
              sourceDelta)
          .clamp(0, document.state.source.length + sourceDelta)
          .toInt();
    }
    return sourceRange.start + offset - insertFrom;
  }

  final selection = incoming.selection;
  final sourceSelection = selection.isValid
      ? TextSelection(
          baseOffset: mapIncomingOffset(selection.baseOffset),
          extentOffset: mapIncomingOffset(selection.extentOffset),
          affinity: selection.affinity,
          isDirectional: selection.isDirectional,
        )
      : TextSelection.collapsed(offset: sourceRange.start + inserted.length);

  return NoteEditTransaction(
    from: sourceRange.start,
    to: sourceRange.end,
    insert: inserted,
    selectionAfter: sourceSelection,
    origin: NoteEditOrigin.typing,
    expectedRevision: document.state.revision,
    label: 'phase-3-projection-prototype',
  );
}

void main() {
  group('unified editing surface architecture spike', () {
    test('projection edit preserves source delimiters around bold text', () {
      final document = NoteMarkdownDocumentController(source: 'A **bold** Z');
      final map = document.state.positionMap;

      expect(map.displayText, 'A bold Z');

      final incoming = TextEditingValue(
        text: 'A strong Z',
        selection: const TextSelection.collapsed(offset: 8),
      );
      final transaction = projectedEditToTransaction(
        document: document,
        baselineMap: map,
        baselineDisplay: map.displayText,
        incoming: incoming,
      );

      expect(transaction, isNotNull);
      document.apply(transaction!);

      expect(document.state.source, 'A **strong** Z');
      expect(
        document.state.selection,
        const TextSelection.collapsed(offset: 10),
      );
      expect(document.state.revision, 1);
    });

    test('projection mapping preserves nested inline syntax', () {
      const source = '**bold *and italic***';
      final document = NoteMarkdownDocumentController(source: source);
      final map = document.state.positionMap;

      expect(map.displayText, 'bold and italic');

      final incoming = TextEditingValue(
        text: 'bold and emphasized',
        selection: const TextSelection.collapsed(offset: 19),
      );
      final transaction = projectedEditToTransaction(
        document: document,
        baselineMap: map,
        baselineDisplay: map.displayText,
        incoming: incoming,
      );

      expect(transaction, isNotNull);
      document.apply(transaction!);

      expect(document.state.source, '**bold *and emphasized***');
    });

    test(
      'projection offsets remain source-safe for Arabic and joined emoji',
      () {
        const source = 'مرحبا **👩‍👩‍👧‍👦 café** نهاية';
        final document = NoteMarkdownDocumentController(source: source);
        final map = document.state.positionMap;
        final visible = map.displayText;

        expect(visible, 'مرحبا 👩‍👩‍👧‍👦 café نهاية');

        final emojiOffset = visible.indexOf('👩');
        final sourceOffset = map.displayToSource(
          emojiOffset,
          bias: NoteMarkdownPositionBias.forward,
        );
        expect(source.substring(sourceOffset), startsWith('👩‍👩‍👧‍👦'));

        final insideEmoji = sourceOffset + 1;
        expect(
          NoteMarkdownPositionMap.snapToGraphemeBoundary(
            source,
            insideEmoji,
            bias: NoteMarkdownPositionBias.backward,
          ),
          sourceOffset,
        );
      },
    );

    test('IME composing edits are deferred until composition commits', () {
      final document = NoteMarkdownDocumentController(source: 'A **bold** Z');
      final map = document.state.positionMap;
      final composingValue = TextEditingValue(
        text: 'A bXold Z',
        selection: const TextSelection.collapsed(offset: 4),
        composing: const TextRange(start: 3, end: 4),
      );

      final composingTransaction = projectedEditToTransaction(
        document: document,
        baselineMap: map,
        baselineDisplay: map.displayText,
        incoming: composingValue,
      );

      expect(composingTransaction, isNull);
      expect(document.state.source, 'A **bold** Z');
      expect(document.state.revision, 0);

      final committedValue = TextEditingValue(
        text: composingValue.text,
        selection: const TextSelection.collapsed(offset: 4),
      );
      final committedTransaction = projectedEditToTransaction(
        document: document,
        baselineMap: map,
        baselineDisplay: map.displayText,
        incoming: committedValue,
      );

      expect(committedTransaction, isNotNull);
      document.apply(committedTransaction!);
      expect(document.state.source, 'A **bXold** Z');
      expect(document.state.composingRange, TextRange.empty);
    });

    test('source-backed input retains canonical text and IME coordinates', () {
      const source = 'مرحبا **bold**';
      final sourceValue = TextEditingValue(
        text: source,
        selection: const TextSelection.collapsed(offset: 8),
        composing: const TextRange(start: 6, end: 10),
      );

      // Candidate A needs no offset transform at the Flutter input boundary.
      expect(sourceValue.text, source);
      expect(sourceValue.selection.extentOffset, 8);
      expect(sourceValue.composing, const TextRange(start: 6, end: 10));
    });
  });
}
