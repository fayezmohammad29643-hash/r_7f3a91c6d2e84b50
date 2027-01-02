import assert from 'node:assert/strict';
import { after, afterEach, before, beforeEach, test } from 'node:test';
import { fileURLToPath } from 'node:url';
import { isolateHistory } from '@codemirror/commands';
import path from 'node:path';

import { chromium } from 'playwright-core';
import { createServer } from 'vite';

const projectRoot = fileURLToPath(new URL('../', import.meta.url));
const fixturePath = '/src/runtime_history.test.html';

let viteServer;
let browser;
let page;
let baseUrl;
let pageErrors = [];

before(async () => {
  viteServer = await createServer({
    configFile: path.join(projectRoot, 'vite.config.js'),
    root: projectRoot,
    logLevel: 'error',
    clearScreen: false,
    server: {
      host: '127.0.0.1',
      port: 0,
      strictPort: false,
    },
  });
  await viteServer.listen();
  const address = viteServer.httpServer.address();
  if (!address || typeof address === 'string') {
    throw new Error('runtime_history_vite_server_address_unavailable');
  }
  baseUrl = `http://127.0.0.1:${address.port}`;

  browser = await chromium.launch({
    headless: true,
    args: ['--no-sandbox', '--disable-dev-shm-usage'],
  });
  page = await browser.newPage();
  page.on('pageerror', error => pageErrors.push(error.message));
});

beforeEach(async () => {
  pageErrors = [];
  await page.goto(`${baseUrl}${fixturePath}`, { waitUntil: 'domcontentloaded' });
  await page.waitForFunction(
    () => window.__runtimeHistoryFixtureReady === true &&
      typeof window.createRuntimeHistoryFixture === 'function',
  );
});

afterEach(async () => {
  if (page) {
    await page.evaluate(() => window.__runtimeHistory?.dispose());
  }
  assert.deepEqual(pageErrors, [], 'Runtime History fixture raised a browser exception');
});

after(async () => {
  await page?.close();
  await browser?.close();
  await viteServer?.close();
});

async function createFixture(document) {
  const result = await page.evaluate(
    value => window.createRuntimeHistoryFixture({ document: value }),
    document,
  );
  assert.equal(result.isEditorView, true, 'the test must use a real CodeMirror EditorView');
  assert.equal(result.document, document);
}

async function dispatch(...specs) {
  return page.evaluate(
    values => window.__runtimeHistory.dispatch(...values),
    specs,
  );
}

async function historyCommand(command) {
  return page.evaluate(
    name => window.__runtimeHistory[name](),
    command,
  );
}

async function snapshot() {
  return page.evaluate(() => window.__runtimeHistory.snapshot());
}

async function drainOutbox() {
  for (let attempt = 0; attempt < 1000; attempt += 1) {
    const current = await snapshot();
    if (current.outbox.pendingBatches === 0) return current;

    const accepted = await page.evaluate(
      () => window.__runtimeHistory.acceptNextBatch(),
    );
    assert.equal(
      accepted.accepted,
      true,
      `Outbox could not hand the next revision to the Host mirror: ${accepted.reason}`,
    );
  }
  throw new Error('runtime_history_outbox_did_not_drain');
}

async function assertHealthyMirror(expectedRevisions) {
  const current = await snapshot();
  assert.deepEqual(current.overflows, [], 'a valid History transaction must not overflow');
  assert.deepEqual(current.filterRejections, [], 'a valid History transaction must pass the state filter');
  assert.deepEqual(current.batchRejected, [], 'a valid History transaction must not be rejected by the pipeline');
  assert.deepEqual(current.protocolMismatches, []);
  assert.equal(current.mirrorDocument, current.document);
  assert.equal(current.mirrorRevision, current.revision);
  assert.deepEqual(current.appliedRevisions, expectedRevisions);
  assert.deepEqual(
    current.sentMessages.map(message => message.sequence),
    expectedRevisions,
    'each runtime revision must be sent exactly once and accepted in FIFO order',
  );
  assert.deepEqual(
    current.batchEnqueued.map(batch => batch.revision),
    expectedRevisions,
    'each revision must correspond to one enqueued ChangeBatch',
  );
  return current;
}

