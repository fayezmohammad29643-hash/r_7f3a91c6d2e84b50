import 'dart:convert';

import 'package:observant/features/notes/services/note_log_service.dart';

/// One ordered content block inside a note page.
///
/// `data` is intentionally structured JSON so the editor can add block types
/// later without changing the page table for every formatting feature.
class NoteBlock {
  final String id;
  final String pageId;
  final String type;
  final Map<String, dynamic> data;
  final int orderIndex;
  final DateTime createdAt;
  final DateTime updatedAt;

  const NoteBlock({
    required this.id,
    required this.pageId,
    required this.type,
    this.data = const {},
    required this.orderIndex,
    required this.createdAt,
    required this.updatedAt,
  });

  Map<String, Object?> toMap() => {
        'id': id,
        'page_id': pageId,
        'block_type': type,
        'data_json': jsonEncode(data),
        'order_index': orderIndex,
        'created_at': createdAt.toIso8601String(),
        'updated_at': updatedAt.toIso8601String(),
      };

  factory NoteBlock.fromMap(Map<String, Object?> map) {
    final rawData = map['data_json']?.toString();
    Map<String, dynamic> data = {};
    if (rawData != null && rawData.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawData);
        if (decoded is Map) {
          data = decoded.map((key, value) => MapEntry(key.toString(), value));
        }
      } on FormatException {
        NoteLogService.instance.log(
          level: 'warning',
          scope: 'notes.models.note_block',
          event: 'malformed_block_data',
          message: 'A stored note block data field was not valid JSON; it was kept as plain text.',
          stackTrace: StackTrace.current,
        );
        data = {'text': rawData};
      }
    }

    return NoteBlock(
      id: map['id']?.toString() ?? '',
      pageId: map['page_id']?.toString() ?? '',
      type: map['block_type']?.toString() ?? 'paragraph',
      data: data,
      orderIndex: _asInt(map['order_index']) ?? 0,
      createdAt: DateTime.tryParse(map['created_at']?.toString() ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
      updatedAt: DateTime.tryParse(map['updated_at']?.toString() ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
    );
  }

  NoteBlock copyWith({
    String? pageId,
    String? type,
    Map<String, dynamic>? data,
    int? orderIndex,
    DateTime? updatedAt,
  }) {
    return NoteBlock(
      id: id,
      pageId: pageId ?? this.pageId,
      type: type ?? this.type,
      data: data ?? this.data,
      orderIndex: orderIndex ?? this.orderIndex,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}

int? _asInt(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return value == null ? null : int.tryParse(value.toString());
}
