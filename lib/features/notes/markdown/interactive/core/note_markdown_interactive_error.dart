/// Stable, content-free failure categories for interactive Markdown edits.
enum NoteMarkdownInteractiveErrorCode {
  staleRevision,
  targetNotFound,
  ambiguousTarget,
  invalidRange,
  sourceMismatch,
  compositionActive,
  unsupported,
  transactionFailed,
}

/// A safe error value. It deliberately never stores source text or user input.
class NoteMarkdownInteractiveError implements Exception {
  const NoteMarkdownInteractiveError({
    required this.code,
    required this.message,
    this.expectedRevision,
    this.actualRevision,
  });

  final NoteMarkdownInteractiveErrorCode code;
  final String message;
  final int? expectedRevision;
  final int? actualRevision;

  @override
  String toString() => 'NoteMarkdownInteractiveError(${code.name}: $message)';
}
