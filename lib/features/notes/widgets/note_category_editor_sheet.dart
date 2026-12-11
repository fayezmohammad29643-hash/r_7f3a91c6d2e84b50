import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../core/constants/app_colors.dart';
import '../models/note_category.dart';
import 'note_category_icon_registry.dart';
import 'package:observant/features/notes/services/note_log_service.dart';

class NoteCategoryDraft {
  const NoteCategoryDraft({
    required this.name,
    this.description,
    this.coverLocalPath,
    required this.iconCodePoint,
    required this.colorValue,
  });

  final String name;
  final String? description;
  final String? coverLocalPath;
  final int iconCodePoint;
  final int colorValue;
}

/// Small editor for creating and customizing a folder in the one notes library.
class NoteCategoryEditorSheet extends StatefulWidget {
  const NoteCategoryEditorSheet({
    super.key,
    this.category,
    required this.accentColor,
    required this.isArabic,
  });

  final NoteCategory? category;
  final Color accentColor;
  final bool isArabic;

  static Future<NoteCategoryDraft?> show(
    BuildContext context, {
    NoteCategory? category,
    required Color accentColor,
    required bool isArabic,
  }) {
    return showModalBottomSheet<NoteCategoryDraft>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => NoteCategoryEditorSheet(
        category: category,
        accentColor: accentColor,
        isArabic: isArabic,
      ),
    );
  }

  @override
  State<NoteCategoryEditorSheet> createState() =>
      _NoteCategoryEditorSheetState();
}

class _NoteCategoryEditorSheetState extends State<NoteCategoryEditorSheet> {
  static const List<Color> _colors = [
    Color(0xFF53766A),
    Color(0xFF7186A5),
    Color(0xFFB87562),
    Color(0xFF9B7897),
    Color(0xFFB18A47),
    Color(0xFF65869A),
    Color(0xFF7F8C61),
    Color(0xFF69717E),
  ];

  late final TextEditingController _nameController;
  late final TextEditingController _descriptionController;
  late int _iconCodePoint;
  late int _colorValue;
  String? _coverPath;
  final List<String> _createdCoverPaths = [];
  bool _submitted = false;
  bool _isPickingCover = false;
  bool _isSaving = false;
  String? _errorText;

  bool get _isEditing => widget.category != null;

  @override
  void initState() {
    super.initState();
    final category = widget.category;
    _nameController = TextEditingController(text: category?.name ?? '');
    _descriptionController =
        TextEditingController(text: category?.description ?? '');
    _iconCodePoint = NoteCategoryIconRegistry.resolve(
      category?.iconCodePoint,
      isJournal: category?.isDefaultJournal == true,
    ).codePoint;
    _colorValue = category?.colorValue ?? widget.accentColor.toARGB32();
    _coverPath = category?.coverLocalPath;
  }

  @override
  void dispose() {
    if (!_submitted) {
      for (final path in _createdCoverPaths) {
        try {
          final file = File(path);
          if (file.existsSync()) file.deleteSync();
        } catch (error, stackTrace) {
          NoteLogService.instance.recordCaught(
            scope: 'notes.widgets.note_category_editor_sheet',
            error: error,
            stackTrace: stackTrace,
          );
        }
      }
    }
    _nameController.dispose();
    _descriptionController.dispose();
    super.dispose();
  }

  String _t(String ar, String en) => widget.isArabic ? ar : en;

  Future<void> _pickCover() async {
    if (_isPickingCover) return;
    setState(() {
      _isPickingCover = true;
      _errorText = null;
    });
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.image,
        allowMultiple: false,
        withData: true,
      );
      if (result == null || result.files.isEmpty) return;

      final picked = result.files.single;
      final bytes = picked.bytes ??
          (picked.path == null ? null : await File(picked.path!).readAsBytes());
      if (bytes == null || bytes.isEmpty) {
        throw StateError(_t('تعذر قراءة الصورة المختارة.', 'The selected image could not be read.'));
      }

