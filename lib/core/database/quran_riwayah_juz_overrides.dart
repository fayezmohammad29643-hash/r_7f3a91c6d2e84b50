/// Resolves the few source-riwayah rows that publish `juz = 0`.
///
/// Each override was cross-checked through the release Ayah Mapping database
/// against the corresponding Hafs row. Every affected source coordinate maps
/// to exactly one distinct Hafs juz. The immutable SQLite bytes are unchanged.
class QuranRiwayahJuzOverrides {
  QuranRiwayahJuzOverrides._();

  static const Map<String, int> _warshAndQalun = {
    '5:121': 7, '5:122': 7, '6:166': 8, '6:167': 8,
    '8:76': 10, '9:130': 11, '13:44': 13,
    '14:53': 13, '14:54': 13, '19:99': 16,
    '23:119': 18, '27:94': 20, '27:95': 20,
    '35:46': 22, '47:39': 26, '56:97': 27, '56:98': 27, '56:99': 27,
    '67:31': 29, '71:29': 29, '71:30': 29,
    '89:31': 30, '89:32': 30, '96:20': 30, '99:9': 30, '106:5': 30,
  };

  static const Map<String, int> _douri = {
    '5:121': 7, '5:122': 7, '6:166': 8, '6:167': 8,
    '8:76': 10, '9:130': 11, '13:44': 13,
    '14:53': 13, '14:54': 13, '23:119': 18,
    '27:94': 20, '27:95': 20, '47:39': 26,
    '56:97': 27, '56:98': 27, '56:99': 27,
    '71:29': 29, '71:30': 29, '89:31': 30, '89:32': 30,
    '91:16': 30, '96:20': 30, '106:5': 30,
  };

  static int? resolve({
    required String riwayahId,
    required int surah,
    required int ayah,
  }) {
    final coordinate = '$surah:$ayah';
    switch (riwayahId.toLowerCase().trim()) {
      case 'warsh':
      case 'qalun':
      case 'qaloun':
        return _warshAndQalun[coordinate];
      case 'douri':
        return _douri[coordinate];
      default:
        return null;
    }
  }

  static Map<String, int> forRiwayah(String riwayahId) {
    switch (riwayahId.toLowerCase().trim()) {
      case 'warsh':
      case 'qalun':
      case 'qaloun':
        return _warshAndQalun;
      case 'douri':
        return _douri;
      default:
        return const {};
    }
  }
}
