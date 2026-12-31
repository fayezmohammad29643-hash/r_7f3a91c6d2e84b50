import assert from 'node:assert/strict';
import test from 'node:test';

import { createMermaidRuntimeLoader } from './mermaid_runtime_loader.js';
import { MERMAID_RUNTIME_VERSION } from './mermaid_runtime_version.js';

function fakeEnvironment() {
  const scripts = [];
  const windowRef = {};
  const documentRef = {
    baseURI: 'https://flutter-asset/assets/notes_editor/codemirror6/index.html',
    createElement(tagName) {
      return {
        tagName,
        async: false,
        src: '',
        attributes: {},
        setAttribute(name, value) { this.attributes[name] = value; },
        remove() { this.removed = true; },
      };
    },
    head: {
      appendChild(script) { scripts.push(script); },
    },
  };
  return { documentRef, windowRef, scripts };
}

test('loads Mermaid from the exact same-origin local asset only on demand', async () => {
  const environment = fakeEnvironment();
  const ensure = createMermaidRuntimeLoader({
    getDocument: () => environment.documentRef,
    getWindow: () => environment.windowRef,
  });

  assert.equal(environment.scripts.length, 0);
  const first = ensure();
  const second = ensure();
  assert.strictEqual(first, second);
  assert.equal(environment.scripts.length, 1);

  const script = environment.scripts[0];
  assert.equal(script.src,
    'https://flutter-asset/assets/notes_editor/codemirror6/generated/mermaid.runtime.js');
  assert.equal(script.async, true);
  assert.equal(script.attributes['data-observant-runtime'], 'mermaid');

  const runtime = { version: MERMAID_RUNTIME_VERSION, render() {} };
  environment.windowRef.ObservantMermaidRuntime = runtime;
  script.onload();
  assert.strictEqual(await first, runtime);
});

test('reuses an already loaded compatible runtime without inserting a script', async () => {
  const environment = fakeEnvironment();
  const runtime = { version: MERMAID_RUNTIME_VERSION, render() {} };
  environment.windowRef.ObservantMermaidRuntime = runtime;
  const ensure = createMermaidRuntimeLoader({
    getDocument: () => environment.documentRef,
    getWindow: () => environment.windowRef,
  });

  assert.strictEqual(await ensure(), runtime);
  assert.equal(environment.scripts.length, 0);
});

test('rejects a runtime with an unexpected version or API shape', async () => {
  const environment = fakeEnvironment();
  environment.windowRef.ObservantMermaidRuntime = { version: '11.0.0', render() {} };
  const ensure = createMermaidRuntimeLoader({
    getDocument: () => environment.documentRef,
    getWindow: () => environment.windowRef,
  });

  await assert.rejects(ensure(), /mermaid_runtime_api_invalid/);
  assert.equal(environment.scripts.length, 0);
});

test('QA-only failure injection rejects the shared request without fetching the runtime', async () => {
  const environment = fakeEnvironment();
  environment.windowRef.__OBSERVANT_QA_FAIL_MERMAID_RUNTIME__ = true;
  const ensure = createMermaidRuntimeLoader({
    qaEnabled: true,
    getDocument: () => environment.documentRef,
    getWindow: () => environment.windowRef,
  });

  const first = ensure();
  const second = ensure();
  assert.strictEqual(first, second);
  await assert.rejects(first, /mermaid_runtime_qa_failure/);
  await assert.rejects(second, /mermaid_runtime_qa_failure/);
  assert.equal(environment.scripts.length, 0);
  assert.equal(environment.windowRef.__OBSERVANT_QA_FAIL_MERMAID_RUNTIME__, undefined);
});

test('normal builds ignore the QA failure switch and load the verified local runtime', async () => {
  const environment = fakeEnvironment();
  environment.windowRef.__OBSERVANT_QA_FAIL_MERMAID_RUNTIME__ = true;
  const ensure = createMermaidRuntimeLoader({
    qaEnabled: false,
    getDocument: () => environment.documentRef,
    getWindow: () => environment.windowRef,
  });

  const pending = ensure();
  assert.equal(environment.scripts.length, 1);
  const runtime = { version: MERMAID_RUNTIME_VERSION, render() {} };
  environment.windowRef.ObservantMermaidRuntime = runtime;
  environment.scripts[0].onload();
  assert.strictEqual(await pending, runtime);
});

test('cleans up a failed local script request and permits a later retry', async () => {
  const environment = fakeEnvironment();
  const ensure = createMermaidRuntimeLoader({
    getDocument: () => environment.documentRef,
    getWindow: () => environment.windowRef,
  });

  const failed = ensure();
  const firstScript = environment.scripts[0];
  firstScript.onerror();
  await assert.rejects(failed, /mermaid_runtime_load_failed/);
  assert.equal(firstScript.removed, true);

  const retry = ensure();
  assert.equal(environment.scripts.length, 2);
  const runtime = { version: MERMAID_RUNTIME_VERSION, render() {} };
  environment.windowRef.ObservantMermaidRuntime = runtime;
  environment.scripts[1].onload();
  assert.strictEqual(await retry, runtime);
});
