/// A user-defined folder inside the single Observant notes library.
///
/// The default journal category uses [defaultJournalId]. It is seeded once by
/// [NotesRepository] and is not tied to any of the app's other sections.
class NoteCategory {
  static const String defaultJournalId = 'observant-default-journal';
  static const String defaultJournalName = 'المدونة';

  final String id;
  final String name;
  final String? description;
  final String? coverLocalPath;
  final int? iconCodePoint;
  final int? colorValue;
  final int sortOrder;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime? archivedAt;

  const NoteCategory({
    required this.id,
    required this.name,
    this.description,
    this.coverLocalPath,
    this.iconCodePoint,
    this.colorValue,
    this.sortOrder = 0,
    required this.createdAt,
    required this.updatedAt,
    this.archivedAt,
  });

  bool get isDefaultJournal => id == defaultJournalId;
  bool get isArchived => archivedAt != null;

  Map<String, Object?> toMap() => {
        'id': id,
        'name': name,
        'description': description,
        'cover_local_path': coverLocalPath,
        'icon_code_point': iconCodePoint,
        'color_value': colorValue,
        'sort_order': sortOrder,
        'created_at': createdAt.toIso8601String(),
        'updated_at': updatedAt.toIso8601String(),
        'archived_at': archivedAt?.toIso8601String(),
      };

  factory NoteCategory.fromMap(Map<String, Object?> map) {
    return NoteCategory(
      id: map['id']?.toString() ?? '',
      name: map['name']?.toString() ?? '',
      description: map['description'] as String?,
      coverLocalPath: map['cover_local_path'] as String?,
      iconCodePoint: _asInt(map['icon_code_point']),
      colorValue: _asInt(map['color_value']),
      sortOrder: _asInt(map['sort_order']) ?? 0,
      createdAt: _asDateTime(map['created_at']),
      updatedAt: _asDateTime(map['updated_at']),
      archivedAt: _asNullableDateTime(map['archived_at']),
    );
  }

  NoteCategory copyWith({
    String? name,
    String? description,
    bool clearDescription = false,
    String? coverLocalPath,
    bool clearCoverLocalPath = false,
    int? iconCodePoint,
    bool clearIconCodePoint = false,
    int? colorValue,
    bool clearColorValue = false,
    int? sortOrder,
    DateTime? updatedAt,
    DateTime? archivedAt,
    bool clearArchivedAt = false,
  }) {
    return NoteCategory(
      id: id,
      name: name ?? this.name,
      description:
          clearDescription ? null : (description ?? this.description),
      coverLocalPath: clearCoverLocalPath
          ? null
          : (coverLocalPath ?? this.coverLocalPath),
      iconCodePoint:
          clearIconCodePoint ? null : (iconCodePoint ?? this.iconCodePoint),
      colorValue: clearColorValue ? null : (colorValue ?? this.colorValue),
      sortOrder: sortOrder ?? this.sortOrder,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      archivedAt: clearArchivedAt ? null : (archivedAt ?? this.archivedAt),
    );
  }
}

int? _asInt(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return value == null ? null : int.tryParse(value.toString());
}

DateTime _asDateTime(Object? value) {
  return DateTime.tryParse(value?.toString() ?? '') ?? DateTime.fromMillisecondsSinceEpoch(0);
}

DateTime? _asNullableDateTime(Object? value) {
  if (value == null) return null;
  return DateTime.tryParse(value.toString());
}
