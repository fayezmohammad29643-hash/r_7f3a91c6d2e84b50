import 'package:flutter/foundation.dart';

import '../../../data/notes_repository.dart';
import '../../note_markdown_ast.dart';

/// The normalized destination produced before any UI navigation is attempted.
enum NoteMarkdownLinkTargetKind {
  external,
  note,
  heading,
  blockAnchor,
  wikiNote,
  quranAyah,
  dhikr,
  scheduleTask,
  attachment,
  reserved,
  unsupported,
}

/// Resolution state is deliberately separate from the Markdown parser's
/// syntax status: a syntactically valid reference may point to a missing page.
enum NoteMarkdownLinkResolutionStatus {
  resolved,
  unresolved,
  ambiguous,
  invalid,
  inert,
}

@immutable
class NoteMarkdownLinkTarget {
  const NoteMarkdownLinkTarget({
    required this.kind,
    required this.status,
    this.uri,
    this.pageId,
    this.targetId,
    this.title,
    this.anchorId,
    this.reason,
  });

  final NoteMarkdownLinkTargetKind kind;
  final NoteMarkdownLinkResolutionStatus status;
  final Uri? uri;
  final String? pageId;
  final String? targetId;
  final String? title;
  final String? anchorId;
  final String? reason;

  bool get canNavigate =>
      status == NoteMarkdownLinkResolutionStatus.resolved;
}

/// Resolves parsed references into typed destinations. It never launches
/// URLs, pushes routes, mutates Markdown, or guesses an ambiguous note target.
class NoteMarkdownLinkResolver {
  const NoteMarkdownLinkResolver({
    required NotesRepository repository,
  }) : _repository = repository;

  final NotesRepository _repository;

  Future<NoteMarkdownLinkTarget> resolve(
    NoteMarkdownReference reference, {
    NoteMarkdownDocument? currentDocument,
    String? currentNoteId,
  }) async {
    switch (reference.type) {
      case NoteMarkdownReferenceType.externalLink:
        final uri = Uri.tryParse(reference.uri);
        if (uri == null || !isSafeExternalUri(uri)) {
          return _invalid('unsafe-external-uri');
        }
        return NoteMarkdownLinkTarget(
          kind: NoteMarkdownLinkTargetKind.external,
          status: NoteMarkdownLinkResolutionStatus.resolved,
          uri: uri,
        );

      case NoteMarkdownReferenceType.note:
      case NoteMarkdownReferenceType.noteEmbed:
        final page = await _repository.getPageById(reference.targetId);
        if (page == null || page.deletedAt != null || page.archivedAt != null) {
          return _unresolved(
            NoteMarkdownLinkTargetKind.note,
            'note-not-found',
            targetId: reference.targetId,
          );
        }
        final category = await _repository.getCategoryById(page.categoryId);
        if (category == null || category.isArchived) {
          return _unresolved(
            NoteMarkdownLinkTargetKind.note,
            'note-category-unavailable',
            targetId: reference.targetId,
          );
        }
        return NoteMarkdownLinkTarget(
          kind: NoteMarkdownLinkTargetKind.note,
          status: NoteMarkdownLinkResolutionStatus.resolved,
          pageId: page.id,
          title: page.title,
          anchorId: reference.anchorId.isEmpty ? null : reference.anchorId,
        );

      case NoteMarkdownReferenceType.anchor:
        final document = currentDocument;
        if (document == null) {
          return _unresolved(
            reference.anchorId.isEmpty
                ? NoteMarkdownLinkTargetKind.heading
                : NoteMarkdownLinkTargetKind.blockAnchor,
            'current-document-required',
            targetId: reference.targetId,
          );
        }
        if (reference.anchorId.isNotEmpty) {
          final exists = document.references.any(
            (item) =>
                item.type == NoteMarkdownReferenceType.anchor &&
                item.uri.isEmpty &&
                item.targetId == reference.targetId,
          );
          return exists
              ? NoteMarkdownLinkTarget(
                  kind: NoteMarkdownLinkTargetKind.blockAnchor,
                  status: NoteMarkdownLinkResolutionStatus.resolved,
                  pageId: currentNoteId,
                  anchorId: reference.targetId,
                )
              : _unresolved(
                  NoteMarkdownLinkTargetKind.blockAnchor,
                  'block-anchor-not-found',
                  targetId: reference.targetId,
                );
        }
        final heading = findHeadingBySlug(document, reference.targetId);
        return heading == null
            ? _unresolved(
                NoteMarkdownLinkTargetKind.heading,
                'heading-not-found',
                targetId: reference.targetId,
              )
            : NoteMarkdownLinkTarget(
                kind: NoteMarkdownLinkTargetKind.heading,
                status: NoteMarkdownLinkResolutionStatus.resolved,
                pageId: currentNoteId,
                anchorId: reference.targetId,
                title: heading,
              );

      case NoteMarkdownReferenceType.legacyWikiLink:
        final title = reference.targetId.trim();
        if (title.isEmpty) return _invalid('empty-wiki-link');
        final matches = await _repository.findPagesByExactTitle(title);
        if (matches.isEmpty) {
          return _unresolved(
            NoteMarkdownLinkTargetKind.wikiNote,
            'wiki-note-not-found',
            targetId: reference.targetId,
          );
        }
        if (matches.length > 1) {
          return NoteMarkdownLinkTarget(
            kind: NoteMarkdownLinkTargetKind.wikiNote,
            status: NoteMarkdownLinkResolutionStatus.ambiguous,
            targetId: reference.targetId,
            reason: 'wiki-note-title-is-ambiguous',
          );
        }
        final page = matches.single;
        return NoteMarkdownLinkTarget(
          kind: NoteMarkdownLinkTargetKind.wikiNote,
          status: NoteMarkdownLinkResolutionStatus.resolved,
          pageId: page.id,
          title: page.title,
        );

      case NoteMarkdownReferenceType.quranAyah:
        return _typedTarget(
          NoteMarkdownLinkTargetKind.quranAyah,
          reference,
        );
      case NoteMarkdownReferenceType.dhikr:
        return _typedTarget(NoteMarkdownLinkTargetKind.dhikr, reference);
      case NoteMarkdownReferenceType.scheduleTask:
        return _typedTarget(NoteMarkdownLinkTargetKind.scheduleTask, reference);
      case NoteMarkdownReferenceType.attachment:
        return _unresolved(
          NoteMarkdownLinkTargetKind.attachment,
          'attachment-resolution-owned-by-attachment-service',
          targetId: reference.targetId,
        );
      case NoteMarkdownReferenceType.project:
        return NoteMarkdownLinkTarget(
          kind: NoteMarkdownLinkTargetKind.reserved,
          status: NoteMarkdownLinkResolutionStatus.inert,
          targetId: reference.targetId,
          reason: 'project-navigation-not-implemented',
        );
      case NoteMarkdownReferenceType.tag:
        return NoteMarkdownLinkTarget(
          kind: NoteMarkdownLinkTargetKind.unsupported,
          status: NoteMarkdownLinkResolutionStatus.inert,
          targetId: reference.targetId,
          reason: 'tags-are-not-navigation-targets',
        );
      case NoteMarkdownReferenceType.invalid:
        return _invalid('invalid-markdown-reference', targetId: reference.targetId);
    }
  }

