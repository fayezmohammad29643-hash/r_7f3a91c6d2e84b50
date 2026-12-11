/// Immutable snapshot of the Markdown body at a point in a note's edit history.
///
/// Revisions are historical restore points, not a second editable content
/// model. The only persisted field containing note-body content is content_md.
class NoteRevision {
  const NoteRevision({
    required this.id,
    required this.pageId,
    required this.revisionNumber,
    required this.contentMd,
    required this.createdAt,
  });

  final String id;
  final String pageId;
  final int revisionNumber;
  final String contentMd;
  final DateTime createdAt;

  // Read-only compatibility projections for the retired Quill history sheet.
  // They are generated from Markdown in memory and are never persisted.
  @Deprecated('Use contentMd.')
  String get titleSnapshot => '';

  @Deprecated('Use contentMd.')
  List<Map<String, dynamic>> get blocksSnapshot => contentMd.isEmpty
      ? const []
      : [
          {
            'data': {'text': contentMd},
          },
        ];

  @Deprecated('Attachments are independent page-owned records.')
  List<Map<String, dynamic>> get attachmentsSnapshot => const [];

  Map<String, Object?> toMap() => {
    'id': id,
    'page_id': pageId,
    'revision_number': revisionNumber,
    'content_md': contentMd,
    'created_at': createdAt.toIso8601String(),
  };

  factory NoteRevision.fromMap(Map<String, Object?> map) {
    return NoteRevision(
      id: map['id']?.toString() ?? '',
      pageId: map['page_id']?.toString() ?? '',
      revisionNumber: _asInt(map['revision_number']) ?? 0,
      contentMd: map['content_md']?.toString() ?? '',
      createdAt:
          DateTime.tryParse(map['created_at']?.toString() ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
    );
  }
}

int? _asInt(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return value == null ? null : int.tryParse(value.toString());
}
