import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';

import '../../../core/constants/app_colors.dart';
import '../../settings/providers/settings_provider.dart';
import '../../settings/screens/settings_hub_screen.dart';
import '../data/notes_repository.dart';
import '../models/note_category.dart';
import '../models/note_page.dart';
import '../models/note_page_collection_entry.dart';
import '../widgets/note_category_editor_sheet.dart';
import '../widgets/note_archive_view_banner.dart';

import 'package:observant/features/schedule/widgets/swipe_action_card.dart';

import 'note_category_screen.dart';
import 'note_markdown_editor_screen.dart';
import 'note_knowledge_graph_screen.dart';
import 'notes_logs_screen.dart';
import '../services/note_log_service.dart';

/// The single notes library shared by Observant.
/// Categories use long-press editing and horizontal archive/delete gestures.
class NotesLibraryScreen extends StatefulWidget {
  const NotesLibraryScreen({super.key});

  @override
  State<NotesLibraryScreen> createState() => _NotesLibraryScreenState();
}

class _NotesLibraryScreenState extends State<NotesLibraryScreen> {
  final NotesRepository _repository = NotesRepository();
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  final ScrollController _searchScrollController = ScrollController();
  Timer? _searchDebounce;
  static const int _searchPageSize = 50;
  List<NotePageCollectionEntry> _searchEntries = const [];
  bool _isSearchLoading = false;
  bool _isSearchLoadingMore = false;
  bool _hasMoreSearchEntries = false;
  int _searchGeneration = 0;
  String? _searchError;
  String _searchQuery = '';
  bool _isActionsMenuExpanded = false;
  List<NoteCategory> _categories = const [];
  double _archivePullDistance = 0;
  bool _isLoading = true;
  bool _isSearchExpanded = false;
  bool _showArchived = false;
  String? _loadError;

