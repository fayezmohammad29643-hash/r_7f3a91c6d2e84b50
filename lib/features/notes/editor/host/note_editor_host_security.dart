class NoteEditorHostSecurity {
  NoteEditorHostSecurity._();
  static const maxBridgeMessageBytes = 1024 * 1024,
      maxDocumentBytes = 2 * 1024 * 1024,
      maxChangesPerBatch = 256;

  /// Flutter asset loader uses https://flutter-asset on Android and file:// on iOS.
  static bool allowsNavigation(String value) {
    final uri = Uri.tryParse(value);
    if (uri == null) return false;
    if (uri.scheme == 'https' && uri.host == 'flutter-asset') return true;
    return uri.scheme == 'file' && uri.host.isEmpty && uri.path.startsWith('/');
  }

  static bool isAllowedMessageType(String? type) => const {
    'ready',
    'initialized',
    'change',
    'selection',
    'snapshot',
    'error',
    'heartbeat',
  }.contains(type);
}
