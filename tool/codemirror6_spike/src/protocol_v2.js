import { resolveBridgeError } from './error_contract.js';

const MAX_DOCUMENT_BYTES = 2 * 1024 * 1024;
const MAX_EVENT_MESSAGE_BYTES = 1024 * 1024;
const MAX_BRIDGE_MESSAGE_BYTES = MAX_DOCUMENT_BYTES * 6 + 64 * 1024;
const MAX_CHANGES_PER_BATCH = 256;
const MAX_IDENTIFIER_LENGTH = 256;
const MAX_CORRELATION_ID_LENGTH = 64;
const MAX_SAFE_INTEGER = Number.MAX_SAFE_INTEGER;

const EDITOR_TO_HOST = new Set([
  'ready',
  'initialized',
  'changeBatch',
  'selectionChanged',
  'snapshotResponse',
  'error',
  'heartbeat',
]);

const HOST_TO_EDITOR = new Set([
  'initialize',
  'replaceDocument',
  'closeDocument',
  'requestSnapshot',
  'setPresentation',
  'executeCommand',
  'acknowledgeBatch',
  'requestResync',
]);

const EVENT_TYPES = new Set([
  'ready',
  'initialized',
  'changeBatch',
  'selectionChanged',
  'error',
  'heartbeat',
]);

const PRESENTATION_KEYS = [
  'brightness',
  'languageTag',
  'fallbackDirection',
  'fontSize',
  'lineHeight',
  'fontFamily',
  'surface',
  'foreground',
  'muted',
  'accent',
  'border',
  'selectionBackground',
  'activeLineBackground',
  'gutterBackground',
  'gutterForeground',
  'cursor',
  'viewportWidth',
  'viewportHeight',
  'devicePixelRatio',
  'safeAreaTop',
  'safeAreaBottom',
  'keyboardInsetBottom',
  'keyboardVisible',
];

export const NoteEditorProtocolV2 = Object.freeze({
  protocolVersion: 2,
  maxDocumentBytes: MAX_DOCUMENT_BYTES,
  maxEventMessageBytes: MAX_EVENT_MESSAGE_BYTES,
  maxBridgeMessageBytes: MAX_BRIDGE_MESSAGE_BYTES,
  maxChangesPerBatch: MAX_CHANGES_PER_BATCH,
  editorToHostMessages: Object.freeze([...EDITOR_TO_HOST]),
  hostToEditorMessages: Object.freeze([...HOST_TO_EDITOR]),
});

export class NoteEditorProtocolError extends TypeError {
  constructor(code) {
    super(code);
    this.name = 'NoteEditorProtocolError';
    this.code = code;
    this.decision = resolveBridgeError(code);
  }
}

function fail(code) {
  throw new NoteEditorProtocolError(code);
}

function isRecord(value) {
  return value !== null && typeof value === 'object' && !Array.isArray(value);
}

function hasExactKeys(value, required, optional = []) {
  const allowed = new Set([...required, ...optional]);
  return required.every((key) => Object.hasOwn(value, key)) &&
    Object.keys(value).every((key) => allowed.has(key));
}

function isSafeInteger(value) {
  return Number.isSafeInteger(value) && value >= 0;
}

function utf8Length(value) {
  return new TextEncoder().encode(value).length;
}

function isBoundedIdentifier(value, maximum) {
  return typeof value === 'string' &&
    value.length > 0 &&
    value.length <= maximum &&
    ![...value].some((character) => {
      const codePoint = character.codePointAt(0);
      return codePoint <= 0x1f || codePoint === 0x7f;
    });
}

function expectExact(value, required, optional = []) {
  if (!isRecord(value) || !hasExactKeys(value, required, optional)) {
    fail('invalid_payload_shape');
  }
}

function requireInteger(value, code) {
  if (!isSafeInteger(value)) fail(code);
}

function requireNumber(value, minimum, maximum, code) {
  if (typeof value !== 'number' || !Number.isFinite(value) ||
      value < minimum || value > maximum) {
    fail(code);
  }
}

