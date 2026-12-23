import 'dart:io';

import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import '../../../core/constants/app_colors.dart';
import '../../settings/providers/settings_provider.dart';
import '../data/note_file_store.dart';
import '../data/notes_repository.dart';
import '../models/note_category.dart';
import '../models/note_page.dart';
import '../models/note_template.dart';
import '../utils/note_page_date_formatter.dart';

import 'package:observant/features/schedule/widgets/swipe_action_card.dart';

import '../widgets/note_archive_view_banner.dart';
import '../widgets/note_page_list_metadata.dart';
import 'note_markdown_editor_screen.dart';

import 'package:observant/features/notes/services/note_log_service.dart';

/// Displays the pages in a category using compact, content-sized cards.
/// Reordering starts with a long press anywhere on the card.
class NoteCategoryScreen extends StatefulWidget {
  const NoteCategoryScreen({super.key, required this.category});

  final NoteCategory category;

  @override
  State<NoteCategoryScreen> createState() => _NoteCategoryScreenState();
}

class _NoteCategoryScreenState extends State<NoteCategoryScreen> {
  final NotesRepository _repository = NotesRepository();
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  List<NotePage> _pages = const [];
  List<NotePage> _archivedPages = const [];
  double _archivePullDistance = 0;
  Map<String, String> _previews = const {};
  bool _isLoading = true;
  bool _isReordering = false;
  bool _isSearchExpanded = false;
  bool _showArchived = false;
  String? _loadError;

  bool get _isJournal => widget.category.isDefaultJournal;

  @override
  void initState() {
    super.initState();
    _loadPages();
  }

