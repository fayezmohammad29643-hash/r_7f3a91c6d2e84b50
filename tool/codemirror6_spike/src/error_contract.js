const PROTOCOL_MISMATCH = Object.freeze({
  canonicalCode: 'protocol_mismatch',
  category: 'protocolMismatch',
  action: 'recreatePage',
});

const CATALOG = Object.freeze({
  "protocol_mismatch": Object.freeze({
    canonicalCode: "protocol_mismatch",
    category: "protocolMismatch",
    action: "recreatePage",
  }),
  "invalid_bridge_envelope": Object.freeze({
    canonicalCode: "protocol_mismatch",
    category: "protocolMismatch",
    action: "recreatePage",
  }),
  "invalid_envelope": Object.freeze({
    canonicalCode: "protocol_mismatch",
    category: "protocolMismatch",
    action: "recreatePage",
  }),
  "invalid_envelope_shape": Object.freeze({
    canonicalCode: "protocol_mismatch",
    category: "protocolMismatch",
    action: "recreatePage",
  }),
  "invalid_json": Object.freeze({
    canonicalCode: "protocol_mismatch",
    category: "protocolMismatch",
    action: "recreatePage",
  }),
  "invalid_message_text": Object.freeze({
    canonicalCode: "protocol_mismatch",
    category: "protocolMismatch",
    action: "recreatePage",
  }),
  "invalid_payload": Object.freeze({
    canonicalCode: "protocol_mismatch",
    category: "protocolMismatch",
    action: "recreatePage",
  }),
  "invalid_payload_shape": Object.freeze({
    canonicalCode: "protocol_mismatch",
    category: "protocolMismatch",
    action: "recreatePage",
  }),
  "invalid_message_identity": Object.freeze({
    canonicalCode: "protocol_mismatch",
    category: "protocolMismatch",
    action: "recreatePage",
  }),
  "message_direction_mismatch": Object.freeze({
    canonicalCode: "protocol_mismatch",
    category: "protocolMismatch",
    action: "recreatePage",
  }),
  "unknown_message_type": Object.freeze({
    canonicalCode: "protocol_mismatch",
    category: "protocolMismatch",
    action: "recreatePage",
  }),
  "unsupported_message_type": Object.freeze({
    canonicalCode: "protocol_mismatch",
    category: "protocolMismatch",
    action: "recreatePage",
  }),
  "invalid_ready_message": Object.freeze({
    canonicalCode: "protocol_mismatch",
    category: "protocolMismatch",
    action: "recreatePage",
  }),
  "invalid_initialized_message": Object.freeze({
    canonicalCode: "protocol_mismatch",
    category: "protocolMismatch",
    action: "recreatePage",
  }),
  "invalid_editor_identity": Object.freeze({
    canonicalCode: "protocol_mismatch",
    category: "protocolMismatch",
    action: "recreatePage",
  }),
  "invalid_editor_error": Object.freeze({
    canonicalCode: "protocol_mismatch",
    category: "protocolMismatch",
    action: "recreatePage",
  }),
  "invalid_correlated_snapshot_error": Object.freeze({
    canonicalCode: "protocol_mismatch",
    category: "protocolMismatch",
    action: "recreatePage",
  }),
  "invalid_change_message_shape": Object.freeze({
    canonicalCode: "protocol_mismatch",
    category: "protocolMismatch",
    action: "recreatePage",
  }),
  "invalid_change_batch": Object.freeze({
    canonicalCode: "protocol_mismatch",
    category: "protocolMismatch",
    action: "recreatePage",
  }),
  "invalid_change_item": Object.freeze({
    canonicalCode: "protocol_mismatch",
    category: "protocolMismatch",
    action: "recreatePage",
  }),
  "invalid_snapshot_message": Object.freeze({
    canonicalCode: "protocol_mismatch",
    category: "protocolMismatch",
    action: "recreatePage",
  }),
  "invalid_snapshot_selection": Object.freeze({
    canonicalCode: "protocol_mismatch",
    category: "protocolMismatch",
    action: "recreatePage",
  }),
  "invalid_heartbeat": Object.freeze({
    canonicalCode: "protocol_mismatch",
    category: "protocolMismatch",
    action: "recreatePage",
  }),
  "invalid_selection_message": Object.freeze({
    canonicalCode: "protocol_mismatch",
    category: "protocolMismatch",
    action: "recreatePage",
  }),
  "selection_out_of_bounds": Object.freeze({
    canonicalCode: "protocol_mismatch",
    category: "protocolMismatch",
    action: "recreatePage",
  }),
  "invalid_outbox_overflow_message": Object.freeze({
    canonicalCode: "protocol_mismatch",
    category: "protocolMismatch",
    action: "recreatePage",
  }),
  "invalid_outbox_overflow_metrics": Object.freeze({
    canonicalCode: "protocol_mismatch",
    category: "protocolMismatch",
    action: "recreatePage",
  }),
  "bridge_message_rejected": Object.freeze({
    canonicalCode: "protocol_mismatch",
    category: "protocolMismatch",
    action: "recreatePage",
  }),
  "snapshot_error_correlation_mismatch": Object.freeze({
    canonicalCode: "stale_session",
    category: "staleSession",
    action: "ignore",
  }),
  "snapshot_identity_mismatch": Object.freeze({
    canonicalCode: "stale_session",
    category: "staleSession",
    action: "ignore",
  }),
  "snapshot_request_stale": Object.freeze({
    canonicalCode: "stale_session",
    category: "staleSession",
    action: "ignore",
  }),
  "stale_session": Object.freeze({
    canonicalCode: "stale_session",
    category: "staleSession",
    action: "ignore",
  }),
  "revision_gap": Object.freeze({
    canonicalCode: "revision_gap",
    category: "revisionGap",
    action: "requestSnapshot",
  }),
  "mirror_revision_gap": Object.freeze({
    canonicalCode: "revision_gap",
    category: "revisionGap",
    action: "requestSnapshot",
  }),
  "stale_change_batch": Object.freeze({
    canonicalCode: "revision_gap",
    category: "revisionGap",
    action: "requestSnapshot",
  }),
  "stale_revision": Object.freeze({
    canonicalCode: "revision_gap",
    category: "revisionGap",
    action: "requestSnapshot",
  }),
  "revision_discontinuity": Object.freeze({
    canonicalCode: "revision_gap",
    category: "revisionGap",
    action: "requestSnapshot",
  }),
  "editor_outbox_overflow": Object.freeze({
    canonicalCode: "revision_gap",
    category: "revisionGap",
    action: "requestSnapshot",
  }),
  "invalid_range": Object.freeze({
    canonicalCode: "invalid_range",
    category: "invalidRange",
    action: "requestSnapshot",
  }),
  "invalid_change_range": Object.freeze({
    canonicalCode: "invalid_range",
    category: "invalidRange",
    action: "requestSnapshot",
  }),
  "change_out_of_bounds": Object.freeze({
    canonicalCode: "invalid_range",
    category: "invalidRange",
    action: "requestSnapshot",
  }),
  "split_surrogate_pair": Object.freeze({
    canonicalCode: "invalid_range",
    category: "invalidRange",
    action: "requestSnapshot",
  }),
  "changes_not_sorted": Object.freeze({
    canonicalCode: "invalid_range",
    category: "invalidRange",
    action: "requestSnapshot",
  }),
  "ambiguous_same_position_changes": Object.freeze({
    canonicalCode: "invalid_range",
    category: "invalidRange",
    action: "requestSnapshot",
  }),
  "overlapping_changes": Object.freeze({
    canonicalCode: "invalid_range",
    category: "invalidRange",
    action: "requestSnapshot",
  }),
  "empty_change": Object.freeze({
    canonicalCode: "invalid_range",
    category: "invalidRange",
    action: "requestSnapshot",
  }),
  "empty_changes": Object.freeze({
    canonicalCode: "invalid_range",
    category: "invalidRange",
    action: "requestSnapshot",
  }),
  "malformed_utf16": Object.freeze({
    canonicalCode: "invalid_range",
    category: "invalidRange",
    action: "requestSnapshot",
  }),
  "mirror_change_rejected": Object.freeze({
    canonicalCode: "invalid_range",
    category: "invalidRange",
    action: "requestSnapshot",
  }),
  "too_many_changes": Object.freeze({
    canonicalCode: "invalid_range",
    category: "invalidRange",
    action: "requestSnapshot",
  }),
  "snapshot_mismatch": Object.freeze({
    canonicalCode: "snapshot_mismatch",
    category: "snapshotMismatch",
    action: "retrySnapshot",
  }),
  "snapshot_checksum_failed": Object.freeze({
    canonicalCode: "snapshot_mismatch",
    category: "snapshotMismatch",
    action: "retrySnapshot",
  }),
  "snapshot_checksum_mismatch": Object.freeze({
    canonicalCode: "snapshot_mismatch",
    category: "snapshotMismatch",
    action: "retrySnapshot",
  }),
  "snapshot_superseded": Object.freeze({
    canonicalCode: "snapshot_mismatch",
    category: "snapshotMismatch",
    action: "retrySnapshot",
  }),
  "stale_snapshot": Object.freeze({
    canonicalCode: "snapshot_mismatch",
    category: "snapshotMismatch",
    action: "retrySnapshot",
  }),
  "checksum_mismatch": Object.freeze({
    canonicalCode: "snapshot_mismatch",
    category: "snapshotMismatch",
    action: "retrySnapshot",
  }),
  "message_too_large": Object.freeze({
    canonicalCode: "message_too_large",
    category: "messageTooLarge",
    action: "recreatePage",
  }),
  "bridge_message_too_large": Object.freeze({
    canonicalCode: "message_too_large",
    category: "messageTooLarge",
    action: "recreatePage",
  }),
  "bridge_event_too_large": Object.freeze({
    canonicalCode: "message_too_large",
    category: "messageTooLarge",
    action: "recreatePage",
  }),
  "event_message_too_large": Object.freeze({
    canonicalCode: "message_too_large",
    category: "messageTooLarge",
    action: "recreatePage",
  }),
  "document_too_large": Object.freeze({
    canonicalCode: "message_too_large",
    category: "messageTooLarge",
    action: "recreatePage",
  }),
});

/** Resolves bridge errors without reflecting unknown or untrusted strings. */
export function resolveBridgeError(code) {
  return typeof code === 'string' ? CATALOG[code] ?? PROTOCOL_MISMATCH : PROTOCOL_MISMATCH;
}

export function isKnownBridgeError(code) {
  return typeof code === 'string' && Object.hasOwn(CATALOG, code);
}

export const NoteEditorBridgeErrorContract = Object.freeze({
  entries: CATALOG,
  resolve: resolveBridgeError,
  isKnown: isKnownBridgeError,
});