test('Runtime History: write, Undo, and Redo produce accepted revisions', async () => {
  const source = 'alpha';
  await createFixture(source);

  await dispatch({
    changes: { from: source.length, insert: ' beta' },
    userEvent: 'input.type',
  });
  assert.equal((await snapshot()).document, 'alpha beta');

  assert.equal(await historyCommand('undo'), true);
  assert.equal((await snapshot()).document, source);

  assert.equal(await historyCommand('redo'), true);
  assert.equal((await snapshot()).document, 'alpha beta');

  const result = await drainOutbox();
  assert.deepEqual(result.sentMessages.map(message => message.sequence), [1, 2, 3]);
  assert.equal(result.documentUpdates.length, 3);
  assert.deepEqual(
    result.documentUpdates.map(update => update.transactionCount),
    [1, 1, 1],
  );
  await assertHealthyMirror([1, 2, 3]);
});

test('Runtime History: separate typing updates in one History group undo and redo together', async () => {
  const source = 'note';
  await createFixture(source);

  await page.evaluate(characters => {
    for (const character of characters) {
      const current = window.__runtimeHistory.snapshot();
      window.__runtimeHistory.dispatch({
        changes: { from: current.document.length, insert: character },
        userEvent: 'input.type',
      });
    }
  }, [' ', 'أ', 'ح', 'م', 'د']);
  const edited = (await snapshot()).document;
  assert.equal(edited, 'note أحمد');

  // The actual production History extension uses the configured group delay.
  // All five adjacent typing updates run synchronously in one browser task and one History group.
  assert.equal(await historyCommand('undo'), true);
  assert.equal((await snapshot()).document, source);
  assert.equal(await historyCommand('redo'), true);
  assert.equal((await snapshot()).document, edited);

  const result = await drainOutbox();
  assert.equal(result.documentUpdates.length, 7);
  assert.deepEqual(
    result.documentUpdates.map(update => update.transactionCount),
    [1, 1, 1, 1, 1, 1, 1],
  );
  await assertHealthyMirror([1, 2, 3, 4, 5, 6, 7]);
});

test('Runtime History: a multi-range ChangeSet survives Undo and Redo atomically', async () => {
  const source = 'zero red middle blue tail';
  await createFixture(source);

  const redFrom = source.indexOf('red');
  const blueFrom = source.indexOf('blue');
  const tailFrom = source.indexOf('tail');
  await dispatch({
    userEvent: 'input.type',
    changes: [
      { from: redFrom, to: redFrom + 3, insert: 'أحمر' },
      { from: blueFrom, to: blueFrom + 4, insert: 'أزرق' },
      { from: tailFrom, to: tailFrom + 4, insert: 'نهاية' },
    ],
  });
  const edited = (await snapshot()).document;
  assert.equal(edited, 'zero أحمر middle أزرق نهاية');

  let result = await snapshot();
  assert.equal(result.sentMessages.length, 1);
  assert.equal(result.sentMessages[0].changes.length, 3);

  assert.equal(await historyCommand('undo'), true);
  assert.equal((await snapshot()).document, source);
  assert.equal(await historyCommand('redo'), true);
  assert.equal((await snapshot()).document, edited);

  result = await drainOutbox();
  assert.deepEqual(result.sentMessages.map(message => message.sequence), [1, 2, 3]);
  assert.equal(result.sentMessages[0].changes.length, 3);
  await assertHealthyMirror([1, 2, 3]);
});

