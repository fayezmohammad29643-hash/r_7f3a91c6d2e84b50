import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';

import '../../../core/constants/app_colors.dart';
import '../../settings/providers/settings_provider.dart';
import '../../settings/screens/settings_hub_screen.dart';
import '../data/notes_repository.dart';
import '../models/note_category.dart';
import '../widgets/note_category_editor_sheet.dart';
import '../widgets/note_archive_view_banner.dart';
import 'package:observant/features/schedule/widgets/swipe_action_card.dart';
import 'note_category_screen.dart';
import 'note_knowledge_graph_screen.dart';
import 'notes_explore_screen.dart';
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
  List<NoteCategory> _categories = const [];
  double _archivePullDistance = 0;
  bool _isLoading = true;
  bool _isSearchExpanded = false;
  bool _isActionsMenuExpanded = false;
  bool _showArchived = false;
  String? _loadError;

  @override
  void initState() {
    super.initState();
    _loadCategories();
  }

  @override
  void dispose() {
    _searchController.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  Future<void> _loadCategories({bool showLoading = true}) async {
    final loadSpan = NoteLogService.instance.beginSpan(
      scope: 'notes.screens.notes_library_screen',
      operation: 'notes_library_load',
      metadata: {'show_loading': showLoading},
    );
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
      loadSpan.succeed(metadata: {'category_count': categories.length});
      if (!mounted) return;
      setState(() {
        _categories = categories;
        _isLoading = false;
        _loadError = null;
      });
    } catch (error, stackTrace) {
      loadSpan.fail(error, stackTrace);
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
    setState(() {
      _isSearchExpanded = !_isSearchExpanded;
      if (!_isSearchExpanded) _searchController.clear();
    });
    if (_isSearchExpanded) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _searchFocusNode.requestFocus();
      });
    } else {
      _searchFocusNode.unfocus();
    }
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
      final managedDirectory = p.join(documents.path, 'notes', 'category_covers');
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

  void _openNotesSearch() {
    _toggleSearch();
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
      _showMessage(_t(
        'لا يوجد قسم نشط لنقل الملاحظات إليه.',
        'There is no active section available for moving the notes.',
        isArabic,
      ));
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
              Text(_t(
                'سيُنقل كل ما في هذا القسم، بما في ذلك الملاحظات المؤرشفة، إلى القسم المحدد قبل حذف القسم.',
                'All notes in this section, including archived notes, will be moved to the selected section before this section is deleted.',
                isArabic,
              )),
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
              child: Text(MaterialLocalizations.of(dialogContext).cancelButtonLabel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(
                dialogContext,
                <String, Object?>{
                  'confirmed': true,
                  'destinationId': destinationId,
                },
              ),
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
        _showMessage(_t('تم حذف القسم ونقل ملاحظاته.', 'Section deleted and its notes moved.', isArabic));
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

  Future<void> _setCategoryArchived(NoteCategory category, bool archived) async {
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
        nextDistance = (notification.metrics.minScrollExtent -
                notification.metrics.pixels)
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

  List<NoteCategory> _filteredCategories({required bool archivedOnly}) {
    return _categories
        .where((category) => category.isArchived == archivedOnly)
        .toList(growable: false);
  }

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
                          label: _t('الأقسام المؤرشفة', 'Archived sections', isArabic),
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
                        for (var index = 0; index < archivedCategories.length; index++)
                          TweenAnimationBuilder<double>(
                            key: ValueKey('archived-section-${archivedCategories[index].id}'),
                            tween: Tween<double>(begin: 0, end: 1),
                            duration: Duration(
                              milliseconds: 260 + (index.clamp(0, 6) * 28).toInt(),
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
                              showDivider: index < archivedCategories.length - 1,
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

  Widget _buildActionMenuItem({
    required IconData icon,
    required String tooltip,
    required VoidCallback? onPressed,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: Tooltip(
        message: tooltip,
        child: Material(
          color: Colors.white,
          shape: const CircleBorder(),
          elevation: 3,
          shadowColor: Colors.black.withValues(alpha: .14),
          child: SizedBox(
            width: 42,
            height: 42,
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: onPressed,
              child: Icon(
                icon,
                size: 20,
                color: onPressed == null
                    ? AppColors.textMuted
                    : AppColors.textPrimary,
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _collapseActionsMenu() {
    if (_isActionsMenuExpanded) {
      setState(() => _isActionsMenuExpanded = false);
    }
  }

  Widget _buildFloatingActions({
    required bool isArabic,
    required Color accentColor,
  }) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      textDirection: Directionality.of(context),
      children: [
        Tooltip(
          message: _isActionsMenuExpanded
              ? _t('إغلاق الأدوات', 'Close tools', isArabic)
              : _t('أدوات الملاحظات', 'Notes tools', isArabic),
          child: Material(
            color: Colors.white,
            shape: const CircleBorder(),
            elevation: 5,
            shadowColor: Colors.black.withValues(alpha: .22),
            child: SizedBox(
              width: 50,
              height: 50,
              child: InkWell(
                key: const ValueKey('notes-actions-menu-toggle'),
                customBorder: const CircleBorder(),
                onTap: () => setState(
                  () => _isActionsMenuExpanded = !_isActionsMenuExpanded,
                ),
                child: Center(
                  child: AnimatedRotation(
                    turns: _isActionsMenuExpanded ? .125 : 0,
                    duration: const Duration(milliseconds: 180),
                    child: SvgPicture.asset(
                      'assets/icons/notes_actions_menu.svg',
                      width: 25,
                      height: 25,
                      colorFilter: const ColorFilter.mode(
                        AppColors.textPrimary,
                        BlendMode.srcIn,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          alignment: AlignmentDirectional.centerStart,
          child: _isActionsMenuExpanded
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(width: 7),
                    _buildActionMenuItem(
                      icon: Icons.add_rounded,
                      tooltip: _t('إضافة قسم', 'Add section', isArabic),
                      onPressed: _showArchived
                          ? null
                          : () {
                              _collapseActionsMenu();
                              _createCategory(
                                accentColor: accentColor,
                                isArabic: isArabic,
                              );
                            },
                    ),
                    _buildActionMenuItem(
                      icon: Icons.settings_outlined,
                      tooltip: _t('الإعدادات', 'Settings', isArabic),
                      onPressed: () {
                        _collapseActionsMenu();
                        _openSettings();
                      },
                    ),
                    _buildActionMenuItem(
                      icon: Icons.manage_search_rounded,
                      tooltip: _t('البحث في الملاحظات', 'Search notes', isArabic),
                      onPressed: () {
                        _collapseActionsMenu();
                        _openNotesSearch();
                      },
                    ),
                    _buildActionMenuItem(
                      icon: Icons.hub_outlined,
                      tooltip: _t('خريطة المعرفة', 'Knowledge graph', isArabic),
                      onPressed: () {
                        _collapseActionsMenu();
                        _openKnowledgeGraph();
                      },
                    ),
                    _buildActionMenuItem(
                      icon: Icons.bug_report_outlined,
                      tooltip: _t('سجل التشخيص', 'Diagnostics log', isArabic),
                      onPressed: () {
                        _collapseActionsMenu();
                        _openDiagnostics();
                      },
                    ),
                  ],
                )
              : const SizedBox(width: 0, height: 50),
        ),
      ],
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
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;

    return Directionality(
      textDirection: isArabic ? TextDirection.rtl : TextDirection.ltr,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: SafeArea(
          child: Stack(
            fit: StackFit.expand,
            children: [
              Column(
                children: [
                  if (_isSearchExpanded)
                    _InlineNotesSearchField(
                      controller: _searchController,
                      focusNode: _searchFocusNode,
                      isArabic: isArabic,
                      onChanged: () => setState(() {}),
                      onClose: _toggleSearch,
                    ),
                  Expanded(
                    child: _isSearchExpanded
                        ? NotesExploreScreen(
                            mode: NotesExploreMode.search,
                            embedded: true,
                            searchController: _searchController,
                            searchQuery: _searchController.text,
                          )
                        : _isLoading
                            ? Center(
                                child: CircularProgressIndicator(
                                  color: palette.primary,
                                ),
                              )
                            : _loadError != null
                                ? _buildErrorState(isArabic)
                                : NotificationListener<ScrollNotification>(
                                    onNotification: _handleArchiveScroll,
                                    child: ListView.builder(
                                      physics:
                                          const AlwaysScrollableScrollPhysics(),
                                      padding: const EdgeInsets.fromLTRB(
                                        18,
                                        4,
                                        18,
                                        92,
                                      ),
                                      itemCount: 1 +
                                          (visibleCategories.isEmpty
                                              ? 1
                                              : visibleCategories.length),
                                      itemBuilder: (context, index) {
                                        if (index == 0) {
                                          return KeyedSubtree(
                                            key: const ValueKey(
                                              'sections-archive-panel',
                                            ),
                                            child: _buildArchivePanel(
                                              visibleArchivedCategories,
                                              isArabic: isArabic,
                                              accentColor: palette.primary,
                                            ),
                                          );
                                        }
                                        if (visibleCategories.isEmpty) {
                                          return KeyedSubtree(
                                            key: const ValueKey(
                                              'sections-empty-state',
                                            ),
                                            child: _buildEmptyState(
                                              isArabic,
                                              foreground,
                                              palette.primary,
                                            ),
                                          );
                                        }
                                        return _buildCategoryRow(
                                          visibleCategories[index - 1],
                                          isArabic: isArabic,
                                          showDivider:
                                              index < visibleCategories.length,
                                          accentColor: palette.primary,
                                        );
                                      },
                                    ),
                                  ),
                  ),
                ],
              ),
              if (!keyboardOpen)
                PositionedDirectional(
                  start: 14,
                  bottom: 14,
                  child: _buildFloatingActions(
                    isArabic: isArabic,
                    accentColor: palette.primary,
                  ),
                ),
            ],
          ),
        ),
      ),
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
              'افتح أدوات الملاحظات لإضافة أول قسم.',
              'Open notes tools to create your first section.',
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
        const Icon(Icons.error_outline_rounded, color: AppColors.errorRed, size: 44),
        const SizedBox(height: 12),
        Text(
          _t('تعذر تحميل مكتبة الملاحظات', 'Could not load the notes library', isArabic),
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
  final VoidCallback onChanged;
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
          onChanged: (_) => onChanged(),
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            hintText: isArabic
                ? 'ابحث في عناوين الملاحظات ومحتواها...'
                : 'Search note titles and content...',
            prefixIcon: const Icon(Icons.search_rounded, size: 18),
            suffixIcon: IconButton(
              tooltip: isArabic ? 'إغلاق البحث' : 'Close search',
              onPressed: onClose,
              icon: const Icon(Icons.close_rounded, size: 17),
            ),
            filled: true,
            fillColor: Theme.of(context).colorScheme.surface.withValues(alpha: .72),
            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(13),
              borderSide: BorderSide(color: AppColors.borderLight.withValues(alpha: .7)),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(13),
              borderSide: BorderSide(color: AppColors.borderLight.withValues(alpha: .7)),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(13),
              borderSide: BorderSide(color: Theme.of(context).colorScheme.primary.withValues(alpha: .55)),
            ),
          ),
          style: const TextStyle(fontSize: 12),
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
    if (value.isDefaultJournal && value.name == NoteCategory.defaultJournalName) {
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
            ? _t('أفكارك ويومياتك في مكان واحد.', 'Your thoughts and daily entries in one place.')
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
                          textAlign: isArabic ? TextAlign.right : TextAlign.left,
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
                            textAlign: isArabic ? TextAlign.right : TextAlign.left,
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
