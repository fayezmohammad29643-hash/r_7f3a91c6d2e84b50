import 'package:flutter/material.dart';

import '../data/note_file_store.dart';
import '../editor/host/note_editor_host.dart';
import '../data/notes_repository.dart';
import '../models/note_category.dart';
import '../models/note_page.dart';
import 'note_markdown_editor_screen.dart';

/// Public compatibility route. Note bodies are edited and persisted only as
/// Markdown; the retired Block/Quill editor is no longer instantiated here.
class NotePageEditorScreen extends StatelessWidget {
  const NotePageEditorScreen({
    super.key,
    required this.category,
    this.page,
    this.initialHeading,
    this.initialBlockId,
    this.repository,
    this.fileStore,
    this.editorHost,
    this.editorHostFactory,
  }) : assert(
         editorHost == null || editorHostFactory == null,
         'Provide either editorHost or editorHostFactory, not both.',
       );

  final NoteCategory category;
  final NotePage? page;
  final String? initialHeading;
  final String? initialBlockId;
  final NotesRepository? repository;
  final NoteFileStore? fileStore;

  /// Optional host seam used by screen integration tests and compatibility
  /// routes. Normal application routes use the build-time feature flag.
  final NoteEditorHost? editorHost;
  final NoteEditorHost Function()? editorHostFactory;

  @override
  Widget build(BuildContext context) => NoteMarkdownEditorScreen(
    category: category,
    page: page,
    initialHeading: initialHeading,
    initialBlockId: initialBlockId,
    repository: repository,
    fileStore: fileStore,
    editorHost: editorHost,
    editorHostFactory: editorHostFactory,
  );
}
