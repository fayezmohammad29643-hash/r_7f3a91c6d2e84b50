import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/database/quran_db_service.dart';
import '../../quran/screens/mushaf_page_screen.dart';
import '../../schedule/models/schedule_task.dart';
import '../../worship/screens/dhikr_detail_screen.dart';
import '../../worship/services/dhikr_service.dart';
import '../data/notes_repository.dart';
import '../models/note_link.dart';
import '../models/note_page_collection_entry.dart';
import '../screens/note_linked_task_screen.dart';
import '../screens/note_markdown_editor_screen.dart';
import 'note_link_reference_codec.dart';

import 'package:observant/features/notes/services/note_log_service.dart';

class NoteLinkNavigation {
  NoteLinkNavigation._();

  static String label(NoteLink link, {required bool isArabic}) {
    final explicit = link.metadata['label']?.toString().trim();
    if (explicit != null && explicit.isNotEmpty) return explicit;

    switch (link.targetType) {
      case NoteLinkReferenceCodec.quranAyah:
        final reference = NoteLinkReferenceCodec.parseQuranAyahId(
          link.targetId,
        );
        final surahName = link.metadata['surah_name_ar']?.toString();
        if (reference != null) {
          return isArabic
              ? '${surahName?.isNotEmpty == true ? surahName : 'السورة ${reference.$1}'} · الآية ${reference.$2}'
              : 'Surah ${reference.$1} · Ayah ${reference.$2}';
        }
        return isArabic ? 'مرجع قرآني' : 'Quran reference';
      case NoteLinkReferenceCodec.dhikr:
        final text = link.metadata['zekr']?.toString();
        return text?.isNotEmpty == true
            ? text!
            : (isArabic ? 'ذكر أو دعاء' : 'Dhikr or dua');
      case NoteLinkReferenceCodec.scheduleTask:
        final title = link.metadata['title']?.toString();
        return title?.isNotEmpty == true
            ? title!
            : (isArabic ? 'مهمة من الجدول' : 'Schedule task');
      case 'obsidian_page':
        final title = link.metadata['target_title']?.toString();
        return title?.isNotEmpty == true
            ? title!
            : (isArabic ? 'صفحة مرتبطة' : 'Linked note');
      case 'external_link':
        return link.metadata['uri']?.toString() ?? link.targetId;
      case 'project':
        return explicit ?? (isArabic ? 'مشروع' : 'Project');
      case 'attachment':
        return explicit ?? (isArabic ? 'مرفق' : 'Attachment');
      case 'anchor':
        return explicit ??
            (isArabic ? 'عنوان داخل الملاحظة' : 'In-note anchor');
      case 'legacy_wiki_link':
        return link.metadata['legacy_target']?.toString() ?? link.targetId;
      case 'invalid':
        return explicit ?? (isArabic ? 'مرجع غير صالح' : 'Invalid reference');
      default:
        return isArabic ? 'مرجع مرتبط' : 'Linked reference';
    }
  }

  static IconData icon(String targetType) => switch (targetType) {
    NoteLinkReferenceCodec.quranAyah => Icons.menu_book_outlined,
    NoteLinkReferenceCodec.dhikr => Icons.self_improvement_outlined,
    NoteLinkReferenceCodec.scheduleTask => Icons.event_note_outlined,
    'obsidian_page' => Icons.sticky_note_2_outlined,
    'external_link' => Icons.open_in_new_rounded,
    'project' => Icons.folder_outlined,
    'attachment' => Icons.attach_file_rounded,
    'anchor' => Icons.tag_rounded,
    'legacy_wiki_link' => Icons.link_off_rounded,
    'invalid' => Icons.link_off_rounded,
    _ => Icons.link_rounded,
  };

  static String typeLabel(String targetType, {required bool isArabic}) =>
      switch (targetType) {
        NoteLinkReferenceCodec.quranAyah =>
          isArabic ? 'القرآن الكريم' : 'Quran',
        NoteLinkReferenceCodec.dhikr => isArabic ? 'الأذكار والأدعية' : 'Dhikr',
        NoteLinkReferenceCodec.scheduleTask =>
          isArabic ? 'الجدول والمهام' : 'Schedule',
        'obsidian_page' => isArabic ? 'رابط داخلي' : 'Internal note link',
        'external_link' => isArabic ? 'رابط خارجي' : 'External link',
        'project' => isArabic ? 'مشروع' : 'Project',
        'attachment' => isArabic ? 'مرفق' : 'Attachment',
        'anchor' => isArabic ? 'عنوان داخل الملاحظة' : 'In-note anchor',
        'legacy_wiki_link' =>
          isArabic ? 'رابط قديم غير محلول' : 'Unresolved legacy link',
        'invalid' => isArabic ? 'مرجع غير صالح' : 'Invalid reference',
        _ => isArabic ? 'رابط' : 'Link',
      };

