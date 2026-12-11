import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/database/quran_db_service.dart';
import '../../quran/models/quran_surah_index.dart';
import '../../schedule/models/schedule_task.dart';
import '../../worship/models/dhikr_model.dart';
import '../../worship/services/dhikr_service.dart';
import '../services/note_link_reference_codec.dart';
import 'package:observant/features/notes/services/note_log_service.dart';

class NoteLinkDraft {
  const NoteLinkDraft({
    required this.targetType,
    required this.targetId,
    required this.metadata,
  });

  final String targetType;
  final String targetId;
  final Map<String, dynamic> metadata;
}

/// A small chooser for the Observant entities that can be linked to a note.
/// It reads existing Quran, bundled dhikr, and schedule data without copying
/// those entities into the notes database.
class NoteLinkPicker {
  NoteLinkPicker._();

  static Future<NoteLinkDraft?> show(
    BuildContext context, {
    required bool isArabic,
  }) async {
    final kind = await showModalBottomSheet<String>(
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
                color: AppColors.borderLight,
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.menu_book_outlined),
              title: Text(isArabic ? 'آية قرآنية' : 'Quran ayah'),
              onTap: () => Navigator.pop(sheetContext, NoteLinkReferenceCodec.quranAyah),
            ),
            ListTile(
              leading: const Icon(Icons.self_improvement_outlined),
              title: Text(isArabic ? 'ذكر أو دعاء' : 'Dhikr or dua'),
              onTap: () => Navigator.pop(sheetContext, NoteLinkReferenceCodec.dhikr),
            ),
            ListTile(
              leading: const Icon(Icons.event_note_outlined),
              title: Text(isArabic ? 'مهمة من الجدول' : 'Schedule task'),
              onTap: () => Navigator.pop(sheetContext, NoteLinkReferenceCodec.scheduleTask),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );

    if (kind == null || !context.mounted) return null;
    try {
      switch (kind) {
        case NoteLinkReferenceCodec.quranAyah:
          await QuranDbService.instance.initActiveRiwayah();
          final index = await QuranDbService.instance.loadDynamicIndex();
          if (!context.mounted) return null;
          return await showDialog<NoteLinkDraft>(
            context: context,
            builder: (_) => _QuranReferenceDialog(index: index, isArabic: isArabic),
          );
        case NoteLinkReferenceCodec.dhikr:
          final items = await DhikrService.instance.loadAllDhikrs();
          if (!context.mounted) return null;
          return await showDialog<NoteLinkDraft>(
            context: context,
            builder: (_) => _DhikrReferenceDialog(items: items, isArabic: isArabic),
          );
        case NoteLinkReferenceCodec.scheduleTask:
          final preferences = await SharedPreferences.getInstance();
          final raw = preferences.getString(ScheduleTask.storageKey);
          final decoded = raw == null ? <dynamic>[] : jsonDecode(raw) as List<dynamic>;
          final tasks = <ScheduleTask>[];
          for (final item in decoded) {
            if (item is! Map) continue;
            try {
              tasks.add(ScheduleTask.fromMap(Map<String, dynamic>.from(item)));
            } on FormatException {
              NoteLogService.instance.log(
                level: 'warning',
                scope: 'notes.widgets.note_link_picker',
                event: 'malformed_task_reference',
                message: 'A legacy task record was malformed and skipped by the note-link picker.',
                stackTrace: StackTrace.current,
              );
              // Skip malformed legacy task records while keeping valid tasks selectable.
            }
          }
          tasks.sort((a, b) {
            final date = a.dateKey.compareTo(b.dateKey);
            return date != 0 ? date : a.startMinutes.compareTo(b.startMinutes);
          });
          if (!context.mounted) return null;
          return await showDialog<NoteLinkDraft>(
            context: context,
            builder: (_) => _TaskReferenceDialog(tasks: tasks, isArabic: isArabic),
          );
      }
    } catch (error, stackTrace) {
      NoteLogService.instance.recordCaught(
        scope: 'notes.widgets.note_link_picker',
        error: error,
        stackTrace: stackTrace,
      );
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(isArabic
                ? 'تعذر تحميل العناصر المرتبطة: $error'
                : 'Could not load linkable items: $error'),
          ),
        );
      }
    }
    return null;
  }
}

