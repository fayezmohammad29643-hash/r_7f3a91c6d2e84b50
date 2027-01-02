/// Canonical Arabic search normalization shared by every Quran search entry point.
/// The original Quran text is never rewritten; normalization is applied only at query time.
class QuranSearchNormalizer {
  QuranSearchNormalizer._();

  static final List<String> _removedMarks = [
    'ً', 'ٌ', 'ٍ', 'َ', 'ُ', 'ِ', 'ّ', 'ْ', 'ٓ', 'ٔ', 'ٕ',
    'ٰ', '۩', 'ـ',
    ...List.generate(
      0x06ED - 0x06D6 + 1,
      (index) => String.fromCharCode(0x06D6 + index),
    ),
  ];

  static String normalize(String value) {
    var result = value.toLowerCase().trim();
    for (final mark in _removedMarks) {
      result = result.replaceAll(mark, '');
    }
    result = result
        .replaceAll(RegExp(r'[إأآٱ]'), 'ا')
        .replaceAll('ى', 'ي')
        .replaceAll(RegExp(r'[﴿﴾{}()]'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return result;
  }

  /// Whether the user explicitly ended the query with whitespace, which
  /// asks search to stop at the current word rather than match a prefix.
  static bool requiresTrailingWordBoundary(String rawQuery) =>
      rawQuery.isNotEmpty && RegExp(r'\s
  /// This keeps the fallback inside SQLite instead of materializing every ayah
  /// in Dart on each search. The Quran database is immutable/read-only.
  static String normalizedSqlExpression(String column) {
    var expression = 'lower($column)';
    for (final mark in _removedMarks) {
      expression = "replace($expression, '$mark', '')";
    }
    expression = "replace($expression, 'إ', 'ا')";
    expression = "replace($expression, 'أ', 'ا')";
    expression = "replace($expression, 'آ', 'ا')";
    expression = "replace($expression, 'ٱ', 'ا')";
    expression = "replace($expression, 'ى', 'ي')";
    for (final punctuation in ['﴿', '﴾', '{', '}', '(', ')']) {
      expression = "replace($expression, '$punctuation', '')";
    }
    return expression;
  }

  /// Escapes LIKE metacharacters so user input is always treated literally.
  static String toLikePattern(String normalizedQuery) {
    final escaped = normalizedQuery
        .replaceAll(r'\', r'\\')
        .replaceAll('%', r'\%')
        .replaceAll('_', r'\_');
    return '%$escaped%';
  }
}
).hasMatch(rawQuery);

  /// Matches an ayah using the exact same boundary semantics as the SQL path.
  static bool matchesQuery(String sourceText, String rawQuery) {
    final query = normalize(rawQuery);
    if (query.isEmpty) return false;
    final normalizedText = normalize(sourceText);
    if (requiresTrailingWordBoundary(rawQuery)) {
      return ('$normalizedText ').contains('$query ');
    }
    return normalizedText.contains(query);
  }

  /// SQL expression mirrors [normalize] for the SQLite text column.
  /// This keeps the fallback inside SQLite instead of materializing every ayah
  /// in Dart on each search. The Quran database is immutable/read-only.
  static String normalizedSqlExpression(String column) {
    var expression = 'lower($column)';
    for (final mark in _removedMarks) {
      expression = "replace($expression, '$mark', '')";
    }
    expression = "replace($expression, 'إ', 'ا')";
    expression = "replace($expression, 'أ', 'ا')";
    expression = "replace($expression, 'آ', 'ا')";
    expression = "replace($expression, 'ٱ', 'ا')";
    expression = "replace($expression, 'ى', 'ي')";
    for (final punctuation in ['﴿', '﴾', '{', '}', '(', ')']) {
      expression = "replace($expression, '$punctuation', '')";
    }
    return expression;
  }

  /// Escapes LIKE metacharacters so user input is always treated literally.
  static String toLikePattern(String normalizedQuery) {
    final escaped = normalizedQuery
        .replaceAll(r'\', r'\\')
        .replaceAll('%', r'\%')
        .replaceAll('_', r'\_');
    return '%$escaped%';
  }
}
