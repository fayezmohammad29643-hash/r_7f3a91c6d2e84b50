const MAX_CHANGES_PER_BATCH = 256;
const DEFAULT_MAX_DOCUMENT_BYTES = 2 * 1024 * 1024;
const MAX_SAFE_OFFSET = Number.MAX_SAFE_INTEGER;
const utf8Encoder = new TextEncoder();

export class NoteEditorChangeError extends TypeError {
  constructor(code) {
    super(code);
    this.name = 'NoteEditorChangeError';
    this.code = code;
  }
}

function fail(code) {
  throw new NoteEditorChangeError(code);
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
      if (index + 1 >= value.length ||
          !isLowSurrogate(value.charCodeAt(index + 1))) {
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

function utf8ByteLength(value) {
  return utf8Encoder.encode(value).length;
}

function validateChangeRanges(changes) {
  if (!Array.isArray(changes) || changes.length === 0) {
    fail('empty_changes');
  }
  if (changes.length > MAX_CHANGES_PER_BATCH) {
    fail('too_many_changes');
  }

  let previousFrom = -1;
  let previousTo = -1;

  for (let index = 0; index < changes.length; index += 1) {
    const change = changes[index];
    if (change === null || typeof change !== 'object' ||
        Array.isArray(change)) {
      fail('invalid_change');
    }
    const keys = Object.keys(change);
    if (keys.length !== 3 ||
        !Object.hasOwn(change, 'from') ||
        !Object.hasOwn(change, 'to') ||
        !Object.hasOwn(change, 'insert')) {
      fail('invalid_change_shape');
    }

    const { from, to, insert } = change;
    if (!Number.isSafeInteger(from) || from < 0 ||
        !Number.isSafeInteger(to) || to < 0 ||
        to < from || from > MAX_SAFE_OFFSET || to > MAX_SAFE_OFFSET) {
      fail('invalid_change_range');
    }
    if (typeof insert !== 'string') fail('invalid_change_insert');

    if (index > 0) {
      if (from < previousFrom) fail('changes_not_sorted');
      if (from === previousFrom) {
        fail('ambiguous_same_position_changes');
      }
      if (from < previousTo) fail('overlapping_changes');
    }
    if (from === to && insert.length === 0) fail('empty_change');

    previousFrom = from;
    previousTo = to;
  }
}

/**
 * Serialize CodeMirror's ChangeSet using the old/base document coordinates.
 * ChangeSet.iterChanges reports fromA/toA against that one source document.
 */
export function serializeCodeMirrorChanges(changeSet) {
  if (changeSet === null || typeof changeSet !== 'object' ||
      typeof changeSet.iterChanges !== 'function') {
    fail('invalid_change_set');
  }

  const changes = [];
  changeSet.iterChanges((fromA, toA, _fromB, _toB, inserted) => {
    changes.push({
      from: fromA,
      to: toA,
      insert: inserted.toString(),
    });
  }, true);
  validateChangeRanges(changes);
  return Object.freeze(changes.map((change) => Object.freeze(change)));
}

/**
 * Atomically apply all ranges against the same immutable UTF-16 base text.
 * The ranges are not translated after an earlier insertion or deletion.
 */
export function applyNoteEditorChanges(
  baseDocument,
  changes,
  { maxDocumentBytes = DEFAULT_MAX_DOCUMENT_BYTES } = {},
) {
  if (typeof baseDocument !== 'string') fail('invalid_document');
  if (!Number.isSafeInteger(maxDocumentBytes) || maxDocumentBytes < 0) {
    fail('invalid_max_document_bytes');
  }
  if (!isWellFormedUtf16(baseDocument)) fail('malformed_utf16');

  const baseByteLength = utf8ByteLength(baseDocument);
  if (baseByteLength > maxDocumentBytes) fail('document_too_large');

  validateChangeRanges(changes);

  let previousFrom = -1;
  let previousTo = -1;
  let resultUtf16Length = baseDocument.length;
  let deletedByteLength = 0;
  let insertedByteLength = 0;

  for (let index = 0; index < changes.length; index += 1) {
    const change = changes[index];
    const { from, to, insert } = change;

    if (to > baseDocument.length) fail('change_out_of_bounds');
    if (index > 0 && from < previousFrom) fail('changes_not_sorted');
    if (index > 0 && from === previousFrom) {
      fail('ambiguous_same_position_changes');
    }
    if (index > 0 && from < previousTo) fail('overlapping_changes');

    if (splitsSurrogatePair(baseDocument, from) ||
        splitsSurrogatePair(baseDocument, to)) {
      fail('split_surrogate_pair');
    }
    if (!isWellFormedUtf16(insert)) fail('malformed_utf16');

    deletedByteLength += utf8ByteLength(baseDocument.slice(from, to));
    insertedByteLength += utf8ByteLength(insert);
    resultUtf16Length += insert.length - (to - from);

    previousFrom = from;
    previousTo = to;
  }

  const resultByteLength =
    baseByteLength - deletedByteLength + insertedByteLength;
  if (resultByteLength < 0 || resultByteLength > maxDocumentBytes) {
    fail('result_too_large');
  }
  if (!Number.isSafeInteger(resultUtf16Length) || resultUtf16Length < 0) {
    fail('result_length_out_of_range');
  }

  const pieces = [];
  let cursor = 0;
  for (const change of changes) {
    pieces.push(baseDocument.slice(cursor, change.from));
    pieces.push(change.insert);
    cursor = change.to;
  }
  pieces.push(baseDocument.slice(cursor));
  const document = pieces.join('');

  const actualByteLength = utf8ByteLength(document);
  if (document.length !== resultUtf16Length ||
      actualByteLength !== resultByteLength) {
    fail('result_length_mismatch');
  }

  return Object.freeze({
    document,
    utf16Length: document.length,
    utf8ByteLength: actualByteLength,
  });
}

/** SHA-256 over the exact UTF-8 bytes; no normalization is performed. */
export async function sha256Utf8(value, cryptoProvider = globalThis.crypto) {
  if (typeof value !== 'string' || !isWellFormedUtf16(value)) {
    fail('malformed_utf16');
  }
  if (typeof cryptoProvider?.subtle?.digest !== 'function') {
    fail('checksum_unavailable');
  }

  const digest = await cryptoProvider.subtle.digest(
    'SHA-256',
    utf8Encoder.encode(value),
  );
  return [...new Uint8Array(digest)]
    .map((byte) => byte.toString(16).padStart(2, '0'))
    .join('');
}

export async function applyNoteEditorChangesWithChecksum(
  baseDocument,
  changes,
  options = {},
) {
  const result = applyNoteEditorChanges(baseDocument, changes, options);
  const checksum = await sha256Utf8(
    result.document,
    options.cryptoProvider ?? globalThis.crypto,
  );
  return Object.freeze({ ...result, sha256: checksum });
}
