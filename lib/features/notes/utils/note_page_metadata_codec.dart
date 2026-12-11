/// Normalization and typed-value helpers for page aliases and Properties.
///
/// Property values are stored in the existing `note_links.metadata_json`
/// payload. This keeps the metadata model extensible without a schema change.
class NotePageMetadataCodec {
  NotePageMetadataCodec._();

  static const supportedPropertyTypes = <String>{
    'text',
    'list',
    'number',
    'checkbox',
    'date',
    'datetime',
    'tags',
  };

  static List<String> normalizeAliases(Iterable<String> values, {String title = ''}) {
    final seen = <String>{};
    final normalizedTitle = _normalize(title);
    final result = <String>[];
    for (final raw in values) {
      final value = raw.trim().replaceAll(RegExp(r'\s+'), ' ');
      final key = _normalize(value);
      if (key.isEmpty || key == normalizedTitle || !seen.add(key)) continue;
      result.add(value);
    }
    return List.unmodifiable(result);
  }

  static Map<String, String> normalizeProperties(Map<String, String> values) {
    final result = <String, String>{};
    final seen = <String>{};
    for (final entry in values.entries) {
      final label = entry.key.trim().replaceAll(RegExp(r'\s+'), ' ');
      final value = entry.value.trim();
      final key = _normalize(label);
      if (key.isEmpty || value.isEmpty || !seen.add(key)) continue;
      result[label] = value;
    }
    return Map.unmodifiable(result);
  }

  static List<NotePagePropertyValue> normalizeTypedProperties(
    Iterable<NotePagePropertyValue> values,
  ) {
    final result = <NotePagePropertyValue>[];
    final seen = <String>{};
    for (final item in values) {
      final key = item.key.trim().replaceAll(RegExp(r'\s+'), ' ');
      final normalizedKey = _normalize(key);
      if (key.isEmpty || !seen.add(normalizedKey)) continue;
      final type = supportedPropertyTypes.contains(item.type.toLowerCase())
          ? item.type.toLowerCase()
          : 'text';
      final value = normalizeTypedValue(type, item.value);
      if (value == null) continue;
      result.add(NotePagePropertyValue(key: key, type: type, value: value));
    }
    return List.unmodifiable(result);
  }

  /// Converts an editor string into the value shape stored in SQLite JSON.
  /// Returns null when the value is invalid or empty.
  static Object? parseEditorValue(String type, String raw) {
    final normalizedType = type.toLowerCase();
    final value = raw.trim();
    switch (normalizedType) {
      case 'text':
        return value.isEmpty ? null : value;
      case 'list':
      case 'tags':
        final values = value
            .split(RegExp(r'[,\n]'))
            .map((item) => item.trim())
            .where((item) => item.isNotEmpty)
            .toList(growable: false);
        return values.isEmpty ? null : List<String>.unmodifiable(values);
      case 'number':
        if (value.isEmpty) return null;
        final parsed = num.tryParse(value);
        return parsed != null && parsed.isFinite ? parsed : null;
      case 'date':
        if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) return null;
        final date = DateTime.tryParse(value);
        if (date == null || _dateOnly(date) != value) return null;
        return value;
      case 'datetime':
        final dateTime = DateTime.tryParse(value);
        return dateTime?.toIso8601String();
      case 'checkbox':
        if (value.isEmpty) return null;
        if (const {'true', '1', 'yes', 'on'}.contains(value.toLowerCase())) return true;
        if (const {'false', '0', 'no', 'off'}.contains(value.toLowerCase())) return false;
        return null;
      default:
        return value.isEmpty ? null : value;
    }
  }

  static Object? normalizeTypedValue(String type, Object? value) {
    if (value == null) return null;
    switch (type) {
      case 'text':
        final text = value.toString().trim();
        return text.isEmpty ? null : text;
      case 'list':
      case 'tags':
        final items = value is List ? value : value.toString().split(RegExp(r'[,\n]'));
        final normalized = items
            .map((item) => item.toString().trim())
            .where((item) => item.isNotEmpty)
            .toList(growable: false);
        return normalized.isEmpty ? null : List<String>.unmodifiable(normalized);
      case 'number':
        if (value is num) return value.isFinite ? value : null;
        final parsed = num.tryParse(value.toString().trim());
        return parsed != null && parsed.isFinite ? parsed : null;
      case 'checkbox':
        if (value is bool) return value;
        final text = value.toString().toLowerCase().trim();
        if (const {'true', '1', 'yes', 'on'}.contains(text)) return true;
        if (const {'false', '0', 'no', 'off'}.contains(text)) return false;
        return null;
      case 'date':
        final text = value.toString().trim();
        if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(text)) return null;
        final date = DateTime.tryParse(text);
        return date != null && _dateOnly(date) == text ? text : null;
      case 'datetime':
        final dateTime = DateTime.tryParse(value.toString());
        return dateTime?.toIso8601String();
      default:
        final text = value.toString().trim();
        return text.isEmpty ? null : text;
    }
  }

  static String editorTextFor(NotePagePropertyValue property) {
    final value = property.value;
    if (value is List) return value.map((item) => item.toString()).join(', ');
    if (value is DateTime) return value.toIso8601String();
    return value?.toString() ?? '';
  }

  static String normalizeIdentifier(String value) => _normalize(value);

  static String _dateOnly(DateTime value) =>
      '${value.year.toString().padLeft(4, '0')}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';

  static String _normalize(String value) =>
      value.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();
}

class NotePagePropertyValue {
  const NotePagePropertyValue({
    required this.key,
    required this.type,
    required this.value,
  });

  final String key;
  final String type;
  final Object? value;
}
