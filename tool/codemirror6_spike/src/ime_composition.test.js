import assert from 'node:assert/strict';
import test from 'node:test';

import { EditorState } from '@codemirror/state';

import {
  compositionGuardResult,
  createImeCompositionExtension,
  ImeCompositionFence,
} from './ime_composition.js';

class FakeClock {
  constructor() {
    this.now = 0;
    this.nextId = 1;
    this.tasks = new Map();
  }

  setTimer = (callback, delay) => {
    const id = this.nextId++;
    this.tasks.set(id, { callback, due: this.now + delay });
    return id;
  };

  clearTimer = id => this.tasks.delete(id);

  advance(milliseconds) {
    const target = this.now + milliseconds;
    while (true) {
      const next = [...this.tasks.entries()]
        .filter(([, task]) => task.due <= target)
        .sort((left, right) => left[1].due - right[1].due)[0];
      if (!next) break;
      const [id, task] = next;
      this.tasks.delete(id);
      this.now = task.due;
      task.callback();
    }
    this.now = target;
  }
}

function createFence(clock, updates, options = {}) {
  return new ImeCompositionFence({
    onChange: active => updates.push(active),
    setTimer: clock.setTimer,
    clearTimer: clock.clearTimer,
    settleDelayMs: 100,
    pollIntervalMs: 10,
    ...options,
  });
}

test('composition stays active through compositionend quiet period and final input', async () => {
  const clock = new FakeClock();
  const updates = [];
  const fence = createFence(clock, updates);
  const view = { composing: false };

  fence.start(view);
  const settled = fence.whenSettled();
  assert.equal(fence.active, true);
  view.composing = true;
  fence.end(view);

  clock.advance(100);
  assert.equal(fence.active, true);

  // The final input transaction can arrive after compositionend. It resets
  // the quiet window rather than allowing a Flutter replacement to overtake it.
  view.composing = false;
  fence.documentChanged(view);
  clock.advance(99);
  assert.equal(fence.active, true);
  clock.advance(1);
  await settled;

  assert.equal(fence.active, false);
  assert.deepEqual(updates, [true, false]);
});

test('native isComposing input cancels a premature end while WebView state lags', () => {
  const clock = new FakeClock();
  const updates = [];
  const fence = createFence(clock, updates);
  const view = { composing: false };

  fence.start(view);
  fence.end(view);
  clock.advance(50);

  fence.observeInput(
    { isComposing: true, inputType: 'insertCompositionText' },
    view,
  );
  clock.advance(100);

  assert.equal(fence.active, true);
  assert.deepEqual(updates, [true]);

  fence.end(view);
  clock.advance(100);
  assert.equal(fence.active, false);
  assert.deepEqual(updates, [true, false]);
});

test('late insertFromComposition input reopens the fence after compositionend', async () => {
  const clock = new FakeClock();
  const updates = [];
  const fence = createFence(clock, updates);
  const view = { composing: false };

  fence.start(view);
  fence.end(view);
  clock.advance(100);
  assert.equal(fence.active, false);

  fence.observeInput(
    { isComposing: false, inputType: 'insertReplacementText' },
    view,
  );
  assert.equal(fence.active, true);
  const settled = fence.whenSettled();

  clock.advance(99);
  assert.equal(fence.active, true);
  clock.advance(1);
  await settled;

  assert.equal(fence.active, false);
  assert.deepEqual(updates, [true, false, true, false]);
});

test('recovers a missed compositionstart from native InputEvent state', () => {
  const clock = new FakeClock();
  const updates = [];
  const fence = createFence(clock, updates);
  const view = { composing: false };

  fence.observeInput(
    { isComposing: true, inputType: 'insertCompositionText' },
    view,
  );

  assert.equal(fence.active, true);
  assert.deepEqual(updates, [true]);
});

test('keeps the fence closed while CodeMirror still reports composing changes', () => {
  const clock = new FakeClock();
  const updates = [];
  const fence = createFence(clock, updates);
  const view = { composing: true };

  fence.start(view);
  fence.end(view);
  clock.advance(100);
  assert.equal(fence.active, true);

  clock.advance(50);
  assert.equal(fence.active, true);
  view.composing = false;
  clock.advance(10);

  assert.equal(fence.active, false);
  assert.deepEqual(updates, [true, false]);
});

test('blur settles a composition when Android omits compositionend after CodeMirror clears composing', async () => {
  const clock = new FakeClock();
  const updates = [];
  const fence = createFence(clock, updates);
  const view = { composing: true };

  fence.start(view);
  const settled = fence.whenSettled();
  view.composing = false;

  fence.blur(view);
  assert.equal(fence.active, true);
  clock.advance(99);
  assert.equal(fence.active, true);
  clock.advance(1);
  await settled;

  assert.equal(fence.active, false);
  assert.deepEqual(updates, [true, false]);
});

test('blur never clears the fence while CodeMirror still owns an active composing range', () => {
  const clock = new FakeClock();
  const updates = [];
  const fence = createFence(clock, updates);
  const view = { composing: true };

  fence.start(view);
  fence.blur(view);
  clock.advance(300);

  assert.equal(fence.active, true);
  assert.deepEqual(updates, [true]);

  view.composing = false;
  clock.advance(10);
  assert.equal(fence.active, false);
  assert.deepEqual(updates, [true, false]);
});

test('a new composition cancels a pending end from the previous composition', () => {
  const clock = new FakeClock();
  const updates = [];
  const fence = createFence(clock, updates);
  const view = { composing: false };

  fence.start(view);
  fence.end(view);
  clock.advance(50);
  fence.start(view);
  clock.advance(100);

  assert.equal(fence.active, true);
  assert.deepEqual(updates, [true]);

  fence.end(view);
  clock.advance(100);
  assert.equal(fence.active, false);
  assert.deepEqual(updates, [true, false]);
});

test('detects a composition from CodeMirror state if a DOM start event was missed', () => {
  const clock = new FakeClock();
  const updates = [];
  const fence = createFence(clock, updates);
  const view = { composing: true };

  fence.observe(view);
  assert.equal(fence.active, true);
  assert.deepEqual(updates, [true]);
});

test('reset resolves waiters and clears timers when the editor session changes', async () => {
  const clock = new FakeClock();
  const updates = [];
  const fence = createFence(clock, updates);
  const view = { composing: false };

  fence.start(view);
  fence.end(view);
  const settled = fence.whenSettled();

  fence.reset();
  await settled;

  assert.equal(fence.active, false);
  assert.equal(clock.tasks.size, 0);
  assert.deepEqual(updates, [true, false]);
});

test('composition observers are valid CodeMirror extensions and do not require a second EditorView', () => {
  const clock = new FakeClock();
  const updates = [];
  const fence = createFence(clock, updates);
  const extension = createImeCompositionExtension(fence);
  const state = EditorState.create({ doc: 'text', extensions: [extension] });

  assert.equal(state.doc.toString(), 'text');
  assert.equal(fence.active, false);
  fence.dispose();
});

test('composition guard blocks programmatic operations if CodeMirror reports an active composition', async () => {
  const clock = new FakeClock();
  const updates = [];
  const fence = createFence(clock, updates);
  const view = { composing: true };

  assert.equal(compositionGuardResult(fence, view), 'composition_active');
  assert.equal(fence.active, true);

  const settled = fence.whenSettled();
  view.composing = false;
  fence.end(view);
  clock.advance(100);
  await settled;
  assert.equal(compositionGuardResult(fence, view), null);
  fence.dispose();
});
