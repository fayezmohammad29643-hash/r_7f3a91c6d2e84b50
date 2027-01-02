import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/editor/bridge/note_editor_changes.dart';
import 'package:observant/features/notes/editor/host/note_editor_host.dart';
import 'package:observant/features/notes/editor/host/note_editor_attachment_descriptor.dart';
import 'package:observant/features/notes/editor/host/note_editor_host_security.dart';
import 'package:observant/features/notes/editor/host/note_editor_webview_driver.dart';
import 'package:observant/features/notes/editor/host/note_editor_presentation.dart';
import 'package:observant/features/notes/editor/host/webview_note_editor_host.dart';
import 'package:observant/features/notes/services/note_log_service.dart';

class _FakeWebViewDriver implements NoteEditorWebViewDriver {
  VoidCallback? _onPageStarted;
  void Function(int errorCode, String description)? _onMainFrameError;
  VoidCallback? _onRendererGone;
  ValueChanged<String>? _onMessage;

  final scripts = <String>[];
  final returningScripts = <String>[];
  final operations = <String>[];
  FutureOr<Object?> Function(String source)? returningScriptHandler;
  Object? healthCheckResult = true;
  Object? nativeFocusFailure;
  bool configured = false;
  bool pageStarted = false;

  @override
  Future<void> configure({
    required VoidCallback onPageStarted,
    required void Function(int errorCode, String description) onMainFrameError,
    required VoidCallback onRendererGone,
    required ValueChanged<String> onMessage,
  }) async {
    _onPageStarted = onPageStarted;
    _onMainFrameError = onMainFrameError;
    _onRendererGone = onRendererGone;
    _onMessage = onMessage;
    configured = true;
  }

  @override
  Future<void> loadEditorAsset() async {
    _onPageStarted?.call();
    pageStarted = true;
  }

  @override
  Future<void> runJavaScript(String source) async {
    scripts.add(source);
    operations.add('javascript:$source');
  }

  @override
  Future<void> requestNativeFocus() async {
    operations.add('requestNativeFocus');
    final failure = nativeFocusFailure;
    if (failure != null) throw failure;
  }

  @override
  Future<void> showKeyboard() async {
    operations.add('showKeyboard');
  }

  @override
  Future<void> hideKeyboard() async {
    operations.add('hideKeyboard');
  }

  @override
  Future<Object?> runJavaScriptReturningResult(String source) async {
    returningScripts.add(source);
    operations.add('javascript-result:$source');
    final handler = returningScriptHandler;
    if (source.startsWith(
      'window.ObservantCodeMirror.acknowledgeChangeBatchWithDiagnostics(',
    )) {
      final match = RegExp(r'\((\d+)\);').firstMatch(source);
      if (match == null) throw StateError('ack_revision_missing');
      final revision = int.parse(match.group(1)!);
      final response = handler == null
          ? healthCheckResult
          : await handler(source);
      if (response is String) {
        try {
          if (jsonDecode(response) is Map<String, dynamic>) return response;
        } on FormatException {
          // A non-JSON String is not an ACK diagnostics envelope.
        }
      }
      final accepted = response == true || response == 'true';
      return jsonEncode({
        'accepted': accepted,
        'pendingBatches': 0,
        'pendingBytes': 0,
        'inFlight': false,
        'blocked': !accepted,
        'awaitingSnapshotAck': false,
        'lastSentRevision': revision,
        'lastAcknowledgedRevision': accepted ? revision : revision - 1,
        'observedRevision': revision,
        'oldestPendingAgeMs': 0,
        'inFlightAgeMs': 0,
        'lastAckLatencyMs': accepted ? 4 : 0,
      });
    }
    if (handler != null) return await handler(source);
    return healthCheckResult;
  }

  @override
  Future<void> dispose() async {}

  @override
  Widget buildSurface() => const SizedBox.shrink();

  void send(Map<String, Object?> message) {
    _onMessage?.call(
      jsonEncode({'protocolVersion': 1, 'editorId': null, ...message}),
    );
  }

  void sendSelection({
    required String editorId,
    required int revision,
    required int selectionSequence,
    required int anchor,
    required int head,
    required bool hasFocus,
  }) {
    send({
      'type': 'selection',
      'editorId': editorId,
      'revision': revision,
      'selectionSequence': selectionSequence,
      'anchor': anchor,
      'head': head,
      'hasFocus': hasFocus,
    });
  }

  void sendChangeBatch({
    required String editorId,
    required int baseRevision,
    required int revision,
    required int from,
    required int to,
    required String insert,
  }) {
    send({
      'type': 'change',
      'editorId': editorId,
      'baseRevision': baseRevision,
      'sequence': revision,
      'changes': [
        {'from': from, 'to': to, 'insert': insert},
      ],
    });
  }

  void failMainFrame() {
    _onMainFrameError?.call(-2, 'main frame load failed');
  }

  void terminateRenderer() => _onRendererGone?.call();

  void reloadMainFrame() => _onPageStarted?.call();

  Map<String, dynamic> get latestInitializePayload {
    final script = scripts.lastWhere(
      (value) => value.startsWith('window.ObservantCodeMirror.initialize('),
    );
    final match = RegExp(r'initialize\((.*)\);').firstMatch(script);
    if (match == null) throw StateError('initialize_payload_missing');
    return jsonDecode(match.group(1)!) as Map<String, dynamic>;
  }

  String get latestSnapshotRequestId {
    final script = scripts.lastWhere(
      (value) =>
          value.startsWith('window.ObservantCodeMirror.requestSnapshot('),
    );
    final match = RegExp(r'requestSnapshot\((.*)\);').firstMatch(script);
    if (match == null) throw StateError('snapshot_request_id_missing');
    final arguments = jsonDecode('[${match.group(1)}]') as List<dynamic>;
    return arguments.first as String;
  }

  void sendSnapshot({
    required String editorId,
    required String requestId,
    required int revision,
    required String document,
    String? documentId,
    String? sessionId,
    String? checksum,
    int anchor = 0,
    int head = 0,
  }) {
    final initialized = latestInitializePayload;
    final fingerprint = NoteEditorChangeSet.inspectDocument(document: document);
    send({
      'type': 'snapshot',
      'editorId': editorId,
      'requestId': requestId,
      'documentId': documentId ?? initialized['documentId'],
      'sessionId': sessionId ?? initialized['sessionId'],
      'sequence': revision,
      'document': document,
      'checksum': checksum ?? fingerprint.sha256,
      'selection': {'anchor': anchor, 'head': head},
    });
  }

  void sendComposition({
    required String editorId,
    required int revision,
    required int compositionSequence,
    required bool composing,
  }) {
    final initialized = latestInitializePayload;
    send({
      'type': 'composition',
      'editorId': editorId,
      'documentId': initialized['documentId'],
      'sessionId': initialized['sessionId'],
      'revision': revision,
      'compositionSequence': compositionSequence,
      'composing': composing,
    });
  }

  void sendOutboxOverflow({
    required String editorId,
    required int sequence,
    required int acknowledgedRevision,
    int? lastSentRevision,
    int queueDepth = 32,
    int queuedBytes = 300000,
    String reason = 'max_pending_batches',
    String? failureStage,
    String? failureCode,
    bool inFlight = true,
  }) {
    send({
      'type': 'outboxOverflow',
      'editorId': editorId,
      'sequence': sequence,
      'observedRevision': sequence,
      'lastSentRevision': lastSentRevision ?? acknowledgedRevision,
      'acknowledgedRevision': acknowledgedRevision,
      'queueDepth': queueDepth,
      'queuedBytes': queuedBytes,
      'pendingBatches': queueDepth.clamp(0, 32),
      'pendingBytes': queuedBytes.clamp(0, 256 * 1024),
      'inFlight': inFlight,
      'lastAckLatencyMs': 3,
      'queueAgeMs': 12,
      'inFlightAgeMs': 5,
      'reason': reason,
      if (failureStage != null) 'failureStage': failureStage,
      if (failureCode != null) 'failureCode': failureCode,
      'documentId': latestInitializePayload['documentId'],
      'sessionId': latestInitializePayload['sessionId'],
    });
  }

  void sendSnapshotError({
    required String editorId,
    required String requestId,
    required String code,
    String? documentId,
    String? sessionId,
  }) {
    final initialized = latestInitializePayload;
    send({
      'type': 'error',
      'editorId': editorId,
      'requestId': requestId,
      'documentId': documentId ?? initialized['documentId'],
      'sessionId': sessionId ?? initialized['sessionId'],
      'code': code,
    });
  }

