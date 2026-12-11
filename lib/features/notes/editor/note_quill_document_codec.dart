import 'dart:convert';

import 'package:dart_quill_delta/dart_quill_delta.dart';
import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart';

import '../data/note_id_generator.dart';
import '../models/note_block.dart';
import '../utils/note_text_direction.dart';

/// Lossless bridge between the existing NoteBlock storage model and Quill's
/// Delta document model. Supabase and the note_blocks/data_json schema remain
/// unchanged; Quill is only the in-memory editing representation.
class NoteQuillDocumentCodec {
  NoteQuillDocumentCodec._();

  static const int metadataVersion = 1;
  static const String metadataPrefix = 'observant:note-block:v1:';
  static const String tableEmbedType = 'observant_table';
  static const String toggleEmbedType = 'observant_toggle';
  static const String dividerEmbedType = 'observant_divider';
  static const String imageEmbedType = 'observant_image';
  static const String fileEmbedType = 'observant_file';
  static const String linkEmbedType = 'observant_link';
  static const String pageLinkEmbedType = 'observant_page_link';
  static const String noteEmbedType = 'observant_note_embed';
  static const String calloutEmbedType = 'observant_callout';
  static const String mathEmbedType = 'observant_math';
  static const String diagramEmbedType = 'observant_diagram';
  static const String chartEmbedType = 'observant_chart';
  static const String propertiesEmbedType = 'observant_properties';
  static const String tagsEmbedType = 'observant_tags';
  static const String checklistStrikeBackupKey = '_observant_task_strike_backup';


  /// Every persisted block can be represented in the single Quill document.
  /// Known text types use native Delta lines; known and future custom types use
  /// a lossless custom embed carrying the complete NoteBlock payload.
  static bool supportsQuillEditing(Iterable<NoteBlock> blocks) =>
      blocks.every((block) => block.id.isNotEmpty && block.type.trim().isNotEmpty);

  /// Normalizes custom embed data (or an entire Delta `insert` value) to
  /// `{'type': <embed type>, 'data': <payload string>}`, or null.
  ///
  /// Flutter Quill wraps custom embeds as `{'custom':
  /// '{"&lt;embedType&gt;": "&lt;payload&gt;"}'}`. Existing documents may also contain a
  /// direct one-key embed map, a `{type, data}` object, a JSON string, or a live
  /// Embeddable instance. All readers go through this normalizer.
  static Map<String, dynamic>? normalizeCustom(Object? rawEmbed) {
    return _normalizeCustom(rawEmbed, depth: 0);
  }

  static Map<String, dynamic>? _normalizeCustom(
    Object? rawEmbed, {
    required int depth,
  }) {
    if (rawEmbed == null || depth > 8) return null;
    var value = rawEmbed;

    if (value is String) {
      final trimmed = value.trim();
      if (!trimmed.startsWith('{') && !trimmed.startsWith('[')) return null;
      try {
        value = jsonDecode(trimmed);
      } on FormatException {
        return null;
      }
    }

    if (value is Map) {
      final map = value.map((key, entry) => MapEntry(key.toString(), entry));

      // Flutter Quill and older app builds can wrap the custom value under
      // `custom`. Unwrap recursively rather than assuming a single fixed depth.
      if (map.containsKey('custom')) {
        final nested = _normalizeCustom(map['custom'], depth: depth + 1);
        if (nested != null) return nested;
      }

      if (map.containsKey('type') && map.containsKey('data')) {
        final type = map['type']?.toString() ?? '';
        final data = map['data'];
        // A few serializers wrap a CustomBlockEmbed in another `custom`
        // envelope. Prefer the inner concrete embed type when available.
        if (type == 'custom') {
          final nested = _normalizeCustom(data, depth: depth + 1);
          if (nested != null) return nested;
        }
        return {
          'type': type,
          'data': _customPayloadToString(data),
        };
      }

      if (map.length == 1) {
        final entry = map.entries.single;
        if (entry.key == 'custom') {
          return _normalizeCustom(entry.value, depth: depth + 1);
        }
        return {
          'type': entry.key,
          'data': _customPayloadToString(entry.value),
        };
      }

      // Some Delta adapters serialize the embed as a nested object with one
      // additional wrapper level. Only accept a nested value that itself
      // resolves to a valid embed shape.
      for (final nestedValue in map.values) {
        final nested = _normalizeCustom(nestedValue, depth: depth + 1);
        if (nested != null) return nested;
      }
      return null;
    }

    // The document tree exposes Embeddable objects directly. This path is
    // authoritative for flutter_quill 11.x and avoids depending on how
    // Delta.toJson() chooses to wrap CustomBlockEmbed values.
    try {
      final dynamic embed = value;
      final type = embed.type;
      final data = embed.data;
      if (type != null) {
        final typeName = type.toString();
        if (typeName == 'custom') {
          final nested = _normalizeCustom(data, depth: depth + 1);
          if (nested != null) return nested;
        }
        return {
          'type': typeName,
          'data': _customPayloadToString(data),
        };
      }
    } catch (_) {
      // Continue with the null result for non-embed values.
    }

    // A few package versions expose an object with toJson() rather than the
    // raw {type: data} map. Normalize that public representation as a fallback.
    try {
      final dynamic serializable = value;
      final Object? jsonValue = serializable.toJson();
      if (!identical(jsonValue, value)) {
        return _normalizeCustom(jsonValue, depth: depth + 1);
      }
    } catch (_) {
      // Not a JSON-serializable embed object.
    }
    return null;
  }

  static String _customPayloadToString(Object? value) {
    if (value == null) return '';
    if (value is String) return value;
    if (value is Map || value is List) return jsonEncode(value);
    return value.toString();
  }

  /// Builds the JSON-map representation required by Quill Delta for a custom
  /// embed. Keep the outer `custom` envelope: Flutter Quill unwraps it when
  /// building the editor widget and reconstructs the concrete custom type.
  ///
  /// Do not put an [Embeddable] object directly into a hand-built Delta that is
  /// later passed to `QuillController.compose`. Document.compose normalizes
  /// that object for the live tree, but retains the original operation value
  /// in its Delta snapshot. The tree can render it while Delta readers cannot
  /// reliably serialize or decode it. A JSON map keeps both representations
  /// consistent.
  static Map<String, dynamic> customEmbedInsertJson({
    required String embedType,
    required String payload,
  }) {
    return BlockEmbed.custom(CustomBlockEmbed(embedType, payload)).toJson();
  }

