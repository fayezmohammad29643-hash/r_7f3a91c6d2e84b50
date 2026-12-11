import 'dart:convert';

import '../models/note_attachment.dart';
import '../models/note_block.dart';

/// In-memory bridge between Quill's stable media identity and canonical
/// attachment metadata stored in note_attachments.
class NoteMediaResolver {
  NoteMediaResolver({Iterable<NoteAttachment> attachments = const []}) {
    replace(attachments);
  }

  final Map<String, NoteAttachment> _byId = <String, NoteAttachment>{};

  void replace(Iterable<NoteAttachment> attachments) {
    _byId
      ..clear()
      ..addEntries(
        attachments
            .where(
              (item) => item.id.trim().isNotEmpty && item.deletedAt == null,
            )
            .map((item) => MapEntry(item.id, item)),
      );
  }

  void register(NoteAttachment attachment) {
    if (attachment.id.trim().isEmpty) {
      throw ArgumentError.value(attachment.id, 'attachment.id');
    }
    if (attachment.deletedAt != null) {
      _byId.remove(attachment.id);
    } else {
      _byId[attachment.id] = attachment;
    }
  }

  NoteAttachment? attachment(String? attachmentId) {
    final id = attachmentId?.trim() ?? '';
    return id.isEmpty ? null : _byId[id];
  }

  List<NoteAttachment> attachmentsForPage(String pageId) => _byId.values
      .where((item) => item.pageId == pageId)
      .toList(growable: false);

  NoteBlock hydrateBlock(NoteBlock block) {
    if (block.type == 'image' || block.type == 'file') {
      final resolved = _resolve(
        block.data['attachment_id']?.toString(),
        legacyPath: block.data['local_path']?.toString(),
      );
      if (resolved == null) return block;
      return block.copyWith(data: _withCanonicalMetadata(block.data, resolved));
    }

    final rawInline = block.data['inline_embeds'];
    if (rawInline is! List) return block;
    var changed = false;
    final hydratedEntries = <Map<String, dynamic>>[];
    for (final raw in rawInline.whereType<Map>()) {
      final entry = raw.map((key, value) => MapEntry(key.toString(), value));
      final payload = _decodePayload(entry['payload']);
      if (payload == null || payload['data'] is! Map) {
        hydratedEntries.add(entry);
        continue;
      }
      final data = (payload['data'] as Map).map(
        (key, value) => MapEntry(key.toString(), value),
      );
      final resolved = _resolve(
        data['attachment_id']?.toString() ?? entry['attachment_id']?.toString(),
        legacyPath:
            data['local_path']?.toString() ?? entry['local_path']?.toString(),
      );
      if (resolved != null) {
        final hydratedData = _withCanonicalMetadata(data, resolved);
        payload['data'] = hydratedData;
        entry['payload'] = jsonEncode(payload);
        // Top-level fields are a short-lived render projection used by legacy
        // inline widgets. persistableBlocks strips them before SQLite writes.
        entry['attachment_id'] = resolved.id;
        entry['local_path'] = resolved.localPath;
        entry['file_name'] = resolved.fileName;
        if (resolved.mimeType != null) entry['mime_type'] = resolved.mimeType;
        if (resolved.sizeBytes != null)
          entry['size_bytes'] = resolved.sizeBytes;
        changed = true;
      }
      hydratedEntries.add(entry);
    }
    if (!changed) return block;
    final updated = Map<String, dynamic>.from(block.data)
      ..['inline_embeds'] = hydratedEntries;
    return block.copyWith(data: updated);
  }

  List<NoteBlock> hydrateBlocks(Iterable<NoteBlock> blocks) =>
      blocks.map(hydrateBlock).toList(growable: false);

