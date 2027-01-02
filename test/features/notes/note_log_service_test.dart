import 'dart:convert';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/services/note_log_service.dart';

void main() {
  late Directory temporaryDirectory;
  late NoteLogService service;

  setUp(() async {
    temporaryDirectory = await Directory.systemTemp.createTemp('notes-log-test-');
    service = NoteLogService.forTesting(() async => temporaryDirectory);
    await service.initialize();
  });

  tearDown(() async {
    await service.flush();
    service.dispose();
    if (await temporaryDirectory.exists()) {
      await temporaryDirectory.delete(recursive: true);
    }
  });

  test(
    'drains session lifecycle writes started inside a FakeAsync zone',
    () async {
      final fakeAsync = FakeAsync();
      late String sessionId;

      fakeAsync.run((clock) {
        sessionId = service.startSession(scope: 'note_editor');
        service.endSession(sessionId);
        expect(
          clock.pendingTimers,
          isEmpty,
          reason: 'diagnostics persistence timers must not be captured by FakeAsync',
        );
      });

      await service.flush().timeout(const Duration(seconds: 5));

      final logFile = File(
        '${temporaryDirectory.path}${Platform.pathSeparator}notes'
        '${Platform.pathSeparator}logs'
        '${Platform.pathSeparator}notes-debug.jsonl',
      );
      final records = (await logFile.readAsLines())
          .map((line) => jsonDecode(line) as Map<String, dynamic>)
          .toList();
      expect(
        records.map((record) => record['event']),
        containsAll(['session_started', 'session_ended']),
      );
      expect(
        records.every((record) => record['session_id'] == sessionId),
        isTrue,
      );
    },
  );

  test('persists allowlisted FTS health and SQLite message classes', () async {
    service.log(
      level: 'error',
      scope: 'notes.database',
      event: 'search_index_rebuild_failed',
      metadata: const {
        'sqlite_error_detail': 'no_such_column',
        'fts_columns_valid': false,
        'fts_shadow_tables_present': true,
        'fts_trigger_count': 9,
        'fts_row_count': 12,
        'fts_page_count': 10,
        'fts_pending_page_count': 2,
        'fts_stale_page_count': 3,
        'sqlite_message': 'SELECT * FROM private_note_table',
      },
    );
    await service.flush();

    final encoded = jsonEncode(service.entries.single.toJson());
    expect(encoded, contains('"sqlite_error_detail":"no_such_column"'));
    expect(encoded, contains('"fts_columns_valid":false'));
    expect(encoded, contains('"fts_shadow_tables_present":true'));
    expect(encoded, contains('"fts_trigger_count":9'));
    expect(encoded, contains('"fts_row_count":12'));
    expect(encoded, contains('"fts_page_count":10'));
    expect(encoded, contains('"fts_pending_page_count":2'));
    expect(encoded, contains('"fts_stale_page_count":3'));
    expect(encoded, isNot(contains('private_note_table')));
    expect(encoded, isNot(contains('sqlite_message')));
  });

  test('persists editor queue, IME and frame phase timing without private content', () async {
    service.log(
      level: 'debug',
      scope: 'notes.editor.webview.ime',
      event: 'ime_composition_state_changed',
      metadata: const {
        'composition_sequence': 4,
        'composition_duration_ms': 318,
        'composition_revision_fence': 9,
        'composing': false,
        'queue_wait_ms': 12,
        'command_duration_ms': 7,
        'focus_duration_ms': 3,
        'wait_duration_ms': 318,
        'timeout_ms': 5000,
        'ime_blur_duration_ms': 2,
        'frame_phase_sum_us': 16600,
        'frame_unattributed_us': 66,
        'note_body': 'must never be persisted',
      },
    );

    final metadata = service.entries.single.metadata;
    expect(metadata['composition_sequence'], 4);
    expect(metadata['composition_duration_ms'], 318);
    expect(metadata['composition_revision_fence'], 9);
    expect(metadata['composing'], false);
    expect(metadata['queue_wait_ms'], 12);
    expect(metadata['command_duration_ms'], 7);
    expect(metadata['focus_duration_ms'], 3);
    expect(metadata['wait_duration_ms'], 318);
    expect(metadata['timeout_ms'], 5000);
    expect(metadata['ime_blur_duration_ms'], 2);
    expect(metadata['frame_phase_sum_us'], 16600);
    expect(metadata['frame_unattributed_us'], 66);
    expect(metadata.containsKey('note_body'), isFalse);
    expect(jsonEncode(service.entries.single.toJson()), isNot(contains('must never be persisted')));
  });

  test(
    'persists CodeMirror ACK and Outbox metrics through JSONL without unsafe data',
    () async {
      service.log(
        level: 'debug',
        scope: 'notes.editor.webview.ack',
        event: 'change_batch_acknowledged',
        durationMs: 17,
        metadata: const {
          'revision': 12,
          'accepted': true,
          'ack_call_round_trip_ms': 17,
          'lastAckLatencyMs': 14,
          'lastSentRevision': 12,
          'lastAcknowledgedRevision': 12,
          'pendingBatches': 0,
          'pendingBytes': 0,
          'oldestPendingAgeMs': 0,
          'inFlightAgeMs': 0,
          'inFlight': false,
          'blocked': false,
          'awaitingSnapshotAck': false,
          'note_body': 'private ACK payload must not be written',
          'unknown_payload': 'private metadata must not be written',
        },
      );
      service.log(
        level: 'warning',
        scope: 'notes.editor.webview',
        event: 'editor_outbox_overflow',
        metadata: const {
          'reason': 'max_pending_batches',
          'sequence': 13,
          'observedRevision': 13,
          'mirror_revision': 12,
          'lastSentRevision': 13,
          'acknowledgedRevision': 12,
          'queueDepth': 9,
          'queuedBytes': 4096,
          'pendingBatches': 8,
          'pendingBytes': 3800,
          'inFlight': true,
          'lastAckLatencyMs': 21,
          'queueAgeMs': 600,
          'inFlightAgeMs': 500,
          'private_title': 'private note title must not be persisted',
          'raw_markdown': '# private note contents',
        },
      );
      service.log(
        level: 'warning',
        scope: 'notes.editor.webview',
        event: 'editor_outbox_invalid_batch',
        metadata: const {'reason': 'invalid_batch'},
      );
      service.log(
        level: 'warning',
        scope: 'notes.editor.webview',
        event: 'editor_outbox_encoding_failed',
        metadata: const {'reason': 'message_encoding_failed'},
      );
      service.log(
        level: 'warning',
        scope: 'notes.editor.webview',
        event: 'editor_outbox_recovery_queue_overflow',
        metadata: const {'reason': 'recovery_queue_overflow'},
      );
      service.log(
        level: 'warning',
        scope: 'notes.editor.webview',
        event: 'editor_outbox_overflow_untrusted_reason',
        metadata: const {
          'reason': 'private note title is not a diagnostic reason',
          'queue_depth': 9,
        },
      );
      await service.flush();

      final logFile = File(
        '${temporaryDirectory.path}${Platform.pathSeparator}notes'
        '${Platform.pathSeparator}logs'
        '${Platform.pathSeparator}notes-debug.jsonl',
      );
      final records = (await logFile.readAsLines())
          .map((line) => jsonDecode(line) as Map<String, dynamic>)
          .toList(growable: false);
      Map<String, dynamic> metadataFor(String event) {
        final record = records.singleWhere(
          (entry) => entry['event'] == event,
        );
        return record['metadata'] as Map<String, dynamic>;
      }

      final ack = metadataFor('change_batch_acknowledged');
      expect(ack, containsPair('accepted', true));
      expect(ack, containsPair('ack_call_round_trip_ms', 17));
      expect(ack, containsPair('last_ack_latency_ms', 14));
      expect(ack, containsPair('last_sent_revision', 12));
      expect(ack, containsPair('last_acknowledged_revision', 12));
      expect(ack, containsPair('pending_batches', 0));
      expect(ack, containsPair('pending_bytes', 0));
      expect(ack, containsPair('oldest_pending_age_ms', 0));
      expect(ack, containsPair('in_flight_age_ms', 0));
      expect(ack, containsPair('in_flight', false));
      expect(ack, containsPair('blocked', false));
      expect(ack, containsPair('awaiting_snapshot_ack', false));

      final overflow = metadataFor('editor_outbox_overflow');
      expect(overflow, containsPair('reason', 'max_pending_batches'));
      expect(overflow, containsPair('observed_revision', 13));
      expect(overflow, containsPair('mirror_revision', 12));
      expect(overflow, containsPair('last_sent_revision', 13));
      expect(overflow, containsPair('acknowledged_revision', 12));
      expect(overflow, containsPair('queue_depth', 9));
      expect(overflow, containsPair('queued_bytes', 4096));
      expect(overflow, containsPair('pending_batches', 8));
      expect(overflow, containsPair('pending_bytes', 3800));
      expect(overflow, containsPair('in_flight', true));
      expect(overflow, containsPair('last_ack_latency_ms', 21));
      expect(overflow, containsPair('queue_age_ms', 600));
      expect(overflow, containsPair('in_flight_age_ms', 500));

      final invalidBatch = metadataFor('editor_outbox_invalid_batch');
      expect(invalidBatch, containsPair('reason', 'invalid_batch'));
      final encodingFailed = metadataFor('editor_outbox_encoding_failed');
      expect(
        encodingFailed,
        containsPair('reason', 'message_encoding_failed'),
      );

      final recoveryOverflow = metadataFor(
        'editor_outbox_recovery_queue_overflow',
      );
      expect(
        recoveryOverflow,
        containsPair('reason', 'recovery_queue_overflow'),
      );

      final untrustedReason = metadataFor(
        'editor_outbox_overflow_untrusted_reason',
      );
      expect(untrustedReason, isNot(contains('reason')));
      expect(untrustedReason, containsPair('queue_depth', 9));

      final storedText = await logFile.readAsString();
      expect(storedText, isNot(contains('private ACK payload')));
      expect(storedText, isNot(contains('private metadata')));
      expect(storedText, isNot(contains('private note title')));
      expect(storedText, isNot(contains('private note contents')));
      expect(storedText, isNot(contains('private_title')));
      expect(storedText, isNot(contains('raw_markdown')));
    },
  );

  test(
    'persists suppressed-frame maxima and bottleneck counts without raw content',
    () async {
      service.log(
        level: 'warning',
        scope: 'performance',
        event: 'frame_over_budget_suppressed_summary',
        metadata: const {
          'suppressed_frame_count': 4,
          'suppressed_max_frame_total_us': 92000,
          'suppressed_max_frame_build_us': 24000,
          'suppressed_max_frame_raster_us': 31000,
          'suppressed_max_frame_vsync_overhead_us': 47000,
          'suppressed_build_bottleneck_count': 1,
          'suppressed_raster_bottleneck_count': 1,
          'suppressed_vsync_bottleneck_count': 2,
          'suppressed_mixed_bottleneck_count': 4,
          'suppressed_build_raster_bottleneck_count': 1,
          'suppressed_build_vsync_bottleneck_count': 1,
          'suppressed_raster_vsync_bottleneck_count': 1,
          'suppressed_all_phase_bottleneck_count': 1,
          'suppressed_pipeline_bottleneck_count': 0,
          'note_text': 'never persist raw note text',
        },
      );
      await service.flush();

      final logFile = File(
        '${temporaryDirectory.path}${Platform.pathSeparator}notes'
        '${Platform.pathSeparator}logs'
        '${Platform.pathSeparator}notes-debug.jsonl',
      );
      final records = (await logFile.readAsLines())
          .map((line) => jsonDecode(line) as Map<String, dynamic>)
          .toList(growable: false);
      final record = records.singleWhere(
        (entry) => entry['event'] == 'frame_over_budget_suppressed_summary',
      );
      final metadata = record['metadata'] as Map<String, dynamic>;
      expect(metadata, containsPair('suppressed_frame_count', 4));
      expect(metadata, containsPair('suppressed_max_frame_total_us', 92000));
      expect(metadata, containsPair('suppressed_max_frame_build_us', 24000));
      expect(metadata, containsPair('suppressed_max_frame_raster_us', 31000));
      expect(
        metadata,
        containsPair('suppressed_max_frame_vsync_overhead_us', 47000),
      );
      expect(metadata, containsPair('suppressed_build_bottleneck_count', 1));
      expect(metadata, containsPair('suppressed_raster_bottleneck_count', 1));
      expect(metadata, containsPair('suppressed_vsync_bottleneck_count', 2));
      expect(metadata, containsPair('suppressed_mixed_bottleneck_count', 4));
      expect(
        metadata,
        containsPair('suppressed_build_raster_bottleneck_count', 1),
      );
      expect(
        metadata,
        containsPair('suppressed_build_vsync_bottleneck_count', 1),
      );
      expect(
        metadata,
        containsPair('suppressed_raster_vsync_bottleneck_count', 1),
      );
      expect(
        metadata,
        containsPair('suppressed_all_phase_bottleneck_count', 1),
      );
      expect(metadata, containsPair('suppressed_pipeline_bottleneck_count', 0));
      expect(await logFile.readAsString(), isNot(contains('never persist raw note text')));
    },
  );

  test('classifies each over-budget frame phase combination exactly', () {
    String classify(bool build, bool raster, bool vsync) =>
        service.frameBottleneckForTesting(
          buildOverBudget: build,
          rasterOverBudget: raster,
          vsyncOverBudget: vsync,
        );

    expect(classify(false, false, false), 'pipeline');
    expect(classify(true, false, false), 'build');
    expect(classify(false, true, false), 'raster');
    expect(classify(false, false, true), 'vsync');
    expect(classify(true, true, false), 'build_raster');
    expect(classify(true, false, true), 'build_vsync');
    expect(classify(false, true, true), 'raster_vsync');
    expect(classify(true, true, true), 'build_raster_vsync');
  });

  test('attributes editor sessions and retains high-resolution history timings', () async {
    final sessionId = service.startSession(scope: 'notes.markdown_editor');
    expect(
      service.entries.last.metadata['surface_family'],
      'note_markdown_editor',
    );

    service.log(
      level: 'debug',
      scope: 'notes.editor.history',
      event: 'editor_history_command_succeeded',
      sessionId: sessionId,
      metadata: const {
        'queue_wait_us': 2450,
        'queue_depth_at_enqueue': 2,
        'queue_depth_at_start': 1,
        'command_duration_us': 870,
        'focus_restoration': 'not_requested',
        'editor_ready_total_ms': 1420,
      },
    );
    final metadata = service.entries.last.metadata;
    expect(metadata['queue_wait_us'], 2450);
    expect(metadata['queue_depth_at_enqueue'], 2);
    expect(metadata['queue_depth_at_start'], 1);
    expect(metadata['command_duration_us'], 870);
    expect(metadata['focus_restoration'], 'not_requested');
    expect(metadata['editor_ready_total_ms'], 1420);

    service.endSession(sessionId);
  });

  test('maps note page and category routes to stable safe route families', () async {
    service.setActiveRoute('/notes/page/private-page-id-42');
    expect(service.entries.last.metadata['route_family'], '/notes/editor');

    service.setActiveRoute('/notes/category/private-category-id');
    expect(service.entries.last.metadata['route_family'], '/notes/category');

    service.setActiveRoute('/notes/knowledge-graph');
    expect(
      service.entries.last.metadata['route_family'],
      '/notes/knowledge-graph',
    );

    final encoded = jsonEncode(
      service.entries.map((entry) => entry.toJson()).toList(),
    );
    expect(encoded, isNot(contains('private-page-id-42')));
    expect(encoded, isNot(contains('private-category-id')));
  });

  test('persists structured diagnostics and reloads them', () async {
    service.log(
      level: 'error',
      scope: 'notes.editor',
      event: 'autosave_failed',
      message: 'A note snapshot could not be saved from /data/user/0/app/private/cache.',
      error: StateError('database unavailable for support@example.com'),
      stackTrace: StackTrace.current,
      metadata: const {'block_count': 4, 'note_text': 'private note body'},
    );
    await service.flush();

    final logFile = File(
      '${temporaryDirectory.path}${Platform.pathSeparator}notes${Platform.pathSeparator}logs${Platform.pathSeparator}notes-debug.jsonl',
    );
    expect(await logFile.exists(), isTrue);
    final storedText = await logFile.readAsString();
    expect(storedText, contains('autosave_failed'));
    expect(storedText, contains('error_type'));
    expect(storedText, isNot(contains('database unavailable')));
    expect(storedText, isNot(contains('support@example.com')));
    expect(storedText, isNot(contains('/data/user/0/app/private/cache')));
    expect(storedText, isNot(contains('private note body')));
    expect(storedText, isNot(contains('could not be saved from')));
    expect(storedText, contains('block_count'));

    final reopened = NoteLogService.forTesting(() async => temporaryDirectory);
    await reopened.initialize();
    expect(reopened.count, 1);
    expect(reopened.errorCount, 1);
    expect(reopened.entries.single.scope, 'notes.editor');
    reopened.dispose();
  });

  test('filters unsafe metadata and clears local entries', () async {
    service.log(
      level: 'info',
      scope: 'notes.import',
      event: 'import_completed',
      metadata: const {
        'block_count': 3,
        'document_text': 'private content',
        'attachment_path': '/private/path/file.pdf',
      },
    );
    await service.flush();

    final encoded = jsonEncode(service.entries.single.toJson());
    expect(encoded, contains('block_count'));
    expect(encoded, isNot(contains('private content')));
    expect(encoded, isNot(contains('/private/path')));

    await service.clear();
    expect(service.entries, isEmpty);
    expect(service.count, 0);
  });
  test('correlates session events and keeps note identifiers pseudonymous', () async {
    final rawPageId = 'private-page-id-42';
    final referenceBeforeReopen =
        service.privateReference('note', rawPageId);
    final sessionId = service.startSession(
      scope: 'note_editor',
      noteReference: rawPageId,
    );
    final traceId = service.nextTraceId();

    service.log(
      level: 'debug',
      scope: 'editor',
      event: 'document_change_received',
      sessionId: sessionId,
      traceId: traceId,
      metadata: {
        'note_ref': referenceBeforeReopen,
        'block_count': 3,
        'selection_base': 12,
        'selection_extent': 12,
        'raw_delta': 'private note payload',
      },
    );
    service.endSession(sessionId, result: 'exit_journaled');
    await service.flush();

    final logFile = File(
      '${temporaryDirectory.path}${Platform.pathSeparator}notes'
      '${Platform.pathSeparator}logs'
      '${Platform.pathSeparator}notes-debug.jsonl',
    );
    final storedText = await logFile.readAsString();
    expect(storedText, contains(sessionId));
    expect(storedText, contains('document_change_received'));
    expect(storedText, contains(referenceBeforeReopen));
    expect(storedText, isNot(contains(rawPageId)));
    expect(storedText, isNot(contains('private note payload')));
    expect(storedText, isNot(contains('raw_delta')));

    final reopened = NoteLogService.forTesting(() async => temporaryDirectory);
    await reopened.initialize();
    expect(reopened.privateReference('note', rawPageId), referenceBeforeReopen);
    expect(reopened.entries.last.sequence, greaterThan(reopened.entries.first.sequence));
    expect(reopened.entries.last.sessionId, sessionId);
    reopened.dispose();
  });

  test('reports a previous editor session that did not end cleanly', () async {
    final previousSession = service.startSession(
      scope: 'note_editor',
      noteReference: 'interrupted-page-id',
    );
    await service.flush();

    final reopened = NoteLogService.forTesting(() async => temporaryDirectory);
    await reopened.initialize();
    expect(reopened.unclosedSessionCount, 1);

    reopened.startSession(
      scope: 'note_editor',
      noteReference: 'interrupted-page-id',
    );
    final warning = reopened.entries.firstWhere(
      (entry) => entry.event == 'unclean_previous_sessions_detected',
    );
    expect(warning.metadata['unclosed_session_count'], 1);
    expect(warning.level, 'warning');
    expect(warning.sessionId, isNull);
    expect(warning.message, contains('unclean previous sessions detected'));
    expect(warning.toJson().values.join(' '), isNot(contains('interrupted-page-id')));
    expect(previousSession, isNotEmpty);
    reopened.dispose();
  });

  test('drops metadata outside the strict allowlist and omits exception text', () async {
    service.log(
      level: 'error',
      scope: 'notes.database',
      event: 'sqlite_write_failed',
      error: StateError('secret-note-title from /private/user/content.db'),
      metadata: const {
        'block_count': 7,
        'note_body': 'secret body',
        'unknown_payload': 'do not persist',
        'global_x': 123.5,
        'has_page': true,
        'action': 'PrivateClientTitle',
        'reason': 'Sensitive title',
        'source': 'user-supplied content',
        'note_ref': 'real-page-id-should-never-persist',
        'block_ref': 'block_0123456789abcdef',
        'target_note_ref': 'note_abcdef0123456789',
        'source_block_ref': 'block_abcdef0123456789',
        'block_type': 'math',
        'callout_type': 'warning',
        'media_type': 'image',
        'source_char_count': 42,
        'target_title_char_count': 17,
        'inserted_length': 5,
        'deleted_length': 2,
        'previous_caret': 10,
        'current_caret': 13,
        'canvas_width': 320.0,
      },
    );
    await service.flush();

    final encoded = jsonEncode(service.entries.single.toJson());
    expect(encoded, contains('block_count'));
    expect(encoded, contains('has_page'));
    expect(encoded, contains('block_ref'));
    expect(encoded, contains('target_note_ref'));
    expect(encoded, contains('source_block_ref'));
    expect(encoded, contains('block_type'));
    expect(encoded, contains('callout_type'));
    expect(encoded, contains('media_type'));
    expect(encoded, contains('source_char_count'));
    expect(encoded, contains('target_title_char_count'));
    expect(encoded, contains('inserted_length'));
    expect(encoded, contains('deleted_length'));
    expect(encoded, contains('previous_caret'));
    expect(encoded, contains('current_caret'));
    expect(encoded, contains('canvas_width'));
    expect(encoded, contains('StateError'));
    expect(encoded, isNot(contains('secret-note-title')));
    expect(encoded, isNot(contains('/private/user')));
    expect(encoded, isNot(contains('secret body')));
    expect(encoded, isNot(contains('do not persist')));
    expect(encoded, isNot(contains('global_x')));
    expect(encoded, isNot(contains('PrivateClientTitle')));
    expect(encoded, isNot(contains('Sensitive title')));
    expect(encoded, isNot(contains('user-supplied content')));
    expect(encoded, isNot(contains('real-page-id-should-never-persist')));
    expect(encoded, isNot(contains('error_message')));
  });


  test('persists allowlisted SQLite result codes without exception text', () async {
    service.log(
      level: 'error',
      scope: 'notes.database',
      event: 'search_index_rebuild_failed',
      error: StateError('private note title and SQL values'),
      metadata: const {
        'sqlite_result_code': 518,
        'sqlite_primary_code': 6,
        'sqlite_error_family': 'locked',
        'sqlite_operation_stage': 'delete_existing_projection',
        'retry_attempt': 2,
        'retry_delay_ms': 60000,
        'sql': 'DELETE FROM note_pages_fts WHERE page_id = private-id',
      },
    );
    await service.flush();

    final encoded = jsonEncode(service.entries.single.toJson());
    expect(encoded, contains('"sqlite_result_code":518'));
    expect(encoded, contains('"sqlite_primary_code":6'));
    expect(encoded, contains('"sqlite_error_family":"locked"'));
    expect(encoded, contains('"sqlite_operation_stage":"delete_existing_projection"'));
    expect(encoded, contains('"retry_attempt":2'));
    expect(encoded, contains('"retry_delay_ms":60000'));
    expect(encoded, isNot(contains('private note title')));
    expect(encoded, isNot(contains('private-id')));
    expect(encoded, isNot(contains('DELETE FROM')));
  });

  test('classifies unclosed sessions with durable checkpoint evidence', () async {
    final previousSession = service.startSession(scope: 'note_editor');
    service.log(
      level: 'info',
      scope: 'notes.editor',
      event: 'editor_host_documentChanged',
      sessionId: previousSession,
      metadata: const {'revision': 3},
    );
    service.log(
      level: 'info',
      scope: 'notes.markdown_editor.snapshot',
      event: 'markdown_snapshot_persist_succeeded',
      sessionId: previousSession,
      metadata: const {'has_page': true},
    );
    await service.flush();

    final reopened = NoteLogService.forTesting(() async => temporaryDirectory);
    await reopened.initialize();
    reopened.startSession(scope: 'note_editor');

    final warning = reopened.entries.firstWhere(
      (entry) => entry.event == 'unclean_previous_sessions_detected',
    );
    expect(warning.metadata['unclosed_session_count'], 1);
    expect(warning.metadata['checkpointed_unclosed_session_count'], 1);
    expect(warning.metadata['unflushed_unclosed_session_count'], 0);
    expect(warning.metadata['unknown_unclosed_session_count'], 0);
    expect(warning.metadata['recovery_status'], 'all_changes_persisted');
    reopened.dispose();
  });

  test('flags an unclosed session whose last change lacks a snapshot', () async {
    final previousSession = service.startSession(scope: 'note_editor');
    service.log(
      level: 'info',
      scope: 'notes.editor',
      event: 'markdown_save_scheduled',
      sessionId: previousSession,
    );
    await service.flush();

    final reopened = NoteLogService.forTesting(() async => temporaryDirectory);
    await reopened.initialize();
    reopened.startSession(scope: 'note_editor');

    final warning = reopened.entries.firstWhere(
      (entry) => entry.event == 'unclean_previous_sessions_detected',
    );
    expect(warning.metadata['unclosed_session_count'], 1);
    expect(warning.metadata['checkpointed_unclosed_session_count'], 0);
    expect(warning.metadata['unflushed_unclosed_session_count'], 1);
    expect(warning.metadata['unknown_unclosed_session_count'], 0);
    expect(warning.metadata['recovery_status'], 'possible_unflushed_changes');
    reopened.dispose();
  });

  test('keeps recovery unknown when a session has no persisted change trace', () async {
    service.startSession(scope: 'note_editor');
    await service.flush();

    final reopened = NoteLogService.forTesting(() async => temporaryDirectory);
    await reopened.initialize();
    reopened.startSession(scope: 'note_editor');

    final warning = reopened.entries.firstWhere(
      (entry) => entry.event == 'unclean_previous_sessions_detected',
    );
    expect(warning.metadata['unclosed_session_count'], 1);
    expect(warning.metadata['unknown_unclosed_session_count'], 1);
    expect(warning.metadata['recovery_status'], 'unknown');
    reopened.dispose();
  });

  test('exports flushed privacy-filtered JSONL for QA diagnostics sharing', () async {
    service.log(
      level: 'warning',
      scope: 'codemirror.p14_3.mermaid_qa',
      event: 'mermaid_preview_inspection_completed',
      metadata: {
        'outcome': 'CHECK',
        'source_preserved': false,
        'mirror_length': 240,
      },
    );

    final exportedFile = await service.getLogFileForExport();

    expect(exportedFile, isNotNull);
    final lines = await exportedFile!.readAsLines();
    expect(lines, isNotEmpty);
    final record = jsonDecode(lines.last) as Map<String, dynamic>;
    expect(record['event'], 'mermaid_preview_inspection_completed');
    expect(record['metadata']['outcome'], 'CHECK');
    expect(record['metadata']['source_preserved'], isNull);
    expect(await exportedFile.readAsString(), isNot(contains('flowchart TD')));
  });

  test('writes one valid JSON object per physical JSONL line', () async {
    service.log(level: 'info', scope: 'notes.editor', event: 'jsonl_record_one');
    service.log(level: 'warning', scope: 'notes.editor', event: 'jsonl_record_two');
    await service.flush();
    final logFile = File(
      '${temporaryDirectory.path}${Platform.pathSeparator}notes'
      '${Platform.pathSeparator}logs'
      '${Platform.pathSeparator}notes-debug.jsonl',
    );
    final lines = await logFile.readAsLines();
    expect(lines, hasLength(2));
    expect(lines.every((line) => line.isNotEmpty), isTrue);
    final records = lines
        .map((line) => jsonDecode(line) as Map<String, dynamic>)
        .toList();
    expect(records.map((record) => record['event']), [
      'jsonl_record_one',
      'jsonl_record_two',
    ]);
  });

  test('flushes buffered events in sequence without losing records', () async {
    for (var index = 0; index < 8; index++) {
      service.log(
        level: 'debug',
        scope: 'editor',
        event: 'caret_probe',
        metadata: {'selection_extent': index},
      );
    }

    final logFile = File(
      '${temporaryDirectory.path}${Platform.pathSeparator}notes'
      '${Platform.pathSeparator}logs'
      '${Platform.pathSeparator}notes-debug.jsonl',
    );
    await service.flush();
    expect(await logFile.exists(), isTrue);
    final lines = await logFile.readAsLines();
    expect(lines.length, 8);
    final records = lines
        .map((line) => jsonDecode(line) as Map<String, dynamic>)
        .toList();
    expect(records.map((record) => record['sequence']).toList(), [1, 2, 3, 4, 5, 6, 7, 8]);
  });

  test('buffers pre-initialization events without scheduling disk persistence', () async {
    final pending = NoteLogService.forTesting(() async => temporaryDirectory);
    pending.log(
      level: 'info',
      scope: 'editor',
      event: 'pre_initialization_event',
      message: 'This free-form message must never be written.',
      metadata: const {'block_count': 2},
    );
    expect(pending.count, 1);
    await pending.initialize();
    await pending.flush();

    final file = File(
      '${temporaryDirectory.path}${Platform.pathSeparator}notes'
      '${Platform.pathSeparator}logs'
      '${Platform.pathSeparator}notes-debug.jsonl',
    );
    final contents = await file.readAsString();
    expect(contents, contains('pre_initialization_event'));
    expect(contents, isNot(contains('free-form message')));
    pending.dispose();
  });

  test('restores trace identifiers monotonically after an app restart', () async {
    final originalTrace = service.nextTraceId();
    service.log(
      level: 'debug',
      scope: 'editor',
      event: 'trace_before_restart',
      traceId: originalTrace,
    );
    await service.flush();

    final reopened = NoteLogService.forTesting(() async => temporaryDirectory);
    await reopened.initialize();
    expect(reopened.nextTraceId(), greaterThan(originalTrace));
    reopened.dispose();
  });

  test('re-sequences buffered events after an existing persisted history', () async {
    service.log(
      level: 'info',
      scope: 'editor',
      event: 'persisted_before_restart',
    );
    await service.flush();

    final pending = NoteLogService.forTesting(() async => temporaryDirectory);
    pending.log(
      level: 'info',
      scope: 'editor',
      event: 'captured_before_initialization',
      metadata: const {'block_count': 1},
    );
    await pending.initialize();
    await pending.flush();

    final file = File(
      '${temporaryDirectory.path}${Platform.pathSeparator}notes'
      '${Platform.pathSeparator}logs'
      '${Platform.pathSeparator}notes-debug.jsonl',
    );
    final records = (await file.readAsLines())
        .map((line) => jsonDecode(line) as Map<String, dynamic>)
        .toList();
    expect(records.map((record) => record['sequence']).toList(), [1, 2]);
    expect(
      records.map((record) => record['event']).toList(),
      ['persisted_before_restart', 'captured_before_initialization'],
    );
    pending.dispose();
  });

  test('keeps P12 QA session events strictly increasing after awaited initialization', () async {
    final isolated = NoteLogService.forTesting(() async => temporaryDirectory);
    await isolated.initialize();
    final sessionId = isolated.startSession(scope: 'codemirror.p12.table_qa');
    isolated.log(
      level: 'info',
      scope: 'codemirror.p12.table_qa',
      event: 'codemirror_p12_table_acceptance_suite_started',
      sessionId: sessionId,
    );
    isolated.log(
      level: 'info',
      scope: 'codemirror.p12.table_qa',
      event: 'codemirror_p12_table_acceptance_suite_completed',
      sessionId: sessionId,
    );
    isolated.endSession(sessionId, result: 'passed', scope: 'codemirror.p12.table_qa');
    await isolated.flush();

    final logFile = File(
      '${temporaryDirectory.path}${Platform.pathSeparator}notes'
      '${Platform.pathSeparator}logs'
      '${Platform.pathSeparator}notes-debug.jsonl',
    );
    final records = (await logFile.readAsLines())
        .map((line) => jsonDecode(line) as Map<String, dynamic>)
        .toList();
    expect(records.map((record) => record['sequence']).toList(), [1, 2, 3, 4]);
    expect(records.map((record) => record['event']).toList(), [
      'session_started',
      'codemirror_p12_table_acceptance_suite_started',
      'codemirror_p12_table_acceptance_suite_completed',
      'session_ended',
    ]);
    isolated.dispose();
  });

  test('persists detailed tracing preference across app restarts', () async {
    await service.setDetailedTracingEnabled(false);

    final settingsFile = File(
      '${temporaryDirectory.path}${Platform.pathSeparator}notes'
      '${Platform.pathSeparator}logs'
      '${Platform.pathSeparator}.notes-trace-settings.json',
    );
    expect(await settingsFile.exists(), isTrue);
    expect(
      jsonDecode(await settingsFile.readAsString()),
      {'detailed_tracing_enabled': false},
    );

    final reopened = NoteLogService.forTesting(() async => temporaryDirectory);
    await reopened.initialize();
    expect(reopened.detailedTracingEnabled, isFalse);
    reopened.dispose();
  });

  test('groups recurring errors by a stable content-free fingerprint', () async {
    final stack = StackTrace.fromString(
      '#0 EditorHost.save (package:notes/editor.dart:42:7)',
    );
    service.log(
      level: 'error',
      scope: 'notes.editor',
      event: 'first_save_failure',
      error: StateError('private title A'),
      stackTrace: stack,
    );
    service.log(
      level: 'error',
      scope: 'notes.editor',
      event: 'second_save_failure',
      error: StateError('private title B'),
      stackTrace: stack,
    );

    final first = service.entries[service.entries.length - 2];
    final second = service.entries.last;
    expect(first.errorFingerprint, isNotNull);
    expect(first.errorFingerprint, second.errorFingerprint);
    expect(service.uniqueErrorCount, 1);
    expect(service.errorFingerprintCounts[first.errorFingerprint], 2);
    final encoded = jsonEncode([first.toJson(), second.toJson()]);
    expect(encoded, contains(first.errorFingerprint!));
    expect(encoded, isNot(contains('private title A')));
    expect(encoded, isNot(contains('private title B')));
  });

  test('correlates operation spans and writes one terminal event', () async {
    final span = service.beginSpan(
      scope: 'notes.editor.save',
      operation: 'save_transaction',
      metadata: const {'text_length': 42},
    );
    span.fail(
      StateError('private note text'),
      StackTrace.fromString(
        '#0 SaveService.commit (package:notes/save.dart:8:2)',
      ),
      metadata: const {'save_state': 'failed'},
    );
    span.succeed();

    final failedEntry = service.entries.last;
    expect(failedEntry.event, 'save_transaction_failed');
    expect(failedEntry.metadata['duration_ms'], isA<int>());
    expect(failedEntry.metadata['duration_us'], isA<int>());
    expect(failedEntry.metadata['duration_us'], greaterThanOrEqualTo(0));

    final successfulSpan = service.beginSpan(
      scope: 'notes.editor.save',
      operation: 'high_resolution_probe',
    );
    successfulSpan.succeed();

    final successfulEntry = service.entries.last;
    expect(successfulEntry.event, 'high_resolution_probe_succeeded');
    expect(successfulEntry.durationMs, isNotNull);
    expect(successfulEntry.metadata['duration_us'], isA<int>());
    expect(successfulEntry.metadata['duration_us'], greaterThanOrEqualTo(0));

    final correlated = service.entries
        .where((entry) => entry.traceId == span.traceId)
        .toList();
    expect(correlated.map((entry) => entry.event), [
      'save_transaction_started',
      'save_transaction_failed',
    ]);
    final encoded = jsonEncode(correlated.map((entry) => entry.toJson()).toList());
    expect(encoded, isNot(contains('private note text')));
  });

  test('restores failed diagnostic batches after storage returns', () async {
    final logDirectory = Directory(
      '${temporaryDirectory.path}${Platform.pathSeparator}notes'
      '${Platform.pathSeparator}logs',
    );
    final logFile = File(
      '${logDirectory.path}${Platform.pathSeparator}notes-debug.jsonl',
    );
    await service.flush();
    await logDirectory.delete(recursive: true);

    service.log(
      level: 'error',
      scope: 'diagnostics.storage',
      event: 'temporary_storage_failure_probe',
      error: StateError('temporary failure'),
    );
    await service.flush();

    expect(service.pendingEntryCount, 1);
    expect(service.persistenceFailureCount, greaterThan(0));
    expect(service.storageError, isNotNull);
    expect(service.droppedEntryCount, 0);

    await logDirectory.create(recursive: true);
    await service.flush();

    expect(service.pendingEntryCount, 0);
    expect(service.persistenceFailureCount, 0);
    expect(service.storageError, isNull);
    expect(await logFile.exists(), isTrue);
    expect(
      await logFile.readAsString(),
      contains('temporary_storage_failure_probe'),
    );
  });

  test('counts corrupt JSONL records without discarding valid neighbors', () async {
    service.log(
      level: 'info',
      scope: 'notes.editor',
      event: 'valid_record_before_corruption',
    );
    await service.flush();
    final logFile = File(
      '${temporaryDirectory.path}${Platform.pathSeparator}notes'
      '${Platform.pathSeparator}logs'
      '${Platform.pathSeparator}notes-debug.jsonl',
    );
    await logFile.writeAsString(
      'not-json-record\n',
      mode: FileMode.append,
      flush: true,
    );

    final reopened = NoteLogService.forTesting(() async => temporaryDirectory);
    await reopened.initialize();
    expect(reopened.corruptRecordCount, 1);
    expect(
      reopened.entries.any(
        (entry) => entry.event == 'valid_record_before_corruption',
      ),
      isTrue,
    );
    expect(
      reopened.entries.any(
        (entry) => entry.event == 'diagnostics_corrupt_records_skipped',
      ),
      isTrue,
    );
    reopened.dispose();
  });

  test('enables safe detailed tracing by default for profile diagnostics', () async {
    expect(service.detailedTracingEnabled, isTrue);
    service.log(
      level: 'debug',
      scope: 'notes.editor',
      event: 'detailed_trace_probe',
      metadata: const {'selection_extent': 3},
    );
    expect(service.entries.any((entry) => entry.event == 'detailed_trace_probe'), isTrue);
  });

  test('restores the parent note session after a linked note closes', () async {
    final parentSession = service.startSession(
      scope: 'note_editor',
      noteReference: 'parent-note-id',
    );
    final childSession = service.startSession(
      scope: 'note_editor',
      noteReference: 'linked-note-id',
    );
    expect(service.activeSessionId, childSession);

    service.endSession(childSession);
    expect(service.activeSessionId, parentSession);
    service.log(
      level: 'debug',
      scope: 'editor',
      event: 'parent_editor_resumed',
      metadata: {'block_count': 2},
    );
    await service.flush();

    expect(service.entries.last.event, 'parent_editor_resumed');
    expect(service.entries.last.sessionId, parentSession);
    service.endSession(parentSession);
    await service.flush();
  });

}