function isWellFormedUtf16(value) {
  for (let index = 0; index < value.length;) {
    const unit = value.charCodeAt(index);
    if (unit >= 0xd800 && unit <= 0xdbff) {
      if (index + 1 >= value.length) return false;
      const next = value.charCodeAt(index + 1);
      if (next < 0xdc00 || next > 0xdfff) return false;
      index += 2;
    } else {
      if (unit >= 0xdc00 && unit <= 0xdfff) return false;
      index += 1;
    }
  }
  return true;
}

function validateChangeRanges(changes) {
  let previousFrom = -1;
  let previousTo = -1;
  for (let index = 0; index < changes.length; index += 1) {
    const { from, to, insert } = changes[index];
    if (to < from) fail('invalid_change_range');
    if (from === to && insert.length === 0) fail('empty_change');
    if (index > 0) {
      if (from < previousFrom) fail('changes_not_sorted');
      if (from === previousFrom) {
        fail('ambiguous_same_position_changes');
      }
      if (from < previousTo) fail('overlapping_changes');
    }
    previousFrom = from;
    previousTo = to;
  }
}

function requireDocument(value) {
  if (typeof value !== 'string' ||
      !isWellFormedUtf16(value) ||
      utf8Length(value) > MAX_DOCUMENT_BYTES) {
    fail('invalid_document');
  }
}

function validatePresentation(value) {
  expectExact(value, PRESENTATION_KEYS);

  if (!['light', 'dark'].includes(value.brightness)) {
    fail('invalid_presentation_brightness');
  }
  if (typeof value.languageTag !== 'string' ||
      value.languageTag.length > 35 ||
      !/^[A-Za-z]{2,8}(?:-[A-Za-z0-9]{1,8})*$/.test(value.languageTag)) {
    fail('invalid_presentation_language');
  }
  if (!['ltr', 'rtl'].includes(value.fallbackDirection)) {
    fail('invalid_presentation_direction');
  }
  if (!['system', 'monospace'].includes(value.fontFamily)) {
    fail('invalid_presentation_font');
  }

  requireNumber(value.fontSize, 12, 32, 'invalid_font_size');
  requireNumber(value.lineHeight, 1.2, 2.2, 'invalid_line_height');

  const colorPattern = /^#[0-9A-Fa-f]{6}$/;
  for (const key of [
    'surface',
    'foreground',
    'muted',
    'accent',
    'border',
    'selectionBackground',
    'activeLineBackground',
    'gutterBackground',
    'gutterForeground',
    'cursor',
  ]) {
    if (typeof value[key] !== 'string' || !colorPattern.test(value[key])) {
      fail('invalid_presentation_color');
    }
  }

  requireNumber(value.viewportWidth, 0, 4096, 'invalid_viewport_width');
  requireNumber(value.viewportHeight, 0, 8192, 'invalid_viewport_height');
  requireNumber(value.devicePixelRatio, 0.5, 8, 'invalid_device_pixel_ratio');
  requireNumber(value.safeAreaTop, 0, 512, 'invalid_safe_area_top');
  requireNumber(value.safeAreaBottom, 0, 512, 'invalid_safe_area_bottom');
  requireNumber(value.keyboardInsetBottom, 0, 2048, 'invalid_keyboard_inset');
  if (typeof value.keyboardVisible !== 'boolean') {
    fail('invalid_keyboard_visibility');
  }
}

function validateCorrelation(message, messageType) {
  const hasRequestId = Object.hasOwn(message, 'requestId');
  const hasBatchId = Object.hasOwn(message, 'batchId');

  if (hasRequestId &&
      !isBoundedIdentifier(message.requestId, MAX_CORRELATION_ID_LENGTH)) {
    fail('invalid_request_id');
  }
  if (hasBatchId &&
      !isBoundedIdentifier(message.batchId, MAX_CORRELATION_ID_LENGTH)) {
    fail('invalid_batch_id');
  }

  if (['changeBatch', 'acknowledgeBatch'].includes(messageType)) {
    if (!hasBatchId || hasRequestId) fail('invalid_batch_correlation');
    return;
  }

  if ([
    'requestSnapshot',
    'snapshotResponse',
    'replaceDocument',
    'executeCommand',
    'requestResync',
  ].includes(messageType)) {
    if (!hasRequestId || hasBatchId) fail('invalid_request_correlation');
    return;
  }

  if (messageType === 'error') {
    if (hasRequestId && hasBatchId) fail('ambiguous_error_correlation');
    return;
  }

  if (hasRequestId || hasBatchId) fail('unexpected_correlation_id');
}

