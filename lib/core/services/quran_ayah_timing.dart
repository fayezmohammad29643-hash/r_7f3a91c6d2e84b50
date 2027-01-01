/// Validated ayah timing data returned by the MP3Quran v3 timing endpoint.
///
/// The API includes ayah 0 for the basmalah in many surahs. Al-Fatihah timing
/// for read 118 is indexed from 0 through 6, which maps to mushaf ayahs 1–7.
class AyahTimingItem {
  final int ayah;
  final int startTimeMs;
  final int endTimeMs;

  const AyahTimingItem({
    required this.ayah,
    required this.startTimeMs,
    required this.endTimeMs,
  });

  factory AyahTimingItem.fromJson(Map<String, dynamic> json) {
    int readInteger(String key) {
      final value = json[key];
      if (value is! num || value.toDouble() != value.toInt().toDouble()) {
        throw FormatException('Invalid or missing timing field: $key');
      }
      return value.toInt();
    }

    final item = AyahTimingItem(
      ayah: readInteger('ayah'),
      startTimeMs: readInteger('start_time'),
      endTimeMs: readInteger('end_time'),
    );

    if (item.ayah < 0 || item.startTimeMs < 0 || item.endTimeMs <= item.startTimeMs) {
      throw const FormatException('Invalid ayah timing interval.');
    }

    return item;
  }
}

/// Parsing and lookup rules shared by every playback mode.
class QuranAyahTiming {
  const QuranAyahTiming._();

  /// Parses and validates the complete timing list.
  ///
  /// A malformed entry, duplicate ayah number, or overlapping time interval
  /// invalidates the list as a whole. Returning an empty list is intentional:
  /// callers must not guess an ayah boundary from another entry.
  static List<AyahTimingItem> parse(dynamic payload) {
    if (payload is! List || payload.isEmpty) return const [];

    final items = <AyahTimingItem>[];
    try {
      for (final value in payload) {
        if (value is! Map) return const [];
        items.add(AyahTimingItem.fromJson(Map<String, dynamic>.from(value)));
      }
    } catch (_) {
      return const [];
    }

    items.sort((a, b) {
      final byStart = a.startTimeMs.compareTo(b.startTimeMs);
      return byStart != 0 ? byStart : a.ayah.compareTo(b.ayah);
    });

    final seenAyahs = <int>{};
    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      if (!seenAyahs.add(item.ayah)) return const [];
      if (i > 0 && item.startTimeMs < items[i - 1].endTimeMs) {
        return const [];
      }
    }

    return List<AyahTimingItem>.unmodifiable(items);
  }

  /// Requires an exact timing record for every requested mushaf ayah.
  /// Gaps on the audio timeline are allowed; missing ayah identifiers are not.
  static bool coversAyahRange({
    required List<AyahTimingItem> timings,
    required int surah,
    required int fromAyah,
    required int toAyah,
    required int readId,
    int? expectedAyahCount,
  }) {
    if (surah < 1 || surah > 114 || fromAyah < 1 || toAyah < fromAyah) return false;
    if (expectedAyahCount != null && (expectedAyahCount < 1 || toAyah > expectedAyahCount)) return false;
    for (var ayah = fromAyah; ayah <= toAyah; ayah++) {
      if (findForAyah(timings: timings, surah: surah, ayah: ayah, readId: readId) == null) return false;
    }
    return true;
  }

  /// Resolves a mushaf ayah to an API timing entry without a first-item fallback.
  static AyahTimingItem? findForAyah({
    required List<AyahTimingItem> timings,
    required int surah,
    required int ayah,
    required int readId,
  }) {
    if (ayah < 1) return null;

    final apiAyah = readId == 118 && surah == 1 ? ayah - 1 : ayah;
    for (final timing in timings) {
      if (timing.ayah == apiAyah) return timing;
    }
    return null;
  }

  /// Resolves the mushaf ayah active at [positionMs], or null in a basmalah
  /// segment / timing gap.
  static int? mushafAyahAt({
    required List<AyahTimingItem> timings,
    required int positionMs,
    required int surah,
    required int readId,
  }) {
    for (final timing in timings) {
      if (positionMs >= timing.startTimeMs && positionMs < timing.endTimeMs) {
        if (readId == 118 && surah == 1) {
          return timing.ayah <= 6 ? timing.ayah + 1 : null;
        }
        return timing.ayah == 0 ? null : timing.ayah;
      }
    }
    return null;
  }
}