  NoteBlock? hydrateInlinePayload(String rawPayload) {
    final payload = _decodePayload(rawPayload);
    if (payload == null || payload['data'] is! Map) return null;
    final data = (payload['data'] as Map).map(
      (key, value) => MapEntry(key.toString(), value),
    );
    final block = NoteBlock(
      id: payload['id']?.toString() ?? '',
      pageId: payload['page_id']?.toString() ?? '',
      type: payload['block_type']?.toString() ?? 'image',
      data: data,
      orderIndex: _asInt(payload['order_index']) ?? 0,
      createdAt: _asDateTime(payload['created_at']),
      updatedAt: _asDateTime(payload['updated_at']),
    );
    return hydrateBlock(block);
  }

  NoteAttachment? _resolve(String? attachmentId, {String? legacyPath}) {
    final direct = attachment(attachmentId);
    if (direct != null) return direct;
    if (legacyPath != null && legacyPath.isNotEmpty) {
      for (final item in _byId.values) {
        if (item.localPath == legacyPath) return item;
      }
    }
    return null;
  }

  static Map<String, dynamic> _withCanonicalMetadata(
    Map<String, dynamic> data,
    NoteAttachment attachment,
  ) {
    final resolved = Map<String, dynamic>.from(data)
      ..['attachment_id'] = attachment.id
      ..['local_path'] = attachment.localPath
      ..['file_name'] = attachment.fileName;

    if (attachment.mimeType == null) {
      resolved.remove('mime_type');
    } else {
      resolved['mime_type'] = attachment.mimeType;
    }
    if (attachment.sizeBytes == null) {
      resolved.remove('size_bytes');
    } else {
      resolved['size_bytes'] = attachment.sizeBytes;
    }
    if (attachment.checksum == null) {
      resolved.remove('checksum');
    } else {
      resolved['checksum'] = attachment.checksum;
    }
    return resolved;
  }

  static List<NoteBlock> persistableBlocks(Iterable<NoteBlock> blocks) =>
      blocks.map(_persistableBlock).toList(growable: false);

  static NoteBlock _persistableBlock(NoteBlock block) {
    final data = Map<String, dynamic>.from(block.data);
    if (block.type == 'image' || block.type == 'file') {
      _removeCanonicalFields(data);
    }
    final rawInline = data['inline_embeds'];
    if (rawInline is List) {
      final entries = <Map<String, dynamic>>[];
      for (final raw in rawInline.whereType<Map>()) {
        final entry = raw.map((key, value) => MapEntry(key.toString(), value));
        final payload = _decodePayload(entry['payload']);
        final payloadData = payload?['data'];
        if (payload != null && payloadData is Map) {
          final cleanData = payloadData.map(
            (key, value) => MapEntry(key.toString(), value),
          );
          _removeCanonicalFields(cleanData);
          payload['data'] = cleanData;
          entry['payload'] = jsonEncode(payload);
        }
        final id = _inlineAttachmentId(entry, payload);
        _removeCanonicalFields(entry);
        if (id.isNotEmpty) entry['attachment_id'] = id;
        entries.add(entry);
      }
      data['inline_embeds'] = entries;
      if (entries.isEmpty) data.remove('inline_embeds');
    }
    return block.copyWith(data: data);
  }

  static void _removeCanonicalFields(Map<String, dynamic> data) {
    for (final key in const [
      'local_path',
      'remote_path',
      'file_name',
      'mime_type',
      'size_bytes',
      'checksum',
    ]) {
      data.remove(key);
    }
  }

  static Map<String, String> attachmentReferences(Iterable<NoteBlock> blocks) {
    final result = <String, String>{};
    for (final block in blocks) {
      if (block.type == 'image' || block.type == 'file') {
        final id = block.data['attachment_id']?.toString().trim() ?? '';
        if (id.isNotEmpty) result[id] = block.id;
      }
      final inline = block.data['inline_embeds'];
      if (inline is! List) continue;
      for (final raw in inline.whereType<Map>()) {
        final entry = raw.map((key, value) => MapEntry(key.toString(), value));
        final id = _inlineAttachmentId(entry, _decodePayload(entry['payload']));
        if (id.isNotEmpty) result[id] = block.id;
      }
    }
    return result;
  }

