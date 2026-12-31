import { MERMAID_RUNTIME_VERSION } from './mermaid_runtime_version.js';

const EXPECTED_VERSION = MERMAID_RUNTIME_VERSION;
const RUNTIME_GLOBAL = 'ObservantMermaidRuntime';
const RUNTIME_ASSET = 'generated/mermaid.runtime.js';
const DEFAULT_QA_ENABLED =
  typeof __OBSERVANT_MERMAID_QA__ !== 'undefined' &&
  __OBSERVANT_MERMAID_QA__ === true;

function isValidRuntime(runtime) {
  return runtime !== null &&
    typeof runtime === 'object' &&
    runtime.version === EXPECTED_VERSION &&
    typeof runtime.render === 'function';
}

/**
 * Creates a same-origin loader for the separately bundled Mermaid runtime.
 * The loader itself is tiny and lives in the editor bundle; the Mermaid
 * renderer is not requested until a visible Mermaid fence is encountered.
 */
export function createMermaidRuntimeLoader({
  getDocument = () => globalThis.document,
  getWindow = () => globalThis.window,
  qaEnabled = DEFAULT_QA_ENABLED,
} = {}) {
  let pending = null;

  return function ensureMermaidRuntime() {
    const documentRef = getDocument();
    const windowRef = getWindow();
    if (!documentRef || !windowRef || !documentRef.head ||
        typeof documentRef.createElement !== 'function' ||
        typeof documentRef.baseURI !== 'string') {
      return Promise.reject(new Error('mermaid_runtime_environment_unavailable'));
    }

    const existing = windowRef[RUNTIME_GLOBAL];
    if (existing !== undefined) {
      return isValidRuntime(existing)
        ? Promise.resolve(existing)
        : Promise.reject(new Error('mermaid_runtime_api_invalid'));
    }
    if (pending) return pending;
    if (qaEnabled && windowRef.__OBSERVANT_QA_FAIL_MERMAID_RUNTIME__ === true) {
      delete windowRef.__OBSERVANT_QA_FAIL_MERMAID_RUNTIME__;
      pending = Promise.reject(new Error('mermaid_runtime_qa_failure'));
      pending.catch(() => {
        pending = null;
      });
      return pending;
    }

    pending = new Promise((resolve, reject) => {
      const script = documentRef.createElement('script');
      script.async = true;
      script.src = new URL(RUNTIME_ASSET, documentRef.baseURI).href;
      script.setAttribute('data-observant-runtime', 'mermaid');
      script.onload = () => {
        const runtime = windowRef[RUNTIME_GLOBAL];
        if (!isValidRuntime(runtime)) {
          script.remove();
          pending = null;
          reject(new Error('mermaid_runtime_api_invalid'));
          return;
        }
        resolve(runtime);
      };
      script.onerror = () => {
        script.remove();
        pending = null;
        reject(new Error('mermaid_runtime_load_failed'));
      };
      documentRef.head.appendChild(script);
    });

    return pending;
  };
}

export const ensureMermaidRuntime = createMermaidRuntimeLoader();
