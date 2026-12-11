// ============================================================================
// FILE: lib/features/quran/screens/e3rab_management_screen.dart
// Description: إدارة كتب إعراب القرآن وتنزيلها وتفعيلها عند الحاجة.
// ============================================================================

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/database/quranpedia_e3rab_service.dart';
import '../../settings/providers/settings_provider.dart';

class E3rabManagementScreen extends StatefulWidget {
  const E3rabManagementScreen({super.key});

  @override
  State<E3rabManagementScreen> createState() => _E3rabManagementScreenState();
}

class _E3rabManagementScreenState extends State<E3rabManagementScreen> {
  final QuranpediaE3rabService _service = QuranpediaE3rabService.instance;
  final Map<String, bool> _downloadedStatus = {};
  bool _isLoadingBooks = true;

  @override
  void initState() {
    super.initState();
    _loadInitialStatus();
  }

  Future<void> _loadInitialStatus() async {
    await _service.init();
    for (final book in QuranpediaE3rabBook.allBooks) {
      _downloadedStatus[book.id] = await _service.isBookDownloaded(book.id);
    }
    if (mounted) setState(() => _isLoadingBooks = false);
  }

  Future<void> _downloadBook(QuranpediaE3rabBook book) async {
    HapticFeedback.lightImpact();
    setState(() {});
    final success = await _service.downloadBook(
      book.id,
      onProgress: (_) {
        if (mounted) setState(() {});
      },
    );

    if (!mounted) return;
    setState(() => _downloadedStatus[book.id] = success);
    if (success) {
      HapticFeedback.selectionClick();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            context.read<SettingsProvider>().languageCode == 'ar'
                ? 'تم تنزيل ${book.name}. اضغط + لإضافته إلى الكتب النشطة.'
                : '${book.name} downloaded. Tap + to activate it.',
          ),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 3),
        ),
      );
      return;
    }

    final isAr = context.read<SettingsProvider>().languageCode == 'ar';
    final detail = _service.lastDownloadError?.trim();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          '${isAr ? 'تعذر تنزيل' : 'Could not download'} ${book.name}.\n'
          '${detail == null || detail.isEmpty ? (isAr ? 'لم تتوفر تفاصيل إضافية.' : 'No additional details.') : detail}',
        ),
        duration: const Duration(seconds: 4),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _activateBook(QuranpediaE3rabBook book) async {
    HapticFeedback.lightImpact();
    await _service.activateBook(book.id);
    if (mounted) setState(() {});
  }

  Future<void> _deactivateBook(QuranpediaE3rabBook book) async {
    HapticFeedback.lightImpact();
    await _service.deactivateBook(book.id);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsProvider>();
    final palette = settings.currentPalette;
    final isAr = settings.languageCode == 'ar';

    final activeBooks = _service.activeBookIds
        .map(QuranpediaE3rabBook.findById)
        .whereType<QuranpediaE3rabBook>()
        .toList();

    final inactiveBooks = QuranpediaE3rabBook.allBooks
        .where((book) => !_service.isBookActive(book.id))
        .toList()
      ..sort((a, b) {
        final aDownloaded = _downloadedStatus[a.id] ?? false;
        final bDownloaded = _downloadedStatus[b.id] ?? false;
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
          isAr ? 'إدارة كتب الإعراب' : 'Manage Grammar Books',
          style: TextStyle(
            color: settings.appBackgroundTextColor,
            fontSize: 18,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
      body: _isLoadingBooks
          ? Center(
              child: CircularProgressIndicator(color: palette.primary, strokeWidth: 2),
            )
          : CustomScrollView(
              physics: const BouncingScrollPhysics(),
              slivers: [
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(18, 14, 18, 8),
                    child: Text(
                      isAr ? 'كتب الإعراب النشطة' : 'Active Grammar Books',
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.bold,
                        color: palette.primary,
                      ),
                    ),
                  ),
                ),
                if (activeBooks.isEmpty)
                  SliverToBoxAdapter(
                    child: Container(
                      margin: const EdgeInsets.symmetric(horizontal: 18, vertical: 2),
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: palette.lightContainer.withValues(alpha: 0.30),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: AppColors.borderLight),
                      ),
                      child: Text(
                        isAr
                            ? 'لا توجد كتب إعراب نشطة حالياً. نزّل كتاباً من القائمة أدناه، ثم اضغط علامة + لإضافته إلى ملحقات الآية.'
                            : 'No grammar books are active. Download a book below, then tap + to add it to the verse attachments.',
                        textAlign: TextAlign.start,
                        style: const TextStyle(
                          fontSize: 13,
                          height: 1.6,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ),
                  )
                else
                  SliverReorderableList(
                    itemCount: activeBooks.length,
                    onReorderItem: (oldIndex, newIndex) async {
                      await _service.reorderActiveBooks(oldIndex, newIndex);
                      if (mounted) setState(() {});
                    },
                    onReorderStart: (_) => HapticFeedback.mediumImpact(),
                    itemBuilder: (context, index) {
                      final book = activeBooks[index];
                      return _buildActiveRow(
                        key: ValueKey('active_${book.id}'),
                        book: book,
                        index: index,
                        palette: palette,
                        isAr: isAr,
                      );
                    },
                  ),
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                    child: Divider(height: 1, color: AppColors.borderLight),
                  ),
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(18, 4, 18, 6),
                    child: Text(
                      isAr ? 'كتب الإعراب المتاحة' : 'Available Grammar Books',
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
                      return _buildInactiveRow(
                        book: book,
                        isDownloaded: _downloadedStatus[book.id] ?? false,
                        isDownloading: _service.isDownloading(book.id),
                        progress: _service.getDownloadProgress(book.id),
                        palette: palette,
                        isAr: isAr,
                      );
                    },
                    childCount: inactiveBooks.length,
                  ),
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 10, 20, 6),
                    child: Text(
                      isAr
                          ? 'مصدر قواعد البيانات: الموسوعة القرآنية Quranpedia.net، إصدار 2026-08-10. وتتضمن البيانات مصادر من Quranic Arabic Corpus (https://corpus.quran.com) وQuranic Treebank (NoorBayan).'
                          : 'Database source: Quranpedia.net, dump version 2026-08-10. The data includes material from the Quranic Arabic Corpus (https://corpus.quran.com) and Quranic Treebank (NoorBayan).',
                      textAlign: TextAlign.start,
                      style: const TextStyle(
                        fontSize: 10.5,
                        height: 1.55,
                        color: AppColors.textMuted,
                      ),
                    ),
                  ),
                ),
                const SliverToBoxAdapter(child: SizedBox(height: 24)),
              ],
            ),
    );
  }

  Widget _buildActiveRow({
    required Key key,
    required QuranpediaE3rabBook book,
    required int index,
    required AppPalette palette,
    required bool isAr,
  }) {
    return Container(
      key: key,
      margin: const EdgeInsets.symmetric(horizontal: 18, vertical: 2),
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(8),
        border: const Border(
          bottom: BorderSide(color: Color(0xFFF1F5F9), width: 0.8),
        ),
      ),
      child: Row(
        children: [
          ReorderableDelayedDragStartListener(
            index: index,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              child: Icon(
                Icons.drag_handle_rounded,
                color: palette.dark.withValues(alpha: 0.65),
                size: 22,
              ),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(child: _bookLabels(book, isAr)),
          IconButton(
            icon: const Icon(Icons.remove_circle_outline_rounded, color: Color(0xFFEF4444), size: 22),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(),
            tooltip: isAr ? 'إزالة من الكتب النشطة' : 'Deactivate book',
            onPressed: () => _deactivateBook(book),
          ),
        ],
      ),
    );
  }

  Widget _buildInactiveRow({
    required QuranpediaE3rabBook book,
    required bool isDownloaded,
    required bool isDownloading,
    required double? progress,
    required AppPalette palette,
    required bool isAr,
  }) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 18, vertical: 1),
      padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 6),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Color(0xFFF1F5F9), width: 0.8)),
      ),
      child: Row(
        children: [
          Expanded(child: _bookLabels(book, isAr)),
          const SizedBox(width: 8),
          if (isDownloading)
            SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(
                value: progress != null && progress > 0 ? progress : null,
                strokeWidth: 2.2,
                color: palette.primary,
              ),
            )
          else if (isDownloaded)
            IconButton(
              icon: const Icon(Icons.add_circle_outline_rounded, color: Color(0xFF10B981), size: 22),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(),
              tooltip: isAr ? 'إضافة إلى الكتب النشطة' : 'Activate book',
              onPressed: () => _activateBook(book),
            )
          else
            IconButton(
              icon: Icon(Icons.download_rounded, color: palette.primary, size: 21),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(),
              tooltip: isAr ? 'تنزيل الكتاب' : 'Download book',
              onPressed: () => _downloadBook(book),
            ),
        ],
      ),
    );
  }

  Widget _bookLabels(QuranpediaE3rabBook book, bool isAr) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          book.name,
          style: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: AppColors.textPrimary,
          ),
        ),
        if (book.author.isNotEmpty) ...[
          const SizedBox(height: 2),
          Text(
            book.author,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 11.5, color: AppColors.textMuted),
          ),
        ],
      ],
    );
  }
}
