import 'package:flutter/services.dart';

import '../../editor/note_markdown_document_controller.dart';
import '../../note_markdown_ast.dart';
import '../core/note_markdown_interactive_edit_result.dart';
import '../core/note_markdown_interactive_error.dart';
import '../core/note_markdown_interactive_helpers.dart';
import '../core/note_markdown_interactive_session.dart';
import 'note_markdown_code_block_model.dart';
import 'note_markdown_code_block_serializer.dart';
import 'note_markdown_code_block_source_map.dart';

/// A short-lived interaction bound to one exact revision and AST element.
class NoteMarkdownCodeBlockSession {
  const NoteMarkdownCodeBlockSession._({
    required this.model,
    required this.interactiveSession,
  });

  final NoteMarkdownCodeBlockModel model;
  final NoteMarkdownInteractiveSession interactiveSession;
}

/// Feature adapter only: no source store, history, focus, editor, or persistence.
class NoteMarkdownCodeBlockController {
  const NoteMarkdownCodeBlockController(this.documentController);

  final NoteMarkdownDocumentController documentController;

  NoteMarkdownCodeBlockSession begin(NoteMarkdownNode node) {
    final state = documentController.state;
    final model = NoteMarkdownCodeBlockSourceMap.map(state: state, node: node);
    final session = NoteMarkdownInteractiveHelpers.beginSession(
      state: state,
      node: node,
    );
    return NoteMarkdownCodeBlockSession._(
      model: model,
      interactiveSession: session,
    );
  }

  NoteMarkdownInteractiveEditResult editBody({
    required NoteMarkdownCodeBlockSession session,
    required String content,
  }) {
    final replacement = _serialize(
      () => NoteMarkdownCodeBlockSerializer.body(
        model: session.model,
        currentSource: documentController.state.source,
        currentRevision: documentController.state.revision,
        newContent: content,
      ),
    );
    if (replacement == null) return _rejected(session);
    return NoteMarkdownInteractiveHelpers.commit(
      controller: documentController,
      session: session.interactiveSession,
      range: replacement.range,
      expectedSource: replacement.expectedSource,
      replacement: replacement.replacement,
      selectionAfter: TextSelection.collapsed(
        offset: replacement.range.start + replacement.replacement.length,
      ),
      label: 'edit code block body',
    );
  }

  NoteMarkdownInteractiveEditResult changeLanguage({
    required NoteMarkdownCodeBlockSession session,
    required String language,
  }) {
    final replacement = _serialize(
      () => NoteMarkdownCodeBlockSerializer.language(
        model: session.model,
        currentSource: documentController.state.source,
        currentRevision: documentController.state.revision,
        newLanguage: language,
      ),
    );
    if (replacement == null) return _rejected(session);
    return NoteMarkdownInteractiveHelpers.commit(
      controller: documentController,
      session: session.interactiveSession,
      range: replacement.range,
      expectedSource: replacement.expectedSource,
      replacement: replacement.replacement,
      label: 'change code block language',
    );
  }

  NoteMarkdownInteractiveEditResult _rejected(
    NoteMarkdownCodeBlockSession session,
  ) {
    final state = documentController.state;
    final stale = state.revision != session.model.revision;
    return NoteMarkdownInteractiveEditResult.rejected(
      NoteMarkdownInteractiveError(
        code: stale
            ? NoteMarkdownInteractiveErrorCode.staleRevision
            : NoteMarkdownInteractiveErrorCode.unsupported,
        message: stale
            ? 'The document changed while the code-block session was open.'
            : 'The requested code-block source edit is not safe to apply.',
        expectedRevision: session.model.revision,
        actualRevision: state.revision,
      ),
    );
  }

  NoteMarkdownCodeBlockReplacement? _serialize(
    NoteMarkdownCodeBlockReplacement Function() operation,
  ) {
    try {
      return operation();
    } on NoteMarkdownCodeBlockSerializationException {
      return null;
    }
  }
}
