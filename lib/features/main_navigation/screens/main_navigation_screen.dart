// ============================================================================
// FILE: lib/features/main_navigation/screens/main_navigation_screen.dart
// Description: شاشة التنقل الرئيسية مع منظومة الاستعادة الشاملة لأي شاشة في التطبيق
// التعديلات الهندسية والمعمارية:
// 1. استعادة شاشة إعدادات المواقيت، القبلة، الأذكار، المصحف، أو الفهرس فوراً عند فتح التطبيق.
// 2. حفظ واسترجاع التبويب النشط (الجدول / الملاحظات / المحادثة).
// 3. التكامل التام مع AppRouteObserver في main.dart وخصائص AndroidManifest.
// ============================================================================

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/database/quran_db_service.dart';
import '../../../core/database/quran_reading_state.dart';
import '../../notes/screens/notes_library_screen.dart';
import 'ai_chat_screen.dart';
import '../../qibla/screens/qibla_screen.dart';
import '../../quran/screens/mushaf_page_screen.dart';
import '../../quran/screens/quran_index_screen.dart';
import '../../settings/providers/settings_provider.dart';
import '../../schedule/screens/schedule_screen.dart';
import '../../settings/screens/settings_screen.dart';
import '../../settings/screens/settings_hub_screen.dart';
import '../../settings/screens/appearance_settings_screen.dart';
import '../../worship/screens/muslim_life_categories_screen.dart';

class MainNavigationScreen extends StatefulWidget {
  const MainNavigationScreen({super.key});

  @override
  State<MainNavigationScreen> createState() => _MainNavigationScreenState();
}

class _MainNavigationScreenState extends State<MainNavigationScreen> {
  static const String _keyActiveTabIndex = 'saved_main_nav_tab_index';
  static const String _keyLastActiveScreen = 'last_active_screen';
  static const String _keyLibraryTabMigration = 'main_nav_two_tab_migration_v1';
  static const String _keyScheduleTabMigration =
      'main_nav_schedule_tab_migration_v1';
  static const String _keyScheduleOnlyTabMigration =
      'main_nav_schedule_only_tab_migration_v1';
  static const String _keyNavigationOrderMigration =
      'main_nav_top_order_migration_v1';
  static const String _keyQuranTabMigration = 'main_nav_quran_tab_migration_v1';

  int _currentIndex = 0;
  bool _isTaskEditorVisible = false;

  final GlobalKey<ScheduleScreenState> _scheduleKey =
      GlobalKey<ScheduleScreenState>();

  late final List<Widget> _screens = [
    ScheduleScreen(
      key: _scheduleKey,
      onEditorVisibilityChanged: (visible) {
        if (!mounted || _isTaskEditorVisible == visible) return;
        setState(() => _isTaskEditorVisible = visible);
      },
    ),
    const NotesLibraryScreen(),
    const _MoreSectionScreen(),
    const QuranIndexScreen(),
    const AiChatScreen(),
  ];

  @override
  void initState() {
    super.initState();
    _restorePreviousSession();
  }

