/// Page-owned metadata for a binary file stored outside SQLite.
class NoteAttachment {
  final String id;
  final String pageId;
  final String fileName;
  final String? mimeType;
  final String localPath;
  final int? sizeBytes;
  final String? checksum;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime? deletedAt;

  const NoteAttachment({
    required this.id,
    required this.pageId,
    required this.fileName,
    this.mimeType,
    required this.localPath,
    this.sizeBytes,
    this.checksum,
    required this.createdAt,
    required this.updatedAt,
    this.deletedAt,
  });

  Map<String, Object?> toMap() => {
    'id': id,
    'page_id': pageId,
    'file_name': fileName,
    'mime_type': mimeType,
    'local_path': localPath,
    'size_bytes': sizeBytes,
    'checksum': checksum,
    'created_at': createdAt.toIso8601String(),
    'updated_at': updatedAt.toIso8601String(),
    'deleted_at': deletedAt?.toIso8601String(),
  };

  factory NoteAttachment.fromMap(Map<String, Object?> map) => NoteAttachment(
    id: map['id']?.toString() ?? '',
    pageId: map['page_id']?.toString() ?? '',
    fileName: map['file_name']?.toString() ?? '',
    mimeType: map['mime_type']?.toString(),
    localPath: map['local_path']?.toString() ?? '',
    sizeBytes: _asInt(map['size_bytes']),
    checksum: map['checksum']?.toString(),
    createdAt: _asDateTime(map['created_at']),
    updatedAt: _asDateTime(map['updated_at']),
    deletedAt: _asNullableDateTime(map['deleted_at']),
  );
}

int? _asInt(Object? v) => v is int
    ? v
    : v is num
    ? v.toInt()
    : v == null
    ? null
    : int.tryParse(v.toString());
DateTime _asDateTime(Object? v) =>
    DateTime.tryParse(v?.toString() ?? '') ??
    DateTime.fromMillisecondsSinceEpoch(0);
DateTime? _asNullableDateTime(Object? v) =>
    v == null ? null : DateTime.tryParse(v.toString());