  @override
  void dispose() {
    _searchController.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  Future<void> _loadPages({bool showLoading = true}) async {
    final loadSpan = NoteLogService.instance.beginSpan(
      scope: 'notes.screens.note_category_screen',
      operation: 'note_category_load',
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
      final pageQueryWatch = Stopwatch()..start();
      final results = await Future.wait([
        _repository.getPagesByCategory(
          widget.category.id,
          archivedOnly: false,
          limit: null,
        ),
        _repository.getPagesByCategory(
          widget.category.id,
          archivedOnly: true,
          limit: null,
        ),
      ]);
      pageQueryWatch.stop();
      final pages = results[0];
      final archivedPages = results[1];
      final allPageIds = [
        ...pages.map((page) => page.id),
        ...archivedPages.map((page) => page.id),
      ];
      final previewWatch = Stopwatch()..start();
      final previews = await _repository.getPagePreviews(allPageIds);
      previewWatch.stop();
      loadSpan.succeed(
        metadata: {
          'page_count': pages.length,
          'archived_page_count': archivedPages.length,
          'preview_count': previews.length,
          'page_query_duration_ms': pageQueryWatch.elapsedMilliseconds,
          'preview_duration_ms': previewWatch.elapsedMilliseconds,
        },
      );
      if (!mounted) return;
      setState(() {
        _pages = pages;
        _archivedPages = archivedPages;
        _previews = previews;
        _isLoading = false;
        _loadError = null;
      });
    } catch (error, stackTrace) {
      loadSpan.fail(error, stackTrace);
      NoteLogService.instance.recordCaught(
        scope: 'notes.screens.note_category_screen',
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

  String _categoryDisplayName(bool isArabic) {
    if (widget.category.isDefaultJournal &&
        widget.category.name == NoteCategory.defaultJournalName) {
      return _t('المدونة', 'Journal', isArabic);
    }
    return widget.category.name;
  }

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

  List<NotePage> _filterPageList(List<NotePage> source) {
    final query = _searchController.text.trim().toLowerCase();
    if (query.isEmpty) return source;
    return source
        .where((page) {
          final preview = _previews[page.id] ?? '';
          return page.title.toLowerCase().contains(query) ||
              (page.summary?.toLowerCase().contains(query) ?? false) ||
              preview.toLowerCase().contains(query);
        })
        .toList(growable: false);
  }

  List<NotePage> _filteredPages() => _filterPageList(_pages);

  List<NotePage> _filteredArchivedPages() => _filterPageList(_archivedPages);

  Future<void> _createFromTemplate({required bool isArabic}) async {
    try {
      final templates = await _repository.getTemplates();
      if (!mounted) return;
      final selected = await showModalBottomSheet<String>(
        context: context,
        isScrollControlled: true,
        builder: (sheetContext) => SafeArea(
          child: SizedBox(
            height: MediaQuery.of(sheetContext).size.height * .72,
            child: ListView(
              padding: const EdgeInsets.symmetric(vertical: 12),
              children: [
                Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(20, 8, 20, 12),
                  child: Text(
                    _t('اختر قالبًا', 'Choose a template', isArabic),
                    style: Theme.of(sheetContext).textTheme.titleLarge,
                  ),
                ),
                if (templates.isEmpty)
                  Padding(
                    padding: const EdgeInsetsDirectional.fromSTEB(
                      20,
                      4,
                      20,
                      12,
                    ),
                    child: Text(
                      _t(
                        'لا توجد قوالب محفوظة بعد. يمكنك البدء بأحد القوالب الجاهزة.',
                        'No saved templates yet. Start with one of the built-in templates.',
                        isArabic,
                      ),
                    ),
                  ),
                for (final template in templates)
                  ListTile(
                    leading: const Icon(Icons.bookmark_outline_rounded),
                    title: Text(template.name),
                    subtitle: Text(
                      (template.description ?? template.title).trim(),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: () =>
                        Navigator.pop(sheetContext, 'saved:${template.id}'),
                  ),
                const Divider(),
                Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(20, 8, 20, 4),
                  child: Text(
                    _t('قوالب جاهزة', 'Built-in templates', isArabic),
                    style: Theme.of(sheetContext).textTheme.titleSmall,
                  ),
                ),
                for (final preset in NoteTemplatePreset.all)
                  ListTile(
                    leading: const Icon(Icons.auto_awesome_outlined),
                    title: Text(preset.name(isArabic)),
                    subtitle: Text(
                      preset.summary(isArabic) ?? preset.title(isArabic),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: () =>
                        Navigator.pop(sheetContext, 'preset:${preset.id}'),
                  ),
              ],
            ),
          ),
        ),
      );
      if (selected == null || !mounted) return;

      late final NotePage page;
      if (selected.startsWith('saved:')) {
        page = await _repository.createPageFromTemplate(
          categoryId: widget.category.id,
          templateId: selected.substring('saved:'.length),
        );
      } else if (selected.startsWith('preset:')) {
        final id = selected.substring('preset:'.length);
        final preset = NoteTemplatePreset.all.firstWhere(
          (item) => item.id == id,
        );
        page = await _repository.createPage(
          categoryId: widget.category.id,
          title: preset.title(isArabic),
          summary: preset.summary(isArabic),
          contentMd: preset.buildMarkdown(isArabic),
        );
      } else {
        return;
      }
      if (!mounted) return;
      await _openEditor(page: page);
      if (mounted) await _loadPages(showLoading: false);
    } catch (error, stackTrace) {
      NoteLogService.instance.recordCaught(
        scope: 'notes.screens.note_category_screen.templates',
        event: 'create_page_from_template_failed',
        level: 'warning',
        message: 'A note could not be created from the selected template.',
        error: error,
        stackTrace: stackTrace,
      );
      _showMessage(error.toString());
    }
  }

  Future<void> _openEditor({NotePage? page}) async {
    if (page != null) {
      try {
        await _repository.markPageOpened(page.id);
      } catch (error, stackTrace) {
        NoteLogService.instance.recordCaught(
          scope: 'notes.screens.note_category_screen',
          error: error,
          stackTrace: stackTrace,
        );
        // Opening a page should remain possible if the last-opened stamp fails.
      }
    }

    if (!mounted) return;
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        settings: RouteSettings(
          name: page == null
              ? '/notes/category/${widget.category.id}/new'
              : '/notes/page/${page.id}',
        ),
        builder: (_) =>
            NoteMarkdownEditorScreen(category: widget.category, page: page),
      ),
    );
    if (saved == true && mounted) await _loadPages(showLoading: false);
  }

  Future<bool> _deletePage(NotePage page, bool isArabic) async {
    final confirmed =
        await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: Text(
              _t(
                'حذف الصفحة نهائيًا؟',
                'Permanently delete this page?',
                isArabic,
              ),
            ),
            content: Text(
              _t(
                'سيتم حذف الملاحظة ومحتواها ومرفقاتها نهائيًا. لا يمكن التراجع عن هذا الإجراء.',
                'This permanently deletes the note, its content and attachments. This action cannot be undone.',
                isArabic,
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: Text(
                  MaterialLocalizations.of(dialogContext).cancelButtonLabel,
                ),
              ),
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                style: TextButton.styleFrom(
                  foregroundColor: AppColors.errorRed,
                ),
                child: Text(_t('حذف نهائيًا', 'Delete permanently', isArabic)),
              ),
            ],
          ),
        ) ??
        false;
    if (!confirmed || !mounted) return false;

