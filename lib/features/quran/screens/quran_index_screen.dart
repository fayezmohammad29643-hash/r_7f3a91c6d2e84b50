// ============================================================================
// FILE: lib/features/quran/screens/quran_index_screen.dart
// Description: شاشة فهرس القرآن الكريم مع عرض اسم الراوي فقط بدون أسهم في العنوان
// وعكس اتجاه سهم الانتقال لصفحة السورة ليكون متناسقاً مع الاتجاه العربي
// ============================================================================

import 'dart:async';
// This screen still uses the Flutter Material API; migration to the newer
// material_ui package is a separate UI-wide change.
 // ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:provider/provider.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/database/quran_db_service.dart';
import '../../../core/database/ayah_mapping_service.dart';
import '../../../core/database/quran_reading_state.dart';
import '../../../core/services/number_formatter_service.dart';
import '../../settings/providers/settings_provider.dart';
import '../models/quran_page_layout_model.dart';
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
  String? _searchError;
  bool _isSearchMode = false;
  int? _expandedSurahNumber;
  bool _showAllExpandedPages = false;

  DynamicQuranIndex? _dynamicIndex;
  bool _isLoading = true;
  Map<int, int> _surahBookmarks = {};

  @override
  void initState() {
    super.initState();
    _loadIndexData();
  }

  Future<void> _loadSavedBookmarks({bool validateAgainstDatabase=false}) async {
    try {
      final active=QuranDbService.instance.activeRiwayah.id;
      final markers=await QuranReadingStateRepository.loadReadingMarkers();
      final visible=<int,int>{};
      for(final marker in markers) {
        final candidates=<int>{};
        if(marker.originRiwayahId==active)candidates.add(marker.originAyahNumber);
        else {
          var refs=marker.hafsAyahs;
          if(refs.isEmpty) {
            final forward=await AyahMappingService.instance.resolveHafsAyahs(riwayahId:marker.originRiwayahId,surahNumber:marker.surahNumber,ayahNumber:marker.originAyahNumber);
            if(forward.isResolved) {
              refs=forward.hafsAyahs;
              await QuranReadingStateRepository.saveReadingMarker(QuranReadingMarker(markerId:marker.markerId,surahNumber:marker.surahNumber,originRiwayahId:marker.originRiwayahId,originAyahNumber:marker.originAyahNumber,hafsAyahs:refs,mappingToken:forward.cacheToken));
            }
          }
          for(final ref in refs) {
            final reverse=await AyahMappingService.instance.resolveSourceAyahsFromHafs(riwayahId:active,surahNumber:marker.surahNumber,hafsAyahNumber:ref);
            if(reverse.isResolved)candidates.addAll(reverse.ayahs);
          }
        }
        if(candidates.isEmpty)continue;
        final sorted=candidates.toList()..sort();
        if(validateAgainstDatabase) {
          final rows=await QuranDbService.instance.getAyahsBySurah(marker.surahNumber);
          if(rows.isNotEmpty) {
            final valid=sorted.where((n)=>rows.any((a)=>a.ayahNumber==n)).toList();
            if(valid.isNotEmpty)visible[marker.surahNumber]=valid.first;
          } else {
            visible[marker.surahNumber]=sorted.first;
          }
        } else visible[marker.surahNumber]=sorted.first;
      }
      if(mounted)setState(()=>_surahBookmarks=visible);
    } catch(e){debugPrint('Unable to restore Quran reading bookmarks in index: $e');}
  }

  Future<void> _loadIndexData() async {
    setState(() => _isLoading = true);
    try {
      // Core text/font/mapping readiness gates opening the index. The layout
      // package resumes independently in the background after the index loads.
      await QuranDbService.instance.initActiveRiwayah();
      final index = await QuranDbService.instance.loadDynamicIndex();
      final activeId = QuranDbService.instance.activeRiwayah.id;
      if (!mounted) return;
      // Resume missing layout pages after process restart. The index is usable
      // immediately; this job is intentionally not awaited.
      unawaited(
        QuranLayoutService.instance
            .downloadAllRiwayahLayouts(activeId)
            .catchError((error) {
          debugPrint('Layout resume after index load failed: ' + error.toString());
          return const QuranLayoutDownloadResult(
            processedPages: 0,
            availablePages: 0,
            failedPages: [],
            cancelled: false,
          );
        }),
      );
      setState(() {
        _dynamicIndex = index;
        _isLoading = false;
      });
      unawaited(_loadSavedBookmarks(validateAgainstDatabase: true));
    } catch (error, stackTrace) {
      debugPrint('Failed to load Quran index: $error\\n$stackTrace');
      if (!mounted) return;
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('تعذر فتح فهرس المصحف؛ تحقق من قاعدة الرواية ثم أعد المحاولة.'),
        ),
      );
    }
  }

  Future<bool> _changeRiwayah(QuranRiwayah riwayah) async {
    final databaseService = QuranDbService.instance;
    if (mounted) setState(() => _isLoading = true);
    try {
      // Only database/font/mapping readiness gates activation. Layouts are
      // deliberately independent and continue in the background.
      final newIndex = await databaseService.switchRiwayah(riwayah);
      // Start the full pack even if the picker is disposed while core resources
      // finish downloading; page downloads are owned by the service.
      unawaited(
        QuranLayoutService.instance
            .downloadAllRiwayahLayouts(riwayah.id)
            .catchError((error) {
          debugPrint('Background layout download failed for ' + riwayah.id + ': ' + error.toString());
          return const QuranLayoutDownloadResult(
            processedPages: 0,
            availablePages: 0,
            failedPages: [],
            cancelled: false,
          );
        }),
      );
      if (!mounted) return false;
      setState(() {
        _dynamicIndex = newIndex;
        _isLoading = false;
      });
      unawaited(_loadSavedBookmarks(validateAgainstDatabase: true));
      return true;
    } catch (error, stackTrace) {
      debugPrint('Failed to switch Quran riwayah: ' + error.toString() + '\n' + stackTrace.toString());
      if (!mounted) return false;
      setState(() => _isLoading = false);
      final progress = databaseService.downloadProgressFor(riwayah.id).value;
      if (progress.status != QuranResourceDownloadStatus.paused) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('تعذر تجهيز موارد الرواية؛ بقي المصحف على حالته السابقة.'),
          ),
        );
      }
      return false;
    }
  }

  Future<void> _resumeAndActivateRiwayah(
    QuranRiwayah riwayah,
    BuildContext sheetContext,
  ) async {
    final resumed = await QuranDbService.instance.resumeRiwayahDownload(riwayah);
    if (!mounted || !resumed) return;
    final activated = await _changeRiwayah(riwayah);
    if (activated && sheetContext.mounted) Navigator.pop(sheetContext);
  }

  Widget _buildRiwayahDownloadControl({
    required QuranRiwayah riwayah,
    required bool isDownloaded,
    required bool isAr,
    required AppPalette palette,
  }) {
    return ValueListenableBuilder<QuranResourceDownloadProgress>(
      valueListenable: QuranDbService.instance.downloadProgressFor(riwayah.id),
      builder: (context, progress, _) {
        final isDownloading =
            progress.status == QuranResourceDownloadStatus.downloading;
        final isPaused =
            progress.status == QuranResourceDownloadStatus.paused;
        final isPreparing =
            progress.status == QuranResourceDownloadStatus.preparing;
        final isFailed =
            progress.status == QuranResourceDownloadStatus.failed;
        final isReady = isDownloaded ||
            progress.status == QuranResourceDownloadStatus.complete;
        final icon = isDownloading
            ? Icons.close_rounded
            : isPaused
                ? Icons.play_arrow_rounded
                : isPreparing
                    ? Icons.sync_rounded
                    : isFailed
                    ? Icons.refresh_rounded
                    : isReady
                        ? Icons.check_circle_rounded
                        : Icons.cloud_download_outlined;
        final tooltip = isDownloading
            ? (isAr ? 'إيقاف مؤقت' : 'Pause download')
            : isPaused
                ? (isAr ? 'استئناف التنزيل' : 'Resume download')
                : isPreparing
                    ? (isAr ? 'جارٍ تجهيز ملف المطابقة' : 'Preparing Ayah Mapping')
                    : isFailed
                    ? (isAr ? 'إعادة المحاولة' : 'Retry download')
                    : (isAr ? 'تنزيل موارد الرواية' : 'Download edition resources');

        return SizedBox(
          width: 42,
          height: 42,
          child: Stack(
            alignment: Alignment.center,
            children: [
              if (isDownloading || isPaused || isPreparing || isFailed)
                SizedBox(
                  width: 38,
                  height: 38,
                  child: CircularProgressIndicator(
                    value: isDownloading
                        ? progress.fraction
                        : (progress.fraction ?? 0),
                    strokeWidth: 2.6,
                    color: palette.primary,
                    backgroundColor: AppColors.borderLight,
                  ),
                ),
              IconButton(
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                tooltip: tooltip,
                icon: Icon(icon, color: palette.primary, size: 20),
                onPressed: isDownloading
                    ? () {
                        QuranDbService.instance.pauseRiwayahDownload(riwayah.id);
                      }
                    : isPreparing
                        ? null
                        : isPaused
                        ? () => unawaited(_resumeAndActivateRiwayah(riwayah, context))
                        : () => unawaited(_changeRiwayah(riwayah)),
              ),
            ],
          ),
        );
      },
    );
  }
  /// فتح المصحف مباشرة برقم السورة المحددة.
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
    ).then((_) => _loadSavedBookmarks(validateAgainstDatabase: true));
  }

  /// فتح المصحف عند آية بعلامتها المرجعية مع إعادة تحديث العلامات عند العودة.
  Future<void> _openMushafAtSpecificAyah(int surahNumber, int ayahNumber) async {
    if (_dynamicIndex == null) return;
    HapticFeedback.lightImpact();

    int? targetPage;
    try {
      final ayahs = await QuranDbService.instance.getAyahsBySurah(surahNumber);
      if (ayahs.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('تعذر التحقق من موضع العلامة في قاعدة الرواية الحالية.')),
          );
        }
        return;
      }
      final match = ayahs.where((ayah) => ayah.ayahNumber == ayahNumber).firstOrNull;
      if (match == null) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('موضع العلامة غير موجود في الرواية الحالية.')),
          );
        }
        return;
      }
      targetPage = match.pageNumber;
    } catch (error) {
      debugPrint('Unable to resolve bookmark page $surahNumber:$ayahNumber: $error');
      return;
    }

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
    ).then((_) => _loadSavedBookmarks(validateAgainstDatabase: true));
  }

  /// فتح المصحف برقم الصفحة عند اختيارها من تبويب الصفحات.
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
    ).then((_) => _loadSavedBookmarks(validateAgainstDatabase: true));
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
        _searchError = null;
      });
      return;
    }
    _searchDebounce = Timer(const Duration(milliseconds: 220), () async {
      if (!mounted) return;
      setState(() {
        _isSearching = true;
        _searchError = null;
      });
      try {
        final results = await QuranDbService.instance.searchAyahs(query.trim());
        if (!mounted || generation != _searchGeneration) return;
        setState(() {
          _searchResults = results;
          _isSearching = false;
          _searchError = null;
        });
      } catch (error) {
        if (!mounted || generation != _searchGeneration) return;
        setState(() {
          _searchResults = [];
          _isSearching = false;
          _searchError = error.toString();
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
      _searchError = null;
      _isSearchMode = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsProvider>();
    final palette = settings.currentPalette;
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
              : (_searchError != null
                  ? (isAr ? 'تعذر تنفيذ البحث. حاول مرة أخرى.' : 'Search failed. Please try again.')
                  : (isAr ? 'لم يتم العثور على نتائج' : 'No results found')),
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
            ).then((_) => _loadSavedBookmarks(validateAgainstDatabase: true));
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

            return Directionality(
              textDirection:
                  isAr ? TextDirection.rtl : TextDirection.ltr,
              child: SafeArea(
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

                      return FutureBuilder<bool>(
                        future: QuranDbService.instance.isRiwayahDownloaded(riwayah),
                        builder: (context, snap) {
                          final isDownloaded = snap.data ?? false;

                          return InkWell(
                            onTap: isSelected
                                ? null
                                : () async {
                                    final activated = await _changeRiwayah(riwayah);
                                    if (activated && ctx.mounted) Navigator.pop(ctx);
                                    setSheetState(() {});
                                  },
                            borderRadius: BorderRadius.circular(8),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 10.0, horizontal: 6.0),
                              child: Row(
                                textDirection:
                                    isAr ? TextDirection.rtl : TextDirection.ltr,
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          isAr ? riwayah.nameAr : riwayah.nameEn,
                                          textAlign:
                                              isAr ? TextAlign.right : TextAlign.left,
                                          style: TextStyle(
                                            fontSize: 14.5,
                                            fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                                            color: isSelected ? palette.primary : AppColors.textPrimary,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          (isAr ? 'عن القارئ: ' : 'Reader: ') +
                                              (isAr ? riwayah.readerNameAr : riwayah.readerNameEn),
                                          textAlign:
                                              isAr ? TextAlign.right : TextAlign.left,
                                          style: const TextStyle(
                                            fontSize: 12.0,
                                            color: AppColors.textSecondary,
                                          ),
                                        ),
                                        ValueListenableBuilder<QuranResourceDownloadProgress>(
                                          valueListenable: QuranDbService.instance.downloadProgressFor(riwayah.id),
                                          builder: (context, progress, _) {
                                            final isReady = isDownloaded ||
                                                progress.status ==
                                                    QuranResourceDownloadStatus.complete;
                                            final hasNoActivity =
                                                progress.status ==
                                                    QuranResourceDownloadStatus.idle;
                                            if (isReady || hasNoActivity) {
                                              return const SizedBox.shrink();
                                            }

                                            final label =
                                                progress.status ==
                                                        QuranResourceDownloadStatus.downloading
                                                    ? ((isAr ? 'جارٍ تنزيل ' : 'Downloading ') +
                                                        (progress.currentFile ??
                                                            (isAr ? 'الموارد' : 'resources')))
                                                    : progress.status ==
                                                            QuranResourceDownloadStatus.preparing
                                                        ? (isAr
                                                            ? 'جارٍ تجهيز ملف المطابقة'
                                                            : 'Preparing ayah mapping')
                                                        : progress.status ==
                                                                QuranResourceDownloadStatus.paused
                                                            ? (isAr
                                                                ? 'التنزيل متوقف مؤقتاً'
                                                                : 'Download paused')
                                                            : (isAr
                                                                ? 'تعذر التنزيل؛ اضغط لإعادة المحاولة'
                                                                : 'Download failed; tap to retry');
                                            return Padding(
                                              padding: const EdgeInsets.only(top: 2),
                                              child: Text(
                                                label,
                                                textAlign: isAr
                                                    ? TextAlign.right
                                                    : TextAlign.left,
                                                style: const TextStyle(
                                                  fontSize: 10.5,
                                                  color: AppColors.textSecondary,
                                                ),
                                              ),
                                            );
                                          },
                                        ),
                                      ],
                                    ),
                                  ),
                                  if (isSelected)
                                    Icon(Icons.check_rounded, color: palette.primary, size: 20)
                                  else
                                    _buildRiwayahDownloadControl(
                                      riwayah: riwayah,
                                      isDownloaded: isDownloaded,
                                      isAr: isAr,
                                      palette: palette,
                                    ),
                                ],
                              ),
                            ),
                          );
                        },
                      );
                    })
                  ],
                ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildSurahBookmarkIcon({
    required int surahNumber,
    required int ayahNumber,
    required AppPalette palette,
    required bool isAr,
  }) {
    final color = palette.primary;
    return Tooltip(
      message: '${isAr ? "موضع استكمال القراءة" : "Reading position"} • $ayahNumber',
      child: InkWell(
        onTap: () => _openMushafAtSpecificAyah(surahNumber, ayahNumber),
        borderRadius: BorderRadius.circular(12),
        child: Container(
          width: 22,
          height: 22,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.12),
            shape: BoxShape.circle,
            border: Border.all(
              color: color.withValues(alpha: 0.35),
              width: 0.8,
            ),
          ),
          child: Icon(Icons.bookmark_rounded, size: 12.5, color: color),
        ),
      ),
    );
  }

  Widget _buildSurahList(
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
        final surahBookmark = _surahBookmarks[item.number];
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
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    isAr ? 'سورة ${item.nameAr}' : 'Surah ${item.nameEn}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w600,
                                      color: AppColors.textPrimary,
                                    ),
                                  ),
                                ),
                                if (surahBookmark != null) ...[
                                  const SizedBox(width: 6),
                                  _buildSurahBookmarkIcon(
                                    surahNumber: item.number,
                                    ayahNumber: surahBookmark,
                                    palette: palette,
                                    isAr: isAr,
                                  ),
                                ],
                              ],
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
