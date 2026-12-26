/// Safe, renderer-facing attachment metadata. This value deliberately has
/// no filesystem path, URI, file handle, or native capability.
class NoteEditorAttachmentDescriptor {
  const NoteEditorAttachmentDescriptor._({
    required this.isAvailable,
    this.attachmentId,
    this.kind,
    this.fileName,
    this.mimeType,
    this.sizeBytes,
  });

  const NoteEditorAttachmentDescriptor.unavailable({String? attachmentId})
    : this._(isAvailable: false, attachmentId: attachmentId);

  factory NoteEditorAttachmentDescriptor.available({
    required String attachmentId,
    required String fileName,
    required String mimeType,
    required int? sizeBytes,
  }) {
    final safeName = _safeAttachmentName(fileName);
    final safeMime = _safeAttachmentMime(mimeType);
    if (!RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$').hasMatch(attachmentId) ||
        safeName == null ||
        safeMime == null ||
        (sizeBytes != null &&
            (sizeBytes < 0 || sizeBytes > 100 * 1024 * 1024))) {
      return NoteEditorAttachmentDescriptor.unavailable(
        attachmentId: attachmentId,
      );
    }
    return NoteEditorAttachmentDescriptor._(
      isAvailable: true,
      attachmentId: attachmentId,
      kind: safeMime.startsWith('image/') && safeMime != 'image/svg+xml'
          ? 'image'
          : 'file',
      fileName: safeName,
      mimeType: safeMime,
      sizeBytes: sizeBytes,
    );
  }

  final bool isAvailable;

  /// Kept only in Dart to bind the response to the exact pending request.
  final String? attachmentId;
  final String? kind;
  final String? fileName;
  final String? mimeType;
  final int? sizeBytes;

  Map<String, Object?> toBridgePayload({
    required String requestId,
    required int revision,
  }) => {
    'requestId': requestId,
    'revision': revision,
    'status': isAvailable ? 'available' : 'unavailable',
    if (isAvailable) ...{
      'kind': kind,
      'fileName': fileName,
      'mimeType': mimeType,
      if (sizeBytes != null) 'sizeBytes': sizeBytes,
    },
  };
}

String? _safeAttachmentName(String value) {
  final name = value.trim();
  if (name.isEmpty ||
      name.length > 255 ||
      name.contains('/') ||
      name.contains(String.fromCharCode(92)) ||
      RegExp(r'[\x00-\x1f\x7f]').hasMatch(name) ||
      name == '.' ||
      name == '..') {
    return null;
  }
  return name;
}

String? _safeAttachmentMime(String value) {
  final mime = value.trim().toLowerCase();
  if (mime.length > 127 ||
      !RegExp(
        r'^[a-z0-9][a-z0-9!#$&^_.+-]{0,62}/[a-z0-9][a-z0-9!#$&^_.+-]{0,62}$',
      ).hasMatch(mime)) {
    return null;
  }
  return mime;
}