function validatePayload(messageType, payload) {
  switch (messageType) {
    case 'ready':
    case 'closeDocument':
    case 'requestSnapshot':
      expectExact(payload, []);
      return;
    case 'initialize':
      expectExact(payload, ['revision', 'document', 'presentation']);
      requireInteger(payload.revision, 'invalid_revision');
      requireDocument(payload.document);
      validatePresentation(payload.presentation);
      return;
    case 'initialized':
      expectExact(
        payload,
        ['revision'],
        ['jsHeapUsedBytes', 'jsHeapTotalBytes'],
      );
      requireInteger(payload.revision, 'invalid_revision');
      for (const key of ['jsHeapUsedBytes', 'jsHeapTotalBytes']) {
        if (Object.hasOwn(payload, key) && payload[key] !== null) {
          requireInteger(payload[key], 'invalid_runtime_metric');
        }
      }
      return;
    case 'changeBatch':
      expectExact(payload, ['baseRevision', 'revision', 'changes']);
      requireInteger(payload.baseRevision, 'invalid_base_revision');
      requireInteger(payload.revision, 'invalid_revision');
      if (payload.baseRevision >= MAX_SAFE_INTEGER ||
          payload.revision !== payload.baseRevision + 1) {
        fail('invalid_revision_transition');
      }
      if (!Array.isArray(payload.changes) ||
          payload.changes.length < 1 ||
          payload.changes.length > MAX_CHANGES_PER_BATCH) {
        fail('invalid_changes');
      }
      for (const change of payload.changes) {
        expectExact(change, ['from', 'to', 'insert']);
        requireInteger(change.from, 'invalid_change_from');
        requireInteger(change.to, 'invalid_change_to');
        if (typeof change.insert !== 'string' ||
            !isWellFormedUtf16(change.insert) ||
            utf8Length(change.insert) > MAX_DOCUMENT_BYTES) {
          fail('invalid_change_insert');
        }
      }
      validateChangeRanges(payload.changes);
      return;
    case 'selectionChanged':
      expectExact(payload, ['revision', 'anchor', 'head', 'hasFocus']);
      requireInteger(payload.revision, 'invalid_revision');
      requireInteger(payload.anchor, 'invalid_selection_anchor');
      requireInteger(payload.head, 'invalid_selection_head');
      if (typeof payload.hasFocus !== 'boolean') {
        fail('invalid_selection_focus');
      }
      return;
    case 'snapshotResponse':
      expectExact(payload, ['revision', 'document', 'checksum', 'selection']);
      requireInteger(payload.revision, 'invalid_revision');
      requireDocument(payload.document);
      if (typeof payload.checksum !== 'string' ||
          !/^[a-f0-9]{64}$/.test(payload.checksum)) {
        fail('invalid_checksum');
      }
      expectExact(payload.selection, ['anchor', 'head']);
      requireInteger(
        payload.selection.anchor,
        'invalid_snapshot_selection_anchor',
      );
      requireInteger(
        payload.selection.head,
        'invalid_snapshot_selection_head',
      );
      return;
    case 'acknowledgeBatch':
      expectExact(payload, ['acceptedRevision']);
      requireInteger(payload.acceptedRevision, 'invalid_accepted_revision');
      return;
    case 'requestResync':
      expectExact(payload, ['expectedRevision', 'observedRevision', 'reason']);
      requireInteger(payload.expectedRevision, 'invalid_expected_revision');
      requireInteger(payload.observedRevision, 'invalid_observed_revision');
      if (![
        'revision_gap',
        'invalid_batch',
        'checksum_mismatch',
        'queue_overflow',
      ].includes(payload.reason)) {
        fail('invalid_resync_reason');
      }
      return;
    case 'replaceDocument':
      expectExact(payload, ['expectedRevision', 'document', 'selection']);
      requireInteger(payload.expectedRevision, 'invalid_expected_revision');
      requireDocument(payload.document);
      expectExact(payload.selection, ['anchor', 'head']);
      requireInteger(
        payload.selection.anchor,
        'invalid_replace_selection_anchor',
      );
      requireInteger(
        payload.selection.head,
        'invalid_replace_selection_head',
      );
      return;
    case 'setPresentation':
      expectExact(payload, ['presentation']);
      validatePresentation(payload.presentation);
      return;
    case 'executeCommand':
      expectExact(payload, ['name']);
      if (!['selectAll', 'focus', 'blur'].includes(payload.name)) {
        fail('unsupported_command');
      }
      return;
    case 'error':
      expectExact(payload, ['code', 'retryable']);
      if (typeof payload.code !== 'string' ||
          !/^[a-z][a-z0-9_]{0,63}$/.test(payload.code) ||
          typeof payload.retryable !== 'boolean') {
        fail('invalid_error_payload');
      }
      return;
    case 'heartbeat':
      expectExact(payload, ['revision', 'monotonicMilliseconds']);
      requireInteger(payload.revision, 'invalid_revision');
      requireInteger(
        payload.monotonicMilliseconds,
        'invalid_heartbeat_timestamp',
      );
      return;
    default:
      fail('unsupported_message_type');
  }
}

