// Keep the initialized handshake aligned with WebViewNoteEditorHost's exact
// protocol allowlist. Rich runtime diagnostics remain available to explicit
// diagnostic APIs and must never be spread into this control-plane message.
export function createInitializedMessage(sequence, diagnostics = {}) {
  const message = {
    type: 'initialized',
    sequence,
  };

  for (const key of ['jsHeapUsedBytes', 'jsHeapTotalBytes']) {
    const value = diagnostics[key];
    if (value === null || Number.isSafeInteger(value) && value >= 0) {
      message[key] = value;
    }
  }

  return message;
}
