// ============================================================================
// FILE: lib/features/quran/screens/tafsir_management_screen.dart
// Description: شاشة إدارة كتب التفسير بنمط Obsidian مع إبقاء الكتاب المحمل
// في صدارة قائمة المزيد بانتظار ضغط زر الإضافة (⊕) ومنع النقل التلقائي
// ============================================================================

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/database/quranpedia_tafsir_service.dart';
import '../../settings/providers/settings_provider.dart';
import '../models/quranpedia_tafsir_book.dart';

class TafsirManagementScreen extends StatefulWidget {
  const TafsirManagementScreen({super.key});

  @override
  State<TafsirManagementScreen> createState() => _TafsirManagementScreenState();
}

class _TafsirManagementScreenState extends State<TafsirManagementScreen> {
  final QuranpediaTafsirService _service = QuranpediaTafsirService.instance;
  final Map<int, bool> _downloadedStatusCache = {};

  @override
  void initState() {
    super.initState();
    _loadInitialStatus();
  }

  Future<void> _loadInitialStatus() async {
    await _service.init();
    for (final book in QuranpediaTafsirBook.allBooks) {
      final downloaded = await _service.isBookDownloaded(book.id);
      _downloadedStatusCache[book.id] = downloaded;
    }
    if (mounted) setState(() {});
  }

  Future<void> _handleDownload(QuranpediaTafsirBook book) async {
    HapticFeedback.lightImpact();
    setState(() {});

    final ok = await _service.downloadBook(
      book.id,
      onProgress: (_) {
        if (mounted) setState(() {});
      },
    );

    if (mounted) {
      setState(() {
        _downloadedStatusCache[book.id] = ok;
      });

      if (ok) {
        // إبقاء الكتاب في قائمة المزيد ليتصدرها دون نقله تلقائياً للنشطة
        HapticFeedback.selectionClick();
        setState(() {});
      } else {
        final isAr = context.read<SettingsProvider>().languageCode == 'ar';
        final error = _service.lastDownloadError?.trim();
        final detail = (error == null || error.isEmpty)
            ? (isAr
                ? 'لم تتوفر تفاصيل إضافية عن الخطأ.'
                : 'No additional error details were provided.')
            : error;
        final message = isAr
            ? 'تعذر تنزيل ${book.name}.\n$detail'
            : 'Could not download ${book.name}.\n$detail';

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(message),
            duration: const Duration(seconds: 4),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  Future<void> _handleDeactivate(QuranpediaTafsirBook book) async {
    if (_service.activeBookIds.length <= 1) {
      HapticFeedback.selectionClick();
      final isAr = context.read<SettingsProvider>().languageCode == 'ar';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isAr
                ? 'يجب أن يبقى كتاب تفسير نشط واحد على الأقل في القائمة'
                : 'At least one active tafsir book must remain',
          ),
          duration: const Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    HapticFeedback.lightImpact();
    await _service.deactivateBook(book.id);
    setState(() {});
  }

  Future<void> _handleActivate(QuranpediaTafsirBook book) async {
    HapticFeedback.lightImpact();
    await _service.activateBook(book.id);
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsProvider>();
    final palette = settings.currentPalette;
    final isAr = settings.languageCode == 'ar';

    // 1. تجميع الكتب النشطة حسب الترتيب المحفوظ
    final List<QuranpediaTafsirBook> activeBooks = [];
    for (final id in _service.activeBookIds) {
      final book = QuranpediaTafsirBook.findById(id);
      if (book != null) {
        activeBooks.add(book);
      }
    }

    // 2. تجميع الكتب الخاملة مع فرز الكتب المحمّلة لتتصدر القائمة في الأعلى
    final List<QuranpediaTafsirBook> inactiveBooks = QuranpediaTafsirBook.allBooks
        .where((b) => !_service.isBookActive(b.id))
        .toList()
      ..sort((a, b) {
        final aDownloaded = _downloadedStatusCache[a.id] ?? false;
        final bDownloaded = _downloadedStatusCache[b.id] ?? false;
        if (aDownloaded && !bDownloaded) return -1;
        if (!aDownloaded && bDownloaded) return 1;
        return 0;
      });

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
          isAr ? 'إدارة كتب التفسير' : 'Manage Tafsirs',
          style: TextStyle(
            color: settings.appBackgroundTextColor,
            fontSize: 18,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
      body: CustomScrollView(
        physics: const BouncingScrollPhysics(),
        slivers: [
          // -----------------------------------------------------------------
          // 1. ترويسة كتب التفسير النشطة
          // -----------------------------------------------------------------
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18.0, 14.0, 18.0, 6.0),
              child: Text(
                isAr ? 'كتب التفسير النشطة' : 'Active Tafsirs',
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.bold,
                  color: palette.primary,
                ),
              ),
            ),
          ),

          // قائمة الكتب النشطة القابلة لإعادة الترتيب بالسحب والإفلات بنمط Obsidian
          SliverReorderableList(
            itemCount: activeBooks.length,
            onReorderStart: (index) {
              HapticFeedback.mediumImpact();
            },
            onReorderEnd: (index) {
              HapticFeedback.selectionClick();
            },
            proxyDecorator: (Widget child, int index, Animation<double> animation) {
              return AnimatedBuilder(
                animation: animation,
                builder: (context, _) {
                  final anim = Curves.easeInOutCubic.transform(animation.value);
                  return Material(
                    color: Colors.transparent,
                    elevation: 0,
                    child: Container(
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: palette.primary,
                          width: 1.5,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: palette.primary.withValues(alpha: 0.18 * anim),
                            blurRadius: 14 * anim,
                            offset: Offset(0, 4 * anim),
                          ),
                        ],
                      ),
                      child: child,
                    ),
                  );
                },
              );
            },
            onReorderItem: (oldIndex, newIndex) async {
              await _service.reorderActiveBooks(oldIndex, newIndex);
              if (mounted) setState(() {});
            },
            itemBuilder: (context, index) {
              final book = activeBooks[index];
              return _buildActiveBookRow(
                key: ValueKey(book.id),
                book: book,
                index: index,
                palette: palette,
              );
            },
          ),

