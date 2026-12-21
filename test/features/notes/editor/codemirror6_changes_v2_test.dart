import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/editor/bridge/note_editor_changes.dart';

void main() {
  final fixtureFile = File('tool/codemirror6_spike/protocol/v2/fixtures.json');
  final corpus =
      jsonDecode(fixtureFile.readAsStringSync()) as Map<String, dynamic>;
  final scenarios = corpus['changeScenarios'] as List<dynamic>;

  group('NoteEditorChangeSet shared UTF-16 scenarios', () {
    test('shares one deterministic corpus with the JavaScript runtime', () {
      expect(scenarios.length, greaterThanOrEqualTo(20));
    });

    for (final rawScenario in scenarios) {
      final scenario = rawScenario as Map<String, dynamic>;
      final id = scenario['id'] as String;
      test(id, () {
        final changes = (scenario['changes'] as List<dynamic>)
            .map((rawChange) {
              final change = rawChange as Map<String, dynamic>;
              return NoteEditorChange(
                from: change['from'] as int,
                to: change['to'] as int,
                insert: change['insert'] as String,
              );
            })
            .toList();
        final baseDocument = scenario['baseDocument'] as String;
        final maxDocumentBytes =
            (scenario['maxDocumentBytes'] as int?) ??
            NoteEditorChangeSet.defaultMaxDocumentBytes;

        if (scenario['expectedError'] != null) {
          expect(
            () => NoteEditorChangeSet.apply(
              baseDocument: baseDocument,
              changes: changes,
              maxDocumentBytes: maxDocumentBytes,
            ),
            throwsA(
              isA<NoteEditorChangeException>().having(
                (error) => error.code,
                'code',
                scenario['expectedError'],
              ),
            ),
          );
          return;
        }

        final result = NoteEditorChangeSet.apply(
          baseDocument: baseDocument,
          changes: changes,
          maxDocumentBytes: maxDocumentBytes,
        );
        expect(result.document, scenario['expectedDocument']);
        expect(result.utf16Length, scenario['expectedUtf16Length']);
        expect(result.utf8ByteLength, scenario['expectedUtf8ByteLength']);
        expect(result.sha256, scenario['expectedSha256']);
      });
    }
  });

  test('applies deterministic randomized multi-range edits atomically', () {
    var state = 0x51a7;
    int next() {
      state = (state * 1664525 + 1013904223) & 0xffffffff;
      return state;
    }

    const tokens = <String>[
      'a',
      'ع',
      'َ',
      '😀',
      '🚀',
      '\n',
      '\n\n',
      'e\u0301',
      '👨‍👩‍👧‍👦',
    ];
    const inserts = <String>['x', '🧩', 'َ\n', 'e\u0301', 'ع'];

    for (var sample = 0; sample < 160; sample += 1) {
      final tokenCount = 1 + next() % 20;
      final sourceTokens = List.generate(
        tokenCount,
        (_) => tokens[next() % tokens.length],
      );
      final baseDocument = sourceTokens.join();
      final changes = <NoteEditorChange>[];
      var offset = 0;

      for (final token in sourceTokens) {
        if (next() % 4 == 0) {
          final replace = next() % 2 == 0;
          changes.add(
            NoteEditorChange(
              from: offset,
              to: offset + (replace ? token.length : 0),
              insert: inserts[next() % inserts.length],
            ),
          );
        }
        offset += token.length;
      }
      if (changes.isEmpty) {
        changes.add(
          NoteEditorChange(
            from: baseDocument.length,
            to: baseDocument.length,
            insert: '!',
          ),
        );
      }

      var expected = baseDocument;
      for (final change in changes.reversed) {
        expected =
            expected.substring(0, change.from) +
            change.insert +
            expected.substring(change.to);
      }

      final actual = NoteEditorChangeSet.apply(
        baseDocument: baseDocument,
        changes: changes,
      );
      expect(actual.document, expected, reason: 'sample $sample');
      expect(actual.utf16Length, expected.length, reason: 'sample $sample');
    }
  });

  test('does not normalize the base or inserted Unicode text', () {
    const base = 'Cafe\u0301 وسَلام';
    final result = NoteEditorChangeSet.apply(
      baseDocument: base,
      changes: const [
        NoteEditorChange(from: 4, to: 4, insert: 'ُ'),
      ],
    );
    expect(result.document, 'Cafe\u0301ُ وسَلام');
  });
}
