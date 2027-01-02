// ============================================================================
// FILE: lib/features/quran/screens/quran_search_screen.dart
// Description: شاشة البحث الفوري في آيات القرآن الكريم مع الانتقال المباشر للآية
// ============================================================================

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/database/quran_db_service.dart';
import '../../../core/services/number_formatter_service.dart';
import '../../settings/providers/settings_provider.dart';
import '../models/quran_surah_index.dart';
import 'mushaf_page_screen.dart';

class QuranSearchScreen extends StatefulWidget {
  final DynamicQuranIndex dynamicIndex;

  const QuranSearchScreen({
    super.key,
    required this.dynamicIndex,
  });

  @override
  State<QuranSearchScreen> createState() => _QuranSearchScreenState();
}

class _QuranSearchScreenState extends State<QuranSearchScreen> {
  final TextEditingController _searchController = TextEditingController();
  Timer? _debounceTimer;

  List<QuranSearchResult> _results = [];
  bool _isSearching = false;
  int _searchGeneration = 0;
  String? _searchError;

  @override
  void dispose() {
    _debounceTimer?.cancel();
    _searchGeneration++;
    _searchController.dispose();
    super.dispose();
  }

  TextDirection _searchTextDirection(String text, bool fallbackIsArabic) {
    if (RegExp(r'[\u0600-\u06FF]').hasMatch(text)) {
      return TextDirection.rtl;
    }
    if (RegExp(r'[A-Za-z]').hasMatch(text)) {
      return TextDirection.ltr;
    }
    return fallbackIsArabic ? TextDirection.rtl : TextDirection.ltr;
  }

  void _onSearchChanged(String query) {
    _debounceTimer?.cancel();
    final generation = ++_searchGeneration;
    final trimmed = query.trim();

    if (trimmed.isEmpty) {
      setState(() {
        _results = [];
        _isSearching = false;
        _searchError = null;
      });
      return;
    }

    setState(() {});
    _debounceTimer = Timer(const Duration(milliseconds: 220), () async {
      if (!mounted || generation != _searchGeneration) return;
      setState(() {
        _isSearching = true;
        _searchError = null;
      });

      try {
        final results = await QuranDbService.instance.searchAyahs(query);
        if (!mounted || generation != _searchGeneration) return;
        setState(() {
          _results = results;
          _isSearching = false;
        });
      } catch (error) {
        if (!mounted || generation != _searchGeneration) return;
        setState(() {
          _results = [];
          _isSearching = false;
          _searchError = error.toString();
        });
      }
    });
  }

  /// فتح السورة والآية المحددة بالبحث بدقة
  void _openAyahResult(QuranSearchResult item) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => MushafPageScreen(
          initialSurahNumber: item.surahNumber,
          initialPage: item.pageNumber,
          initialAyahNumber: item.ayahNumber,
          dynamicIndex: widget.dynamicIndex,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsProvider>();
    final palette = settings.currentPalette;
    final isAr = settings.languageCode == 'ar';
    final isArabicDigits = settings.isArabicDigits;
    final activeFontFamily = QuranDbService.instance.activeRiwayah.fontFamily;

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: AppColors.textPrimary),
          onPressed: () => Navigator.pop(context),
        ),
        title: TextField(
          controller: _searchController,
          autofocus: true,
          textDirection: _searchTextDirection(
            _searchController.text,
            isAr,
          ),
          textAlign: _searchTextDirection(
            _searchController.text,
            isAr,
          ) == TextDirection.rtl
              ? TextAlign.right
              : TextAlign.left,
          style: const TextStyle(
            fontSize: 15.5,
            fontWeight: FontWeight.w600,
            color: AppColors.textPrimary,
          ),
          decoration: InputDecoration(
            hintText: isAr ? 'ابحث في كلمات وآيات القرآن...' : 'Search Quran...',
            hintStyle: const TextStyle(color: AppColors.textMuted, fontSize: 13.5),
            border: InputBorder.none,
          ),
          onChanged: _onSearchChanged,
        ),
        actions: [
          if (_searchController.text.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.close_rounded, color: AppColors.textSecondary, size: 20),
              onPressed: () {
                _searchController.clear();
                _onSearchChanged('');
              },
            ),
        ],
      ),
      body: _buildBody(palette, isAr, isArabicDigits, activeFontFamily),
    );
  }

  Widget _buildBody(
    AppPalette palette,
    bool isAr,
    bool isArabicDigits,
    String fontFamily,
  ) {
    if (_isSearching) {
      return Center(
        child: SizedBox(
          width: 24,
          height: 24,
          child: CircularProgressIndicator(color: palette.primary, strokeWidth: 2),
        ),
      );
    }

    if (_searchController.text.trim().isEmpty) {
      return Center(
        child: Text(
          isAr ? 'اكتب كلمة أو آية للبحث عنها' : 'Type a word or verse to search',
          style: const TextStyle(color: AppColors.textSecondary, fontSize: 13.5),
        ),
      );
    }

    if (_results.isEmpty) {
      return Center(
        child: Text(
          _searchError != null
              ? (isAr ? 'تعذر تنفيذ البحث. حاول مرة أخرى.' : 'Search failed. Please try again.')
              : (isAr ? 'لم يتم العثور على أي نتائج مطابقة' : 'No matching verses found'),
          style: const TextStyle(color: AppColors.textSecondary, fontSize: 13.5),
        ),
      );
    }

    return ListView.separated(
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.symmetric(horizontal: 18.0, vertical: 8.0),
      itemCount: _results.length,
      separatorBuilder: (_, __) => const Divider(height: 1, color: AppColors.borderLight),
      itemBuilder: (context, index) {
        final item = _results[index];
        final cleanText = item.text.replaceAll(RegExp(r'[\{\}\(\)]'), '').trim();
        final surahTitle = isAr ? item.surahNameAr : item.surahNameEn;
        final ayahNumStr = NumberFormatterService.format(
          item.ayahNumber.toString(),
          isArabicDigits: isArabicDigits,
        );
        final pageNumStr = NumberFormatterService.format(
          item.pageNumber.toString(),
          isArabicDigits: isArabicDigits,
        );

        return InkWell(
          onTap: () => _openAyahResult(item),
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 12.0, horizontal: 4.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  cleanText,
                  textAlign: TextAlign.justify,
                  textDirection: TextDirection.rtl,
                  style: TextStyle(
                    fontFamily: fontFamily,
                    fontSize: 18.0,
                    height: 2.0,
                    color: const Color(0xFF1E293B),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  '${isAr ? "سورة" : "Surah"} $surahTitle • ${isAr ? "آية" : "Ayah"} $ayahNumStr • ${isAr ? "صفحة" : "Page"} $pageNumStr',
                  textDirection: isAr ? TextDirection.rtl : TextDirection.ltr,
                  style: const TextStyle(
                    fontSize: 12.0,
                    fontWeight: FontWeight.w500,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