          // -----------------------------------------------------------------
          // 2. ترويسة وقائمة الكتب المتاحة (تتصدرها الكتب المحمّلة محلياً)
          // -----------------------------------------------------------------
          if (inactiveBooks.isNotEmpty) ...[
            const SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: 18.0, vertical: 8.0),
                child: Divider(height: 1, color: AppColors.borderLight),
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18.0, 12.0, 18.0, 6.0),
                child: Text(
                  isAr ? 'المزيد من كتب التفسير' : 'Available Tafsirs',
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.bold,
                    color: palette.primary,
                  ),
                ),
              ),
            ),
            SliverList(
              delegate: SliverChildBuilderDelegate(
                (context, index) {
                  final book = inactiveBooks[index];
                  final isDownloaded = _downloadedStatusCache[book.id] ?? false;
                  final isDownloading = _service.isDownloading(book.id);
                  final progress = _service.getDownloadProgress(book.id);

                  return _buildInactiveBookRow(
                    book: book,
                    isDownloaded: isDownloaded,
                    isDownloading: isDownloading,
                    progress: progress,
                    palette: palette,
                  );
                },
                childCount: inactiveBooks.length,
              ),
            ),
          ],

          const SliverToBoxAdapter(
            child: SizedBox(height: 32),
          ),
        ],
      ),
    );
  }

  /// بناء سطر الكتاب النشط
  Widget _buildActiveBookRow({
    required Key key,
    required QuranpediaTafsirBook book,
    required int index,
    required AppPalette palette,
  }) {
    return Container(
      key: key,
      margin: const EdgeInsets.symmetric(horizontal: 18.0, vertical: 2.0),
      padding: const EdgeInsets.symmetric(vertical: 8.0, horizontal: 4.0),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(8),
        border: const Border(
          bottom: BorderSide(color: Color(0xFFF1F5F9), width: 0.8),
        ),
      ),
      child: Row(
        children: [
          // مقبض السحب الرأسي بالضغط المطول واهتزاز البداية
          ReorderableDelayedDragStartListener(
            index: index,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8.0, vertical: 6.0),
              child: Icon(
                Icons.drag_handle_rounded,
                color: palette.dark.withValues(alpha: 0.65),
                size: 22,
              ),
            ),
          ),

          const SizedBox(width: 8),

          // اسم الكتاب
          Expanded(
            child: Text(
              book.name,
              style: const TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.bold,
                color: AppColors.textPrimary,
              ),
            ),
          ),

          const SizedBox(width: 8),

          // زر التعطيل (⊖)
          IconButton(
            icon: const Icon(
              Icons.remove_circle_outline_rounded,
              color: Color(0xFFEF4444),
              size: 22,
            ),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(),
            tooltip: 'تعطيل الكتاب',
            onPressed: () => _handleDeactivate(book),
          ),
        ],
      ),
    );
  }

  /// بناء سطر الكتاب الخامل:
  /// يظهر زر الزائد (⊕) إذا كان الكتاب محمّلاً، أو زر التنزيل إذا لم يكن محمّلاً بعد
  Widget _buildInactiveBookRow({
    required QuranpediaTafsirBook book,
    required bool isDownloaded,
    required bool isDownloading,
    required double? progress,
    required AppPalette palette,
  }) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 18.0, vertical: 1.0),
      padding: const EdgeInsets.symmetric(vertical: 10.0, horizontal: 6.0),
      decoration: const BoxDecoration(
        color: Colors.transparent,
        border: Border(bottom: BorderSide(color: Color(0xFFF1F5F9), width: 0.8)),
      ),
      child: Row(
        children: [
          // اسم الكتاب
          Expanded(
            child: Text(
              book.name,
              style: const TextStyle(
                fontSize: 14.0,
                fontWeight: FontWeight.w500,
                color: AppColors.textPrimary,
              ),
            ),
          ),

          const SizedBox(width: 8),

          // الإجراء: مؤشر التحميل، أو زر الإضافة (⊕) إن كان محملاً، أو زر التنزيل
          if (isDownloading)
            SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(
                value: (progress != null && progress > 0) ? progress : null,
                strokeWidth: 2.2,
                color: palette.primary,
              ),
            )
          else if (isDownloaded)
            IconButton(
              icon: const Icon(
                Icons.add_circle_outline_rounded,
                color: Color(0xFF10B981),
                size: 22,
              ),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(),
              tooltip: 'إضافة للكتب النشطة',
              onPressed: () => _handleActivate(book),
            )
          else
            IconButton(
              icon: Icon(
                Icons.download_rounded,
                color: palette.primary,
                size: 21,
              ),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(),
              tooltip: 'تنزيل الكتاب',
              onPressed: () => _handleDownload(book),
            ),
        ],
      ),
    );
  }
}