  Future<Map<String, dynamic>> initializeDocument() async {
    send({'type': 'ready'});
    await Future<void>.delayed(Duration.zero);
    final payload = latestInitializePayload;
    send({
      'type': 'initialized',
      'editorId': payload['editorId'],
      'sequence': payload['revision'],
    });
    await Future<void>.delayed(Duration.zero);
    return payload;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('WebViewNoteEditorHost lifecycle', () {
    late List<_FakeWebViewDriver> drivers;
    late WebViewNoteEditorHost host;

    setUp(() {
      drivers = [];
      host = WebViewNoteEditorHost(
        driverFactory: ({required Key surfaceKey}) {
          final driver = _FakeWebViewDriver();
          drivers.add(driver);
          return driver;
        },
      );
    });

    tearDown(() async {
      await host.dispose();
    });

    test(
      'protocol mismatch recreates the page from the last accepted mirror',
      () async {
        await host.initialize();
        await host.openDocument(
          documentId: 'protocol-mismatch',
          sessionId: 'session-protocol-mismatch',
          markdown: 'accepted mirror',
        );
        final initial = await drivers.single.initializeDocument();
        final events = <NoteEditorHostEvent>[];
        final subscription = host.events.listen(events.add);
        drivers.single.send({
          'protocolVersion': 2,
          'type': 'heartbeat',
          'editorId': initial['editorId'],
          'timestamp': 1,
        });
        await Future<void>.delayed(Duration.zero);
        expect(drivers, hasLength(2));
        expect(
          events.any((event) => event.errorCode == 'protocol_mismatch'),
          isTrue,
        );
        final restored = await drivers[1].initializeDocument();
        expect(restored['document'], 'accepted mirror');
        expect(restored['revision'], 0);
        expect(restored['editorId'], isNot(initial['editorId']));
        await subscription.cancel();
      },
    );

    test(
      'oversized bridge events rebuild the page without exposing payloads',
      () async {
        await host.initialize();
        await host.openDocument(
          documentId: 'message-too-large',
          sessionId: 'session-message-too-large',
          markdown: 'accepted mirror',
        );
        final initial = await drivers.single.initializeDocument();
        final events = <NoteEditorHostEvent>[];
        final subscription = host.events.listen(events.add);
        final padding = List<String>.filled(
          NoteEditorHostSecurity.maxEventMessageBytes + 1,
          'x',
        ).join();
        drivers.single.send({
          'type': 'heartbeat',
          'editorId': initial['editorId'],
          'timestamp': 1,
          'padding': padding,
        });
        await Future<void>.delayed(Duration.zero);
        expect(drivers, hasLength(2));
        expect(
          events.any((event) => event.errorCode == 'message_too_large'),
          isTrue,
        );
        // Error diagnostics may expose the bounded category/action only; the
        // raw message and oversized payload are never reflected.
        expect(
          events
              .where((event) => event.payload != null)
              .every(
                (event) => event.payload!.keys.toSet().difference({
                  'category',
                  'action',
                }).isEmpty,
              ),
          isTrue,
        );
        final restored = await drivers[1].initializeDocument();
        expect(restored['document'], 'accepted mirror');
        expect(restored['revision'], 0);
        await subscription.cancel();
      },
    );

    test(
      'initialization is idempotent and commands require editorReady',
      () async {
        await host.initialize();
        await host.initialize();
        await host.openDocument(
          documentId: 'note-1',
          sessionId: 'session-1',
          markdown: 'initial',
        );

        expect(drivers, hasLength(1));
        expect(host.isReady, isFalse);
        await expectLater(
          host.setReadOnly(readOnly: true),
          throwsA(isA<StateError>()),
        );
        await expectLater(
          host.executeCommand(NoteEditorCommand.focus),
          throwsA(isA<StateError>()),
        );

        await drivers.single.initializeDocument();
        expect(host.isReady, isTrue);
        drivers.single.returningScriptHandler = (source) =>
            source.contains('ObservantCodeMirror.undo();') ||
                    source.contains('ObservantCodeMirror.redo();')
                ? false
                : true;
        await host.executeCommand(NoteEditorCommand.focus);
        await host.executeCommand(NoteEditorCommand.undo);
        await host.executeCommand(NoteEditorCommand.redo);
        expect(
          drivers.single.returningScripts,
          contains('window.ObservantCodeMirror.focusEditor(); true;'),
        );
        expect(
          drivers.single.returningScripts,
          contains('window.ObservantCodeMirror.undo();'),
        );
        expect(
          drivers.single.returningScripts,
          contains('window.ObservantCodeMirror.redo();'),
        );
      },
    );

    test('Undo and Redo preserve focus and keyboard when IME composition is inactive', () async {
      await host.initialize();
      await host.openDocument(
        documentId: 'history-focus-preserved-note',
        sessionId: 'history-focus-preserved-session',
        markdown: 'typed source',
      );
      final driver = drivers.single;
      await driver.initializeDocument();
      driver.returningScriptHandler = (source) =>
          source.contains('ObservantCodeMirror.undo();') ||
                  source.contains('ObservantCodeMirror.redo();')
              ? false
              : true;

      await host.executeCommand(NoteEditorCommand.undo);
      await host.executeCommand(NoteEditorCommand.redo);

      expect(
        driver.returningScripts.where(
          (source) => source.contains('blurEditor'),
        ),
        isEmpty,
      );
      expect(driver.operations, isNot(contains('hideKeyboard')));
      expect(
        driver.returningScripts,
        contains('window.ObservantCodeMirror.undo();'),
      );
      expect(
        driver.returningScripts,
        contains('window.ObservantCodeMirror.redo();'),
      );
      expect(host.isReady, isTrue);
    });

    test(
      'Undo/Redo return strict application types and wait for mirror synchronization',
      () async {
        await host.initialize();
        await host.openDocument(
          documentId: 'history-result-note',
          sessionId: 'history-result-session',
          markdown: 'source',
        );
        final driver = drivers.single;
        final initialized = await driver.initializeDocument();
        final editorId = initialized['editorId'] as String;
        driver.returningScriptHandler = (source) {
          if (source.contains('ObservantCodeMirror.undo();')) {
            driver.sendChangeBatch(
              editorId: editorId,
              baseRevision: 0,
              revision: 1,
              from: 0,
              to: 6,
              insert: 'undone',
            );
          } else if (source.contains('ObservantCodeMirror.redo();')) {
            driver.sendChangeBatch(
              editorId: editorId,
              baseRevision: 1,
              revision: 2,
              from: 0,
              to: 6,
              insert: 'source',
            );
          }
          return true;
        };

        final undoFuture = host.executeCommand(NoteEditorCommand.undo);
        await Future<void>.delayed(Duration.zero);
        driver.sendSnapshot(
          editorId: editorId,
          requestId: driver.latestSnapshotRequestId,
          revision: 1,
          document: 'undone',
        );
        final undoResult = await undoFuture;
        expect(undoResult.applied, isTrue);
        expect(
          undoResult.synchronization,
          NoteEditorCommandSynchronization.complete,
        );
        expect(undoResult.commandRevision, 1);
        expect(undoResult.mirroredRevision, 1);
        expect(undoResult.isSynchronized, isTrue);
        expect(host.acceptedSnapshot!.document, 'undone');

        final redoFuture = host.executeCommand(NoteEditorCommand.redo);
        await Future<void>.delayed(Duration.zero);
        driver.sendSnapshot(
          editorId: editorId,
          requestId: driver.latestSnapshotRequestId,
          revision: 2,
          document: 'source',
        );
        final redoResult = await redoFuture;
        expect(redoResult.applied, isTrue);
        expect(
          redoResult.synchronization,
          NoteEditorCommandSynchronization.complete,
        );
        expect(redoResult.commandRevision, 2);
        expect(redoResult.mirroredRevision, 2);
        expect(host.isReady, isTrue);
        expect(host.acceptedSnapshot!.document, 'source');
      },
    );

    test(
      'a no-op history result is not misreported as a synchronized document change',
      () async {
        await host.initialize();
        await host.openDocument(
          documentId: 'history-noop-note',
          sessionId: 'history-noop-session',
          markdown: 'source',
        );
        final driver = drivers.single;
        await driver.initializeDocument();
        driver.returningScriptHandler = (_) => false;

        final result = await host.executeCommand(NoteEditorCommand.undo);
        expect(result.applied, isFalse);
        expect(
          result.synchronization,
          NoteEditorCommandSynchronization.notRequired,
        );
        expect(result.commandRevision, 0);
        expect(result.mirroredRevision, 0);
        expect(
          driver.scripts.where((script) => script.contains('requestSnapshot')),
          isEmpty,
        );
        expect(host.isReady, isTrue);
        expect(host.acceptedSnapshot!.document, 'source');
      },
    );

    test(
      'an unexpected Undo/Redo result type fails closed and recovers the page',
      () async {
        await host.initialize();
        await host.openDocument(
          documentId: 'history-invalid-result-note',
          sessionId: 'history-invalid-result-session',
          markdown: 'source',
        );
        await drivers.single.initializeDocument();
        drivers.single.returningScriptHandler = (_) => 'done';

        await expectLater(
          host.executeCommand(NoteEditorCommand.undo),
          throwsA(
            isA<StateError>().having(
              (error) => error.message,
              'message',
              'editor_command_invalid_result',
            ),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        expect(drivers, hasLength(2));
        final restored = await drivers[1].initializeDocument();
        expect(restored['document'], 'source');
        expect(restored['revision'], 0);
        expect(host.isReady, isTrue);
        expect(host.acceptedSnapshot!.document, 'source');
      },
    );

    test(
      'a command arriving after Host readiness is lost is not dispatched',
      () async {
        await host.initialize();
        await host.openDocument(
          documentId: 'history-not-ready-note',
          sessionId: 'history-not-ready-session',
          markdown: 'source',
        );
        final driver = drivers.single;
        await driver.initializeDocument();
        driver.reloadMainFrame();

        expect(host.isReady, isFalse);
        final dispatchedBefore = driver.returningScripts.length;
        await expectLater(
          host.executeCommand(NoteEditorCommand.undo),
          throwsA(
            isA<StateError>().having(
              (error) => error.message,
              'message',
              'editor_not_ready',
            ),
          ),
        );
        expect(driver.returningScripts.length, dispatchedBefore);
        expect(host.acceptedSnapshot!.document, 'source');
      },
    );

    test(
      'a session expiring during Undo reports application without claiming sync',
      () async {
        await host.initialize();
        await host.openDocument(
          documentId: 'history-expiry-note',
          sessionId: 'history-expiry-old-session',
          markdown: 'source',
        );
        final driver = drivers.single;
        await driver.initializeDocument();
        final commandGate = Completer<Object?>();
        driver.returningScriptHandler = (source) {
          if (source.contains('ObservantCodeMirror.undo();')) {
            return commandGate.future;
          }
          return true;
        };

        final command = host.executeCommand(NoteEditorCommand.undo);
        await Future<void>.delayed(Duration.zero);
        expect(
          driver.returningScripts,
          contains('window.ObservantCodeMirror.undo();'),
        );

        await host.closeDocument();
        await host.openDocument(
          documentId: 'history-expiry-note',
          sessionId: 'history-expiry-new-session',
          markdown: 'new session source',
        );
        await driver.initializeDocument();
        commandGate.complete(true);

        final result = await command;
        expect(result.applied, isTrue);
        expect(
          result.synchronization,
          NoteEditorCommandSynchronization.incomplete,
        );
        expect(result.sessionId, 'history-expiry-old-session');
        expect(result.commandRevision, 1);
        expect(host.activeSessionId, 'history-expiry-new-session');
        expect(host.acceptedSnapshot!.document, 'new session source');
        expect(host.acceptedSnapshot!.revision, 0);
        expect(host.isReady, isTrue);
        expect(
          driver.scripts.where((script) => script.contains('requestSnapshot')),
          isEmpty,
        );
      },
    );

    test('Undo and Redo blur the WebView before waiting for Android IME composition', () async {
      await host.initialize();
      await host.openDocument(
        documentId: 'ime-history-note',
        sessionId: 'ime-history-session',
        markdown: 'typed source',
      );
      final driver = drivers.single;
      final initialized = await driver.initializeDocument();
      final editorId = initialized['editorId'] as String;

      driver.sendComposition(
        editorId: editorId,
        revision: 0,
        compositionSequence: 1,
        composing: true,
      );
      expect(host.isComposing, isTrue);

      driver.returningScriptHandler = (source) {
        if (source.contains('blurEditor')) {
          driver.sendComposition(
            editorId: editorId,
            revision: 0,
            compositionSequence: 2,
            composing: false,
          );
        }
        if (source.contains('ObservantCodeMirror.undo();')) return false;
        return true;
      };

      await host.executeCommand(NoteEditorCommand.undo);

      final blurIndex = driver.returningScripts.indexWhere(
        (source) => source.contains('blurEditor'),
      );
      final undoIndex = driver.returningScripts.indexWhere(
        (source) => source.contains('ObservantCodeMirror.undo'),
      );
      expect(blurIndex, greaterThanOrEqualTo(0));
      expect(undoIndex, greaterThan(blurIndex));
      expect(driver.operations, contains('hideKeyboard'));
      expect(host.isComposing, isFalse);
    });

    test(
      'a delayed pre-Snapshot ACK is treated as superseded and preserves recovered readiness',
      () async {
        await host.initialize();
        await host.openDocument(
          documentId: 'stale-ack-snapshot-note',
          sessionId: 'stale-ack-snapshot-session',
          markdown: 'source',
        );
        final driver = drivers.single;
        final initialized = await driver.initializeDocument();
        final editorId = initialized['editorId'] as String;
        final delayedAck = Completer<Object?>();
        driver.returningScriptHandler = (source) {
          if (source.startsWith(
            'window.ObservantCodeMirror.acknowledgeChangeBatchWithDiagnostics(',
          )) {
            return delayedAck.future;
          }
          return true;
        };
        final events = <NoteEditorHostEvent>[];
        final subscription = host.events.listen(events.add);

        driver.sendChangeBatch(
          editorId: editorId,
          baseRevision: 0,
          revision: 1,
          from: 6,
          to: 6,
          insert: '!',
        );
        await Future<void>.delayed(Duration.zero);
        expect(
          driver.returningScripts.any((source) => source.contains(
            'acknowledgeChangeBatchWithDiagnostics(1)',
          )),
          isTrue,
        );

        driver.sendOutboxOverflow(
          editorId: editorId,
          sequence: 2,
          acknowledgedRevision: 0,
          lastSentRevision: 1,
          queueDepth: 33,
        );
        await Future<void>.delayed(Duration.zero);
        final snapshotRequestId = driver.latestSnapshotRequestId;
        driver.sendSnapshot(
          editorId: editorId,
          requestId: snapshotRequestId,
          revision: 2,
          document: 'recovered after Snapshot',
        );
        await Future<void>.delayed(Duration.zero);
        await Future<void>.delayed(Duration.zero);
        expect(host.isReady, isTrue);
        expect(host.acceptedSnapshot!.revision, 2);
        expect(host.acceptedSnapshot!.document, 'recovered after Snapshot');

        delayedAck.complete(jsonEncode({
          'accepted': false,
          'pendingBatches': 0,
          'pendingBytes': 0,
          'inFlight': false,
          'blocked': false,
          'awaitingSnapshotAck': false,
          'lastSentRevision': 2,
          'lastAcknowledgedRevision': 2,
          'observedRevision': 2,
          'oldestPendingAgeMs': 0,
          'inFlightAgeMs': 0,
          'lastAckLatencyMs': 4,
        }));
        await Future<void>.delayed(Duration.zero);

        expect(host.isReady, isTrue);
        expect(host.activeSessionId, 'stale-ack-snapshot-session');
        expect(host.acceptedSnapshot!.revision, 2);
        expect(host.acceptedSnapshot!.document, 'recovered after Snapshot');
        expect(
          events.where((event) => event.type == NoteEditorHostEventType.recovering),
          hasLength(1),
        );
        expect(
          driver.returningScripts.where(
            (source) => source.contains('requestSnapshot'),
          ),
          hasLength(1),
        );
        expect(drivers, hasLength(1));
        await subscription.cancel();
      },
    );

    test('semantic toolbar command dispatches without document replacement and reconciles its revision', () async {
      await host.initialize();
      await host.openDocument(
        documentId: 'toolbar-note',
        sessionId: 'toolbar-session',
        markdown: 'initial',
      );
      final driver = drivers.single;
      final initialized = await driver.initializeDocument();
      driver.returningScriptHandler = (_) => true;

      final command = host.executeToolbarCommand(
        command: NoteEditorToolbarCommand.bold,
        expectedRevision: 0,
      );
      await Future<void>.delayed(Duration.zero);

      expect(
        driver.returningScripts,
        contains(
          'window.ObservantCodeMirror?.applyToolbarCommand('
          '{"command":"bold","expectedRevision":0})',
        ),
      );
      expect(
        driver.scripts.where((script) => script.contains('replaceDocument')),
        isEmpty,
      );

      driver.sendSnapshot(
        editorId: initialized['editorId'] as String,
        requestId: driver.latestSnapshotRequestId,
        revision: 1,
        document: '**bold text**initial',
        anchor: 2,
        head: 11,
      );
      await command;
      expect(host.isReady, isTrue);
    });

    test(
      'find and source navigation use the live editor with revision fences',
      () async {
        await host.initialize();
        await host.openDocument(
          documentId: 'find-host-note',
          sessionId: 'find-host-session',
          markdown: 'source text',
        );
        await drivers.single.initializeDocument();
        final driver = drivers.single;
        driver.returningScriptHandler = (_) => true;

        expect(
          await host.findInDocument(query: 'text', expectedRevision: 0),
          isTrue,
        );
        await host.goToSourceRange(from: 0, to: 6, expectedRevision: 0);
        expect(
          driver.returningScripts,
          contains(
            'window.ObservantCodeMirror?.findNext('
            '{"query":"text","expectedRevision":0,"backwards":false})',
          ),
        );
        expect(
          driver.returningScripts,
          contains(
            'window.ObservantCodeMirror?.goToSourceRange('
            '{"from":0,"to":6,"expectedRevision":0})',
          ),
        );
        expect(driver.operations, contains('requestNativeFocus'));
        await expectLater(
          host.goToSourceRange(from: 0, to: 6, expectedRevision: 1),
          throwsA(isA<StateError>()),
        );
      },
    );

    test('replace next reconciles the single CodeMirror transaction', () async {
      await host.initialize();
      await host.openDocument(
        documentId: 'replace-next-host-note',
        sessionId: 'replace-next-host-session',
        markdown: 'cat cat',
      );
      final initialized = await drivers.single.initializeDocument();
      final driver = drivers.single;
      driver.returningScriptHandler = (_) => true;

      final replacement = host.replaceNextInDocument(
        query: 'cat',
        replacement: 'fox',
        expectedRevision: 0,
      );
      await Future<void>.delayed(Duration.zero);
      expect(
        driver.returningScripts,
        contains(
          'window.ObservantCodeMirror?.replaceNext('
          '{"query":"cat","replacement":"fox","expectedRevision":0})',
        ),
      );
      driver.sendSnapshot(
        editorId: initialized['editorId'] as String,
        requestId: driver.latestSnapshotRequestId,
        revision: 1,
        document: 'fox cat',
        anchor: 3,
        head: 3,
      );
      expect(await replacement, isTrue);
      expect(host.documentMirrorSnapshot!.document, 'fox cat');
    });

    test(
      'accepts a no-op replacement without advancing the document revision',
      () async {
        await host.initialize();
        await host.openDocument(
          documentId: 'replace-noop-host-note',
          sessionId: 'replace-noop-host-session',
          markdown: 'cat',
        );
        final initialized = await drivers.single.initializeDocument();
        final driver = drivers.single;
        driver.returningScriptHandler = (_) => true;

        final replacement = host.replaceNextInDocument(
          query: 'cat',
          replacement: 'cat',
          expectedRevision: 0,
        );
        await Future<void>.delayed(Duration.zero);
        driver.sendSnapshot(
          editorId: initialized['editorId'] as String,
          requestId: driver.latestSnapshotRequestId,
          revision: 0,
          document: 'cat',
        );
        expect(await replacement, isTrue);
        expect(host.documentMirrorSnapshot!.revision, 0);
      },
    );

    test(
      'replace all reconciles one authoritative CodeMirror transaction',
      () async {
        await host.initialize();
        await host.openDocument(
          documentId: 'replace-host-note',
          sessionId: 'replace-host-session',
          markdown: 'cat cat',
        );
        final initialized = await drivers.single.initializeDocument();
        final driver = drivers.single;
        driver.returningScriptHandler = (_) => 2;

        final replacement = host.replaceAllInDocument(
          query: 'cat',
          replacement: 'kitten',
          expectedRevision: 0,
        );
        await Future<void>.delayed(Duration.zero);
        expect(
          driver.returningScripts,
          contains(
            'window.ObservantCodeMirror?.replaceAll('
            '{"query":"cat","replacement":"kitten","expectedRevision":0})',
          ),
        );
        driver.sendSnapshot(
          editorId: initialized['editorId'] as String,
          requestId: driver.latestSnapshotRequestId,
          revision: 1,
          document: 'kitten kitten',
          anchor: 13,
          head: 13,
        );
        expect(await replacement, 2);
        expect(host.documentMirrorSnapshot!.document, 'kitten kitten');
      },
    );

    test(
      'focus and blur coordinate native WebView focus, CodeMirror DOM and IME',
      () async {
        await host.initialize();
        await host.openDocument(
          documentId: 'note-focus',
          sessionId: 'session-focus',
          markdown: 'keep selection',
        );
        await drivers.single.initializeDocument();

        final driver = drivers.single;
        final beforeFocus = driver.operations.length;
        await host.executeCommand(NoteEditorCommand.focus);
        expect(driver.operations.sublist(beforeFocus), [
          'requestNativeFocus',
          'javascript-result:window.ObservantCodeMirror.focusEditor(); true;',
          'showKeyboard',
        ]);

        final beforeBlur = driver.operations.length;
        await host.executeCommand(NoteEditorCommand.blur);
        expect(driver.operations.sublist(beforeBlur), [
          'javascript-result:window.ObservantCodeMirror.blurEditor(); true;',
          'hideKeyboard',
        ]);
        expect(host.isReady, isTrue);
        expect(host.documentMirrorSnapshot!.document, 'keep selection');
      },
    );

    test('native focus channel failure invalidates the page and recovers a fresh driver', () async {
      await host.initialize();
      await host.openDocument(
        documentId: 'native-focus-failure-note',
        sessionId: 'native-focus-failure-session',
        markdown: 'accepted source',
      );
      final initialized = await drivers.single.initializeDocument();
      drivers.single.nativeFocusFailure = StateError(
        'missing_platform_channel',
      );

      await expectLater(
        host.executeCommand(NoteEditorCommand.focus),
        throwsA(isA<StateError>()),
      );

      for (
        var attempt = 0;
        attempt < 40 &&
            (drivers.length == 1 ||
                !drivers[1].configured ||
                !drivers[1].pageStarted);
        attempt++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(drivers, hasLength(2));
      expect(drivers[1].configured, isTrue);
      expect(drivers[1].pageStarted, isTrue);
      expect(host.isReady, isFalse);

      final recovered = await drivers[1].initializeDocument();
      expect(recovered['document'], 'accepted source');
      expect(recovered['editorId'], isNot(initialized['editorId']));
      expect(host.isReady, isTrue);
    });

    test(
      'opening a new document reuses the page but rotates the editor ID',
      () async {
        await host.initialize();
        await host.openDocument(
          documentId: 'note-1',
          sessionId: 'session-1',
          markdown: 'first',
        );
        final firstPayload = await drivers.single.initializeDocument();

        await host.openDocument(
          documentId: 'note-2',
          sessionId: 'session-2',
          markdown: 'second',
        );
        final secondPayload = drivers.single.latestInitializePayload;

        expect(drivers, hasLength(1));
        expect(secondPayload['editorId'], isNot(firstPayload['editorId']));
        expect(secondPayload['document'], 'second');
        expect(host.isReady, isFalse);

        drivers.single.send({
          'type': 'initialized',
          'editorId': secondPayload['editorId'],
          'sequence': secondPayload['revision'],
        });
        await Future<void>.delayed(Duration.zero);
        expect(host.isReady, isTrue);
      },
    );

    test(
      'read-only mode survives page recovery and resets for a new document',
      () async {
        await host.initialize();
        await host.openDocument(
          documentId: 'readonly-one',
          sessionId: 'readonly-session-one',
          markdown: 'protected source',
        );
        final initial = await drivers.single.initializeDocument();
        expect(initial['readOnly'], isFalse);

        await host.setReadOnly(readOnly: true);
        expect(host.isReadOnly, isTrue);
        expect(
          drivers.single.returningScripts,
          contains('window.ObservantCodeMirror?.setReadOnly(true)'),
        );

        drivers.single.failMainFrame();
        await Future<void>.delayed(Duration.zero);
        expect(drivers, hasLength(2));
        final recovered = await drivers[1].initializeDocument();
        expect(recovered['document'], 'protected source');
        expect(recovered['readOnly'], isTrue);
        expect(host.isReadOnly, isTrue);

        await host.openDocument(
          documentId: 'readonly-two',
          sessionId: 'readonly-session-two',
          markdown: 'editable again',
        );
        final next = drivers[1].latestInitializePayload;
        expect(next['readOnly'], isFalse);
        drivers[1].send({
          'type': 'initialized',
          'editorId': next['editorId'],
          'sequence': next['revision'],
        });
        await Future<void>.delayed(Duration.zero);
        expect(host.isReady, isTrue);
        expect(host.isReadOnly, isFalse);
      },
    );

    test('opening another document waits until the active IME pre-edit range settles', () async {
      await host.initialize();
      await host.openDocument(
        documentId: 'ime-open-current-note',
        sessionId: 'ime-open-current-session',
        markdown: 'current source',
      );
      final initialized = await drivers.single.initializeDocument();
      final driver = drivers.single;

      driver.sendComposition(
        editorId: initialized['editorId'] as String,
        revision: 0,
        compositionSequence: 1,
        composing: true,
      );
      expect(host.isComposing, isTrue);

      final openingNext = host.openDocument(
        documentId: 'ime-open-next-note',
        sessionId: 'ime-open-next-session',
        markdown: 'next source',
      );
      await Future<void>.delayed(Duration.zero);

      expect(host.activeDocumentId, 'ime-open-current-note');
      expect(host.documentMirrorSnapshot!.document, 'current source');
      expect(driver.latestInitializePayload['document'], 'current source');

      driver.sendComposition(
        editorId: initialized['editorId'] as String,
        revision: 0,
        compositionSequence: 2,
        composing: false,
      );
      await openingNext;

      expect(host.activeDocumentId, 'ime-open-next-note');
      expect(host.activeSessionId, 'ime-open-next-session');
      expect(host.isComposing, isFalse);
      final next = driver.latestInitializePayload;
      expect(next['document'], 'next source');
      driver.send({
        'type': 'initialized',
        'editorId': next['editorId'],
        'sequence': next['revision'],
      });
      await Future<void>.delayed(Duration.zero);
      expect(host.isReady, isTrue);
    });

    test('composition end is not settled until the final document revision reaches the mirror', () async {
      await host.initialize();
      await host.openDocument(
        documentId: 'ime-fence-note',
        sessionId: 'ime-fence-session',
        markdown: 'source',
      );
      final initialized = await drivers.single.initializeDocument();
      final driver = drivers.single;

      driver.sendComposition(
        editorId: initialized['editorId'] as String,
        revision: 0,
        compositionSequence: 1,
        composing: true,
      );
      expect(host.isComposing, isTrue);

      // The end event can arrive before CodeMirror's last input change has
      // been delivered to Flutter. The revision fence keeps operations
      // blocked until the mirror catches up.
      driver.sendComposition(
        editorId: initialized['editorId'] as String,
        revision: 1,
        compositionSequence: 2,
        composing: false,
      );
      expect(host.isComposing, isTrue);

      driver.send({
        'type': 'change',
        'editorId': initialized['editorId'],
        'sequence': 1,
        'baseRevision': 0,
        'changes': [
          {'from': 0, 'to': 6, 'insert': 'composed'},
        ],
      });
      expect(host.isComposing, isFalse);
      expect(host.documentMirrorSnapshot!.document, 'composed');

      // Delayed or duplicated state messages cannot reopen a settled range.
      driver.sendComposition(
        editorId: initialized['editorId'] as String,
        revision: 0,
        compositionSequence: 1,
        composing: true,
      );
      expect(host.isComposing, isFalse);
    });

    test('stale Flutter replacement waits for composition then rejects its old revision', () async {
      await host.initialize();
      await host.openDocument(
        documentId: 'ime-stale-replace-note',
        sessionId: 'ime-stale-replace-session',
        markdown: 'source',
      );
      final initialized = await drivers.single.initializeDocument();
      final driver = drivers.single;
      driver.sendComposition(
        editorId: initialized['editorId'] as String,
        revision: 0,
        compositionSequence: 1,
        composing: true,
      );

      final replacement = host.replaceDocument(
        expectedDocumentId: 'ime-stale-replace-note',
        expectedSessionId: 'ime-stale-replace-session',
        expectedRevision: 0,
        markdown: 'old toolbar result',
        selectionAnchor: 0,
        selectionHead: 3,
      );
      await Future<void>.delayed(Duration.zero);
      expect(
        driver.returningScripts.where(
          (script) => script.contains('replaceDocument('),
        ),
        isEmpty,
      );

      driver.sendComposition(
        editorId: initialized['editorId'] as String,
        revision: 1,
        compositionSequence: 2,
        composing: false,
      );
      expect(host.isComposing, isTrue);
      await Future<void>.delayed(Duration.zero);

      expect(
        driver.scripts.where((script) => script.contains('requestSnapshot(')),
        hasLength(1),
      );
      final requestId = driver.latestSnapshotRequestId;
      driver.sendSnapshot(
        editorId: initialized['editorId'] as String,
        requestId: requestId,
        revision: 1,
        document: 'composed',
      );

      await expectLater(
        replacement,
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            'stale_editor_revision',
          ),
        ),
      );
      expect(host.documentMirrorSnapshot!.document, 'composed');
      expect(
        driver.returningScripts.where(
          (script) => script.contains('replaceDocument('),
        ),
        isEmpty,
      );
    });

    test('snapshot waits for platform composition end and reconciles the final mirror', () async {
      await host.initialize();
      await host.openDocument(
        documentId: 'ime-snapshot-note',
        sessionId: 'ime-snapshot-session',
        markdown: 'source',
      );
      final initialized = await drivers.single.initializeDocument();
      final driver = drivers.single;
      driver.sendComposition(
        editorId: initialized['editorId'] as String,
        revision: 0,
        compositionSequence: 1,
        composing: true,
      );

      final snapshotFuture = host.requestSnapshot();
      await Future<void>.delayed(Duration.zero);
      expect(
        driver.scripts.where((script) => script.contains('requestSnapshot(')),
        isEmpty,
      );

      // Composition has ended but the incremental change event is delayed.
      // The authoritative snapshot may now retrieve and reconcile it.
      driver.sendComposition(
        editorId: initialized['editorId'] as String,
        revision: 1,
        compositionSequence: 2,
        composing: false,
      );
      await Future<void>.delayed(Duration.zero);
      expect(
        driver.scripts.any((script) => script.contains('requestSnapshot(')),
        isTrue,
      );
      final requestId = driver.latestSnapshotRequestId;
      driver.sendSnapshot(
        editorId: initialized['editorId'] as String,
        requestId: requestId,
        revision: 1,
        document: 'composed',
      );

      final snapshot = await snapshotFuture;
      expect(snapshot.document, 'composed');
      expect(snapshot.revision, 1);
      expect(host.isComposing, isFalse);
    });

    test('external replacement is a compare-and-swap transaction acknowledged by the mirror', () async {
      await host.initialize();
      await host.openDocument(
        documentId: 'replace-cas-note',
        sessionId: 'replace-cas-session',
        markdown: 'source',
      );
      await drivers.single.initializeDocument();

      final driver = drivers.single;
      final emitted = <NoteEditorHostEvent>[];
      final subscription = host.events.listen(emitted.add);
      driver.returningScriptHandler = (source) {
        if (source.contains('ObservantCodeMirror.replaceDocument(')) {
          expect(source, contains('"expectedRevision":0'));
          driver.send({
            'type': 'change',
            'editorId': driver.latestInitializePayload['editorId'],
            'sequence': 1,
            'baseRevision': 0,
            'changes': [
              {'from': 0, 'to': 6, 'insert': 'updated'},
            ],
          });
        }
        return true;
      };

      await host.replaceDocument(
        expectedDocumentId: 'replace-cas-note',
        expectedSessionId: 'replace-cas-session',
        expectedRevision: 0,
        markdown: 'updated',
        selectionAnchor: 0,
        selectionHead: 7,
      );

      expect(host.documentMirrorSnapshot!.document, 'updated');
      expect(host.documentMirrorSnapshot!.revision, 1);
      expect(
        emitted.where(
          (event) => event.type == NoteEditorHostEventType.documentChanged,
        ),
        hasLength(1),
      );
      expect(
        driver.returningScripts.any(
          (script) =>
              script.contains('replaceDocument(') &&
              script.contains('"expectedRevision":0'),
        ),
        isTrue,
      );
      await subscription.cancel();
    });

    test(
      'stale Host revision rejects replacement before executing JavaScript',
      () async {
        await host.initialize();
        await host.openDocument(
          documentId: 'stale-replace-note',
          sessionId: 'stale-replace-session',
          markdown: 'source',
        );
        await drivers.single.initializeDocument();

        await expectLater(
          host.replaceDocument(
            expectedDocumentId: 'stale-replace-note',
            expectedSessionId: 'stale-replace-session',
            expectedRevision: 1,
            markdown: 'stale replacement',
            selectionAnchor: 0,
            selectionHead: 5,
          ),
          throwsA(
            isA<StateError>().having(
              (error) => error.message,
              'message',
              'stale_editor_revision',
            ),
          ),
        );
        expect(host.documentMirrorSnapshot!.document, 'source');
        expect(
          drivers.single.returningScripts.where(
            (script) => script.contains('ObservantCodeMirror.replaceDocument('),
          ),
          isEmpty,
        );
      },
    );

    test(
      'document and session identity are checked before JavaScript replacement',
      () async {
        await host.initialize();
        await host.openDocument(
          documentId: 'identity-webview-note',
          sessionId: 'identity-webview-session',
          markdown: 'accepted source',
        );
        await drivers.single.initializeDocument();

        await expectLater(
          host.replaceDocument(
            expectedDocumentId: 'previous-webview-note',
            expectedSessionId: 'previous-webview-session',
            expectedRevision: 0,
            markdown: 'stale session overwrite',
            selectionAnchor: 0,
            selectionHead: 5,
          ),
          throwsA(
            isA<StateError>().having(
              (error) => error.message,
              'message',
              'stale_editor_session',
            ),
          ),
        );
        expect(host.documentMirrorSnapshot!.document, 'accepted source');
        expect(
          drivers.single.returningScripts.where(
            (script) => script.contains('ObservantCodeMirror.replaceDocument('),
          ),
          isEmpty,
        );
      },
    );

    test(
      'JavaScript compare-and-swap rejection starts snapshot reconciliation',
      () async {
        await host.initialize();
        await host.openDocument(
          documentId: 'js-stale-replace-note',
          sessionId: 'js-stale-replace-session',
          markdown: 'accepted source',
        );
        await drivers.single.initializeDocument();
        drivers.single.returningScriptHandler = (source) {
          if (source.contains('ObservantCodeMirror.replaceDocument('))
            return false;
          return true;
        };

        await expectLater(
          host.replaceDocument(
            expectedDocumentId: 'js-stale-replace-note',
            expectedSessionId: 'js-stale-replace-session',
            expectedRevision: 0,
            markdown: 'must not overwrite',
            selectionAnchor: 0,
            selectionHead: 4,
          ),
          throwsA(
            isA<StateError>().having(
              (error) => error.message,
              'message',
              'stale_editor_revision',
            ),
          ),
        );
        // Resync is deliberately scheduled asynchronously after the failed
        // compare-and-swap returns; let the Host start the authoritative
        // snapshot request before asserting the JavaScript channel.
        await Future<void>.delayed(Duration.zero);

        expect(host.documentMirrorSnapshot!.document, 'accepted source');
        expect(host.isReady, isFalse);
        expect(
          drivers.single.scripts,
          contains(
            'window.ObservantCodeMirror.requestSnapshot('
            '"host-snapshot-1", "js-stale-replace-note", '
            '"js-stale-replace-session", true);',
          ),
        );

        final payload = drivers.single.latestInitializePayload;
        drivers.single.sendSnapshot(
          editorId: payload['editorId'] as String,
          requestId: drivers.single.latestSnapshotRequestId,
          revision: 1,
          document: 'accepted source',
        );
        await Future<void>.delayed(Duration.zero);
        expect(host.isReady, isTrue);
        expect(host.documentMirrorSnapshot!.revision, 1);
        expect(host.documentMirrorSnapshot!.document, 'accepted source');
      },
    );

    test(
      'selection-only replacement keeps the current document revision',
      () async {
        await host.initialize();
        await host.openDocument(
          documentId: 'selection-replace-note',
          sessionId: 'selection-replace-session',
          markdown: 'same source',
        );
        await drivers.single.initializeDocument();

        await host.replaceDocument(
          expectedDocumentId: 'selection-replace-note',
          expectedSessionId: 'selection-replace-session',
          expectedRevision: 0,
          markdown: 'same source',
          selectionAnchor: 0,
          selectionHead: 4,
        );

        expect(host.documentMirrorSnapshot!.document, 'same source');
        expect(host.documentMirrorSnapshot!.revision, 0);
        expect(host.isReady, isTrue);
      },
    );

    test(
      'page loss retires an unconfirmed external replacement waiter',
      () async {
        await host.initialize();
        await host.openDocument(
          documentId: 'pending-replace-note',
          sessionId: 'pending-replace-session',
          markdown: 'source',
        );
        await drivers.single.initializeDocument();
        drivers.single.returningScriptHandler = (source) => true;

        final pending = host.replaceDocument(
          expectedDocumentId: 'pending-replace-note',
          expectedSessionId: 'pending-replace-session',
          expectedRevision: 0,
          markdown: 'unconfirmed replacement',
          selectionAnchor: 0,
          selectionHead: 5,
        );
        await Future<void>.delayed(Duration.zero);
        drivers.single.failMainFrame();

        await expectLater(pending, throwsA(isA<StateError>()));
        expect(host.isReady, isFalse);
      },
    );

    test('rejects malformed UTF-16 and surrogate-splitting replacements before JavaScript', () async {
      await host.initialize();
      await expectLater(
        host.openDocument(
          documentId: 'malformed-webview-note',
          sessionId: 'malformed-webview-session',
          markdown: String.fromCharCode(0xd800),
        ),
        throwsA(isA<ArgumentError>()),
      );

      await host.openDocument(
        documentId: 'utf16-webview-note',
        sessionId: 'utf16-webview-session',
        markdown: 'A🙂B',
      );
      await drivers.single.initializeDocument();

      await expectLater(
        host.replaceDocument(
          expectedDocumentId: 'utf16-webview-note',
          expectedSessionId: 'utf16-webview-session',
          expectedRevision: 0,
          markdown: 'A🙂B',
          selectionAnchor: 2,
          selectionHead: 2,
        ),
        throwsA(isA<RangeError>()),
      );
      expect(host.documentMirrorSnapshot!.document, 'A🙂B');
      expect(
        drivers.single.returningScripts.where(
          (script) => script.contains('ObservantCodeMirror.replaceDocument('),
        ),
        isEmpty,
      );
    });

    test('ignores events from replaced documents and disposed hosts', () async {
      await host.initialize();
      await host.openDocument(
        documentId: 'note-1',
        sessionId: 'session-1',
        markdown: 'first',
      );
      final firstPayload = await drivers.single.initializeDocument();

      final events = <NoteEditorHostEvent>[];
      final subscription = host.events.listen(events.add);
      await host.openDocument(
        documentId: 'note-2',
        sessionId: 'session-2',
        markdown: 'second',
      );
      final secondPayload = drivers.single.latestInitializePayload;
      drivers.single.send({
        'type': 'initialized',
        'editorId': secondPayload['editorId'],
        'sequence': secondPayload['revision'],
      });
      await Future<void>.delayed(Duration.zero);

      drivers.single.send({
        'type': 'change',
        'editorId': firstPayload['editorId'],
        'sequence': 1,
        'baseRevision': 0,
        'changes': [
          {'from': 0, 'to': 5, 'insert': 'stale'},
        ],
      });
      expect(
        events.where(
          (event) => event.type == NoteEditorHostEventType.documentChanged,
        ),
        isEmpty,
      );

      await host.dispose();
      final eventCountAtDispose = events.length;
      drivers.single.send({
        'type': 'change',
        'editorId': secondPayload['editorId'],
        'sequence': 1,
        'baseRevision': 0,
        'changes': [
          {'from': 0, 'to': 6, 'insert': 'after dispose'},
        ],
      });
      expect(events, hasLength(eventCountAtDispose));
      await subscription.cancel();
    });

    test('recreates the WebView after main-frame failure and restores the accepted mirror', () async {
      await host.initialize();
      await host.openDocument(
        documentId: 'note-1',
        sessionId: 'session-1',
        markdown: 'before',
      );
      final firstPayload = await drivers.single.initializeDocument();

      final events = <NoteEditorHostEvent>[];
      final subscription = host.events.listen(events.add);
      drivers.single.send({
        'type': 'change',
        'editorId': firstPayload['editorId'],
        'sequence': 1,
        'baseRevision': 0,
        'changes': [
          {'from': 0, 'to': 6, 'insert': 'latest mirror'},
        ],
      });

      drivers.single.failMainFrame();
      await Future<void>.delayed(Duration.zero);
      expect(drivers, hasLength(2));
      expect(host.isReady, isFalse);
      expect(host.activeDocumentId, 'note-1');
      expect(
        events.map((event) => event.type),
        contains(NoteEditorHostEventType.recovering),
      );

      final recoveredPayload = await drivers[1].initializeDocument();
      expect(recoveredPayload['document'], 'latest mirror');
      expect(recoveredPayload['revision'], 1);
      expect(recoveredPayload['editorId'], isNot(firstPayload['editorId']));
      expect(host.isReady, isTrue);

      final eventCountAfterRecovery = events.length;
      drivers.first.send({
        'type': 'change',
        'editorId': firstPayload['editorId'],
        'sequence': 2,
        'baseRevision': 1,
        'changes': [
          {'from': 0, 'to': 12, 'insert': 'stale callback'},
        ],
      });
      expect(events, hasLength(eventCountAfterRecovery));
      await subscription.cancel();
    });

    test('treats a local main-frame reload as a new page generation and restores the accepted mirror', () async {
      await host.initialize();
      await host.openDocument(
        documentId: 'note-reload',
        sessionId: 'session-reload',
        markdown: 'before reload',
      );
      final firstPayload = await drivers.single.initializeDocument();

      drivers.single.send({
        'type': 'change',
        'editorId': firstPayload['editorId'],
        'sequence': 1,
        'baseRevision': 0,
        'changes': [
          {'from': 0, 'to': 13, 'insert': 'accepted before reload'},
        ],
      });

      final events = <NoteEditorHostEvent>[];
      final subscription = host.events.listen(events.add);
      drivers.single.reloadMainFrame();
      await Future<void>.delayed(Duration.zero);

      expect(drivers, hasLength(2));
      expect(host.isReady, isFalse);
      expect(
        events.map((event) => event.errorCode),
        contains('editor_page_reloaded'),
      );

      final recoveredPayload = await drivers[1].initializeDocument();
      expect(recoveredPayload['document'], 'accepted before reload');
      expect(recoveredPayload['revision'], 1);
      expect(recoveredPayload['editorId'], isNot(firstPayload['editorId']));
      expect(host.isReady, isTrue);
      await subscription.cancel();
    });

    test(
      'recovers after the native Android renderer termination callback',
      () async {
        await host.initialize();
        await host.openDocument(
          documentId: 'note-renderer',
          sessionId: 'session-renderer',
          markdown: 'before renderer death',
        );
        final firstPayload = await drivers.single.initializeDocument();

        drivers.single.send({
          'type': 'change',
          'editorId': firstPayload['editorId'],
          'sequence': 1,
          'baseRevision': 0,
          'changes': [
            {
              'from': 0,
              'to': 'before renderer death'.length,
              'insert': 'latest accepted mirror',
            },
          ],
        });
        final events = <NoteEditorHostEvent>[];
        final subscription = host.events.listen(events.add);

        drivers.single.terminateRenderer();
        await Future<void>.delayed(Duration.zero);

        expect(drivers, hasLength(2));
        expect(host.isReady, isFalse);
        expect(
          events.map((event) => event.errorCode),
          contains('webview_renderer_terminated'),
        );
        final recovered = await drivers[1].initializeDocument();
        expect(recovered['document'], 'latest accepted mirror');
        expect(recovered['revision'], 1);
        expect(recovered['editorId'], isNot(firstPayload['editorId']));
        expect(host.isReady, isTrue);

        final eventCountAfterRecovery = events.length;
        drivers.first.terminateRenderer();
        drivers.first.send({
          'type': 'change',
          'editorId': firstPayload['editorId'],
          'sequence': 2,
          'baseRevision': 1,
          'changes': [
            {'from': 0, 'to': 22, 'insert': 'stale renderer text'},
          ],
        });
        expect(drivers, hasLength(2));
        expect(events, hasLength(eventCountAfterRecovery));
        await subscription.cancel();
      },
    );

    test('rejects malformed or overlapping changes without mutating the recovery mirror', () async {
      await host.initialize();
      await host.openDocument(
        documentId: 'note-security',
        sessionId: 'session-security',
        markdown: 'abcdef',
      );
      final payload = await drivers.single.initializeDocument();
      final events = <NoteEditorHostEvent>[];
      final subscription = host.events.listen(events.add);

      drivers.single.send({
        'type': 'change',
        'editorId': payload['editorId'],
        'sequence': 1,
        'baseRevision': 0,
        'changes': [
          {'from': 1, 'to': 4, 'insert': 'first'},
          {'from': 3, 'to': 5, 'insert': 'overlap'},
        ],
      });

      expect(
        events.where(
          (event) => event.type == NoteEditorHostEventType.documentChanged,
        ),
        isEmpty,
      );

      await Future<void>.delayed(Duration.zero);
      expect(host.isReady, isFalse);
      expect(
        drivers.single.scripts.last,
        startsWith('window.ObservantCodeMirror.requestSnapshot('),
      );
      drivers.single.sendSnapshot(
        editorId: payload['editorId'] as String,
        requestId: drivers.single.latestSnapshotRequestId,
        revision: 0,
        document: 'abcdef',
      );
      await Future<void>.delayed(Duration.zero);
      expect(host.isReady, isTrue);
      expect(host.documentMirrorSnapshot!.document, 'abcdef');
      expect(host.documentMirrorSnapshot!.revision, 0);
      await subscription.cancel();
    });

    test(
      'keeps accepted mirror atomic and requests a snapshot on a revision gap',
      () async {
        await host.initialize();
        await host.openDocument(
          documentId: 'note-gap',
          sessionId: 'session-gap',
          markdown: 'abcdef',
        );
        final initialized = await drivers.single.initializeDocument();

        drivers.single.send({
          'type': 'change',
          'editorId': initialized['editorId'],
          'sequence': 2,
          'baseRevision': 1,
          'changes': [
            {'from': 1, 'to': 2, 'insert': 'X'},
          ],
        });
        await Future<void>.delayed(Duration.zero);

        expect(host.isReady, isFalse);
        expect(host.documentMirrorSnapshot!.document, 'abcdef');
        expect(host.documentMirrorSnapshot!.revision, 0);
        expect(
          drivers.single.scripts.last,
          startsWith('window.ObservantCodeMirror.requestSnapshot('),
        );

        drivers.single.sendSnapshot(
          editorId: initialized['editorId'] as String,
          requestId: drivers.single.latestSnapshotRequestId,
          revision: 2,
          document: 'aXcdef (authoritative)',
        );
        await Future<void>.delayed(Duration.zero);

        expect(host.isReady, isTrue);
        expect(host.documentMirrorSnapshot!.revision, 2);
        expect(host.documentMirrorSnapshot!.document, 'aXcdef (authoritative)');
        expect(host.documentMirrorSnapshot!.sha256.length, 64);
      },
    );

    test('retries a resync snapshot that predates a change already observed by Dart', () async {
      await host.initialize();
      await host.openDocument(
        documentId: 'note-resync-race',
        sessionId: 'session-resync-race',
        markdown: 'base',
      );
      final initialized = await drivers.single.initializeDocument();

      drivers.single.send({
        'type': 'change',
        'editorId': initialized['editorId'],
        'sequence': 2,
        'baseRevision': 1,
        'changes': [
          {'from': 0, 'to': 4, 'insert': 'second revision'},
        ],
      });
      await Future<void>.delayed(Duration.zero);
      final firstRequestId = drivers.single.latestSnapshotRequestId;

      // A later batch overtakes the first snapshot response in the host.
      drivers.single.send({
        'type': 'change',
        'editorId': initialized['editorId'],
        'sequence': 3,
        'baseRevision': 2,
        'changes': [
          {'from': 0, 'to': 15, 'insert': 'third revision'},
        ],
      });
      drivers.single.sendSnapshot(
        editorId: initialized['editorId'] as String,
        requestId: firstRequestId,
        revision: 2,
        document: 'second revision',
      );
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      expect(host.isReady, isFalse);
      expect(host.documentMirrorSnapshot!.document, 'base');
      final secondRequestId = drivers.single.latestSnapshotRequestId;
      expect(secondRequestId, isNot(firstRequestId));

      drivers.single.sendSnapshot(
        editorId: initialized['editorId'] as String,
        requestId: secondRequestId,
        revision: 3,
        document: 'third revision',
      );
      await Future<void>.delayed(Duration.zero);

      expect(host.isReady, isTrue);
      expect(host.documentMirrorSnapshot!.revision, 3);
      expect(host.documentMirrorSnapshot!.document, 'third revision');
    });

    test('does not advance the resync high-water mark for a malformed change batch', () async {
      await host.initialize();
      await host.openDocument(
        documentId: 'note-resync-invalid-observation',
        sessionId: 'session-resync-invalid-observation',
        markdown: 'base',
      );
      final initialized = await drivers.single.initializeDocument();

      drivers.single.send({
        'type': 'change',
        'editorId': initialized['editorId'],
        'sequence': 2,
        'baseRevision': 1,
        'changes': [
          {'from': 0, 'to': 4, 'insert': 'valid later revision'},
        ],
      });
      await Future<void>.delayed(Duration.zero);
      final requestId = drivers.single.latestSnapshotRequestId;

      // A forged sequence gap with an empty ChangeSet is not a valid batch;
      // it must not force the authoritative snapshot to claim revision 100.
      drivers.single.send({
        'type': 'change',
        'editorId': initialized['editorId'],
        'sequence': 100,
        'baseRevision': 99,
        'changes': [],
      });

      drivers.single.sendSnapshot(
        editorId: initialized['editorId'] as String,
        requestId: requestId,
        revision: 2,
        document: 'authoritative revision two',
      );
      await Future<void>.delayed(Duration.zero);

      expect(host.isReady, isTrue);
      expect(host.documentMirrorSnapshot!.revision, 2);
      expect(
        host.documentMirrorSnapshot!.document,
        'authoritative revision two',
      );
    });

    test(
      'freezes further batches during resync and reconciles only the snapshot',
      () async {
        await host.initialize();
        await host.openDocument(
          documentId: 'note-freeze',
          sessionId: 'session-freeze',
          markdown: 'base',
        );
        final initialized = await drivers.single.initializeDocument();

        drivers.single.send({
          'type': 'change',
          'editorId': initialized['editorId'],
          'sequence': 3,
          'baseRevision': 2,
          'changes': [
            {'from': 0, 'to': 4, 'insert': 'gap'},
          ],
        });
        await Future<void>.delayed(Duration.zero);
        final requestId = drivers.single.latestSnapshotRequestId;

        // While resync is active, partial change messages are observed for
        // revision ordering but never applied to the accepted mirror.
        drivers.single.send({
          'type': 'change',
          'editorId': initialized['editorId'],
          'sequence': 1,
          'baseRevision': 0,
          'changes': [
            {'from': 0, 'to': 4, 'insert': 'untrusted partial'},
          ],
        });
        expect(host.documentMirrorSnapshot!.document, 'base');
        expect(host.documentMirrorSnapshot!.revision, 0);

        drivers.single.sendSnapshot(
          editorId: initialized['editorId'] as String,
          requestId: requestId,
          revision: 3,
          document: 'complete reconciled document',
        );
        await Future<void>.delayed(Duration.zero);

        expect(host.isReady, isTrue);
        expect(
          host.documentMirrorSnapshot!.document,
          'complete reconciled document',
        );
        expect(host.documentMirrorSnapshot!.revision, 3);
      },
    );

    test(
      'rejects invalid overlapping batches without partial mirror mutation',
      () async {
        await host.initialize();
        await host.openDocument(
          documentId: 'note-overlap',
          sessionId: 'session-overlap',
          markdown: 'abcdef',
        );
        final initialized = await drivers.single.initializeDocument();

        drivers.single.send({
          'type': 'change',
          'editorId': initialized['editorId'],
          'sequence': 1,
          'baseRevision': 0,
          'changes': [
            {'from': 1, 'to': 4, 'insert': 'first'},
            {'from': 3, 'to': 5, 'insert': 'overlap'},
          ],
        });
        await Future<void>.delayed(Duration.zero);
        expect(host.documentMirrorSnapshot!.document, 'abcdef');
        expect(host.documentMirrorSnapshot!.revision, 0);
        expect(host.isReady, isFalse);

        drivers.single.sendSnapshot(
          editorId: initialized['editorId'] as String,
          requestId: drivers.single.latestSnapshotRequestId,
          revision: 1,
          document: 'abcdef',
        );
        await Future<void>.delayed(Duration.zero);
        expect(host.documentMirrorSnapshot!.document, 'abcdef');
        expect(host.documentMirrorSnapshot!.revision, 1);
        expect(host.isReady, isTrue);
      },
    );

    test('bounds repeated stale resync snapshots and restores the last accepted mirror', () async {
      await host.initialize();
      await host.openDocument(
        documentId: 'note-stale-snapshot',
        sessionId: 'session-stale-snapshot',
        markdown: 'before',
      );
      final initialized = await drivers.single.initializeDocument();

      drivers.single.send({
        'type': 'change',
        'editorId': initialized['editorId'],
        'sequence': 1,
        'baseRevision': 0,
        'changes': [
          {'from': 0, 'to': 6, 'insert': 'accepted'},
        ],
      });
      expect(host.documentMirrorSnapshot!.document, 'accepted');

      drivers.single.send({
        'type': 'change',
        'editorId': initialized['editorId'],
        'sequence': 4,
        'baseRevision': 3,
        'changes': [
          {'from': 0, 'to': 8, 'insert': 'gap'},
        ],
      });
      await Future<void>.delayed(Duration.zero);
      // A stale snapshot is retried a bounded number of times. Exhausting
      // the retry budget recreates the page from the last accepted mirror.
      for (var attempt = 0; attempt < 3; attempt += 1) {
        final requestId = drivers.single.latestSnapshotRequestId;
        drivers.single.sendSnapshot(
          editorId: initialized['editorId'] as String,
          requestId: requestId,
          revision: 0,
          document: 'stale copy',
        );
        await Future<void>.delayed(Duration.zero);
        await Future<void>.delayed(Duration.zero);
      }

      expect(drivers, hasLength(2));
      final recovered = await drivers[1].initializeDocument();
      expect(recovered['document'], 'accepted');
      expect(recovered['revision'], 1);
      expect(host.isReady, isTrue);
      expect(host.documentMirrorSnapshot!.document, 'accepted');
    });

    test(
      'replacing a session retires its outstanding resync snapshot',
      () async {
        await host.initialize();
        await host.openDocument(
          documentId: 'note-old',
          sessionId: 'session-old',
          markdown: 'old document',
        );
        final oldInitialized = await drivers.single.initializeDocument();
        drivers.single.send({
          'type': 'change',
          'editorId': oldInitialized['editorId'],
          'sequence': 2,
          'baseRevision': 1,
          'changes': [
            {'from': 0, 'to': 3, 'insert': 'gap'},
          ],
        });
        await Future<void>.delayed(Duration.zero);
        final staleRequestId = drivers.single.latestSnapshotRequestId;

        await host.openDocument(
          documentId: 'note-new',
          sessionId: 'session-new',
          markdown: 'new document',
        );
        final newInitialized = drivers.single.latestInitializePayload;

        drivers.single.sendSnapshot(
          editorId: oldInitialized['editorId'] as String,
          requestId: staleRequestId,
          revision: 8,
          document: 'old snapshot must not leak',
        );
        drivers.single.send({
          'type': 'initialized',
          'editorId': newInitialized['editorId'],
          'sequence': newInitialized['revision'],
        });
        await Future<void>.delayed(Duration.zero);

        expect(host.isReady, isTrue);
        expect(host.activeDocumentId, 'note-new');
        expect(host.documentMirrorSnapshot!.document, 'new document');
        expect(host.documentMirrorSnapshot!.revision, 0);
      },
    );

    test('rejects out-of-range selection messages from the bridge', () async {
      await host.initialize();
      await host.openDocument(
        documentId: 'note-selection',
        sessionId: 'session-selection',
        markdown: 'short',
      );
      final payload = await drivers.single.initializeDocument();
      final events = <NoteEditorHostEvent>[];
      final subscription = host.events.listen(events.add);

      drivers.single.sendSelection(
        editorId: payload['editorId'] as String,
        revision: 0,
        selectionSequence: 1,
        anchor: 999,
        head: 0,
        hasFocus: true,
      );

      expect(
        events.where(
          (event) => event.type == NoteEditorHostEventType.selectionChanged,
        ),
        isEmpty,
      );
      await subscription.cancel();
    });

    test(
      'accepts a current-revision Arabic selection and preserves its direction',
      () async {
        await host.initialize();
        await host.openDocument(
          documentId: 'note-selection-arabic',
          sessionId: 'session-selection-arabic',
          markdown: 'مرحبا English 🙂',
        );
        final initialized = await drivers.single.initializeDocument();
        final events = <NoteEditorHostEvent>[];
        final subscription = host.events.listen(events.add);

        drivers.single.sendSelection(
          editorId: initialized['editorId'] as String,
          revision: 0,
          selectionSequence: 1,
          anchor: 'مرحبا'.length,
          head: 0,
          hasFocus: true,
        );

        final selection = events.singleWhere(
          (event) => event.type == NoteEditorHostEventType.selectionChanged,
        );
        expect(selection.revision, 0);
        expect(selection.payload, containsPair('anchor', 'مرحبا'.length));
        expect(selection.payload, containsPair('head', 0));
        expect(selection.payload, containsPair('hasFocus', true));
        await subscription.cancel();
      },
    );

    test('buffers a future selection until its document revision reaches the mirror', () async {
      await host.initialize();
      await host.openDocument(
        documentId: 'note-selection-future',
        sessionId: 'session-selection-future',
        markdown: 'old',
      );
      final initialized = await drivers.single.initializeDocument();
      final events = <NoteEditorHostEvent>[];
      final subscription = host.events.listen(events.add);

      drivers.single.sendSelection(
        editorId: initialized['editorId'] as String,
        revision: 1,
        selectionSequence: 1,
        anchor: 5,
        head: 3,
        hasFocus: true,
      );
      expect(
        events.where(
          (event) => event.type == NoteEditorHostEventType.selectionChanged,
        ),
        isEmpty,
      );

      drivers.single.send({
        'type': 'change',
        'editorId': initialized['editorId'],
        'sequence': 1,
        'baseRevision': 0,
        'changes': [
          {'from': 3, 'to': 3, 'insert': '🙂'},
        ],
      });

      expect(host.documentMirrorSnapshot!.document, 'old🙂');
      expect(events.map((event) => event.type), [
        NoteEditorHostEventType.documentChanged,
        NoteEditorHostEventType.selectionChanged,
      ]);
      final selection = events.last;
      expect(selection.revision, 1);
      expect(selection.payload, containsPair('anchor', 5));
      expect(selection.payload, containsPair('head', 3));
      await subscription.cancel();
    });

    test('ignores stale and duplicate selection sequences', () async {
      await host.initialize();
      await host.openDocument(
        documentId: 'note-selection-stale',
        sessionId: 'session-selection-stale',
        markdown: 'text',
      );
      final initialized = await drivers.single.initializeDocument();
      final events = <NoteEditorHostEvent>[];
      final subscription = host.events.listen(events.add);

      drivers.single.sendSelection(
        editorId: initialized['editorId'] as String,
        revision: 0,
        selectionSequence: 2,
        anchor: 0,
        head: 2,
        hasFocus: true,
      );
      drivers.single.sendSelection(
        editorId: initialized['editorId'] as String,
        revision: 0,
        selectionSequence: 2,
        anchor: 1,
        head: 3,
        hasFocus: true,
      );
      drivers.single.sendSelection(
        editorId: initialized['editorId'] as String,
        revision: 0,
        selectionSequence: 1,
        anchor: 2,
        head: 4,
        hasFocus: true,
      );
      expect(
        events.where(
          (event) => event.type == NoteEditorHostEventType.selectionChanged,
        ),
        hasLength(1),
      );

      drivers.single.send({
        'type': 'change',
        'editorId': initialized['editorId'],
        'sequence': 1,
        'baseRevision': 0,
        'changes': [
          {'from': 4, 'to': 4, 'insert': '!'},
        ],
      });
      drivers.single.sendSelection(
        editorId: initialized['editorId'] as String,
        revision: 0,
        selectionSequence: 3,
        anchor: 0,
        head: 1,
        hasFocus: true,
      );
      expect(
        events.where(
          (event) => event.type == NoteEditorHostEventType.selectionChanged,
        ),
        hasLength(1),
      );
      expect(
        events
            .firstWhere(
              (event) => event.type == NoteEditorHostEventType.selectionChanged,
            )
            .payload,
        containsPair('head', 2),
      );
      await subscription.cancel();
    });

    test('rejects a selection boundary inside a UTF-16 surrogate pair without poisoning the host', () async {
      await host.initialize();
      await host.openDocument(
        documentId: 'note-selection-surrogate',
        sessionId: 'session-selection-surrogate',
        markdown: 'A🙂B',
      );
      final initialized = await drivers.single.initializeDocument();
      final events = <NoteEditorHostEvent>[];
      final subscription = host.events.listen(events.add);

      drivers.single.sendSelection(
        editorId: initialized['editorId'] as String,
        revision: 0,
        selectionSequence: 1,
        anchor: 2,
        head: 2,
        hasFocus: true,
      );
      expect(
        events.where(
          (event) => event.type == NoteEditorHostEventType.selectionChanged,
        ),
        isEmpty,
      );

      drivers.single.sendSelection(
        editorId: initialized['editorId'] as String,
        revision: 0,
        selectionSequence: 2,
        anchor: 3,
        head: 1,
        hasFocus: true,
      );
      final selection = events.singleWhere(
        (event) => event.type == NoteEditorHostEventType.selectionChanged,
      );
      expect(selection.payload, containsPair('anchor', 3));
      expect(selection.payload, containsPair('head', 1));
      expect(host.isReady, isTrue);
      await subscription.cancel();
    });

    test(
      'updates presentation without replacing the active editor session',
      () async {
        await host.initialize();
        await host.openDocument(
          documentId: 'note-presentation',
          sessionId: 'session-presentation',
          markdown: '# Keep source and selection',
        );
        final initialized = await drivers.single.initializeDocument();

        expect(
          initialized['presentation'],
          NoteEditorPresentation.defaults.toJson(),
        );

        const darkArabic = NoteEditorPresentation(
          brightness: 'dark',
          languageTag: 'ar',
          fallbackDirection: 'rtl',
          fontSize: 24,
          lineHeight: 1.7,
          fontFamily: 'monospace',
          surface: '#101318',
          foreground: '#F4F6F8',
          muted: '#B9C1CC',
          accent: '#A8C7FA',
          border: '#424A55',
          selectionBackground: '#344B70',
          activeLineBackground: '#202832',
          gutterBackground: '#171D25',
          gutterForeground: '#A0AAB8',
          cursor: '#A8C7FA',
          viewportWidth: 360,
          viewportHeight: 280,
          devicePixelRatio: 2,
          safeAreaTop: 24,
          safeAreaBottom: 24,
          keyboardInsetBottom: 260,
          keyboardVisible: true,
        );

        await host.updatePresentation(darkArabic);

        expect(host.isReady, isTrue);
        expect(host.activeDocumentId, 'note-presentation');
        expect(host.activeSessionId, 'session-presentation');
        expect(drivers, hasLength(1));
        final script = drivers.single.scripts.last;
        expect(
          script,
          startsWith('window.ObservantCodeMirror?.setPresentation('),
        );
        final match = RegExp(r'setPresentation\((.*)\);').firstMatch(script);
        expect(match, isNotNull);
        expect(jsonDecode(match!.group(1)!)['languageTag'], 'ar');
        expect(jsonDecode(match.group(1)!)['keyboardVisible'], isTrue);
      },
    );

    test(
      'applies presentation changes after page-ready but before document-ready',
      () async {
        await host.initialize();
        await host.openDocument(
          documentId: 'note-presentation-race',
          sessionId: 'session-presentation-race',
          markdown: 'Race-safe presentation',
        );

        // ready creates the JavaScript API and starts initialize(), but the
        // editor has not sent initialized yet.
        drivers.single.send({'type': 'ready'});
        await Future<void>.delayed(Duration.zero);
        expect(host.isReady, isFalse);
        final initializePayload = drivers.single.latestInitializePayload;

        const presentation = NoteEditorPresentation(
          brightness: 'dark',
          languageTag: 'ar',
          fallbackDirection: 'rtl',
          fontSize: 20,
          lineHeight: 1.65,
          fontFamily: 'monospace',
          surface: '#17191D',
          foreground: '#FFFFFF',
          muted: '#C4C7CF',
          accent: '#A8C7FA',
          border: '#50545C',
          selectionBackground: '#344B70',
          activeLineBackground: '#242831',
          gutterBackground: '#1C2027',
          gutterForeground: '#B9C1CC',
          cursor: '#A8C7FA',
          viewportWidth: 360,
          viewportHeight: 260,
          devicePixelRatio: 2,
          safeAreaTop: 24,
          safeAreaBottom: 24,
          keyboardInsetBottom: 280,
          keyboardVisible: true,
        );
        await host.updatePresentation(presentation);

        expect(host.isReady, isFalse);
        expect(
          drivers.single.scripts.last,
          startsWith('window.ObservantCodeMirror?.setPresentation('),
        );
        expect(
          initializePayload['presentation'],
          NoteEditorPresentation.defaults.toJson(),
        );

        drivers.single.send({
          'type': 'initialized',
          'editorId': initializePayload['editorId'],
          'sequence': initializePayload['revision'],
        });
        await Future<void>.delayed(Duration.zero);
        expect(host.isReady, isTrue);
        expect(drivers, hasLength(1));
      },
    );

    test('ignores an unknown snapshot request ID without consuming the pending request', () async {
      await host.initialize();
      await host.openDocument(
        documentId: 'note-correlation-request-id',
        sessionId: 'session-correlation-request-id',
        markdown: 'initial document',
      );
      final initialized = await drivers.single.initializeDocument();

      final pending = host.requestSnapshot(timeout: const Duration(seconds: 1));
      await Future<void>.delayed(Duration.zero);
      final actualRequestId = drivers.single.latestSnapshotRequestId;

      drivers.single.sendSnapshot(
        editorId: initialized['editorId'] as String,
        requestId: 'host-snapshot-999',
        revision: 1,
        document: 'uncorrelated response',
      );
      await Future<void>.delayed(Duration.zero);
      expect(host.documentMirrorSnapshot!.document, 'initial document');
      expect(host.documentMirrorSnapshot!.revision, 0);

      drivers.single.sendSnapshot(
        editorId: initialized['editorId'] as String,
        requestId: actualRequestId,
        revision: 1,
        document: 'correlated response',
      );
      final snapshot = await pending;
      expect(snapshot.document, 'correlated response');
      expect(host.documentMirrorSnapshot!.document, 'correlated response');
      expect(host.documentMirrorSnapshot!.revision, 1);
    });

    test(
      'retries a correlated snapshot checksum error with a fresh request ID',
      () async {
        await host.initialize();
        await host.openDocument(
          documentId: 'note-correlation-error',
          sessionId: 'session-correlation-error',
          markdown: 'last accepted document',
        );
        final initialized = await drivers.single.initializeDocument();

        final pending = host.requestSnapshot(
          timeout: const Duration(seconds: 1),
        );
        await Future<void>.delayed(Duration.zero);
        final firstRequestId = drivers.single.latestSnapshotRequestId;

        drivers.single.sendSnapshotError(
          editorId: initialized['editorId'] as String,
          requestId: firstRequestId,
          code: 'snapshot_checksum_failed',
        );
        await Future<void>.delayed(Duration.zero);
        final retryRequestId = drivers.single.latestSnapshotRequestId;
        expect(retryRequestId, isNot(firstRequestId));
        expect(host.documentMirrorSnapshot!.document, 'last accepted document');
        expect(host.documentMirrorSnapshot!.revision, 0);

        drivers.single.sendSnapshot(
          editorId: initialized['editorId'] as String,
          requestId: retryRequestId,
          revision: 1,
          document: 'verified retry snapshot',
        );
        final snapshot = await pending;
        expect(snapshot.document, 'verified retry snapshot');
        expect(host.documentMirrorSnapshot!.revision, 1);
      },
    );

    test(
      'rejects a snapshot response echoed from a different session',
      () async {
        await host.initialize();
        await host.openDocument(
          documentId: 'note-correlation-session',
          sessionId: 'session-correlation-session',
          markdown: 'accepted document',
        );
        final initialized = await drivers.single.initializeDocument();

        final pending = host.requestSnapshot(
          timeout: const Duration(seconds: 1),
        );
        await Future<void>.delayed(Duration.zero);
        drivers.single.sendSnapshot(
          editorId: initialized['editorId'] as String,
          requestId: drivers.single.latestSnapshotRequestId,
          revision: 1,
          document: 'foreign snapshot',
          sessionId: 'session-foreign',
        );

        await expectLater(pending, throwsA(isA<StateError>()));
        expect(
          drivers.single.scripts.where(
            (script) => script.startsWith(
              'window.ObservantCodeMirror.requestSnapshot(',
            ),
          ),
          hasLength(1),
        );
        expect(host.documentMirrorSnapshot!.document, 'accepted document');
        expect(host.documentMirrorSnapshot!.revision, 0);
      },
    );

    test(
      'retries a snapshot checksum mismatch with fresh request correlation',
      () async {
        await host.initialize();
        await host.openDocument(
          documentId: 'note-correlation-checksum',
          sessionId: 'session-correlation-checksum',
          markdown: 'accepted document',
        );
        final initialized = await drivers.single.initializeDocument();

        final pending = host.requestSnapshot(
          timeout: const Duration(seconds: 1),
        );
        await Future<void>.delayed(Duration.zero);
        final firstRequestId = drivers.single.latestSnapshotRequestId;
        drivers.single.sendSnapshot(
          editorId: initialized['editorId'] as String,
          requestId: firstRequestId,
          revision: 1,
          document: 'tampered snapshot',
          checksum: List.filled(64, '0').join(),
        );
        await Future<void>.delayed(Duration.zero);
        final retryRequestId = drivers.single.latestSnapshotRequestId;
        expect(retryRequestId, isNot(firstRequestId));
        expect(host.documentMirrorSnapshot!.document, 'accepted document');
        expect(host.documentMirrorSnapshot!.revision, 0);
        drivers.single.sendSnapshot(
          editorId: initialized['editorId'] as String,
          requestId: retryRequestId,
          revision: 1,
          document: 'verified fresh snapshot',
        );
        final accepted = await pending;
        expect(accepted.document, 'verified fresh snapshot');
        expect(
          host.documentMirrorSnapshot!.document,
          'verified fresh snapshot',
        );
        expect(host.documentMirrorSnapshot!.revision, 1);
      },
    );

    test(
      'ignores duplicate snapshot replies after consuming the request once',
      () async {
        await host.initialize();
        await host.openDocument(
          documentId: 'note-correlation-duplicate',
          sessionId: 'session-correlation-duplicate',
          markdown: 'initial',
        );
        final initialized = await drivers.single.initializeDocument();

        final pending = host.requestSnapshot(
          timeout: const Duration(seconds: 1),
        );
        await Future<void>.delayed(Duration.zero);
        final requestId = drivers.single.latestSnapshotRequestId;
        drivers.single.sendSnapshot(
          editorId: initialized['editorId'] as String,
          requestId: requestId,
          revision: 1,
          document: 'first accepted snapshot',
        );
        final snapshot = await pending;
        expect(snapshot.document, 'first accepted snapshot');

        drivers.single.sendSnapshot(
          editorId: initialized['editorId'] as String,
          requestId: requestId,
          revision: 2,
          document: 'duplicate must not overwrite',
        );
        await Future<void>.delayed(Duration.zero);

        expect(
          host.documentMirrorSnapshot!.document,
          'first accepted snapshot',
        );
        expect(host.documentMirrorSnapshot!.revision, 1);
      },
    );

    test(
      'ignores a delayed snapshot response after its request timed out',
      () async {
        await host.initialize();
        await host.openDocument(
          documentId: 'note-correlation-timeout',
          sessionId: 'session-correlation-timeout',
          markdown: 'last accepted copy',
        );
        // Retain the renderer that owns this request. A public snapshot timeout
        // starts page recovery, so the host may already have created a new one.
        final driver = drivers.single;
        final initialized = await driver.initializeDocument();

        final pending = host.requestSnapshot(
          timeout: const Duration(milliseconds: 25),
        );
        await Future<void>.delayed(Duration.zero);
        final requestId = driver.latestSnapshotRequestId;
        await expectLater(pending, throwsA(isA<TimeoutException>()));
        await Future<void>.delayed(Duration.zero);

        driver.sendSnapshot(
          editorId: initialized['editorId'] as String,
          requestId: requestId,
          revision: 9,
          document: 'late uncorrelated copy',
        );
        await Future<void>.delayed(Duration.zero);

        expect(host.documentMirrorSnapshot!.document, 'last accepted copy');
        expect(host.documentMirrorSnapshot!.revision, 0);
      },
    );

    test(
      'acknowledges each accepted ChangeBatch so the JS outbox can drain FIFO',
      () async {
        await host.initialize();
        await host.openDocument(
          documentId: 'note-outbox-ack',
          sessionId: 'session-outbox-ack',
          markdown: 'a',
        );
        final initialized = await drivers.single.initializeDocument();

        drivers.single.send({
          'type': 'change',
          'editorId': initialized['editorId'],
          'sequence': 1,
          'baseRevision': 0,
          'changes': [
            {'from': 1, 'to': 1, 'insert': 'b'},
          ],
        });
        await Future<void>.delayed(Duration.zero);

        expect(host.documentMirrorSnapshot!.document, 'ab');
        expect(host.documentMirrorSnapshot!.revision, 1);
        expect(
          drivers.single.returningScripts,
          contains(
            'window.ObservantCodeMirror.acknowledgeChangeBatchWithDiagnostics(1);',
          ),
        );
      },
    );

    test('an acknowledgement rejection enters snapshot recovery without losing mirror state', () async {
      await host.initialize();
      await host.openDocument(
        documentId: 'note-outbox-ack-rejected',
        sessionId: 'session-outbox-ack-rejected',
        markdown: 'a',
      );
      final initialized = await drivers.single.initializeDocument();

      drivers.single.healthCheckResult = false;
      drivers.single.send({
        'type': 'change',
        'editorId': initialized['editorId'],
        'sequence': 1,
        'baseRevision': 0,
        'changes': [
          {'from': 1, 'to': 1, 'insert': 'b'},
        ],
      });
      await Future<void>.delayed(Duration.zero);

      expect(host.documentMirrorSnapshot!.document, 'ab');
      expect(host.documentMirrorSnapshot!.revision, 1);
      expect(host.isReady, isFalse);

      drivers.single.healthCheckResult = true;
      drivers.single.sendSnapshot(
        editorId: initialized['editorId'] as String,
        requestId: drivers.single.latestSnapshotRequestId,
        revision: 1,
        document: 'ab',
      );
      await Future<void>.delayed(Duration.zero);

      expect(host.documentMirrorSnapshot!.document, 'ab');
      expect(host.documentMirrorSnapshot!.revision, 1);
      expect(host.isReady, isTrue);
    });

    test('outbox pressure triggers bounded snapshot resync and resumes from its fence', () async {
      await host.initialize();
      await host.openDocument(
        documentId: 'note-outbox-pressure',
        sessionId: 'session-outbox-pressure',
        markdown: 'initial',
      );
      final initialized = await drivers.single.initializeDocument();

      drivers.single.sendOutboxOverflow(
        editorId: initialized['editorId'] as String,
        sequence: 4,
        acknowledgedRevision: 0,
        queueDepth: 33,
        queuedBytes: 270000,
        reason: 'max_pending_batches',
      );
      await Future<void>.delayed(Duration.zero);

      expect(host.isReady, isFalse);
      expect(host.documentMirrorSnapshot!.document, 'initial');
      expect(host.documentMirrorSnapshot!.revision, 0);
      final requestScript = drivers.single.scripts.lastWhere(
        (value) =>
            value.startsWith('window.ObservantCodeMirror.requestSnapshot('),
      );
      expect(requestScript, contains('true);'));

      final requestId = drivers.single.latestSnapshotRequestId;
      drivers.single.sendSnapshot(
        editorId: initialized['editorId'] as String,
        requestId: requestId,
        revision: 4,
        document: 'full snapshot after pressure',
      );
      await Future<void>.delayed(Duration.zero);

      expect(host.isReady, isTrue);
      expect(host.documentMirrorSnapshot!.revision, 4);
      expect(
        host.documentMirrorSnapshot!.document,
        'full snapshot after pressure',
      );
      expect(
        drivers.single.returningScripts,
        contains(
          'window.ObservantCodeMirror.resumeOutboxFromSnapshot('
          '"$requestId", 4, "note-outbox-pressure", '
          '"session-outbox-pressure");',
        ),
      );
    });

    test(
      'recreates the page when outbox pressure metrics are malformed or forged',
      () async {
        await host.initialize();
        await host.openDocument(
          documentId: 'note-outbox-invalid',
          sessionId: 'session-outbox-invalid',
          markdown: 'safe',
        );
        final initialized = await drivers.single.initializeDocument();
        final events = <NoteEditorHostEvent>[];
        final subscription = host.events.listen(events.add);

        drivers.single.sendOutboxOverflow(
          editorId: initialized['editorId'] as String,
          sequence: 1,
          acknowledgedRevision: 2,
          queueDepth: 33,
        );
        await Future<void>.delayed(Duration.zero);

        expect(drivers, hasLength(2));
        expect(
          events.any((event) => event.errorCode == 'protocol_mismatch'),
          isTrue,
        );
        expect(
          drivers.first.scripts.where(
            (value) =>
                value.startsWith('window.ObservantCodeMirror.requestSnapshot('),
          ),
          isEmpty,
        );

        final restored = await drivers[1].initializeDocument();
        expect(restored['document'], 'safe');
        expect(restored['revision'], 0);
        expect(restored['editorId'], isNot(initialized['editorId']));
        expect(host.isReady, isTrue);
        expect(
          events
              .where((event) => event.payload != null)
              .every(
                (event) => event.payload!.keys.toSet().difference({
                  'category',
                  'action',
                }).isEmpty,
              ),
          isTrue,
        );
        await subscription.cancel();
      },
    );

    test(
      'a newer overflow signal supersedes an in-flight recovery snapshot',
      () async {
        await host.initialize();
        await host.openDocument(
          documentId: 'note-outbox-race',
          sessionId: 'session-outbox-race',
          markdown: 'base',
        );
        final initialized = await drivers.single.initializeDocument();

        drivers.single.sendOutboxOverflow(
          editorId: initialized['editorId'] as String,
          sequence: 2,
          acknowledgedRevision: 0,
          queueDepth: 33,
        );
        await Future<void>.delayed(Duration.zero);
        final firstRequestId = drivers.single.latestSnapshotRequestId;

        drivers.single.sendOutboxOverflow(
          editorId: initialized['editorId'] as String,
          sequence: 5,
          acknowledgedRevision: 0,
          queueDepth: 33,
          queuedBytes: 280000,
          reason: 'recovery_queue_overflow',
        );
        drivers.single.sendSnapshot(
          editorId: initialized['editorId'] as String,
          requestId: firstRequestId,
          revision: 2,
          document: 'snapshot too old',
        );
        // The rejected response completes an asynchronous request Future;
        // wait for its bounded retry to dispatch the next correlation ID.
        for (var attempt = 0; attempt < 10; attempt += 1) {
          final requestCount = drivers.single.scripts
              .where(
                (script) => script.startsWith(
                  'window.ObservantCodeMirror.requestSnapshot(',
                ),
              )
              .length;
          if (requestCount >= 2) break;
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }

        expect(host.isReady, isFalse);
        expect(host.documentMirrorSnapshot!.document, 'base');
        final secondRequestId = drivers.single.latestSnapshotRequestId;
        expect(secondRequestId, isNot(firstRequestId));

        drivers.single.sendSnapshot(
          editorId: initialized['editorId'] as String,
          requestId: secondRequestId,
          revision: 5,
          document: 'latest snapshot',
        );
        await Future<void>.delayed(Duration.zero);

        expect(host.isReady, isTrue);
        expect(host.documentMirrorSnapshot!.revision, 5);
        expect(host.documentMirrorSnapshot!.document, 'latest snapshot');
      },
    );

    test('retires snapshot requests when the page is replaced', () async {
      await host.initialize();
      await host.openDocument(
        documentId: 'note-1',
        sessionId: 'session-1',
        markdown: 'safe mirror',
      );
      await drivers.single.initializeDocument();

      final pendingSnapshot = host.requestSnapshot(
        timeout: const Duration(seconds: 2),
      );
      await Future<void>.delayed(Duration.zero);
      drivers.single.failMainFrame();

      await expectLater(pendingSnapshot, throwsA(isA<StateError>()));
    });

    test(
      'checks the live page on resume and rebuilds an unresponsive view',
      () async {
        await host.initialize();
        await host.openDocument(
          documentId: 'note-1',
          sessionId: 'session-1',
          markdown: 'saved mirror',
        );
        await drivers.single.initializeDocument();
        drivers.single.healthCheckResult = false;

        await host.handleAppResume();

        expect(drivers, hasLength(2));
        expect(host.isReady, isFalse);
        final recoveredPayload = await drivers[1].initializeDocument();
        expect(recoveredPayload['document'], 'saved mirror');
        expect(host.isReady, isTrue);
      },
    );

    test(
      'close clears the document and dispose destroys the page EditorView',
      () async {
        await host.initialize();
        await host.openDocument(
          documentId: 'note-1',
          sessionId: 'session-1',
          markdown: 'private document',
        );
        await drivers.single.initializeDocument();

        await host.closeDocument();
        expect(host.isReady, isFalse);
        expect(host.activeDocumentId, isNull);
        expect(
          drivers.single.returningScripts,
          contains('window.ObservantCodeMirror?.closeDocument()'),
        );

        await host.openDocument(
          documentId: 'note-2',
          sessionId: 'session-2',
          markdown: 'second',
        );
        await drivers.single.initializeDocument();
        await host.closeDocument();
        await host.dispose();

        expect(
          drivers.single.scripts,
          contains('window.ObservantCodeMirror?.disposeEditor();'),
        );
      },
    );

    test('bounds automatic recovery and allows an explicit Retry', () async {
      await host.initialize();
      await host.openDocument(
        documentId: 'note-1',
        sessionId: 'session-1',
        markdown: 'safe copy',
      );
      await drivers.single.initializeDocument();

      drivers.single.failMainFrame();
      await Future<void>.delayed(Duration.zero);
      expect(drivers, hasLength(2));

      drivers[1].failMainFrame();
      await Future<void>.delayed(Duration.zero);
      expect(drivers, hasLength(2));
      expect(host.isReady, isFalse);

      await host.initialize();
      expect(drivers, hasLength(3));
      final retryPayload = await drivers[2].initializeDocument();
      expect(retryPayload['document'], 'safe copy');
      expect(host.isReady, isTrue);
    });

    test(
      'resolves attachment requests through Dart and returns metadata only',
      () async {
        await host.initialize();
        await host.openDocument(
          documentId: 'note-attachment',
          sessionId: 'session-attachment',
          markdown: '![x](observant-attachment://asset_1)',
        );
        final initialized = await drivers.single.initializeDocument();
        final events = <NoteEditorHostEvent>[];
        final subscription = host.events.listen(events.add);
        drivers.single.send({
          'type': 'resolveAttachment',
          'editorId': initialized['editorId'],
          'requestId': 'attachment-1',
          'attachmentId': 'asset_1',
          'revision': 0,
        });
        await Future<void>.delayed(Duration.zero);
        final request = events.singleWhere(
          (event) => event.type == NoteEditorHostEventType.attachmentRequested,
        );
        expect(request.payload, {
          'requestId': 'attachment-1',
          'attachmentId': 'asset_1',
        });
        final descriptor = NoteEditorAttachmentDescriptor.available(
          attachmentId: 'asset_1',
          fileName: 'diagram.png',
          mimeType: 'image/png',
          sizeBytes: 12,
        );
        expect(
          await host.respondToAttachmentRequest(
            requestId: 'attachment-1',
            result: descriptor,
          ),
          isTrue,
        );
        final responseScript = drivers.single.returningScripts.last;
        expect(responseScript, contains('resolveAttachment('));
        expect(responseScript, contains('diagram.png'));
        expect(responseScript, isNot(contains('localPath')));
        expect(responseScript, isNot(contains('/private/')));
        await subscription.cancel();
      },
    );

    test(
      'retires pending attachment requests when the document session changes',
      () async {
        await host.initialize();
        await host.openDocument(
          documentId: 'note-old',
          sessionId: 'session-old',
          markdown: 'old',
        );
        final initialized = await drivers.single.initializeDocument();
        drivers.single.send({
          'type': 'resolveAttachment',
          'editorId': initialized['editorId'],
          'requestId': 'attachment-2',
          'attachmentId': 'asset_old',
          'revision': 0,
        });
        await Future<void>.delayed(Duration.zero);
        await host.openDocument(
          documentId: 'note-new',
          sessionId: 'session-new',
          markdown: 'new',
        );
        await drivers.single.initializeDocument();
        expect(
          await host.respondToAttachmentRequest(
            requestId: 'attachment-2',
            result: const NoteEditorAttachmentDescriptor.unavailable(
              attachmentId: 'asset_old',
            ),
          ),
          isFalse,
        );
        expect(
          drivers.single.returningScripts.where(
            (script) => script.contains('resolveAttachment('),
          ),
          isEmpty,
        );
      },
    );

    test(
      'retains the ChangeBatch creation failure through snapshot recovery',
      () async {
        await host.initialize();
        await host.openDocument(
          documentId: 'batch-creation-diagnostic',
          sessionId: 'session-batch-creation-diagnostic',
          markdown: 'before',
        );
        final initialized = await drivers.single.initializeDocument();

        drivers.single.sendOutboxOverflow(
          editorId: initialized['editorId'] as String,
          sequence: 1,
          acknowledgedRevision: 0,
          queueDepth: 0,
          queuedBytes: 0,
          reason: 'invalid_batch',
          failureStage: 'change_batch_creation',
          failureCode: 'transaction_length_mismatch',
          inFlight: false,
        );
        await Future<void>.delayed(Duration.zero);

        expect(host.isReady, isFalse);
        final requestId = drivers.single.latestSnapshotRequestId;
        drivers.single.sendSnapshot(
          editorId: initialized['editorId'] as String,
          requestId: requestId,
          revision: 1,
          document: 'after authoritative Snapshot',
        );
        await Future<void>.delayed(Duration.zero);

        expect(host.isReady, isTrue);
        expect(host.documentMirrorSnapshot!.revision, 1);
        expect(
          host.documentMirrorSnapshot!.document,
          'after authoritative Snapshot',
        );
        expect(
          NoteLogService.instance.entries.any(
            (entry) =>
                entry.event == 'mirror_resync_started_editor_outbox_overflow' &&
                entry.metadata['phase'] == 'change_batch_creation' &&
                entry.metadata['failure_code'] == 'transaction_length_mismatch',
          ),
          isTrue,
        );
      },
    );
  });
}
