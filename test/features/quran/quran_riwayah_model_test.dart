import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/quran/models/quran_riwayah_model.dart';

void main() {
  test('all four editions use remote database/font URLs and pinned SQLite hashes', () {
    const expected = {
      'hafs': '8ce28bda7f67e4cd0d3e8372ef15e3545a7dfc6d86188cd0394c9b056b5e6ffc',
      'warsh': '665b6c5274b3b92a3db42750b031f73412c764725487a7afc77a5aecd37994d4',
      'qaloun': '1425607f7287cbfba3fb55c5182be20d4cc973d1d98f07e8c1959c7e49dda188',
      'douri': 'df332390de5bb659e8dad57db1ef4df29c5a185fadbbe9ddffe542a32c53bfdd',
    };

    expect(QuranRiwayah.allRiwayahs, hasLength(4));
    for (final riwayah in QuranRiwayah.allRiwayahs) {
      if (riwayah.id == 'hafs') {
        expect(
          riwayah.dbDownloadUrl,
          startsWith('https://raw.githubusercontent.com/fayezmohammad29643-hash/Create-layout-/b46129ff162422fc162384755371dce7a8de91d1/'),
        );
      } else {
        expect(
          riwayah.dbDownloadUrl,
          startsWith('https://vqtgwxpcynsqgnxltdid.supabase.co/storage/v1/object/public/mushafs/'),
        );
      }
      expect(
        riwayah.fontDownloadUrl,
        startsWith('https://vqtgwxpcynsqgnxltdid.supabase.co/storage/v1/object/public/mushafs/'),
      );
      expect(riwayah.expectedDbSha256, expected[riwayah.id]);
      expect(riwayah.isDefaultAsset, isFalse);
    }
  });
}