      final appDirectory = await getApplicationDocumentsDirectory();
      final coverDirectory = Directory(
        p.join(appDirectory.path, 'notes', 'category_covers'),
      );
      await coverDirectory.create(recursive: true);

      var extension = p.extension(picked.name).toLowerCase();
      if (!const {'.jpg', '.jpeg', '.png', '.webp', '.gif', '.heic'}.contains(extension)) {
        extension = '.jpg';
      }
      final destination = File(
        p.join(
          coverDirectory.path,
          'category_${DateTime.now().microsecondsSinceEpoch}$extension',
        ),
      );
      await destination.writeAsBytes(bytes, flush: true);
      _createdCoverPaths.add(destination.path);
      if (!mounted) return;
      setState(() => _coverPath = destination.path);
    } catch (error, stackTrace) {
      NoteLogService.instance.recordCaught(
        scope: 'notes.widgets.note_category_editor_sheet',
        error: error,
        stackTrace: stackTrace,
      );
      if (!mounted) return;
      setState(() => _errorText = _t('تعذر إضافة صورة الغلاف.', 'Could not add the cover image.'));
    } finally {
      if (mounted) setState(() => _isPickingCover = false);
    }
  }

  void _save() {
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      setState(() => _errorText = _t('اكتب اسم القسم أولاً.', 'Enter a section name first.'));
      return;
    }
    if (_isSaving) return;
    setState(() => _isSaving = true);
    _submitted = true;
    for (final path in _createdCoverPaths.where((path) => path != _coverPath)) {
      try {
        final file = File(path);
        if (file.existsSync()) file.deleteSync();
      } catch (error, stackTrace) {
        NoteLogService.instance.recordCaught(
          scope: 'notes.widgets.note_category_editor_sheet',
          error: error,
          stackTrace: stackTrace,
        );
      }
    }
    Navigator.of(context).pop(
      NoteCategoryDraft(
        name: name,
        description: _descriptionController.text.trim().isEmpty
            ? null
            : _descriptionController.text.trim(),
        coverLocalPath: _coverPath,
        iconCodePoint: _iconCodePoint,
        colorValue: _colorValue,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, 12, 20, 20 + bottomInset),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Center(
                child: Container(
                  width: 42,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppColors.borderLight,
                    borderRadius: BorderRadius.circular(20),
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _isEditing
                          ? _t('تعديل القسم', 'Edit section')
                          : _t('إنشاء قسم جديد', 'Create a section'),
                      style: const TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: 19,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: _t('إغلاق', 'Close'),
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _nameController,
                autofocus: !_isEditing,
                textInputAction: TextInputAction.next,
                maxLength: 40,
                decoration: InputDecoration(
                  labelText: _t('اسم القسم', 'Section name'),
                  hintText: _t('مثلاً: الدراسة أو الأفكار', 'For example: Study or Ideas'),
                  counterText: '',
                  filled: true,
                  fillColor: const Color(0xFFF7F8F7),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(15),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _descriptionController,
                textInputAction: TextInputAction.newline,
                minLines: 2,
                maxLines: 3,
                maxLength: 100,
                decoration: InputDecoration(
                  labelText: _t('وصف اختياري', 'Optional description'),
                  hintText: _t('اكتب نبذة قصيرة عن هذا القسم', 'Add a short description'),
                  counterText: '',
                  filled: true,
                  fillColor: const Color(0xFFF7F8F7),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(15),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                _t('مظهر القسم', 'Section appearance'),
                style: const TextStyle(
                  color: AppColors.textPrimary,
                  fontWeight: FontWeight.w700,
                  fontSize: 14,
                ),
              ),
              const SizedBox(height: 10),
              _buildCoverPicker(),
              const SizedBox(height: 18),
              Text(
                _t('اللون', 'Color'),
                style: const TextStyle(
                  color: AppColors.textPrimary,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 12,
                runSpacing: 10,
                children: _colors.map((color) {
                  final selected = color.toARGB32() == _colorValue;
                  return InkWell(
                    onTap: () => setState(() => _colorValue = color.toARGB32()),
                    customBorder: const CircleBorder(),
                    child: Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: color,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: selected ? AppColors.textPrimary : Colors.transparent,
                          width: selected ? 2.5 : 0,
                        ),
                      ),
                      child: selected
                          ? const Icon(Icons.check_rounded, color: Colors.white, size: 19)
                          : null,
                    ),
                  );
                }).toList(),
              ),
              const SizedBox(height: 18),
              Text(
                _t('الأيقونة', 'Icon'),
                style: const TextStyle(
                  color: AppColors.textPrimary,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 9,
                runSpacing: 9,
                children: NoteCategoryIconRegistry.availableIcons.map((icon) {
                  final selected = icon.codePoint == _iconCodePoint;
                  return InkWell(
                    onTap: () => setState(() => _iconCodePoint = icon.codePoint),
                    borderRadius: BorderRadius.circular(13),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 150),
                      width: 43,
                      height: 43,
                      decoration: BoxDecoration(
                        color: selected
                            ? Color(_colorValue).withValues(alpha: .14)
                            : const Color(0xFFF7F8F7),
                        borderRadius: BorderRadius.circular(13),
                        border: Border.all(
                          color: selected ? Color(_colorValue) : AppColors.borderLight,
                        ),
                      ),
                      child: Icon(
                        icon,
                        size: 21,
                        color: selected ? Color(_colorValue) : AppColors.textSecondary,
                      ),
                    ),
                  );
                }).toList(),
              ),
              if (_errorText != null) ...[
                const SizedBox(height: 12),
                Text(
                  _errorText!,
                  style: const TextStyle(color: AppColors.errorRed, fontSize: 12.5),
                ),
              ],
              const SizedBox(height: 22),
              SizedBox(
                height: 50,
                child: FilledButton(
                  onPressed: _isSaving ? null : _save,
                  style: FilledButton.styleFrom(
                    backgroundColor: Color(_colorValue),
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(15),
                    ),
                  ),
                  child: Text(
                    _isEditing ? _t('حفظ التغييرات', 'Save changes') : _t('إنشاء القسم', 'Create section'),
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCoverPicker() {
    final file = _coverPath == null ? null : File(_coverPath!);
    final hasCover = file != null && file.existsSync();
    final color = Color(_colorValue);
    return Row(
      children: [
        Container(
          width: 84,
          height: 82,
          decoration: BoxDecoration(
            color: color.withValues(alpha: .13),
            borderRadius: BorderRadius.circular(16),
            image: hasCover
                ? DecorationImage(image: FileImage(file), fit: BoxFit.cover)
                : null,
          ),
          child: hasCover
              ? null
              : Icon(
                  NoteCategoryIconRegistry.resolve(
                    _iconCodePoint,
                    isJournal: widget.category?.isDefaultJournal == true,
                  ),
                  color: color,
                  size: 33,
                ),
        ),
        const SizedBox(width: 13),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _t('غلاف القسم', 'Section cover'),
                style: const TextStyle(
                  color: AppColors.textPrimary,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                _t('يمكنك استخدام صورة أو الاكتفاء بالأيقونة.', 'Use an image or keep the icon.'),
                style: const TextStyle(
                  color: AppColors.textSecondary,
                  fontSize: 11.5,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: _isPickingCover ? null : _pickCover,
                    icon: _isPickingCover
                        ? const SizedBox(
                            width: 15,
                            height: 15,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.image_outlined, size: 17),
                    label: Text(_t('اختيار صورة', 'Choose image')),
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 11),
                    ),
                  ),
                  if (_coverPath != null)
                    TextButton(
                      onPressed: () => setState(() => _coverPath = null),
                      child: Text(_t('إزالة', 'Remove')),
                    ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}