  /// فحص واستعادة أي شاشة كان فيها المستخدم فور إقلاع التطبيق
  Future<void> _restorePreviousSession() async {
    try {
      final prefs = await SharedPreferences.getInstance();

      // Migrate the historical three-tab index: its former Account destination at
      // index 2 now maps to the Notes Library at index 1.
      final hasMigratedTab = prefs.getBool(_keyLibraryTabMigration) ?? false;
      var savedTabIndex = prefs.getInt(_keyActiveTabIndex) ?? 0;
      if (!hasMigratedTab) {
        savedTabIndex = savedTabIndex == 2 ? 1 : 0;
        await prefs.setInt(_keyActiveTabIndex, savedTabIndex);
        await prefs.setBool(_keyLibraryTabMigration, true);
      }

      // Keep the earlier Schedule-tab migration for installations that still carry
      // its legacy index; the destination at index 1 is now the Notes Library.
      final hasScheduleTabMigration =
          prefs.getBool(_keyScheduleTabMigration) ?? false;
      final hasScheduleOnlyMigration =
          prefs.getBool(_keyScheduleOnlyTabMigration) ?? false;
      if (!hasScheduleOnlyMigration) {
        if (hasScheduleTabMigration) {
          savedTabIndex = savedTabIndex == 2 ? 1 : 0;
        }
        await prefs.setInt(_keyActiveTabIndex, savedTabIndex);
        await prefs.setBool(_keyScheduleOnlyTabMigration, true);
      }

      final hasNavigationOrderMigration =
          prefs.getBool(_keyNavigationOrderMigration) ?? false;
      if (!hasNavigationOrderMigration) {
        if (savedTabIndex == 2) {
          savedTabIndex = 3;
        } else if (savedTabIndex == 3) {
          savedTabIndex = 2;
        }
        await prefs.setInt(_keyActiveTabIndex, savedTabIndex);
        await prefs.setBool(_keyNavigationOrderMigration, true);
      }

      // Preserve the former AI destination (index 3) after inserting Quran.
      final hasQuranTabMigration =
          prefs.getBool(_keyQuranTabMigration) ?? false;
      if (!hasQuranTabMigration) {
        if (savedTabIndex == 3) savedTabIndex = 4;
        await prefs.setInt(_keyActiveTabIndex, savedTabIndex);
        await prefs.setBool(_keyQuranTabMigration, true);
      }

      savedTabIndex = savedTabIndex.clamp(0, _screens.length - 1).toInt();
      if (mounted && savedTabIndex != _currentIndex) {
        setState(() => _currentIndex = savedTabIndex);
      }

      // 2. فحص واسترجاع الشاشة الفرعية النشطة أياً كانت
      final lastScreen = prefs.getString(_keyLastActiveScreen);
      if (lastScreen != null &&
          lastScreen.isNotEmpty &&
          lastScreen != 'home' &&
          lastScreen != '/') {
        // أ. إذا كانت الشاشة هي المصحف الشريف
        if (lastScreen == 'mushaf' || lastScreen == '/mushaf') {
          await QuranDbService.instance.initActiveRiwayah();
          final quranDb = QuranDbService.instance;
          final index = await quranDb.loadDynamicIndex();
          final activeRiwayahId = quranDb.activeRiwayah.id;
          final savedPosition =
              await QuranReadingStateRepository.loadReadingPosition(
            fallbackRiwayahId: activeRiwayahId,
          );

          var restoreSurah = index.surahs.first.number;
          var restoreAyah = 1;
          var restorePage = index.surahs.first.startPage;
          String? restoreNotice;

          if (savedPosition != null &&
              savedPosition.riwayahId == activeRiwayahId) {
            final surahExists = index.surahs.any(
              (surah) => surah.number == savedPosition.surahNumber,
            );
            if (!surahExists) {
              restoreNotice =
                  'السورة المحفوظة غير موجودة في الرواية الحالية؛ فُتح المصحف من بدايته.';
            } else {
              final ayahs =
                  await quranDb.getAyahsBySurah(savedPosition.surahNumber);
              final exactAyah = ayahs
                  .where((ayah) => ayah.ayahNumber == savedPosition.ayahNumber)
                  .firstOrNull;
              final pageAyah = ayahs
                  .where((ayah) => ayah.pageNumber == savedPosition.pageNumber)
                  .firstOrNull;
              final target = exactAyah ?? pageAyah ?? ayahs.firstOrNull;
              if (target != null) {
                restoreSurah = target.surahNumber;
                restoreAyah = target.ayahNumber;
                restorePage = target.pageNumber;
              } else {
                restoreNotice =
                    'تعذر التحقق من موضع القراءة المحفوظ؛ فُتح المصحف عند بداية آمنة.';
              }
            }
          } else if (savedPosition != null &&
              savedPosition.riwayahId != activeRiwayahId) {
            // Ayah numbering is not assumed to be interchangeable across riwayahs.
            // Start from a known-valid opening position instead of guessing a mapping.
            restoreNotice =
                'تغيّرت الرواية منذ آخر جلسة؛ فُتح المصحف من بدايته لتجنب استعادة آية غير مطابقة.';
          }

          if (mounted) {
            Navigator.push(
              context,
              MaterialPageRoute(
                settings: const RouteSettings(name: '/mushaf'),
                builder: (_) => MushafPageScreen(
                  initialSurahNumber: restoreSurah,
                  initialPage: restorePage,
                  initialAyahNumber: restoreAyah,
                  initialNotice: restoreNotice,
                  dynamicIndex: index,
                ),
              ),
            );
          }
        }
        // ب. استعادة مركز الإعدادات الذي يُفتح من مكتبة الملاحظات
        else if (lastScreen == 'settings_hub' ||
            lastScreen == '/settings_hub') {
          if (mounted) {
            Navigator.push(
              context,
              MaterialPageRoute(
                settings: const RouteSettings(name: '/settings_hub'),
                builder: (_) => const SettingsHubScreen(),
              ),
            );
          }
        }
        // ج. استعادة صفحة المظهر (وتتضمن إعدادات تجربة الاستخدام)
        else if (lastScreen == 'appearance_settings' ||
            lastScreen == '/appearance_settings') {
          if (mounted) {
            Navigator.push(
              context,
              MaterialPageRoute(
                settings: const RouteSettings(name: '/appearance_settings'),
                builder: (_) => const AppearanceSettingsScreen(),
              ),
            );
          }
        }
        // د. إذا كانت الشاشة هي إعدادات المواقيت والتطبيق
        else if (lastScreen == 'settings' || lastScreen == '/settings') {
          if (mounted) {
            Navigator.push(
              context,
              MaterialPageRoute(
                settings: const RouteSettings(name: '/settings'),
                builder: (_) => const SettingsScreen(),
              ),
            );
          }
        }
        // هـ. إذا كانت الشاشة هي اتجاه القبلة
        else if (lastScreen == 'qibla' || lastScreen == '/qibla') {
          if (mounted) {
            Navigator.push(
              context,
              MaterialPageRoute(
                settings: const RouteSettings(name: '/qibla'),
                builder: (_) => const QiblaScreen(),
              ),
            );
          }
        }
        // Quran is now a first-class tab; restore it without stacking a duplicate.
        else if (lastScreen == 'quran_index' || lastScreen == '/quran_index') {
          if (mounted) {
            setState(() => _currentIndex = 3);
            await _saveActiveTab(3);
          }
        }
        // ز. إذا كانت الشاشة هي أذكار حياة المسلم
        else if (lastScreen == 'muslim_life' || lastScreen == '/muslim_life') {
          if (mounted) {
            Navigator.push(
              context,
              MaterialPageRoute(
                settings: const RouteSettings(name: '/muslim_life'),
                builder: (_) => const MuslimLifeCategoriesScreen(),
              ),
            );
          }
        }
        // ح. استعادة مسار فرعي داخل مكتبة الملاحظات؛ المسار /notes نفسه
        // هو الآن التبويب الأساسي ولا يحتاج إلى دفع نسخة ثانية فوقه.
        else if (lastScreen.startsWith('/notes/')) {
          if (mounted) {
            Navigator.push(
              context,
              MaterialPageRoute(
                settings: const RouteSettings(name: '/notes'),
                builder: (_) => const NotesLibraryScreen(),
              ),
            );
          }
        }
      }
    } catch (e) {
      debugPrint('Error restoring navigation session: $e');
    }
  }