    try {
      final managedPaths = await _repository.getPageManagedMediaPaths(page.id);
      await _repository.permanentlyDeletePage(page.id);
      final fileStore = NoteFileStore();
      for (final path in managedPaths) {
        try {
          await fileStore.deleteManagedFile(path);
        } catch (error, stackTrace) {
          NoteLogService.instance.recordCaught(
            scope: 'notes.screens.note_category_screen.file_cleanup',
            error: error,
            stackTrace: stackTrace,
          );
        }
      }
      await _loadPages(showLoading: false);
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(
                _t(
                  'حُذفت الصفحة نهائيًا',
                  'Page permanently deleted',
                  isArabic,
                ),
              ),
            ),
          );
      }
      return true;
    } catch (error, stackTrace) {
      NoteLogService.instance.recordCaught(
        scope: 'notes.screens.note_category_screen',
        error: error,
        stackTrace: stackTrace,
      );
      _showMessage(error.toString());
      return false;
    }
  }

  Future<void> _setPageArchived(NotePage page, bool archived) async {
    try {
      if (archived) {
        await _repository.archivePage(page.id);
      } else {
        await _repository.restoreArchivedPage(page.id);
      }
      await _loadPages(showLoading: false);
    } catch (error, stackTrace) {
      NoteLogService.instance.recordCaught(
        scope: 'notes.screens.note_category_screen.archive',
        error: error,
        stackTrace: stackTrace,
      );
      _showMessage(error.toString());
    }
  }

  Future<bool> _handlePageSwipe(
    NotePage page,
    String action,
    bool isArabic,
  ) async {
    switch (action) {
      case 'archive':
        await _setPageArchived(page, true);
        return false;
      case 'restore':
        await _setPageArchived(page, false);
        return false;
      case 'delete':
        return _deletePage(page, isArabic);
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

  Future<void> _reorderPages(int oldIndex, int newIndex) async {
    if (_isReordering || oldIndex == newIndex) return;
    if (oldIndex == newIndex) return;

    final reordered = List<NotePage>.of(_pages);
    final moved = reordered.removeAt(oldIndex);
    reordered.insert(newIndex, moved);

    setState(() {
      _pages = reordered;
      _isReordering = true;
    });

    try {
      await _repository.reorderPages(
        widget.category.id,
        reordered.map((page) => page.id).toList(growable: false),
      );
    } catch (error, stackTrace) {
      NoteLogService.instance.recordCaught(
        scope: 'notes.screens.note_category_screen',
        error: error,
        stackTrace: stackTrace,
      );
      await _loadPages(showLoading: false);
      _showMessage(error.toString());
    } finally {
      if (mounted) setState(() => _isReordering = false);
    }
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  String _displayTitle(NotePage page) => page.title.trim();

  String _limitPreview(String value) {
    final normalized = value.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (normalized.isEmpty) return '';
    final words = normalized.split(' ');
    if (words.length <= 15) return normalized;
    return '${words.take(15).join(' ')}…';
  }

  String _pageDate(NotePage page, bool isArabic) {
    return NotePageDateFormatter.format(
      updatedAt: page.updatedAt,
      now: DateTime.now(),
      isArabic: isArabic,
    );
  }

  Widget _buildPageCard(
    NotePage page,
    int index,
    bool isArabic,
    Color categoryColor, {
    required bool draggable,
  }) {
    final title = _displayTitle(page);
    final contentPreview = _previews[page.id]?.trim().isNotEmpty == true
        ? _previews[page.id]!
        : (page.summary ?? '');
    final preview = _limitPreview(contentPreview);
    final card = SwipeActionCard(
      rightAction: page.archivedAt != null ? 'restore' : 'archive',
      leftAction: 'delete',
      isArabic: isArabic,
      borderRadius: 0,
      onAction: (action) => _handlePageSwipe(page, action, isArabic),
      child: _NotePageCard(
        page: page,
        title: title,
        preview: preview,
        dateLabel: _pageDate(page, isArabic),
        accent: categoryColor,
        isArabic: isArabic,
        onTap: () => _openEditor(page: page),
      ),
    );

    if (!draggable) {
      return KeyedSubtree(key: ValueKey(page.id), child: card);
    }
    return ReorderableDelayedDragStartListener(
      key: ValueKey(page.id),
      index: index,
      child: card,
    );
  }

  Widget _buildArchivePanel(
    List<NotePage> archivedPages,
    bool isArabic,
    Color categoryColor,
  ) {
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
                            'الملاحظات المؤرشفة',
                            'Archived notes',
                            isArabic,
                          ),
                          onClose: _toggleArchivedView,
                        ),
                        if (archivedPages.isEmpty)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(18, 8, 18, 14),
                            child: Text(
                              _t(
                                'لا توجد ملاحظات مؤرشفة في هذا القسم',
                                'No archived notes in this section',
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
                          index < archivedPages.length;
                          index++
                        )
                          TweenAnimationBuilder<double>(
                            key: ValueKey(
                              'archived-note-${archivedPages[index].id}',
                            ),
                            tween: Tween<double>(begin: 0, end: 1),
                            duration: Duration(
                              milliseconds:
                                  250 + (index.clamp(0, 6) * 28).toInt(),
                            ),
                            curve: Curves.easeOutCubic,
                            builder: (context, value, child) => Opacity(
                              opacity: value,
                              child: Transform.translate(
                                offset: Offset(0, 12 * (1 - value)),
                                child: child,
                              ),
                            ),
                            child: _buildPageCard(
                              archivedPages[index],
                              index,
                              isArabic,
                              categoryColor,
                              draggable: false,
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
    final visiblePages = _filteredPages();
    final visibleArchivedPages = _filteredArchivedPages();
    final queryIsActive = _searchController.text.trim().isNotEmpty;
    final allowReordering =
        !queryIsActive &&
        !_showArchived &&
        !_isLoading &&
        _loadError == null &&
        visiblePages.isNotEmpty;
    final categoryColor = Color(
      widget.category.colorValue ?? const Color(0xFF668274).toARGB32(),
    );

    return Directionality(
      textDirection: isArabic ? TextDirection.rtl : TextDirection.ltr,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          centerTitle: true,
          automaticallyImplyLeading: false,
          leadingWidth: 48,
          leading: IconButton(
            tooltip: _t('خروج', 'Exit', isArabic),
            onPressed: () => Navigator.of(context).maybePop(),
            icon: Icon(Symbols.sensor_door, color: foreground, size: 21),
          ),
          title: Text(
            _categoryDisplayName(isArabic),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: 'PlaypenSansArabic',
              color: foreground,
              fontSize: 15,
              fontWeight: FontWeight.w700,
            ),
          ),
          actions: [
            IconButton(
              tooltip: _t('البحث داخل القسم', 'Search this section', isArabic),
              onPressed: _toggleSearch,
              icon: Icon(
                _isSearchExpanded ? Icons.close_rounded : Icons.search_rounded,
                color: foreground,
              ),
            ),
            PopupMenuButton<String>(
              tooltip: _t(
                _isJournal ? 'مدخلة جديدة' : 'صفحة جديدة',
                _isJournal ? 'New entry' : 'New page',
                isArabic,
              ),
              enabled: !_isLoading && !widget.category.isArchived,
              onSelected: (value) {
                if (value == 'blank') {
                  _openEditor();
                } else if (value == 'template') {
                  _createFromTemplate(isArabic: isArabic);
                }
              },
              itemBuilder: (context) => [
                PopupMenuItem(
                  value: 'blank',
                  child: Text(_t('صفحة فارغة', 'Blank page', isArabic)),
                ),
                PopupMenuItem(
                  value: 'template',
                  child: Text(_t('من قالب', 'From template', isArabic)),
                ),
              ],
              icon: Icon(Icons.add_rounded, color: foreground, size: 25),
            ),
            const SizedBox(width: 4),
          ],
        ),
        body: SafeArea(
          top: false,
          child: Column(
            children: [
              if (_isSearchExpanded)
                _InlinePageSearchField(
                  controller: _searchController,
                  focusNode: _searchFocusNode,
                  isArabic: isArabic,
                  onChanged: () => setState(() {}),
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
                    ? _buildErrorState(isArabic, palette.primary)
                    : NotificationListener<ScrollNotification>(
                        onNotification: _handleArchiveScroll,
                        child: ReorderableListView.builder(
                          physics: const AlwaysScrollableScrollPhysics(),
                          buildDefaultDragHandles: false,
                          padding: const EdgeInsets.fromLTRB(16, 5, 16, 24),
                          itemCount:
                              1 +
                              (visiblePages.isEmpty ? 1 : visiblePages.length),
                          onReorderItem: (oldIndex, newIndex) {
                            if (!allowReordering || oldIndex == 0) return;
                            final oldPageIndex = oldIndex - 1;
                            final newPageIndex = (newIndex - 1).clamp(
                              0,
                              visiblePages.length - 1,
                            );
                            _reorderPages(oldPageIndex, newPageIndex);
                          },
                          proxyDecorator: (child, index, animation) {
                            return AnimatedBuilder(
                              animation: animation,
                              child: child,
                              builder: (context, child) {
                                final elevation = 9 * animation.value;
                                return Transform.scale(
                                  scale: 1 + (.012 * animation.value),
                                  child: Material(
                                    color: Colors.transparent,
                                    elevation: elevation,
                                    borderRadius: BorderRadius.circular(17),
                                    shadowColor: Colors.black.withValues(
                                      alpha: .18,
                                    ),
                                    child: child,
                                  ),
                                );
                              },
                            );
                          },
                          itemBuilder: (context, index) {
                            if (index == 0) {
                              return KeyedSubtree(
                                key: const ValueKey('notes-archive-panel'),
                                child: _buildArchivePanel(
                                  visibleArchivedPages,
                                  isArabic,
                                  categoryColor,
                                ),
                              );
                            }
                            if (visiblePages.isEmpty) {
                              return KeyedSubtree(
                                key: const ValueKey('notes-empty-state'),
                                child: queryIsActive
                                    ? _buildNoResults(isArabic, foreground)
                                    : _buildEmptyState(
                                        isArabic,
                                        palette.primary,
                                      ),
                              );
                            }
                            return _buildPageCard(
                              visiblePages[index - 1],
                              index - 1,
                              isArabic,
                              categoryColor,
                              draggable: allowReordering,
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

  Widget _buildEmptyState(bool isArabic, Color accent) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: OutlinedButton.icon(
          onPressed: () => _openEditor(),
          icon: const Icon(Icons.add_rounded, size: 17),
          label: Text(_t('إنشاء صفحة', 'Create page', isArabic)),
          style: OutlinedButton.styleFrom(
            foregroundColor: accent,
            side: BorderSide(color: accent.withValues(alpha: .35)),
            minimumSize: const Size(150, 36),
            maximumSize: const Size(190, 38),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            textStyle: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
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
            size: 32,
            color: foreground.withValues(alpha: .35),
          ),
          const SizedBox(height: 9),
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

  Widget _buildErrorState(bool isArabic, Color accent) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(26),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.sync_problem_outlined,
              size: 38,
              color: AppColors.errorRed,
            ),
            const SizedBox(height: 12),
            Text(
              _t('تعذر تحميل الصفحات', 'Could not load pages', isArabic),
              style: const TextStyle(
                color: AppColors.textPrimary,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              _loadError ?? '',
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: AppColors.textSecondary,
                fontSize: 12,
              ),
            ),
            const SizedBox(height: 14),
            OutlinedButton.icon(
              onPressed: _loadPages,
              icon: const Icon(Icons.refresh_rounded),
              label: Text(_t('إعادة المحاولة', 'Try again', isArabic)),
              style: OutlinedButton.styleFrom(foregroundColor: accent),
            ),
          ],
        ),
      ),
    );
  }
}

class _InlinePageSearchField extends StatelessWidget {
  const _InlinePageSearchField({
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
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 7),
      child: SizedBox(
        height: 42,
        child: TextField(
          controller: controller,
          focusNode: focusNode,
          onChanged: (_) => onChanged(),
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            hintText: isArabic ? 'ابحث في الصفحات' : 'Search pages',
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

class _NotePageCard extends StatelessWidget {
  const _NotePageCard({
    required this.page,
    required this.title,
    required this.preview,
    required this.dateLabel,
    required this.accent,
    required this.isArabic,
    required this.onTap,
  });

  final NotePage page;
  final String title;
  final String preview;
  final String dateLabel;
  final Color accent;
  final bool isArabic;
  final VoidCallback onTap;

  String _t(String ar, String en) => isArabic ? ar : en;

  @override
  Widget build(BuildContext context) {
    final coverPath = page.coverLocalPath?.trim();
    final coverFile = coverPath == null || coverPath.isEmpty
        ? null
        : File(coverPath);
    final hasCover = coverFile != null && coverFile.existsSync();
    final direction = isArabic ? TextDirection.rtl : TextDirection.ltr;
    final alignment = isArabic ? TextAlign.right : TextAlign.left;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 5),
          child: Column(
            children: [
              Row(
                textDirection: direction,
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 54,
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Padding(
                            padding: const EdgeInsetsDirectional.only(
                              start: 28,
                              end: 42,
                              top: 1,
                              bottom: 15,
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Text(
                                  title.isEmpty
                                      ? _t('ملاحظة بدون عنوان', 'Untitled note')
                                      : title,
                                  textDirection: direction,
                                  textAlign: alignment,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: AppColors.textPrimary,
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                    height: 1.25,
                                  ),
                                ),
                                if (preview.isNotEmpty) ...[
                                  const SizedBox(height: 3),
                                  Text(
                                    preview,
                                    textDirection: direction,
                                    textAlign: alignment,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: AppColors.textSecondary,
                                      fontSize: 10.5,
                                      height: 1.25,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          Positioned.fill(
                            child: NotePageListMetadata(
                              isPinned: page.isPinned,
                              dateLabel: dateLabel,
                              isArabic: isArabic,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (hasCover) ...[
                    const SizedBox(width: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: Image.file(
                        coverFile,
                        width: 31,
                        height: 42,
                        fit: BoxFit.cover,
                        cacheWidth: 93,
                        cacheHeight: 126,
                        errorBuilder: (_, __, ___) => ColoredBox(
                          color: accent.withValues(alpha: .10),
                          child: const SizedBox(width: 31, height: 42),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 4),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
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
