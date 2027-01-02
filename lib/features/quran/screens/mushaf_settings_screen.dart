// FILE: lib/features/quran/screens/mushaf_settings_screen.dart
// Description: شاشة إعدادات المصحف مع إضافة خيار إدارة وتنزيل كتب التفسير
// والتحكم في سماكة الخط وحجمه ونمط العرض وقراء الروايات
// ============================================================================

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/database/quran_db_service.dart';
import '../../../core/services/number_formatter_service.dart';
import '../../../core/theme/app_text_scaler.dart';
import '../../settings/providers/settings_provider.dart';
import '../models/quran_reciter_model.dart';
import '../models/quran_surah_index.dart';
import '../models/quran_page_layout_model.dart';
import 'tafsir_management_screen.dart';
import 'e3rab_management_screen.dart';

class MushafSettingsScreen extends StatefulWidget {
  final int currentSurahNumber;
  final String currentSurahName;

  const MushafSettingsScreen({
    super.key,
    this.currentSurahNumber = 1,
    this.currentSurahName = 'الفاتحة',
  });

  @override
  State<MushafSettingsScreen> createState() => _MushafSettingsScreenState();
}

class _MushafSettingsScreenState extends State<MushafSettingsScreen> {
  static const String _keySelectedReciterPrefix = 'selected_reciter_id_for_';
  static const String _keySelectedReciterNamePrefix = 'selected_reciter_name_for_';

  int _selectedReciterId = 38;
  String _selectedReciterName = 'مشاري العفاسي';
  List<QuranReciter> _availableReciters = [];
  bool _isLoadingReciters = true;

  // حالات فتح/طي الأقسام بالأسهم التفاعلية
  bool _isDisplayModeExpanded = false;
  bool _isFontSizeExpanded = false;
  bool _isFontWeightExpanded = false;
  int _downloadedLayoutCount = 0;
  int _layoutDownloadProcessed = 0;
  int _layoutDownloadTotal = 604;
  bool _isDownloadingLayouts = false;
  List<int> _failedLayoutPages = [];
  String? _layoutDownloadStatus;

  @override
  void initState() {
    super.initState();
    _loadRecitersAndSelection();
    _loadDownloadedLayoutCount();
  }

