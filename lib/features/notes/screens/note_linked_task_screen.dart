import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/constants/app_colors.dart';
import '../../settings/providers/settings_provider.dart';
import '../../schedule/models/schedule_task.dart';

/// Read-only destination for a note's task reference. The schedule stores
/// tasks in SharedPreferences rather than SQLite, so this screen receives the
/// already-resolved task and never duplicates it in the notes database.
class NoteLinkedTaskScreen extends StatelessWidget {
  const NoteLinkedTaskScreen({super.key, required this.task});

  final ScheduleTask task;

  String _time(int minutes) {
    final hour = (minutes ~/ 60).toString().padLeft(2, '0');
    final minute = (minutes % 60).toString().padLeft(2, '0');
    return '$hour:$minute';
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsProvider>();
    final isArabic = settings.languageCode == 'ar';
    final localizations = MaterialLocalizations.of(context);
    final dateParts = task.dateKey.split('-').map(int.tryParse).toList();
    final date = dateParts.length == 3 && dateParts.every((part) => part != null)
        ? DateTime(dateParts[0]!, dateParts[1]!, dateParts[2]!)
        : null;

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        centerTitle: true,
        title: Text(
          isArabic ? 'المهمة المرتبطة' : 'Linked task',
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
        ),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(18),
          children: [
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: AppColors.borderLight),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.event_note_rounded, size: 26, color: AppColors.textSecondary),
                  const SizedBox(height: 12),
                  Text(
                    task.title,
                    style: const TextStyle(
                      color: AppColors.textPrimary,
                      fontSize: 21,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 14),
                  _DetailLine(
                    icon: Icons.calendar_today_outlined,
                    label: date == null ? task.dateKey : localizations.formatMediumDate(date),
                  ),
                  const SizedBox(height: 10),
                  _DetailLine(
                    icon: Icons.schedule_rounded,
                    label: '${_time(task.startMinutes)} – ${_time(task.endMinutes)}',
                  ),
                  if (task.repeat != 'none') ...[
                    const SizedBox(height: 10),
                    _DetailLine(
                      icon: Icons.repeat_rounded,
                      label: _repeatLabel(task.repeat, isArabic),
                    ),
                  ],
                  if (task.details.trim().isNotEmpty) ...[
                    const SizedBox(height: 18),
                    const Divider(height: 1),
                    const SizedBox(height: 14),
                    Text(
                      isArabic ? 'التفاصيل' : 'Details',
                      style: const TextStyle(
                        color: AppColors.textPrimary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      task.details,
                      style: const TextStyle(
                        color: AppColors.textSecondary,
                        height: 1.7,
                        fontSize: 14,
                      ),
                    ),
                  ],
                  if (task.hasAttachments) ...[
                    const SizedBox(height: 14),
                    _DetailLine(
                      icon: Icons.attach_file_rounded,
                      label: task.attachmentNames.isNotEmpty
                          ? task.attachmentNames.join('، ')
                          : (task.attachmentName ?? (isArabic ? 'مرفق' : 'Attachment')),
                    ),
                  ],
                  const SizedBox(height: 16),
                  Text(
                    isArabic
                        ? 'تُعرض هذه البيانات من المهمة الأصلية في الجدول؛ ولا تُنسخ إلى مكتبة الملاحظات.'
                        : 'This information is read from the original schedule task and is not copied into the notes library.',
                    style: const TextStyle(
                      color: AppColors.textMuted,
                      fontSize: 11.5,
                      height: 1.5,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _repeatLabel(String repeat, bool isArabic) => switch (repeat) {
        'daily' => isArabic ? 'يوميًا' : 'Daily',
        'weekly' => isArabic ? 'أسبوعيًا' : 'Weekly',
        'monthly' => isArabic ? 'شهريًا' : 'Monthly',
        'custom' => isArabic ? 'تكرار مخصص' : 'Custom recurrence',
        _ => isArabic ? 'بدون تكرار' : 'No repeat',
      };
}

class _DetailLine extends StatelessWidget {
  const _DetailLine({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 17, color: AppColors.textMuted),
        const SizedBox(width: 9),
        Expanded(
          child: Text(
            label,
            style: const TextStyle(color: AppColors.textSecondary, fontSize: 13),
          ),
        ),
      ],
    );
  }
}
