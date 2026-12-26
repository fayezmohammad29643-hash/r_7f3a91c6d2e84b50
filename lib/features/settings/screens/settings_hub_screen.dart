import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:provider/provider.dart';

import '../../../core/constants/app_colors.dart';
import '../providers/settings_provider.dart';
import 'appearance_settings_screen.dart';

/// Central settings page opened from the gear on the Notes Library screen.
/// It gathers language, appearance/interaction, and app destinations.
class SettingsHubScreen extends StatefulWidget {
  const SettingsHubScreen({super.key});

  @override
  State<SettingsHubScreen> createState() => _SettingsHubScreenState();
}

class _SettingsHubScreenState extends State<SettingsHubScreen> {
  bool _languageExpanded = false;

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsProvider>();
    final palette = settings.currentPalette;
    final isArabic = settings.languageCode == 'ar';

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: settings.appBackgroundTextColor,
        elevation: 0,
        centerTitle: true,
        leading: IconButton(
          tooltip: isArabic ? 'رجوع' : 'Back',
          icon: Icon(
            isArabic ? Icons.arrow_forward_rounded : Icons.arrow_back_rounded,
            color: settings.appBackgroundTextColor,
          ),
          onPressed: () => Navigator.maybePop(context),
        ),
        title: Text(
          isArabic ? 'الإعدادات' : 'Settings',
          style: TextStyle(
            color: settings.appBackgroundTextColor,
            fontSize: 18,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 8, 18, 28),
          children: [
            _sectionLabel(isArabic ? 'التفضيلات' : 'Preferences',
                settings.appBackgroundTextColor),
            _preferencesCard(settings, palette, isArabic),
            const SizedBox(height: 20),
            _sectionLabel(isArabic ? 'الخدمات' : 'Services',
                settings.appBackgroundTextColor),
            _servicesCard(palette, isArabic),
            const SizedBox(height: 20),
          ],
        ),
      ),
    );
  }

  Widget _preferencesCard(
    SettingsProvider settings,
    AppPalette palette,
    bool isArabic,
  ) {
    return _card(
      children: [
        InkWell(
          onTap: () => setState(() => _languageExpanded = !_languageExpanded),
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 3),
            child: Row(
              children: [
                Icon(Icons.language_rounded, color: palette.primary, size: 22),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        isArabic ? 'اللغة' : 'Language',
                        style: const TextStyle(
                          color: AppColors.textPrimary,
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        isArabic ? 'العربية' : 'English',
                        style: const TextStyle(
                          color: AppColors.textSecondary,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  _languageExpanded
                      ? Icons.keyboard_arrow_up_rounded
                      : Icons.keyboard_arrow_down_rounded,
                  color: AppColors.textSecondary,
                  size: 21,
                ),
              ],
            ),
          ),
        ),
        if (_languageExpanded)
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 34, bottom: 12),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ChoiceChip(
                  label: const Text('العربية'),
                  selected: settings.languageCode == 'ar',
                  onSelected: (_) => settings.setLanguage('ar'),
                  selectedColor: palette.primary.withValues(alpha: .12),
                  checkmarkColor: palette.primary,
                  side: BorderSide(
                    color: settings.languageCode == 'ar'
                        ? palette.primary
                        : AppColors.borderLight,
                  ),
                ),
                ChoiceChip(
                  label: const Text('English'),
                  selected: settings.languageCode == 'en',
                  onSelected: (_) => settings.setLanguage('en'),
                  selectedColor: palette.primary.withValues(alpha: .12),
                  checkmarkColor: palette.primary,
                  side: BorderSide(
                    color: settings.languageCode == 'en'
                        ? palette.primary
                        : AppColors.borderLight,
                  ),
                ),
              ],
            ),
          ),
        const Divider(height: 1, color: AppColors.borderLight),
        _navigationTile(
          title: isArabic ? 'المظهر' : 'Appearance',
          subtitle: isArabic
              ? 'الخلفية والألوان وتخصيص واجهة الجدول'
              : 'Background, colors, and schedule interaction',
          icon: Icons.palette_outlined,
          palette: palette,
          isArabic: isArabic,
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              settings: const RouteSettings(name: '/appearance_settings'),
              builder: (_) => const AppearanceSettingsScreen(),
            ),
          ),
        ),
      ],
    );
  }

  Widget _servicesCard(AppPalette palette, bool isArabic) {
    return _card(
      children: [
        _navigationTile(
          title: isArabic ? 'القرآن الكريم' : 'Holy Quran',
          icon: Icons.menu_book_outlined,
          iconAsset: 'assets/icons/quran_index_book.svg',
          palette: palette,
          isArabic: isArabic,
          onTap: () => Navigator.pushNamed(context, '/quran_index'),
        ),
        const Divider(height: 1, color: AppColors.borderLight),
        _navigationTile(
          title: isArabic ? 'حياة المسلم' : 'Muslim Life',
          icon: Icons.auto_stories_outlined,
          palette: palette,
          isArabic: isArabic,
          onTap: () => Navigator.pushNamed(context, '/muslim_life'),
        ),
        const Divider(height: 1, color: AppColors.borderLight),
        _navigationTile(
          title: isArabic ? 'القبلة' : 'Qibla',
          icon: Icons.explore_outlined,
          palette: palette,
          isArabic: isArabic,
          onTap: () => Navigator.pushNamed(context, '/qibla'),
        ),
        const Divider(height: 1, color: AppColors.borderLight),
        _navigationTile(
          title: isArabic ? 'إعدادات مواقيت الصلاة' : 'Prayer time settings',
          icon: Icons.access_time_rounded,
          palette: palette,
          isArabic: isArabic,
          onTap: () => Navigator.pushNamed(context, '/settings'),
        ),
      ],
    );
  }

  Widget _navigationTile({
    required String title,
    String? subtitle,
    required IconData icon,
    String? iconAsset,
    required AppPalette palette,
    required bool isArabic,
    required VoidCallback onTap,
  }) {
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 3),
      dense: true,
      leading: iconAsset == null
          ? Icon(icon, color: palette.primary, size: 22)
          : SvgPicture.asset(
              iconAsset,
              width: 22,
              height: 22,
              colorFilter: ColorFilter.mode(palette.primary, BlendMode.srcIn),
            ),
      title: Text(
        title,
        style: const TextStyle(
          color: AppColors.textPrimary,
          fontSize: 14,
          fontWeight: FontWeight.w400,
        ),
      ),
      subtitle: subtitle == null
          ? null
          : Text(
              subtitle,
              style: const TextStyle(
                color: AppColors.textSecondary,
                fontSize: 11.5,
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

  Widget _sectionLabel(String title, Color color) => Padding(
        padding: const EdgeInsetsDirectional.only(start: 4, bottom: 8),
        child: Text(
          title,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: color,
          ),
        ),
      );

  Widget _card({required List<Widget> children}) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: AppColors.borderLight),
        ),
        child: Column(children: children),
      );
}
