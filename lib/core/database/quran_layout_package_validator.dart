import 'dart:convert';

/// Validates the versioned layout artifacts published by the Quran layout
/// builder. This class intentionally has no Flutter or filesystem dependency.
class QuranLayoutPackageValidator {
  QuranLayoutPackageValidator._();

  static const int schemaVersion = 3;
  static const int totalPages = 604;
  static const int totalSurahs = 114;
  static final RegExp _sha256Pattern = RegExp(r'^[a-f0-9]{64}$');

  static Map<String, dynamic> validateManifest(
    String content, {
    required String expectedRiwayahId,
    required String expectedDatabaseSha256,
  }) {
    if (content.length > 32 * 1024) {
      throw const FormatException('Layout manifest exceeds the size limit.');
    }
    final decoded = jsonDecode(content);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Layout manifest must be a JSON object.');
    }
    if (decoded['schema_version'] != schemaVersion ||
        decoded['layout_source'] != 'doc+sqlite' ||
        decoded['qiraah'] != expectedRiwayahId ||
        decoded['total_pages'] != totalPages ||
        decoded['total_surahs'] != totalSurahs) {
      throw const FormatException('Layout manifest contract mismatch.');
    }

    final source = decoded['source'];
    if (source is! Map<String, dynamic>) {
      throw const FormatException('Layout manifest source metadata is missing.');
    }
    final databaseHash = source['sqlite_sha256'];
    final documentHash = source['doc_sha256'];
    if (databaseHash is! String ||
        !_sha256Pattern.hasMatch(databaseHash) ||
        databaseHash != expectedDatabaseSha256) {
      throw const FormatException(
        'Layout source database does not match the active Quran database.',
      );
    }
    if (documentHash is! String || !_sha256Pattern.hasMatch(documentHash)) {
      throw const FormatException('Layout source document hash is invalid.');
    }
    if (source['integrity_policy'] != 'sha256_exact_source_pair') {
      throw const FormatException('Unsupported layout source integrity policy.');
    }

