import { EditorState } from '@codemirror/state';
import { serializeCodeMirrorChanges } from './changes_v2.js';

export const DEFAULT_MAX_EDITOR_DOCUMENT_BYTES = 2 * 1024 * 1024;
const MAX_SAFE_REVISION = Number.MAX_SAFE_INTEGER;

export const DOCUMENT_CHANGE_FAILURE_CODES = Object.freeze([
  'invalid_max_document_bytes',
  'invalid_document',
  'malformed_utf16',
  'document_too_large',
  'invalid_change_transaction',
  'revision_exhausted',
  'invalid_base_document_size',
  'empty_changes',
  'invalid_change_range',
  'invalid_change_order',
  'split_surrogate_pair',
  'transaction_length_mismatch',
  'invalid_result_document_size',
  'invalid_document_change_filter',
  'change_serialization_failed',
  'unexpected_exception',
]);
const documentChangeFailureCodeSet = new Set(DOCUMENT_CHANGE_FAILURE_CODES);

/** Returns only a stable allowlisted code; never forwards exception text or stacks. */
export function getDocumentChangeFailureCode(error) {
  try {
    const code = error && typeof error === 'object' ? error.code : null;
    return typeof code === 'string' && documentChangeFailureCodeSet.has(code)
      ? code
      : 'unexpected_exception';
  } catch {
    return 'unexpected_exception';
  }
}
const utf8Encoder = new TextEncoder();

function fail(code) {
  const error = new TypeError(code);
  error.code = code;
  throw error;
}

function isSafeRevision(value) {
  return Number.isSafeInteger(value) && value >= 0;
}

function isHighSurrogate(unit) {
  return unit >= 0xd800 && unit <= 0xdbff;
}

function isLowSurrogate(unit) {
  return unit >= 0xdc00 && unit <= 0xdfff;
}

function isWellFormedUtf16(value) {
  for (let index = 0; index < value.length;) {
    const unit = value.charCodeAt(index);
    if (isHighSurrogate(unit)) {
      if (index + 1 >= value.length || !isLowSurrogate(value.charCodeAt(index + 1))) {
        return false;
      }
      index += 2;
      continue;
    }
    if (isLowSurrogate(unit)) return false;
    index += 1;
  }
  return true;
}

function splitsSurrogatePair(value, offset) {
  return offset > 0 && offset < value.length &&
    isHighSurrogate(value.charCodeAt(offset - 1)) &&
    isLowSurrogate(value.charCodeAt(offset));
}

function splitsTextSurrogatePair(document, offset) {
  if (offset <= 0 || offset >= document.length) return false;
  const boundary = document.sliceString(offset - 1, offset + 1);
  return boundary.length === 2 &&
    isHighSurrogate(boundary.charCodeAt(0)) &&
    isLowSurrogate(boundary.charCodeAt(1));
}

function assertDocumentLimit(maxDocumentBytes) {
  if (!Number.isSafeInteger(maxDocumentBytes) || maxDocumentBytes < 0) {
    fail('invalid_max_document_bytes');
  }
}

/** Full measurement is reserved for opening/recovery; edits use incremental ranges. */
export function measureDocumentUtf8Bytes(
  document,
  { maxDocumentBytes = DEFAULT_MAX_EDITOR_DOCUMENT_BYTES } = {},
) {
  if (typeof document !== 'string') fail('invalid_document');
  assertDocumentLimit(maxDocumentBytes);
  if (!isWellFormedUtf16(document)) fail('malformed_utf16');
  const bytes = utf8Encoder.encode(document).length;
  if (bytes > maxDocumentBytes) fail('document_too_large');
  return bytes;
}

/**
 * Serialize one transaction against its immutable start document.
 * The wire message deliberately contains only ranges, never a full document.
 */