  @override
  void initState() {
    super.initState();
    _loadCategories();
    _searchScrollController.addListener(_onSearchScroll);
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchGeneration++;
    _searchScrollController
      ..removeListener(_onSearchScroll)
      ..dispose();
    _searchController.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  Future<void> _loadCategories({bool showLoading = true}) async {
    if (showLoading && mounted) {
      setState(() {
        _isLoading = true;
        _loadError = null;
      });
    }
    try {
      await _repository.initialize();
      final categories = await _repository.getCategories(includeArchived: true);
      NoteLogService.instance.log(
        level: 'debug',
        scope: 'notes_library',
        event: 'categories_loaded',
        message: 'The notes library categories were loaded.',
        metadata: {'category_count': categories.length},
      );
      if (!mounted) return;
      setState(() {
        _categories = categories;
        _isLoading = false;
        _loadError = null;
      });
    } catch (error, stackTrace) {
      NoteLogService.instance.recordCaught(
        scope: 'notes.screens.notes_library_screen',
        error: error,
        stackTrace: stackTrace,
      );
      if (!mounted) return;
      setState(() {
        _loadError = error.toString();
        _isLoading = false;
      });
    }
  }

  String _t(String ar, String en, bool isArabic) => isArabic ? ar : en;

  void _toggleSearch() {
    final opening = !_isSearchExpanded;
    _searchDebounce?.cancel();
    _searchGeneration++;
    setState(() {
      _isSearchExpanded = opening;
      _isActionsMenuExpanded = false;
      _searchEntries = const [];
      _searchQuery = '';
      _searchError = null;
      _isSearchLoading = false;
      _isSearchLoadingMore = false;
      _hasMoreSearchEntries = false;
      if (!opening) _searchController.clear();
    });
    if (opening) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _searchFocusNode.requestFocus();
      });
    } else {
      _searchFocusNode.unfocus();
    }
  }

  void _onSearchChanged(String value) {
    final query = value.trim().replaceAll(RegExp(r'\s+'), ' ');
    _searchDebounce?.cancel();
    _searchGeneration++;
    setState(() {
      _searchQuery = query;
      _searchEntries = const [];
      _searchError = null;
      _isSearchLoading = query.isNotEmpty;
      _isSearchLoadingMore = false;
      _hasMoreSearchEntries = query.isNotEmpty;
    });
    if (query.isEmpty) return;
    _searchDebounce = Timer(const Duration(milliseconds: 320), () {
      if (mounted) _loadSearchEntries(showLoading: false);
    });
  }

  Future<void> _loadSearchEntries({bool showLoading = true}) async {
    if (_searchQuery.isEmpty) return;
    final generation = ++_searchGeneration;
    if (mounted)
      setState(() {
        if (showLoading) _isSearchLoading = true;
        _isSearchLoadingMore = false;
        _hasMoreSearchEntries = true;
        _searchError = null;
      });
    try {
      final entries = await _repository.searchPageEntries(
        _searchQuery,
        limit: _searchPageSize,
        offset: 0,
      );
      if (!mounted || generation != _searchGeneration) return;
      setState(() {
        _searchEntries = entries;
        _hasMoreSearchEntries = entries.length == _searchPageSize;
        _isSearchLoading = false;
        _isSearchLoadingMore = false;
        _searchError = null;
      });
    } catch (error, stackTrace) {
      NoteLogService.instance.recordCaught(
        scope: 'notes.screens.notes_library_search',
        error: error,
        stackTrace: stackTrace,
      );
      if (!mounted || generation != _searchGeneration) return;
      setState(() {
        _searchError = error.toString();
        _isSearchLoading = false;
        _isSearchLoadingMore = false;
        _hasMoreSearchEntries = false;
      });
    }
  }

  Future<void> _loadMoreSearchEntries() async {
    if (_searchQuery.isEmpty ||
        _isSearchLoading ||
        _isSearchLoadingMore ||
        !_hasMoreSearchEntries ||
        (_searchDebounce?.isActive ?? false))
      return;
    final generation = _searchGeneration;
    setState(() => _isSearchLoadingMore = true);
    try {
      final next = await _repository.searchPageEntries(
        _searchQuery,
        limit: _searchPageSize,
        offset: _searchEntries.length,
      );
      if (!mounted || generation != _searchGeneration) return;
      setState(() {
        _searchEntries = [..._searchEntries, ...next];
        _hasMoreSearchEntries = next.length == _searchPageSize;
        _isSearchLoadingMore = false;
      });
    } catch (error, stackTrace) {
      NoteLogService.instance.recordCaught(
        scope: 'notes.screens.notes_library_search',
        error: error,
        stackTrace: stackTrace,
      );
      if (!mounted || generation != _searchGeneration) return;
      setState(() => _isSearchLoadingMore = false);
      _showMessage(error.toString());
    }
  }

  void _onSearchScroll() {
    if (_searchScrollController.hasClients &&
        _searchScrollController.position.extentAfter < 420)
      _loadMoreSearchEntries();
  }

  Future<void> _openSearchResult(NotePage page) async {
    final currentPage = await _repository.getPageById(page.id);
    if (!mounted) return;
    final isArabic = context.read<SettingsProvider>().languageCode == 'ar';
    if (currentPage == null ||
        currentPage.deletedAt != null ||
        currentPage.isArchived) {
      _showMessage(
        _t(
          'هذه الملاحظة لم تعد متاحة.',
          'This note is no longer available.',
          isArabic,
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
          'The section for this note is not currently available.',
          isArabic,
        ),
      );
      return;
    }
    try {
      await _repository.markPageOpened(currentPage.id);
    } catch (error, stackTrace) {
      NoteLogService.instance.recordCaught(
        scope: 'notes.screens.notes_library_search',
        error: error,
        stackTrace: stackTrace,
      );
    }
    if (!mounted) return;
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        settings: RouteSettings(name: '/notes/page/' + currentPage.id),
        builder: (_) =>
            NoteMarkdownEditorScreen(category: category, page: currentPage),
      ),
    );
    if (saved == true && mounted && _searchQuery.isNotEmpty)
      await _loadSearchEntries(showLoading: false);
  }

  String _searchResultTitle(NotePage page, bool isArabic) {
    final title = page.title.trim();
    if (title.isNotEmpty) return title;
    if (page.entryDate != null) {
      final date = MaterialLocalizations.of(context)
          .formatShortDate(page.entryDate!);
      return _t('مدونة يوم $date', 'Journal entry · $date', isArabic);
    }
    return _t('صفحة بدون عنوان', 'Untitled page', isArabic);
  }

  Future<void> _createCategory({
    required Color accentColor,
    required bool isArabic,
  }) async {
    final draft = await NoteCategoryEditorSheet.show(
      context,
      accentColor: accentColor,
      isArabic: isArabic,
    );
    if (draft == null || !mounted) return;
    try {
      await _repository.createCategory(
        name: draft.name,
        description: draft.description,
        coverLocalPath: draft.coverLocalPath,
        iconCodePoint: draft.iconCodePoint,
        colorValue: draft.colorValue,
      );
      await _loadCategories();
    } catch (error, stackTrace) {
      NoteLogService.instance.recordCaught(
        scope: 'notes.screens.notes_library_screen',
        error: error,
        stackTrace: stackTrace,
      );
      await _deleteUnattachedCover(draft.coverLocalPath);
      _showMessage(error.toString());
    }
  }

  Future<void> _editCategory({
    required NoteCategory category,
    required Color accentColor,
    required bool isArabic,
  }) async {
    final draft = await NoteCategoryEditorSheet.show(
      context,
      category: category,
      accentColor: accentColor,
      isArabic: isArabic,
    );
    if (draft == null || !mounted) return;

    final coverChanged = draft.coverLocalPath != category.coverLocalPath;
    final updatedCategory = category.copyWith(
      name: draft.name,
      description: draft.description,
      clearDescription: draft.description == null,
      coverLocalPath: draft.coverLocalPath,
      clearCoverLocalPath: draft.coverLocalPath == null,
      iconCodePoint: draft.iconCodePoint,
      colorValue: draft.colorValue,
      updatedAt: DateTime.now(),
    );

    try {
      await _repository.updateCategory(updatedCategory);
      await _loadCategories();
    } catch (error, stackTrace) {
      NoteLogService.instance.recordCaught(
        scope: 'notes.screens.notes_library_screen',
        error: error,
        stackTrace: stackTrace,
      );
      if (coverChanged) await _deleteUnattachedCover(draft.coverLocalPath);
      _showMessage(error.toString());
    }
  }

  Future<void> _deleteUnattachedCover(String? path) async {
    if (path == null) return;
    try {
      final documents = await getApplicationDocumentsDirectory();
      final managedDirectory = p.join(
        documents.path,
        'notes',
        'category_covers',
      );
      final file = File(path).absolute;
      if (p.isWithin(managedDirectory, file.path) && await file.exists()) {
        await file.delete();
      }
    } catch (error, stackTrace) {
      NoteLogService.instance.recordCaught(
        scope: 'notes.screens.notes_library_screen',
        error: error,
        stackTrace: stackTrace,
      );
      // A stale cover should never block the library from remaining usable.
    }
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _openCategory(NoteCategory category) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        settings: RouteSettings(name: '/notes/category/${category.id}'),
        builder: (_) => NoteCategoryScreen(category: category),
      ),
    );
    if (mounted) await _loadCategories();
  }

  Future<void> _openKnowledgeGraph() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        settings: const RouteSettings(name: '/notes/knowledge-graph'),
        builder: (_) => const NoteKnowledgeGraphScreen(),
      ),
    );
  }

  Future<void> _openDiagnostics() async {
    NoteLogService.instance.log(
      level: 'info',
      scope: 'notes_library',
      event: 'diagnostics_opened',
      message: 'The user opened notes diagnostics.',
    );
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        settings: const RouteSettings(name: '/notes/diagnostics'),
        builder: (_) => const NotesLogsScreen(),
      ),
    );
  }

  void _openSettings() {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        settings: const RouteSettings(name: '/settings_hub'),
        builder: (_) => const SettingsHubScreen(),
      ),
    );
  }

  Future<bool> _deleteCategory(NoteCategory category, bool isArabic) async {
    if (category.isDefaultJournal) return false;

    final destinations = _categories
        .where((item) => !item.isArchived && item.id != category.id)
        .toList(growable: false);
    if (destinations.isEmpty) {
      _showMessage(
        _t(
          'لا يوجد قسم نشط لنقل الملاحظات إليه.',
          'There is no active section available for moving the notes.',
          isArabic,
        ),
      );
      return false;
    }

    final preferredDestination = destinations.firstWhere(
      (item) => item.isDefaultJournal,
      orElse: () => destinations.first,
    );
    var destinationId = preferredDestination.id;

    final confirmed = await showDialog<Map<String, Object?>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(_t('حذف القسم؟', 'Delete section?', isArabic)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                _t(
                  'سيُنقل كل ما في هذا القسم، بما في ذلك الملاحظات المؤرشفة، إلى القسم المحدد قبل حذف القسم.',
                  'All notes in this section, including archived notes, will be moved to the selected section before this section is deleted.',
                  isArabic,
                ),
              ),
              const SizedBox(height: 14),
              DropdownButtonFormField<String>(
                initialValue: destinationId,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: _t('نقل الملاحظات إلى', 'Move notes to', isArabic),
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
                items: destinations
                    .map(
                      (item) => DropdownMenuItem<String>(
                        value: item.id,
                        child: Text(
                          item.isDefaultJournal &&
                                  item.name == NoteCategory.defaultJournalName
                              ? _t('المدونة', 'Journal', isArabic)
                              : item.name,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    )
                    .toList(growable: false),
                onChanged: (value) {
                  if (value != null) {
                    setDialogState(() => destinationId = value);
                  }
                },
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(
                MaterialLocalizations.of(dialogContext).cancelButtonLabel,
              ),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, <String, Object?>{
                'confirmed': true,
                'destinationId': destinationId,
              }),
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.errorRed,
                foregroundColor: Colors.white,
              ),
              child: Text(_t('حذف القسم', 'Delete section', isArabic)),
            ),
          ],
        ),
      ),
    );

    if (confirmed?['confirmed'] != true || !mounted) return false;

    try {
      await _repository.deleteCategory(
        category.id,
        movePagesToCategoryId: confirmed?['destinationId'] as String?,
      );
      await _deleteUnattachedCover(category.coverLocalPath);
      await _loadCategories(showLoading: false);
      if (mounted) {
        _showMessage(
          _t(
            'تم حذف القسم ونقل ملاحظاته.',
            'Section deleted and its notes moved.',
            isArabic,
          ),
        );
      }
      return true;
    } catch (error, stackTrace) {
      NoteLogService.instance.recordCaught(
        scope: 'notes.screens.notes_library_screen.delete',
        error: error,
        stackTrace: stackTrace,
      );
      _showMessage(error.toString());
      return false;
    }
  }

  Future<void> _setCategoryArchived(
    NoteCategory category,
    bool archived,
  ) async {
    try {
      if (archived) {
        await _repository.archiveCategory(category.id);
      } else {
        await _repository.restoreCategory(category.id);
      }
      await _loadCategories(showLoading: false);
    } catch (error, stackTrace) {
      NoteLogService.instance.recordCaught(
        scope: 'notes.screens.notes_library_screen.archive',
        error: error,
        stackTrace: stackTrace,
      );
      _showMessage(error.toString());
    }
  }

  Future<bool> _handleCategorySwipe(
    NoteCategory category,
    String action,
    bool isArabic,
  ) async {
    switch (action) {
      case 'archive':
        await _setCategoryArchived(category, true);
        return false;
      case 'restore':
        await _setCategoryArchived(category, false);
        return false;
      case 'delete':
        return _deleteCategory(category, isArabic);
      default:
        return false;
    }
  }

  void _toggleArchivedView() {
    if (!mounted) return;
    setState(() {
      _showArchived = !_showArchived;
      _archivePullDistance = 0;
    });
  }

  bool _handleArchiveScroll(ScrollNotification notification) {
    if (!_showArchived &&
        _searchController.text.trim().isEmpty &&
        notification.metrics.axis == Axis.vertical) {
      double? nextDistance;
      if (notification is OverscrollNotification &&
          notification.metrics.extentBefore <= 0.5 &&
          notification.overscroll < 0) {
        nextDistance = _archivePullDistance + notification.overscroll.abs();
      } else if (notification is ScrollUpdateNotification &&
          notification.dragDetails != null) {
        nextDistance =
            (notification.metrics.minScrollExtent - notification.metrics.pixels)
                .clamp(0.0, 54.0)
                .toDouble();
      }

      if (nextDistance != null && nextDistance != _archivePullDistance) {
        final revealArchive = nextDistance >= 54;
        setState(() {
          _archivePullDistance = revealArchive ? 0 : nextDistance!;
          if (revealArchive) _showArchived = true;
        });
      }
    }

    if (notification is ScrollEndNotification &&
        !_showArchived &&
        _archivePullDistance > 0) {
      setState(() => _archivePullDistance = 0);
    }
    return false;
  }

  List<NoteCategory> _filteredCategories({required bool archivedOnly}) =>
      _categories
          .where((category) => category.isArchived == archivedOnly)
          .toList(growable: false);

  Widget _buildCategoryRow(
    NoteCategory category, {
    required bool isArabic,
    required bool showDivider,
    required Color accentColor,
  }) {
    return SwipeActionCard(
      key: ValueKey<String>('category-${category.id}'),
      rightAction: category.isArchived ? 'restore' : 'archive',
      leftAction: 'delete',
      isArabic: isArabic,
      borderRadius: 0,
      enabled: !category.isDefaultJournal,
      onAction: (action) => _handleCategorySwipe(category, action, isArabic),
      child: _NoteCategoryRow(
        category: category,
        isArabic: isArabic,
        showDivider: showDivider,
        onTap: () => _openCategory(category),
        onLongPress: () => _editCategory(
          category: category,
          accentColor: accentColor,
          isArabic: isArabic,
        ),
      ),
    );
  }

  Widget _buildArchivePanel(
    List<NoteCategory> archivedCategories, {
    required bool isArabic,
    required Color accentColor,
  }) {
    final pullProgress = (_archivePullDistance / 54).clamp(0.0, 1.0).toDouble();
    final showPanel = _showArchived || _archivePullDistance > 0;

    return ClipRect(
      child: AnimatedSize(
        duration: Duration(milliseconds: _showArchived ? 360 : 180),
        curve: Curves.easeOutCubic,
        alignment: Alignment.topCenter,
        child: showPanel
            ? SizedBox(
                height: _showArchived ? null : _archivePullDistance,
                child: OverflowBox(
                  alignment: Alignment.topCenter,
                  minHeight: 0,
                  maxHeight: double.infinity,
                  child: AnimatedOpacity(
                    opacity: _showArchived ? 1 : (.25 + .75 * pullProgress),
                    duration: const Duration(milliseconds: 100),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        NoteArchiveViewBanner(
                          isArabic: isArabic,
                          label: _t(
                            'الأقسام المؤرشفة',
                            'Archived sections',
                            isArabic,
                          ),
                          onClose: _toggleArchivedView,
                        ),
                        if (archivedCategories.isEmpty)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(18, 8, 18, 14),
                            child: Text(
                              _t(
                                'لا توجد أقسام مؤرشفة',
                                'No archived sections',
                                isArabic,
                              ),
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                color: AppColors.textSecondary,
                                fontSize: 11,
                              ),
                            ),
                          ),
                        for (
                          var index = 0;
                          index < archivedCategories.length;
                          index++
                        )
                          TweenAnimationBuilder<double>(
                            key: ValueKey(
                              'archived-section-${archivedCategories[index].id}',
                            ),
                            tween: Tween<double>(begin: 0, end: 1),
                            duration: Duration(
                              milliseconds:
                                  260 + (index.clamp(0, 6) * 28).toInt(),
                            ),
                            curve: Curves.easeOutCubic,
                            builder: (context, value, child) => Opacity(
                              opacity: value,
                              child: Transform.translate(
                                offset: Offset(0, 12 * (1 - value)),
                                child: child,
                              ),
                            ),
                            child: _buildCategoryRow(
                              archivedCategories[index],
                              isArabic: isArabic,
                              showDivider:
                                  index < archivedCategories.length - 1,
                              accentColor: accentColor,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              )
            : const SizedBox.shrink(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsProvider>();
    final palette = settings.currentPalette;
    final isArabic = settings.languageCode == 'ar';
    final foreground = settings.appBackgroundTextColor;
    final visibleCategories = _filteredCategories(archivedOnly: false);
    final visibleArchivedCategories = _filteredCategories(archivedOnly: true);
    return Directionality(
      textDirection: isArabic ? TextDirection.rtl : TextDirection.ltr,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        floatingActionButtonLocation: FloatingActionButtonLocation.startFloat,
        floatingActionButton: _buildActionsMenu(
          isArabic: isArabic,
          foreground: foreground,
          accent: palette.primary,
        ),
        body: SafeArea(
          top: true,
          child: Column(
            children: [
              if (_isSearchExpanded)
                _InlineNotesSearchField(
                  controller: _searchController,
                  focusNode: _searchFocusNode,
                  isArabic: isArabic,
                  onChanged: _onSearchChanged,
                  onClose: _toggleSearch,
                ),
              Expanded(
                child: _isLoading
                    ? Center(
                        child: CircularProgressIndicator(
                          color: palette.primary,
                        ),
                      )
                    : _loadError != null
                    ? _buildErrorState(isArabic)
                    : _isSearchExpanded
                    ? _buildSearchResults(isArabic, palette.primary)
                    : NotificationListener<ScrollNotification>(
                        onNotification: _handleArchiveScroll,
                        child: ListView.builder(
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: const EdgeInsets.fromLTRB(18, 4, 18, 28),
                          itemCount:
                              1 +
                              (visibleCategories.isEmpty
                                  ? 1
                                  : visibleCategories.length),
                          itemBuilder: (context, index) {
                            if (index == 0)
                              return KeyedSubtree(
                                key: const ValueKey('sections-archive-panel'),
                                child: _buildArchivePanel(
                                  visibleArchivedCategories,
                                  isArabic: isArabic,
                                  accentColor: palette.primary,
                                ),
                              );
                            if (visibleCategories.isEmpty)
                              return KeyedSubtree(
                                key: const ValueKey('sections-empty-state'),
                                child: _buildEmptyState(
                                  isArabic,
                                  foreground,
                                  palette.primary,
                                ),
                              );
                            return _buildCategoryRow(
                              visibleCategories[index - 1],
                              isArabic: isArabic,
                              showDivider: index < visibleCategories.length,
                              accentColor: palette.primary,
                            );
                          },
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildActionsMenu({
    required bool isArabic,
    required Color foreground,
    required Color accent,
  }) {
    final labels = <String>[
      _t('إنشاء قسم', 'Create section', isArabic),
      _t('الإعدادات', 'Settings', isArabic),
      _t('بحث في الملاحظات', 'Search notes', isArabic),
      _t('خريطة المعرفة', 'Knowledge graph', isArabic),
      _t('سجل تشخيص الملاحظات', 'Notes diagnostics', isArabic),
    ];
    final actions = <VoidCallback>[
      () => _createCategory(accentColor: accent, isArabic: isArabic),
      _openSettings,
      _toggleSearch,
      _openKnowledgeGraph,
      _openDiagnostics,
    ];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_isActionsMenuExpanded)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Material(
              elevation: 8,
              color: Theme.of(context).colorScheme.surface,
              borderRadius: BorderRadius.circular(16),
              clipBehavior: Clip.antiAlias,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 250),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: List.generate(labels.length, (index) {
                    final disabled = index == 0 && _showArchived;
                    return TextButton(
                      onPressed: disabled
                          ? null
                          : () {
                              setState(() => _isActionsMenuExpanded = false);
                              actions[index]();
                            },
                      style: TextButton.styleFrom(
                        alignment: AlignmentDirectional.centerStart,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 18,
                          vertical: 13,
                        ),
                        foregroundColor: foreground,
                        shape: const RoundedRectangleBorder(),
                      ),
                      child: Text(
                        labels[index],
                        textAlign: TextAlign.start,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    );
                  }),
                ),
              ),
            ),
          ),
        FloatingActionButton(
          heroTag: 'notes-library-actions',
          tooltip: _t('قائمة الخدمات', 'Library actions', isArabic),
          onPressed: () =>
              setState(() => _isActionsMenuExpanded = !_isActionsMenuExpanded),
          backgroundColor: accent,
          foregroundColor: Colors.white,
          child: AnimatedRotation(
            turns: _isActionsMenuExpanded ? .125 : 0,
            duration: const Duration(milliseconds: 180),
            child: const Icon(Icons.menu_rounded),
          ),
        ),
      ],
    );
  }

  Widget _buildSearchResults(bool isArabic, Color accent) {
    if (_searchQuery.isEmpty)
      return Center(
        child: Text(
          _t(
            'اكتب كلمة للبحث في جميع الملاحظات.',
            'Type to search all notes.',
            isArabic,
          ),
          textAlign: TextAlign.center,
          style: const TextStyle(color: AppColors.textSecondary, fontSize: 12),
        ),
      );
    if (_isSearchLoading)
      return Center(child: CircularProgressIndicator(color: accent));
    if (_searchError != null)
      return ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Text(
            _t('تعذر البحث في الملاحظات', 'Could not search notes', isArabic),
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: AppColors.textPrimary,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            _searchError!,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: AppColors.textSecondary,
              fontSize: 11,
            ),
          ),
          const SizedBox(height: 12),
          Center(
            child: FilledButton(
              onPressed: _loadSearchEntries,
              child: Text(_t('إعادة المحاولة', 'Retry', isArabic)),
            ),
          ),
        ],
      );
    if (_searchEntries.isEmpty)
      return Center(
        child: Text(
          _t('لا توجد ملاحظات مطابقة.', 'No matching notes found.', isArabic),
          textAlign: TextAlign.center,
          style: const TextStyle(color: AppColors.textSecondary, fontSize: 12),
        ),
      );
    return ListView.builder(
      controller: _searchScrollController,
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(18, 8, 18, 100),
      itemCount: _searchEntries.length + (_hasMoreSearchEntries ? 1 : 0),
      itemBuilder: (context, index) {
        if (index >= _searchEntries.length)
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 18),
            child: Center(
              child: _isSearchLoadingMore
                  ? const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text(
                      _t(
                        'مرّر لتحميل المزيد...',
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
        final entry = _searchEntries[index];
        return _NotesLibrarySearchResult(
          key: ValueKey(entry.page.id),
          entry: entry,
          title: _searchResultTitle(entry.page, isArabic),
          onTap: () => _openSearchResult(entry.page),
        );
      },
    );
  }

  Widget _buildEmptyState(bool isArabic, Color foreground, Color accent) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 72, 24, 30),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.menu_book_rounded,
            size: 52,
            color: accent.withValues(alpha: .72),
          ),
          const SizedBox(height: 16),
          Text(
            _t('مكتبتك فارغة حاليًا', 'Your library is empty', isArabic),
            textAlign: TextAlign.center,
            style: TextStyle(
              color: foreground,
              fontSize: 15,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            _t(
              'افتح قائمة الخدمات أسفل الشاشة لإنشاء أول قسم.',
              'Open the actions menu at the bottom to create your first section.',
              isArabic,
            ),
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: AppColors.textSecondary,
              fontSize: 12,
              height: 1.5,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildNoResults(bool isArabic, Color foreground) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 64, 24, 30),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.search_off_rounded,
            size: 34,
            color: foreground.withValues(alpha: .35),
          ),
          const SizedBox(height: 10),
          Text(
            _t('لا توجد نتائج', 'No results found', isArabic),
            textAlign: TextAlign.center,
            style: TextStyle(
              color: foreground.withValues(alpha: .65),
              fontSize: 12,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorState(bool isArabic) {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(28),
      children: [
        const Icon(
          Icons.error_outline_rounded,
          color: AppColors.errorRed,
          size: 44,
        ),
        const SizedBox(height: 12),
        Text(
          _t(
            'تعذر تحميل مكتبة الملاحظات',
            'Could not load the notes library',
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
          _loadError ?? '',
          textAlign: TextAlign.center,
          style: const TextStyle(color: AppColors.textSecondary, fontSize: 11),
        ),
        const SizedBox(height: 16),
        Center(
          child: FilledButton.icon(
            onPressed: _loadCategories,
            icon: const Icon(Icons.refresh_rounded),
            label: Text(_t('إعادة المحاولة', 'Try again', isArabic)),
          ),
        ),
      ],
    );
  }
}

class _InlineNotesSearchField extends StatelessWidget {
  const _InlineNotesSearchField({
    required this.controller,
    required this.focusNode,
    required this.isArabic,
    required this.onChanged,
    required this.onClose,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final bool isArabic;
  final ValueChanged<String> onChanged;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 4, 18, 7),
      child: SizedBox(
        height: 42,
        child: TextField(
          controller: controller,
          focusNode: focusNode,
          onChanged: onChanged,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            hintText: isArabic
                ? 'ابحث في العناوين والمحتوى...'
                : 'Search titles and content...',
            prefixIcon: const Icon(Icons.search_rounded, size: 18),
            suffixIcon: IconButton(
              tooltip: isArabic ? 'إغلاق البحث' : 'Close search',
              onPressed: onClose,
              icon: const Icon(Icons.close_rounded, size: 17),
            ),
            filled: true,
            fillColor: Theme.of(context).colorScheme.surface
                .withValues(alpha: .72),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 8,
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(13),
              borderSide: BorderSide(
                color: AppColors.borderLight.withValues(alpha: .7),
              ),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(13),
              borderSide: BorderSide(
                color: AppColors.borderLight.withValues(alpha: .7),
              ),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(13),
              borderSide: BorderSide(
                color: Theme.of(context).colorScheme.primary
                    .withValues(alpha: .55),
              ),
            ),
          ),
          style: const TextStyle(fontSize: 12),
        ),
      ),
    );
  }
}

class _NotesLibrarySearchResult extends StatelessWidget {
  const _NotesLibrarySearchResult({
    super.key,
    required this.entry,
    required this.title,
    required this.onTap,
  });
  final NotePageCollectionEntry entry;
  final String title;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final accent = Color(
      entry.categoryColorValue ?? const Color(0xFF668274).toARGB32(),
    );
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      color: Theme.of(context).colorScheme.surface.withValues(alpha: .96),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(15),
        side: BorderSide(color: AppColors.borderLight.withValues(alpha: .8)),
      ),
      child: ListTile(
        onTap: onTap,
        contentPadding: const EdgeInsets.symmetric(horizontal: 15, vertical: 7),
        title: Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            color: AppColors.textPrimary,
            fontSize: 13,
            fontWeight: FontWeight.w700,
          ),
        ),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 5),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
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
              const SizedBox(height: 4),
              Text(
                MaterialLocalizations.of(context)
                    .formatMediumDate(entry.page.updatedAt),
                style: const TextStyle(
                  color: AppColors.textMuted,
                  fontSize: 10,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NoteCategoryRow extends StatelessWidget {
  const _NoteCategoryRow({
    required this.category,
    required this.isArabic,
    required this.showDivider,
    required this.onTap,
    required this.onLongPress,
  });

  final NoteCategory category;
  final bool isArabic;
  final bool showDivider;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  String _t(String ar, String en) => isArabic ? ar : en;

  String _displayName(NoteCategory value) {
    if (value.isDefaultJournal &&
        value.name == NoteCategory.defaultJournalName) {
      return _t('المدونة', 'Journal');
    }
    return value.name;
  }

  @override
  Widget build(BuildContext context) {
    final description = category.description?.trim();
    final descriptionText = description?.isNotEmpty == true
        ? description!
        : category.isDefaultJournal
        ? _t(
            'أفكارك ويومياتك في مكان واحد.',
            'Your thoughts and daily entries in one place.',
          )
        : null;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                textDirection: isArabic ? TextDirection.rtl : TextDirection.ltr,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _displayName(category),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: isArabic
                              ? TextAlign.right
                              : TextAlign.left,
                          style: const TextStyle(
                            color: AppColors.textPrimary,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            height: 1.2,
                          ),
                        ),
                        if (descriptionText != null) ...[
                          const SizedBox(height: 2),
                          Text(
                            descriptionText,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: isArabic
                                ? TextAlign.right
                                : TextAlign.left,
                            style: const TextStyle(
                              color: AppColors.textSecondary,
                              fontSize: 10.5,
                              height: 1.2,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
              if (showDivider)
                Padding(
                  padding: const EdgeInsetsDirectional.only(
                    start: 22,
                    end: 22,
                    top: 3,
                  ),
                  child: Divider(
                    height: 1,
                    thickness: .55,
                    color: AppColors.borderLight.withValues(alpha: .7),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
