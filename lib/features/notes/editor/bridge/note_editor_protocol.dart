import 'dart:convert';

import 'note_editor_bridge_error_contract.dart';

enum NoteEditorProtocolDirection { editorToHost, hostToEditor }

class NoteEditorProtocolMessage {
  const NoteEditorProtocolMessage._(this._value);

  final Map<String, dynamic> _value;

  String get messageType => _value['messageType'] as String;

  Map<String, dynamic> toJson() => Map<String, dynamic>.unmodifiable(_value);

  String encode() => jsonEncode(_value);
}

class NoteEditorProtocol {
  NoteEditorProtocol._();

  static const protocolVersion = 2;
  static const maxDocumentBytes = 2 * 1024 * 1024;
  static const maxEventMessageBytes = 1024 * 1024;
  static const maxBridgeMessageBytes = maxDocumentBytes * 6 + 64 * 1024;
  static const maxChangesPerBatch = 256;
  static const maxIdentifierLength = 256;
  static const maxCorrelationIdLength = 64;
  static const maxSafeJavaScriptInteger = 9007199254740991;

  static const _editorToHost = <String>{
    'ready',
    'initialized',
    'changeBatch',
    'selectionChanged',
    'snapshotResponse',
    'error',
    'heartbeat',
  };
  static const _hostToEditor = <String>{
    'initialize',
    'replaceDocument',
    'closeDocument',
    'requestSnapshot',
    'setPresentation',
    'executeCommand',
    'acknowledgeBatch',
    'requestResync',
  };
  static const _eventTypes = <String>{
    'ready',
    'initialized',
    'changeBatch',
    'selectionChanged',
    'error',
    'heartbeat',
  };
  static const _presentationKeys = <String>{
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
  };