  Future<void> _saveActiveTab(int index) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_keyActiveTabIndex, index);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsProvider>();
    final palette = settings.currentPalette;
    final isArabic = settings.languageCode == 'ar';
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    final topInset = MediaQuery.paddingOf(context).top;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return Scaffold(
      backgroundColor: Colors.transparent,
      // Keep the navigation shell fixed while the active child handles IME insets.
      resizeToAvoidBottomInset: false,
      body: Stack(
        fit: StackFit.expand,
        children: [
          Column(
            children: [
              Padding(
                padding: EdgeInsets.only(top: topInset),
                child: _buildTopBar(palette, isArabic),
              ),
              Expanded(
                child: MediaQuery.removePadding(
                  context: context,
                  removeTop: true,
                  child: IndexedStack(
                    index: _currentIndex,
                    children: [
                      _screens[0],
                      _screens[1],
                      TickerMode(
                        enabled: _currentIndex == 2,
                        child: _screens[2],
                      ),
                      _screens[3],
                      _screens[4],
                    ],
                  ),
                ),
              ),
            ],
          ),
          if (!keyboardOpen && _currentIndex == 0 && !_isTaskEditorVisible)
            PositionedDirectional(
              start: 18,
              bottom: bottomInset + 18,
              child: _buildAddTaskButton(palette, isArabic),
            ),
        ],
      ),
    );
  }

  void _selectTab(int index) {
    if (index == _currentIndex) return;
    setState(() => _currentIndex = index);
    _saveActiveTab(index);
  }

  Widget _buildTopBar(AppPalette palette, bool isArabic) {
    return SizedBox(
      height: 54,
      child: Column(
        children: [
          Expanded(
            child: Row(
              children: [
                Expanded(
                  child: _buildSideTab(
                    index: 0,
                    tooltip: isArabic ? 'الجدول' : 'Schedule',
                    palette: palette,
                  ),
                ),
                Expanded(
                  child: _buildSideTab(
                    index: 1,
                    tooltip: isArabic ? 'الملاحظات' : 'Notes',
                    palette: palette,
                  ),
                ),
                Expanded(
                  child: _buildSideTab(
                    index: 2,
                    tooltip: isArabic ? 'المزيد' : 'More',
                    palette: palette,
                  ),
                ),
                Expanded(
                  child: _buildSideTab(
                    index: 3,
                    tooltip: isArabic ? 'القرآن الكريم' : 'Holy Quran',
                    palette: palette,
                  ),
                ),
                Expanded(
                  child: _buildSideTab(
                    index: 4,
                    tooltip: isArabic
                        ? 'محادثة مع الذكاء الاصطناعي'
                        : 'AI conversation',
                    palette: palette,
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Container(height: 1, color: AppColors.borderLight),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildNavigationIcon(int index, Color color) {
    switch (index) {
      case 0:
        return Icon(Symbols.calendar_month, color: color, size: 23);
      case 1:
        return SvgPicture.asset(
          'assets/icons/notes.svg',
          width: 23,
          height: 23,
          colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
        );
      case 2:
        return Icon(Symbols.target, color: color, size: 23);
      case 3:
        return SvgPicture.asset(
          'assets/icons/quran_index_book.svg',
          width: 23,
          height: 23,
          colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
        );
      case 4:
        return SvgPicture.asset(
          'assets/icons/observant.svg',
          width: 23,
          height: 23,
          colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
        );
      default:
        return const SizedBox.shrink();
    }
  }

  Widget _buildAddTaskButton(AppPalette palette, bool isArabic) {
    return Tooltip(
      message: isArabic ? 'إضافة مهمة' : 'Add task',
      child: Material(
        color: palette.primary,
        shape: const CircleBorder(),
        elevation: 4,
        shadowColor: Colors.black.withValues(alpha: 0.22),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: () => _scheduleKey.currentState?.createTask(),
          child: const SizedBox(
            width: 38,
            height: 38,
            child: Icon(Icons.add_rounded, color: Colors.white, size: 23),
          ),
        ),
      ),
    );
  }

  Widget _buildSideTab({
    required int index,
    required String tooltip,
    required AppPalette palette,
  }) {
    final selected = _currentIndex == index;
    final color = selected ? palette.primary : AppColors.textSecondary;
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        selected: selected,
        label: tooltip,
        child: InkWell(
          onTap: () => _selectTab(index),
          child: SizedBox.expand(
            child: Center(child: _buildNavigationIcon(index, color)),
          ),
        ),
      ),
    );
  }
}

/// وجهة إضافية فارغة حالياً؛ تحتوي فقط على مدخل مركز الإعدادات.
class _MoreSectionScreen extends StatelessWidget {
  const _MoreSectionScreen();

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsProvider>();
    final isArabic = settings.languageCode == 'ar';

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        child: Stack(
          children: [
            Align(
              alignment: AlignmentDirectional.topEnd,
              child: Padding(
                padding: const EdgeInsetsDirectional.only(top: 4, end: 10),
                child: IconButton(
                  tooltip: isArabic ? 'الإعدادات' : 'Settings',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => Navigator.of(context).push<void>(
                    MaterialPageRoute<void>(
                      settings: const RouteSettings(name: '/settings_hub'),
                      builder: (_) => const SettingsHubScreen(),
                    ),
                  ),
                  icon: SvgPicture.asset(
                    'assets/icons/settings_adjustments.svg',
                    width: 23,
                    height: 23,
                    colorFilter: ColorFilter.mode(
                      settings.appBackgroundTextColor,
                      BlendMode.srcIn,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
