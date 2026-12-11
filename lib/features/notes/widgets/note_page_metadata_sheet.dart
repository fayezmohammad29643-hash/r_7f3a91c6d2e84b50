import 'package:flutter/material.dart';

import '../data/notes_repository.dart';
import '../utils/note_page_metadata_codec.dart';
import 'package:observant/features/notes/services/note_log_service.dart';

class NotePageMetadataSheet {
  NotePageMetadataSheet._();

  static Future<bool?> show(
    BuildContext context, {
    required NotesRepository repository,
    required String pageId,
    required bool isArabic,
  }) {
    return showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (_) => _NotePageMetadataSheetBody(
        repository: repository,
        pageId: pageId,
        isArabic: isArabic,
      ),
    );
  }
}

class _PropertyDraft {
  _PropertyDraft({String key = '', String value = '', this.type = 'text', this.boolValue = false})
      : keyController = TextEditingController(text: key),
        valueController = TextEditingController(text: value);

  final TextEditingController keyController;
  final TextEditingController valueController;
  String type;
  bool boolValue;

  void dispose() {
    keyController.dispose();
    valueController.dispose();
  }
}

class _NotePageMetadataSheetBody extends StatefulWidget {
  const _NotePageMetadataSheetBody({
    required this.repository,
    required this.pageId,
    required this.isArabic,
  });

  final NotesRepository repository;
  final String pageId;
  final bool isArabic;

  @override
  State<_NotePageMetadataSheetBody> createState() => _NotePageMetadataSheetBodyState();
}

class _NotePageMetadataSheetBodyState extends State<_NotePageMetadataSheetBody> {
  final TextEditingController _aliasController = TextEditingController();
  final List<String> _aliases = [];
  final List<_PropertyDraft> _properties = [];
  bool _loading = true;
  bool _loadFailed = false;
  bool _saving = false;
  String? _error;

