// ============================================================================
// FILE: lib/features/quran/screens/quran_index_screen.dart
// Description: شاشة فهرس القرآن الكريم مع عرض اسم الراوي فقط بدون أسهم في العنوان
// وعكس اتجاه سهم الانتقال لصفحة السورة ليكون متناسقاً مع الاتجاه العربي
// ============================================================================

import 'dart:convert';
// This screen still uses the Flutter Material API; migration to the newer
// material_ui package is a separate UI-wide change.
 // ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/database/quran_db_service.dart';
import '../../../core/services/number_formatter_service.dart';
import '../../settings/providers/settings_provider.dart';
import '../models/quran_riwayah_model.dart';
import '../models/quran_surah_index.dart';
import 'mushaf_page_screen.dart';
import 'quran_search_screen.dart';

class QuranIndexScreen extends StatefulWidget {
  const QuranIndexScreen({super.key});

  @override
  State<QuranIndexScreen> createState() => _QuranIndexScreenState();
}

class _QuranIndexScreenState extends State<QuranIndexScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;

  DynamicQuranIndex? _dynamicIndex;
  bool _isLoading = true;

  // خريطة العلامات المرجعية مجمعة حسب رقم السورة: {surahNumber: [(ayah, type), ...]}
  Map<int, List<({int ayah, AyahBookmarkType type})>> _surahBookmarks = {};

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this, initialIndex: 0);
    _loadIndexData();
    _loadSavedBookmarks();
  }

  /// جلب اسم الراوي فقط بدون اسم القارئ لتبسيط العنوان العلوي
  String _getRawiShortName(String riwayahId, bool isAr) {
    switch (riwayahId.toLowerCase()) {
      case 'warsh':
        return isAr ? 'ورش' : 'Warsh';
      case 'qaloun':
      case 'qalun':
        return isAr ? 'قالون' : 'Qaloun';
      case 'douri':
        return isAr ? 'الدوري' : 'Al-Douri';
      case 'hafs':
      default:
        return isAr ? 'حفص' : 'Hafs';
    }
  }

  Future<void> _loadSavedBookmarks() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final jsonStr = prefs.getString('saved_mushaf_multi_bookmarks');
      final Map<int, List<({int ayah, AyahBookmarkType type})>> mapped = {};

      if (jsonStr != null && jsonStr.isNotEmpty) {
        final decoded = json.decode(jsonStr) as Map<String, dynamic>;
        decoded.forEach((key, val) {
          final parts = key.split('_');
          if (parts.length == 2) {
            final sNum = int.tryParse(parts[0]);
            final aNum = int.tryParse(parts[1]);
            if (sNum != null && aNum != null && val is List) {
              for (final typeName in val) {
                final type = AyahBookmarkType.values
                    .where((t) => t.name == typeName)
                    .firstOrNull;
                if (type != null) {
                  mapped.putIfAbsent(sNum, () => []).add((ayah: aNum, type: type));
                }
              }
            }
          }
        });
      }

      if (mounted) {
        setState(() {
          _surahBookmarks = mapped;
        });
      }
    } catch (_) {}
  }

  Future<void> _loadIndexData() async {
    setState(() => _isLoading = true);
    await QuranDbService.instance.initActiveRiwayah();
    final index = await QuranDbService.instance.loadDynamicIndex();
    if (mounted) {
      setState(() {
        _dynamicIndex = index;
        _isLoading = false;
      });
    }
  }

  Future<void> _changeRiwayah(QuranRiwayah riwayah) async {
    setState(() => _isLoading = true);
    try {
      final newIndex = await QuranDbService.instance.switchRiwayah(riwayah);
      if (!mounted) return;
      setState(() {
        _dynamicIndex = newIndex;
        _isLoading = false;
      });
    } catch (error) {
      debugPrint('Failed to switch Quran riwayah: $error');
      if (!mounted) return;
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('تعذر تفعيل الرواية؛ بقي المصحف على حالته السابقة.'),
        ),
      );
    }
  }

  /// فتح المصحف مباشرة برقم السورة المحددة
  void _openMushafAtSurah(int surahNumber) {
    if (_dynamicIndex == null) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => MushafPageScreen(
          initialSurahNumber: surahNumber,
          dynamicIndex: _dynamicIndex!,
        ),
      ),
    ).then((_) => _loadSavedBookmarks());
  }

  /// فتح المصحف مباشرة عند الصفحة الدقيقة التي تقع فيها الآية المستهدفة
  Future<void> _openMushafAtSpecificAyah(int surahNumber, int ayahNumber) async {
    if (_dynamicIndex == null) return;
    HapticFeedback.lightImpact();

    int? targetPage;
    try {
      final ayahs = await QuranDbService.instance.getAyahsBySurah(surahNumber);
      final found = ayahs.where((a) => a.ayahNumber == ayahNumber).firstOrNull;
      if (found != null) {
        targetPage = found.pageNumber;
      }
    } catch (_) {}

    if (!mounted) return;

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => MushafPageScreen(
          initialSurahNumber: surahNumber,
          initialAyahNumber: ayahNumber,
          initialPage: targetPage,
          dynamicIndex: _dynamicIndex!,
        ),
      ),
    ).then((_) => _loadSavedBookmarks());
  }

  /// فتح المصحف برقم الصفحة عند اختيارها من تبويب الصفحات
  void _openMushafAtPage(int page) {
    if (_dynamicIndex == null) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => MushafPageScreen(
          initialPage: page,
          dynamicIndex: _dynamicIndex!,
        ),
      ),
    ).then((_) => _loadSavedBookmarks());
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsProvider>();
    final palette = settings.currentPalette;
    final paletteId = settings.currentPaletteId;
    final isAr = settings.languageCode == 'ar';
    final isArabicDigits = settings.isArabicDigits;
    final activeRiwayah = QuranDbService.instance.activeRiwayah;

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
        // اسم الراوي فقط بدون أيقونة سهم منسدل مع الحفاظ على النقر
        title: InkWell(
          onTap: () => _showRiwayahPickerSheet(context, palette, isAr),
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10.0, vertical: 4.0),
            child: Text(
              _getRawiShortName(activeRiwayah.id, isAr),
              style: TextStyle(
                fontSize: 15.0,
                fontWeight: FontWeight.w600,
                color: settings.appBackgroundTextColor,
              ),
            ),
          ),
        ),
        actions: [
          IconButton(
            icon: Icon(Icons.search_rounded, color: palette.primary, size: 23),
            tooltip: isAr ? 'بحث في القرآن' : 'Search Quran',
            onPressed: () {
              if (_dynamicIndex == null) return;
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => QuranSearchScreen(dynamicIndex: _dynamicIndex!),
                ),
              );
            },
          ),
          IconButton(
            icon: Icon(Icons.quiz_outlined, color: palette.primary, size: 21),
            tooltip: isAr ? 'اختبر نفسي' : 'Self Quiz',
            onPressed: () {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    isAr
                        ? 'ميزة اختبار حفظ القرآن قادمة قريباً إن شاء الله'
                        : 'Quran quiz feature coming soon',
                  ),
                  duration: const Duration(seconds: 1),
                  behavior: SnackBarBehavior.floating,
                ),
              );
            },
          ),
          const SizedBox(width: 6),
        ],
      ),
      body: _isLoading || _dynamicIndex == null
          ? Center(child: CircularProgressIndicator(color: palette.primary, strokeWidth: 2))
          : SafeArea(
              child: Column(
                children: [
                  Container(
                    decoration: const BoxDecoration(
                      border: Border(bottom: BorderSide(color: AppColors.borderLight, width: 0.8)),
                    ),
                    child: TabBar(
                      controller: _tabController,
                      indicatorColor: palette.primary,
                      indicatorWeight: 2.5,
                      indicatorSize: TabBarIndicatorSize.tab,
                      labelColor: palette.primary,
                      unselectedLabelColor: AppColors.textSecondary,
                      labelStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14.5),
                      unselectedLabelStyle: const TextStyle(fontWeight: FontWeight.w500, fontSize: 14.5),
                      dividerColor: Colors.transparent,
                      tabs: [
                        Tab(text: isAr ? 'السور' : 'Surahs'),
                        Tab(text: isAr ? 'الصفحات' : 'Pages'),
                      ],
                    ),
                  ),
                  Expanded(
                    child: TabBarView(
                      controller: _tabController,
                      children: [
                        _buildSurahsTab(paletteId, palette, isAr, isArabicDigits),
                        _buildPagesTab(palette, isAr, isArabicDigits),
                      ],
                    ),
                  ),
                ],
              ),
            ),
    );
  }

  void _showRiwayahPickerSheet(BuildContext context, AppPalette palette, bool isAr) {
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
            final activeId = QuranDbService.instance.activeRiwayah.id;

            return SafeArea(
              top: false,
              bottom: true,
              child: SingleChildScrollView(
                physics: const BouncingScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(20.0, 16.0, 20.0, 24.0),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: Container(
                        width: 36,
                        height: 4,
                        decoration: BoxDecoration(
                          color: AppColors.borderLight,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      isAr ? 'رواية المصحف الشريف' : 'Select Quran Riwayah',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 12),
                    const Divider(height: 1, color: AppColors.borderLight),
                    const SizedBox(height: 6),
                    ...QuranRiwayah.allRiwayahs.map((riwayah) {
                      final isSelected = riwayah.id == activeId;
                      final isDownloading = QuranDbService.instance.isDownloading(riwayah.id);

                      return FutureBuilder<bool>(
                        future: QuranDbService.instance.isRiwayahDownloaded(riwayah),
                        builder: (context, snap) {
                          final isDownloaded = snap.data ?? riwayah.isDefaultAsset;

                          return InkWell(
                            onTap: isDownloading
                                ? null
                                : () async {
                                    if (isDownloaded) {
                                      Navigator.pop(ctx);
                                      if (riwayah.id != activeId) {
                                        await _changeRiwayah(riwayah);
                                      }
                                    }
                                  },
                            borderRadius: BorderRadius.circular(8),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 10.0, horizontal: 6.0),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          isAr ? riwayah.nameAr : riwayah.nameEn,
                                          style: TextStyle(
                                            fontSize: 14.5,
                                            fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                                            color: isSelected ? palette.primary : AppColors.textPrimary,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          isAr ? 'عن القارئ: ${riwayah.readerNameAr}' : 'Reader: ${riwayah.readerNameEn}',
                                          style: const TextStyle(
                                            fontSize: 12.0,
                                            color: AppColors.textSecondary,
                                          ),
                                        ),
                                        if (!riwayah.isDefaultAsset && isDownloaded)
                                          Text(
                                            isAr
                                                ? 'سلامة الملفات مفحوصة؛ توافق الخط مع النص غير معتمد بعد'
                                                : 'Files validated; text/font compatibility is not yet attested',
                                            style: const TextStyle(
                                              fontSize: 10.5,
                                              color: AppColors.textSecondary,
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                  if (isSelected)
                                    Icon(Icons.check_rounded, color: palette.primary, size: 20)
                                  else if (isDownloading)
                                    IconButton(
                                      icon: Icon(Icons.close_rounded, color: palette.primary, size: 20),
                                      tooltip: isAr ? 'إلغاء التنزيل' : 'Cancel download',
                                      onPressed: () {
                                        QuranDbService.instance.cancelRiwayahDownload(riwayah.id);
                                        setSheetState(() {});
                                      },
                                    )
                                  else if (!isDownloaded)
                                    IconButton(
                                      icon: Icon(Icons.download_rounded, color: palette.primary, size: 20),
                                      tooltip: isAr ? 'تحميل الرواية' : 'Download',
                                      onPressed: () async {
                                        setSheetState(() {});
                                        final ok = await QuranDbService.instance.downloadRiwayah(riwayah);
                                        setSheetState(() {});
                                        if (ok && context.mounted) {
                                          ScaffoldMessenger.of(context).showSnackBar(
                                            SnackBar(
                                              content: Text(
                                                isAr
                                                    ? 'تم تنزيل ملفات ${riwayah.nameAr} وفحص سلامتها البنيوية. لم يُثبت بعد توافق الخط مع قاعدة النص.'
                                                    : '${riwayah.nameEn} files passed structural checks; text/font compatibility is not yet attested.',
                                              ),
                                              duration: const Duration(seconds: 2),
                                            ),
                                          );
                                        }
                                      },
                                    ),
                                ],
                              ),
                            ),
                          );
                        },
                      );
                    }),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  // تبويب السور مع عرض السهم المعكوس لليسار بدقة
  Widget _buildSurahsTab(
    int paletteId,
    AppPalette palette,
    bool isAr,
    bool isArabicDigits,
  ) {
    final surahs = _dynamicIndex!.surahs;

    return ListView.separated(
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 6.0),
      itemCount: surahs.length,
      separatorBuilder: (_, __) => const Divider(height: 1, color: AppColors.borderLight),
      itemBuilder: (context, index) {
        final item = surahs[index];
        final surahName = isAr ? 'سورة ${item.nameAr}' : 'Surah ${item.nameEn}';
        final type = item.localizedType(isAr);
        final verses = NumberFormatterService.format(item.versesCount.toString(), isArabicDigits: isArabicDigits);
        final page = NumberFormatterService.format(item.startPage.toString(), isArabicDigits: isArabicDigits);

        // جلب العلامات المرجعية الخاصة بهذه السورة
        final surahMarks = _surahBookmarks[item.number] ?? [];

        return InkWell(
          onTap: () => _openMushafAtSurah(item.number),
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10.0, horizontal: 4.0),
            child: Row(
              children: [
                // 1. اسم السورة وتفاصيلها
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        surahName,
                        style: const TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textPrimary,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '$type • $verses ${isAr ? "آية" : "verses"}',
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: AppColors.textMuted,
                          fontWeight: FontWeight.w500,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),

                const SizedBox(width: 8),

                // 2. شارات العلامات المرجعية بأيقونة فقط بدون رقم الآية
                if (surahMarks.isNotEmpty) ...[
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: surahMarks.map((mark) {
                      final color = BookmarkColorResolver.getColor(mark.type, paletteId, palette);

                      IconData iconData;
                      switch (mark.type) {
                        case AyahBookmarkType.reading:
                          iconData = Icons.bookmark_rounded;
                          break;
                        case AyahBookmarkType.recitation:
                          iconData = Icons.volume_up_rounded;
                          break;
                        case AyahBookmarkType.attachments:
                          iconData = Icons.menu_book_rounded;
                          break;
                      }

                      return Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 2.5),
                        child: InkWell(
                          onTap: () => _openMushafAtSpecificAyah(item.number, mark.ayah),
                          borderRadius: BorderRadius.circular(12),
                          child: Container(
                            width: 22,
                            height: 22,
                            decoration: BoxDecoration(
                              color: color.withValues(alpha: 0.12),
                              shape: BoxShape.circle,
                              border: Border.all(color: color.withValues(alpha: 0.35), width: 0.8),
                            ),
                            alignment: Alignment.center,
                            child: Icon(iconData, size: 12.5, color: color),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                  const SizedBox(width: 8),
                ],

                // 3. رقم الصفحة وسهم الانتقال الموجه نحو اليسار (<)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '${isAr ? "ص" : "p."} $page',
                      style: const TextStyle(
                        fontSize: 13.0,
                        fontWeight: FontWeight.w500,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    const SizedBox(width: 3),
                    Icon(
                      isAr ? Icons.chevron_left_rounded : Icons.chevron_right_rounded,
                      color: palette.primary,
                      size: 18,
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  // تبويب الصفحات
  Widget _buildPagesTab(AppPalette palette, bool isAr, bool isArabicDigits) {
    final total = _dynamicIndex!.totalPages;

    return GridView.builder(
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 14.0),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 5,
        crossAxisSpacing: 10,
        mainAxisSpacing: 10,
        childAspectRatio: 1.25,
      ),
      itemCount: total,
      itemBuilder: (context, index) {
        final pageNum = index + 1;
        final pageStr = NumberFormatterService.format(pageNum.toString(), isArabicDigits: isArabicDigits);

        return InkWell(
          onTap: () => _openMushafAtPage(pageNum),
          borderRadius: BorderRadius.circular(8),
          child: Container(
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: AppColors.borderLight),
            ),
            child: Text(
              pageStr,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: palette.dark,
              ),
            ),
          ),
        );
      },
    );
  }
}