class _QuranReferenceDialog extends StatefulWidget {
  const _QuranReferenceDialog({required this.index, required this.isArabic});

  final DynamicQuranIndex index;
  final bool isArabic;

  @override
  State<_QuranReferenceDialog> createState() => _QuranReferenceDialogState();
}

class _QuranReferenceDialogState extends State<_QuranReferenceDialog> {
  DynamicSurahItem? _surah;
  final TextEditingController _ayahController = TextEditingController(text: '1');
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.index.surahs.isNotEmpty) _surah = widget.index.surahs.first;
  }

  @override
  void dispose() {
    _ayahController.dispose();
    super.dispose();
  }

  void _submit() {
    final surah = _surah;
    final ayah = int.tryParse(_ayahController.text.trim());
    if (surah == null || ayah == null || ayah < 1 || ayah > surah.versesCount) {
      setState(() {
        _error = widget.isArabic
            ? 'أدخل رقم آية بين 1 و${surah?.versesCount ?? 0}.'
            : 'Enter an ayah number from 1 to ${surah?.versesCount ?? 0}.';
      });
      return;
    }

    Navigator.pop(
      context,
      NoteLinkDraft(
        targetType: NoteLinkReferenceCodec.quranAyah,
        targetId: NoteLinkReferenceCodec.quranAyahId(
          surahNumber: surah.number,
          ayahNumber: ayah,
        ),
        metadata: {
          'surah_number': surah.number,
          'ayah_number': ayah,
          'surah_name_ar': surah.nameAr,
          'surah_name_en': surah.nameEn,
          'label': widget.isArabic
              ? '${surah.nameAr} · الآية $ayah'
              : '${surah.nameEn} · Ayah $ayah',
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isArabic = widget.isArabic;
    return AlertDialog(
      title: Text(isArabic ? 'اختيار آية' : 'Choose an ayah'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DropdownButtonFormField<DynamicSurahItem>(
            initialValue: _surah,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: isArabic ? 'السورة' : 'Surah',
              border: const OutlineInputBorder(),
            ),
            items: widget.index.surahs
                .map((surah) => DropdownMenuItem(
                      value: surah,
                      child: Text(isArabic ? surah.nameAr : surah.nameEn),
                    ))
                .toList(growable: false),
            onChanged: (value) => setState(() {
              _surah = value;
              _error = null;
              _ayahController.text = '1';
            }),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _ayahController,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
              labelText: isArabic ? 'رقم الآية' : 'Ayah number',
              border: const OutlineInputBorder(),
              errorText: _error,
            ),
            onSubmitted: (_) => _submit(),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(isArabic ? 'إلغاء' : 'Cancel'),
        ),
        FilledButton(
          onPressed: widget.index.surahs.isEmpty ? null : _submit,
          child: Text(isArabic ? 'إضافة المرجع' : 'Add reference'),
        ),
      ],
    );
  }
}

class _DhikrReferenceDialog extends StatefulWidget {
  const _DhikrReferenceDialog({required this.items, required this.isArabic});

  final List<DhikrItem> items;
  final bool isArabic;

  @override
  State<_DhikrReferenceDialog> createState() => _DhikrReferenceDialogState();
}