test('Runtime History: a large Redo is serialized and accepted without batch overflow', async () => {
  const source = 'large-note:';
  await createFixture(source);
  const largePayload = 'سَلام🙂'.repeat(8000);

  await dispatch({
    changes: { from: source.length, insert: largePayload },
    userEvent: 'input.type',
  });
  assert.equal(await historyCommand('undo'), true);
  assert.equal((await snapshot()).document, source);
  assert.equal(await historyCommand('redo'), true);

  const result = await drainOutbox();
  assert.equal(result.document, source + largePayload);
  assert.equal(result.sentMessages.length, 3);
  assert.equal(result.sentMessages[2].changes.length, 1);
  assert.equal(result.sentMessages[2].changes[0].insert, largePayload);
  assert.ok(result.documentUtf8ByteLength < 2 * 1024 * 1024);
  assert.equal(result.overflows.some(item => item.reason === 'batch_too_large'), false);
  await assertHealthyMirror([1, 2, 3]);
});

test('Runtime History: Arabic text with combining marks round-trips through History and UTF-8 accounting', async () => {
  const source = 'ملاحظة';
  const arabic = 'السَّلَامُ عَلَيْكُمْ بِرَحْمَةِ اللَّهِ';
  await createFixture(source);

  await dispatch({
    changes: { from: source.length, insert: `\n${arabic}` },
    userEvent: 'input.type',
  });
  const edited = (await snapshot()).document;
  assert.equal(edited, `ملاحظة\n${arabic}`);
  assert.equal(await historyCommand('undo'), true);
  assert.equal((await snapshot()).document, source);
  assert.equal(await historyCommand('redo'), true);

  const result = await drainOutbox();
  assert.equal(
    result.documentUtf8ByteLength,
    new TextEncoder().encode(edited).length,
  );
  assert.ok(result.sentMessages.every(message => message.changes.length > 0));
  await assertHealthyMirror([1, 2, 3]);
});

test('Runtime History: Emoji, ZWJ sequences, skin tones, and surrogate pairs remain intact', async () => {
  const source = 'A🙂B';
  await createFixture(source);
  const emojiStart = source.indexOf('🙂');

  await dispatch({
    changes: { from: emojiStart, to: emojiStart + 2, insert: '👩‍💻' },
    userEvent: 'input.type',
  });
  await dispatch({
    changes: { from: 'A👩‍💻B'.length, insert: ' 🧑🏽‍🚀🚀' },
    userEvent: 'input.type',
    annotations: isolateHistory.of('full'),
  });
  const edited = (await snapshot()).document;

  assert.equal(edited, 'A👩‍💻B 🧑🏽‍🚀🚀');
  assert.equal(await historyCommand('undo'), true);
  assert.equal(await historyCommand('undo'), true);
  assert.equal((await snapshot()).document, source);
  assert.equal(await historyCommand('redo'), true);
  assert.equal(await historyCommand('redo'), true);
  assert.equal((await snapshot()).document, edited);

  const result = await drainOutbox();
  assert.equal(
    result.documentUtf8ByteLength,
    new TextEncoder().encode(edited).length,
  );
  assert.deepEqual(result.filterRejections, []);
  await assertHealthyMirror([1, 2, 3, 4, 5, 6]);
});

test('Runtime History: sequential insertion and deletion keep every revision applicable', async () => {
  const source = 'one two three';
  await createFixture(source);

  await dispatch({
    changes: { from: source.length, insert: ' + end' },
    userEvent: 'input.type',
  });
  let current = await snapshot();
  const deleteFrom = current.document.indexOf('two ');
  await dispatch({
    changes: { from: deleteFrom, to: deleteFrom + 4, insert: '' },
    userEvent: 'delete.backward',
  });
  const edited = (await snapshot()).document;
  assert.equal(edited, 'one three + end');

  assert.equal(await historyCommand('undo'), true);
  assert.equal((await snapshot()).document, 'one two three + end');
  assert.equal(await historyCommand('undo'), true);
  assert.equal((await snapshot()).document, source);
  assert.equal(await historyCommand('redo'), true);
  assert.equal(await historyCommand('redo'), true);
  assert.equal((await snapshot()).document, edited);

  current = await drainOutbox();
  assert.deepEqual(current.sentMessages.map(message => message.sequence), [1, 2, 3, 4, 5, 6]);
  await assertHealthyMirror([1, 2, 3, 4, 5, 6]);
});