/**
 * Editor-originated messages carry a per-page-generation sequence (ready=0).
 * Host-to-editor commands omit it; it is distinct from document revision.
 */
export function validateProtocolMessage(message, { direction } = {}) {
  if (!isRecord(message)) fail('invalid_envelope');
  const required = [
    'protocolVersion',
    'messageType',
    'documentId',
    'sessionId',
    'editorId',
    'payload',
  ];
  if (EDITOR_TO_HOST.has(message.messageType)) required.push('sequence');
  if (!hasExactKeys(message, required, ['requestId', 'batchId', 'sequence'])) {
    fail('invalid_envelope_shape');
  }
  if (message.protocolVersion !== 2) fail('protocol_mismatch');

  const messageType = message.messageType;
  if (typeof messageType !== 'string' ||
      (!EDITOR_TO_HOST.has(messageType) && !HOST_TO_EDITOR.has(messageType))) {
    fail('unknown_message_type');
  }

  const expectedDirection = EDITOR_TO_HOST.has(messageType)
    ? 'editorToHost'
    : 'hostToEditor';
  if (direction !== expectedDirection) fail('message_direction_mismatch');
  if (expectedDirection === 'editorToHost') {
    requireInteger(message.sequence, 'invalid_sequence');
  } else if (Object.hasOwn(message, 'sequence')) {
    fail('unexpected_sequence');
  }

  if (messageType === 'ready') {
    if (message.documentId !== null ||
        message.sessionId !== null ||
        message.editorId !== null) {
      fail('ready_must_be_unbound');
    }
  } else {
    for (const key of ['documentId', 'sessionId', 'editorId']) {
      if (!isBoundedIdentifier(message[key], MAX_IDENTIFIER_LENGTH)) {
        fail('invalid_message_identity');
      }
    }
  }

  validateCorrelation(message, messageType);
  if (EVENT_TYPES.has(messageType) &&
      utf8Length(JSON.stringify(message)) > MAX_EVENT_MESSAGE_BYTES) {
    fail('event_message_too_large');
  }
  if (!isRecord(message.payload)) fail('invalid_payload');
  validatePayload(messageType, message.payload);
  return message;
}

export function decodeProtocolMessage(raw, { direction } = {}) {
  if (typeof raw !== 'string') fail('invalid_message_text');
  if (utf8Length(raw) > MAX_BRIDGE_MESSAGE_BYTES) fail('message_too_large');

  let decoded;
  try {
    decoded = JSON.parse(raw);
  } catch {
    fail('invalid_json');
  }

  if (isRecord(decoded) &&
      EVENT_TYPES.has(decoded.messageType) &&
      utf8Length(raw) > MAX_EVENT_MESSAGE_BYTES) {
    fail('event_message_too_large');
  }
  return validateProtocolMessage(decoded, { direction });
}