class _DhikrReferenceDialogState extends State<_DhikrReferenceDialog> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';

  @override
  void initState() {
    super.initState();
    _searchController.addListener(() {
      if (mounted) setState(() => _query = _searchController.text.trim().toLowerCase());
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final items = widget.items.where((item) {
      if (_query.isEmpty) return true;
      return item.zekr.toLowerCase().contains(_query) ||
          item.category.toLowerCase().contains(_query) ||
          item.search.toLowerCase().contains(_query) ||
          item.translation.toLowerCase().contains(_query);
    }).take(100).toList(growable: false);

    return AlertDialog(
      title: Text(widget.isArabic ? 'اختيار ذكر أو دعاء' : 'Choose a dhikr or dua'),
      content: SizedBox(
        width: 520,
        height: 420,
        child: Column(
          children: [
            TextField(
              controller: _searchController,
              decoration: InputDecoration(
                hintText: widget.isArabic ? 'ابحث في الأذكار...' : 'Search dhikr...',
                prefixIcon: const Icon(Icons.search_rounded),
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: items.isEmpty
                  ? Center(
                      child: Text(widget.isArabic ? 'لا توجد نتائج.' : 'No results.'),
                    )
                  : ListView.separated(
                      itemCount: items.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (context, index) {
                        final item = items[index];
                        final category = item.category.trim();
                        return ListTile(
                          dense: true,
                          title: Text(
                            item.zekr,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            textDirection: TextDirection.rtl,
                          ),
                          subtitle: Text(category.isEmpty
                              ? (widget.isArabic ? 'أذكار عامة' : 'General dhikr')
                              : category),
                          onTap: () {
                            Navigator.pop(
                              context,
                              NoteLinkDraft(
                                targetType: NoteLinkReferenceCodec.dhikr,
                                targetId: NoteLinkReferenceCodec.dhikrId(
                                  category: category,
                                  zekr: item.zekr,
                                ),
                                metadata: {
                                  'category': category,
                                  'zekr': item.zekr,
                                  'label': item.zekr,
                                  'reference': item.reference,
                                },
                              ),
                            );
                          },
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(widget.isArabic ? 'إلغاء' : 'Cancel'),
        ),
      ],
    );
  }
}

class _TaskReferenceDialog extends StatefulWidget {
  const _TaskReferenceDialog({required this.tasks, required this.isArabic});

  final List<ScheduleTask> tasks;
  final bool isArabic;

  @override
  State<_TaskReferenceDialog> createState() => _TaskReferenceDialogState();
}

class _TaskReferenceDialogState extends State<_TaskReferenceDialog> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';

  @override
  void initState() {
    super.initState();
    _searchController.addListener(() {
      if (mounted) setState(() => _query = _searchController.text.trim().toLowerCase());
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tasks = widget.tasks.where((task) {
      if (_query.isEmpty) return true;
      return task.title.toLowerCase().contains(_query) ||
          task.details.toLowerCase().contains(_query);
    }).take(100).toList(growable: false);

    return AlertDialog(
      title: Text(widget.isArabic ? 'اختيار مهمة' : 'Choose a task'),
      content: SizedBox(
        width: 520,
        height: 420,
        child: Column(
          children: [
            TextField(
              controller: _searchController,
              decoration: InputDecoration(
                hintText: widget.isArabic ? 'ابحث عن مهمة...' : 'Search tasks...',
                prefixIcon: const Icon(Icons.search_rounded),
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: tasks.isEmpty
                  ? Center(
                      child: Text(widget.isArabic ? 'لا توجد مهام محفوظة.' : 'No saved tasks.'),
                    )
                  : ListView.separated(
                      itemCount: tasks.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (context, index) {
                        final task = tasks[index];
                        return ListTile(
                          dense: true,
                          leading: const Icon(Icons.event_note_outlined),
                          title: Text(task.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                          subtitle: Text('${task.dateKey} · ${_formatMinutes(task.startMinutes)}'),
                          onTap: () => Navigator.pop(
                            context,
                            NoteLinkDraft(
                              targetType: NoteLinkReferenceCodec.scheduleTask,
                              targetId: task.id,
                              metadata: {
                                'title': task.title,
                                'date_key': task.dateKey,
                                'start_minutes': task.startMinutes,
                                'end_minutes': task.endMinutes,
                                'label': task.title,
                              },
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(widget.isArabic ? 'إلغاء' : 'Cancel'),
        ),
      ],
    );
  }
}

String _formatMinutes(int value) {
  final hour = (value ~/ 60).toString().padLeft(2, '0');
  final minute = (value % 60).toString().padLeft(2, '0');
  return '$hour:$minute';
}
