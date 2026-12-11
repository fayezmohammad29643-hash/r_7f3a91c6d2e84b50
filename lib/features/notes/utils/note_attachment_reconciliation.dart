import 'dart:convert';

import '../data/note_id_generator.dart';
import '../models/note_attachment.dart';
import '../models/note_block.dart';

/// Repairs the relationship between the visible media embed and its metadata
/// row without discarding either source. Older app versions could persist an
/// attachment row before its embed, or retain a block ID that no longer exists.
class NoteAttachmentReconciliationResult {
  const NoteAttachmentReconciliationResult({
    required this.blocks,
    required this.attachmentBlockIds,
  });

  final List<NoteBlock> blocks;

  /// Attachment IDs whose metadata row must be linked to the resolved block.
  final Map<String, String> attachmentBlockIds;
}

class NoteAttachmentReconciliation {
  const NoteAttachmentReconciliation._();

  static NoteAttachmentReconciliationResult reconcile({
    required String pageId,
    required List<NoteBlock> blocks,
    required List<NoteAttachment> attachments,
    Set<String> deletedAttachmentIds = const <String>{},
  }) {
    final result = <NoteBlock>[];
    for (final block in blocks.where(
      (item) => item.pageId.isEmpty || item.pageId == pageId,
    )) {
      if (_isMedia(block) &&
          deletedAttachmentIds.contains(
            block.data['attachment_id']?.toString(),
          )) {
        continue;
      }
      result.add(_removeDeletedInlineEmbeds(block, deletedAttachmentIds));
    }
    result.sort((a, b) => a.orderIndex.compareTo(b.orderIndex));
    final usedBlockIds = result.map((block) => block.id).toSet();
    final linkedBlockIds = <String>{};
    final attachmentBlockIds = <String, String>{};

    for (final attachment in attachments) {
      if (attachment.deletedAt != null ||
          attachment.pageId != pageId ||
          attachment.localPath.trim().isEmpty) {
        continue;
      }

      final attachmentId = attachment.id.trim();
      if (attachmentId.isEmpty || deletedAttachmentIds.contains(attachmentId))
        continue;

      // An inline media embed belongs to its paragraph. Reuse that parent
      // rather than fabricating a duplicate standalone image/file block.
      NoteBlock? inlineParent;
      for (final candidate in result) {
        if (_containsInlineAttachment(candidate, attachmentId)) {
          inlineParent = candidate;
          break;
        }
      }
      if (inlineParent != null) {
        linkedBlockIds.add(inlineParent.id);
        attachmentBlockIds[attachmentId] = inlineParent.id;
        continue;
      }

      var matchIndex = result.indexWhere(
        (block) =>
            _isMedia(block) &&
            block.data['attachment_id']?.toString() == attachmentId &&
            !linkedBlockIds.contains(block.id),
      );

      if (matchIndex < 0 && attachment.localPath.trim().isNotEmpty) {
        matchIndex = result.indexWhere(
          (block) =>
              _isMedia(block) &&
              !linkedBlockIds.contains(block.id) &&
              _empty(block.data['attachment_id']) &&
              block.data['local_path']?.toString() == attachment.localPath,
        );
      }

      late NoteBlock resolved;
      if (matchIndex >= 0) {
        final previous = result[matchIndex];
        final data = Map<String, dynamic>.from(previous.data);
        data['attachment_id'] = attachmentId;
        if (_empty(data['local_path']) && attachment.localPath.isNotEmpty) {
          data['local_path'] = attachment.localPath;
        }
        if (_empty(data['file_name']) && attachment.fileName.isNotEmpty) {
          data['file_name'] = attachment.fileName;
        }
        if (_empty(data['mime_type']) && !_empty(attachment.mimeType)) {
          data['mime_type'] = attachment.mimeType;
        }
        if (data['size_bytes'] == null && attachment.sizeBytes != null) {
          data['size_bytes'] = attachment.sizeBytes;
        }
        final expectedType = _isImage(attachment.mimeType, attachment.fileName)
            ? 'image'
            : 'file';
        if (expectedType == 'image') {
          data.putIfAbsent('canvas_width', () => 320.0);
          data.putIfAbsent('canvas_rotation', () => 0.0);
          data.putIfAbsent('image_aspect_ratio', () => 1.4);
        }
        resolved = previous.copyWith(
          pageId: pageId,
          type: expectedType,
          data: data,
          updatedAt: previous.updatedAt,
        );
        result[matchIndex] = resolved;
      } else {
        final blockId = NoteIdGenerator.create('block');
        final isImage = _isImage(attachment.mimeType, attachment.fileName);
        final now = attachment.updatedAt;
        final data = <String, dynamic>{
          'attachment_id': attachmentId,
          'local_path': attachment.localPath,
          'file_name': attachment.fileName,
          if (!_empty(attachment.mimeType)) 'mime_type': attachment.mimeType,
          if (attachment.sizeBytes != null) 'size_bytes': attachment.sizeBytes,
          if (isImage) ...{
            'canvas_width': 320.0,
            'canvas_rotation': 0.0,
            'image_aspect_ratio': 1.4,
          },
        };
        resolved = NoteBlock(
          id: blockId,
          pageId: pageId,
          type: isImage ? 'image' : 'file',
          data: data,
          orderIndex: result.length,
          createdAt: attachment.createdAt,
          updatedAt: now,
        );
        result.add(resolved);
        usedBlockIds.add(blockId);
      }

      linkedBlockIds.add(resolved.id);
      attachmentBlockIds[attachmentId] = resolved.id;
    }

    final normalized = <NoteBlock>[
      for (var index = 0; index < result.length; index++)
        result[index].copyWith(pageId: pageId, orderIndex: index),
    ];
    return NoteAttachmentReconciliationResult(
      blocks: List<NoteBlock>.unmodifiable(normalized),
      attachmentBlockIds: Map<String, String>.unmodifiable(attachmentBlockIds),
    );
  }

