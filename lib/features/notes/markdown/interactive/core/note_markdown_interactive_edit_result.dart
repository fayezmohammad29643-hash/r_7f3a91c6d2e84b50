import '../../editor/note_markdown_document_controller.dart';
import 'note_markdown_interactive_error.dart';

enum NoteMarkdownInteractiveEditStatus { applied, rejected }

/// Result of one attempt to commit an interactive source replacement.
class NoteMarkdownInteractiveEditResult {
  const NoteMarkdownInteractiveEditResult._({
    required this.status,
    this.state,
    this.error,
  });

  factory NoteMarkdownInteractiveEditResult.applied(
    NoteMarkdownDocumentState state,
  ) {
    return NoteMarkdownInteractiveEditResult._(
      status: NoteMarkdownInteractiveEditStatus.applied,
      state: state,
    );
  }

  factory NoteMarkdownInteractiveEditResult.rejected(
    NoteMarkdownInteractiveError error,
  ) {
    return NoteMarkdownInteractiveEditResult._(
      status: NoteMarkdownInteractiveEditStatus.rejected,
      error: error,
    );
  }

  final NoteMarkdownInteractiveEditStatus status;
  final NoteMarkdownDocumentState? state;
  final NoteMarkdownInteractiveError? error;

  bool get isApplied => status == NoteMarkdownInteractiveEditStatus.applied;
}