    return Map<String, dynamic>.unmodifiable(decoded);
  }

  static Map<String, dynamic> validatePage(
    String content, {
    required int expectedPage,
  }) {
    if (content.length > 128 * 1024) {
      throw const FormatException('Layout page exceeds the size limit.');
    }
    if (expectedPage < 1 || expectedPage > totalPages) {
      throw RangeError.range(expectedPage, 1, totalPages, 'expectedPage');
    }

    final decoded = jsonDecode(content);
    if (decoded is! Map<String, dynamic> ||
        decoded['schema_version'] != schemaVersion ||
        decoded['page'] != expectedPage ||
        decoded['layout_source'] != 'doc+sqlite') {
      throw const FormatException('Layout page metadata mismatch.');
    }

    final rawSurahs = decoded['surah_ids'];
    if (rawSurahs is! List || rawSurahs.isEmpty) {
      throw const FormatException('Layout page has no surah metadata.');
    }
    final surahs = <int>{};
    for (final value in rawSurahs) {
      if (value is! int || value < 1 || value > totalSurahs ||
          !surahs.add(value)) {
        throw const FormatException('Layout page surah metadata is invalid.');
      }
    }

    final rawLines = decoded['lines'];
    if (rawLines is! List || rawLines.isEmpty || rawLines.length > 64) {
      throw const FormatException('Layout page line collection is invalid.');
    }

    var previousLineNumber = 0;
    (int, int, int) previousStart = (0, 0, 0);
    for (final rawLine in rawLines) {
      if (rawLine is! Map<String, dynamic>) {
        throw const FormatException('Layout line must be a JSON object.');
      }
      final lineNumber = rawLine['line'];
      if (lineNumber is! int || lineNumber <= previousLineNumber) {
        throw const FormatException('Layout line numbers must be positive and ordered.');
      }
      previousLineNumber = lineNumber;

      final rawStart = rawLine['first_word'] ?? rawLine['start'];
      if (rawStart is! Map<String, dynamic> || rawStart['type'] != 'word') {
        throw const FormatException('A layout line must start at a word boundary.');
      }
      final start = _validateBoundary(rawStart);
      final end = _validateBoundary(rawLine['end_word'] ?? rawLine['end']);
      if (!surahs.contains(start.$1) || !surahs.contains(end.$1)) {
        throw const FormatException('Layout line references an undeclared surah.');
      }
      if (_comparePosition(start, end) > 0) {
        throw const FormatException('Layout line end precedes its start.');
      }
      if (previousStart != (0, 0, 0) &&
          _comparePosition(previousStart, start) > 0) {
        throw const FormatException('Layout line starts are not ordered.');
      }
      previousStart = start;

      _validateOptionalFiniteNumber(rawLine, 'y_top');
      _validateOptionalFiniteNumber(rawLine, 'y_bottom');
      _validateOptionalFiniteNumber(rawLine, 'x_start');
      _validateOptionalFiniteNumber(rawLine, 'x_end');
      final yTop = rawLine['y_top'];
      final yBottom = rawLine['y_bottom'];
      if (yTop is num && yBottom is num && yBottom <= yTop) {
        throw const FormatException('Layout line vertical bounds are invalid.');
      }
    }

    return Map<String, dynamic>.unmodifiable(decoded);
  }

  /// Returns (surah, ayah, word position). Ayah markers sort after words.
  static (int, int, int) _validateBoundary(dynamic value) {
    if (value is! Map<String, dynamic>) {
      throw const FormatException('Layout line boundary is missing.');
    }
    final type = value['type'];
    final surah = value['surah'];
    final ayah = value['ayah'];
    if (surah is! int || surah < 1 || surah > totalSurahs ||
        ayah is! int || ayah < 1) {
      throw const FormatException('Layout line coordinates are invalid.');
    }

    if (type == 'word') {
      final wordIndex = value['wordIndex'];
      if (wordIndex is! int || wordIndex < 1) {
        throw const FormatException('Layout word boundary has an invalid index.');
      }
      return (surah, ayah, wordIndex);
    }
    if (type == 'ayah_marker') {
      final markerNumber = value['number'];
      if (markerNumber is! int || markerNumber != ayah) {
        throw const FormatException('Layout ayah marker is inconsistent.');
      }
      return (surah, ayah, 0x7fffffff);
    }
    throw const FormatException('Unsupported layout boundary type.');
  }

  static int _comparePosition((int, int, int) left, (int, int, int) right) {
    final surahComparison = left.$1.compareTo(right.$1);
    if (surahComparison != 0) return surahComparison;
    final ayahComparison = left.$2.compareTo(right.$2);
    if (ayahComparison != 0) return ayahComparison;
    return left.$3.compareTo(right.$3);
  }

  static void _validateOptionalFiniteNumber(
    Map<String, dynamic> line,
    String key,
  ) {
    final value = line[key];
    if (value != null && (value is! num || !value.toDouble().isFinite)) {
      throw FormatException('Layout coordinate $key must be finite.');
    }
  }

  static void validatePageAgainstWordCounts(
    Map<String, dynamic> page, {
    required Map<String, int> wordCountsByAyah,
  }) {
    final lines = page['lines'] as List<dynamic>;
    for (final rawLine in lines) {
      final line = rawLine as Map<String, dynamic>;
      for (final boundary in [
        line['first_word'] ?? line['start'],
        line['end_word'] ?? line['end'],
      ]) {
        final value = boundary as Map<String, dynamic>;
        final key = '${value['surah']}_${value['ayah']}';
        final count = wordCountsByAyah[key];
        if (count == null) {
          throw const FormatException(
            'Layout boundary points outside the active database page.',
          );
        }
        if (value['type'] == 'word' &&
            (value['wordIndex'] as int) > count) {
          throw const FormatException(
            'Layout word index exceeds the active Quran text.',
          );
        }
      }
    }
  }
}
