import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../../core/constants/app_colors.dart';
import '../../../core/services/number_formatter_service.dart';
import '../../settings/providers/settings_provider.dart';
import '../models/dhikr_model.dart';
import '../services/dhikr_service.dart';
import '../widgets/dhikr_search_delegate.dart';
import 'dhikr_detail_screen.dart';

class MuslimLifeCategoriesScreen extends StatefulWidget {
  const MuslimLifeCategoriesScreen({super.key});

  @override
  State<MuslimLifeCategoriesScreen> createState() => _MuslimLifeCategoriesScreenState();
}

class _MuslimLifeCategoriesScreenState extends State<MuslimLifeCategoriesScreen> {
  bool _isLoading = true;
  String? _errorMessage;
  Map<String, List<DhikrItem>> _groupedCategories = {};

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData({bool clearCache = false}) async {
    if (mounted) {
      setState(() {
        _isLoading = true;
        _errorMessage = null;
      });
    }

    if (clearCache) {
      DhikrService.instance.clearCache();
    }

    try {
      final data = await DhikrService.instance.getDhikrsGroupedByCategory();
      if (mounted) {
        setState(() {
          _groupedCategories = data;
          _isLoading = false;
          if (data.isEmpty) {
            _errorMessage = 'لم يتم العثور على أي أذكار في ملف البيانات.';
          }
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _errorMessage = 'حدث خطأ أثناء قراءة ملف الأذكار: $e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsProvider>();
    final palette = settings.currentPalette;
    final isAr = settings.languageCode == 'ar';
    final isArabicDigits = settings.isArabicDigits;

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: settings.appBackgroundTextColor,
        elevation: 0,
        centerTitle: true,
        title: Text(
          isAr ? 'حياة المسلم' : 'Muslim Life',
          style: TextStyle(
            color: settings.appBackgroundTextColor,
            fontSize: 18.5,
            fontWeight: FontWeight.w600,
          ),
        ),
        leading: IconButton(
          icon: Icon(Icons.arrow_back, color: settings.appBackgroundTextColor),
          onPressed: () => Navigator.pop(context),
        ),
        actions: [
          // أيقونة البحث الفوري
          IconButton(
            icon: Icon(Icons.search_rounded, color: palette.primary, size: 23),
            tooltip: isAr ? 'بحث في الأذكار' : 'Search',
            onPressed: () {
              showSearch(
                context: context,
                delegate: DhikrSearchDelegate(
                  palette: palette,
                  isAr: isAr,
                  isArabicDigits: isArabicDigits,
                ),
              );
            },
          ),

          // أيقونة "اختبر نفسي"
          IconButton(
            icon: Icon(Icons.quiz_outlined, color: palette.primary, size: 22),
            tooltip: isAr ? 'اختبر نفسي' : 'Self Quiz',
            onPressed: () {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(isAr ? 'ميزة اختبار الحفظ قادمة قريباً إن شاء الله' : 'Quiz feature coming soon'),
                  duration: const Duration(seconds: 1),
                  behavior: SnackBarBehavior.floating,
                ),
              );
            },
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: _buildBody(palette, isAr, isArabicDigits),
    );
  }

  Widget _buildBody(AppPalette palette, bool isAr, bool isArabicDigits) {
    if (_isLoading) {
      return Center(
        child: CircularProgressIndicator(color: palette.primary),
      );
    }

    if (_errorMessage != null || _groupedCategories.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: palette.lightContainer,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.menu_book_outlined,
                  size: 40,
                  color: palette.primary,
                ),
              ),
              const SizedBox(height: 16),
              Text(
                _errorMessage ?? (isAr ? 'لا توجد بيانات متاحة حالياً' : 'No data available'),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w500,
                  color: AppColors.textPrimary,
                ),
              ),
              const SizedBox(height: 16),
              ElevatedButton.icon(
                onPressed: () => _loadData(clearCache: true),
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: Text(isAr ? 'إعادة المحاولة' : 'Retry'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: palette.primary,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  elevation: 0,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return RefreshIndicator(
      color: palette.primary,
      onRefresh: () => _loadData(clearCache: true),
      child: ListView.separated(
        physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
        padding: const EdgeInsets.symmetric(horizontal: 18.0, vertical: 8.0),
        itemCount: _groupedCategories.length,
        separatorBuilder: (_, __) => const Divider(height: 1, color: AppColors.borderLight),
        itemBuilder: (context, index) {
          final rawCategoryKey = _groupedCategories.keys.elementAt(index);
          final items = _groupedCategories[rawCategoryKey]!;

          // استخراج الاسم المترجم بناءً على لغة التطبيق الحالية
          final String displayCategoryTitle = isAr
              ? (items.first.category.isNotEmpty ? items.first.category : rawCategoryKey)
              : (items.first.categoryEn.isNotEmpty ? items.first.categoryEn : items.first.category);

          final countText = NumberFormatterService.format(
            items.length.toString(),
            isArabicDigits: isArabicDigits,
          );

          return InkWell(
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => DhikrDetailScreen(
                    categoryTitle: displayCategoryTitle,
                    dhikrs: items,
                  ),
                ),
              );
            },
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 14.0, horizontal: 8.0),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      displayCategoryTitle,
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w500,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
                    decoration: BoxDecoration(
                      color: palette.lightContainer,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      '$countText ${isAr ? "ذكر" : "items"}',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: palette.primary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Icon(
                    isAr ? Icons.chevron_right_rounded : Icons.chevron_right_rounded,
                    color: palette.primary,
                    size: 22,
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
