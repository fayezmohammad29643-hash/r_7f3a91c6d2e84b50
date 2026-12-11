import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/constants/app_colors.dart';
import '../providers/settings_provider.dart';

class LanguageSettingsScreen extends StatelessWidget {
  const LanguageSettingsScreen({super.key});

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
          isArabic ? 'اللغة' : 'Language',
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
          _LanguageOption(
            title: 'العربية',
            selected: settings.languageCode == 'ar',
            accent: accent,
            onTap: () => settings.setLanguage('ar'),
          ),
          const Divider(height: 1, color: AppColors.borderLight),
          _LanguageOption(
            title: 'English',
            selected: settings.languageCode == 'en',
            accent: accent,
            onTap: () => settings.setLanguage('en'),
          ),
        ],
      ),
    );
  }
}

class _LanguageOption extends StatelessWidget {
  const _LanguageOption({
    required this.title,
    required this.selected,
    required this.accent,
    required this.onTap,
  });

  final String title;
  final bool selected;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 5),
        title: Text(
          title,
          style: const TextStyle(
            color: AppColors.textPrimary,
            fontSize: 14.5,
            fontWeight: FontWeight.w500,
          ),
        ),
        trailing: selected
            ? Icon(Icons.check_circle_rounded, color: accent, size: 21)
            : const Icon(Icons.circle_outlined, color: AppColors.textMuted, size: 21),
        onTap: onTap,
      );
}
