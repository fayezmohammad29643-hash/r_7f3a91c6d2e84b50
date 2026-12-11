/// A page stored in a category inside the single Observant notes library.
///
/// [entryDate] is a calendar date (not a timestamp). It is mainly used by the
/// default journal category and intentionally allows multiple entries per day.
/// The body fields are populated from the Markdown-first SQLite row.
class NotePage {
  final String id;
  final String categoryId;
  final String title;
  final String? summary;
  final String propertiesJson;
  final String contentMd;
  final int contentVersion;
  final String? coverLocalPath;
  final DateTime? entryDate;
  final bool isPinned;
  final bool isFavorite;
  final int sortOrder;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime? lastOpenedAt;
  final DateTime? archivedAt;
  final DateTime? deletedAt;

  const NotePage({
    required this.id,
    required this.categoryId,
    this.title = '',
    this.summary,
    this.propertiesJson =
        '{"version":1,"aliases":[],"properties":[],"tags":[]}',
    this.contentMd = '',
    this.contentVersion = 1,
    this.coverLocalPath,
    this.entryDate,
    this.isPinned = false,
    this.isFavorite = false,
    this.sortOrder = 0,
    required this.createdAt,
    required this.updatedAt,
    this.lastOpenedAt,
    this.archivedAt,
    this.deletedAt,
  });

  bool get isArchived => archivedAt != null;
  bool get isDeleted => deletedAt != null;

  Map<String, Object?> toMap() => {
        'id': id,
        'category_id': categoryId,
        'title': title,
        'summary': summary,
        'properties_json': propertiesJson,
        'content_md': contentMd,
        'content_version': contentVersion,
        'cover_local_path': coverLocalPath,
        'entry_date': entryDate == null ? null : _dateOnly(entryDate!),
        'is_pinned': isPinned ? 1 : 0,
        'is_favorite': isFavorite ? 1 : 0,
        'sort_order': sortOrder,
        'created_at': createdAt.toIso8601String(),
        'updated_at': updatedAt.toIso8601String(),
        'last_opened_at': lastOpenedAt?.toIso8601String(),
        'archived_at': archivedAt?.toIso8601String(),
        'deleted_at': deletedAt?.toIso8601String(),
      };

  factory NotePage.fromMap(Map<String, Object?> map) {
    return NotePage(
      id: map['id']?.toString() ?? '',
      categoryId: map['category_id']?.toString() ?? '',
      title: map['title']?.toString() ?? '',
      summary: map['summary'] as String?,
      propertiesJson: map['properties_json']?.toString() ??
          '{"version":1,"aliases":[],"properties":[],"tags":[]}',
      contentMd: map['content_md']?.toString() ?? '',
      contentVersion: _asInt(map['content_version']) ?? 1,
      coverLocalPath: map['cover_local_path'] as String?,
      entryDate: _parseDateOnly(map['entry_date']),
      isPinned: _asBool(map['is_pinned']),
      isFavorite: _asBool(map['is_favorite']),
      sortOrder: _asInt(map['sort_order']) ?? 0,
      createdAt: _asDateTime(map['created_at']),
      updatedAt: _asDateTime(map['updated_at']),
      lastOpenedAt: _asNullableDateTime(map['last_opened_at']),
      archivedAt: _asNullableDateTime(map['archived_at']),
      deletedAt: _asNullableDateTime(map['deleted_at']),
    );
  }

  NotePage copyWith({
    String? categoryId,
    String? title,
    String? summary,
    bool clearSummary = false,
    String? propertiesJson,
    String? contentMd,
    int? contentVersion,
    String? coverLocalPath,
    bool clearCoverLocalPath = false,
    DateTime? entryDate,
    bool clearEntryDate = false,
    bool? isPinned,
    bool? isFavorite,
    int? sortOrder,
    DateTime? updatedAt,
    DateTime? lastOpenedAt,
    bool clearLastOpenedAt = false,
    DateTime? archivedAt,
    bool clearArchivedAt = false,
    DateTime? deletedAt,
    bool clearDeletedAt = false,
  }) {
    return NotePage(
      id: id,
      categoryId: categoryId ?? this.categoryId,
      title: title ?? this.title,
      summary: clearSummary ? null : (summary ?? this.summary),
      propertiesJson: propertiesJson ?? this.propertiesJson,
      contentMd: contentMd ?? this.contentMd,
      contentVersion: contentVersion ?? this.contentVersion,
      coverLocalPath: clearCoverLocalPath
          ? null
          : (coverLocalPath ?? this.coverLocalPath),
      entryDate: clearEntryDate ? null : (entryDate ?? this.entryDate),
      isPinned: isPinned ?? this.isPinned,
      isFavorite: isFavorite ?? this.isFavorite,
      sortOrder: sortOrder ?? this.sortOrder,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      lastOpenedAt:
          clearLastOpenedAt ? null : (lastOpenedAt ?? this.lastOpenedAt),
      archivedAt: clearArchivedAt ? null : (archivedAt ?? this.archivedAt),
      deletedAt: clearDeletedAt ? null : (deletedAt ?? this.deletedAt),
    );
  }
}

String _dateOnly(DateTime value) {
  final year = value.year.toString().padLeft(4, '0');
  final month = value.month.toString().padLeft(2, '0');
  final day = value.day.toString().padLeft(2, '0');
  return '$year-$month-$day';
}

DateTime? _parseDateOnly(Object? value) {
  if (value == null) return null;
  final parsed = DateTime.tryParse(value.toString());
  if (parsed == null) return null;
  return DateTime(parsed.year, parsed.month, parsed.day);
}

int? _asInt(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return value == null ? null : int.tryParse(value.toString());
}

bool _asBool(Object? value) => value == true || value == 1 || value == '1';

DateTime _asDateTime(Object? value) {
  return DateTime.tryParse(value?.toString() ?? '') ??
      DateTime.fromMillisecondsSinceEpoch(0);
}

DateTime? _asNullableDateTime(Object? value) {
  if (value == null) return null;
  return DateTime.tryParse(value.toString());
}