  static Future<void> open(
    BuildContext context,
    NoteLink link, {
    required bool isArabic,
  }) async {
    try {
      final status = link.metadata['status']?.toString() ?? '';
      if (status == 'broken' || status == 'ambiguous' || status == 'inert') {
        _showMessage(
          context,
          status == 'ambiguous'
              ? (isArabic
                    ? 'الرابط يطابق أكثر من ملاحظة؛ حدّد وجهته من نص Markdown.'
                    : 'This link matches more than one note. Resolve it in the Markdown source.')
              : (isArabic
                    ? 'هذا المرجع غير محلول. بقي نص Markdown محفوظًا كما هو.'
                    : 'This reference is unresolved. Its Markdown source has been preserved.'),
        );
        return;
      }
      switch (link.targetType) {
        case NoteLinkReferenceCodec.quranAyah:
          final parsed = NoteLinkReferenceCodec.parseQuranAyahId(link.targetId);
          final surahNumber =
              _asInt(link.metadata['surah_number']) ?? parsed?.$1;
          final ayahNumber = _asInt(link.metadata['ayah_number']) ?? parsed?.$2;
          if (surahNumber == null || ayahNumber == null) {
            _showMessage(
              context,
              isArabic
                  ? 'مرجع الآية غير صالح.'
                  : 'The ayah reference is invalid.',
            );
            return;
          }
          await QuranDbService.instance.initActiveRiwayah();
          final index = await QuranDbService.instance.loadDynamicIndex();
          final surah = _firstWhereOrNull(
            index.surahs,
            (item) => item.number == surahNumber,
          );
          if (!context.mounted) return;
          if (surah == null ||
              ayahNumber < 1 ||
              ayahNumber > surah.versesCount) {
            _showMessage(
              context,
              isArabic ? 'تعذر العثور على الآية في الرواية المحددة حاليًا.' : 'This ayah is unavailable in the currently selected riwayah.',
            );
            return;
          }
          if (!context.mounted) return;
          await Navigator.of(context).push<void>(
            MaterialPageRoute<void>(
              settings: RouteSettings(
                name: '/mushaf/notes-link/$surahNumber/$ayahNumber',
              ),
              builder: (_) => MushafPageScreen(
                initialSurahNumber: surahNumber,
                initialAyahNumber: ayahNumber,
                dynamicIndex: index,
              ),
            ),
          );
          return;

        case NoteLinkReferenceCodec.dhikr:
          final decoded = NoteLinkReferenceCodec.parseDhikrId(link.targetId);
          final category =
              link.metadata['category']?.toString() ?? decoded?.$1 ?? '';
          final zekr = link.metadata['zekr']?.toString() ?? decoded?.$2 ?? '';
          if (zekr.isEmpty) {
            _showMessage(
              context,
              isArabic
                  ? 'مرجع الذكر غير صالح.'
                  : 'The dhikr reference is invalid.',
            );
            return;
          }
          final all = await DhikrService.instance.loadAllDhikrs();
          final categoryItems = all
              .where((item) => item.category == category)
              .toList(growable: false);
          final index = categoryItems.indexWhere((item) => item.zekr == zekr);
          if (!context.mounted) return;
          if (index < 0) {
            _showMessage(
              context,
              isArabic
                  ? 'لم يعد هذا الذكر متاحًا في مكتبة الأذكار.'
                  : 'This dhikr is no longer available.',
            );
            return;
          }
          final categoryTitle = category.isEmpty
              ? (isArabic ? 'أذكار عامة' : 'General dhikr')
              : category;
          if (!context.mounted) return;
          await Navigator.of(context).push<void>(
            MaterialPageRoute<void>(
              settings: const RouteSettings(name: '/dhikr/notes-link'),
              builder: (_) => DhikrDetailScreen(
                categoryTitle: categoryTitle,
                dhikrs: categoryItems,
                initialIndex: index,
              ),
            ),
          );
          return;

        case NoteLinkReferenceCodec.scheduleTask:
          final task = await _loadTask(link.targetId);
          if (!context.mounted) return;
          if (task == null) {
            _showMessage(
              context,
              isArabic
                  ? 'المهمة المرتبطة لم تعد موجودة.'
                  : 'The linked task no longer exists.',
            );
            return;
          }
          if (!context.mounted) return;
          await Navigator.of(context).push<void>(
            MaterialPageRoute<void>(
              settings: RouteSettings(name: '/schedule/notes-link/${task.id}'),
              builder: (_) => NoteLinkedTaskScreen(task: task),
            ),
          );
          return;

        case 'external_link':
          final rawUri = link.metadata['uri']?.toString().trim();
          final uri = Uri.tryParse(
            rawUri?.isNotEmpty == true ? rawUri! : link.targetId,
          );
          final safeUri =
              uri != null &&
              uri.userInfo.isEmpty &&
              (((uri.scheme == 'https' || uri.scheme == 'http') &&
                      uri.host.isNotEmpty) ||
                  (uri.scheme == 'mailto' &&
                      uri.path.isNotEmpty &&
                      !uri.hasAuthority));
          if (!safeUri) {
            _showMessage(
              context,
              isArabic
                  ? 'الرابط الخارجي غير صالح.'
                  : 'The external link is invalid.',
            );
            return;
          }
          final launched = await launchUrl(
            uri,
            mode: LaunchMode.externalApplication,
          );
          if (!launched && context.mounted) {
            _showMessage(
              context,
              isArabic
                  ? 'تعذر فتح الرابط الخارجي.'
                  : 'Could not open the external link.',
            );
          }
          return;

        case 'project':
          _showMessage(
            context,
            isArabic
                ? 'مرجع المشروع محفوظ، لكن هذا النوع لم يُفعّل بعد في التطبيق.'
                : 'The project reference is preserved, but project navigation is not available yet.',
          );
          return;

        case 'attachment':
          _showMessage(
            context,
            isArabic
                ? 'مرجع المرفق محفوظ؛ فتح المرفقات سيُعالج ضمن مرحلة المرفقات.'
                : 'The attachment reference is preserved; attachment resolution is handled in the attachment phase.',
          );
          return;

        case 'anchor':
          final sourcePage = await NotesRepository().getPageById(link.pageId);
          if (!context.mounted) return;
          if (sourcePage == null ||
              sourcePage.deletedAt != null ||
              sourcePage.archivedAt != null) {
            _showMessage(
              context,
              isArabic
                  ? 'الملاحظة التي تحتوي على هذا المقطع لم تعد متاحة.'
                  : 'The note containing this anchor is no longer available.',
            );
            return;
          }
          final category = await NotesRepository().getCategoryById(
            sourcePage.categoryId,
          );
          if (!context.mounted) return;
          if (category == null) {
            _showMessage(
              context,
              isArabic
                  ? 'تعذر العثور على قسم الملاحظة.'
                  : 'The note category could not be found.',
            );
            return;
          }
          await Navigator.of(context).push<void>(
            MaterialPageRoute<void>(
              settings: RouteSettings(
                name: '/notes/page/${sourcePage.id}/anchor/${link.targetId}',
              ),
              builder: (_) => NoteMarkdownEditorScreen(
                category: category,
                page: sourcePage,
                initialAnchorId: link.targetId,
              ),
            ),
          );
          return;

        case 'legacy_wiki_link':
        case 'invalid':
          _showMessage(
            context,
            isArabic ? 'تعذر حل هذا المرجع. لم يتم تغيير نص Markdown.' : 'This reference could not be resolved. The Markdown source was not changed.',
          );
          return;

        case 'obsidian_page':
          final page = await NotesRepository().getPageById(link.targetId);
          if (!context.mounted) return;
          if (page == null ||
              page.deletedAt != null ||
              page.archivedAt != null) {
            _showMessage(
              context,
              isArabic
                  ? 'الصفحة المرتبطة لم تعد متاحة.'
                  : 'The linked note is no longer available.',
            );
            return;
          }
          final category = await NotesRepository().getCategoryById(
            page.categoryId,
          );
          if (!context.mounted) return;
          if (category == null || category.isArchived) {
            _showMessage(
              context,
              isArabic
                  ? 'قسم الصفحة المرتبطة غير متاح.'
                  : 'The linked note section is unavailable.',
            );
            return;
          }
          await Navigator.of(context).push<void>(
            MaterialPageRoute<void>(
              settings: RouteSettings(name: '/notes/page/${page.id}'),
              builder: (_) => NoteMarkdownEditorScreen(
                category: category,
                page: page,
                initialAnchorId: link.metadata['anchor_id']?.toString(),
              ),
            ),
          );
          return;

        default:
          _showMessage(
            context,
            isArabic
                ? 'نوع هذا الرابط غير مدعوم في الإصدار الحالي.'
                : 'This link type is not supported yet.',
          );
      }
    } catch (error, stackTrace) {
      NoteLogService.instance.recordCaught(
        scope: 'notes.services.note_link_navigation',
        error: error,
        stackTrace: stackTrace,
      );
      if (context.mounted) {
        _showMessage(
          context,
          isArabic
              ? 'تعذر فتح العنصر المرتبط: $error'
              : 'Could not open the linked item: $error',
        );
      }
    }
  }