export function createDocumentChangeBatch({
  changeSet,
  baseDocument,
  nextDocument,
  baseRevision,
  baseDocumentUtf8ByteLength,
  maxDocumentBytes = DEFAULT_MAX_EDITOR_DOCUMENT_BYTES,
}) {
  assertDocumentLimit(maxDocumentBytes);
  if (!changeSet ||
      typeof changeSet.iterChanges !== 'function' ||
      !Number.isSafeInteger(changeSet.length) ||
      !baseDocument ||
      typeof baseDocument.length !== 'number' ||
      typeof baseDocument.sliceString !== 'function' ||
      !nextDocument ||
      typeof nextDocument.length !== 'number' ||
      changeSet.length !== baseDocument.length) {
    fail('invalid_change_transaction');
  }
  if (!isSafeRevision(baseRevision) || baseRevision >= MAX_SAFE_REVISION) {
    fail('revision_exhausted');
  }
  if (!Number.isSafeInteger(baseDocumentUtf8ByteLength) ||
      baseDocumentUtf8ByteLength < 0 ||
      baseDocumentUtf8ByteLength > maxDocumentBytes) {
    fail('invalid_base_document_size');
  }

  let changes;
  try {
    changes = serializeCodeMirrorChanges(changeSet);
  } catch {
    // Serialization is a distinct failure stage. Do not expose the original
    // exception message: it may contain document text or implementation data.
    fail('change_serialization_failed');
  }
  if (changes.length === 0) fail('empty_changes');

  let resultUtf16Length = baseDocument.length;
  let deletedUtf8Bytes = 0;
  let insertedUtf8Bytes = 0;
  let previousFrom = -1;
  let previousTo = -1;

  for (let index = 0; index < changes.length; index += 1) {
    const change = changes[index];
    const { from, to, insert } = change;
    if (!Number.isSafeInteger(from) ||
        !Number.isSafeInteger(to) ||
        from < 0 ||
        to < from ||
        to > baseDocument.length) {
      fail('invalid_change_range');
    }
    if (index > 0 &&
        (from < previousFrom || from === previousFrom || from < previousTo)) {
      fail('invalid_change_order');
    }
    if (splitsTextSurrogatePair(baseDocument, from) ||
        splitsTextSurrogatePair(baseDocument, to)) {
      fail('split_surrogate_pair');
    }
    if (typeof insert !== 'string' || !isWellFormedUtf16(insert)) {
      fail('malformed_utf16');
    }

    const removed = baseDocument.sliceString(from, to);
    if (!isWellFormedUtf16(removed)) fail('malformed_utf16');
    deletedUtf8Bytes += utf8Encoder.encode(removed).length;
    insertedUtf8Bytes += utf8Encoder.encode(insert).length;
    resultUtf16Length += insert.length - (to - from);
    previousFrom = from;
    previousTo = to;
  }

  if (!Number.isSafeInteger(resultUtf16Length) ||
      resultUtf16Length < 0 ||
      resultUtf16Length !== nextDocument.length) {
    fail('transaction_length_mismatch');
  }

  const resultUtf8ByteLength =
    baseDocumentUtf8ByteLength - deletedUtf8Bytes + insertedUtf8Bytes;
  if (!Number.isSafeInteger(resultUtf8ByteLength) || resultUtf8ByteLength < 0) {
    fail('invalid_result_document_size');
  }
  if (resultUtf8ByteLength > maxDocumentBytes) fail('document_too_large');

  const sequence = baseRevision + 1;
  return Object.freeze({
    message: Object.freeze({
      type: 'change',
      sequence,
      baseRevision,
      changes,
    }),
    documentUtf8ByteLength: resultUtf8ByteLength,
  });
}

