import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/constants/app_colors.dart';
import '../../settings/providers/settings_provider.dart';
import '../data/notes_repository.dart';
import '../models/note_page.dart';
import '../models/note_page_collection_entry.dart';
import 'note_markdown_editor_screen.dart';

import 'package:observant/features/notes/services/note_log_service.dart';

/// The remaining notes explore destination is search only. Favorites, pinned,
/// archived, and trash collection screens are intentionally no longer exposed.
enum NotesExploreMode { search }

class NotesExploreScreen extends StatefulWidget {
  const NotesExploreScreen({
    super.key,
    required this.mode,
    this.categoryId,
    this.categoryLabel,
    this.embedded = false,
    this.searchController,
    this.searchQuery = '',
  });

  final NotesExploreMode mode;
  final String? categoryId;
  final String? categoryLabel;
  final bool embedded;
  final TextEditingController? searchController;
  final String searchQuery;

  @override
  State<NotesExploreScreen> createState() => _NotesExploreScreenState();
}

class _NotesExploreScreenState extends State<NotesExploreScreen> {
  final NotesRepository _repository = NotesRepository();
  late final TextEditingController _searchController;
  bool _ownsSearchController = false;
  final ScrollController _scrollController = ScrollController();
  Timer? _searchDebounce;

  static const int _pageSize = 50;
  List<NotePageCollectionEntry> _entries = const [];
  bool _isLoading = false;
  bool _isLoadingMore = false;
  bool _hasMore = true;
  int _loadGeneration = 0;
  String? _loadError;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _searchController = widget.searchController ?? TextEditingController();
    _ownsSearchController = widget.searchController == null;
    _query = widget.searchQuery.trim();
    _scrollController.addListener(_onScroll);
    if (_query.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _loadEntries(showLoading: false);
      });
    }
  }

  @override
  void didUpdateWidget(covariant NotesExploreScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.searchQuery != oldWidget.searchQuery) {
      _onSearchChanged(widget.searchQuery);
    }
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _scrollController
      ..removeListener(_onScroll)
      ..dispose();
    if (_ownsSearchController) _searchController.dispose();
    super.dispose();
  }

  String _t(String ar, String en, bool isArabic) => isArabic ? ar : en;

  Future<void> _loadEntries({bool showLoading = true}) async {
    if (_query.isEmpty) return;
    final generation = ++_loadGeneration;
    if (mounted) {
      setState(() {
        if (showLoading) _isLoading = true;
        _isLoadingMore = false;
        _hasMore = true;
        _loadError = null;
      });
    }

    try {
      final entries = await _repository.searchPageEntries(
        _query,
        categoryId: widget.categoryId,
        limit: _pageSize,
        offset: 0,
      );
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _entries = entries;
        _hasMore = entries.length == _pageSize;
        _isLoading = false;
        _isLoadingMore = false;
        _loadError = null;
      });
    } catch (error, stackTrace) {
      NoteLogService.instance.recordCaught(
        scope: 'notes.screens.notes_explore_screen',
        error: error,
        stackTrace: stackTrace,
      );
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _loadError = error.toString();
        _isLoading = false;
        _isLoadingMore = false;
        _hasMore = false;
      });
    }
  }

  Future<void> _loadMore() async {
    if (_query.isEmpty || _isLoading || _isLoadingMore || !_hasMore) return;
    if (_searchDebounce?.isActive ?? false) return;

    final generation = _loadGeneration;
    setState(() => _isLoadingMore = true);
    try {
      final nextEntries = await _repository.searchPageEntries(
        _query,
        categoryId: widget.categoryId,
        limit: _pageSize,
        offset: _entries.length,
      );
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _entries = [..._entries, ...nextEntries];
        _hasMore = nextEntries.length == _pageSize;
        _isLoadingMore = false;
      });
    } catch (error, stackTrace) {
      NoteLogService.instance.recordCaught(
        scope: 'notes.screens.notes_explore_screen',
        error: error,
        stackTrace: stackTrace,
      );
      if (!mounted || generation != _loadGeneration) return;
      setState(() => _isLoadingMore = false);
      _showMessage(error.toString());
    }
  }

  void _onScroll() {
    if (_scrollController.hasClients &&
        _scrollController.position.extentAfter < 420) {
      _loadMore();
    }
  }

  void _onSearchChanged(String value) {
    final normalized = value.trim();
    _searchDebounce?.cancel();
    setState(() {
      _query = normalized;
      _entries = const [];
      _loadError = null;
      _isLoading = normalized.isNotEmpty;
      _isLoadingMore = false;
      _hasMore = true;
    });
    _loadGeneration++;
    if (normalized.isEmpty) return;
    _searchDebounce = Timer(const Duration(milliseconds: 320), () {
      if (mounted) _loadEntries(showLoading: false);
    });
  }

  ({int start, int end})? _findCurrentSourceRange(String markdown) {
    final terms = _query
        .split(RegExp(r'\s+'))
        .where((term) => term.isNotEmpty);
    Match? first;
    for (final term in terms) {
      final match = RegExp(
        RegExp.escape(term),
        caseSensitive: false,
        unicode: true,
      ).firstMatch(markdown);
      if (match != null && (first == null || match.start < first.start)) {
        first = match;
      }
    }
    return first == null ? null : (start: first.start, end: first.end);
  }

  Future<void> _openPage(NotePageCollectionEntry entry) async {
    final page = entry.page;
    // Search results can become stale while the list remains open. Always
    // resolve the current page and category before entering the editor.
    final currentPage = await _repository.getPageById(page.id);
    if (!mounted) return;
    if (currentPage == null ||
        currentPage.deletedAt != null ||
        currentPage.isArchived) {
      _showMessage(
        _t(
          'هذه الملاحظة لم تعد متاحة.',
          'This note is no longer available.',
          context.read<SettingsProvider>().languageCode == 'ar',
        ),
      );
      return;
    }
    final category = await _repository.getCategoryById(currentPage.categoryId);
    if (!mounted) return;
    if (category == null || category.isArchived) {
      _showMessage(
        _t(
          'القسم المرتبط بهذه الصفحة غير متاح حاليًا.',
          'The section for this page is not currently available.',
          context.read<SettingsProvider>().languageCode == 'ar',
        ),
      );
      return;
    }

    try {
      await _repository.markPageOpened(currentPage.id);
    } catch (error, stackTrace) {
      NoteLogService.instance.recordCaught(
        scope: 'notes.screens.notes_explore_screen',
        error: error,
        stackTrace: stackTrace,
      );
      // Opening a page should not depend on the last-opened timestamp.
    }

    if (!mounted) return;
    final sourceRange = entry.sourceContentVersion == currentPage.contentVersion &&
            entry.sourceRangeStart != null &&
            entry.sourceRangeEnd != null
        ? (
            start: entry.sourceRangeStart!,
            end: entry.sourceRangeEnd!,
          )
        : _findCurrentSourceRange(currentPage.contentMd);
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        settings: RouteSettings(name: '/notes/page/${currentPage.id}'),
        builder: (_) => NoteMarkdownEditorScreen(
          category: category,
          page: currentPage,
          initialSearchQuery: _query,
          initialSourceRangeStart: sourceRange?.start,
          initialSourceRangeEnd: sourceRange?.end,
          initialSourceContentVersion: currentPage.contentVersion,
        ),
      ),
    );
    if (saved == true && mounted) {
      await _loadEntries(showLoading: false);
    }
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  String _pageTitle(NotePage page, bool isArabic) {
    final title = page.title.trim();
    if (title.isNotEmpty) return title;
    if (page.entryDate != null) {
      final date = MaterialLocalizations.of(context)
          .formatShortDate(page.entryDate!);
      return _t('مدونة يوم $date', 'Journal entry · $date', isArabic);
    }
    return _t('صفحة بدون عنوان', 'Untitled page', isArabic);
  }

  String _dateLabel(NotePage page) {
    return MaterialLocalizations.of(context).formatMediumDate(page.updatedAt);
  }

  Widget _buildSearchField(Color accent, bool isArabic) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 8, 18, 12),
      child: TextField(
        controller: _searchController,
        autofocus: true,
        textInputAction: TextInputAction.search,
        onChanged: _onSearchChanged,
        decoration: InputDecoration(
          hintText: _t(
            'ابحث في العناوين والمحتوى...',
            'Search titles and content...',
            isArabic,
          ),
          prefixIcon: const Icon(Icons.search_rounded),
          suffixIcon: _searchController.text.isEmpty
              ? null
              : IconButton(
                  tooltip: _t('مسح البحث', 'Clear search', isArabic),
                  onPressed: () {
                    _searchController.clear();
                    _onSearchChanged('');
                  },
                  icon: const Icon(Icons.close_rounded),
                ),
          filled: true,
          fillColor: Colors.white.withValues(alpha: .94),
          contentPadding: const EdgeInsets.symmetric(
            vertical: 13,
            horizontal: 14,
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: BorderSide(
              color: AppColors.borderLight.withValues(alpha: .8),
            ),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: BorderSide(
              color: AppColors.borderLight.withValues(alpha: .8),
            ),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: BorderSide(
              color: accent.withValues(alpha: .7),
              width: 1.3,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyState(bool isArabic, Color accent) {
    final message = _query.isEmpty
        ? _t(
            'اكتب كلمة للبحث داخل ملاحظاتك.',
            'Enter a word to search your notes.',
            isArabic,
          )
        : _t(
            'لم نعثر على ملاحظات مطابقة.',
            'No matching notes were found.',
            isArabic,
          );
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(32, 58, 32, 30),
      children: [
        Icon(
          Icons.search_off_rounded,
          size: 48,
          color: accent.withValues(alpha: .72),
        ),
        const SizedBox(height: 14),
        Text(
          _query.isEmpty
              ? _t(
                  'ابحث عن فكرة احتفظت بها',
                  'Find an idea you saved',
                  isArabic,
                )
              : _t('لا توجد نتائج مطابقة', 'No matching results', isArabic),
          textAlign: TextAlign.center,
          style: const TextStyle(
            color: AppColors.textPrimary,
            fontSize: 15,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          message,
          textAlign: TextAlign.center,
          style: const TextStyle(
            color: AppColors.textSecondary,
            fontSize: 12,
            height: 1.55,
          ),
        ),
      ],
    );
  }


  Widget _buildResultsContent(Color accent, bool isArabic) {
    return _isLoading
                  ? Center(
                      child: CircularProgressIndicator(color: accent),
                    )
                  : _loadError != null
                  ? ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.all(28),
                      children: [
                        const Icon(
                          Icons.error_outline_rounded,
                          color: AppColors.errorRed,
                          size: 42,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          _t(
                            'تعذر تحميل الملاحظات',
                            'Could not load notes',
                            isArabic,
                          ),
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: AppColors.textPrimary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          _loadError!,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: AppColors.textSecondary,
                            fontSize: 11,
                          ),
                        ),
                        const SizedBox(height: 14),
                        Center(
                          child: FilledButton.icon(
                            onPressed: _loadEntries,
                            icon: const Icon(Icons.refresh_rounded),
                            label: Text(
                              _t('إعادة المحاولة', 'Retry', isArabic),
                            ),
                          ),
                        ),
                      ],
                    )
                  : _entries.isEmpty
                  ? _buildEmptyState(isArabic, accent)
                  : RefreshIndicator(
                      onRefresh: () => _loadEntries(),
                      color: accent,
                      child: ListView.builder(
                        controller: _scrollController,
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: EdgeInsets.fromLTRB(
                          18,
                          3,
                          18,
                          widget.embedded ? 96 : 28,
                        ),
                        itemCount: _entries.length + (_hasMore ? 1 : 0),
                        itemBuilder: (context, index) {
                          if (index >= _entries.length) {
                            return Padding(
                              padding: const EdgeInsets.symmetric(vertical: 18),
                              child: Center(
                                child: _isLoadingMore
                                    ? const SizedBox(
                                        width: 22,
                                        height: 22,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : Text(
                                        _t(
                                          'جارٍ تحميل المزيد...',
                                          'Scroll to load more...',
                                          isArabic,
                                        ),
                                        style: const TextStyle(
                                          color: AppColors.textMuted,
                                          fontSize: 11,
                                        ),
                                      ),
                              ),
                            );
                          }
                          final entry = _entries[index];
                          return _SearchResultRow(
                            key: ValueKey(entry.page.id),
                            entry: entry,
                            title: _pageTitle(entry.page, isArabic),
                            dateLabel: _dateLabel(entry.page),
                            accent: Color(
                              entry.categoryColorValue ??
                                  const Color(0xFF668274).toARGB32(),
                            ),
                            onTap: () => _openPage(entry),
                          );
                        },
                      ),
                    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsProvider>();
    final palette = settings.currentPalette;
    final isArabic = settings.languageCode == 'ar';
    final foreground = settings.appBackgroundTextColor;

    if (widget.embedded) {
      return SafeArea(
        top: false,
        child: _buildResultsContent(palette.primary, isArabic),
      );
    }

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        centerTitle: true,
        title: Text(
          widget.categoryLabel == null
              ? _t('البحث في الملاحظات', 'Search notes', isArabic)
              : _t('البحث داخل القسم', 'Search this section', isArabic),
          style: TextStyle(
            color: foreground,
            fontSize: 15,
            fontWeight: FontWeight.w700,
          ),
        ),
        leading: IconButton(
          tooltip: _t('رجوع', 'Back', isArabic),
          onPressed: () => Navigator.maybePop(context),
          icon: Icon(
            isArabic ? Icons.arrow_forward_rounded : Icons.arrow_back_rounded,
            color: foreground,
          ),
        ),
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            _buildSearchField(palette.primary, isArabic),
            Expanded(
              child: _buildResultsContent(palette.primary, isArabic),
            ),
          ],
        ),
      ),
    );
  }
}

