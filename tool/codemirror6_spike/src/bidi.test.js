import assert from 'node:assert/strict';
import test from 'node:test';

import { Text } from '@codemirror/state';

import { AutomaticLineDirectionPlugin } from './bidi.js';

function createView(lines, visibleRanges) {
  return {
    state: { doc: Text.of(lines) },
    visibleRanges,
  };
}

function collectDirections(plugin, documentLength) {
  const result = [];
  plugin.decorations.between(0, documentLength, (from, to, decoration) => {
    result.push({
      from,
      to,
      dir: decoration.spec.attributes.dir,
    });
  });
  return result;
}

test('marks every rendered paragraph with native dir=auto', () => {
  const lines = [
    'السلام عليكم',
    '',
    'Hello world',
    'مرحبا Hello',
    'Hello مرحبا',
    '؟ مرحبا',
    '12345',
    'السَّلَامُ عَلَيْكُمْ',
    'مرحبا CodeMirror 6 — ١٢٣ (USD 45.50) 🙂',
    'English ثم العربية #42 @observant',
  ];
  const view = createView(lines, [{ from: 0, to: Text.of(lines).length }]);
  const plugin = new AutomaticLineDirectionPlugin(view);
  const actual = collectDirections(plugin, view.state.doc.length);

  assert.deepEqual(
    actual.map(({ from, dir }) => ({ from, dir })),
    lines.map((_, index) => ({
      from: view.state.doc.line(index + 1).from,
      dir: 'auto',
    })),
  );
});

test('decorates only lines intersecting visible ranges and deduplicates them', () => {
  const lines = ['first', 'second', 'third', 'fourth'];
  const document = Text.of(lines);
  const second = document.line(2);
  const fourth = document.line(4);
  const view = createView(lines, [
    { from: second.from + 1, to: second.to - 1 },
    { from: fourth.from, to: fourth.to },
  ]);
  const plugin = new AutomaticLineDirectionPlugin(view);

  assert.deepEqual(
    collectDirections(plugin, document.length).map(({ from, dir }) => ({
      from,
      dir,
    })),
    [
      { from: second.from, dir: 'auto' },
      { from: fourth.from, dir: 'auto' },
    ],
  );
});

test('rebuilds line attributes after document edits', () => {
  const initialDocument = Text.of(['English', 'second']);
  const view = {
    state: { doc: initialDocument },
    visibleRanges: [{ from: 0, to: initialDocument.length }],
  };
  const plugin = new AutomaticLineDirectionPlugin(view);
  const previous = plugin.decorations;
  const nextDocument = Text.of(['العربية', 'English first', 'third']);
  view.state.doc = nextDocument;
  view.visibleRanges = [{ from: 0, to: nextDocument.length }];

  plugin.update({
    docChanged: true,
    viewportChanged: false,
    view,
  });

  assert.notStrictEqual(plugin.decorations, previous);
  assert.deepEqual(
    collectDirections(plugin, nextDocument.length).map(({ from, dir }) => ({
      from,
      dir,
    })),
    [1, 2, 3].map((lineNumber) => ({
      from: nextDocument.line(lineNumber).from,
      dir: 'auto',
    })),
  );
});

test('rebuilds decorations when the viewport changes', () => {
  const lines = ['one', 'two', 'three', 'four'];
  const document = Text.of(lines);
  const view = createView(lines, [{ from: 0, to: document.line(1).to }]);
  const plugin = new AutomaticLineDirectionPlugin(view);

  view.visibleRanges = [
    { from: document.line(3).from, to: document.line(4).to },
  ];
  plugin.update({
    docChanged: false,
    viewportChanged: true,
    view,
  });

  assert.deepEqual(
    collectDirections(plugin, document.length).map(({ from, dir }) => ({
      from,
      dir,
    })),
    [
      { from: document.line(3).from, dir: 'auto' },
      { from: document.line(4).from, dir: 'auto' },
    ],
  );
});


test('treats visible ranges as half-open at line boundaries', () => {
  const lines = ['first', 'second', 'third'];
  const document = Text.of(lines);
  const view = createView(lines, [{
    from: document.line(1).from,
    to: document.line(2).from,
  }]);
  const plugin = new AutomaticLineDirectionPlugin(view);

  assert.deepEqual(
    collectDirections(plugin, document.length).map(({ from, dir }) => ({ from, dir })),
    [{ from: document.line(1).from, dir: 'auto' }],
  );
});

test('decorates only requested visible lines in a long document with disjoint ranges', () => {
  const lines = Array.from({ length: 6000 }, (_, index) =>
    index % 2 === 0 ? `السطر العربي ${index}` : `English paragraph ${index}`,
  );
  const document = Text.of(lines);
  const groups = [[101, 120], [3001, 3020], [5981, 6000]];
  const visibleRanges = groups.map(([first, last]) => ({
    from: document.line(first).from,
    to: document.line(last).to,
  }));
  const view = createView(lines, visibleRanges);
  const plugin = new AutomaticLineDirectionPlugin(view);
  const actual = collectDirections(plugin, document.length);

  assert.equal(actual.length, 60);
  assert.deepEqual(
    actual.map(({ from, dir }) => ({ from, dir })),
    groups.flatMap(([first, last]) =>
      Array.from({ length: last - first + 1 }, (_, offset) => ({
        from: document.line(first + offset).from,
        dir: 'auto',
      })),
    ),
  );
  assert.ok(actual.every(item =>
    visibleRanges.some(range => item.from >= range.from && item.from < range.to),
  ));
});

test('keeps the existing decoration set when neither document nor viewport changed', () => {
  const document = Text.of(['unchanged']);
  const view = createView(['unchanged'], [{ from: 0, to: document.length }]);
  const plugin = new AutomaticLineDirectionPlugin(view);
  const previous = plugin.decorations;

  plugin.update({
    docChanged: false,
    viewportChanged: false,
    view,
  });

  assert.strictEqual(plugin.decorations, previous);
});

test('preserves Arabic diacritics, mixed-script numbers and symbols at UTF-16 offsets', () => {
  const fixtures = [
    'السَّلَامُ CodeMirror 6 — ١٢٣ (USD 45.50) 🙂',
    'بِسْمِ اللَّهِ الرَّحْمَٰنِ الرَّحِيمِ — Hello 2026!',
    'English ثم العربية 123٤٥۶ !?@',
    'A🙂ب é ١٢٣ (RTL/LTR)',
  ];

  for (const mixed of fixtures) {
    const lines = [mixed];
    const document = Text.of(lines);
    const view = createView(lines, [{ from: 0, to: document.length }]);
    const plugin = new AutomaticLineDirectionPlugin(view);
    const directions = collectDirections(plugin, document.length);

    assert.equal(document.toString(), mixed);
    assert.equal(document.length, mixed.length);
    assert.deepEqual(
      directions.map(({ from, dir }) => ({ from, dir })),
      [{ from: 0, dir: 'auto' }],
    );

    const emojiStart = mixed.indexOf('🙂');
    if (emojiStart >= 0) {
      assert.equal(document.sliceString(emojiStart, emojiStart + 2), '🙂');
      assert.ok(emojiStart + 2 <= document.length);
    } else {
      assert.equal(document.sliceString(0, document.length), mixed);
    }
  }
});
