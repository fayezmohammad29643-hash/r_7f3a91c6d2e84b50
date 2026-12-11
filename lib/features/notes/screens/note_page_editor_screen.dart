import 'package:flutter/material.dart';

import '../data/note_file_store.dart';
import '../data/notes_repository.dart';
import '../models/note_category.dart';
import '../models/note_page.dart';
import 'note_markdown_editor_screen.dart';

/// Public route adapter to the Markdown note editor.
class NotePageEditorScreen extends StatelessWidget {
  const NotePageEditorScreen({
    super.key,
    required this.category,
    this.page,
    this.initialHeading,
    this.initialAnchorId,
    this.repository,
    this.fileStore,
  });

  final NoteCategory category;
  final NotePage? page;
  final String? initialHeading;
  final String? initialAnchorId;
  final NotesRepository? repository;
  final NoteFileStore? fileStore;

  @override
  Widget build(BuildContext context) => NoteMarkdownEditorScreen(
    category: category,
    page: page,
    initialHeading: initialHeading,
    initialAnchorId: initialAnchorId,
    repository: repository,
    fileStore: fileStore,
  );
}
