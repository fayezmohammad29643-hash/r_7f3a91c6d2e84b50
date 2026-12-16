import 'package:flutter/services.dart';

import '../../editor/note_markdown_document_controller.dart';
import '../../note_markdown_ast.dart';
import '../core/note_markdown_interactive_edit_result.dart';
import '../core/note_markdown_interactive_helpers.dart';
import '../core/note_markdown_interactive_session.dart';
import 'note_markdown_callout_model.dart';
import 'note_markdown_callout_parser.dart';
import 'note_markdown_callout_serializer.dart';

/// Revision-bound source editing for one callout; it owns no document copy.
class NoteMarkdownCalloutController {
  NoteMarkdownCalloutController._({
    required this.documentController,
    required this.session,
    required this.model,
  });

  factory NoteMarkdownCalloutController.fromCurrentNode({
    required NoteMarkdownDocumentController documentController,
    required NoteMarkdownNode node,
  }) {
    final state = documentController.state;
    final session = NoteMarkdownInteractiveHelpers.beginSession(
      state: state,
      node: node,
    );
    final model = NoteMarkdownCalloutParser.parse(
      state: state,
      node: node,
      sourceRange: session.element.sourceRange,
    );
    return NoteMarkdownCalloutController._(
      documentController: documentController,
      session: session,
      model: model,
    );
  }

  final NoteMarkdownDocumentController documentController;
  final NoteMarkdownInteractiveSession session;
  final NoteMarkdownCalloutModel model;

  NoteMarkdownInteractiveEditResult update({
    String? calloutType,
    String? title,
    String? body,
    TextSelection? selectionAfter,
  }) {
    final replacement = NoteMarkdownCalloutSerializer.serialize(
      model,
      calloutType: calloutType,
      title: title,
      body: body,
    );
    final targetRange = session.element.sourceRange;
    final nextSelection =
        selectionAfter ??
        _mapSelection(
          documentController.state.selection,
          targetRange,
          replacement.length,
        );
    return NoteMarkdownInteractiveHelpers.commit(
      controller: documentController,
      session: session,
      replacement: replacement,
      selectionAfter: nextSelection,
      label: 'edit markdown callout',
    );
  }

  static TextSelection _mapSelection(
    TextSelection selection,
    NoteMarkdownSourceRange range,
    int replacementLength,
  ) {
    final delta = replacementLength - (range.end - range.start);

    int mapOffset(int offset) {
      if (offset <= range.start) return offset;
      if (offset >= range.end) return offset + delta;
      return range.start + replacementLength;
    }

    return TextSelection(
      baseOffset: mapOffset(selection.baseOffset),
      extentOffset: mapOffset(selection.extentOffset),
      affinity: selection.affinity,
      isDirectional: selection.isDirectional,
    );
  }

  NoteMarkdownInteractiveEditResult updateTitle(
    String title, {
    TextSelection? selectionAfter,
  }) {
    return update(title: title, selectionAfter: selectionAfter);
  }

  NoteMarkdownInteractiveEditResult updateType(
    String calloutType, {
    TextSelection? selectionAfter,
  }) {
    return update(calloutType: calloutType, selectionAfter: selectionAfter);
  }

  NoteMarkdownInteractiveEditResult updateBody(
    String body, {
    TextSelection? selectionAfter,
  }) {
    return update(body: body, selectionAfter: selectionAfter);
  }
}
