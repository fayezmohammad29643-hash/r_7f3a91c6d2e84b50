import 'package:flutter/material.dart';

import '../data/notes_repository.dart';
import '../models/note_category.dart';
import '../screens/note_markdown_editor_screen.dart';

import 'package:observant/features/notes/services/note_log_service.dart';

/// Starts a note from the section the user is currently viewing and attaches
/// its source reference before opening the editor.
class NoteContextLauncher {
  NoteContextLauncher._();

  static Future<void> createLinkedNote(
    BuildContext context, {
    required String targetType,
    required String targetId,
    required Map<String, dynamic> metadata,
    required String suggestedTitle,
    required bool isArabic,
  }) async {
    try {
      final repository = NotesRepository();
      final categories = await repository.getCategories();
      if (!context.mounted) return;

      if (categories.isEmpty) {
        _showMessage(
          context,
          isArabic
              ? 'أنشئ قسمًا في مكتبة الملاحظات أولًا.'
              : 'Create a category in Notes first.',
        );
        return;
      }

      final category = await showModalBottomSheet<NoteCategory>(
        context: context,
        backgroundColor: Colors.white,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
        ),
        builder: (sheetContext) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 9),
              Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: const Color(0xFFE2E8F0),
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 14, 18, 6),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Text(
                    isArabic ? 'اختر قسم الملاحظة' : 'Choose a notes category',
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
              ...categories.map(
                (category) => ListTile(
                  leading: Icon(
                    category.isDefaultJournal
                        ? Icons.auto_stories_rounded
                        : Icons.folder_outlined,
                    color: category.colorValue == null
                        ? null
                        : Color(category.colorValue!),
                  ),
                  title: Text(
                    category.isDefaultJournal &&
                            category.name == NoteCategory.defaultJournalName
                        ? (isArabic ? 'المدونة' : 'Journal')
                        : category.name,
                  ),
                  subtitle: category.description?.isNotEmpty == true
                      ? Text(
                          category.description!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        )
                      : null,
                  onTap: () => Navigator.pop(sheetContext, category),
                ),
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      );
      if (category == null || !context.mounted) return;

      final page = await repository.createPageWithLink(
        categoryId: category.id,
        title: suggestedTitle.trim(),
        targetType: targetType,
        targetId: targetId,
        metadata: metadata,
        entryDate: category.isDefaultJournal
            ? DateUtils.dateOnly(DateTime.now())
            : null,
      );
      if (!context.mounted) return;
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          settings: RouteSettings(name: '/notes/page/${page.id}'),
          builder: (_) =>
              NoteMarkdownEditorScreen(category: category, page: page),
        ),
      );
    } catch (error, stackTrace) {
      NoteLogService.instance.recordCaught(
        scope: 'notes.services.note_context_launcher',
        error: error,
        stackTrace: stackTrace,
      );
      if (context.mounted) {
        _showMessage(
          context,
          isArabic
              ? 'تعذر إنشاء الملاحظة المرتبطة: $error'
              : 'Could not create the linked note: $error',
        );
      }
    }
  }

  static void _showMessage(BuildContext context, String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }
}
