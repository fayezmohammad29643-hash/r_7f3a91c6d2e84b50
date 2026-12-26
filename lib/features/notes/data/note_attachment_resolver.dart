import '../models/note_attachment.dart';
import 'note_file_store.dart';
import 'notes_repository.dart';

enum NoteAttachmentResolutionStatus {
  resolved,
  invalidUri,
  missingMetadata,
  ownerMismatch,
  pageUnavailable,
  deleted,
  unsafePath,
  missingFile,
}

class NoteAttachmentResolution {
  const NoteAttachmentResolution({
    required this.status,
    this.attachment,
    this.filePath,
  });

  final NoteAttachmentResolutionStatus status;
  final NoteAttachment? attachment;

  /// A validated, existing path under notes/pages/{pageId}/. Never sourced
  /// from Markdown; it comes only from the authoritative SQLite attachment row.
  final String? filePath;

  bool get isResolved =>
      status == NoteAttachmentResolutionStatus.resolved &&
      attachment != null &&
      filePath != null;
}

/// Resolves canonical Markdown attachment URIs into page-owned managed files.
///
/// The resolver never opens or trusts a path from Markdown. The URI contributes
/// only a stable attachment ID; ownership, lifecycle, path safety and file
/// existence are checked against the attachment row and managed file store.
class NoteAttachmentResolver {
  NoteAttachmentResolver({
    required NotesRepository repository,
    required NoteFileStore fileStore,
  }) : _repository = repository,
       _fileStore = fileStore;

  final NotesRepository _repository;
  final NoteFileStore _fileStore;

  static String? attachmentIdFromUri(String rawUri) {
    final value = rawUri.trim();
    if (value.isEmpty) return null;
    final uri = Uri.tryParse(value);
    if (uri == null) return null;
    if (uri.scheme != 'observant-attachment' ||
        uri.authority.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.port != 0 ||
        uri.path.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment) {
      return null;
    }
    final id = uri.authority;
    if (!RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$').hasMatch(id)) {
      return null;
    }
    return id;
  }

  Future<NoteAttachmentResolution> resolve({
    required String pageId,
    required String uri,
  }) async {
    final id = attachmentIdFromUri(uri);
    if (id == null) {
      return const NoteAttachmentResolution(
        status: NoteAttachmentResolutionStatus.invalidUri,
      );
    }
    // Page state is authoritative: deleted/missing pages cannot grant access,
    // while archived pages remain readable through NotesRepository.getPageById.
    final normalizedPageId = pageId.trim();
    if (normalizedPageId.isEmpty ||
        await _repository.getPageById(normalizedPageId) == null) {
      return const NoteAttachmentResolution(
        status: NoteAttachmentResolutionStatus.pageUnavailable,
      );
    }

    final attachment = await _repository.getAttachmentById(id);
    if (attachment == null) {
      return const NoteAttachmentResolution(
        status: NoteAttachmentResolutionStatus.missingMetadata,
      );
    }
    if (attachment.pageId != normalizedPageId) {
      return NoteAttachmentResolution(
        status: NoteAttachmentResolutionStatus.ownerMismatch,
        attachment: attachment,
      );
    }
    if (attachment.deletedAt != null) {
      return NoteAttachmentResolution(
        status: NoteAttachmentResolutionStatus.deleted,
        attachment: attachment,
      );
    }
    if (!NoteFileStore.isManagedPathForPage(
      attachment.localPath,
      normalizedPageId,
    )) {
      return NoteAttachmentResolution(
        status: NoteAttachmentResolutionStatus.unsafePath,
        attachment: attachment,
      );
    }

    final path = await _fileStore.resolveExistingManagedFile(
      attachment.localPath,
      pageId: normalizedPageId,
    );
    if (path == null) {
      return NoteAttachmentResolution(
        status: NoteAttachmentResolutionStatus.missingFile,
        attachment: attachment,
      );
    }
    return NoteAttachmentResolution(
      status: NoteAttachmentResolutionStatus.resolved,
      attachment: attachment,
      filePath: path,
    );
  }
}