  static Map<String, NoteAttachment> legacyAttachmentsFromBlocks(
    Iterable<NoteBlock> blocks,
  ) {
    final result = <String, NoteAttachment>{};
    for (final block in blocks) {
      if (block.type == 'image' || block.type == 'file') {
        final candidate = _legacyAttachment(
          data: block.data,
          pageId: block.pageId,
          createdAt: block.createdAt,
          updatedAt: block.updatedAt,
        );
        if (candidate != null) result[candidate.id] = candidate;
      }
      final inline = block.data['inline_embeds'];
      if (inline is! List) continue;
      for (final raw in inline.whereType<Map>()) {
        final entry = raw.map((key, value) => MapEntry(key.toString(), value));
        final payload = _decodePayload(entry['payload']);
        final rawData = payload?['data'];
        final data = rawData is Map
            ? rawData.map((key, value) => MapEntry(key.toString(), value))
            : <String, dynamic>{};
        data['attachment_id'] ??= entry['attachment_id'];
        data['local_path'] ??= entry['local_path'];
        data['file_name'] ??= entry['file_name'];
        data['mime_type'] ??= entry['mime_type'];
        data['size_bytes'] ??= entry['size_bytes'];
        data['checksum'] ??= entry['checksum'];
        final candidate = _legacyAttachment(
          data: data,
          pageId: block.pageId,
          createdAt: _asDateTime(payload?['created_at']),
          updatedAt: _asDateTime(payload?['updated_at']),
        );
        if (candidate != null) result[candidate.id] = candidate;
      }
    }
    return result;
  }

  static bool containsInlineAttachment(NoteBlock block, String attachmentId) {
    final inline = block.data['inline_embeds'];
    if (inline is! List) return false;
    return inline.whereType<Map>().any((raw) {
      final entry = raw.map((key, value) => MapEntry(key.toString(), value));
      return _inlineAttachmentId(entry, _decodePayload(entry['payload'])) ==
          attachmentId;
    });
  }

  static String _inlineAttachmentId(
    Map<String, dynamic> entry,
    Map<String, dynamic>? payload,
  ) {
    final rawData = payload?['data'];
    if (rawData is Map) {
      final id = rawData['attachment_id']?.toString().trim() ?? '';
      if (id.isNotEmpty) return id;
    }
    return entry['attachment_id']?.toString().trim() ?? '';
  }

  static NoteAttachment? _legacyAttachment({
    required Map<String, dynamic> data,
    required String pageId,
    required DateTime createdAt,
    required DateTime updatedAt,
  }) {
    final id = data['attachment_id']?.toString().trim() ?? '';
    final path = data['local_path']?.toString().trim() ?? '';
    if (id.isEmpty || path.isEmpty) return null;
    final parts = path.split(RegExp(r'[/\\]')).where((part) => part.isNotEmpty);
    final fallbackName = parts.isEmpty ? '' : parts.last;
    final name = data['file_name']?.toString().trim().isNotEmpty == true
        ? data['file_name'].toString()
        : fallbackName;
    if (name.isEmpty) return null;
    return NoteAttachment(
      id: id,
      pageId: pageId,
      fileName: name,
      mimeType: data['mime_type']?.toString(),
      localPath: path,
      sizeBytes: _asInt(data['size_bytes']),
      checksum: data['checksum']?.toString(),
      createdAt: createdAt,
      updatedAt: updatedAt,
    );
  }

  static Map<String, dynamic>? _decodePayload(Object? raw) {
    if (raw is! String || raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return decoded.map((key, value) => MapEntry(key.toString(), value));
      }
    } on FormatException {
      // Preserve unsupported payloads as opaque embeds.
    }
    return null;
  }

  static int? _asInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return value == null ? null : int.tryParse(value.toString());
  }

  static DateTime _asDateTime(Object? value) =>
      DateTime.tryParse(value?.toString() ?? '') ??
      DateTime.fromMillisecondsSinceEpoch(0);
}
