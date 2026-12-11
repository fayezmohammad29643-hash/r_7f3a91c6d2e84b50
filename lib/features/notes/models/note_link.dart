import 'dart:convert';

import 'package:observant/features/notes/services/note_log_service.dart';

/// A reference from a note page to another Observant entity.
///
/// Known target types will include `quran_ayah`, `dhikr`, `task`, `project`,
/// and `note_page`. String identifiers keep this model forward-compatible.
class NoteLink {
  final String id;
  final String pageId;
  final String targetType;
  final String targetId;
  final Map<String, dynamic> metadata;
  final DateTime createdAt;

  const NoteLink({
    required this.id,
    required this.pageId,
    required this.targetType,
    required this.targetId,
    this.metadata = const {},
    required this.createdAt,
  });

  Map<String, Object?> toMap() => {
        'id': id,
        'page_id': pageId,
        'target_type': targetType,
        'target_id': targetId,
        'metadata_json': jsonEncode(metadata),
        'created_at': createdAt.toIso8601String(),
      };

  factory NoteLink.fromMap(Map<String, Object?> map) {
    Map<String, dynamic> metadata = {};
    final raw = map['metadata_json']?.toString();
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          metadata = decoded.map((key, value) => MapEntry(key.toString(), value));
        }
      } on FormatException {
        NoteLogService.instance.log(
          level: 'warning',
          scope: 'notes.models.note_link',
          event: 'malformed_link_metadata',
          message: 'A stored note link metadata field was malformed and ignored.',
          stackTrace: StackTrace.current,
        );
        metadata = {};
      }
    }

    return NoteLink(
      id: map['id']?.toString() ?? '',
      pageId: map['page_id']?.toString() ?? '',
      targetType: map['target_type']?.toString() ?? '',
      targetId: map['target_id']?.toString() ?? '',
      metadata: metadata,
      createdAt: DateTime.tryParse(map['created_at']?.toString() ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
    );
  }
}
