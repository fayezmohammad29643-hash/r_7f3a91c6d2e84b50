import 'package:flutter/services.dart';

import '../../editor/note_markdown_document_controller.dart';
import 'note_markdown_interactive_element.dart';

/// A short-lived editing session bound to the exact document revision and AST
/// element from which it was opened. A session is never silently retargeted.
class NoteMarkdownInteractiveSession {
  const NoteMarkdownInteractiveSession._({
    required this.element,
    required this.selectionAtStart,
    required this.composingRangeAtStart,
  });

  factory NoteMarkdownInteractiveSession.start({
    required NoteMarkdownDocumentState state,
    required NoteMarkdownInteractiveElement element,
  }) {
    if (state.revision != element.revision) {
      throw StateError('The interactive target belongs to an older revision.');
    }
    return NoteMarkdownInteractiveSession._(
      element: element,
      selectionAtStart: state.selection,
      composingRangeAtStart: state.composingRange,
    );
  }

  final NoteMarkdownInteractiveElement element;
  final TextSelection selectionAtStart;
  final TextRange composingRangeAtStart;

  int get revision => element.revision;
}