  /// Returns a JSON-safe Delta view. flutter_quill 11.6.0 may expose an
  /// Embeddable object in an operation after a caller used Document.compose
  /// directly. Convert that value with the same `toJson()` representation used
  /// by Document.insert, without flattening or changing the custom envelope.
  static List<dynamic> canonicalDeltaJson(Document document) {
    final result = <dynamic>[];
    for (final rawOperation in document.toDelta().toJson()) {
      final operation = Map<String, dynamic>.from(
        rawOperation.map((key, value) => MapEntry(key.toString(), value)),
      );
      final insert = operation['insert'];
      if (insert is Embeddable) {
        operation['insert'] = insert.toJson();
      }
      result.add(operation);
    }
    return result;
  }

  /// Convert ordered persisted NoteBlocks to one Quill Delta document.
  ///
  /// When [ensureTrailingParagraph] is true and the last block is an embed
  /// (image, file, table...), an empty paragraph line is appended so the user
  /// always has a line to put the caret on below it.
  static Document toDocument(
    Iterable<NoteBlock> sourceBlocks, {
    bool ensureTrailingParagraph = false,
  }) {
    final blocks = sourceBlocks.toList()
      ..sort((a, b) => a.orderIndex.compareTo(b.orderIndex));
    final delta = Delta();

    if (blocks.isEmpty) {
      final placeholder = NoteBlock(
        id: NoteIdGenerator.create('block'),
        pageId: '',
        type: 'paragraph',
        data: const {'text': '', '_observant_synthetic': true},
        orderIndex: 0,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );
      delta.insert('\n', _lineAttributes(placeholder));
      return Document.fromJson(delta.toJson());
    }

    for (final block in blocks) {
      if (_isEmbedBlock(block.type)) {
        final payload = encodeEmbedPayload(block);
        delta.insert(
          customEmbedInsertJson(
            embedType: _embedTypeFor(block.type),
            payload: payload,
          ),
        );
        delta.insert('\n', _lineAttributes(block));
        continue;
      }

      final text = block.data['text']?.toString() ?? '';
      final documentBlock = _withChecklistStrikeBackup(block, text);
      if (block.type == 'code') {
        final codeLines = text.split('\n');
        for (var lineIndex = 0; lineIndex < codeLines.length; lineIndex++) {
          delta.insert(codeLines[lineIndex]);
          delta.insert(
            '\n',
            _lineAttributes(
              block,
              lineText: codeLines[lineIndex],
              extraMetadata: {
                '_code_group': block.id,
                '_code_part': lineIndex,
              },
            ),
          );
        }
      } else {
        final isCompletedTask = block.type == 'checklist' &&
            _asBool(block.data['checked']);
        final inlineEmbeds = _inlineEmbedEntries(block.data['inline_embeds']);
        if (inlineEmbeds.isEmpty) {
          _appendTextWithMarks(
            delta,
            text,
            block.data['marks'],
            strikeEntireText: isCompletedTask,
          );
        } else {
          _appendTextWithInlineEmbeds(
            delta,
            text,
            block.data['marks'],
            inlineEmbeds,
            strikeEntireText: isCompletedTask,
          );
        }
        delta.insert('\n', _lineAttributes(documentBlock));
      }
    }

    if (ensureTrailingParagraph && _isEmbedBlock(blocks.last.type)) {
      final now = DateTime.now();
      delta.insert(
        '\n',
        _lineAttributes(
          NoteBlock(
            id: NoteIdGenerator.create('block'),
            pageId: blocks.last.pageId,
            type: 'paragraph',
            data: const {'text': '', '_observant_synthetic': true},
            orderIndex: blocks.length,
            createdAt: now,
            updatedAt: now,
          ),
        ),
      );
    }

    return Document.fromJson(delta.toJson());
  }

