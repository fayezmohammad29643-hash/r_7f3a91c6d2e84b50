import 'dart:convert';
import 'dart:io';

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
