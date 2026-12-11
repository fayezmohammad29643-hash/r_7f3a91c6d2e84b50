import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/constants/app_colors.dart';
import '../providers/settings_provider.dart';

class SettingsHomeScreen extends StatelessWidget {
  const SettingsHomeScreen({super.key});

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
          isArabic ? 'الإعدادات' : 'Settings',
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
          _SettingsCategoryTile(
            title: 'Theme',
            subtitle: isArabic ? 'المظهر وتجربة المستخدم' : 'Appearance and user experience',
            icon: Icons.palette_outlined,
            color: accent,
            isArabic: isArabic,
            onTap: () => Navigator.pushNamed(context, '/theme_settings'),
          ),
          const Divider(height: 1, color: AppColors.borderLight),
          _SettingsCategoryTile(
            title: isArabic ? 'أوقات الصلاة' : 'Prayer Times',
            subtitle: isArabic ? 'الموقع والحساب والتنبيهات' : 'Location, calculation and notifications',
            icon: Icons.access_time_rounded,
            color: accent,
            isArabic: isArabic,
            onTap: () => Navigator.pushNamed(context, '/prayer_settings'),
          ),
          const Divider(height: 1, color: AppColors.borderLight),
          _SettingsCategoryTile(
            title: isArabic ? 'اللغة' : 'Language',
            subtitle: settings.languageCode == 'ar' ? 'العربية' : 'English',
            icon: Icons.language_rounded,
            color: accent,
            isArabic: isArabic,
            onTap: () => Navigator.pushNamed(context, '/language_settings'),
          ),
        ],
      ),
    );
  }
}

class _SettingsCategoryTile extends StatelessWidget {
  const _SettingsCategoryTile({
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