  /// Rebuild NoteBlocks from a Quill document. previousBlocks supplies stable
  /// IDs for newly-created lines whose original line metadata was split by
  /// normal Quill editing operations.
  static List<NoteBlock> toNoteBlocks(
    Document document, {
    required String fallbackPageId,
    List<NoteBlock> previousBlocks = const [],
    DateTime? updatedAt,
  }) {
    final now = updatedAt ?? DateTime.now();
    final result = <NoteBlock>[];
    final usedIds = <String>{};
    final text = StringBuffer();
    final marks = <Map<String, Object?>>[];
    final lineMetadata = <Map<String, dynamic>>[];
    final operations = canonicalDeltaJson(document);
    final documentBlockIds = _collectDocumentBlockIds(operations);
    NoteBlock? pendingEmbed;
    final pendingInlineEmbeds = <Map<String, dynamic>>[];
    var textOffset = 0;
    String? activeRawCodeGroup;
    String? activeEffectiveCodeGroup;
    int? activeCodePart;
    final seenCodeGroups = <String>{};

    void appendText(String value, Map<String, dynamic> attributes) {
      if (value.isEmpty) return;

      // A legacy image/file may have been stored as a block embed on its own
      // line. If the user later types beside it, promote that media node into
      // this text line instead of discarding the newly typed text when the line
      // is flushed. New media inserted inline carries the same marker in its
      // payload, so both paths converge on the same persisted representation.
      if (pendingEmbed != null &&
          const {'image', 'file'}.contains(pendingEmbed!.type)) {
        final media = pendingEmbed!;
        pendingEmbed = null;
        final inlineData = _copyJsonMap(media.data)
          ..['_observant_inline_embed'] = true;
        final inlineMedia = media.copyWith(data: inlineData);
        final mediaOffset = textOffset;
        text.write('\uFFFC');
        textOffset++;
        pendingInlineEmbeds.add({
          'id': inlineMedia.id,
          'offset': mediaOffset,
          'embed_type': _embedTypeFor(inlineMedia.type),
          'payload': encodeEmbedPayload(inlineMedia),
          'attachment_id': inlineMedia.data['attachment_id']?.toString() ?? '',
        });
      }

      final start = textOffset;
      text.write(value);
      textOffset += value.length;
      final link = attributes['link']?.toString();
      final mark = <String, Object?>{
        'start': start,
        'end': textOffset,
        'bold': attributes['bold'] == true,
        'italic': attributes['italic'] == true,
        'strikethrough': attributes['strike'] == true,
        'highlight': attributes['background'] != null,
        'inline_code': attributes['code'] == true,
        'underline': attributes['underline'] == true,
        if (attributes['script'] == 'super' || attributes['script'] == 'sub')
          'script': attributes['script'],
        if (link != null && link.isNotEmpty) 'link': link,
      };
      if (mark['bold'] == true ||
          mark['italic'] == true ||
          mark['strikethrough'] == true ||
          mark['highlight'] == true ||
          mark['inline_code'] == true ||
          mark['underline'] == true ||
          mark['script'] != null ||
          mark['link'] != null) {
        if (marks.isNotEmpty && _sameMarkFlags(marks.last, mark) &&
            marks.last['end'] == start) {
          marks.last['end'] = textOffset;
        } else {
          marks.add(mark);
        }
      }
    }

    void finishLine(Map<String, dynamic> lineAttributes) {
      if (pendingInlineEmbeds.isNotEmpty) {
        activeRawCodeGroup = null;
        activeEffectiveCodeGroup = null;
        activeCodePart = null;
        final lineText = text.toString();
        final metadata = decodeLineMetadata(lineAttributes['token']);
        _appendInlineImageParagraph(
          lineText: lineText,
          lineAttributes: lineAttributes,
          metadata: metadata,
          fallbackPageId: fallbackPageId,
          previousBlocks: previousBlocks,
          result: result,
          usedIds: usedIds,
          documentBlockIds: documentBlockIds,
          updatedAt: now,
          marks: marks,
          inlineEmbeds: pendingInlineEmbeds,
        );
        lineMetadata.add(metadata);
      } else if (pendingEmbed != null) {
        activeRawCodeGroup = null;
        activeEffectiveCodeGroup = null;
        activeCodePart = null;
        _appendBlock(
          pendingEmbed!,
          fallbackPageId: fallbackPageId,
          previousBlocks: previousBlocks,
          result: result,
          usedIds: usedIds,
          documentBlockIds: documentBlockIds,
          updatedAt: now,
        );
        lineMetadata.add(const {});
        pendingEmbed = null;
      } else {
        final lineText = text.toString();
        final metadata = decodeLineMetadata(lineAttributes['token']);
        final rawMetadataData = metadata['data'];
        if (rawMetadataData is Map && rawMetadataData.containsKey('inline_embeds')) {
          final cleanData = _copyJsonMap(rawMetadataData)..remove('inline_embeds');
          metadata['data'] = cleanData;
        }
        final rawCodeGroup = metadata['_code_group']?.toString();
        if (rawCodeGroup != null && rawCodeGroup.isNotEmpty) {
          final part = _asInt(metadata['_code_part']);
          final startsNewGroup = activeRawCodeGroup != rawCodeGroup ||
              (part != null && activeCodePart != null && part <= activeCodePart!);
          if (startsNewGroup) {
            var effectiveGroup = rawCodeGroup;
            if (seenCodeGroups.contains(rawCodeGroup)) {
              // `result` contains one temporary block per code line, while
              // `previousBlocks` contains one block per complete code group.
              // Use the logical block index here; using result.length skips
              // past multiline code blocks and causes their IDs to churn on
              // every subsequent snapshot.
              final previousIndex = _logicalBlockCount(result, lineMetadata);
              final previous = _fallbackBlock(previousBlocks, previousIndex);
              effectiveGroup = previous != null &&
                      previous.type == 'code' &&
                      !usedIds.contains(previous.id) &&
                      !documentBlockIds.contains(previous.id)
                  ? previous.id
                  : NoteIdGenerator.create('code');
            }
            seenCodeGroups.add(rawCodeGroup);
            activeRawCodeGroup = rawCodeGroup;
            activeEffectiveCodeGroup = effectiveGroup;
          }
          activeCodePart = part;
          metadata['_code_group'] = activeEffectiveCodeGroup ?? rawCodeGroup;
          metadata['id'] = activeEffectiveCodeGroup ?? metadata['id'];
        } else {
          activeRawCodeGroup = null;
          activeEffectiveCodeGroup = null;
          activeCodePart = null;
        }
        final fallback = _fallbackBlock(previousBlocks, result.length);
        final block = _blockFromLine(
          lineText,
          lineAttributes,
          metadata,
          fallback,
          fallbackPageId,
          result.length,
          now,
          marks,
        );
        _appendBlock(
          block,
          fallbackPageId: fallbackPageId,
          previousBlocks: previousBlocks,
          result: result,
          usedIds: usedIds,
          documentBlockIds: documentBlockIds,
          updatedAt: now,
          preserveDuplicateId: metadata['_code_group'] != null,
        );
        lineMetadata.add(metadata);
      }
      text.clear();
      marks.clear();
      pendingInlineEmbeds.clear();
      textOffset = 0;
    }

    for (final rawOperation in operations) {
      if (rawOperation is! Map) continue;
      final insert = rawOperation['insert'];
      final rawAttributes = rawOperation['attributes'];
      final attributes = rawAttributes is Map
          ? rawAttributes.map((key, value) => MapEntry(key.toString(), value))
          : <String, dynamic>{};

      if (insert is String) {
        var segmentStart = 0;
        for (var index = 0; index < insert.length; index++) {
          if (insert.codeUnitAt(index) != 10) continue;
          appendText(insert.substring(segmentStart, index), attributes);
          finishLine(attributes);
          segmentStart = index + 1;
        }
        appendText(insert.substring(segmentStart), attributes);
      } else if (insert is Map) {
        final custom = NoteQuillDocumentCodec.normalizeCustom(insert);
        if (custom != null) {
          final type = custom['type']?.toString() ?? '';
          final data = custom['data']?.toString() ?? '';
          final decoded = decodeEmbedPayload(type, data);
          final isMediaEmbed =
              (type == imageEmbedType && decoded?.type == 'image') ||
              (type == fileEmbedType && decoded?.type == 'file');
          final forceInline = decoded?.data['_observant_inline_embed'] == true;
          if (isMediaEmbed &&
              (forceInline || text.isNotEmpty || pendingInlineEmbeds.isNotEmpty)) {
            // Media embeds may share a paragraph with text. A U+FFFC marker in
            // the NoteBlock text preserves their exact character offset while
            // the complete media NoteBlock stays in inline_embeds.
            final inlineData = _copyJsonMap(decoded!.data)
              ..['_observant_inline_embed'] = true;
            final inlineMedia = decoded.copyWith(data: inlineData);
            final mediaOffset = textOffset;
            text.write('\uFFFC');
            textOffset++;
            pendingInlineEmbeds.add({
              'id': inlineMedia.id,
              'offset': mediaOffset,
              'embed_type': type,
              'payload': encodeEmbedPayload(inlineMedia),
              'attachment_id': inlineMedia.data['attachment_id']?.toString() ?? '',
            });
          } else {
            // Flush preceding text/inline images before accepting an independent
            // block embed. This keeps block boundaries stable and lossless.
            if (pendingEmbed != null || text.isNotEmpty || pendingInlineEmbeds.isNotEmpty) {
              finishLine(const {});
            }
            pendingEmbed = decoded;
          }
        } else {
          // Preserve an unfamiliar embed as a safe placeholder block instead
          // of silently dropping it during a round trip.
          if (pendingEmbed != null || text.isNotEmpty || pendingInlineEmbeds.isNotEmpty) {
            finishLine(const {});
          }
          final fallback = _fallbackBlock(previousBlocks, result.length);
          pendingEmbed = NoteBlock(
            id: fallback?.id ?? NoteIdGenerator.create('block'),
            pageId: fallback?.pageId ?? fallbackPageId,
            type: fallback?.type ?? 'paragraph',
            data: fallback?.data ?? const {'text': '[عنصر غير مدعوم]'},
            orderIndex: result.length,
            createdAt: fallback?.createdAt ?? now,
            updatedAt: now,
          );
        }
      }
    }

    // Quill documents normally end with a newline. Be defensive with older or
    // partially-created JSON documents that omit it.
    if (pendingEmbed != null || text.isNotEmpty) {
      finishLine(const {});
    }

    if (result.length == 1 &&
        result.single.data['_observant_synthetic'] == true &&
        (result.single.data['text']?.toString() ?? '').isEmpty) {
      return const [];
    }

    final merged = <NoteBlock>[];
    for (var index = 0; index < result.length;) {
      final groupId = index < lineMetadata.length
          ? lineMetadata[index]['_code_group']?.toString()
          : null;
      if (groupId == null || result[index].type != 'code') {
        merged.add(result[index]);
        index++;
        continue;
      }
      final group = <NoteBlock>[];
      while (index < result.length &&
          index < lineMetadata.length &&
          lineMetadata[index]['_code_group']?.toString() == groupId &&
          result[index].type == 'code') {
        group.add(result[index]);
        index++;
      }
      final joinedText = group.map((item) => item.data['text']?.toString() ?? '').join('\n');
      final combinedInlineEmbeds = <Map<String, dynamic>>[];
      var baseOffset = 0;
      for (var partIndex = 0; partIndex < group.length; partIndex++) {
        final part = group[partIndex];
        for (final raw in _inlineEmbedEntries(part.data['inline_embeds'])) {
          final entry = Map<String, dynamic>.from(raw);
          final partOffset = _asInt(entry['offset']);
          if (partOffset != null) entry['offset'] = baseOffset + partOffset;
          combinedInlineEmbeds.add(entry);
        }
        baseOffset += (part.data['text']?.toString() ?? '').length;
        if (partIndex < group.length - 1) baseOffset++;
      }
      final data = _copyJsonMap(group.first.data)..['text'] = joinedText;
      if (combinedInlineEmbeds.isNotEmpty) {
        data['inline_embeds'] = combinedInlineEmbeds;
      } else {
        data.remove('inline_embeds');
      }
      merged.add(group.first.copyWith(data: data));
    }

    final persisted = <NoteBlock>[];
    for (var index = 0; index < merged.length; index++) {
      final block = merged[index];
      final isSyntheticEmptyParagraph =
          block.type == 'paragraph' &&
          block.data['_observant_synthetic'] == true &&
          (block.data['text']?.toString() ?? '').isEmpty &&
          _inlineEmbedEntries(block.data['inline_embeds']).isEmpty;
      // The leading synthetic line is the editor's initial empty paragraph.
      // Preserve it when real content is added after it; only discard synthetic
      // empty paragraphs created after existing blocks/embeds.
      if (index > 0 && isSyntheticEmptyParagraph) continue;
      persisted.add(block);
    }

    return [
      for (var index = 0; index < persisted.length; index++)
        persisted[index].copyWith(
          data: _withoutSyntheticMarker(persisted[index].data),
          orderIndex: index,
          updatedAt: now,
        ),
    ];
  }

