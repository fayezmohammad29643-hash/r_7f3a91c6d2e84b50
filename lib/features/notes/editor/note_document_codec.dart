import 'dart:convert';

import 'package:flutter_quill/flutter_quill.dart';

import '../models/note_attachment.dart';
import '../models/note_block.dart';
import '../models/note_document.dart';
import '../models/note_link.dart';
import '../models/note_page.dart';
import 'note_quill_document_codec.dart';

/// Versioned document boundary for persistence snapshots and editor adapters.
///
/// NotePage + NoteBlock + NoteAttachment + NoteLink remain the canonical
/// document. Quill Delta and Markdown are derived views; this codec is the
/// only intended entry point for converting the aggregate to/from an editor.
class NoteDocumentCodec {
  NoteDocumentCodec._();

  static const int snapshotVersion = 1;

  /// Creates a Quill document without mutating the canonical aggregate.
  static Document toQuillDocument(
    NoteDocument document, {
    bool ensureTrailingParagraph = false,
  }) {
    return NoteQuillDocumentCodec.toDocument(
      document.blocks,
      ensureTrailingParagraph: ensureTrailingParagraph,
    );
  }

  /// Applies a Quill editing result to the canonical aggregate.
  ///
  /// Page metadata, attachment records, and cross-feature links are retained;
  /// only the ordered content blocks are replaced from the Delta document.
  static NoteDocument fromQuillDocument(
    Document editorDocument, {
    required NoteDocument baseline,
    DateTime? updatedAt,
  }) {
    final now = updatedAt ?? DateTime.now();
    final blocks = NoteQuillDocumentCodec.toNoteBlocks(
      editorDocument,
      fallbackPageId: baseline.page.id,
      previousBlocks: baseline.blocks,
      updatedAt: now,
    );
    return baseline.copyWith(
      page: baseline.page.copyWith(updatedAt: now),
      blocks: blocks,
    );
  }

  /// Encodes the aggregate into a portable, versioned JSON snapshot.
  /// This is a serialization boundary, not a second persistent data store.
  static Map<String, Object?> toSnapshot(NoteDocument document) => {
        'schema_version': snapshotVersion,
        'page': document.page.toMap(),
        'blocks': document.blocks.map((block) => block.toMap()).toList(),
        'attachments':
            document.attachments.map((attachment) => attachment.toMap()).toList(),
        'links': document.links.map((link) => link.toMap()).toList(),
      };

  static String encodeSnapshot(NoteDocument document) =>
      jsonEncode(toSnapshot(document));

  /// Decodes a snapshot and rejects unknown versions rather than silently
  /// interpreting newer document data with an older schema.
  static NoteDocument fromSnapshot(Object? raw) {
    Object? decoded = raw;
    if (raw is String) decoded = jsonDecode(raw);
    if (decoded is! Map) {
      throw const FormatException('Note document snapshot must be a JSON object.');
    }

    final map = _stringKeyedMap(decoded);
    final version = _asInt(map['schema_version']);
    if (version != snapshotVersion) {
      throw FormatException(
        'Unsupported note document snapshot version: ${map['schema_version']}.',
      );
    }

    final rawPage = map['page'];
    if (rawPage is! Map) {
      throw const FormatException('Note document snapshot has no valid page.');
    }
    final rawBlocks = map['blocks'];
    final rawAttachments = map['attachments'];
    final rawLinks = map['links'];
    if (rawBlocks is! List ||
        rawAttachments is! List ||
        rawLinks is! List) {
      throw const FormatException(
        'Note document snapshot collections must be JSON arrays.',
      );
    }

    return NoteDocument(
      page: NotePage.fromMap(_stringKeyedMap(rawPage)),
      blocks: rawBlocks.map((value) {
        if (value is! Map) {
          throw const FormatException('Invalid note block in snapshot.');
        }
        return NoteBlock.fromMap(_stringKeyedMap(value));
      }),
      attachments: rawAttachments.map((value) {
        if (value is! Map) {
          throw const FormatException('Invalid note attachment in snapshot.');
        }
        return NoteAttachment.fromMap(_stringKeyedMap(value));
      }),
      links: rawLinks.map((value) {
        if (value is! Map) {
          throw const FormatException('Invalid note link in snapshot.');
        }
        return NoteLink.fromMap(_stringKeyedMap(value));
      }),
    );
  }

  static Map<String, Object?> _stringKeyedMap(Map value) {
    final result = <String, Object?>{};
    value.forEach((key, entry) {
      result[key.toString()] = entry;
    });
    return result;
  }

  static int? _asInt(Object? value) {
    if (value is int) return value;
    if (value is num) {
      if (!value.isFinite || value != value.truncateToDouble()) return null;
      return value.toInt();
    }
    return value == null ? null : int.tryParse(value.toString());
  }
}
