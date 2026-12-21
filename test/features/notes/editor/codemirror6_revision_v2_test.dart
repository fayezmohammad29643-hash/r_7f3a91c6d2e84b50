import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/editor/bridge/note_editor_revision.dart';

void main() {
  final fixtureFile = File('tool/codemirror6_spike/protocol/v2/fixtures.json');
  final corpus =
      jsonDecode(fixtureFile.readAsStringSync()) as Map<String, dynamic>;
  final scenarios = corpus['revisionScenarios'] as List<dynamic>;

  group('NoteEditorRevisionLedger shared scenarios', () {
    test('shares revision scenarios with the JavaScript implementation', () {
      expect(scenarios.length, greaterThanOrEqualTo(8));
    });

    for (final rawScenario in scenarios) {
      final scenario = rawScenario as Map<String, dynamic>;
      final id = scenario['id'] as String;
      test(id, () {
        final tracker = NoteEditorRevisionLedger(
          initialRevision: scenario['initialRevision'] as int,
          batchHistoryLimit:
              (scenario['batchHistoryLimit'] as int?) ?? 256,
        );

        for (final rawOperation
            in scenario['operations'] as List<dynamic>) {
          final operation = rawOperation as Map<String, dynamic>;
          final batchId = operation['batchId'] as String;
          final baseRevision = operation['baseRevision'] as int;
          final revision = operation['revision'] as int;
          final result = operation['action'] == 'commit'
              ? tracker.commitChangeBatch(
                  batchId: batchId,
                  baseRevision: baseRevision,
                  revision: revision,
                )
              : tracker.inspectChangeBatch(
                  batchId: batchId,
                  baseRevision: baseRevision,
                  revision: revision,
                );

          expect(result.disposition.name, operation['expectedDisposition']);
          expect(result.reasonCode, operation['expectedReasonCode']);
          expect(
            tracker.currentRevision,
            operation['expectedCurrentRevision'],
          );
        }
      });
    }
  });

  test(
    'inspection does not advance revision before the full batch is applied',
    () {
      final tracker = NoteEditorRevisionLedger();
      const batchId = 'batch-inspect';
      const baseRevision = 0;
      const revision = 1;

      final inspection = tracker.inspectChangeBatch(
        batchId: batchId,
        baseRevision: baseRevision,
        revision: revision,
      );
      expect(
        inspection.disposition,
        NoteEditorRevisionDisposition.readyToCommit,
      );
      expect(tracker.currentRevision, 0);

      final committed = tracker.commitChangeBatch(
        batchId: batchId,
        baseRevision: baseRevision,
        revision: revision,
      );
      expect(committed.disposition, NoteEditorRevisionDisposition.accepted);
      expect(tracker.currentRevision, 1);
    },
  );

  test('rejects invalid initial revisions and batch-history bounds', () {
    expect(
      () => NoteEditorRevisionLedger(initialRevision: -1),
      throwsArgumentError,
    );
    expect(
      () => NoteEditorRevisionLedger(batchHistoryLimit: 5000),
      throwsArgumentError,
    );
  });

  test('protocol schema keeps durable storage versions out of the bridge', () {
    final schema = File(
      'tool/codemirror6_spike/protocol/v2/schema.json',
    ).readAsStringSync();
    expect(schema, isNot(contains('content_version')));
    expect(schema, isNot(contains('revision_number')));
  });
}
