import '../services/note_log_service.dart';

/// Routes Quill table hit-testing diagnostics into the shared, persistent
/// notes log. Table identifiers are replaced with salted opaque references;
/// cell text and raw pointer coordinates are never recorded here.
class NoteTableDiagnostics {
  NoteTableDiagnostics._();

  static int nextTraceId() => NoteLogService.instance.nextTraceId();

  static void log(
    String event, {
    String? tableId,
    int? traceId,
    Map<String, Object?> details = const <String, Object?>{},
  }) {
    final metadata = <String, Object?>{
      ...details,
      if (tableId != null && tableId.isNotEmpty)
        'table_ref': NoteLogService.instance.privateReference(
          'table',
          tableId,
        ),
    };
    NoteLogService.instance.log(
      level: 'debug',
      scope: 'table',
      event: event,
      message: 'A table or editor pointer interaction was observed.',
      traceId: traceId,
      metadata: metadata,
    );
  }
}
