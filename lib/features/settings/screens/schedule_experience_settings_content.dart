import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/constants/app_colors.dart';
import '../providers/settings_provider.dart';

/// Controls that used to live on the separate Experience settings screen.
/// They are embedded in AppearanceSettingsScreen so users manage all visual
/// and interaction preferences from one place.
class ScheduleExperienceSettingsContent extends StatelessWidget {
  const ScheduleExperienceSettingsContent({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsProvider>();
    final ar = settings.languageCode == 'ar';
    final palette = settings.currentPalette;

    return Column(
      children: [
        _section(ar ? 'زر إنشاء المهمة' : 'Create task button', [
          _choiceRow(
            ar ? 'مكان الزر' : 'Button position',
            [
              _Choice(ar ? 'الوسط' : 'Center', 'center'),
              _Choice(ar ? 'اليمين' : 'Right', 'right'),
              _Choice(ar ? 'اليسار' : 'Left', 'left'),
            ],
            settings.scheduleFabPosition,
            settings.setScheduleFabPosition,
            palette.primary,
          ),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            title: Text(
              ar ? 'إظهار أرقام الساعات' : 'Show hour labels',
              style: const TextStyle(color: AppColors.textPrimary, fontSize: 14),
            ),
            value: settings.showScheduleHours,
            activeThumbColor: palette.primary,
            onChanged: settings.setShowScheduleHours,
          ),
        ]),
        _section(ar ? 'إجراءات السحب' : 'Swipe actions', [
          _swipePreview(
            ar: ar,
            rightAction: settings.swipeRightAction,
            leftAction: settings.swipeLeftAction,
            accent: palette.primary,
          ),
          const SizedBox(height: 14),
          _choiceRow(
            ar ? 'عند السحب إلى اليمين' : 'Swipe right',
            [
              _Choice(ar ? 'تعديل' : 'Edit', 'edit'),
              _Choice(ar ? 'حذف' : 'Delete', 'delete'),
            ],
            settings.swipeRightAction,
            (value) => settings.setSwipeActions(right: value),
            palette.primary,
          ),
          _choiceRow(
            ar ? 'عند السحب إلى اليسار' : 'Swipe left',
            [
              _Choice(ar ? 'تعديل' : 'Edit', 'edit'),
              _Choice(ar ? 'حذف' : 'Delete', 'delete'),
            ],
            settings.swipeLeftAction,
            (value) => settings.setSwipeActions(left: value),
            palette.primary,
          ),
          Text(
            ar
                ? 'اسحب بطاقة أي مهمة أفقيًا لإظهار الإجراء، ثم أكمل السحب لتنفيذه.'
                : 'Swipe any task card horizontally to reveal its action, then continue to apply it.',
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: AppColors.textMuted,
              fontSize: 11.5,
              height: 1.45,
            ),
          ),
        ]),
        _section(ar ? 'شكل المهام' : 'Task shape', [
          Row(
            children: [
              Expanded(
                child: Text(
                  ar ? 'استدارة الزوايا' : 'Corner radius',
                  style: const TextStyle(color: AppColors.textPrimary, fontSize: 14),
                ),
              ),
              Text(
                '${settings.taskCornerRadius.round()}',
                style: TextStyle(color: palette.primary, fontSize: 13),
              ),
            ],
          ),
          Slider(
            value: settings.taskCornerRadius,
            min: 0,
            max: 28,
            divisions: 14,
            activeColor: palette.primary,
            onChanged: settings.setTaskCornerRadius,
          ),
          Container(
            width: double.infinity,
            padding: const EdgeInsetsDirectional.fromSTEB(10, 10, 12, 10),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(settings.taskCornerRadius),
              border: Border.all(color: AppColors.borderLight),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  width: 3,
                  decoration: BoxDecoration(
                    color: palette.primary,
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              ar ? 'مراجعة الدرس اليومي' : 'Review daily lesson',
                              style: const TextStyle(
                                color: AppColors.textPrimary,
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          const Icon(Icons.more_horiz_rounded,
                              size: 17, color: AppColors.textMuted),
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        ar ? 'قراءة الملاحظات وتلخيص أهم النقاط.' : 'Read the notes and summarize the key points.',
                        style: const TextStyle(
                          color: AppColors.textSecondary,
                          fontSize: 11.5,
                        ),
                      ),
                      const SizedBox(height: 7),
                      Wrap(
                        spacing: 10,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          _previewDetail(Icons.access_time_rounded,
                              ar ? '٩:٠٠ – ٩:٣٠ ص' : '9:00 – 9:30 AM'),
                          _previewDetail(Icons.check_circle_outline_rounded,
                              ar ? 'قيد الانتظار' : 'Pending'),
                          _previewDetail(Icons.repeat_rounded,
                              ar ? 'يوميًا' : 'Daily'),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ]),
      ],
    );
  }

  static Widget _swipePreview({
    required bool ar,
    required String rightAction,
    required String leftAction,
    required Color accent,
  }) {
    Widget actionSide(String action, {required bool right}) {
      final deleting = action == 'delete';
      final color = deleting ? const Color(0xFFC94B4B) : accent;
      return Expanded(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              deleting ? Icons.delete_outline_rounded : Icons.edit_outlined,
              color: color,
              size: 23,
            ),
            const SizedBox(height: 4),
            Text(
              deleting ? (ar ? 'حذف' : 'Delete') : (ar ? 'تعديل' : 'Edit'),
              style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 3),
            Icon(
              right ? Icons.arrow_forward_rounded : Icons.arrow_back_rounded,
              color: color.withValues(alpha: .8),
              size: 17,
            ),
          ],
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 13),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: .055),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          actionSide(leftAction, right: false),
          Container(width: 1, height: 58, color: accent.withValues(alpha: .18)),
          Expanded(
            flex: 3,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 9),
              child: Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(11),
                  border: Border.all(color: accent.withValues(alpha: .28)),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 3,
                      height: 34,
                      decoration: BoxDecoration(
                        color: accent,
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            ar ? 'مراجعة الدرس' : 'Review lesson',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: AppColors.textPrimary,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            ar ? '٩:٠٠ – ٩:٣٠' : '9:00 – 9:30',
                            style: const TextStyle(
                              color: AppColors.textMuted,
                              fontSize: 10,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Container(width: 1, height: 58, color: accent.withValues(alpha: .18)),
          actionSide(rightAction, right: true),
        ],
      ),
    );
  }

  static Widget _previewDetail(IconData icon, String label) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: AppColors.textMuted),
          const SizedBox(width: 3),
          Text(
            label,
            style: const TextStyle(color: AppColors.textSecondary, fontSize: 10.5),
          ),
        ],
      );

  static Widget _section(String title, List<Widget> children) => Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: const TextStyle(
                color: AppColors.textSecondary,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            ...children,
          ],
        ),
      );

  static Widget _choiceRow(
    String title,
    List<_Choice> choices,
    String value,
    ValueChanged<String> onChanged,
    Color color,
  ) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title,
                style: const TextStyle(color: AppColors.textPrimary, fontSize: 13)),
            const SizedBox(height: 7),
            Wrap(
              spacing: 7,
              runSpacing: 7,
              children: choices
                  .map(
                    (choice) => ChoiceChip(
                      label: Text(choice.label, style: const TextStyle(fontSize: 12)),
                      selected: value == choice.value,
                      onSelected: (_) => onChanged(choice.value),
                      selectedColor: color.withValues(alpha: .12),
                      checkmarkColor: color,
                      side: BorderSide(
                        color: value == choice.value ? color : AppColors.borderLight,
                      ),
                    ),
                  )
                  .toList(),
            ),
          ],
        ),
      );
}

class _Choice {
  const _Choice(this.label, this.value);

  final String label;
  final String value;
}