  /// Validates the wire envelope. Editor-originated messages carry a
  /// per-page-generation sequence (starting with ready=0); host commands do not.
  static NoteEditorProtocolMessage decode(
    String raw, {
    required NoteEditorProtocolDirection direction,
  }) {
    final byteLength = utf8.encode(raw).length;
    if (byteLength > maxBridgeMessageBytes) _fail('message_too_large');
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic>) _fail('invalid_envelope');
    _validate(decoded, direction: direction, byteLength: byteLength);
    return NoteEditorProtocolMessage._(
      Map<String, dynamic>.unmodifiable(decoded),
    );
  }

  static void _validate(
    Map<String, dynamic> message, {
    required NoteEditorProtocolDirection direction,
    required int byteLength,
  }) {
    if (!_hasOnlyKeys(
      message,
      requiredKeys: {
        'protocolVersion',
        'messageType',
        'documentId',
        'sessionId',
        'editorId',
        'payload',
        if (_editorToHost.contains(message['messageType'])) 'sequence',
      },
      optional: const {'requestId', 'batchId', 'sequence'},
    )) {
      _fail('invalid_envelope_shape');
    }
    if (message['protocolVersion'] is! int ||
        message['protocolVersion'] != protocolVersion) {
      _fail('protocol_mismatch');
    }

    final type = message['messageType'];
    if (type is! String ||
        (!_editorToHost.contains(type) && !_hostToEditor.contains(type))) {
      _fail('unknown_message_type');
    }
    final expectedDirection = _editorToHost.contains(type)
        ? NoteEditorProtocolDirection.editorToHost
        : NoteEditorProtocolDirection.hostToEditor;
    if (direction != expectedDirection) {
      _fail('message_direction_mismatch');
    }
    if (expectedDirection == NoteEditorProtocolDirection.editorToHost) {
      _requireSafeInteger(message['sequence'], 'invalid_sequence');
    } else if (message.containsKey('sequence')) {
      _fail('unexpected_sequence');
    }

    if (type == 'ready') {
      if (message['documentId'] != null ||
          message['sessionId'] != null ||
          message['editorId'] != null) {
        _fail('ready_must_be_unbound');
      }
    } else {
      for (final key in const ['documentId', 'sessionId', 'editorId']) {
        if (!_isBoundedId(message[key], maxIdentifierLength)) {
          _fail('invalid_message_identity');
        }
      }
    }

    _validateCorrelation(message, type);
    if (_eventTypes.contains(type) && byteLength > maxEventMessageBytes) {
      _fail('event_message_too_large');
    }
    final payload = message['payload'];
    if (payload is! Map<String, dynamic>) _fail('invalid_payload');
    _validatePayload(type, payload);
  }

  static void _validateCorrelation(Map<String, dynamic> message, String type) {
    final hasRequestId = message.containsKey('requestId');
    final hasBatchId = message.containsKey('batchId');
    if (hasRequestId &&
        !_isBoundedId(message['requestId'], maxCorrelationIdLength)) {
      _fail('invalid_request_id');
    }
    if (hasBatchId &&
        !_isBoundedId(message['batchId'], maxCorrelationIdLength)) {
      _fail('invalid_batch_id');
    }

    if (const {'changeBatch', 'acknowledgeBatch'}.contains(type)) {
      if (!hasBatchId || hasRequestId) _fail('invalid_batch_correlation');
      return;
    }
    if (const {
      'requestSnapshot',
      'snapshotResponse',
      'replaceDocument',
      'executeCommand',
      'requestResync',
    }.contains(type)) {
      if (!hasRequestId || hasBatchId) _fail('invalid_request_correlation');
      return;
    }
    if (type == 'error') {
      if (hasRequestId && hasBatchId) {
        _fail('ambiguous_error_correlation');
      }
      return;
    }
    if (hasRequestId || hasBatchId) {
      _fail('unexpected_correlation_id');
    }
  }

  /// Change ranges are ordered and disjoint in the common base document.
  /// A same-offset pair is rejected because its insertion/replacement order
  /// would otherwise depend on an undocumented tie-break.
  static void _validateChangeRanges(List<dynamic> changes) {
    var previousFrom = -1;
    var previousTo = -1;
    for (var index = 0; index < changes.length; index += 1) {
      final change = changes[index] as Map<String, dynamic>;
      final from = change['from'] as int;
      final to = change['to'] as int;
      final insert = change['insert'] as String;

      if (to < from) _fail('invalid_change_range');
      if (from == to && insert.isEmpty) _fail('empty_change');
      if (index > 0) {
        if (from < previousFrom) _fail('changes_not_sorted');
        if (from == previousFrom) {
          _fail('ambiguous_same_position_changes');
        }
        if (from < previousTo) _fail('overlapping_changes');
      }
      previousFrom = from;
      previousTo = to;
    }
  }

  static bool _isWellFormedUtf16(String value) {
    var index = 0;
    while (index < value.length) {
      final unit = value.codeUnitAt(index);
      if (unit >= 0xd800 && unit <= 0xdbff) {
        if (index + 1 >= value.length) return false;
        final next = value.codeUnitAt(index + 1);
        if (next < 0xdc00 || next > 0xdfff) return false;
        index += 2;
      } else {
        if (unit >= 0xdc00 && unit <= 0xdfff) return false;
        index += 1;
      }
    }
    return true;
  }

  static void _validatePayload(String type, Map<String, dynamic> payload) {
    switch (type) {
      case 'ready':
      case 'closeDocument':
      case 'requestSnapshot':
        _expectKeys(payload, requiredKeys: const {});
        return;
      case 'initialize':
        _expectKeys(
          payload,
          requiredKeys: const {'revision', 'document', 'presentation'},
        );
        _requireSafeInteger(payload['revision'], 'invalid_revision');
        _requireDocument(payload['document']);
        _validatePresentation(payload['presentation']);
        return;
      case 'initialized':
        _expectKeys(
          payload,
          requiredKeys: const {'revision'},
          optional: const {'jsHeapUsedBytes', 'jsHeapTotalBytes'},
        );
        _requireSafeInteger(payload['revision'], 'invalid_revision');
        for (final key in const ['jsHeapUsedBytes', 'jsHeapTotalBytes']) {
          if (payload.containsKey(key) && payload[key] != null) {
            _requireSafeInteger(payload[key], 'invalid_runtime_metric');
          }
        }
        return;
      case 'changeBatch':
        _expectKeys(
          payload,
          requiredKeys: const {'baseRevision', 'revision', 'changes'},
        );
        _requireSafeInteger(payload['baseRevision'], 'invalid_base_revision');
        _requireSafeInteger(payload['revision'], 'invalid_revision');
        final baseRevision = payload['baseRevision'] as int;
        final revision = payload['revision'] as int;
        if (baseRevision >= maxSafeJavaScriptInteger ||
            revision != baseRevision + 1) {
          _fail('invalid_revision_transition');
        }
        final changes = payload['changes'];
        if (changes is! List ||
            changes.isEmpty ||
            changes.length > maxChangesPerBatch) {
          _fail('invalid_changes');
        }
        for (final item in changes) {
          if (item is! Map<String, dynamic>) _fail('invalid_change');
          _expectKeys(item, requiredKeys: const {'from', 'to', 'insert'});
          _requireSafeInteger(item['from'], 'invalid_change_from');
          _requireSafeInteger(item['to'], 'invalid_change_to');
          final insert = item['insert'];
          if (insert is! String ||
              !_isWellFormedUtf16(insert) ||
              utf8.encode(insert).length > maxDocumentBytes) {
            _fail('invalid_change_insert');
          }
        }
        _validateChangeRanges(changes);
        return;
      case 'selectionChanged':
        _expectKeys(
          payload,
          requiredKeys: const {'revision', 'anchor', 'head', 'hasFocus'},
        );
        _requireSafeInteger(payload['revision'], 'invalid_revision');
        _requireSafeInteger(payload['anchor'], 'invalid_selection_anchor');
        _requireSafeInteger(payload['head'], 'invalid_selection_head');
        if (payload['hasFocus'] is! bool) {
          _fail('invalid_selection_focus');
        }
        return;
      case 'snapshotResponse':
        _expectKeys(
          payload,
          requiredKeys: const {'revision', 'document', 'checksum', 'selection'},
        );
        _requireSafeInteger(payload['revision'], 'invalid_revision');
        _requireDocument(payload['document']);
        final checksum = payload['checksum'];
        if (checksum is! String ||
            !RegExp(r'^[a-f0-9]{64}$').hasMatch(checksum)) {
          _fail('invalid_checksum');
        }
        final selection = payload['selection'];
        if (selection is! Map<String, dynamic>) {
          _fail('invalid_snapshot_selection');
        }
        _expectKeys(selection, requiredKeys: const {'anchor', 'head'});
        _requireSafeInteger(
          selection['anchor'],
          'invalid_snapshot_selection_anchor',
        );
        _requireSafeInteger(
          selection['head'],
          'invalid_snapshot_selection_head',
        );
        return;
      case 'acknowledgeBatch':
        _expectKeys(payload, requiredKeys: const {'acceptedRevision'});
        _requireSafeInteger(
          payload['acceptedRevision'],
          'invalid_accepted_revision',
        );
        return;
      case 'requestResync':
        _expectKeys(
          payload,
          requiredKeys: const {
            'expectedRevision',
            'observedRevision',
            'reason',
          },
        );
        _requireSafeInteger(
          payload['expectedRevision'],
          'invalid_expected_revision',
        );
        _requireSafeInteger(
          payload['observedRevision'],
          'invalid_observed_revision',
        );
        if (!const {
          'revision_gap',
          'invalid_batch',
          'checksum_mismatch',
          'queue_overflow',
        }.contains(payload['reason'])) {
          _fail('invalid_resync_reason');
        }
        return;
      case 'replaceDocument':
        _expectKeys(
          payload,
          requiredKeys: const {'expectedRevision', 'document', 'selection'},
        );
        _requireSafeInteger(
          payload['expectedRevision'],
          'invalid_expected_revision',
        );
        _requireDocument(payload['document']);
        final replaceSelection = payload['selection'];
        if (replaceSelection is! Map<String, dynamic>) {
          _fail('invalid_replace_selection');
        }
        _expectKeys(replaceSelection, requiredKeys: const {'anchor', 'head'});
        _requireSafeInteger(
          replaceSelection['anchor'],
          'invalid_replace_selection_anchor',
        );
        _requireSafeInteger(
          replaceSelection['head'],
          'invalid_replace_selection_head',
        );
        return;
      case 'setPresentation':
        _expectKeys(payload, requiredKeys: const {'presentation'});
        _validatePresentation(payload['presentation']);
        return;
      case 'executeCommand':
        _expectKeys(payload, requiredKeys: const {'name'});
        if (!const {'selectAll', 'focus', 'blur'}.contains(payload['name'])) {
          _fail('unsupported_command');
        }
        return;
      case 'error':
        _expectKeys(payload, requiredKeys: const {'code', 'retryable'});
        final code = payload['code'];
        if (code is! String ||
            !RegExp(r'^[a-z][a-z0-9_]{0,63}$').hasMatch(code) ||
            payload['retryable'] is! bool) {
          _fail('invalid_error_payload');
        }
        return;
      case 'heartbeat':
        _expectKeys(
          payload,
          requiredKeys: const {'revision', 'monotonicMilliseconds'},
        );
        _requireSafeInteger(payload['revision'], 'invalid_revision');
        _requireSafeInteger(
          payload['monotonicMilliseconds'],
          'invalid_heartbeat_timestamp',
        );
        return;
      default:
        _fail('unsupported_message_type');
    }
  }

  static void _validatePresentation(Object? candidate) {
    if (candidate is! Map<String, dynamic>) {
      _fail('invalid_presentation');
    }
    _expectKeys(candidate, requiredKeys: _presentationKeys);
    if (!const {'light', 'dark'}.contains(candidate['brightness'])) {
      _fail('invalid_presentation_brightness');
    }
    final languageTag = candidate['languageTag'];
    if (languageTag is! String ||
        languageTag.length > 35 ||
        !RegExp(r'^[A-Za-z]{2,8}(?:-[A-Za-z0-9]{1,8})*$')
            .hasMatch(languageTag)) {
      _fail('invalid_presentation_language');
    }
    if (!const {'ltr', 'rtl'}.contains(candidate['fallbackDirection'])) {
      _fail('invalid_presentation_direction');
    }
    if (!const {'system', 'monospace'}.contains(candidate['fontFamily'])) {
      _fail('invalid_presentation_font');
    }

    _requireNumber(candidate['fontSize'], 12, 32, 'invalid_font_size');
    _requireNumber(candidate['lineHeight'], 1.2, 2.2, 'invalid_line_height');

    final colorPattern = RegExp(r'^#[0-9A-Fa-f]{6}$');
    for (final key in const [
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
      final value = candidate[key];
      if (value is! String || !colorPattern.hasMatch(value)) {
        _fail('invalid_presentation_color');
      }
    }

    _requireNumber(
      candidate['viewportWidth'],
      0,
      4096,
      'invalid_viewport_width',
    );
    _requireNumber(
      candidate['viewportHeight'],
      0,
      8192,
      'invalid_viewport_height',
    );
    _requireNumber(
      candidate['devicePixelRatio'],
      .5,
      8,
      'invalid_device_pixel_ratio',
    );
    _requireNumber(candidate['safeAreaTop'], 0, 512, 'invalid_safe_area_top');
    _requireNumber(
      candidate['safeAreaBottom'],
      0,
      512,
      'invalid_safe_area_bottom',
    );
    _requireNumber(
      candidate['keyboardInsetBottom'],
      0,
      2048,
      'invalid_keyboard_inset',
    );
    if (candidate['keyboardVisible'] is! bool) {
      _fail('invalid_keyboard_visibility');
    }
  }

  static void _requireDocument(Object? value) {
    if (value is! String ||
        !_isWellFormedUtf16(value) ||
        utf8.encode(value).length > maxDocumentBytes) {
      _fail('invalid_document');
    }
  }

  static void _requireSafeInteger(Object? value, String code) {
    if (value is! int || value < 0 || value > maxSafeJavaScriptInteger) {
      _fail(code);
    }
  }

  static void _requireNumber(
    Object? value,
    num minimum,
    num maximum,
    String code,
  ) {
    if (value is! num ||
        !value.isFinite ||
        value < minimum ||
        value > maximum) {
      _fail(code);
    }
  }

  static bool _isBoundedId(Object? value, int maximum) =>
      value is String &&
      value.isNotEmpty &&
      value.length <= maximum &&
      !value.codeUnits.any((unit) => unit <= 0x1f || unit == 0x7f);

  static bool _hasOnlyKeys(
    Map<String, dynamic> value, {
    required Set<String> requiredKeys,
    Set<String> optional = const {},
  }) {
    if (!requiredKeys.every(value.containsKey)) return false;
    return value.keys.every(
      (key) => requiredKeys.contains(key) || optional.contains(key),
    );
  }

  static void _expectKeys(
    Map<String, dynamic> value, {
    required Set<String> requiredKeys,
    Set<String> optional = const {},
  }) {
    if (!_hasOnlyKeys(value, requiredKeys: requiredKeys, optional: optional)) {
      _fail('invalid_payload_shape');
    }
  }

  static Never _fail(String code) => throw NoteEditorProtocolException(code);
}

class NoteEditorProtocolException extends FormatException {
  NoteEditorProtocolException(this.code)
    : decision = NoteEditorBridgeErrorContract.resolve(code),
      super(code);

  final String code;
  final NoteEditorBridgeErrorDecision decision;
}