  static bool _containsInlineAttachment(NoteBlock block, String attachmentId) {
    final raw = block.data['inline_embeds'];
    if (raw is! List) return false;
    for (final item in raw.whereType<Map>()) {
      final entry = item.map((key, value) => MapEntry(key.toString(), value));
      final payload = _decodePayload(entry['payload']);
      final payloadData = payload?['data'];
      final id = payloadData is Map
          ? payloadData['attachment_id']?.toString() ??
                entry['attachment_id']?.toString()
          : entry['attachment_id']?.toString();
      if (id == attachmentId) return true;
    }
    return false;
  }

  static Map<String, dynamic>? _decodePayload(Object? raw) {
    if (raw is! String || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return decoded.map((key, value) => MapEntry(key.toString(), value));
      }
    } on FormatException {
      // A malformed legacy payload remains opaque and is not guessed.
    }
    return null;
  }

  static NoteBlock _removeDeletedInlineEmbeds(
    NoteBlock block,
    Set<String> deletedAttachmentIds,
  ) {
    final raw = block.data['inline_embeds'];
    if (raw is! List || deletedAttachmentIds.isEmpty) return block;
    final sourceText = block.data['text']?.toString() ?? '';
    final kept = <Map<String, dynamic>>[];
    final removedOffsets = <int>[];
    for (final item in raw.whereType<Map>()) {
      final entry = item.map((key, value) => MapEntry(key.toString(), value));
      final payload = _decodePayload(entry['payload']);
      final payloadData = payload?['data'];
      final id = payloadData is Map
          ? payloadData['attachment_id']?.toString() ??
                entry['attachment_id']?.toString()
          : entry['attachment_id']?.toString();
      final offset = int.tryParse(entry['offset']?.toString() ?? '');
      if (id != null && deletedAttachmentIds.contains(id)) {
        if (offset != null &&
            offset >= 0 &&
            offset < sourceText.length &&
            sourceText.codeUnitAt(offset) == 0xFFFC) {
          removedOffsets.add(offset);
        }
      } else {
        kept.add(entry);
      }
    }
    if (kept.length == raw.length) return block;

    removedOffsets.sort();
    var text = sourceText;
    for (final offset in removedOffsets.reversed) {
      text = text.replaceRange(offset, offset + 1, '');
    }
    final data = Map<String, dynamic>.from(block.data)..['text'] = text;
    data['inline_embeds'] = [
      for (final entry in kept)
        Map<String, dynamic>.from(entry)
          ..['offset'] =
              (int.tryParse(entry['offset']?.toString() ?? '') ?? 0) -
              removedOffsets
                  .where(
                    (offset) =>
                        offset <
                        (int.tryParse(entry['offset']?.toString() ?? '') ?? 0),
                  )
                  .length,
    ];
    if (kept.isEmpty) data.remove('inline_embeds');

    final marks = data['marks'];
    if (marks is List && removedOffsets.isNotEmpty) {
      data['marks'] = marks
          .whereType<Map>()
          .map((rawMark) {
            final mark = rawMark.map(
              (key, value) => MapEntry(key.toString(), value),
            );
            final start = int.tryParse(mark['start']?.toString() ?? '') ?? 0;
            final end = int.tryParse(mark['end']?.toString() ?? '') ?? 0;
            final startShift = removedOffsets
                .where((offset) => offset < start)
                .length;
            final endShift = removedOffsets
                .where((offset) => offset < end)
                .length;
            return <String, dynamic>{
              ...mark,
              'start': start - startShift,
              'end': end - endShift,
            };
          })
          .where((mark) => (mark['end'] as int) > (mark['start'] as int))
          .toList();
    }
    return block.copyWith(data: data);
  }

  static bool _isMedia(NoteBlock block) =>
      block.type == 'image' || block.type == 'file';

  static bool _empty(Object? value) =>
      value == null || value.toString().trim().isEmpty;

  static bool _isImage(String? mimeType, String fileName) {
    if (mimeType?.toLowerCase().startsWith('image/') == true) return true;
    final extension = fileName.split('.').last.toLowerCase();
    return const {
      'jpg',
      'jpeg',
      'png',
      'webp',
      'gif',
      'heic',
      'avif',
      'bmp',
      'svg',
      'tif',
      'tiff',
    }.contains(extension);
  }
}