/** Reject oversized edits before they enter the live EditorState. */
export function createDocumentChangeFilter({
  getRevision,
  getDocumentUtf8ByteLength,
  maxDocumentBytes = DEFAULT_MAX_EDITOR_DOCUMENT_BYTES,
  onReject = null,
}) {
  if (typeof getRevision !== 'function' ||
      typeof getDocumentUtf8ByteLength !== 'function' ||
      (onReject !== null && typeof onReject !== 'function')) {
    throw new TypeError('invalid_document_change_filter');
  }
  assertDocumentLimit(maxDocumentBytes);

  return EditorState.changeFilter.of((transaction) => {
    if (!transaction.docChanged) return true;
    try {
      createDocumentChangeBatch({
        changeSet: transaction.changes,
        baseDocument: transaction.startState.doc,
        nextDocument: transaction.newDoc,
        baseRevision: getRevision(),
        baseDocumentUtf8ByteLength: getDocumentUtf8ByteLength(
          transaction.startState.doc,
        ),
        maxDocumentBytes,
      });
      return true;
    } catch (error) {
      try {
        onReject?.(getDocumentChangeFailureCode(error));
      } catch {
        // Diagnostic code must not make the filter fail open.
      }
      return false;
    }
  });
}

function hasExactKeys(value, expected) {
  if (!value || typeof value !== 'object' || Array.isArray(value)) return false;
  const keys = Object.keys(value);
  return keys.length === expected.length &&
    expected.every(key => Object.hasOwn(value, key));
}

function isSafeSelectionOffset(document, offset) {
  return Number.isSafeInteger(offset) &&
    offset >= 0 &&
    offset <= document.length &&
    !splitsSurrogatePair(document, offset);
}

/**
 * Apply one Flutter-originated replacement as a normal editor transaction.
 * expectedRevision is a compare-and-swap precondition against the live state.
 */
export function applyExternalDocumentReplacement({
  view,
  payload,
  currentRevision,
  currentEditorId,
  currentDocumentId,
  currentSessionId,
  maxDocumentBytes = DEFAULT_MAX_EDITOR_DOCUMENT_BYTES,
}) {
  assertDocumentLimit(maxDocumentBytes);
  if (!view || !view.state || typeof view.dispatch !== 'function') {
    fail('editor_view_unavailable');
  }
  if (!isSafeRevision(currentRevision)) fail('invalid_current_revision');
  if (typeof currentEditorId !== 'string' ||
      typeof currentDocumentId !== 'string' ||
      typeof currentSessionId !== 'string' ||
      !hasExactKeys(payload, [
        'expectedRevision',
        'editorId',
        'documentId',
        'sessionId',
        'document',
        'selection',
      ]) ||
      !isSafeRevision(payload.expectedRevision) ||
      typeof payload.editorId !== 'string' ||
      typeof payload.documentId !== 'string' ||
      typeof payload.sessionId !== 'string' ||
      typeof payload.document !== 'string' ||
      !hasExactKeys(payload.selection, ['anchor', 'head'])) {
    fail('invalid_replace_document_payload');
  }

  // Identity and revision are both compare-and-swap preconditions. A delayed
  // command may execute after a different document session has opened.
  if (payload.editorId !== currentEditorId ||
      payload.documentId !== currentDocumentId ||
      payload.sessionId !== currentSessionId ||
      payload.expectedRevision !== currentRevision) {
    return false;
  }

  measureDocumentUtf8Bytes(payload.document, { maxDocumentBytes });
  const { anchor, head } = payload.selection;
  if (!isSafeSelectionOffset(payload.document, anchor) ||
      !isSafeSelectionOffset(payload.document, head)) {
    fail('invalid_selection');
  }

  const startDocument = view.state.doc;
  const currentDocument = startDocument.toString();
  const documentChanged = currentDocument !== payload.document;
  const currentSelection = view.state.selection.main;
  const selectionChanged =
    currentSelection.anchor !== anchor || currentSelection.head !== head;

  if (!documentChanged && !selectionChanged) return true;
  if (documentChanged && currentRevision >= MAX_SAFE_REVISION) {
    fail('revision_exhausted');
  }

  view.dispatch({
    ...(documentChanged
      ? {
          changes: {
            from: 0,
            to: startDocument.length,
            insert: payload.document,
          },
        }
      : {}),
    selection: { anchor, head },
    scrollIntoView: true,
  });

  // A CodeMirror change filter may reject a dispatched transaction.
  return view.state.doc.toString() === payload.document &&
    view.state.selection.main.anchor === anchor &&
    view.state.selection.main.head === head;
}