  Future<void> _loadRecitersAndSelection() async {
    final activeRiwayahId = QuranDbService.instance.activeRiwayah.id;

    try {
      final reciters = await QuranRecitersService.instance.getRecitersByRiwayah(activeRiwayahId);
      final prefs = await SharedPreferences.getInstance();

      final defaultId = reciters.isNotEmpty ? reciters.first.id : 38;
      final defaultName = reciters.isNotEmpty ? reciters.first.cleanName : 'مشاري العفاسي';

      final savedId = prefs.getInt('$_keySelectedReciterPrefix$activeRiwayahId') ?? defaultId;
      final savedName = prefs.getString('$_keySelectedReciterNamePrefix$activeRiwayahId') ?? defaultName;

      if (mounted) {
        setState(() {
          _availableReciters = reciters;
          _selectedReciterId = savedId;
          _selectedReciterName = savedName;
          _isLoadingReciters = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoadingReciters = false);
    }
  }

  String _selectedReciterDisplayName(bool isAr) {
    final selected = _availableReciters
        .where((reciter) => reciter.id == _selectedReciterId)
        .firstOrNull;
    return selected?.localizedName(isArabic: isAr) ??
        QuranReciter.localizedNameFromArabic(
          _selectedReciterName,
          isArabic: isAr,
        );
  }

  String _currentSurahDisplayName(bool isAr) {
    final index = widget.currentSurahNumber - 1;
    if (index >= 0 && index < QuranStaticMetadata.surahs.length) {
      final surah = QuranStaticMetadata.surahs[index];
      return isAr ? surah.nameAr : surah.nameEn;
    }
    return widget.currentSurahName;
  }

  Future<void> _selectReciter(QuranReciter reciter) async {
    final activeRiwayahId = QuranDbService.instance.activeRiwayah.id;
    setState(() {
      _selectedReciterId = reciter.id;
      _selectedReciterName = reciter.cleanName;
    });

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt('$_keySelectedReciterPrefix$activeRiwayahId', reciter.id);
      await prefs.setString('$_keySelectedReciterNamePrefix$activeRiwayahId', reciter.cleanName);
    } catch (_) {}
  }

  Future<void> _loadDownloadedLayoutCount() async {
    final riwayahId = QuranDbService.instance.activeRiwayah.id;
    final count = await QuranLayoutService.instance.getDownloadedLayoutsCount(riwayahId);
    if (mounted) setState(() => _downloadedLayoutCount = count);
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsProvider>();
    final palette = settings.currentPalette;
    final isAr = settings.languageCode == 'ar';
    final isArabicDigits = settings.isArabicDigits;
    final activeRiwayah = QuranDbService.instance.activeRiwayah;
    final isHorizontal = settings.isHorizontalMushaf;
    final isBold = settings.isQuranBold;
    final platformTextScaler = AppTextScalerScope.platformOf(context);

    final fontSizeStr = NumberFormatterService.format(
      settings.quranFontSize.toInt().toString(),
      isArabicDigits: isArabicDigits,
    );

    final displayModeSubtitle = isHorizontal
        ? (isAr ? 'أفقي (نظام الصفحات المصحفية)' : 'Horizontal (Page layout)')
        : (isAr ? 'عامودي (نص بالرسم العثماني)' : 'Vertical (Uthmanic text)');

    final fontWeightSubtitle = isBold
        ? (isAr ? 'عريض (غامق)' : 'Bold')
        : (isAr ? 'عادي (أقل غمقاً)' : 'Regular');

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: settings.appBackgroundTextColor,
        elevation: 0,
        centerTitle: true,
        leading: IconButton(
          icon: Icon(Icons.arrow_back, color: settings.appBackgroundTextColor),
          onPressed: () => Navigator.pop(context),
        ),
        title: Text(
          isAr ? 'إعدادات المصحف' : 'Quran Settings',
          style: TextStyle(
            color: settings.appBackgroundTextColor,
            fontSize: 18,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 20.0, vertical: 12.0),
          children: [
            // -----------------------------------------------------------------
            // 1. قسم التلاوة والأصوات
            // -----------------------------------------------------------------
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4.0),
              child: Text(
                isAr ? 'التلاوة والأصوات' : 'Recitation & Audio',
                style: TextStyle(
                  fontSize: 14.0,
                  fontWeight: FontWeight.bold,
                  color: palette.primary,
                ),
              ),
            ),
            const SizedBox(height: 6),

            // صف تحديد القارئ
            InkWell(
              onTap: () => _showRecitersBottomSheet(context, palette, isAr),
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 12.0, horizontal: 4.0),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            isAr ? 'القارئ المعتمد' : 'Selected Reciter',
                            style: const TextStyle(
                              fontSize: 15.0,
                              fontWeight: FontWeight.w600,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            _isLoadingReciters ? '...' : _selectedReciterDisplayName(isAr),
                            style: const TextStyle(
                              fontSize: 13.0,
                              color: AppColors.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Icon(
                      isAr ? Icons.chevron_left_rounded : Icons.chevron_right_rounded,
                      color: palette.primary,
                      size: 20,
                    ),
                  ],
                ),
              ),
            ),

            const SizedBox(height: 4),
            const Divider(height: 1, color: AppColors.borderLight),
            const SizedBox(height: 16),

