/**
 * Normalizes only platform line endings for text pasted into the Markdown
 * source buffer. The rest of the clipboard payload is intentionally opaque:
 * no trimming, HTML parsing, Markdown rewriting, or Unicode normalization.
 */
export function normalizeClipboardInput(text) {
  if (typeof text !== 'string') {
    throw new TypeError('clipboard_text_must_be_string');
  }
  return text.replace(/\r\n?/g, '\n');
}
