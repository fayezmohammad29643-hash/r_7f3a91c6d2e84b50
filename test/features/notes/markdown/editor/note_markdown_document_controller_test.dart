import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/markdown/editor/note_markdown_document_controller.dart';
import 'package:observant/features/notes/markdown/editor/note_markdown_position_map.dart';
import 'package:observant/features/notes/markdown/note_markdown_ast.dart';
import 'package:observant/features/notes/markdown/editor/note_markdown_decorations.dart';
import 'package:observant/features/notes/markdown/note_markdown_engine.dart';

void main() {
  group('NoteMarkdownPositionMap', () {
    test('hides and merges syntax ranges without mutating the source', () {
      const source = 'A **bold** and *italic*.';
      final map = NoteMarkdownPositionMap(
        source: source,
        hiddenRanges: [
          const NoteMarkdownSourceRange(2, 4),
          const NoteMarkdownSourceRange(2, 3),
          const NoteMarkdownSourceRange(8, 10),
          const NoteMarkdownSourceRange(15, 16),
          const NoteMarkdownSourceRange(22, 23),
        ],
      );

      expect(map.source, source);
      expect(map.displayText, 'A bold and italic.');
      expect(map.hiddenRanges, [
        const NoteMarkdownSourceRange(2, 4),
        const NoteMarkdownSourceRange(8, 10),
        const NoteMarkdownSourceRange(15, 16),
        const NoteMarkdownSourceRange(22, 23),
      ]);
    });

    test(
      'round-trips every visible UTF-16 offset with explicit boundary bias',
      () {
        const source = 'x **Bold** y';
        final map = NoteMarkdownPositionMap(
          source: source,
          hiddenRanges: const [
            NoteMarkdownSourceRange(2, 4),
            NoteMarkdownSourceRange(8, 10),
          ],
        );

        expect(map.displayText, 'x Bold y');
        for (var offset = 0; offset <= map.displayText.length; offset++) {
          final sourceOffset = map.displayToSource(
            offset,
            bias: NoteMarkdownPositionBias.forward,
          );
          expect(
            map.sourceToDisplay(
              sourceOffset,
              bias: NoteMarkdownPositionBias.forward,
            ),
            offset,
            reason: 'visible offset ' + offset.toString(),
          );
        }

        expect(
          map.displayToSource(2, bias: NoteMarkdownPositionBias.backward),
          2,
        );
        expect(
          map.displayToSource(2, bias: NoteMarkdownPositionBias.forward),
          4,
        );
      },
    );

    test(
      'snaps emoji, skin-tone, ZWJ and combining sequences as graphemes',
      () {
        const emoji = '👩🏽‍💻';
        const combining = 'e\u0301';
        const arabic = 'ب\u064e';
        const source = 'A' + emoji + combining + arabic + 'Z';

        final emojiStart = source.indexOf(emoji);
        final emojiInside = emojiStart + 1;
        final emojiEnd = emojiStart + emoji.length;
        expect(
          NoteMarkdownPositionMap.snapToGraphemeBoundary(
            source,
            emojiInside,
            bias: NoteMarkdownPositionBias.backward,
          ),
          emojiStart,
        );
        expect(
          NoteMarkdownPositionMap.snapToGraphemeBoundary(
            source,
            emojiInside,
            bias: NoteMarkdownPositionBias.forward,
          ),
          emojiEnd,
        );

        final combiningStart = source.indexOf(combining);
        expect(
          NoteMarkdownPositionMap.snapToGraphemeBoundary(
            source,
            combiningStart + 1,
            bias: NoteMarkdownPositionBias.backward,
          ),
          combiningStart,
        );
        expect(
          NoteMarkdownPositionMap.snapToGraphemeBoundary(
            source,
            combiningStart + 1,
            bias: NoteMarkdownPositionBias.forward,
          ),
          combiningStart + combining.length,
        );

        final arabicStart = source.indexOf(arabic);
        expect(
          NoteMarkdownPositionMap.snapToGraphemeBoundary(
            source,
            arabicStart + 1,
            bias: NoteMarkdownPositionBias.backward,
          ),
          arabicStart,
        );
        expect(
          NoteMarkdownPositionMap.snapToGraphemeBoundary(
            source,
            arabicStart + 1,
            bias: NoteMarkdownPositionBias.forward,
          ),
          arabicStart + arabic.length,
        );
      },
    );

    test(
      'normalizes nested, overlapping, adjacent and clipped hidden ranges',
      () {
        const source = '0123456789';
        final map = NoteMarkdownPositionMap(
          source: source,
          hiddenRanges: const [
            NoteMarkdownSourceRange(3, 5),
            NoteMarkdownSourceRange(2, 7),
            NoteMarkdownSourceRange(6, 9),
            NoteMarkdownSourceRange(9, 14),
          ],
        );

        expect(map.hiddenRanges, [const NoteMarkdownSourceRange(2, 10)]);
        expect(map.displayText, '01');
        expect(map.sourceToDisplay(-10), 0);
        expect(map.sourceToDisplay(100), map.displayText.length);
        expect(map.displayToSource(-10), 0);
        expect(map.displayToSource(100), source.length);
      },
    );

    test('round-trips reverse selections across hidden syntax boundaries', () {
      const source = 'مرحبا **README.md** نهاية';
      final opening = source.indexOf('**');
      final closing = source.lastIndexOf('**');
      final map = NoteMarkdownPositionMap(
        source: source,
        hiddenRanges: [
          NoteMarkdownSourceRange(opening, opening + 2),
          NoteMarkdownSourceRange(closing, closing + 2),
        ],
      );
      final original = TextSelection(
        baseOffset: closing,
        extentOffset: opening + 2,
        affinity: TextAffinity.upstream,
        isDirectional: true,
      );

      final visible = map.sourceSelectionToDisplay(original);
      expect(visible.baseOffset, greaterThan(visible.extentOffset));
      expect(visible.isDirectional, isTrue);
      final restored = map.displaySelectionToSource(visible);

      expect(restored.baseOffset, original.baseOffset);
      expect(restored.extentOffset, original.extentOffset);
      expect(restored.affinity, original.affinity);
      expect(restored.isDirectional, original.isDirectional);
    });

    test('maps mixed RTL and LTR text around hidden syntax markers', () {
      const source = 'مرحبا **README.md** نهاية';
      final opening = source.indexOf('**');
      final closing = source.lastIndexOf('**');
      final wordStart = opening + 2;
      final wordEnd = closing;
      final map = NoteMarkdownPositionMap(
        source: source,
        hiddenRanges: [
          NoteMarkdownSourceRange(opening, wordStart),
          NoteMarkdownSourceRange(closing, closing + 2),
        ],
      );
      final displayWordStart = map.displayText.indexOf('README.md');
      final displayWordEnd = displayWordStart + 'README.md'.length;

      expect(map.displayText, 'مرحبا README.md نهاية');
      expect(map.sourceToDisplay(wordStart), displayWordStart);
      expect(map.sourceToDisplay(wordEnd), displayWordEnd);
      expect(
        map.displayToSource(
          displayWordStart,
          bias: NoteMarkdownPositionBias.forward,
        ),
        wordStart,
      );
      expect(
        map.displayToSource(
          displayWordEnd,
          bias: NoteMarkdownPositionBias.backward,
        ),
        wordEnd,
      );
      expect(
        map.displayToSource(
          displayWordEnd,
          bias: NoteMarkdownPositionBias.forward,
        ),
        closing + 2,
      );
    });

    test('maps collapsed carets and composing ranges at block boundaries', () {
      const source = '**Title**';
      final map = NoteMarkdownPositionMap(
        source: source,
        hiddenRanges: const [
          NoteMarkdownSourceRange(0, 2),
          NoteMarkdownSourceRange(7, 9),
        ],
      );

      final displayStart = const TextSelection.collapsed(offset: 0);
      final displayEnd = const TextSelection.collapsed(offset: 5);
      expect(map.displaySelectionToSource(displayStart).extentOffset, 2);
      expect(
        map.displaySelectionToSource(displayEnd).extentOffset,
        source.length,
      );

      final composing = map.displayRangeToSource(
        const TextRange(start: 0, end: 5),
      );
      expect(composing, const TextRange(start: 0, end: 9));
      expect(
        map.sourceRangeToDisplay(composing),
        const TextRange(start: 0, end: 5),
      );
    });

    test('maps selections while preserving direction and affinity', () {
      const source = 'A **bold** مرحبا';
      final map = NoteMarkdownPositionMap(
        source: source,
        hiddenRanges: const [
          NoteMarkdownSourceRange(2, 4),
          NoteMarkdownSourceRange(8, 10),
        ],
      );
      final original = TextSelection(
        baseOffset: 4,
        extentOffset: 8,
        affinity: TextAffinity.upstream,
        isDirectional: true,
      );

      final visible = map.sourceSelectionToDisplay(original);
      expect(visible.isDirectional, isTrue);
      expect(visible.affinity, TextAffinity.upstream);
      final restored = map.displaySelectionToSource(visible);
      expect(restored.isDirectional, isTrue);
      expect(restored.affinity, TextAffinity.upstream);
      expect(restored.baseOffset, greaterThanOrEqualTo(original.baseOffset));
      expect(restored.extentOffset, lessThanOrEqualTo(original.extentOffset));
    });
  });

  group('NoteMarkdownDocumentController', () {
    test('exposes content-free per-stage edit diagnostics', () {
      final controller = NoteMarkdownDocumentController(source: 'alpha beta');
      addTearDown(controller.dispose);

      controller.applyTextEditingValue(
        const TextEditingValue(
          text: 'alpha beta!',
          selection: TextSelection.collapsed(offset: 11),
        ),
      );

      final metrics = controller.lastEditDiagnostics;
      expect(metrics['grapheme_diff_us'], isA<int>());
      expect(metrics['validation_and_normalization_us'], isA<int>());
      expect(metrics['source_mutation_us'], isA<int>());
      expect(metrics['parse_pipeline_us'], isA<int>());
      expect(metrics['parse_path'], anyOf('partial', 'full'));
      expect(metrics['semantic_parser_invocations'], greaterThan(0));
      expect(metrics['source_span_parser_invocations'], greaterThan(0));
      expect(metrics['decorations_us'], isA<int>());
      expect(metrics['position_map_us'], isA<int>());
      expect(metrics['total_transaction_us'], greaterThan(0));
      expect(metrics.containsKey('note_content'), isFalse);
      expect(metrics.containsKey('source'), isFalse);
    });
    test(
      'applies one source transaction and restores it through undo/redo',
      () {
        final controller = NoteMarkdownDocumentController(
          source: 'First paragraph.\n\nSecond paragraph.',
        );
        addTearDown(controller.dispose);
        final revision = controller.state.revision;

        controller.apply(
          NoteEditTransaction(
            from: 0,
            to: 'First'.length,
            insert: 'Updated',
            selectionAfter: const TextSelection.collapsed(offset: 7),
            origin: NoteEditOrigin.formatting,
            expectedRevision: revision,
            label: 'replace leading word',
          ),
        );

        expect(
          controller.state.source,
          'Updated paragraph.\n\nSecond paragraph.',
        );
        expect(controller.state.revision, revision + 1);
        expect(
          controller.state.lastTransaction?.origin,
          NoteEditOrigin.formatting,
        );
        expect(controller.state.invalidatedRanges, isNotEmpty);
        expect(controller.state.isDirty, isTrue);

        expect(controller.undo(), isTrue);
        expect(
          controller.state.source,
          'First paragraph.\n\nSecond paragraph.',
        );
        expect(controller.canRedo, isTrue);

        expect(controller.redo(), isTrue);
        expect(
          controller.state.source,
          'Updated paragraph.\n\nSecond paragraph.',
        );
      },
    );

    test('undo and redo restore selection, composition, and derived Markdown state', () {
      const source = 'A **bold** and *italic* text.';
      final initialSelection = TextSelection(
        baseOffset: 2,
        extentOffset: 8,
        affinity: TextAffinity.upstream,
        isDirectional: true,
      );
      const initialComposing = TextRange(start: 2, end: 8);
      final controller = NoteMarkdownDocumentController(
        source: source,
        selection: initialSelection,
        composingRange: initialComposing,
      );
      addTearDown(controller.dispose);

      const edited = 'A **brighter** and *italic* text.';
      final editedSelection = TextSelection.collapsed(
        offset: edited.indexOf('brighter') + 'brighter'.length,
      );
      controller.applyTextEditingValue(
        TextEditingValue(
          text: edited,
          selection: editedSelection,
          composing: TextRange.empty,
        ),
      );

      final editedDocument = controller.state.document;
      final editedDecorations = controller.state.decorations;
      expect(controller.state.source, edited);
      expect(controller.state.document.source, edited);

      expect(controller.undo(), isTrue);
      expect(controller.state.source, source);
      expect(controller.state.document.source, source);
      expect(controller.state.selection, initialSelection);
      expect(controller.state.composingRange, initialComposing);
      expect(controller.state.document, isNot(same(editedDocument)));
      expect(controller.state.decorations, isNot(same(editedDecorations)));
      expect(controller.state.positionMap.source, source);

      expect(controller.redo(), isTrue);
      expect(controller.state.source, edited);
      expect(controller.state.document.source, edited);
      expect(controller.state.selection, editedSelection);
      expect(controller.state.composingRange, TextRange.empty);
      expect(controller.state.positionMap.source, edited);
    });

    test('undo and redo traverse typing, paste, deletion, replacement, and formatting transactions', () {
      final controller = NoteMarkdownDocumentController(source: 'Start');
      addTearDown(controller.dispose);

      controller.applyTextEditingValue(
        const TextEditingValue(
          text: 'Start typed',
          selection: TextSelection.collapsed(offset: 11),
        ),
        origin: NoteEditOrigin.typing,
      );
      controller.apply(
        NoteEditTransaction(
          from: controller.state.source.length,
          to: controller.state.source.length,
          insert: '\n\nPasted',
          selectionAfter: const TextSelection.collapsed(offset: 19),
          origin: NoteEditOrigin.paste,
          expectedRevision: controller.state.revision,
          label: 'paste paragraph',
        ),
      );
      final beforeFormatting = controller.state.source;
      controller.apply(
        NoteEditTransaction(
          from: 6,
          to: 11,
          insert: '**typed**',
          selectionAfter: const TextSelection.collapsed(offset: 15),
          origin: NoteEditOrigin.formatting,
          expectedRevision: controller.state.revision,
          label: 'bold selection',
        ),
      );
      final formatted = controller.state.source;
      final pastedEnd = controller.state.source.length;
      final pastedStart = controller.state.source.indexOf('Pasted');
      controller.apply(
        NoteEditTransaction(
          from: pastedStart,
          to: pastedEnd,
          insert: '',
          selectionAfter: TextSelection.collapsed(offset: pastedStart),
          origin: NoteEditOrigin.deletion,
          expectedRevision: controller.state.revision,
          label: 'delete pasted paragraph',
        ),
      );
      final afterDeletion = controller.state.source;
      controller.apply(
        NoteEditTransaction(
          from: 0,
          to: 'Start'.length,
          insert: 'Beginning',
          selectionAfter: const TextSelection.collapsed(offset: 9),
          origin: NoteEditOrigin.interactive,
          expectedRevision: controller.state.revision,
          label: 'replace selected heading text',
        ),
      );
      final afterReplacement = controller.state.source;

      expect(formatted, 'Start **typed**\n\nPasted');
      expect(afterDeletion, 'Start **typed**\n\n');
      expect(afterReplacement, 'Beginning **typed**\n\n');
      expect(controller.undo(), isTrue);
      expect(controller.state.source, afterDeletion);
      expect(controller.undo(), isTrue);
      expect(controller.state.source, formatted);
      expect(controller.undo(), isTrue);
      expect(controller.state.source, beforeFormatting);
      expect(controller.undo(), isTrue);
      expect(controller.state.source, 'Start typed');
      expect(controller.undo(), isTrue);
      expect(controller.state.source, 'Start');
      expect(controller.canUndo, isFalse);

      expect(controller.redo(), isTrue);
      expect(controller.state.source, 'Start typed');
      expect(controller.redo(), isTrue);
      expect(controller.state.source, beforeFormatting);
      expect(controller.redo(), isTrue);
      expect(controller.state.source, formatted);
      expect(controller.redo(), isTrue);
      expect(controller.state.source, afterDeletion);
      expect(controller.redo(), isTrue);
      expect(controller.state.source, afterReplacement);
      expect(controller.canRedo, isFalse);
    });

    test('merges explicit post-edit invalidation ranges', () {
      final controller = NoteMarkdownDocumentController(source: 'abcdef');
      addTearDown(controller.dispose);

      controller.apply(
        NoteEditTransaction(
          from: 1,
          to: 1,
          insert: 'X',
          expectedRevision: controller.state.revision,
          invalidatedRanges: [
            NoteMarkdownSourceRange(1, 3),
            NoteMarkdownSourceRange(3, 6),
          ],
        ),
      );

      expect(controller.state.source, 'aXbcdef');
      expect(controller.state.invalidatedRanges, [
        const NoteMarkdownSourceRange(1, 6),
      ]);
      expect(controller.state.parseStatus, NoteMarkdownParseStatus.current);
      expect(controller.state.isParseValid, isTrue);
    });

    test('rejects stale transactions instead of overwriting newer edits', () {
      final controller = NoteMarkdownDocumentController(source: 'original');
      addTearDown(controller.dispose);
      final staleRevision = controller.state.revision;

      controller.apply(
        NoteEditTransaction(
          from: 0,
          to: 8,
          insert: 'current',
          expectedRevision: staleRevision,
        ),
      );

      expect(
        () => controller.apply(
          NoteEditTransaction(
            from: 0,
            to: 7,
            insert: 'stale',
            expectedRevision: staleRevision,
          ),
        ),
        throwsStateError,
      );
      expect(controller.state.source, 'current');

      controller.reset('restored');
      expect(
        () => controller.apply(
          NoteEditTransaction(
            from: 0,
            to: 7,
            insert: 'stale after reset',
            expectedRevision: staleRevision,
          ),
        ),
        throwsStateError,
      );
      expect(controller.state.source, 'restored');
    });

    test(
      'keeps parsed document and revision synchronized across rapid edits',
      () {
        final controller = NoteMarkdownDocumentController(source: 'start');
        addTearDown(controller.dispose);

        for (var index = 1; index <= 5; index++) {
          final before = controller.state;
          controller.apply(
            NoteEditTransaction(
              from: before.source.length,
              to: before.source.length,
              insert: ' $index',
              expectedRevision: before.revision,
            ),
          );
          expect(controller.state.revision, before.revision + 1);
          expect(controller.state.document.source, controller.state.source);
          expect(
            controller.state.source,
            'start ${List.generate(index, (i) => i + 1).join(' ')}',
          );
        }

        final revisionBeforeUndo = controller.state.revision;
        expect(controller.undo(), isTrue);
        expect(controller.state.revision, revisionBeforeUndo + 1);
        expect(controller.state.document.source, controller.state.source);
        expect(controller.redo(), isTrue);
        expect(controller.state.revision, revisionBeforeUndo + 2);
        expect(controller.state.document.source, controller.state.source);

        final revisionBeforeReset = controller.state.revision;
        controller.reset('reloaded');
        expect(controller.state.revision, revisionBeforeReset + 1);
        expect(controller.state.document.source, 'reloaded');
        expect(controller.state.source, 'reloaded');
      },
    );

    test(
      'discards a parse candidate if a newer revision commits reentrantly',
      () {
        late NoteMarkdownDocumentController controller;
        final engine = _ReentrantMarkdownEngine();
        controller = NoteMarkdownDocumentController(
          source: 'base',
          engine: engine,
        );
        addTearDown(controller.dispose);

        engine.onParse = () {
          controller.apply(
            NoteEditTransaction(
              from: 0,
              to: 4,
              insert: 'newer',
              expectedRevision: controller.state.revision,
            ),
          );
        };
        engine.armed = true;

        expect(
          () => controller.apply(
            NoteEditTransaction(
              from: 0,
              to: 4,
              insert: 'older',
              expectedRevision: controller.state.revision,
            ),
          ),
          throwsStateError,
        );
        expect(controller.state.revision, 1);
        expect(controller.state.source, 'newer');
        expect(controller.state.document.source, 'newer');
      },
    );

    test('expands edits that would split a combining grapheme', () {
      final controller = NoteMarkdownDocumentController(source: 'e\u0301x');
      addTearDown(controller.dispose);

      controller.apply(
        NoteEditTransaction(
          from: 1,
          to: 1,
          insert: 'Q',
          expectedRevision: controller.state.revision,
        ),
      );

      expect(controller.state.source, 'Qx');
      expect(controller.undo(), isTrue);
      expect(controller.state.source, 'e\u0301x');
    });

    test(
      'converts complete TextEditingValues to minimal grapheme-safe edits',
      () {
        const original = 'ملاحظة 👩🏽‍💻 e\u0301';
        const edited = 'ملاحظة 👩🏽‍💻 e\u0301!';
        final controller = NoteMarkdownDocumentController(source: original);
        addTearDown(controller.dispose);

        controller.applyTextEditingValue(
          const TextEditingValue(
            text: edited,
            selection: TextSelection.collapsed(offset: edited.length),
          ),
        );

        expect(controller.state.source, edited);
        expect(controller.state.selection.extentOffset, edited.length);
        expect(controller.undo(), isTrue);
        expect(controller.state.source, original);
      },
    );

    test('keeps selection and IME composing state in source coordinates', () {
      final controller = NoteMarkdownDocumentController(source: 'A👋');
      addTearDown(controller.dispose);

      controller.updateSelection(
        const TextSelection.collapsed(offset: 2),
        composingRange: const TextRange(start: 1, end: 3),
      );

      expect(controller.state.source, 'A👋');
      expect(controller.state.selection.isCollapsed, isTrue);
      expect(controller.state.selection.extentOffset, 3);
      expect(
        controller.state.composingRange,
        const TextRange(start: 1, end: 3),
      );
      expect(controller.state.revision, 0);
    });

    test('preserves mixed RTL/LTR selection and grapheme-safe composition', () {
      const source = 'مرحبا | README.md | 👩🏽‍💻 e\u0301';
      final latinStart = source.indexOf('README.md');
      final emojiStart = source.indexOf('👩🏽‍💻');
      final controller = NoteMarkdownDocumentController(source: source);
      addTearDown(controller.dispose);

      controller.updateSelection(
        TextSelection(
          baseOffset: latinStart + 'README.md'.length,
          extentOffset: latinStart,
          affinity: TextAffinity.upstream,
          isDirectional: true,
        ),
        composingRange: TextRange(
          start: emojiStart,
          end: emojiStart + '👩🏽‍💻'.length,
        ),
      );

      expect(controller.state.source, source);
      expect(controller.state.selection.isDirectional, isTrue);
      expect(
        controller.state.selection.baseOffset,
        latinStart + 'README.md'.length,
      );
      expect(controller.state.selection.extentOffset, latinStart);
      expect(controller.state.selection.affinity, TextAffinity.upstream);
      expect(
        controller.state.composingRange,
        TextRange(start: emojiStart, end: emojiStart + '👩🏽‍💻'.length),
      );
    });

    test('markSaved updates only the transient dirty baseline', () {
      final controller = NoteMarkdownDocumentController(source: 'saved');
      addTearDown(controller.dispose);

      controller.apply(
        NoteEditTransaction(
          from: 5,
          to: 5,
          insert: ' draft',
          expectedRevision: controller.state.revision,
        ),
      );
      expect(controller.state.isDirty, isTrue);
      final revision = controller.state.revision;
      controller.markSaved();

      expect(controller.state.isDirty, isFalse);
      expect(controller.state.revision, revision);
      expect(controller.state.source, 'saved draft');
    });

    test(
      'bounds history and resets it when a different document is loaded',
      () {
        final controller = NoteMarkdownDocumentController(
          source: '',
          historyLimit: 2,
        );
        addTearDown(controller.dispose);

        for (var index = 0; index < 4; index++) {
          final current = controller.state.source;
          controller.apply(
            NoteEditTransaction(
              from: current.length,
              to: current.length,
              insert: index.toString(),
              expectedRevision: controller.state.revision,
            ),
          );
        }
        expect(controller.undoDepth, 2);

        controller.reset('reloaded');
        expect(controller.state.source, 'reloaded');
        expect(controller.canUndo, isFalse);
        expect(controller.canRedo, isFalse);
        expect(controller.state.isDirty, isFalse);
      },
    );
  });

  group('Markdown AST metadata', () {
    const engine = NoteMarkdownEngine();

    test('records syntax delimiters and stable parent/child identities', () {
      const source =
          '# Overview\n\nA **bold** and *italic* [link](https://example.com).';
      final document = engine.parse(source);
      final heading = _findNode(document.blocks, NoteMarkdownNodeType.heading);
      final strong = _findNode(document.blocks, NoteMarkdownNodeType.strong);
      final emphasis = _findNode(
        document.blocks,
        NoteMarkdownNodeType.emphasis,
      );
      final link = _findNode(document.blocks, NoteMarkdownNodeType.link);

      expect(document.source, source);
      expect(heading, isNotNull);
      expect(strong, isNotNull);
      expect(emphasis, isNotNull);
      expect(link, isNotNull);

      expect(heading!.stableId, isNotEmpty);
      expect(strong!.stableId, isNotEmpty);
      expect(strong.parentStableId, isNotEmpty);
      expect(
        strong.syntaxRanges.map(
          (range) => source.substring(range.start, range.end),
        ),
        contains('**'),
      );
      expect(
        emphasis!.syntaxRanges.map(
          (range) => source.substring(range.start, range.end),
        ),
        contains('*'),
      );
      expect(
        heading.syntaxRanges.any(
          (range) => source.substring(range.start, range.end).contains('#'),
        ),
        isTrue,
      );
      expect(
        link!.syntaxRanges.any(
          (range) => source.substring(range.start, range.end).contains(']('),
        ),
        isTrue,
      );
    });

    test(
      'assigns nested emphasis and strong delimiters to their own nodes',
      () {
        void expectMarker(
          String source,
          NoteMarkdownNodeType type,
          List<String> expected,
        ) {
          final document = engine.parse(source);
          final node = _findNode(document.blocks, type);
          expect(
            node,
            isNotNull,
            reason: source + ' should parse ' + type.name,
          );
          final markers = node!.syntaxRanges
              .map((range) => source.substring(range.start, range.end))
              .toList(growable: false);
          expect(
            markers,
            containsAll(expected),
            reason: source + ' ' + type.name,
          );
        }

        // The outer delimiter belongs to the parent node; the nested delimiter
        // belongs to the child even when both nodes share the same text range.
        expectMarker('**_nested_**', NoteMarkdownNodeType.strong, ['**', '**']);
        expectMarker('**_nested_**', NoteMarkdownNodeType.emphasis, ['_', '_']);
        expectMarker('*__nested__*', NoteMarkdownNodeType.emphasis, ['*', '*']);
        expectMarker('*__nested__*', NoteMarkdownNodeType.strong, ['__', '__']);

        const triple = '***nested***';
        final tripleDocument = engine.parse(triple);
        final strong = _findNode(
          tripleDocument.blocks,
          NoteMarkdownNodeType.strong,
        );
        final emphasis = _findNode(
          tripleDocument.blocks,
          NoteMarkdownNodeType.emphasis,
        );
        expect(strong, isNotNull);
        expect(emphasis, isNotNull);
        final allocated = [...strong!.syntaxRanges, ...emphasis!.syntaxRanges];
        final allocatedText = allocated
            .map((range) => triple.substring(range.start, range.end))
            .toList();
        expect(allocatedText.where((marker) => marker == '**').length, 2);
        expect(allocatedText.where((marker) => marker == '*').length, 2);
      },
    );

    test('maps syntax around formatted Markdown link labels independently', () {
      const source = '[**bold link**](https://example.com)';
      final document = engine.parse(source);
      final link = _findNode(document.blocks, NoteMarkdownNodeType.link);
      final strong = _findNode(document.blocks, NoteMarkdownNodeType.strong);

      expect(link, isNotNull);
      expect(strong, isNotNull);
      final linkMarkers = link!.syntaxRanges
          .map((range) => source.substring(range.start, range.end))
          .toList();
      final strongMarkers = strong!.syntaxRanges
          .map((range) => source.substring(range.start, range.end))
          .toList();

      expect(linkMarkers, contains('['));
      expect(linkMarkers, contains('](https://example.com)'));
      expect(strongMarkers, contains('**'));
    });

    test('records syntax for custom superscript, underline and footnote definitions', () {
      const source = '~2~ and ^2^ and <u>underlined</u>.';
      final document = engine.parse(source);
      final subscript = _findNode(
        document.blocks,
        NoteMarkdownNodeType.subscript,
      );
      final superscript = _findNode(
        document.blocks,
        NoteMarkdownNodeType.superscript,
      );
      final underline = _findNode(
        document.blocks,
        NoteMarkdownNodeType.underline,
      );

      expect(subscript, isNotNull);
      expect(superscript, isNotNull);
      expect(underline, isNotNull);
      expect(
        subscript!.syntaxRanges.map(
          (range) => source.substring(range.start, range.end),
        ),
        containsAll(['~', '~']),
      );
      expect(
        superscript!.syntaxRanges.map(
          (range) => source.substring(range.start, range.end),
        ),
        containsAll(['^', '^']),
      );
      expect(
        underline!.syntaxRanges.map(
          (range) => source.substring(range.start, range.end),
        ),
        containsAll(['<u>', '</u>']),
      );

      const footnoteSource =
          'Claim [^source] and inline ^[extra detail].\n\n'
          '[^source]: Source description';
      final footnoteDocument = engine.parse(footnoteSource);
      final footnote = _findNode(
        footnoteDocument.blocks,
        NoteMarkdownNodeType.footnoteDefinition,
      );

      expect(footnote, isNotNull);
      expect(
        footnote!.syntaxRanges
            .map((range) => footnoteSource.substring(range.start, range.end))
            .join(),
        contains('[^source]:'),
      );
    });

    test('keeps escaped delimiters and inline code content visible', () {
      const source = r'Escape \*literal\* and `**code**` and **bold**.';
      final document = engine.parse(source);
      final inlineCode = _findNode(
        document.blocks,
        NoteMarkdownNodeType.inlineCode,
      );
      final strong = _findNode(document.blocks, NoteMarkdownNodeType.strong);
      final decorations = NoteMarkdownDecorations.fromDocument(document);
      final map = NoteMarkdownPositionMap.fromDocument(document, decorations);

      expect(inlineCode, isNotNull);
      expect(strong, isNotNull);
      expect(
        inlineCode!.syntaxRanges.map(
          (range) => source.substring(range.start, range.end),
        ),
        containsAll(['`', '`']),
      );
      expect(
        strong!.syntaxRanges.map(
          (range) => source.substring(range.start, range.end),
        ),
        contains('**'),
      );
      expect(map.displayText, r'Escape \*literal\* and **code** and bold.');
      for (final range in map.hiddenRanges) {
        expect(range.start, greaterThanOrEqualTo(0));
        expect(range.end, lessThanOrEqualTo(source.length));
      }
    });

    test(
      'maps GFM table syntax when the table begins at source offset zero',
      () {
        const source = '| Name | Value |\n| --- | ---: |\n| A | 1 |';
        final document = engine.parse(source);
        final table = _findNode(document.blocks, NoteMarkdownNodeType.table);

        expect(table, isNotNull);
        final hidden = NoteMarkdownDecorations.fromDocument(document)
            .hiddenSyntaxRanges;
        expect(
          hidden.any(
            (range) => source.substring(range.start, range.end) == '|',
          ),
          isTrue,
        );
        expect(
          hidden.every(
            (range) => range.start >= 0 && range.end <= source.length,
          ),
          isTrue,
        );
      },
    );

    test('stable IDs survive insertion of unrelated preceding content', () {
      const original = 'First paragraph.\n\n# Stable heading\n\nBody.';
      const changed =
          'A new paragraph was inserted.\n\nFirst paragraph.\n\n# Stable heading\n\nBody.';
      final before = engine.parse(original);
      final after = engine.parse(changed);
      final beforeHeading = _findNode(
        before.blocks,
        NoteMarkdownNodeType.heading,
      );
      final afterHeading = _findNode(
        after.blocks,
        NoteMarkdownNodeType.heading,
      );

      expect(beforeHeading, isNotNull);
      expect(afterHeading, isNotNull);
      expect(afterHeading!.stableId, beforeHeading!.stableId);
    });

    test('records delimiters for display and fenced math blocks', () {
      final fence = String.fromCharCode(96) * 3;
      final samples = [
        'Before\n\n\$\$\nx^2\n\$\$\n\nAfter',
        '$fence'
            'latex\nx^2\n$fence',
      ];

      for (final source in samples) {
        final document = engine.parse(source);
        final math = _findNode(document.blocks, NoteMarkdownNodeType.mathBlock);

        expect(math, isNotNull);
        final markers = math!.syntaxRanges
            .map((range) => source.substring(range.start, range.end))
            .toList(growable: false);
        expect(markers, hasLength(2));
        expect(
          markers.first,
          contains(source.startsWith(fence) ? 'latex' : r'$$'),
        );
        expect(markers.last, source.startsWith(fence) ? fence : r'$$');

        final decorations = NoteMarkdownDecorations.fromDocument(document);
        expect(
          decorations.values.where(
            (item) =>
                item.isSyntax &&
                item.kind == NoteMarkdownDecorationKind.mathBlock,
          ),
          hasLength(2),
        );
      }
    });

    test(
      'decorations and position map are derived without rewriting source',
      () {
        const source = 'A **bold** word.';
        final document = engine.parse(source);
        final decorations = NoteMarkdownDecorations.fromDocument(document);
        final map = NoteMarkdownPositionMap.fromDocument(document, decorations);

        expect(document.source, source);
        expect(
          decorations.values.any(
            (decoration) =>
                decoration.isSyntax &&
                source.substring(
                      decoration.range.start,
                      decoration.range.end,
                    ) ==
                    '**',
          ),
          isTrue,
        );
        expect(map.displayText, 'A bold word.');
      },
    );
  });
}

NoteMarkdownNode? _findNode(
  List<NoteMarkdownNode> nodes,
  NoteMarkdownNodeType type,
) {
  for (final node in nodes) {
    if (node.type == type) return node;
    final child = _findNode(node.children, type);
    if (child != null) return child;
  }
  return null;
}

class _ReentrantMarkdownEngine extends NoteMarkdownEngine {
  bool armed = false;
  void Function()? onParse;

  @override
  NoteMarkdownDocument parse(
    String contentMd, {
    NoteMarkdownDocument? previousDocument,
    NoteMarkdownSourceRange? previousEditRange,
    int? insertedLength,
    NoteMarkdownParseMetrics? metrics,
  }) {
    if (armed) {
      armed = false;
      onParse?.call();
    }
    return super.parse(
      contentMd,
      previousDocument: previousDocument,
      previousEditRange: previousEditRange,
      insertedLength: insertedLength,
      metrics: metrics,
    );
  }
}