class _SearchResultRow extends StatelessWidget {
  const _SearchResultRow({
    super.key,
    required this.entry,
    required this.title,
    required this.dateLabel,
    required this.accent,
    required this.onTap,
  });

  final NotePageCollectionEntry entry;
  final String title;
  final String dateLabel;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final coverPath = entry.page.coverLocalPath;
    final coverFile = coverPath == null ? null : File(coverPath);
    final hasCover = coverFile != null && coverFile.existsSync();

    return Container(
      margin: const EdgeInsets.only(bottom: 11),
      child: Material(
        color: Colors.white.withValues(alpha: .96),
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(18),
          child: Container(
            constraints: const BoxConstraints(minHeight: 90),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: AppColors.borderLight.withValues(alpha: .9),
              ),
            ),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(13),
                  child: SizedBox(
                    width: 58,
                    height: 64,
                    child: hasCover
                        ? Image.file(
                            coverFile,
                            fit: BoxFit.cover,
                            cacheWidth: 180,
                            cacheHeight: 190,
                            errorBuilder: (_, __, ___) => Icon(
                              Icons.article_outlined,
                              color: accent,
                              size: 25,
                            ),
                          )
                        : ColoredBox(
                            color: accent.withValues(alpha: .11),
                            child: Icon(
                              entry.page.entryDate != null
                                  ? Icons.edit_calendar_outlined
                                  : Icons.article_outlined,
                              color: accent,
                              size: 25,
                            ),
                          ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: AppColors.textPrimary,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        entry.categoryName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: accent,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (entry.preview.trim().isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          entry.preview.trim(),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: AppColors.textSecondary,
                            fontSize: 11.5,
                            height: 1.4,
                          ),
                        ),
                      ],
                      const SizedBox(height: 5),
                      Text(
                        dateLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: AppColors.textMuted,
                          fontSize: 10,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
