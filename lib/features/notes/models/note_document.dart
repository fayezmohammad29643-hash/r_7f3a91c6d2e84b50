import 'dart:collection';

import 'note_attachment.dart';
import 'note_block.dart';
import 'note_link.dart';
import 'note_page.dart';

/// The in-memory aggregate view for one note.
///
/// The persisted page, ordered blocks, attachments, and links remain the
/// canonical data. Editor-specific representations (Quill Delta and Markdown)
/// are projections of this aggregate and must never become competing sources
/// of truth.
class NoteDocument {
  NoteDocument({
    required this.page,
    required Iterable<NoteBlock> blocks,
    Iterable<NoteAttachment> attachments = const [],
    Iterable<NoteLink> links = const [],
  })  : blocks = UnmodifiableListView(
          [...blocks]..sort((a, b) {
              final order = a.orderIndex.compareTo(b.orderIndex);
              return order != 0 ? order : a.createdAt.compareTo(b.createdAt);
            }),
        ),
        attachments = UnmodifiableListView(
          [...attachments]..sort((a, b) => a.createdAt.compareTo(b.createdAt)),
        ),
        links = UnmodifiableListView(
          [...links]..sort((a, b) => a.createdAt.compareTo(b.createdAt)),
        ) {
    if (page.id.trim().isEmpty) {
      throw ArgumentError.value(page.id, 'page.id', 'must not be empty');
    }
    for (final block in this.blocks) {
      if (block.pageId.isNotEmpty && block.pageId != page.id) {
        throw ArgumentError.value(
          block.pageId,
          'blocks.pageId',
          'must match the document page id (${page.id})',
        );
      }
    }
    for (final attachment in this.attachments) {
      if (attachment.pageId != page.id) {
        throw ArgumentError.value(
          attachment.pageId,
          'attachments.pageId',
          'must match the document page id (${page.id})',
        );
      }
    }
    for (final link in this.links) {
      if (link.pageId != page.id) {
        throw ArgumentError.value(
          link.pageId,
          'links.pageId',
          'must match the document page id (${page.id})',
        );
      }
    }
  }

  final NotePage page;
  final List<NoteBlock> blocks;
  final List<NoteAttachment> attachments;
  final List<NoteLink> links;

  String get id => page.id;

  NoteDocument copyWith({
    NotePage? page,
    Iterable<NoteBlock>? blocks,
    Iterable<NoteAttachment>? attachments,
    Iterable<NoteLink>? links,
  }) {
    return NoteDocument(
      page: page ?? this.page,
      blocks: blocks ?? this.blocks,
      attachments: attachments ?? this.attachments,
      links: links ?? this.links,
    );
  }
}
