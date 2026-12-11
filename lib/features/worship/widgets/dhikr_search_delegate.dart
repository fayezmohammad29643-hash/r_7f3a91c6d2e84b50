import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../settings/providers/settings_provider.dart';
import '../../../core/constants/app_colors.dart';
import '../../../core/services/number_formatter_service.dart';
import '../models/dhikr_model.dart';
import '../screens/dhikr_detail_screen.dart';
import '../services/dhikr_service.dart';

/// واجهة بحث سريعة ومسطحة تدعم اللغتين العربية والإنجليزية في نصوص وعناوين النتائج
class DhikrSearchDelegate extends SearchDelegate<DhikrItem?> {
  final AppPalette palette;
  final bool isAr;
  final bool isArabicDigits;

  DhikrSearchDelegate({
    required this.palette,
    required this.isAr,
    required this.isArabicDigits,
  }) : super(
          searchFieldLabel: isAr
              ? 'ابحث في نصوص الأذكار والتصنيفات...'
              : 'Search adhkar and categories...',
          searchFieldStyle: const TextStyle(
            fontSize: 14.5,
            color: AppColors.textPrimary,
          ),
        );

  @override
  ThemeData appBarTheme(BuildContext context) {
    final theme = Theme.of(context);
    final settings = context.watch<SettingsProvider>();
    return theme.copyWith(
      appBarTheme: AppBarTheme(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        foregroundColor: settings.appBackgroundTextColor,
        elevation: 0,
        iconTheme: IconThemeData(color: settings.appBackgroundTextColor),
        titleTextStyle: TextStyle(
          color: settings.appBackgroundTextColor,
          fontSize: 16,
          fontWeight: FontWeight.bold,
        ),
      ),
      inputDecorationTheme: const InputDecorationTheme(
        border: InputBorder.none,
        hintStyle: TextStyle(color: AppColors.textMuted, fontSize: 14),
      ),
    );
  }

  @override
  List<Widget>? buildActions(BuildContext context) {
    return [
      if (query.isNotEmpty)
        IconButton(
          icon: const Icon(Icons.clear_rounded, size: 20, color: AppColors.textSecondary),
          onPressed: () {
            query = '';
            showSuggestions(context);
          },
        ),
    ];
  }

  @override
  Widget? buildLeading(BuildContext context) {
    return IconButton(
      icon: Icon(
        isAr ? Icons.arrow_forward_rounded : Icons.arrow_back_rounded,
        color: AppColors.textPrimary,
        size: 22,
      ),
      onPressed: () => close(context, null),
    );
  }

  @override
  Widget buildResults(BuildContext context) {
    return _buildSearchResults(context);
  }

  @override
  Widget buildSuggestions(BuildContext context) {
    return _buildSearchResults(context);
  }

  Widget _buildSearchResults(BuildContext context) {
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      return Center(
        child: Text(
          isAr ? 'اكتب كلمة للبحث في الأذكار' : 'Type to search adhkar',
          style: const TextStyle(fontSize: 13.5, color: AppColors.textSecondary),
        ),
      );
    }

    return FutureBuilder<List<DhikrItem>>(
      future: DhikrService.instance.searchDhikrs(trimmed),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return Center(child: CircularProgressIndicator(color: palette.primary));
        }

        final results = snapshot.data ?? [];
        if (results.isEmpty) {
          return Center(
            child: Text(
              isAr ? 'لم يتم العثور على نتائج مطابقة' : 'No matching results found',
              style: const TextStyle(fontSize: 13.5, color: AppColors.textSecondary),
            ),
          );
        }

        return ListView.separated(
          padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
          itemCount: results.length,
          separatorBuilder: (_, __) => const Divider(height: 1, color: AppColors.borderLight),
          itemBuilder: (context, index) {
            final dhikr = results[index];

            // 1. تحديد اسم التصنيف المترجم
            final String categoryTitle = isAr
                ? (dhikr.category.isNotEmpty ? dhikr.category : 'عام')
                : (dhikr.categoryEn.isNotEmpty ? dhikr.categoryEn : (dhikr.category.isNotEmpty ? dhikr.category : 'General'));

            // 2. تحديد نص الذكر (إنجليزي أو عربي حسب لغة التطبيق)
            final String previewText = isAr
                ? dhikr.zekr
                : (dhikr.translation.isNotEmpty ? dhikr.translation : dhikr.zekr);

            final countStr = NumberFormatterService.format(
              dhikr.count.toString(),
              isArabicDigits: isArabicDigits,
            );

            return InkWell(
              onTap: () {
                close(context, dhikr);
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => DhikrDetailScreen(
                      categoryTitle: categoryTitle,
                      dhikrs: [dhikr],
                    ),
                  ),
                );
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 12.0, horizontal: 6.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(
                            color: palette.lightContainer,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            categoryTitle,
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.bold,
                              color: palette.primary,
                            ),
                          ),
                        ),
                        const Spacer(),
                        Text(
                          '$countStr ${isAr ? "مرة" : "x"}',
                          style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      previewText,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      textDirection: isAr ? TextDirection.rtl : TextDirection.ltr,
                      textAlign: isAr ? TextAlign.right : TextAlign.left,
                      style: TextStyle(
                        fontSize: 14.5,
                        height: 1.55,
                        fontWeight: FontWeight.w500,
                        color: AppColors.textPrimary,
                        fontFamily: 'PlaypenSansArabic',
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
}