  static Future<void> showLinkedNotes(
    BuildContext context, {
    required String targetType,
    required String targetId,
    required bool isArabic,
  }) async {
    try {
      final repository = NotesRepository();
      final entries = await repository.getPagesLinkedToTarget(
        targetType: targetType,
        targetId: targetId,
      );
      if (!context.mounted) return;
      if (entries.isEmpty) {
        _showMessage(
          context,
          isArabic
              ? 'لا توجد ملاحظات مرتبطة بهذا العنصر بعد.'
              : 'No notes are linked to this item yet.',
        );
        return;
      }

      final selected = await showModalBottomSheet<NotePageCollectionEntry>(
        context: context,
        backgroundColor: Colors.white,
        isScrollControlled: true,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
        ),
        builder: (sheetContext) => SafeArea(
          child: DraggableScrollableSheet(
            expand: false,
            initialChildSize: 0.58,
            minChildSize: 0.35,
            maxChildSize: 0.9,
            builder: (context, controller) => Column(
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
                  padding: const EdgeInsets.fromLTRB(18, 15, 18, 8),
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Text(
                      isArabic ? 'الملاحظات المرتبطة' : 'Linked notes',
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: ListView.separated(
                    controller: controller,
                    itemCount: entries.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (context, index) {
                      final entry = entries[index];
                      return ListTile(
                        leading: const Icon(Icons.sticky_note_2_outlined),
                        title: Text(
                          entry.page.title.trim().isEmpty
                              ? (isArabic
                                    ? 'ملاحظة بدون عنوان'
                                    : 'Untitled note')
                              : entry.page.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          entry.preview.isNotEmpty
                              ? '${entry.categoryName} · ${entry.preview}'
                              : entry.categoryName,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        onTap: () => Navigator.pop(sheetContext, entry),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      if (selected == null || !context.mounted) return;
      final categories = await repository.getCategories();
      if (!context.mounted) return;
      final category = _firstWhereOrNull(
        categories,
        (item) => item.id == selected.page.categoryId,
      );
      if (category == null) {
        _showMessage(
          context,
          isArabic
              ? 'قسم الملاحظة غير متاح.'
              : 'The note category is unavailable.',
        );
        return;
      }
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          settings: RouteSettings(name: '/notes/page/${selected.page.id}'),
          builder: (_) =>
              NoteMarkdownEditorScreen(category: category, page: selected.page),
        ),
      );
    } catch (error, stackTrace) {
      NoteLogService.instance.recordCaught(
        scope: 'notes.services.note_link_navigation',
        error: error,
        stackTrace: stackTrace,
      );
      if (context.mounted) {
        _showMessage(
          context,
          isArabic
              ? 'تعذر تحميل الملاحظات المرتبطة: $error'
              : 'Could not load linked notes: $error',
        );
      }
    }
  }

  static Future<ScheduleTask?> _loadTask(String taskId) async {
    final preferences = await SharedPreferences.getInstance();
    final raw = preferences.getString(ScheduleTask.storageKey);
    if (raw == null || raw.isEmpty) return null;
    final decoded = jsonDecode(raw);
    if (decoded is! List) return null;
    for (final item in decoded) {
      if (item is! Map) continue;
      try {
        final task = ScheduleTask.fromMap(Map<String, dynamic>.from(item));
        if (task.id == taskId) return task;
      } on FormatException {
        NoteLogService.instance.log(
          level: 'warning',
          scope: 'notes.services.note_link_navigation',
          event: 'malformed_task_reference',
          message: 'A legacy task reference was malformed and skipped during note navigation.',
          stackTrace: StackTrace.current,
        );
        continue;
      }
    }
    return null;
  }

  static int? _asInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return value == null ? null : int.tryParse(value.toString());
  }

  static void _showMessage(BuildContext context, String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }
}

T? _firstWhereOrNull<T>(Iterable<T> items, bool Function(T item) test) {
  for (final item in items) {
    if (test(item)) return item;
  }
  return null;
}
