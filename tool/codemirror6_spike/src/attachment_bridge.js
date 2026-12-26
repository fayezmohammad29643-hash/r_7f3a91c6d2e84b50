const ID_PATTERN = /^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$/;
const REQUEST_PATTERN = /^attachment-[1-9][0-9]*$/;
const MIME_PATTERN = /^[a-z0-9][a-z0-9!#$&^_.+-]{0,62}\/[a-z0-9][a-z0-9!#$&^_.+-]{0,62}$/;
const MAX_PENDING = 32;
const MAX_SIZE_BYTES = 100 * 1024 * 1024;

/** Correlated attachment requests. Paths and file URLs never cross this API. */
export function createAttachmentBridge({ post, getIdentity, getRevision, dispatch }) {
  let sequence = 0;
  const pending = new Map();
  return {
    request(attachmentId) {
      const identity = getIdentity();
      if (!identity?.editorId || !identity?.documentId || !identity?.sessionId ||
          typeof attachmentId !== 'string' || !ID_PATTERN.test(attachmentId) ||
          pending.size >= MAX_PENDING || sequence >= Number.MAX_SAFE_INTEGER) return false;
      const requestId = `attachment-${++sequence}`;
      const revision = getRevision();
      if (!Number.isSafeInteger(revision) || revision < 0) return false;
      pending.set(requestId, { attachmentId, revision, ...identity });
      if (!post({ type: 'resolveAttachment', requestId, attachmentId, revision })) {
        pending.delete(requestId);
        return false;
      }
      return requestId;
    },
    resolve(payload) {
      if (!payload || typeof payload !== 'object' || Array.isArray(payload)) return false;
      const allowed = new Set(['requestId', 'revision', 'status', 'kind', 'fileName', 'mimeType', 'sizeBytes']);
      if (Object.keys(payload).some(key => !allowed.has(key)) ||
          !REQUEST_PATTERN.test(payload.requestId ?? '') ||
          !Number.isSafeInteger(payload.revision) || payload.revision < 0 ||
          !['available', 'unavailable'].includes(payload.status)) return false;
      const request = pending.get(payload.requestId);
      if (!request) return false;
      pending.delete(payload.requestId);
      const identity = getIdentity();
      if (payload.revision !== request.revision || getRevision() !== request.revision ||
          identity?.editorId !== request.editorId || identity?.documentId !== request.documentId ||
          identity?.sessionId !== request.sessionId) return false;
      const result = { requestId: payload.requestId, revision: payload.revision, status: payload.status };
      if (payload.status === 'available') {
        if (!['image', 'file'].includes(payload.kind) ||
            typeof payload.fileName !== 'string' || payload.fileName.length < 1 ||
            payload.fileName.length > 255 || /[\/\\\x00-\x1f\x7f]/.test(payload.fileName) ||
            typeof payload.mimeType !== 'string' || !MIME_PATTERN.test(payload.mimeType) ||
            (payload.sizeBytes !== undefined && (!Number.isSafeInteger(payload.sizeBytes) ||
              payload.sizeBytes < 0 || payload.sizeBytes > MAX_SIZE_BYTES))) return false;
        result.kind = payload.kind;
        result.fileName = payload.fileName;
        result.mimeType = payload.mimeType;
        if (payload.sizeBytes !== undefined) result.sizeBytes = payload.sizeBytes;
      } else if (Object.keys(payload).some(key => !['requestId', 'revision', 'status'].includes(key))) {
        return false;
      }
      dispatch(result);
      return true;
    },
    clear() { pending.clear(); },
    get pendingCount() { return pending.size; },
  };
}
