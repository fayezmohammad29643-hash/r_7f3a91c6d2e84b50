// ============================================================================
// FILE: lib/features/main_navigation/screens/main_navigation_screen.dart
// Description: شاشة التنقل الرئيسية مع منظومة الاستعادة الشاملة لأي شاشة في التطبيق
// التعديلات الهندسية والمعمارية:
// 1. استعادة شاشة إعدادات المواقيت، القبلة، الأذكار، المصحف، أو الفهرس فوراً عند فتح التطبيق.
// 2. حفظ واسترجاع التبويب النشط (الجدول / الملاحظات / المحادثة).
// 3. التكامل التام مع AppRouteObserver في main.dart وخصائص AndroidManifest.
// ============================================================================

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/widgets/observant_kinetic_logo.dart';
import '../../../core/database/quran_db_service.dart';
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

class _MainNavigationScreenState extends State<MainNavigationScreen>
    with SingleTickerProviderStateMixin {
  static const String _keyActiveTabIndex = 'saved_main_nav_tab_index';
  static const String _keyLastActiveScreen = 'last_active_screen';
  static const String _keyLastMushafSurah = 'last_mushaf_surah';
  static const String _keyLastMushafPage = 'last_mushaf_page';
  static const String _keyLastMushafAyah = 'last_mushaf_ayah';
  static const String _keyLibraryTabMigration = 'main_nav_two_tab_migration_v1';
  static const String _keyScheduleTabMigration = 'main_nav_schedule_tab_migration_v1';
  static const String _keyScheduleOnlyTabMigration = 'main_nav_schedule_only_tab_migration_v1';

  int _currentIndex = 0;
  bool _isTaskEditorVisible = false;

  // قياسات البار السفلي العائم
  static const double _barHeight = 56;
  static const double _barBottomMargin = 10;
  static const double _barSideMargin = 24;
  static const double _barCornerRadius = 24;
  static const double _buttonSize = 40;
  static const double _buttonRise = 10; // ارتفاع الزر فوق حافة البار عند ظهور القوس
  static const double _notchHalfWidth = 44;
  static const double _notchDepth = 35;

  /// المساحة التي تحجزها تبويبات الملاحظات والمحادثة حتى لا يغطيها البار.
  /// شاشة الجدول لا تحجز شيئاً، فتمتد قائمتها خلف البار.
  static const double _barReserve =
      _barHeight + _barBottomMargin + _buttonRise + 6;

  /// 0 = بار مسطح (لا قوس)، 1 = القوس المقعر مكتمل والزر + في مكانه.
  late final AnimationController _notchController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
    value: 1,
  );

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
    const AiChatScreen(),
    const _MoreSectionScreen(),
  ];

  @override
  void initState() {
    super.initState();
    _restorePreviousSession();
  }

  @override
  void dispose() {
    _notchController.dispose();
    super.dispose();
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

      savedTabIndex = savedTabIndex.clamp(0, _screens.length - 1).toInt();
      if (mounted && savedTabIndex != _currentIndex) {
        _notchController.value = savedTabIndex == 0 ? 1 : 0;
        setState(() => _currentIndex = savedTabIndex);
      }

      // 2. فحص واسترجاع الشاشة الفرعية النشطة أياً كانت
      final lastScreen = prefs.getString(_keyLastActiveScreen);
      if (lastScreen != null && lastScreen.isNotEmpty && lastScreen != 'home' && lastScreen != '/') {
        // أ. إذا كانت الشاشة هي المصحف الشريف
        if (lastScreen == 'mushaf' || lastScreen == '/mushaf') {
          final lastSurah = prefs.getInt(_keyLastMushafSurah) ?? 1;
          final lastPage = prefs.getInt(_keyLastMushafPage);
          final lastAyah = prefs.getInt(_keyLastMushafAyah);

          await QuranDbService.instance.initActiveRiwayah();
          final index = await QuranDbService.instance.loadDynamicIndex();

          if (mounted) {
            Navigator.push(
              context,
              MaterialPageRoute(
                settings: const RouteSettings(name: '/mushaf'),
                builder: (_) => MushafPageScreen(
                  initialSurahNumber: lastSurah,
                  initialPage: lastPage,
                  initialAyahNumber: lastAyah,
                  dynamicIndex: index,
                ),
              ),
            );
          }
        }
        // ب. استعادة مركز الإعدادات الذي يُفتح من مكتبة الملاحظات
        else if (lastScreen == 'settings_hub' || lastScreen == '/settings_hub') {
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
        else if (lastScreen == 'appearance_settings' || lastScreen == '/appearance_settings') {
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
        // و. إذا كانت الشاشة هي فهرس القرآن الكريم
        else if (lastScreen == 'quran_index' || lastScreen == '/quran_index') {
          if (mounted) {
            Navigator.push(
              context,
              MaterialPageRoute(
                settings: const RouteSettings(name: '/quran_index'),
                builder: (_) => const QuranIndexScreen(),
              ),
            );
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
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        fit: StackFit.expand,
        children: [
          IndexedStack(
            index: _currentIndex,
            children: [
              _screens[0],
              _withBarSpace(_screens[1], keyboardOpen, bottomInset),
              _withBarSpace(_screens[2], keyboardOpen, bottomInset),
              TickerMode(
                enabled: _currentIndex == 3,
                child: _withBarSpace(_screens[3], keyboardOpen, bottomInset),
              ),
            ],
          ),
          // البار يطفو فوق الشاشة ولا يأخذ جزءاً من مساحتها، ويختفي مع لوحة المفاتيح
          if (!keyboardOpen && !(_currentIndex == 0 && _isTaskEditorVisible))
            PositionedDirectional(
              start: _barSideMargin,
              end: _barSideMargin,
              bottom: bottomInset + _barBottomMargin,
              child: _buildBottomBar(palette, isArabic),
            ),
          if (!keyboardOpen && _currentIndex == 0 && !_isTaskEditorVisible && settings.scheduleFabPosition != 'center')
            Positioned(
              right: settings.scheduleFabPosition == 'right' ? 18 : null,
              left: settings.scheduleFabPosition == 'left' ? 18 : null,
              bottom: bottomInset + _barBottomMargin + 8,
              child: _buildCenterButton(palette, isArabic, 1),
            ),
        ],
      ),
    );
  }

  /// بنية الودجت ثابتة دائماً حتى لا تُعاد بناء الشاشة (وتفقد حالتها) عند ظهور لوحة المفاتيح.
  Widget _withBarSpace(Widget child, bool keyboardOpen, double bottomInset) {
    return Padding(
      padding: EdgeInsets.only(
        bottom: keyboardOpen ? 0 : _barReserve + bottomInset,
      ),
      child: MediaQuery.removePadding(
        context: context,
        removeBottom: !keyboardOpen,
        child: child,
      ),
    );
  }

  void _selectTab(int index) {
    if (index == _currentIndex) return;
    setState(() => _currentIndex = index);
    if (index == 0) {
      _notchController.forward();
    } else {
      _notchController.reverse();
    }
    _saveActiveTab(index);
  }

  void _onCenterButtonTap() {
    if (_currentIndex == 0) {
      _scheduleKey.currentState?.createTask();
    } else {
      _selectTab(0);
    }
  }

  Widget _buildBottomBar(AppPalette palette, bool isArabic) {
    // ارتفاع الودجت يشمل الجزء البارز من الزر، حتى تستقبل كامل مساحة الزر اللمس
    return SizedBox(
      height: _barHeight + _buttonRise,
      child: AnimatedBuilder(
        animation: _notchController,
        builder: (context, _) {
          final configuredCenter = context.watch<SettingsProvider>().scheduleFabPosition == 'center';
          final p = configuredCenter ? Curves.easeInOutCubic.transform(_notchController.value) : 0.0;
          // الزر ينتقل من وسط البار (أيقونة عادية) إلى داخل القوس (دائرة + )
          final flatCenterY = _buttonRise + _barHeight / 2;
          final raisedCenterY = _buttonSize / 2;
          final centerY = flatCenterY + (raisedCenterY - flatCenterY) * p;

          return Stack(
            children: [
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: _barHeight,
                child: PhysicalShape(
                  color: Colors.white,
                  elevation: 10,
                  shadowColor: Colors.black.withValues(alpha: 0.35),
                  clipBehavior: Clip.antiAlias,
                  clipper: _NotchedBarClipper(
                    cornerRadius: _barCornerRadius,
                    notchHalfWidth: _notchHalfWidth,
                    notchDepth: _notchDepth * p,
                  ),
                  child: Row(
                    children: configuredCenter
                        ? [
                            Expanded(
                              child: _buildSideTab(
                                index: 2,
                                icon: Icons.auto_awesome_outlined,
                                selectedIcon: Icons.auto_awesome_rounded,
                                tooltip: isArabic
                                    ? 'محادثة مع الذكاء الاصطناعي'
                                    : 'AI conversation',
                                palette: palette,
                              ),
                            ),
                            const Expanded(
                              flex: 2,
                              child: SizedBox.shrink(),
                            ),
                            Expanded(
                              child: _buildSideTab(
                                index: 1,
                                icon: Icons.sticky_note_2_outlined,
                                selectedIcon: Icons.sticky_note_2_rounded,
                                tooltip: isArabic ? 'الملاحظات' : 'Notes',
                                palette: palette,
                              ),
                            ),
                            Expanded(
                              child: _buildSideTab(
                                index: 3,
                                icon: Icons.grid_view_outlined,
                                selectedIcon: Icons.grid_view_rounded,
                                tooltip: isArabic ? 'المزيد' : 'More',
                                palette: palette,
                              ),
                            ),
                          ]
                        : [
                            Expanded(
                              child: _buildSideTab(
                                index: 2,
                                icon: Icons.auto_awesome_outlined,
                                selectedIcon: Icons.auto_awesome_rounded,
                                tooltip: isArabic
                                    ? 'محادثة مع الذكاء الاصطناعي'
                                    : 'AI conversation',
                                palette: palette,
                              ),
                            ),
                            Expanded(
                              child: _buildSideTab(
                                index: 0,
                                icon: Icons.calendar_month_outlined,
                                selectedIcon: Icons.calendar_month_rounded,
                                tooltip: isArabic ? 'الجدول' : 'Schedule',
                                palette: palette,
                              ),
                            ),
                            Expanded(
                              child: _buildSideTab(
                                index: 1,
                                icon: Icons.sticky_note_2_outlined,
                                selectedIcon: Icons.sticky_note_2_rounded,
                                tooltip: isArabic ? 'الملاحظات' : 'Notes',
                                palette: palette,
                              ),
                            ),
                            Expanded(
                              child: _buildSideTab(
                                index: 3,
                                icon: Icons.grid_view_outlined,
                                selectedIcon: Icons.grid_view_rounded,
                                tooltip: isArabic ? 'المزيد' : 'More',
                                palette: palette,
                              ),
                            ),
                          ],
                  ),
                ),
              ),
              if (configuredCenter) Positioned(
                top: centerY - _buttonSize / 2,
                left: 0,
                right: 0,
                child: Center(
                  child: _buildCenterButton(palette, isArabic, p),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  /// زر الوسط في وضعه الافتراضي: تقويم للتنقل، ويتحول إلى (+) داخل القوس
  /// عند فتح الجدول. في وضعي اليمين/اليسار يبقى هذا الزر مخصصاً للإنشاء فقط.
  Widget _buildCenterButton(AppPalette palette, bool isArabic, double p) {
    final onSchedule = _currentIndex == 0;

    return Tooltip(
      message: onSchedule
          ? (isArabic ? 'إضافة مهمة' : 'Add task')
          : (isArabic ? 'الجدول' : 'Schedule'),
      child: Container(
        width: _buttonSize,
        height: _buttonSize,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: Color.lerp(palette.dark.withValues(alpha: 0), palette.dark, p),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.25 * p),
              blurRadius: 8 * p,
              offset: Offset(0, 3 * p),
            ),
          ],
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: _onCenterButtonTap,
            child: Center(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 280),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                transitionBuilder: (child, animation) => ScaleTransition(
                  scale: animation,
                  child: RotationTransition(
                    turns: Tween<double>(begin: 0.75, end: 1).animate(animation),
                    child: FadeTransition(opacity: animation, child: child),
                  ),
                ),
                child: Icon(
                  onSchedule
                      ? Icons.add_rounded
                      : Icons.calendar_month_outlined,
                  key: ValueKey<bool>(onSchedule),
                  color: Color.lerp(AppColors.textSecondary, Colors.white, p),
                  size: onSchedule ? 22 : 24,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSideTab({
    required int index,
    required IconData icon,
    required IconData selectedIcon,
    required String tooltip,
    required AppPalette palette,
  }) {
    final selected = _currentIndex == index;
    return Tooltip(
      message: tooltip,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _selectTab(index),
        child: Center(
          child: Icon(
            selected ? selectedIcon : icon,
            color: selected ? palette.primary : AppColors.textSecondary,
            size: 24,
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
            Positioned.fill(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final logoWidth = (constraints.maxWidth * 0.56)
                      .clamp(150.0, 210.0)
                      .toDouble();
                  return Center(
                    child: SizedBox(
                      width: logoWidth,
                      child: ObservantKineticLogoLoop(
                        color: settings.appBackgroundTextColor,
                      ),
                    ),
                  );
                },
              ),
            ),
            Align(
              alignment: Alignment.topRight,
              child: Padding(
                padding: const EdgeInsets.only(top: 4, right: 10),
                child: IconButton(
                  tooltip: isArabic ? 'الإعدادات' : 'Settings',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => Navigator.of(context).push<void>(
                    MaterialPageRoute<void>(
                      settings: const RouteSettings(name: '/settings_hub'),
                      builder: (_) => const SettingsHubScreen(),
                    ),
                  ),
                  icon: Icon(
                    Icons.settings_outlined,
                    color: settings.appBackgroundTextColor,
                    size: 23,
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

/// شكل البار: مستطيل بزوايا دائرية. عندما يكبر [notchDepth] يتشكل في منتصف
/// حافته العليا قوس مقعّر ناعم يحتضن الزر الدائري (عمق 0 = بار مسطح بالكامل).
class _NotchedBarClipper extends CustomClipper<Path> {
  const _NotchedBarClipper({
    required this.cornerRadius,
    required this.notchHalfWidth,
    required this.notchDepth,
  });

  final double cornerRadius;
  final double notchHalfWidth;
  final double notchDepth;

  @override
  Path getClip(Size size) {
    final w = size.width;
    final h = size.height;
    final r = cornerRadius;
    final cx = w / 2;
    final nw = notchHalfWidth;
    final d = notchDepth;

    return Path()
      ..moveTo(r, 0)
      ..lineTo(cx - nw, 0)
      ..cubicTo(cx - nw + nw * 0.52, 0, cx - nw * 0.54, d, cx, d)
      ..cubicTo(cx + nw * 0.54, d, cx + nw - nw * 0.52, 0, cx + nw, 0)
      ..lineTo(w - r, 0)
      ..arcToPoint(Offset(w, r), radius: Radius.circular(r))
      ..lineTo(w, h - r)
      ..arcToPoint(Offset(w - r, h), radius: Radius.circular(r))
      ..lineTo(r, h)
      ..arcToPoint(Offset(0, h - r), radius: Radius.circular(r))
      ..lineTo(0, r)
      ..arcToPoint(Offset(r, 0), radius: Radius.circular(r))
      ..close();
  }

  @override
  bool shouldReclip(covariant _NotchedBarClipper oldClipper) =>
      oldClipper.cornerRadius != cornerRadius ||
      oldClipper.notchHalfWidth != notchHalfWidth ||
      oldClipper.notchDepth != notchDepth;
}
