class NoteEditorHostSecurity {
  NoteEditorHostSecurity._();

  static const maxDocumentBytes = 2 * 1024 * 1024;
  static const maxEventMessageBytes = 1024 * 1024;
  static const maxBridgeMessageBytes = maxDocumentBytes * 6 + 64 * 1024;
  static const maxChangesPerBatch = 256;
  static const maxOutboxPendingBatches = 32;
  static const maxOutboxPendingBytes = 256 * 1024;
  static const maxOutboxBatchBytes = 128 * 1024;
  static const maxBridgeErrorCodeLength = 64;
  static const maxSnapshotRequestIdLength = 64;
  static const maxSafeJavaScriptInteger = 9007199254740991;

  static const _entryPath = '/assets/notes_editor/codemirror6/index.html';
  static const _flutterAssetFileSuffix = '/flutter_assets$_entryPath';

  /// Allows only the editor entry document loaded from Flutter's asset bundle.
  ///
  /// Android uses the Observant-owned PlatformView and applies the same
  /// allowlist natively. The file URL form is for WebKit's loadFlutterAsset.
  /// It is intentionally restricted to the bundled Flutter asset path rather
  /// than allowing arbitrary file:// navigation.
  static bool allowsNavigation(String value) {
    final uri = Uri.tryParse(value);
    if (uri == null ||
        uri.hasQuery ||
        uri.hasFragment ||
        uri.hasPort ||
        uri.userInfo.isNotEmpty) {
      return false;
    }
    if (uri.scheme == 'https') {
      // Uri normalizes an explicit default :443 port away in authority/port
      // accessors. Compare the original URL as well, so only the exact
      // loadFlutterAsset URL is accepted (including its original spelling).
      return value == 'https://flutter-asset$_entryPath' &&
          uri.authority == 'flutter-asset' &&
          uri.path == _entryPath;
    }
    if (uri.scheme != 'file' || uri.authority.isNotEmpty) return false;
    return uri.path.endsWith(_flutterAssetFileSuffix);
  }

  static bool isAllowedMessageType(String? type) => const {
    'ready',
    'initialized',
    'change',
    'selection',
    'snapshot',
    'outboxOverflow',
    'error',
    'heartbeat',
    'composition',
    'resolveAttachment',
  }.contains(type);

  static bool hasOnlyKeys(
    Map<String, dynamic> value,
    Set<String> requiredKeys, {
    Set<String> optionalKeys = const {},
  }) {
    if (!requiredKeys.every(value.containsKey)) return false;
    return value.keys.every(
      (key) => requiredKeys.contains(key) || optionalKeys.contains(key),
    );
  }

  static bool isSafeJavaScriptInteger(Object? value) =>
      value is int && value >= 0 && value <= maxSafeJavaScriptInteger;

  static bool isSafeErrorCode(Object? value) =>
      value is String &&
      value.length <= maxBridgeErrorCodeLength &&
      RegExp(r'^[a-z][a-z0-9_]{0,63}$').hasMatch(value);

  static bool isSafeSnapshotRequestId(Object? value) =>
      value is String &&
      value.length <= maxSnapshotRequestIdLength &&
      RegExp(r'^host-snapshot-[1-9][0-9]*$').hasMatch(value);

  static const _safeChangeBatchDiagnosticStages = <String>{
    'change_batch_creation',
    'outbox_enqueue',
    'outbox_validation',
    'outbox_revision',
    'outbox_encoding',
    'outbox_capacity',
    'bridge_transport',
    'outbox_acknowledgement',
    'outbox_queue',
  };

  static const _safeChangeBatchFailureCodes = <String>{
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
    'invalid_message_shape',
    'invalid_revision',
    'invalid_revision_transition',
    'invalid_changes',
    'message_encoding_failed',
    'batch_too_large',
    'max_pending_batches',
    'max_pending_bytes',
    'transport_unavailable',
    'ack_timeout',
    'recovery_queue_overflow',
    'revision_discontinuity',
    'enqueue_exception',
    'enqueue_rejected_without_overflow',
  };

  static bool isSafeChangeBatchDiagnosticStage(Object? value) =>
      value is String && _safeChangeBatchDiagnosticStages.contains(value);

  static bool isSafeChangeBatchFailureCode(Object? value) =>
      value is String && _safeChangeBatchFailureCodes.contains(value);

  static bool isSafeOutboxOverflowReason(Object? value) => const {
    'invalid_batch',
    'revision_discontinuity',
    'message_encoding_failed',
    'batch_too_large',
    'max_pending_batches',
    'max_pending_bytes',
    'transport_unavailable',
    'ack_timeout',
    'recovery_queue_overflow',
  }.contains(value);

  static bool isSafeSnapshotChecksum(Object? value) =>
      value is String && RegExp(r'^[a-f0-9]{64}$').hasMatch(value);

  static bool isSafeAttachmentId(Object? value) =>
      value is String &&
      RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$').hasMatch(value);

  static bool isSafeAttachmentRequestId(Object? value) =>
      value is String && RegExp(r'^attachment-[1-9][0-9]*$').hasMatch(value);
}
