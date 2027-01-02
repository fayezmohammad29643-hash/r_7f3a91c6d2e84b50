import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';

import { NoteEditorRevisionTracker } from './revision_v2.js';

const corpusUrl = new URL('../protocol/v2/fixtures.json', import.meta.url);
const corpus = JSON.parse(readFileSync(corpusUrl, 'utf8'));

test('shared revision scenarios are present and describe session revisions', () => {
  assert.ok(Array.isArray(corpus.revisionScenarios));
  assert.ok(corpus.revisionScenarios.length >= 8);
});

for (const scenario of corpus.revisionScenarios) {
  test('Revision v2 scenario: ' + scenario.id, () => {
    const tracker = new NoteEditorRevisionTracker(scenario.initialRevision, {
      batchHistoryLimit: scenario.batchHistoryLimit ?? 256,
    });

    for (const operation of scenario.operations) {
      const batch = {
        batchId: operation.batchId,
        baseRevision: operation.baseRevision,
        revision: operation.revision,
      };
      const result = operation.action === 'commit'
        ? tracker.commitChangeBatch(batch)
        : tracker.inspectChangeBatch(batch);

      assert.equal(result.disposition, operation.expectedDisposition);
      assert.equal(result.reasonCode, operation.expectedReasonCode);
      assert.equal(
        tracker.currentRevision,
        operation.expectedCurrentRevision,
      );
    }
  });
}

test('inspection does not advance revision before the complete batch is applied', () => {
  const tracker = new NoteEditorRevisionTracker();
  const candidate = {
    batchId: 'batch-inspect',
    baseRevision: 0,
    revision: 1,
  };

  const inspection = tracker.inspectChangeBatch(candidate);
  assert.equal(inspection.disposition, 'readyToCommit');
  assert.equal(tracker.currentRevision, 0);

  const committed = tracker.commitChangeBatch(candidate);
  assert.equal(committed.disposition, 'accepted');
  assert.equal(tracker.currentRevision, 1);
});

test('batch history is bounded while old revisions remain non-applicable', () => {
  const tracker = new NoteEditorRevisionTracker(0, { batchHistoryLimit: 1 });
  assert.equal(
    tracker.commitChangeBatch({
      batchId: 'batch-1',
      baseRevision: 0,
      revision: 1,
    }).disposition,
    'accepted',
  );
  assert.equal(
    tracker.commitChangeBatch({
      batchId: 'batch-2',
      baseRevision: 1,
      revision: 2,
    }).disposition,
    'accepted',
  );
  assert.equal(
    tracker.inspectChangeBatch({
      batchId: 'batch-1',
      baseRevision: 0,
      revision: 1,
    }).disposition,
    'stale',
  );
  assert.equal(tracker.currentRevision, 2);
});
