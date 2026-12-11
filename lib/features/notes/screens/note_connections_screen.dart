import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/constants/app_colors.dart';
import '../../settings/providers/settings_provider.dart';
import '../data/notes_repository.dart';
import '../models/note_category.dart';
import '../models/note_link.dart';
import '../models/note_page.dart';
import '../models/note_page_collection_entry.dart';
import '../services/note_link_navigation.dart';
import 'note_markdown_editor_screen.dart';

import 'package:observant/features/notes/services/note_log_service.dart';

/// Manages references attached to one note page. Linked entities remain in
/// their original Observant feature and are opened through typed adapters.
class NoteConnectionsScreen extends StatefulWidget {
  const NoteConnectionsScreen({
    super.key,
    required this.category,
    required this.page,
    this.initialTag,
  });

  final NoteCategory category;
  final NotePage page;
  final String? initialTag;

  @override
  State<NoteConnectionsScreen> createState() => _NoteConnectionsScreenState();
}

class _NoteConnectionsScreenState extends State<NoteConnectionsScreen> {
  final NotesRepository _repository = NotesRepository();
  List<NoteLink> _links = const [];
  List<NotePageCollectionEntry> _backlinks = const [];
  List<NotePageCollectionEntry> _smartConnections = const [];
  List<String> _tags = const [];
  bool _isLoading = true;
  String? _error;

  bool get _isArabic => context.read<SettingsProvider>().languageCode == 'ar';

