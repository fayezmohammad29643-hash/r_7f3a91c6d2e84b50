import 'dart:convert';

import 'package:observant/features/notes/services/note_log_service.dart';

/// Stable identifiers for links from notes to entities owned by Observant.
///
/// Quran references use human-readable numbers. Dhikr data is bundled as JSON
/// without database IDs, so its stable key is based on the exact category and
/// Arabic text rather than the array position (which may change between app
/// releases).
class NoteLinkReferenceCodec {
  NoteLinkReferenceCodec._();

  static const String quranAyah = 'quran_ayah';
  static const String dhikr = 'dhikr';
  static const String scheduleTask = 'schedule_task';
  static const String project = 'project';

  static String quranAyahId({
    required int surahNumber,
    required int ayahNumber,
  }) => 's$surahNumber:a$ayahNumber';

  static (int, int)? parseQuranAyahId(String value) {
    final match = RegExp(r'^s(\d+):a(\d+)$').firstMatch(value.trim());
    if (match == null) return null;
    final surah = int.tryParse(match.group(1)!);
    final ayah = int.tryParse(match.group(2)!);
    if (surah == null || ayah == null || surah < 1 || surah > 114 || ayah < 1) {
      return null;
    }
    return (surah, ayah);
  }

  static String dhikrId({
    required String category,
    required String zekr,
  }) {
    final bytes = utf8.encode('$category\n$zekr');
    final encoded = base64Url.encode(bytes).replaceAll('=', '');
    return 'dhikr_$encoded';
  }

  static (String, String)? parseDhikrId(String value) {
    if (!value.startsWith('dhikr_')) return null;
    final encoded = value.substring('dhikr_'.length);
    if (encoded.isEmpty) return null;
    try {
      final normalized = base64Url.normalize(encoded);
      final decoded = utf8.decode(base64Url.decode(normalized));
      final separator = decoded.indexOf('\n');
      if (separator < 0) return null;
      return (decoded.substring(0, separator), decoded.substring(separator + 1));
    } on FormatException {
      NoteLogService.instance.log(
        level: 'debug',
        scope: 'notes.services.note_link_reference_codec',
        event: 'invalid_encoded_reference',
        message: 'A note link reference could not be decoded.',
        stackTrace: StackTrace.current,
      );
      return null;
    }
  }
}