test('Runtime History: multiple Transactions in one ViewUpdate become one atomic ChangeBatch revision', async () => {
  const source = 'abcdef';
  await createFixture(source);

  const edited = await page.evaluate(() => {
    const view = window.__runtimeHistory.view;
    const first = view.state.update({
      changes: { from: 1, insert: 'X' },
      userEvent: 'input.type',
    });
    const second = first.state.update({
      changes: { from: 7, insert: 'Y' },
      userEvent: 'input.type',
    });
    // Passing two sequential Transaction objects to a single EditorView
    // update produces a ViewUpdate with transactions.length === 2.
    view.dispatch([first, second]);
    return view.state.doc.toString();
  });
  assert.equal(edited, 'aXbcdefY');

  let result = await snapshot();
  assert.equal(result.documentUpdates.length, 1);
  assert.equal(result.documentUpdates[0].transactionCount, 2);
  assert.equal(result.batchEnqueued.length, 1);
  assert.equal(result.batchEnqueued[0].revision, 1);
  assert.equal(result.sentMessages.length, 1);

  // History retains the two sequential Transactions as separate history
  // events even though EditorView published them in one ViewUpdate/ChangeBatch.
  assert.equal(await historyCommand('undo'), true);
  assert.equal((await snapshot()).document, 'aXbcdef');
  assert.equal(await historyCommand('undo'), true);
  assert.equal((await snapshot()).document, source);
  assert.equal(await historyCommand('redo'), true);
  assert.equal((await snapshot()).document, 'aXbcdef');
  assert.equal(await historyCommand('redo'), true);
  assert.equal((await snapshot()).document, edited);

  result = await drainOutbox();
  assert.equal(result.documentUpdates.length, 5);
  assert.deepEqual(result.sentMessages.map(message => message.sequence), [1, 2, 3, 4, 5]);
  assert.equal(result.batchEnqueued[0].transactionCount, 2);
  assert.deepEqual(
    result.batchEnqueued.map(batch => batch.revision),
    [1, 2, 3, 4, 5],
  );
  await assertHealthyMirror([1, 2, 3, 4, 5]);
});

test('Runtime History: edits made while Snapshot Resync is pending are replayed from the exact fence', async () => {
  const source = 'root';
  const requestId = 'runtime-history-resync-1';
  await createFixture(source);

  await dispatch({
    changes: { from: source.length, insert: ' A' },
    userEvent: 'input.type',
  });
  await drainOutbox();

  const fence = await page.evaluate(
    id => window.__runtimeHistory.beginSnapshotResync(id),
    requestId,
  );
  assert.equal(fence.revision, 1);
  assert.equal(fence.document, 'root A');

  await dispatch({
    changes: { from: fence.document.length, insert: ' B' },
    userEvent: 'input.type',
  });
  await dispatch({
    changes: { from: fence.document.length + 2, insert: ' C' },
    userEvent: 'input.type',
  });

  let result = await snapshot();
  assert.equal(result.revision, 3);
  assert.equal(result.outbox.awaitingSnapshotAck, true);
  assert.equal(result.outbox.pendingBatches, 2);
  assert.deepEqual(
    result.sentMessages.map(message => message.sequence),
    [1],
    'post-fence changes must remain queued until the authoritative snapshot is accepted',
  );
  assert.equal(result.mirrorDocument, fence.document);
  assert.equal(result.mirrorRevision, fence.revision);

  const resumed = await page.evaluate(
    ({ id, revision }) =>
      window.__runtimeHistory.resumeSnapshotResync(id, revision),
    { id: requestId, revision: fence.revision },
  );
  assert.equal(resumed, true);

  result = await drainOutbox();
  assert.equal(result.document, 'root A B C');
  assert.deepEqual(result.snapshotRecoveries.map(item => item.revision), [1]);
  await assertHealthyMirror([1, 2, 3]);
});
