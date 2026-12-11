import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/constants/app_colors.dart';
import '../providers/settings_provider.dart';

class ThemeSettingsScreen extends StatelessWidget {
  const ThemeSettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsProvider>();
    final isArabic = settings.languageCode == 'ar';
    final accent = settings.currentPalette.primary;

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: settings.appBackgroundTextColor,
        elevation: 0,
        centerTitle: true,
        title: Text(
          'Theme',
          style: TextStyle(
            color: settings.appBackgroundTextColor,
            fontSize: 15,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(18, 10, 18, 24),
        children: [
          _ThemeOptionTile(
            title: isArabic ? 'المظهر' : 'Appearance',
            subtitle: isArabic ? 'الخلفية والألوان والسمة' : 'Background, colors and palette',
            icon: Icons.palette_outlined,
            color: accent,
            isArabic: isArabic,
            onTap: () => Navigator.pushNamed(context, '/appearance_settings'),
          ),
          const Divider(height: 1, color: AppColors.borderLight),
          _ThemeOptionTile(
            title: isArabic ? 'تجربة المستخدم' : 'User experience',
            subtitle: isArabic ? 'خيارات عرض الجدول والسحب والمهام' : 'Schedule, swipe and task display options',
            icon: Icons.tune_rounded,
            color: accent,
            isArabic: isArabic,
            onTap: () => Navigator.pushNamed(context, '/experience_settings'),
          ),
        ],
      ),
    );
  }
}

class _ThemeOptionTile extends StatelessWidget {
  const _ThemeOptionTile({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.color,
    required this.isArabic,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final Color color;
  final bool isArabic;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 5),
        leading: Icon(icon, color: color, size: 23),
        title: Text(
          title,
          style: const TextStyle(
            color: AppColors.textPrimary,
            fontSize: 14.5,
            fontWeight: FontWeight.w500,
          ),
        ),
        subtitle: Text(
          subtitle,
          style: const TextStyle(
            color: AppColors.textSecondary,
            fontSize: 12,
          ),
        ),
        trailing: Icon(
          isArabic ? Icons.chevron_left_rounded : Icons.chevron_right_rounded,
          color: AppColors.textSecondary,
          size: 20,
        ),
        onTap: onTap,
      );
}
