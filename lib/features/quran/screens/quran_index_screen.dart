// ============================================================================
// FILE: lib/features/quran/screens/quran_index_screen.dart
// Description: شاشة فهرس القرآن الكريم مع عرض اسم الراوي فقط بدون أسهم في العنوان
// وعكس اتجاه سهم الانتقال لصفحة السورة ليكون متناسقاً مع الاتجاه العربي
// ============================================================================

import 'dart:async';
import 'dart:convert';
// This screen still uses the Flutter Material API; migration to the newer
// material_ui package is a separate UI-wide change.
 // ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/database/quran_db_service.dart';
import '../../../core/services/number_formatter_service.dart';
import '../../settings/providers/settings_provider.dart';
import '../models/quran_riwayah_model.dart';
import '../models/quran_surah_index.dart';
import 'mushaf_page_screen.dart';

class QuranIndexScreen extends StatefulWidget {
  const QuranIndexScreen({super.key});

  @override
  State<QuranIndexScreen> createState() => _QuranIndexScreenState();
}

class _QuranIndexScreenState extends State<QuranIndexScreen> {
  final TextEditingController _searchController = TextEditingController();
  Timer? _searchDebounce;
  int _searchGeneration = 0;
  List<QuranSearchResult> _searchResults = [];
  bool _isSearching = false;
  bool _isSearchMode = false;
  int? _expandedSurahNumber;
  bool _showAllExpandedPages = false;

  DynamicQuranIndex? _dynamicIndex;
  bool _isLoading = true;

  // خريطة العلامات المرجعية مجمعة حسب رقم السورة: {surahNumber: [(ayah, type), ...]}
  Map<int, List<({int ayah, AyahBookmarkType type})>> _surahBookmarks = {};

