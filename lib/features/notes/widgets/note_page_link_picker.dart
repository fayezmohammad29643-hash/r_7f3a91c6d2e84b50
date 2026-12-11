import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/constants/app_colors.dart';
import '../data/notes_repository.dart';
import '../models/note_page.dart';
import '../models/note_page_collection_entry.dart';

/// Searchable picker for linking one note page to another.
///
/// The result is only a reference to an existing page. It does not duplicate
/// content or create a parent/child relationship in the notes database.
class NotePageLinkPicker extends StatefulWidget {
  const NotePageLinkPicker({
    super.key,
    required this.repository,
    required this.isArabic,
    this.excludePageId,
  });

  final NotesRepository repository;
  final bool isArabic;
  final String? excludePageId;

  static Future<NotePage?> show(
    BuildContext context, {
    required NotesRepository repository,
    required bool isArabic,
    String? excludePageId,
  }) {
    return showModalBottomSheet<NotePage>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (_) => NotePageLinkPicker(
        repository: repository,
        isArabic: isArabic,
        excludePageId: excludePageId,
      ),
    );
  }

  @override
  State<NotePageLinkPicker> createState() => _NotePageLinkPickerState();
}

class _NotePageLinkPickerState extends State<NotePageLinkPicker> {
  final TextEditingController _queryController = TextEditingController();
  Timer? _debounce;
  Future<List<NotePageCollectionEntry>>? _results;
  String _query = '';

  String _t(String ar, String en) => widget.isArabic ? ar : en;

  @override
  void dispose() {
    _debounce?.cancel();
    _queryController.dispose();
    super.dispose();
  }

  void _search(String value) {
    _debounce?.cancel();
    final normalized = value.trim();
    setState(() {
      _query = normalized;
      _results = null;
    });
    if (normalized.isEmpty) return;
    _debounce = Timer(const Duration(milliseconds: 220), () {
      if (!mounted) return;
      setState(() {
        _results = widget.repository.searchPageEntries(normalized, limit: 35);
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * .72,
        child: Column(
          children: [
            const SizedBox(height: 10),
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: const Color(0xFFD9DEE7),
                borderRadius: BorderRadius.circular(4),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 12),
              child: Row(
                children: [
                  const Icon(Icons.link_rounded, color: AppColors.textSecondary),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Text(
                      _t('ربط بصفحة أخرى', 'Link to another page'),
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
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TextField(
                controller: _queryController,
                autofocus: true,
                textInputAction: TextInputAction.search,
                onChanged: _search,
                decoration: InputDecoration(
                  hintText: _t('ابحث باسم الصفحة...', 'Search pages by title...'),
                  prefixIcon: const Icon(Icons.search_rounded),
                  suffixIcon: _query.isEmpty
                      ? null
                      : IconButton(
                          tooltip: _t('مسح البحث', 'Clear search'),
                          onPressed: () {
                            _queryController.clear();
                            _search('');
                          },
                          icon: const Icon(Icons.close_rounded),
                        ),
                  filled: true,
                  fillColor: const Color(0xFFF5F7FA),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(13),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: _query.isEmpty
                  ? Center(
                      child: Text(
                        _t('اكتب جزءًا من عنوان الصفحة للبحث.', 'Type part of a page title to search.'),
                        style: const TextStyle(color: AppColors.textMuted, fontSize: 13),
                      ),
                    )
                  : _results == null
                      ? const Center(child: CircularProgressIndicator())
                      : FutureBuilder<List<NotePageCollectionEntry>>(
                          future: _results,
                          builder: (context, snapshot) {
                            if (snapshot.connectionState != ConnectionState.done) {
                              return const Center(child: CircularProgressIndicator());
                            }
                            if (snapshot.hasError) {
                              return Center(
                                child: Text(
                                  _t('تعذر البحث في الصفحات.', 'Could not search pages.'),
                                  style: const TextStyle(color: AppColors.textMuted),
                                ),
                              );
                            }
                            final entries = (snapshot.data ?? const [])
                                .where((entry) => entry.page.id != widget.excludePageId)
                                .toList(growable: false);
                            if (entries.isEmpty) {
                              return Center(
                                child: Text(
                                  _t('لا توجد صفحات مطابقة.', 'No matching pages found.'),
                                  style: const TextStyle(color: AppColors.textMuted),
                                ),
                              );
                            }
                            return ListView.separated(
                              padding: const EdgeInsets.fromLTRB(12, 4, 12, 22),
                              itemCount: entries.length,
                              separatorBuilder: (_, __) => const Divider(height: 1, indent: 54),
                              itemBuilder: (context, index) {
                                final entry = entries[index];
                                final title = entry.page.title.trim().isEmpty
                                    ? _t('ملاحظة بدون عنوان', 'Untitled note')
                                    : entry.page.title;
                                return ListTile(
                                  leading: CircleAvatar(
                                    backgroundColor: const Color(0xFFF0F3F7),
                                    child: const Icon(
                                      Icons.sticky_note_2_outlined,
                                      color: AppColors.textSecondary,
                                      size: 19,
                                    ),
                                  ),
                                  title: Text(
                                    title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: AppColors.textPrimary,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  subtitle: Text(
                                    [entry.categoryName, entry.preview]
                                        .where((part) => part.trim().isNotEmpty)
                                        .join(' · '),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  onTap: () => Navigator.pop(context, entry.page),
                                );
                              },
                            );
                          },
                        ),
            ),
          ],
        ),
      ),
    );
  }
}
