import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/services/note_link_reference_codec.dart';

void main() {
  group('NoteLinkReferenceCodec', () {
    test('round-trips Quran surah and ayah identifiers', () {
      final id = NoteLinkReferenceCodec.quranAyahId(
        surahNumber: 2,
        ayahNumber: 255,
      );

      expect(id, 's2:a255');
      expect(NoteLinkReferenceCodec.parseQuranAyahId(id), (2, 255));
    });

    test('rejects invalid Quran reference identifiers', () {
      expect(NoteLinkReferenceCodec.parseQuranAyahId('s0:a1'), isNull);
      expect(NoteLinkReferenceCodec.parseQuranAyahId('s115:a1'), isNull);
      expect(NoteLinkReferenceCodec.parseQuranAyahId('s2:a0'), isNull);
      expect(NoteLinkReferenceCodec.parseQuranAyahId('2:255'), isNull);
    });

    test('creates a deterministic dhikr key independent of list position', () {
      final first = NoteLinkReferenceCodec.dhikrId(
        category: 'أذكار الصباح',
        zekr: 'أصبحنا وأصبح الملك لله',
      );
      final second = NoteLinkReferenceCodec.dhikrId(
        category: 'أذكار الصباح',
        zekr: 'أصبحنا وأصبح الملك لله',
      );

      expect(first, second);
      expect(NoteLinkReferenceCodec.parseDhikrId(first), (
        'أذكار الصباح',
        'أصبحنا وأصبح الملك لله',
      ));
    });

    test('preserves empty dhikr category names in stable keys', () {
      final id = NoteLinkReferenceCodec.dhikrId(category: '', zekr: 'ذكر عام');
      expect(NoteLinkReferenceCodec.parseDhikrId(id), ('', 'ذكر عام'));
    });

    test('rejects malformed dhikr keys', () {
      expect(NoteLinkReferenceCodec.parseDhikrId('dhikr_invalid'), isNull);
      expect(NoteLinkReferenceCodec.parseDhikrId('quran_s2a3'), isNull);
    });
  });
}
