/// Fail-closed policy for errors crossing the editor/WebView bridge.
/// The catalog is mirrored in tool/codemirror6_spike/protocol/v2/errors.json.
enum NoteEditorBridgeErrorCategory {
  protocolMismatch,
  staleSession,
  revisionGap,
  invalidRange,
  snapshotMismatch,
  messageTooLarge,
}

enum NoteEditorBridgeErrorAction { ignore, requestSnapshot, retrySnapshot, recreatePage }

class NoteEditorBridgeErrorDecision {
  const NoteEditorBridgeErrorDecision({
    required this.canonicalCode,
    required this.category,
    required this.action,
  });

  final String canonicalCode;
  final NoteEditorBridgeErrorCategory category;
  final NoteEditorBridgeErrorAction action;
}

class NoteEditorBridgeErrorContract {
  NoteEditorBridgeErrorContract._();

  static const protocolMismatch = NoteEditorBridgeErrorDecision(
    canonicalCode: 'protocol_mismatch',
    category: NoteEditorBridgeErrorCategory.protocolMismatch,
    action: NoteEditorBridgeErrorAction.recreatePage,
  );

  static const Map<String, NoteEditorBridgeErrorDecision> catalog = {
    'protocol_mismatch': NoteEditorBridgeErrorDecision(
      canonicalCode: 'protocol_mismatch',
      category: NoteEditorBridgeErrorCategory.protocolMismatch,
      action: NoteEditorBridgeErrorAction.recreatePage,
    ),
    'invalid_bridge_envelope': NoteEditorBridgeErrorDecision(
      canonicalCode: 'protocol_mismatch',
      category: NoteEditorBridgeErrorCategory.protocolMismatch,
      action: NoteEditorBridgeErrorAction.recreatePage,
    ),
    'invalid_envelope': NoteEditorBridgeErrorDecision(
      canonicalCode: 'protocol_mismatch',
      category: NoteEditorBridgeErrorCategory.protocolMismatch,
      action: NoteEditorBridgeErrorAction.recreatePage,
    ),
    'invalid_envelope_shape': NoteEditorBridgeErrorDecision(
      canonicalCode: 'protocol_mismatch',
      category: NoteEditorBridgeErrorCategory.protocolMismatch,
      action: NoteEditorBridgeErrorAction.recreatePage,
    ),
    'invalid_json': NoteEditorBridgeErrorDecision(
      canonicalCode: 'protocol_mismatch',
      category: NoteEditorBridgeErrorCategory.protocolMismatch,
      action: NoteEditorBridgeErrorAction.recreatePage,
    ),
    'invalid_message_text': NoteEditorBridgeErrorDecision(
      canonicalCode: 'protocol_mismatch',
      category: NoteEditorBridgeErrorCategory.protocolMismatch,
      action: NoteEditorBridgeErrorAction.recreatePage,
    ),
    'invalid_payload': NoteEditorBridgeErrorDecision(
      canonicalCode: 'protocol_mismatch',
      category: NoteEditorBridgeErrorCategory.protocolMismatch,
      action: NoteEditorBridgeErrorAction.recreatePage,
    ),
    'invalid_payload_shape': NoteEditorBridgeErrorDecision(
      canonicalCode: 'protocol_mismatch',
      category: NoteEditorBridgeErrorCategory.protocolMismatch,
      action: NoteEditorBridgeErrorAction.recreatePage,
    ),
    'invalid_message_identity': NoteEditorBridgeErrorDecision(
      canonicalCode: 'protocol_mismatch',
      category: NoteEditorBridgeErrorCategory.protocolMismatch,
      action: NoteEditorBridgeErrorAction.recreatePage,
    ),
    'message_direction_mismatch': NoteEditorBridgeErrorDecision(
      canonicalCode: 'protocol_mismatch',
      category: NoteEditorBridgeErrorCategory.protocolMismatch,
      action: NoteEditorBridgeErrorAction.recreatePage,
    ),
    'unknown_message_type': NoteEditorBridgeErrorDecision(
      canonicalCode: 'protocol_mismatch',
      category: NoteEditorBridgeErrorCategory.protocolMismatch,
      action: NoteEditorBridgeErrorAction.recreatePage,
    ),
    'unsupported_message_type': NoteEditorBridgeErrorDecision(
      canonicalCode: 'protocol_mismatch',
      category: NoteEditorBridgeErrorCategory.protocolMismatch,
      action: NoteEditorBridgeErrorAction.recreatePage,
    ),
    'invalid_ready_message': NoteEditorBridgeErrorDecision(
      canonicalCode: 'protocol_mismatch',
      category: NoteEditorBridgeErrorCategory.protocolMismatch,
      action: NoteEditorBridgeErrorAction.recreatePage,
    ),
    'invalid_initialized_message': NoteEditorBridgeErrorDecision(
      canonicalCode: 'protocol_mismatch',
      category: NoteEditorBridgeErrorCategory.protocolMismatch,
      action: NoteEditorBridgeErrorAction.recreatePage,
    ),
    'invalid_editor_identity': NoteEditorBridgeErrorDecision(
      canonicalCode: 'protocol_mismatch',
      category: NoteEditorBridgeErrorCategory.protocolMismatch,
      action: NoteEditorBridgeErrorAction.recreatePage,
    ),
    'invalid_editor_error': NoteEditorBridgeErrorDecision(
      canonicalCode: 'protocol_mismatch',
      category: NoteEditorBridgeErrorCategory.protocolMismatch,
      action: NoteEditorBridgeErrorAction.recreatePage,
    ),
    'invalid_correlated_snapshot_error': NoteEditorBridgeErrorDecision(
      canonicalCode: 'protocol_mismatch',
      category: NoteEditorBridgeErrorCategory.protocolMismatch,
      action: NoteEditorBridgeErrorAction.recreatePage,
    ),
    'invalid_change_message_shape': NoteEditorBridgeErrorDecision(
      canonicalCode: 'protocol_mismatch',
      category: NoteEditorBridgeErrorCategory.protocolMismatch,
      action: NoteEditorBridgeErrorAction.recreatePage,
    ),
    'invalid_change_batch': NoteEditorBridgeErrorDecision(
      canonicalCode: 'protocol_mismatch',
      category: NoteEditorBridgeErrorCategory.protocolMismatch,
      action: NoteEditorBridgeErrorAction.recreatePage,
    ),
    'invalid_change_item': NoteEditorBridgeErrorDecision(
      canonicalCode: 'protocol_mismatch',
      category: NoteEditorBridgeErrorCategory.protocolMismatch,
      action: NoteEditorBridgeErrorAction.recreatePage,
    ),
    'invalid_snapshot_message': NoteEditorBridgeErrorDecision(
      canonicalCode: 'protocol_mismatch',
      category: NoteEditorBridgeErrorCategory.protocolMismatch,
      action: NoteEditorBridgeErrorAction.recreatePage,
    ),
    'invalid_snapshot_selection': NoteEditorBridgeErrorDecision(
      canonicalCode: 'protocol_mismatch',
      category: NoteEditorBridgeErrorCategory.protocolMismatch,
      action: NoteEditorBridgeErrorAction.recreatePage,
    ),
    'invalid_heartbeat': NoteEditorBridgeErrorDecision(
      canonicalCode: 'protocol_mismatch',
      category: NoteEditorBridgeErrorCategory.protocolMismatch,
      action: NoteEditorBridgeErrorAction.recreatePage,
    ),
    'invalid_selection_message': NoteEditorBridgeErrorDecision(
      canonicalCode: 'protocol_mismatch',
      category: NoteEditorBridgeErrorCategory.protocolMismatch,
      action: NoteEditorBridgeErrorAction.recreatePage,
    ),
    'selection_out_of_bounds': NoteEditorBridgeErrorDecision(
      canonicalCode: 'protocol_mismatch',
      category: NoteEditorBridgeErrorCategory.protocolMismatch,
      action: NoteEditorBridgeErrorAction.recreatePage,
    ),
    'invalid_outbox_overflow_message': NoteEditorBridgeErrorDecision(
      canonicalCode: 'protocol_mismatch',
      category: NoteEditorBridgeErrorCategory.protocolMismatch,
      action: NoteEditorBridgeErrorAction.recreatePage,
    ),
    'invalid_outbox_overflow_metrics': NoteEditorBridgeErrorDecision(
      canonicalCode: 'protocol_mismatch',
      category: NoteEditorBridgeErrorCategory.protocolMismatch,
      action: NoteEditorBridgeErrorAction.recreatePage,
    ),
    'bridge_message_rejected': NoteEditorBridgeErrorDecision(
      canonicalCode: 'protocol_mismatch',
      category: NoteEditorBridgeErrorCategory.protocolMismatch,
      action: NoteEditorBridgeErrorAction.recreatePage,
    ),
    'snapshot_error_correlation_mismatch': NoteEditorBridgeErrorDecision(
      canonicalCode: 'stale_session',
      category: NoteEditorBridgeErrorCategory.staleSession,
      action: NoteEditorBridgeErrorAction.ignore,
    ),
    'snapshot_identity_mismatch': NoteEditorBridgeErrorDecision(
      canonicalCode: 'stale_session',
      category: NoteEditorBridgeErrorCategory.staleSession,
      action: NoteEditorBridgeErrorAction.ignore,
    ),
    'snapshot_request_stale': NoteEditorBridgeErrorDecision(
      canonicalCode: 'stale_session',
      category: NoteEditorBridgeErrorCategory.staleSession,
      action: NoteEditorBridgeErrorAction.ignore,
    ),
    'stale_session': NoteEditorBridgeErrorDecision(
      canonicalCode: 'stale_session',
      category: NoteEditorBridgeErrorCategory.staleSession,
      action: NoteEditorBridgeErrorAction.ignore,
    ),
    'revision_gap': NoteEditorBridgeErrorDecision(
      canonicalCode: 'revision_gap',
      category: NoteEditorBridgeErrorCategory.revisionGap,
      action: NoteEditorBridgeErrorAction.requestSnapshot,
    ),
    'mirror_revision_gap': NoteEditorBridgeErrorDecision(
      canonicalCode: 'revision_gap',
      category: NoteEditorBridgeErrorCategory.revisionGap,
      action: NoteEditorBridgeErrorAction.requestSnapshot,
    ),
    'stale_change_batch': NoteEditorBridgeErrorDecision(
      canonicalCode: 'revision_gap',
      category: NoteEditorBridgeErrorCategory.revisionGap,
      action: NoteEditorBridgeErrorAction.requestSnapshot,
    ),
    'stale_revision': NoteEditorBridgeErrorDecision(
      canonicalCode: 'revision_gap',
      category: NoteEditorBridgeErrorCategory.revisionGap,
      action: NoteEditorBridgeErrorAction.requestSnapshot,
    ),
    'revision_discontinuity': NoteEditorBridgeErrorDecision(
      canonicalCode: 'revision_gap',
      category: NoteEditorBridgeErrorCategory.revisionGap,
      action: NoteEditorBridgeErrorAction.requestSnapshot,
    ),
    'editor_outbox_overflow': NoteEditorBridgeErrorDecision(
      canonicalCode: 'revision_gap',
      category: NoteEditorBridgeErrorCategory.revisionGap,
      action: NoteEditorBridgeErrorAction.requestSnapshot,
    ),
    'invalid_range': NoteEditorBridgeErrorDecision(
      canonicalCode: 'invalid_range',
      category: NoteEditorBridgeErrorCategory.invalidRange,
      action: NoteEditorBridgeErrorAction.requestSnapshot,
    ),
    'invalid_change_range': NoteEditorBridgeErrorDecision(
      canonicalCode: 'invalid_range',
      category: NoteEditorBridgeErrorCategory.invalidRange,
      action: NoteEditorBridgeErrorAction.requestSnapshot,
    ),
    'change_out_of_bounds': NoteEditorBridgeErrorDecision(
      canonicalCode: 'invalid_range',
      category: NoteEditorBridgeErrorCategory.invalidRange,
      action: NoteEditorBridgeErrorAction.requestSnapshot,
    ),
    'split_surrogate_pair': NoteEditorBridgeErrorDecision(
      canonicalCode: 'invalid_range',
      category: NoteEditorBridgeErrorCategory.invalidRange,
      action: NoteEditorBridgeErrorAction.requestSnapshot,
    ),
    'changes_not_sorted': NoteEditorBridgeErrorDecision(
      canonicalCode: 'invalid_range',
      category: NoteEditorBridgeErrorCategory.invalidRange,
      action: NoteEditorBridgeErrorAction.requestSnapshot,
    ),
    'ambiguous_same_position_changes': NoteEditorBridgeErrorDecision(
      canonicalCode: 'invalid_range',
      category: NoteEditorBridgeErrorCategory.invalidRange,
      action: NoteEditorBridgeErrorAction.requestSnapshot,
    ),
    'overlapping_changes': NoteEditorBridgeErrorDecision(
      canonicalCode: 'invalid_range',
      category: NoteEditorBridgeErrorCategory.invalidRange,
      action: NoteEditorBridgeErrorAction.requestSnapshot,
    ),
    'empty_change': NoteEditorBridgeErrorDecision(
      canonicalCode: 'invalid_range',
      category: NoteEditorBridgeErrorCategory.invalidRange,
      action: NoteEditorBridgeErrorAction.requestSnapshot,
    ),
    'empty_changes': NoteEditorBridgeErrorDecision(
      canonicalCode: 'invalid_range',
      category: NoteEditorBridgeErrorCategory.invalidRange,
      action: NoteEditorBridgeErrorAction.requestSnapshot,
    ),
    'malformed_utf16': NoteEditorBridgeErrorDecision(
      canonicalCode: 'invalid_range',
      category: NoteEditorBridgeErrorCategory.invalidRange,
      action: NoteEditorBridgeErrorAction.requestSnapshot,
    ),
    'mirror_change_rejected': NoteEditorBridgeErrorDecision(
      canonicalCode: 'invalid_range',
      category: NoteEditorBridgeErrorCategory.invalidRange,
      action: NoteEditorBridgeErrorAction.requestSnapshot,
    ),
    'too_many_changes': NoteEditorBridgeErrorDecision(
      canonicalCode: 'invalid_range',
      category: NoteEditorBridgeErrorCategory.invalidRange,
      action: NoteEditorBridgeErrorAction.requestSnapshot,
    ),
    'snapshot_mismatch': NoteEditorBridgeErrorDecision(
      canonicalCode: 'snapshot_mismatch',
      category: NoteEditorBridgeErrorCategory.snapshotMismatch,
      action: NoteEditorBridgeErrorAction.retrySnapshot,
    ),
    'snapshot_checksum_failed': NoteEditorBridgeErrorDecision(
      canonicalCode: 'snapshot_mismatch',
      category: NoteEditorBridgeErrorCategory.snapshotMismatch,
      action: NoteEditorBridgeErrorAction.retrySnapshot,
    ),
    'snapshot_checksum_mismatch': NoteEditorBridgeErrorDecision(
      canonicalCode: 'snapshot_mismatch',
      category: NoteEditorBridgeErrorCategory.snapshotMismatch,
      action: NoteEditorBridgeErrorAction.retrySnapshot,
    ),
    'snapshot_superseded': NoteEditorBridgeErrorDecision(
      canonicalCode: 'snapshot_mismatch',
      category: NoteEditorBridgeErrorCategory.snapshotMismatch,
      action: NoteEditorBridgeErrorAction.retrySnapshot,
    ),
    'stale_snapshot': NoteEditorBridgeErrorDecision(
      canonicalCode: 'snapshot_mismatch',
      category: NoteEditorBridgeErrorCategory.snapshotMismatch,
      action: NoteEditorBridgeErrorAction.retrySnapshot,
    ),
    'checksum_mismatch': NoteEditorBridgeErrorDecision(
      canonicalCode: 'snapshot_mismatch',
      category: NoteEditorBridgeErrorCategory.snapshotMismatch,
      action: NoteEditorBridgeErrorAction.retrySnapshot,
    ),
    'message_too_large': NoteEditorBridgeErrorDecision(
      canonicalCode: 'message_too_large',
      category: NoteEditorBridgeErrorCategory.messageTooLarge,
      action: NoteEditorBridgeErrorAction.recreatePage,
    ),
    'bridge_message_too_large': NoteEditorBridgeErrorDecision(
      canonicalCode: 'message_too_large',
      category: NoteEditorBridgeErrorCategory.messageTooLarge,
      action: NoteEditorBridgeErrorAction.recreatePage,
    ),
    'bridge_event_too_large': NoteEditorBridgeErrorDecision(
      canonicalCode: 'message_too_large',
      category: NoteEditorBridgeErrorCategory.messageTooLarge,
      action: NoteEditorBridgeErrorAction.recreatePage,
    ),
    'event_message_too_large': NoteEditorBridgeErrorDecision(
      canonicalCode: 'message_too_large',
      category: NoteEditorBridgeErrorCategory.messageTooLarge,
      action: NoteEditorBridgeErrorAction.recreatePage,
    ),
    'document_too_large': NoteEditorBridgeErrorDecision(
      canonicalCode: 'message_too_large',
      category: NoteEditorBridgeErrorCategory.messageTooLarge,
      action: NoteEditorBridgeErrorAction.recreatePage,
    ),
  };

  /// Unknown or untrusted codes fail closed without reflecting their raw value.
  static NoteEditorBridgeErrorDecision resolve(Object? code) =>
      code is String ? catalog[code] ?? protocolMismatch : protocolMismatch;

  static bool isKnownCode(Object? code) =>
      code is String && catalog.containsKey(code);
}