            // -----------------------------------------------------------------
            // 2. قسم التفسير والملحقات (جديد)
            // -----------------------------------------------------------------
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4.0),
              child: Text(
                isAr ? 'التفسير والملحقات' : 'Tafsir & Attachments',
                style: TextStyle(
                  fontSize: 14.0,
                  fontWeight: FontWeight.bold,
                  color: palette.primary,
                ),
              ),
            ),
            const SizedBox(height: 6),

            // صف إدارة وتنزيل وترتيب كتب التفسير
            InkWell(
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const TafsirManagementScreen()),
                );
              },
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 12.0, horizontal: 4.0),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            isAr ? 'إدارة كتب التفسير' : 'Manage Tafsir Books',
                            style: const TextStyle(
                              fontSize: 15.0,
                              fontWeight: FontWeight.w600,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            isAr
                                ? 'تنزيل وترتيب وتفعيل كتب التفسير'
                                : 'Download, reorder, and activate tafsirs',
                            style: const TextStyle(
                              fontSize: 13.0,
                              color: AppColors.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Icon(
                      isAr ? Icons.chevron_left_rounded : Icons.chevron_right_rounded,
                      color: palette.primary,
                      size: 20,
                    ),
                  ],
                ),
              ),
            ),

            const SizedBox(height: 4),
            const Divider(height: 1, color: AppColors.borderLight),

            // صف إدارة وتنزيل كتب إعراب القرآن (منفصل عن كتب التفسير)
            InkWell(
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const E3rabManagementScreen()),
                );
              },
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 12.0, horizontal: 4.0),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            isAr ? 'إدارة كتب الإعراب' : 'Manage Grammar Books',
                            style: const TextStyle(
                              fontSize: 15.0,
                              fontWeight: FontWeight.w600,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            isAr
                                ? 'تنزيل كتب الإعراب واختيار الكتب النشطة لملحقات الآية'
                                : 'Download grammar books and choose which appear in verse attachments',
                            style: const TextStyle(
                              fontSize: 13.0,
                              color: AppColors.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Icon(
                      isAr ? Icons.chevron_left_rounded : Icons.chevron_right_rounded,
                      color: palette.primary,
                      size: 20,
                    ),
                  ],
                ),
              ),
            ),

            const SizedBox(height: 4),
            const Divider(height: 1, color: AppColors.borderLight),
            const SizedBox(height: 16),

            // -----------------------------------------------------------------
            // 3. قسم الخط والعرض
            // -----------------------------------------------------------------
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4.0),
              child: Text(
                isAr ? 'الخط والعرض' : 'Font & Display',
                style: TextStyle(
                  fontSize: 14.0,
                  fontWeight: FontWeight.bold,
                  color: palette.primary,
                ),
              ),
            ),
            const SizedBox(height: 6),

            // أ. إعداد (العرض) بنظام السهم المنسدل
            InkWell(
              onTap: () {
                HapticFeedback.selectionClick();
                setState(() {
                  _isDisplayModeExpanded = !_isDisplayModeExpanded;
                });
              },
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10.0, horizontal: 4.0),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            isAr ? 'العرض' : 'Display Mode',
                            style: const TextStyle(
                              fontSize: 15.0,
                              fontWeight: FontWeight.w600,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            displayModeSubtitle,
                            style: const TextStyle(
                              fontSize: 12.5,
                              color: AppColors.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Icon(
                      _isDisplayModeExpanded
                          ? Icons.keyboard_arrow_up_rounded
                          : Icons.keyboard_arrow_down_rounded,
                      color: palette.primary,
                      size: 22,
                    ),
                  ],
                ),
              ),
            ),

            // محتوى خياري العرض المنسدلين
            if (_isDisplayModeExpanded) ...[
              const SizedBox(height: 6),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4.0, vertical: 6.0),
                child: Row(
                  children: [
                    // عامودي
                    Expanded(
                      child: InkWell(
                        onTap: () {
                          HapticFeedback.selectionClick();
                          settings.setMushafDisplayMode('vertical');
                        },
                        borderRadius: BorderRadius.circular(10),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 12.0),
                          decoration: BoxDecoration(
                            color: !isHorizontal ? palette.lightContainer : const Color(0xFFF8FAFC),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: !isHorizontal ? palette.primary : AppColors.borderLight,
                              width: !isHorizontal ? 1.4 : 1.0,
                            ),
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            isAr ? 'عامودي' : 'Vertical',
                            style: TextStyle(
                              fontSize: 14.0,
                              fontWeight: !isHorizontal ? FontWeight.bold : FontWeight.w500,
                              color: !isHorizontal ? palette.dark : AppColors.textSecondary,
                            ),
                          ),
                        ),
                      ),
                    ),

                    const SizedBox(width: 10),

                    // أفقي
                    Expanded(
                      child: InkWell(
                        onTap: () {
                          HapticFeedback.selectionClick();
                          // Page layouts are loaded on demand; changing the
                          // display mode does not start a bulk download.
                          settings.setMushafDisplayMode('horizontal');
                        },
                        borderRadius: BorderRadius.circular(10),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 12.0),
                          decoration: BoxDecoration(
                            color: isHorizontal ? palette.lightContainer : const Color(0xFFF8FAFC),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: isHorizontal ? palette.primary : AppColors.borderLight,
                              width: isHorizontal ? 1.4 : 1.0,
                            ),
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            isAr ? 'أفقي' : 'Horizontal',
                            style: TextStyle(
                              fontSize: 14.0,
                              fontWeight: isHorizontal ? FontWeight.bold : FontWeight.w500,
                              color: isHorizontal ? palette.dark : AppColors.textSecondary,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 6),
            ],

            if (isHorizontal || _isDownloadingLayouts) ...[
              if (isHorizontal)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4.0, vertical: 4.0),
                  child: Text(
                    isAr
                        ? 'التخطيطات المتاحة دون اتصال: $_downloadedLayoutCount من 604'
                        : 'Layouts available offline: $_downloadedLayoutCount of 604',
                    style: const TextStyle(
                      fontSize: 12.0,
                      color: AppColors.textMuted,
                    ),
                  ),
                ),
              if (_isDownloadingLayouts) ...[
                const SizedBox(height: 6),
                LinearProgressIndicator(
                  value: _layoutDownloadTotal == 0
                      ? null
                      : _layoutDownloadProcessed / _layoutDownloadTotal,
                  color: palette.primary,
                ),
                const SizedBox(height: 5),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        isAr
                            ? 'جارٍ تنزيل التخطيطات: $_layoutDownloadProcessed من $_layoutDownloadTotal'
                            : 'Downloading layouts: $_layoutDownloadProcessed of $_layoutDownloadTotal',
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: AppColors.textMuted,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: () => QuranLayoutService.instance.cancelRiwayahLayoutsDownload(activeRiwayah.id),
                      child: Text(isAr ? 'إلغاء' : 'Cancel'),
                    ),
                  ],
                ),
              ],
              if (_layoutDownloadStatus != null) ...[
                const SizedBox(height: 5),
                Text(
                  _layoutDownloadStatus!,
                  style: const TextStyle(
                    fontSize: 12.0,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
              if (_failedLayoutPages.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  (isAr ? 'تعذر تنزيل الصفحات: ' : 'Failed pages: ') +
                      _failedLayoutPages.take(12).join(', ') +
                      (_failedLayoutPages.length > 12 ? '…' : ''),
                  style: const TextStyle(
                    fontSize: 11.0,
                    color: AppColors.textMuted,
                  ),
                ),
              ],
            ],
            const SizedBox(height: 6),

            const Divider(height: 1, color: AppColors.borderLight),
            const SizedBox(height: 6),

            // ب. إعداد (سماكة وغمق خط المصحف) بنظام السهم المنسدل
            InkWell(
              onTap: () {
                HapticFeedback.selectionClick();
                setState(() {
                  _isFontWeightExpanded = !_isFontWeightExpanded;
                });
              },
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10.0, horizontal: 4.0),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            isAr ? 'سماكة خط المصحف' : 'Quran Font Weight',
                            style: const TextStyle(
                              fontSize: 15.0,
                              fontWeight: FontWeight.w600,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            fontWeightSubtitle,
                            style: const TextStyle(
                              fontSize: 12.5,
                              color: AppColors.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Icon(
                      _isFontWeightExpanded
                          ? Icons.keyboard_arrow_up_rounded
                          : Icons.keyboard_arrow_down_rounded,
                      color: palette.primary,
                      size: 22,
                    ),
                  ],
                ),
              ),
            ),

            // محتوى خياري السماكة المنسدلين (غامق / عادي)
            if (_isFontWeightExpanded) ...[
              const SizedBox(height: 6),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4.0, vertical: 6.0),
                child: Row(
                  children: [
                    // خيار 1: عريض (غامق)
                    Expanded(
                      child: InkWell(
                        onTap: () {
                          HapticFeedback.selectionClick();
                          settings.setQuranBold(true);
                        },
                        borderRadius: BorderRadius.circular(10),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 12.0),
                          decoration: BoxDecoration(
                            color: isBold ? palette.lightContainer : const Color(0xFFF8FAFC),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: isBold ? palette.primary : AppColors.borderLight,
                              width: isBold ? 1.4 : 1.0,
                            ),
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            isAr ? 'عريض (غامق)' : 'Bold',
                            style: TextStyle(
                              fontSize: 14.0,
                              fontWeight: FontWeight.bold,
                              color: isBold ? palette.dark : AppColors.textSecondary,
                            ),
                          ),
                        ),
                      ),
                    ),

                    const SizedBox(width: 10),

                    // خيار 2: عادي (أقل غمقاً)
                    Expanded(
                      child: InkWell(
                        onTap: () {
                          HapticFeedback.selectionClick();
                          settings.setQuranBold(false);
                        },
                        borderRadius: BorderRadius.circular(10),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 12.0),
                          decoration: BoxDecoration(
                            color: !isBold ? palette.lightContainer : const Color(0xFFF8FAFC),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: !isBold ? palette.primary : AppColors.borderLight,
                              width: !isBold ? 1.4 : 1.0,
                            ),
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            isAr ? 'عادي' : 'Regular',
                            style: TextStyle(
                              fontSize: 14.0,
                              fontWeight: !isBold ? FontWeight.bold : FontWeight.w500,
                              color: !isBold ? palette.dark : AppColors.textSecondary,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 6),
            ],

            const Divider(height: 1, color: AppColors.borderLight),
            const SizedBox(height: 6),

            // ج. إعداد (حجم خط المصحف) بنظام السهم المنسدل
            InkWell(
              onTap: () {
                HapticFeedback.selectionClick();
                setState(() {
                  _isFontSizeExpanded = !_isFontSizeExpanded;
                });
              },
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10.0, horizontal: 4.0),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            isAr ? 'حجم خط المصحف' : 'Quran Font Size',
                            style: TextStyle(
                              fontSize: 15.0,
                              fontWeight: FontWeight.w600,
                              color: isHorizontal ? AppColors.textMuted : AppColors.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            isHorizontal
                                ? (isAr
                                    ? 'محسوب تلقائياً في وضع الصفحات'
                                    : 'Auto-scaled in page layout')
                                : '$fontSizeStr ${isAr ? "نقطة" : "pt"}',
                            style: const TextStyle(
                              fontSize: 12.5,
                              color: AppColors.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Icon(
                      _isFontSizeExpanded
                          ? Icons.keyboard_arrow_up_rounded
                          : Icons.keyboard_arrow_down_rounded,
                      color: isHorizontal ? AppColors.textMuted : palette.primary,
                      size: 22,
                    ),
                  ],
                ),
              ),
            ),

            // محتوى التحكم بحجم الخط والمعاينة الحية
            if (_isFontSizeExpanded) ...[
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8.0, horizontal: 4.0),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        isAr ? 'التحكم بالقياس' : 'Adjust Size',
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w500,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          icon: const Icon(Icons.remove_circle_outline, color: AppColors.textSecondary, size: 22),
                          onPressed: (!isHorizontal && settings.quranFontSize > 12.0)
                              ? () => settings.setQuranFontSize(settings.quranFontSize - 1.0)
                              : null,
                        ),
                        Container(
                          constraints: const BoxConstraints(minWidth: 32),
                          alignment: Alignment.center,
                          child: Text(
                            fontSizeStr,
                            style: TextStyle(
                              fontSize: 15.0,
                              fontWeight: FontWeight.bold,
                              color: isHorizontal ? AppColors.textMuted : palette.primary,
                            ),
                          ),
                        ),
                        IconButton(
                          icon: Icon(Icons.add_circle_outline, color: isHorizontal ? AppColors.textMuted : palette.primary, size: 22),
                          onPressed: (!isHorizontal && settings.quranFontSize < 32.0)
                              ? () => settings.setQuranFontSize(settings.quranFontSize + 1.0)
                              : null,
                        ),
                      ],
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 6),

              // صندوق المعاينة الحية المباشر المتأثر بدرجة الغمق والحجم معاً
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 14.0, vertical: 14.0),
                decoration: BoxDecoration(
                  color: palette.lightContainer.withValues(alpha: 0.35),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: AppColors.borderLight),
                ),
                child: Center(
                  child: MediaQuery(
                    data: MediaQuery.of(context).copyWith(
                      textScaler: platformTextScaler,
                    ),
                    child: Text(
                      'بِسْمِ ٱللَّهِ ٱلرَّحْمَٰنِ ٱلرَّحِيمِ',
                      textDirection: TextDirection.rtl,
                      style: TextStyle(
                        fontFamily: activeRiwayah.fontFamily,
                        fontSize: settings.quranFontSize,
                        fontWeight: isBold ? FontWeight.bold : FontWeight.w500,
                        color: const Color(0xFF1E293B),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 10),
            ],

            const Divider(height: 1, color: AppColors.borderLight),
          ],
        ),
      ),
    );
  }

  void _showRecitersBottomSheet(
    BuildContext context,
    AppPalette palette,
    bool isAr,
  ) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            return Directionality(
              textDirection: isAr ? TextDirection.rtl : TextDirection.ltr,
              child: Container(
                height: MediaQuery.of(context).size.height * 0.78,
                padding: const EdgeInsets.symmetric(horizontal: 18.0, vertical: 14.0),
                child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 36,
                      height: 4,
                      margin: const EdgeInsets.only(bottom: 14),
                      decoration: BoxDecoration(
                        color: AppColors.borderLight,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  Text(
                    isAr ? 'اختيار القارئ' : 'Select Reciter',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 16.5,
                      fontWeight: FontWeight.bold,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 10),
                  const Divider(height: 1, color: AppColors.borderLight),
                  const SizedBox(height: 4),

                  Expanded(
                    child: _availableReciters.isEmpty
                        ? Center(
                            child: Text(
                              isAr ? 'جارٍ جلب القراء...' : 'Loading reciters...',
                              style: const TextStyle(color: AppColors.textSecondary, fontSize: 13),
                            ),
                          )
                        : ListView.separated(
                            physics: const BouncingScrollPhysics(),
                            itemCount: _availableReciters.length,
                            separatorBuilder: (_, __) => const Divider(height: 1, color: Color(0xFFF1F5F9)),
                            itemBuilder: (context, index) {
                              final reciter = _availableReciters[index];
                              final isSelected = reciter.id == _selectedReciterId;
                              final reciterDownloads = QuranRecitersService.instance;
                              final fullQuranProgress = reciterDownloads.getFullQuranProgress(reciter.id);
                              final surahProgress = reciterDownloads.getSurahProgress(reciter.id, widget.currentSurahNumber);
                              final isFullQuranPaused = reciterDownloads.isFullQuranPaused(reciter.id);
                              final isSurahPaused = reciterDownloads.isSurahPaused(reciter.id, widget.currentSurahNumber);

                              return FutureBuilder<bool>(
                                future: QuranRecitersService.instance.isFullQuranDownloaded(reciter.id),
                                builder: (context, snapFull) {
                                  final isFullDownloaded = snapFull.data ?? false;

                                  return FutureBuilder<bool>(
                                    future: QuranRecitersService.instance.isSurahDownloaded(reciter.id, widget.currentSurahNumber),
                                    builder: (context, snapSurah) {
                                      final isSurahDownloaded = snapSurah.data ?? false;

                                      return Padding(
                                        padding: const EdgeInsets.symmetric(vertical: 8.0, horizontal: 4.0),
                                        child: Row(
                                          textDirection: isAr ? TextDirection.rtl : TextDirection.ltr,
                                          children: [
                                            Expanded(
                                              child: InkWell(
                                                onTap: () async {
                                                  await _selectReciter(reciter);
                                                  if (ctx.mounted) Navigator.pop(ctx);
                                                },
                                                borderRadius: BorderRadius.circular(6),
                                                child: Padding(
                                                  padding: const EdgeInsets.symmetric(vertical: 6.0, horizontal: 6.0),
                                                  child: Row(
                                                    textDirection: isAr ? TextDirection.rtl : TextDirection.ltr,
                                                    mainAxisSize: MainAxisSize.min,
                                                    children: [
                                                      Flexible(
                                                        child: Text(
                                                          reciter.localizedName(isArabic: isAr),
                                                          maxLines: 2,
                                                          overflow: TextOverflow.ellipsis,
                                                          textAlign: isAr ? TextAlign.right : TextAlign.left,
                                                          style: TextStyle(
                                                            fontSize: 14.5,
                                                            fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                                                            color: isSelected ? palette.primary : AppColors.textPrimary,
                                                          ),
                                                        ),
                                                      ),
                                                      if (isSelected) ...[
                                                        const SizedBox(width: 6),
                                                        Icon(Icons.check_rounded, color: palette.primary, size: 18),
                                                      ],
                                                    ],
                                                  ),
                                                ),
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            Row(
                                              textDirection: isAr ? TextDirection.rtl : TextDirection.ltr,
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                InkWell(
                                                  onTap: fullQuranProgress != null || isSurahDownloaded || isFullDownloaded
                                                      ? null
                                                      : surahProgress != null
                                                          ? (isSurahPaused
                                                              ? () {
                                                                  QuranRecitersService.instance.resumeSurahDownload(
                                                                    reciter: reciter,
                                                                    surahNumber: widget.currentSurahNumber,
                                                                    onProgress: (_) {
                                                                      if (ctx.mounted) setSheetState(() {});
                                                                    },
                                                                  ).then((_) {
                                                                    if (ctx.mounted) setSheetState(() {});
                                                                  });
                                                                }
                                                              : () {
                                                                  QuranRecitersService.instance.pauseSurahDownload(
                                                                    reciterId: reciter.id,
                                                                    surahNumber: widget.currentSurahNumber,
                                                                  );
                                                                  setSheetState(() {});
                                                                })
                                                          : () {
                                                              QuranRecitersService.instance.downloadSurah(
                                                                reciter: reciter,
                                                                surahNumber: widget.currentSurahNumber,
                                                                onProgress: (_) {
                                                                  if (ctx.mounted) setSheetState(() {});
                                                                },
                                                              ).then((_) {
                                                                if (ctx.mounted) setSheetState(() {});
                                                              });
                                                              setSheetState(() {});
                                                            },
                                                  borderRadius: BorderRadius.circular(6),
                                                  child: Container(
                                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                                    decoration: BoxDecoration(
                                                      color: (isSurahDownloaded || isFullDownloaded)
                                                          ? palette.lightContainer
                                                          : const Color(0xFFF8FAFC),
                                                      borderRadius: BorderRadius.circular(6),
                                                      border: Border.all(
                                                        color: (isSurahDownloaded || isFullDownloaded)
                                                            ? palette.primary
                                                            : AppColors.borderLight,
                                                      ),
                                                    ),
                                                    child: Row(
                                                      mainAxisSize: MainAxisSize.min,
                                                      children: [
                                                        if (surahProgress != null && fullQuranProgress == null) ...[
                                                          _buildReciterDownloadProgress(
                                                            progress: surahProgress,
                                                            isPaused: isSurahPaused,
                                                            palette: palette,
                                                            isAr: isAr,
                                                            onPressed: () {
                                                              if (isSurahPaused) {
                                                                QuranRecitersService.instance.resumeSurahDownload(
                                                                  reciter: reciter,
                                                                  surahNumber: widget.currentSurahNumber,
                                                                  onProgress: (_) {
                                                                    if (ctx.mounted) setSheetState(() {});
                                                                  },
                                                                ).then((_) {
                                                                  if (ctx.mounted) setSheetState(() {});
                                                                });
                                                              } else {
                                                                QuranRecitersService.instance.pauseSurahDownload(
                                                                  reciterId: reciter.id,
                                                                  surahNumber: widget.currentSurahNumber,
                                                                );
                                                                setSheetState(() {});
                                                              }
                                                            },
                                                          ),
                                                          const SizedBox(width: 4),
                                                        ],
                                                        Text(
                                                          _currentSurahDisplayName(isAr),
                                                          style: TextStyle(
                                                            fontSize: 11.5,
                                                            fontWeight: FontWeight.bold,
                                                            color: palette.dark,
                                                          ),
                                                        ),
                                                      ],
                                                    ),
                                                  ),
                                                ),
                                                const SizedBox(width: 6),
                                                InkWell(
                                                  onTap: isFullDownloaded
                                                      ? null
                                                      : fullQuranProgress != null
                                                          ? (isFullQuranPaused
                                                              ? () {
                                                                  QuranRecitersService.instance.resumeFullQuranDownload(
                                                                    reciter: reciter,
                                                                    onProgress: (_, __, ___) {
                                                                      if (ctx.mounted) setSheetState(() {});
                                                                    },
                                                                  ).then((_) {
                                                                    if (ctx.mounted) setSheetState(() {});
                                                                  });
                                                                }
                                                              : () {
                                                                  QuranRecitersService.instance.pauseFullQuranDownload(reciter.id);
                                                                  setSheetState(() {});
                                                                })
                                                          : () {
                                                              QuranRecitersService.instance.downloadFullQuran(
                                                                reciter: reciter,
                                                                onProgress: (_, __, ___) {
                                                                  if (ctx.mounted) setSheetState(() {});
                                                                },
                                                              ).then((_) {
                                                                if (ctx.mounted) setSheetState(() {});
                                                              });
                                                              setSheetState(() {});
                                                            },
                                                  borderRadius: BorderRadius.circular(6),
                                                  child: Container(
                                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                                    decoration: BoxDecoration(
                                                      color: isFullDownloaded
                                                          ? palette.lightContainer
                                                          : const Color(0xFFF8FAFC),
                                                      borderRadius: BorderRadius.circular(6),
                                                      border: Border.all(
                                                        color: isFullDownloaded ? palette.primary : AppColors.borderLight,
                                                      ),
                                                    ),
                                                    child: Row(
                                                      mainAxisSize: MainAxisSize.min,
                                                      children: [
                                                        if (fullQuranProgress != null) ...[
                                                          _buildReciterDownloadProgress(
                                                            progress: fullQuranProgress,
                                                            isPaused: isFullQuranPaused,
                                                            palette: palette,
                                                            isAr: isAr,
                                                            onPressed: () {
                                                              if (isFullQuranPaused) {
                                                                QuranRecitersService.instance.resumeFullQuranDownload(
                                                                  reciter: reciter,
                                                                  onProgress: (_, __, ___) {
                                                                    if (ctx.mounted) setSheetState(() {});
                                                                  },
                                                                ).then((_) {
                                                                  if (ctx.mounted) setSheetState(() {});
                                                                });
                                                              } else {
                                                                QuranRecitersService.instance.pauseFullQuranDownload(reciter.id);
                                                                setSheetState(() {});
                                                              }
                                                            },
                                                          ),
                                                          const SizedBox(width: 4),
                                                        ],
                                                        Text(
                                                          isFullDownloaded
                                                              ? (isAr ? 'مكتمل' : 'Full')
                                                              : (fullQuranProgress != null
                                                                  ? '${(fullQuranProgress * 100).toInt()}%'
                                                                  : (isAr ? 'الكل' : 'All')),
                                                          style: TextStyle(
                                                            fontSize: 11.5,
                                                            fontWeight: FontWeight.bold,
                                                            color: palette.dark,
                                                          ),
                                                        ),
                                                      ],
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ],
                                        ),
                                      );
                                    },
                                  );
                                },
                              );
                            },
                          ),
                  ),
                ],
                ),
              ),
            );
          },
        );
      },
    );
  }
  Widget _buildReciterDownloadProgress({
    required double progress,
    required bool isPaused,
    required AppPalette palette,
    required bool isAr,
    required VoidCallback onPressed,
  }) {
    return Tooltip(
      message: isPaused
          ? (isAr ? 'استئناف التنزيل' : 'Resume download')
          : (isAr ? 'إيقاف التنزيل مؤقتاً' : 'Pause download'),
      child: InkWell(
        onTap: onPressed,
        customBorder: const CircleBorder(),
        child: SizedBox(
          width: 20,
          height: 20,
          child: Stack(
            alignment: Alignment.center,
            children: [
              CircularProgressIndicator(
                value: progress,
                strokeWidth: 1.8,
                color: palette.primary,
                backgroundColor: palette.primary.withValues(alpha: 0.14),
              ),
              Icon(
                isPaused ? Icons.play_arrow_rounded : Icons.close_rounded,
                size: 11,
                color: palette.dark,
              ),
            ],
          ),
        ),
      ),
    );
  }


}