  @override
  void initState() {
    super.initState();
    _loadLinks().then((_) {
      final tag = widget.initialTag?.trim();
      if (tag == null || tag.isEmpty) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _openTag(tag);
      });
    });
  }

  Future<void> _loadLinks() async {
    try {
      final results = await Future.wait([
        _repository.getLinks(widget.page.id),
        _repository.getPageBacklinks(widget.page.id),
        _repository.getPageTags(widget.page.id),
        _repository.getSmartConnections(widget.page.id),
      ]);
      final links = results[0] as List<NoteLink>;
      if (!mounted) return;
      setState(() {
        _links = links
            .where((link) => link.targetType != 'obsidian_tag')
            .toList(growable: false);
        _backlinks = results[1] as List<NotePageCollectionEntry>;
        _tags = results[2] as List<String>;
        _smartConnections = results[3] as List<NotePageCollectionEntry>;
        _isLoading = false;
        _error = null;
      });
    } catch (error, stackTrace) {
      NoteLogService.instance.recordCaught(
        scope: 'notes.screens.note_connections_screen',
        error: error,
        stackTrace: stackTrace,
      );
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _error = error.toString();
      });
    }
  }

  Future<void> _editMarkdownLinks() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        settings: RouteSettings(
          name: '/notes/page/${widget.page.id}/edit-links',
        ),
        builder: (_) => NoteMarkdownEditorScreen(
          category: widget.category,
          page: widget.page,
        ),
      ),
    );
    if (mounted) await _loadLinks();
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _openPage(NotePageCollectionEntry entry) async {
    final category = await _repository.getCategoryById(entry.page.categoryId);
    if (!mounted) return;
    if (category == null ||
        category.isArchived ||
        entry.page.deletedAt != null) {
      _showMessage(
        _isArabic
            ? 'الصفحة المرتبطة غير متاحة.'
            : 'The linked note is unavailable.',
      );
      return;
    }
    await NoteLinkNavigation.open(
      context,
      NoteLink(
        id: 'backlink-navigation',
        pageId: widget.page.id,
        targetType: 'obsidian_page',
        targetId: entry.page.id,
        metadata: {'target_title': entry.page.title},
        createdAt: DateTime.now(),
      ),
      isArabic: _isArabic,
    );
    if (mounted) await _loadLinks();
  }

  Future<void> _openTag(String tag) async {
    try {
      final entries = (await _repository.getPagesByTag(tag))
          .where((entry) => entry.page.id != widget.page.id)
          .toList(growable: false);
      if (!mounted) return;
      if (entries.isEmpty) {
        _showMessage(
          _isArabic
              ? 'لا توجد صفحات أخرى بهذا الوسم.'
              : 'No other notes use this tag.',
        );
        return;
      }
      final selected = await showModalBottomSheet<NotePageCollectionEntry>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        backgroundColor: Colors.white,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        builder: (sheetContext) => SizedBox(
          height: MediaQuery.sizeOf(sheetContext).height * .66,
          child: Column(
            children: [
              const SizedBox(height: 12),
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: const Color(0xFFD9DEE7),
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(18),
                child: Row(
                  children: [
                    const Icon(
                      Icons.tag_rounded,
                      color: AppColors.textSecondary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '#$tag',
                        style: const TextStyle(
                          color: AppColors.textPrimary,
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView.separated(
                  itemCount: entries.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final entry = entries[index];
                    final title = entry.page.title.trim().isEmpty
                        ? (_isArabic ? 'ملاحظة بدون عنوان' : 'Untitled note')
                        : entry.page.title;
                    return ListTile(
                      leading: const Icon(Icons.sticky_note_2_outlined),
                      title: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(entry.categoryName),
                      onTap: () => Navigator.pop(sheetContext, entry),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      );
      if (selected != null && mounted) await _openPage(selected);
    } catch (error, stackTrace) {
      NoteLogService.instance.recordCaught(
        scope: 'notes.screens.note_connections_screen',
        error: error,
        stackTrace: stackTrace,
      );
      if (mounted) _showMessage(error.toString());
    }
  }

  Widget _sectionHeader(String title, IconData icon) {
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(2, 12, 2, 8),
      child: Row(
        children: [
          Icon(icon, size: 18, color: AppColors.textSecondary),
          const SizedBox(width: 8),
          Text(
            title,
            style: const TextStyle(
              color: AppColors.textPrimary,
              fontWeight: FontWeight.w700,
              fontSize: 14,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsProvider>();
    final palette = settings.currentPalette;
    final isArabic = settings.languageCode == 'ar';

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        centerTitle: true,
        title: Text(
          isArabic ? 'الروابط والمراجع' : 'Links & references',
          style: TextStyle(
            color: settings.appBackgroundTextColor,
            fontSize: 17,
            fontWeight: FontWeight.w700,
          ),
        ),
        actions: [
          IconButton(
            tooltip: isArabic
                ? 'تحرير روابط Markdown'
                : 'Edit Markdown references',
            onPressed: _editMarkdownLinks,
            icon: Icon(
              Icons.edit_note_rounded,
              color: settings.appBackgroundTextColor,
            ),
          ),
          const SizedBox(width: 6),
        ],
      ),
      body: SafeArea(
        child: _isLoading
            ? Center(child: CircularProgressIndicator(color: palette.primary))
            : _error != null
            ? Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      isArabic
                          ? 'تعذر تحميل الروابط.'
                          : 'Could not load references.',
                    ),
                    TextButton(
                      onPressed: _loadLinks,
                      child: Text(isArabic ? 'إعادة المحاولة' : 'Retry'),
                    ),
                  ],
                ),
              )
            : _links.isEmpty &&
                  _backlinks.isEmpty &&
                  _tags.isEmpty &&
                  _smartConnections.isEmpty
            ? _buildEmpty(isArabic, palette.primary)
            : ListView(
                padding: const EdgeInsets.fromLTRB(18, 8, 18, 28),
                children: [
                  if (_tags.isNotEmpty) ...[
                    _sectionHeader(
                      isArabic ? 'الوسوم' : 'Tags',
                      Icons.tag_rounded,
                    ),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final tag in _tags)
                          ActionChip(
                            avatar: const Icon(Icons.tag_rounded, size: 15),
                            label: Text('#$tag'),
                            onPressed: () => _openTag(tag),
                          ),
                      ],
                    ),
                  ],
                  if (_backlinks.isNotEmpty) ...[
                    _sectionHeader(
                      isArabic ? 'الروابط الواردة' : 'Backlinks',
                      Icons.call_received_rounded,
                    ),
                    for (final entry in _backlinks)
                      Card(
                        margin: const EdgeInsets.only(bottom: 8),
                        child: ListTile(
                          leading: const Icon(Icons.sticky_note_2_outlined),
                          title: Text(
                            entry.page.title.trim().isEmpty
                                ? (isArabic
                                      ? 'ملاحظة بدون عنوان'
                                      : 'Untitled note')
                                : entry.page.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            [entry.categoryName, entry.preview]
                                .where((value) => value.trim().isNotEmpty)
                                .join(' · '),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: const Icon(Icons.chevron_right_rounded),
                          onTap: () => _openPage(entry),
                        ),
                      ),
                  ],
                  if (_links.isNotEmpty) ...[
                    _sectionHeader(
                      isArabic ? 'الروابط والمراجع' : 'Links & references',
                      Icons.link_rounded,
                    ),
                    for (final link in _links)
                      _buildLinkCard(link, isArabic, palette.primary),
                  ],
                  if (_smartConnections.isNotEmpty) ...[
                    _sectionHeader(
                      isArabic ? 'ملاحظات مرتبطة' : 'Related notes',
                      Icons.hub_outlined,
                    ),
                    for (final entry in _smartConnections)
                      Card(
                        margin: const EdgeInsets.only(bottom: 8),
                        child: ListTile(
                          leading: const Icon(Icons.hub_outlined),
                          title: Text(
                            entry.page.title.trim().isEmpty
                                ? (isArabic
                                      ? 'ملاحظة بدون عنوان'
                                      : 'Untitled note')
                                : entry.page.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            '${entry.categoryName} · ${entry.preview} ${isArabic ? 'صلة مشتركة' : 'shared connections'}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: const Icon(Icons.chevron_right_rounded),
                          onTap: () => _openPage(entry),
                        ),
                      ),
                  ],
                ],
              ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _editMarkdownLinks,
        backgroundColor: palette.primary,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.edit_note_rounded),
        label: Text(isArabic ? 'تحرير روابط Markdown' : 'Edit Markdown links'),
      ),
    );
  }

  Widget _buildEmpty(bool isArabic, Color accent) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.hub_outlined,
              size: 46,
              color: accent.withValues(alpha: .8),
            ),
            const SizedBox(height: 12),
            Text(
              isArabic
                  ? 'لا توجد روابط لهذه الصفحة بعد'
                  : 'No references for this note yet',
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: AppColors.textPrimary,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 7),
            Text(
              isArabic
                  ? 'تُستخرج الروابط والوسوم تلقائيًا من نص Markdown. حرّر نص الملاحظة لإضافة مرجع أو حذفه.'
                  : 'Links and tags are extracted from Markdown. Edit the note source to add or remove a reference.',
              style: const TextStyle(
                color: AppColors.textSecondary,
                fontSize: 13,
                height: 1.6,
              ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLinkCard(NoteLink link, bool isArabic, Color accent) {
    final status = link.metadata['status']?.toString() ?? '';
    final statusLabel = switch (status) {
      'broken' => isArabic ? 'رابط غير موجود' : 'Broken reference',
      'ambiguous' => isArabic ? 'رابط ملتبس' : 'Ambiguous reference',
      'unresolved_anchor' => isArabic ? 'المقطع غير موجود' : 'Missing anchor',
      'unresolved' => isArabic ? 'لم يُحل بعد' : 'Unresolved',
      'reserved' => isArabic ? 'نوع محجوز' : 'Reserved type',
      'inert' => isArabic ? 'رابط غير نشط' : 'Inactive reference',
      _ => '',
    };
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => NoteLinkNavigation.open(context, link, isArabic: isArabic),
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(14, 12, 14, 12),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: .09),
                  borderRadius: BorderRadius.circular(13),
                ),
                child: Icon(
                  NoteLinkNavigation.icon(link.targetType),
                  color: accent,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      NoteLinkNavigation.label(link, isArabic: isArabic),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: AppColors.textPrimary,
                        fontWeight: FontWeight.w700,
                        fontSize: 13.5,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      [
                        NoteLinkNavigation.typeLabel(
                          link.targetType,
                          isArabic: isArabic,
                        ),
                        if (statusLabel.isNotEmpty) statusLabel,
                      ].join(' · '),
                      style: const TextStyle(
                        color: AppColors.textMuted,
                        fontSize: 11.5,
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(
                Icons.chevron_right_rounded,
                color: AppColors.textMuted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