  @override
  void initState() {
    super.initState();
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
  void dispose() {
    _searchDebounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  void _onSearchChanged(String query) {
    _searchDebounce?.cancel();
    final generation = ++_searchGeneration;
    if (query.trim().isEmpty) {
      setState(() {
        _searchResults = [];
        _isSearching = false;
      });
      return;
    }
    _searchDebounce = Timer(const Duration(milliseconds: 220), () async {
      if (!mounted) return;
      setState(() => _isSearching = true);
      try {
        final results = await QuranDbService.instance.searchAyahs(query.trim());
        if (!mounted || generation != _searchGeneration) return;
        setState(() {
          _searchResults = results;
          _isSearching = false;
        });
      } catch (error) {
        if (!mounted || generation != _searchGeneration) return;
        setState(() {
          _searchResults = [];
          _isSearching = false;
        });
      }
    });
  }

  void _closeSearch() {
    _searchDebounce?.cancel();
    _searchGeneration++;
    _searchController.clear();
    setState(() {
      _searchResults = [];
      _isSearching = false;
      _isSearchMode = false;
    });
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
      body: SafeArea(
        child: _isLoading || _dynamicIndex == null
            ? Center(
                child: CircularProgressIndicator(
                  color: palette.primary,
                  strokeWidth: 2,
                ),
              )
            : Column(
                children: [
                  Padding(
                    padding: const EdgeInsetsDirectional.fromSTEB(16, 5, 16, 10),
                    child: _buildToolbar(
                      palette: palette,
                      isAr: isAr,
                      riwayahName: isAr ? activeRiwayah.nameAr : activeRiwayah.nameEn,
                    ),
                  ),
                  Expanded(
                    child: _isSearchMode
                        ? _buildSearchResults(
                            palette,
                            isAr,
                            isArabicDigits,
                            activeRiwayah.fontFamily,
                          )
                        : _buildSurahList(
                            paletteId,
                            palette,
                            isAr,
                            isArabicDigits,
                          ),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _buildToolbar({
    required AppPalette palette,
    required bool isAr,
    required String riwayahName,
  }) {
    final searching = _isSearchMode;
    final actionBackground = palette.primary.withValues(alpha: 0.10);
    return Row(
      children: [
        if (searching)
          Expanded(
            child: TextField(
              controller: _searchController,
              autofocus: true,
              textDirection: isAr ? TextDirection.rtl : TextDirection.ltr,
              textAlign: isAr ? TextAlign.right : TextAlign.left,
              style: const TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w500,
                color: AppColors.textPrimary,
              ),
              decoration: InputDecoration(
                hintText: isAr ? 'ابحث في كلمات وآيات القرآن...' : 'Search Quran...',
                hintStyle: const TextStyle(
                  color: AppColors.textMuted,
                  fontSize: 13,
                ),
                isDense: true,
                border: InputBorder.none,
                contentPadding: const EdgeInsets.symmetric(vertical: 10),
              ),
              onChanged: _onSearchChanged,
            ),
          )
        else
          InkWell(
            onTap: () => _showRiwayahPickerSheet(context, palette, isAr),
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    riwayahName,
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600,
                      color: Theme.of(context).textTheme.bodyLarge?.color ??
                          AppColors.textPrimary,
                    ),
                  ),
                  const SizedBox(width: 5),
                  Icon(Icons.expand_more_rounded, size: 18, color: palette.primary),
                ],
              ),
            ),
          ),
        if (!searching) const Spacer(),
        Container(
          decoration: BoxDecoration(
            color: actionBackground,
            borderRadius: BorderRadius.circular(9),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (searching)
                IconButton(
                  tooltip: isAr ? 'إغلاق البحث' : 'Close search',
                  visualDensity: VisualDensity.compact,
                  onPressed: _closeSearch,
                  icon: Icon(Icons.close_rounded, color: palette.primary, size: 21),
                )
              else ...[
                IconButton(
                  tooltip: isAr ? 'بحث في القرآن' : 'Search Quran',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => setState(() => _isSearchMode = true),
                  icon: Icon(Icons.search_rounded, color: palette.primary, size: 21),
                ),
                IconButton(
                  tooltip: isAr ? 'اختبر نفسي' : 'Self Quiz',
                  visualDensity: VisualDensity.compact,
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
                  icon: SvgPicture.string(
                    '<svg xmlns="http://www.w3.org/2000/svg" width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M9.615 20h-2.615a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2h8a2 2 0 0 1 2 2v8"/><path d="M14 19l2 2l4-4"/><path d="M9 8h4"/><path d="M9 12h2"/></svg>',
                    width: 21,
                    height: 21,
                    colorFilter: ColorFilter.mode(palette.primary, BlendMode.srcIn),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildSearchResults(
    AppPalette palette,
    bool isAr,
    bool isArabicDigits,
    String fontFamily,
  ) {
    if (_isSearching) {
      return Center(
        child: SizedBox(
          width: 23,
          height: 23,
          child: CircularProgressIndicator(color: palette.primary, strokeWidth: 2),
        ),
      );
    }
    if (_searchResults.isEmpty) {
      return Center(
        child: Text(
          _searchController.text.trim().isEmpty
              ? (isAr ? 'اكتب كلمة أو آية للبحث عنها' : 'Type to search')
              : (isAr ? 'لم يتم العثور على نتائج' : 'No results found'),
          style: const TextStyle(color: AppColors.textSecondary, fontSize: 13.5),
        ),
      );
    }
    return ListView.builder(
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsetsDirectional.fromSTEB(18, 4, 18, 16),
      itemCount: _searchResults.length,
      itemBuilder: (context, index) {
        final item = _searchResults[index];
        final text = item.text.replaceAll(RegExp(r'[\{\}\(\)]'), '').trim();
        return InkWell(
          onTap: () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => MushafPageScreen(
                  initialSurahNumber: item.surahNumber,
                  initialPage: item.pageNumber,
                  initialAyahNumber: item.ayahNumber,
                  dynamicIndex: _dynamicIndex!,
                ),
              ),
            );
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 11),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  text,
                  textDirection: TextDirection.rtl,
                  textAlign: TextAlign.justify,
                  style: TextStyle(
                    fontFamily: fontFamily,
                    fontSize: 17,
                    height: 1.9,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '${isAr ? "سورة" : "Surah"} ${isAr ? item.surahNameAr : item.surahNameEn}  •  ${isAr ? "آية" : "Ayah"} ${NumberFormatterService.format(item.ayahNumber.toString(), isArabicDigits: isArabicDigits)}',
                  style: TextStyle(fontSize: 11.5, color: palette.primary),
                ),
              ],
            ),
          ),
        );
      },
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
                                                ? 'سلامة الملفات مفحوصة؛ توافق الخط مع الرواية مؤكد من مالك المشروع'
                                                : 'Files validated; font pairing is owner-attested',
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
                                                    ? 'تم تنزيل ملفات ${riwayah.nameAr} وفحصها بنيوياً؛ اقتران الخط بالرواية معتمد بتأكيد مالك المشروع.'
                                                    : '${riwayah.nameEn} files passed structural checks; font pairing is owner-attested.',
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

  Widget _buildSurahList(
    int paletteId,
    AppPalette palette,
    bool isAr,
    bool isArabicDigits,
  ) {
    final surahs = _dynamicIndex!.surahs;
    return ListView.builder(
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsetsDirectional.fromSTEB(16, 2, 16, 12),
      itemCount: surahs.length,
      itemBuilder: (context, index) {
        final item = surahs[index];
        final expanded = _expandedSurahNumber == item.number;
        final pageCount = item.endPage - item.startPage + 1;
        final pageLabel = NumberFormatterService.format(
          item.startPage.toString(),
          isArabicDigits: isArabicDigits,
        );
        final verseLabel = NumberFormatterService.format(
          item.versesCount.toString(),
          isArabicDigits: isArabicDigits,
        );

        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: InkWell(
                      onTap: () => _openMushafAtSurah(item.number),
                      borderRadius: BorderRadius.circular(8),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 7),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              isAr ? 'سورة ${item.nameAr}' : 'Surah ${item.nameEn}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w600,
                                color: AppColors.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '$verseLabel ${isAr ? "آية" : "verses"}',
                              style: const TextStyle(
                                fontSize: 11,
                                color: AppColors.textMuted,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  InkWell(
                    onTap: () {
                      if (pageCount <= 1) {
                        _openMushafAtSurah(item.number);
                        return;
                      }
                      setState(() {
                        if (expanded) {
                          _expandedSurahNumber = null;
                          _showAllExpandedPages = false;
                        } else {
                          _expandedSurahNumber = item.number;
                          _showAllExpandedPages = false;
                        }
                      });
                    },
                    borderRadius: BorderRadius.circular(30),
                    child: Container(
                      width: 36,
                      height: 36,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: palette.primary.withValues(alpha: 0.12),
                        shape: BoxShape.circle,
                      ),
                      child: Text(
                        pageLabel,
                        style: TextStyle(
                          color: palette.primary,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              if (expanded && pageCount > 1) ...[
                const SizedBox(height: 5),
                _buildSurahPagesGrid(
                  item,
                  pageCount,
                  palette,
                  isArabicDigits,
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _buildSurahPagesGrid(
    DynamicSurahItem surah,
    int pageCount,
    AppPalette palette,
    bool isArabicDigits,
  ) {
    final visibleCount = pageCount > 18 && !_showAllExpandedPages
        ? 17
        : pageCount;
    final remaining = pageCount - visibleCount;
    return Directionality(
      textDirection: Directionality.of(context),
      child: Column(
        children: [
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 6,
              crossAxisSpacing: 8,
              mainAxisSpacing: 7,
              childAspectRatio: 1.45,
            ),
            itemCount: visibleCount,
            itemBuilder: (context, index) {
              final page = surah.startPage + index;
              return InkWell(
                onTap: () => _openMushafAtPage(page),
                borderRadius: BorderRadius.circular(7),
                child: Container(
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: palette.primary.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(7),
                  ),
                  child: Text(
                    NumberFormatterService.format(
                      page.toString(),
                      isArabicDigits: isArabicDigits,
                    ),
                    style: TextStyle(
                      color: palette.primary,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              );
            },
          ),
          if (remaining > 0)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                onPressed: () => setState(() => _showAllExpandedPages = true),
                style: TextButton.styleFrom(
                  foregroundColor: palette.primary,
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
                child: Text(
                  '+${NumberFormatterService.format(remaining.toString(), isArabicDigits: isArabicDigits)}',
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