  /// External navigation is restricted to explicit, user-facing schemes.
  /// URI credentials are rejected to prevent deceptive authority strings.
  static bool isSafeExternalUri(Uri uri) {
    if (uri.userInfo.isNotEmpty) return false;
    switch (uri.scheme.toLowerCase()) {
      case 'http':
      case 'https':
        return uri.hasAuthority && uri.host.isNotEmpty;
      case 'mailto':
        return uri.path.isNotEmpty && !uri.hasAuthority;
      default:
        return false;
    }
  }

  /// GitHub-style heading slugging, preserving Unicode letters and numbers.
  /// Duplicate headings receive deterministic -1, -2 suffixes in document
  /// order. Explicit block anchors are resolved separately.
  static String headingSlug(String heading) => heading
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'[^\p{L}\p{M}\p{N}\s-]', unicode: true), '')
      .replaceAll(RegExp(r'[\s-]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');

  static String? findHeadingBySlug(
    NoteMarkdownDocument document,
    String requestedSlug,
  ) {
    final requested = requestedSlug.toLowerCase();
    final counts = <String, int>{};
    String? found;

    void visit(NoteMarkdownNode node) {
      if (node.type == NoteMarkdownNodeType.heading) {
        final base = headingSlug(_plainText(node));
        final occurrence = counts.update(
          base,
          (value) => value + 1,
          ifAbsent: () => 0,
        );
        final candidate = occurrence == 0 ? base : '$base-$occurrence';
        if (candidate == requested) found = _plainText(node);
      }
      for (final child in node.children) {
        visit(child);
      }
    }

    for (final block in document.blocks) {
      visit(block);
    }
    return found;
  }

  static String _plainText(NoteMarkdownNode node) {
    if (node.type == NoteMarkdownNodeType.text ||
        node.type == NoteMarkdownNodeType.inlineCode) {
      return node.text;
    }
    return node.children.map(_plainText).join();
  }

  NoteMarkdownLinkTarget _typedTarget(
    NoteMarkdownLinkTargetKind kind,
    NoteMarkdownReference reference,
  ) {
    if (reference.status == NoteMarkdownReferenceStatus.invalid ||
        reference.status == NoteMarkdownReferenceStatus.inert) {
      return NoteMarkdownLinkTarget(
        kind: kind,
        status: NoteMarkdownLinkResolutionStatus.inert,
        reason: 'reference-is-not-navigable',
      );
    }
    return NoteMarkdownLinkTarget(
      kind: kind,
      status: NoteMarkdownLinkResolutionStatus.resolved,
      title: reference.label,
      targetId: reference.targetId,
    );
  }

  NoteMarkdownLinkTarget _unresolved(
    NoteMarkdownLinkTargetKind kind,
    String reason, {
    String? targetId,
  }) => NoteMarkdownLinkTarget(
    kind: kind,
    status: NoteMarkdownLinkResolutionStatus.unresolved,
    targetId: targetId,
    reason: reason,
  );

  NoteMarkdownLinkTarget _invalid(String reason, {String? targetId}) =>
      NoteMarkdownLinkTarget(
        kind: NoteMarkdownLinkTargetKind.unsupported,
        status: NoteMarkdownLinkResolutionStatus.invalid,
        targetId: targetId,
        reason: reason,
      );
}