  static void _appendInlineImageParagraph({
    required String lineText,
    required Map<String, dynamic> lineAttributes,
    required Map<String, dynamic> metadata,
    required String fallbackPageId,
    required List<NoteBlock> previousBlocks,
    required List<NoteBlock> result,
    required Set<String> usedIds,
    required Set<String> documentBlockIds,
    required DateTime updatedAt,
    required List<Map<String, Object?>> marks,
    required List<Map<String, dynamic>> inlineEmbeds,
  }) {
    final fallback = _fallbackBlock(previousBlocks, result.length);
    final parsed = _blockFromLine(
      lineText,
      lineAttributes,
      metadata,
      fallback,
      fallbackPageId,
      result.length,
      updatedAt,
      marks,
    );
    final inlineMediaIds = inlineEmbeds
        .map((entry) => entry['id']?.toString() ?? '')
        .where((id) => id.isNotEmpty)
        .toSet();
    final parentIdCollidesWithMedia = inlineMediaIds.contains(parsed.id);
    final reusableParent = fallback != null &&
        !const {'image', 'file'}.contains(fallback.type) &&
        !inlineMediaIds.contains(fallback.id) &&
        !usedIds.contains(fallback.id);
    final parentId = parentIdCollidesWithMedia
        ? (reusableParent ? fallback.id : NoteIdGenerator.create('block'))
        : parsed.id;
    final data = _copyJsonMap(parsed.data)
      ..remove('inline_embeds')
      ..['inline_embeds'] = inlineEmbeds
          .map((entry) => Map<String, dynamic>.from(entry))
          .toList(growable: false);
    // A legacy media embed carries its own local_path on the line metadata.
    // Once promoted into an inline child, the parent paragraph must not keep
    // a duplicate media path; otherwise deleting the child would leave an
    // orphaned path that looks like a still-live attachment.
    if (parentIdCollidesWithMedia ||
        const {'image', 'file'}.contains(metadata['type']?.toString())) {
      for (final key in const [
        'local_path',
        'remote_path',
        'file_name',
        'mime_type',
        'size_bytes',
        'attachment_id',
        'canvas_width',
        'canvas_height',
        'image_aspect_ratio',
        'canvas_rotation',
        'canvas_offset_x',
        'canvas_offset_y',
      ]) {
        data.remove(key);
      }
    }
    // NoteBlock.copyWith intentionally keeps its ID immutable. When resolving
    // a collision between a paragraph ID and an inline media ID, construct a
    // new block so the paragraph can receive the selected parentId safely.
    _appendBlock(
      NoteBlock(
        id: parentId,
        pageId: parsed.pageId,
        type: parsed.type,
        data: data,
        orderIndex: parsed.orderIndex,
        createdAt: parsed.createdAt,
        updatedAt: parsed.updatedAt,
      ),
      fallbackPageId: fallbackPageId,
      previousBlocks: previousBlocks,
      result: result,
      usedIds: usedIds,
      documentBlockIds: documentBlockIds,
      updatedAt: updatedAt,
    );
  }

