import 'package:flutter_test/flutter_test.dart';
import 'package:observant/core/database/quran_riwayah_juz_overrides.dart';

void main() {
  test('sentinel Juz values resolve through the release Ayah Mapping crosswalk', () {
    expect(
      QuranRiwayahJuzOverrides.resolve(riwayahId: 'warsh', surah: 5, ayah: 121),
      7,
    );
    expect(
      QuranRiwayahJuzOverrides.resolve(riwayahId: 'qalun', surah: 89, ayah: 32),
      30,
    );
    expect(
      QuranRiwayahJuzOverrides.resolve(riwayahId: 'douri', surah: 91, ayah: 16),
      30,
    );
    expect(
      QuranRiwayahJuzOverrides.resolve(riwayahId: 'douri', surah: 19, ayah: 99),
      isNull,
    );
    expect(
      QuranRiwayahJuzOverrides.resolve(riwayahId: 'warsh', surah: 1, ayah: 1),
      isNull,
    );
  });

  test('override catalogs contain the audited sentinel coordinate counts', () {
    expect(QuranRiwayahJuzOverrides.forRiwayah('warsh'), hasLength(26));
    expect(QuranRiwayahJuzOverrides.forRiwayah('qalun'), hasLength(26));
    expect(QuranRiwayahJuzOverrides.forRiwayah('douri'), hasLength(23));
  });
}
