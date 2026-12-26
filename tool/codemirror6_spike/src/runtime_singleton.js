export const OBSERVANT_RUNTIME_KEY = '__observantCodeMirrorRuntime';

export function ensureSingletonRuntime(target, protocolVersion, createApi) {
  const existing = target[OBSERVANT_RUNTIME_KEY];
  if (
    existing &&
    existing.protocolVersion === protocolVersion &&
    existing.api
  ) {
    return { api: existing.api, created: false };
  }

  if (existing?.api && typeof existing.api.disposeEditor === 'function') {
    existing.api.disposeEditor();
  }

  const api = createApi();
  target[OBSERVANT_RUNTIME_KEY] = { protocolVersion, api };
  return { api, created: true };
}