  String _t(String ar, String en) => widget.isArabic ? ar : en;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _aliasController.dispose();
    for (final property in _properties) {
      property.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    if (mounted && !_loading) {
      setState(() {
        _loading = true;
        _loadFailed = false;
        _error = null;
      });
    } else {
      _loadFailed = false;
      _error = null;
    }
    try {
      final values = await Future.wait([
        widget.repository.getPageAliases(widget.pageId),
        widget.repository.getPagePropertyValues(widget.pageId),
      ]);
      if (!mounted) return;
      _aliases.addAll(values[0] as List<String>);
      final properties = values[1] as List<NotePagePropertyValue>;
      _properties.addAll(properties.map((entry) => _PropertyDraft(
        key: entry.key,
        value: NotePageMetadataCodec.editorTextFor(entry),
        type: entry.type,
        boolValue: entry.type == 'checkbox' && entry.value == true,
      )));
      if (_properties.isEmpty) _properties.add(_PropertyDraft());
      setState(() => _loading = false);
    } catch (error, stackTrace) {
      NoteLogService.instance.recordCaught(
        scope: 'notes.widgets.note_page_metadata_sheet',
        error: error,
        stackTrace: stackTrace,
      );
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadFailed = true;
        _error = error.toString();
      });
    }
  }

  void _addAlias() {
    final value = _aliasController.text.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (value.isEmpty) return;
    final normalized = value.toLowerCase();
    if (_aliases.any((item) => item.toLowerCase() == normalized)) {
      _aliasController.clear();
      return;
    }
    setState(() {
      _aliases.add(value);
      _aliasController.clear();
    });
  }

  void _addProperty() => setState(() => _properties.add(_PropertyDraft()));

  void _removeProperty(_PropertyDraft property) {
    setState(() => _properties.remove(property));
    property.dispose();
  }

  Future<void> _save() async {
    if (_saving || _loading || _loadFailed) return;
    final values = <NotePagePropertyValue>[];
    final normalizedKeys = <String>{};
    for (final property in _properties) {
      final key = property.keyController.text.trim().replaceAll(RegExp(r'\s+'), ' ');
      final rawValue = property.type == 'checkbox'
          ? property.boolValue.toString()
          : property.valueController.text;
      if (key.isEmpty && (property.type == 'checkbox' || rawValue.trim().isEmpty)) continue;
      if (key.isEmpty) {
        setState(() => _error = _t(
          'أدخل اسم الخاصية.',
          'Enter a property name.',
        ));
        return;
      }
      if (!normalizedKeys.add(key.toLowerCase())) {
        setState(() => _error = _t(
          'لا يمكن تكرار اسم الخاصية.',
          'Property names must be unique.',
        ));
        return;
      }
      final parsed = NotePageMetadataCodec.parseEditorValue(property.type, rawValue);
      if (parsed == null) {
        setState(() => _error = _t(
          'قيمة الخاصية غير صالحة لنوعها.',
          'The property value is invalid for its selected type.',
        ));
        return;
      }
      values.add(NotePagePropertyValue(key: key, type: property.type, value: parsed));
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.repository.saveTypedPageMetadata(
        pageId: widget.pageId,
        aliases: _aliases,
        properties: values,
      );
      if (mounted) Navigator.of(context).pop(true);
    } catch (error, stackTrace) {
      NoteLogService.instance.recordCaught(
        scope: 'notes.widgets.note_page_metadata_sheet',
        error: error,
        stackTrace: stackTrace,
      );
      if (!mounted) return;
      setState(() {
        _saving = false;
        final rawError = error.toString();
        _error = rawError.contains('alias_conflict')
            ? _t('هذا الاسم مستخدم بالفعل في صفحة أخرى.', 'This alias is already used by another note.')
            : rawError;
      });
    }
  }

  String _propertyTypeLabel(String type) => switch (type) {
        'list' => _t('قائمة', 'List'),
        'number' => _t('رقم', 'Number'),
        'checkbox' => _t('مربع اختيار', 'Checkbox'),
        'date' => _t('تاريخ', 'Date'),
        'datetime' => _t('تاريخ ووقت', 'Date & time'),
        'tags' => _t('وسوم', 'Tags'),
        _ => _t('نص', 'Text'),
      };

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: bottom),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * .84,
        child: Column(
          children: [
            const SizedBox(height: 10),
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(color: const Color(0xFFD9DEE7), borderRadius: BorderRadius.circular(8)),
            ),
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(18, 14, 12, 10),
              child: Row(
                children: [
                  const Icon(Icons.sell_outlined, color: Color(0xFF64748B)),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Text(
                      _t('أسماء الصفحة وخصائصها', 'Page aliases & properties'),
                      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: Color(0xFF172033)),
                    ),
                  ),
                  IconButton(
                    tooltip: _t('إغلاق', 'Close'),
                    onPressed: _saving ? null : () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _loadFailed
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(20),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(_error ?? _t('تعذر تحميل البيانات.', 'Could not load metadata.'), textAlign: TextAlign.center),
                                const SizedBox(height: 8),
                                TextButton.icon(
                                  onPressed: _load,
                                  icon: const Icon(Icons.refresh_rounded),
                                  label: Text(_t('إعادة المحاولة', 'Retry')),
                                ),
                              ],
                            ),
                          ),
                        )
                      : ListView(
                          padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
                          children: [
                            Text(_t('الأسماء البديلة', 'Aliases'), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14, color: Color(0xFF172033))),
                            const SizedBox(height: 5),
                            Text(
                              _t('يمكن فتح الصفحة باستخدام أي اسم بديل في روابط [[Wiki]].', 'Use any alias to resolve [[Wiki]] links to this page.'),
                              style: const TextStyle(fontSize: 12, color: Color(0xFF64748B), height: 1.45),
                            ),
                            const SizedBox(height: 10),
                            Row(
                              children: [
                                Expanded(
                                  child: TextField(
                                    controller: _aliasController,
                                    textInputAction: TextInputAction.done,
                                    onSubmitted: (_) => _addAlias(),
                                    decoration: InputDecoration(
                                      hintText: _t('اسم بديل جديد', 'Add an alias'),
                                      isDense: true,
                                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                IconButton.filled(
                                  tooltip: _t('إضافة اسم', 'Add alias'),
                                  onPressed: _addAlias,
                                  icon: const Icon(Icons.add_rounded),
                                ),
                              ],
                            ),
                            if (_aliases.isNotEmpty) ...[
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 7,
                                runSpacing: 7,
                                children: _aliases.map((alias) => InputChip(
                                  label: Text(alias),
                                  onDeleted: _saving ? null : () => setState(() => _aliases.remove(alias)),
                                )).toList(growable: false),
                              ),
                            ],
                            const SizedBox(height: 22),
                            Row(
                              children: [
                                Expanded(child: Text(_t('خصائص الصفحة', 'Page properties'), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14, color: Color(0xFF172033)))),
                                TextButton.icon(onPressed: _saving ? null : _addProperty, icon: const Icon(Icons.add_rounded, size: 18), label: Text(_t('إضافة', 'Add'))),
                              ],
                            ),
                            Text(
                              _t('أضف معلومات منظمة مثل الحالة أو الأولوية أو التصنيف. هذه القيم قابلة للبحث.', 'Add structured values such as status, priority, or category. These values are searchable.'),
                              style: const TextStyle(fontSize: 12, color: Color(0xFF64748B), height: 1.45),
                            ),
                            const SizedBox(height: 9),
                            for (final property in _properties)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 12),
                                child: Column(
                                  children: [
                                    Row(
                                      children: [
                                        Expanded(
                                          child: TextField(
                                            controller: property.keyController,
                                            decoration: InputDecoration(
                                              hintText: _t('اسم الخاصية', 'Property name'),
                                              isDense: true,
                                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(11)),
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 7),
                                        SizedBox(
                                          width: 126,
                                          child: DropdownButtonFormField<String>(
                                            initialValue: property.type,
                                            isDense: true,
                                            decoration: InputDecoration(
                                              isDense: true,
                                              contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
                                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(11)),
                                            ),
                                            items: NotePageMetadataCodec.supportedPropertyTypes.map((type) => DropdownMenuItem(
                                              value: type,
                                              child: Text(_propertyTypeLabel(type), overflow: TextOverflow.ellipsis),
                                            )).toList(growable: false),
                                            onChanged: _saving ? null : (value) {
                                              if (value != null) setState(() => property.type = value);
                                            },
                                          ),
                                        ),
                                        IconButton(
                                          tooltip: _t('حذف الخاصية', 'Remove property'),
                                          onPressed: _saving ? null : () => _removeProperty(property),
                                          icon: const Icon(Icons.remove_circle_outline_rounded, color: Color(0xFF94A3B8), size: 20),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 7),
                                    if (property.type == 'checkbox')
                                      SwitchListTile.adaptive(
                                        contentPadding: const EdgeInsets.symmetric(horizontal: 5),
                                        dense: true,
                                        value: property.boolValue,
                                        title: Text(_t('مفعّل', 'Enabled')),
                                        onChanged: _saving ? null : (value) => setState(() => property.boolValue = value),
                                      )
                                    else
                                      TextField(
                                        controller: property.valueController,
                                        minLines: 1,
                                        maxLines: property.type == 'list' || property.type == 'tags' ? 3 : 1,
                                        keyboardType: property.type == 'number'
                                            ? const TextInputType.numberWithOptions(decimal: true, signed: true)
                                            : TextInputType.text,
                                        decoration: InputDecoration(
                                          hintText: switch (property.type) {
                                            'list' => _t('قيم مفصولة بفواصل', 'Comma-separated values'),
                                            'tags' => _t('وسوم مفصولة بفواصل', 'Comma-separated tags'),
                                            'number' => _t('أدخل رقمًا', 'Enter a number'),
                                            'date' => 'YYYY-MM-DD',
                                            'datetime' => 'YYYY-MM-DDTHH:mm',
                                            _ => _t('القيمة', 'Value'),
                                          },
                                          isDense: true,
                                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(11)),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            if (_error != null)
                              Padding(
                                padding: const EdgeInsets.only(top: 8),
                                child: Text(_error!, style: const TextStyle(color: Colors.red, fontSize: 12)),
                              ),
                          ],
                        ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 10, 18, 16),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _loading || _loadFailed || _saving ? null : _save,
                  icon: _saving
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : const Icon(Icons.save_outlined),
                  label: Text(_saving ? _t('جارٍ الحفظ...', 'Saving...') : _t('حفظ البيانات', 'Save metadata')),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