  /// Encodes the exact NoteBlock payload used by a custom block embed.
  static String encodeEmbedPayload(NoteBlock block) {
    final data = _copyJsonMap(block.data);
    if (block.type == 'image' || block.type == 'file') {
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
    return jsonEncode({
      'version': metadataVersion,
      'id': block.id,
      'page_id': block.pageId,
      'block_type': block.type,
      'data': data,
      'order_index': block.orderIndex,
      'created_at': block.createdAt.toIso8601String(),
      'updated_at': block.updatedAt.toIso8601String(),
    });
  }

  static NoteBlock? decodeEmbedPayload(String embedType, String rawPayload) {
    try {
      final decoded = jsonDecode(rawPayload);
      if (decoded is! Map) return null;
      final map = decoded.map((key, value) => MapEntry(key.toString(), value));
      final type = map['block_type']?.toString() ?? _blockTypeForEmbed(embedType);
      final dataValue = map['data'];
      final data = dataValue is Map
          ? _copyJsonMap(dataValue)
          : <String, dynamic>{};
      return NoteBlock(
        id: map['id']?.toString() ?? '',
        pageId: map['page_id']?.toString() ?? '',
        type: type,
        data: data,
        orderIndex: _asInt(map['order_index']) ?? 0,
        createdAt: DateTime.tryParse(map['created_at']?.toString() ?? '') ??
            DateTime.fromMillisecondsSinceEpoch(0),
        updatedAt: DateTime.tryParse(map['updated_at']?.toString() ?? '') ??
            DateTime.fromMillisecondsSinceEpoch(0),
      );
    } on FormatException {
      return null;
    }
  }

  static String embedTypeForBlock(String type) => _embedTypeFor(type);

  static String encodeUpdatedEmbedPayload(NoteBlock block) =>
      encodeEmbedPayload(block);

  static Map<String, dynamic> _lineAttributes(
    NoteBlock block, {
    String? lineText,
    Map<String, dynamic> extraMetadata = const {},
  }) {
    final attributes = <String, dynamic>{
      'token': encodeLineMetadata(block, extra: extraMetadata),
    };
    switch (block.type) {
      case 'heading':
        attributes['header'] = (_asInt(block.data['level']) ?? 1).clamp(1, 6).toInt();
        break;
      case 'bullet':
        attributes['list'] = 'bullet';
        break;
      case 'numbered':
        attributes['list'] = 'ordered';
        break;
      case 'checklist':
        attributes['list'] = _asBool(block.data['checked']) ? 'checked' : 'unchecked';
        break;
      case 'quote':
        attributes['blockquote'] = true;
        break;
      case 'code':
        attributes['code-block'] = true;
        break;
    }
    final indent = _asInt(block.data['indent']);
    if (indent != null && indent > 0) attributes['indent'] = indent;
    // The app language must never determine a note paragraph's writing
    // direction. Resolve each line from its own first strong character.
    // Programming source stays LTR, while CSV/TSV rows follow the content so
    // Arabic spreadsheet exports remain readable in an Arabic note.
    final text = lineText ?? block.data['text']?.toString() ?? '';
    final codeLanguage = block.data['code_language']?.toString().toLowerCase();
    final tabularCode = codeLanguage == 'csv' || codeLanguage == 'tsv';
    final fallbackDirection = block.data['text_direction']?.toString() == 'rtl'
        ? TextDirection.rtl
        : TextDirection.ltr;
    final direction = block.type == 'code' && !tabularCode
        ? 'ltr'
        : (resolveNoteTextDirection(
                    text,
                    fallback: fallbackDirection,
                  ) ==
                  TextDirection.rtl
              ? 'rtl'
              : 'ltr');
    attributes['direction'] = direction;
    return attributes;
  }

  static String encodeLineMetadata(
    NoteBlock block, {
    Map<String, dynamic> extra = const {},
  }) {
    final payload = <String, dynamic>{
      'v': metadataVersion,
      'id': block.id,
      'page_id': block.pageId,
      'type': block.type,
      'data': _copyJsonMap(block.data),
      'order_index': block.orderIndex,
      'created_at': block.createdAt.toIso8601String(),
      'updated_at': block.updatedAt.toIso8601String(),
      if (block.data['_observant_synthetic'] == true) '_synthetic': true,
      ...extra,
    };
    return '$metadataPrefix${base64Url.encode(utf8.encode(jsonEncode(payload)))}';
  }

  static Map<String, dynamic> decodeLineMetadata(Object? raw) {
    final value = raw?.toString() ?? '';
    if (!value.startsWith(metadataPrefix)) return const {};
    try {
      final json = utf8.decode(base64Url.decode(value.substring(metadataPrefix.length)));
      final decoded = jsonDecode(json);
      if (decoded is Map) {
        return decoded.map((key, value) => MapEntry(key.toString(), value));
      }
    } on FormatException {
      return const {};
    }
    return const {};
  }

  static NoteBlock _blockFromLine(
    String text,
    Map<String, dynamic> attributes,
    Map<String, dynamic> metadata,
    NoteBlock? fallback,
    String fallbackPageId,
    int order,
    DateTime updatedAt,
    List<Map<String, Object?>> marks,
  ) {
    final rawData = metadata['data'];
    final data = rawData is Map
        ? _copyJsonMap(rawData)
        : (fallback == null ? <String, dynamic>{} : _copyJsonMap(fallback.data));
    final originalType = metadata['type']?.toString() ?? fallback?.type ?? 'paragraph';
    var type = _typeFromAttributes(attributes, originalType);
    // An image/file that has become a text line is no longer a standalone
    // media block. This happens when a user types beside an older block-style
    // attachment and later removes that attachment. Keep the text as a normal
    // paragraph instead of serializing it back as a media NoteBlock.
    final wasMediaLine = const {'image', 'file'}.contains(type);
    if (wasMediaLine) type = 'paragraph';
    if (attributes['list'] == null &&
        attributes['header'] == null &&
        attributes['blockquote'] != true &&
        attributes['code-block'] != true &&
        const {'heading', 'bullet', 'numbered', 'checklist', 'quote', 'code'}.contains(type)) {
      type = 'paragraph';
    }
    data['text'] = text;
    if (wasMediaLine) {
      for (final key in const [
        'local_path',
        'remote_path',
        'file_name',
        'mime_type',
        'size_bytes',
        'attachment_id',
        'canvas_width',
        'canvas_height',
        'image_aspect_ratio',
        'canvas_rotation',
        'canvas_offset_x',
        'canvas_offset_y',
      ]) {
        data.remove(key);
      }
    }
    final isCompletedTask = type == 'checklist' &&
        attributes['list'] == 'checked';
    final persistedMarks = isCompletedTask &&
            data.containsKey(checklistStrikeBackupKey)
        ? _withoutSyntheticChecklistStrike(marks)
        : marks;
    if (persistedMarks.isEmpty) {
      data.remove('marks');
    } else {
      data['marks'] = persistedMarks
          .map((mark) => Map<String, Object?>.from(mark))
          .toList();
    }
    if (type == 'heading') {
      data['level'] = _asInt(attributes['header']) ?? _asInt(data['level']) ?? 1;
    }
    if (type == 'checklist') data['checked'] = attributes['list'] == 'checked';
    if (attributes['direction'] is String) {
      data['text_direction'] = attributes['direction'];
    }
    final indent = _asInt(attributes['indent']);
    if (indent != null && indent > 0) {
      data['indent'] = indent;
    } else {
      data.remove('indent');
    }

    final pageId = metadata['page_id']?.toString();
    return NoteBlock(
      id: metadata['id']?.toString() ?? fallback?.id ?? '',
      pageId: pageId == null || pageId.isEmpty ? fallbackPageId : pageId,
      type: type,
      data: data,
      orderIndex: _asInt(metadata['order_index']) ?? fallback?.orderIndex ?? order,
      createdAt: DateTime.tryParse(metadata['created_at']?.toString() ?? '') ??
          fallback?.createdAt ?? updatedAt,
      updatedAt: updatedAt,
    );
  }

  static String _typeFromAttributes(Map<String, dynamic> attributes, String fallback) {
    if (attributes['header'] is num) return 'heading';
    switch (attributes['list']) {
      case 'bullet':
        return 'bullet';
      case 'ordered':
        return 'numbered';
      case 'checked':
      case 'unchecked':
        return 'checklist';
    }
    if (attributes['blockquote'] == true) return 'quote';
    if (attributes['code-block'] == true) return 'code';
    return fallback;
  }

  static void _appendBlock(
    NoteBlock block, {
    required String fallbackPageId,
    required List<NoteBlock> previousBlocks,
    required List<NoteBlock> result,
    required Set<String> usedIds,
    required Set<String> documentBlockIds,
    required DateTime updatedAt,
    bool preserveDuplicateId = false,
  }) {
    final index = result.length;
    final previous = _fallbackBlock(previousBlocks, index);
    var id = block.id;
    if (id.isEmpty) {
      // A line without its metadata is most likely a newly-created line after
      // a normal text edit. Reuse the previous block at the same position only
      // when its ID has not already been consumed and the type still matches.
      if (previous != null &&
          !usedIds.contains(previous.id) &&
          !documentBlockIds.contains(previous.id) &&
          previous.type == block.type) {
        id = previous.id;
      } else {
        id = NoteIdGenerator.create('block');
      }
    } else if (usedIds.contains(id) && !preserveDuplicateId) {
      // A pasted embed can carry the source block's token more than once.
      // Reuse the previous snapshot's ID at this position when it is still
      // unused and has the same type, so repeated snapshots do not churn IDs.
      if (previous != null &&
          !usedIds.contains(previous.id) &&
          !documentBlockIds.contains(previous.id) &&
          previous.type == block.type) {
        id = previous.id;
      } else {
        id = NoteIdGenerator.create('block');
      }
    }
    usedIds.add(id);
    result.add(
      NoteBlock(
        id: id,
        pageId: block.pageId.isEmpty ? fallbackPageId : block.pageId,
        type: block.type,
        data: _copyJsonMap(block.data),
        orderIndex: index,
        createdAt: block.createdAt,
        updatedAt: updatedAt,
      ),
    );
  }

  static Set<String> _collectDocumentBlockIds(List<dynamic> operations) {
    final ids = <String>{};
    for (final rawOperation in operations) {
      if (rawOperation is! Map) continue;
      final insert = rawOperation['insert'];
      if (insert is String && insert.contains('\n')) {
        final rawAttributes = rawOperation['attributes'];
        if (rawAttributes is Map) {
          final attributes = rawAttributes.map(
            (key, value) => MapEntry(key.toString(), value),
          );
          final metadata = decodeLineMetadata(attributes['token']);
          final id = metadata['id']?.toString() ?? '';
          if (id.isNotEmpty) ids.add(id);
        }
      } else if (insert is Map) {
        final custom = NoteQuillDocumentCodec.normalizeCustom(insert);
        if (custom != null) {
          final block = decodeEmbedPayload(
            custom['type']?.toString() ?? '',
            custom['data']?.toString() ?? '',
          );
          if (block != null && block.id.isNotEmpty) ids.add(block.id);
        }
      }
    }
    return ids;
  }

  static NoteBlock? _fallbackBlock(List<NoteBlock> blocks, int index) =>
      index >= 0 && index < blocks.length ? blocks[index] : null;

  /// Counts persisted blocks represented by the temporary line-level result.
  /// Multiline code blocks are still split in the temporary result until the
  /// final merge, so each contiguous code group contributes one logical block.
  static int _logicalBlockCount(
    List<NoteBlock> blocks,
    List<Map<String, dynamic>> lineMetadata,
  ) {
    var count = 0;
    String? previousCodeGroup;
    for (var index = 0; index < blocks.length; index++) {
      final groupId = index < lineMetadata.length
          ? lineMetadata[index]['_code_group']?.toString()
          : null;
      if (blocks[index].type == 'code' &&
          groupId != null &&
          groupId.isNotEmpty) {
        if (groupId != previousCodeGroup) count++;
        previousCodeGroup = groupId;
      } else {
        count++;
        previousCodeGroup = null;
      }
    }
    return count;
  }

  static bool _isEmbedBlock(String type) => !const {
        'paragraph',
        'heading',
        'bullet',
        'numbered',
        'checklist',
        'quote',
        'code',
        // Footnote definitions are ordinary Quill text paragraphs. Their
        // Markdown label is exposed by NoteLivePreviewSyntax when focused.
        'footnote_definition',
      }.contains(type);

  static String _embedTypeFor(String type) => switch (type) {
        'table' => tableEmbedType,
        'toggle' => toggleEmbedType,
        'divider' => dividerEmbedType,
        'image' => imageEmbedType,
        'file' => fileEmbedType,
        'link' => linkEmbedType,
        'page_link' => pageLinkEmbedType,
        'note_embed' => noteEmbedType,
        'callout' => calloutEmbedType,
        'math' => mathEmbedType,
        'diagram' => diagramEmbedType,
        'chart' => chartEmbedType,
        'properties' => propertiesEmbedType,
        'tags' => tagsEmbedType,
        _ => 'observant_unknown',
      };

  static String _blockTypeForEmbed(String type) => switch (type) {
        tableEmbedType => 'table',
        toggleEmbedType => 'toggle',
        dividerEmbedType => 'divider',
        imageEmbedType => 'image',
        fileEmbedType => 'file',
        linkEmbedType => 'link',
        pageLinkEmbedType => 'page_link',
        noteEmbedType => 'note_embed',
        calloutEmbedType => 'callout',
        mathEmbedType => 'math',
        diagramEmbedType => 'diagram',
        chartEmbedType => 'chart',
        propertiesEmbedType => 'properties',
        tagsEmbedType => 'tags',
        _ => 'paragraph',
      };

  static NoteBlock _withChecklistStrikeBackup(NoteBlock block, String text) {
    if (block.type != 'checklist' ||
        !_asBool(block.data['checked']) ||
        block.data.containsKey(checklistStrikeBackupKey)) {
      return block;
    }

    final ranges = <Map<String, int>>[];
    final rawMarks = block.data['marks'];
    if (rawMarks is List) {
      for (final raw in rawMarks) {
        if (raw is! Map || raw['strikethrough'] != true) continue;
        final start = _asInt(raw['start']);
        final end = _asInt(raw['end']);
        if (start == null || end == null) continue;
        final safeStart = start.clamp(0, text.length).toInt();
        final safeEnd = end.clamp(0, text.length).toInt();
        if (safeEnd > safeStart) ranges.add({'start': safeStart, 'end': safeEnd});
      }
    }
    final data = _copyJsonMap(block.data)
      ..[checklistStrikeBackupKey] = ranges;
    return block.copyWith(data: data);
  }

  static List<Map<String, Object?>> _withoutSyntheticChecklistStrike(
    List<Map<String, Object?>> marks,
  ) {
    final result = <Map<String, Object?>>[];
    for (final source in marks) {
      final mark = Map<String, Object?>.from(source)
        ..['strikethrough'] = false;
      final hasFormatting = mark['bold'] == true ||
          mark['italic'] == true ||
          mark['highlight'] == true ||
          mark['inline_code'] == true ||
          mark['underline'] == true ||
          mark['script'] != null ||
          mark['link'] != null;
      if (hasFormatting) result.add(mark);
    }
    return result;
  }

  static void _appendTextWithMarks(
    Delta delta,
    String text,
    Object? rawMarks, {
    bool strikeEntireText = false,
  }) {
    final marks = <_Mark>[];
    if (rawMarks is List) {
      for (final raw in rawMarks) {
        if (raw is! Map) continue;
        final start = _asInt(raw['start']);
        final end = _asInt(raw['end']);
        if (start == null || end == null) continue;
        final safeStart = start.clamp(0, text.length).toInt();
        final safeEnd = end.clamp(0, text.length).toInt();
        if (safeStart >= safeEnd) continue;
        final mark = _Mark(
          start: safeStart,
          end: safeEnd,
          bold: _asBool(raw['bold']),
          italic: _asBool(raw['italic']),
          strike: _asBool(raw['strikethrough']),
          highlight: _asBool(raw['highlight']),
          inlineCode: _asBool(raw['inline_code']),
          underline: _asBool(raw['underline']),
          script: const {'super', 'sub'}.contains(raw['script']?.toString())
              ? raw['script']?.toString()
              : null,
          link: raw['link']?.toString(),
        );
        if (mark.hasFormatting) marks.add(mark);
      }
    }

    if (text.isEmpty) return;
    if (marks.isEmpty) {
      delta.insert(text, strikeEntireText ? {'strike': true} : null);
      return;
    }

    final boundaries = <int>{0, text.length};
    for (final mark in marks) {
      boundaries
        ..add(mark.start)
        ..add(mark.end);
    }
    final sorted = boundaries.toList()..sort();
    for (var index = 0; index < sorted.length - 1; index++) {
      final start = sorted[index];
      final end = sorted[index + 1];
      if (start >= end) continue;
      final attributes = <String, dynamic>{};
      if (strikeEntireText) attributes['strike'] = true;
      for (final mark in marks) {
        if (mark.start <= start && mark.end >= end) {
          if (mark.bold) attributes['bold'] = true;
          if (mark.italic) attributes['italic'] = true;
          if (mark.strike) attributes['strike'] = true;
          if (mark.highlight) attributes['background'] = '#FFF2A8';
          if (mark.inlineCode) attributes['code'] = true;
          if (mark.underline) attributes['underline'] = true;
          if (mark.script != null) attributes['script'] = mark.script;
          if (mark.link != null && mark.link!.isNotEmpty) {
            attributes['link'] = mark.link;
          }
        }
      }
      delta.insert(
        text.substring(start, end),
        attributes.isEmpty ? null : attributes,
      );
    }
  }

  static List<Map<String, dynamic>> _inlineEmbedEntries(Object? raw) {
    if (raw is! List) return const <Map<String, dynamic>>[];
    return raw
        .whereType<Map>()
        .map((entry) => entry.map((key, value) => MapEntry(key.toString(), value)))
        .toList(growable: false);
  }

  static void _appendTextWithInlineEmbeds(
    Delta delta,
    String text,
    Object? rawMarks,
    List<Map<String, dynamic>> rawEmbeds, {
    bool strikeEntireText = false,
  }) {
    final embeds = rawEmbeds
        .map((entry) => Map<String, dynamic>.from(entry))
        .where((entry) =>
            const {imageEmbedType, fileEmbedType}.contains(entry['embed_type']?.toString()) &&
            entry['payload'] is String)
        .toList(growable: false)
      ..sort((left, right) =>
          (_asInt(left['offset']) ?? -1).compareTo(_asInt(right['offset']) ?? -1));

    var cursor = 0;
    void appendSegment(int start, int end) {
      if (end <= start) return;
      final clippedMarks = <Map<String, Object?>>[];
      if (rawMarks is List) {
        for (final raw in rawMarks) {
          if (raw is! Map) continue;
          final markStart = _asInt(raw['start']);
          final markEnd = _asInt(raw['end']);
          if (markStart == null || markEnd == null) continue;
          final safeStart = markStart.clamp(start, end).toInt();
          final safeEnd = markEnd.clamp(start, end).toInt();
          if (safeEnd <= safeStart) continue;
          clippedMarks.add({
            ...raw.map((key, value) => MapEntry(key.toString(), value)),
            'start': safeStart - start,
            'end': safeEnd - start,
          });
        }
      }
      _appendTextWithMarks(
        delta,
        text.substring(start, end),
        clippedMarks,
        strikeEntireText: strikeEntireText,
      );
    }

    for (final embed in embeds) {
      final offset = _asInt(embed['offset']);
      if (offset == null || offset < cursor || offset >= text.length ||
          text.codeUnitAt(offset) != 0xFFFC) {
        continue;
      }
      appendSegment(cursor, offset);
      final embedType = embed['embed_type']!.toString();
      final rawPayload = embed['payload']!.toString();
      final decodedEmbed = decodeEmbedPayload(embedType, rawPayload);
      final safePayload = decodedEmbed == null
          ? rawPayload
          : encodeEmbedPayload(decodedEmbed);
      delta.insert(customEmbedInsertJson(
        embedType: embedType,
        payload: safePayload,
      ));
      cursor = offset + 1;
    }
    appendSegment(cursor, text.length);
  }

  static Map<String, dynamic> _withoutSyntheticMarker(Map<String, dynamic> source) {
    final data = _copyJsonMap(source);
    data.remove('_observant_synthetic');
    return data;
  }

  static bool _sameMarkFlags(Map<String, Object?> left, Map<String, Object?> right) =>
      left['bold'] == right['bold'] &&
      left['italic'] == right['italic'] &&
      left['strikethrough'] == right['strikethrough'] &&
      left['highlight'] == right['highlight'] &&
      left['inline_code'] == right['inline_code'] &&
      left['underline'] == right['underline'] &&
      left['script'] == right['script'] &&
      left['link'] == right['link'];

  static bool _asBool(Object? value) => value == true || value == 1;

  static int? _asInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return value == null ? null : int.tryParse(value.toString());
  }

  static Map<String, dynamic> _copyJsonMap(Object? value) {
    if (value is! Map) return <String, dynamic>{};
    return (jsonDecode(jsonEncode(value)) as Map).map(
      (key, item) => MapEntry(key.toString(), item),
    );
  }
}

class _Mark {
  const _Mark({
    required this.start,
    required this.end,
    required this.bold,
    required this.italic,
    required this.strike,
    required this.highlight,
    required this.inlineCode,
    required this.underline,
    required this.script,
    required this.link,
  });

  final int start;
  final int end;
  final bool bold;
  final bool italic;
  final bool strike;
  final bool highlight;
  final bool inlineCode;
  final bool underline;
  final String? script;
  final String? link;

  bool get hasFormatting => bold ||
      italic ||
      strike ||
      highlight ||
      inlineCode ||
      underline ||
      script != null ||
      (link != null && link!.isNotEmpty);
}
