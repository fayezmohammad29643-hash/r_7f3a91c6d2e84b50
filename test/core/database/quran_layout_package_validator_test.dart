import 'dart:convert';

import 'package:observant/core/database/quran_layout_package_validator.dart';

void _expect(bool condition, String message) {
  if (!condition) throw StateError(message);
}

void _rejects(void Function() action, String message) {
  var rejected = false;
  try {
    action();
  } on FormatException {
    rejected = true;
  }
  _expect(rejected, message);
}

final _hashA = List.filled(64, 'a').join();
final _hashB = List.filled(64, 'b').join();
final _hashC = List.filled(64, 'c').join();

Map<String, dynamic> _manifest({
  String riwayah = 'hafs',
  String? databaseHash,
}) => {
  'schema_version': 3,
  'layout_source': 'doc+sqlite',
  'qiraah': riwayah,
  'total_pages': 604,
  'total_surahs': 114,
  'source': {
    'sqlite_sha256': databaseHash ?? _hashA,
    'doc_sha256': _hashB,
    'integrity_policy': 'sha256_exact_source_pair',
  },
};

Map<String, dynamic> _page({
  int page = 1,
  dynamic start,
  dynamic end,
}) => {
  'schema_version': 3,
  'page': page,
  'surah_ids': [1],
  'layout_source': 'doc+sqlite',
  'lines': [
    {
      'line': 1,
      'first_word': start ?? {
        'type': 'word',
        'surah': 1,
        'ayah': 1,
        'word': 'بسم',
        'wordIndex': 1,
      },
      'end_word': end ?? {
        'type': 'ayah_marker',
        'surah': 1,
        'ayah': 1,
        'number': 1,
      },
    },
  ],
};

void main() {
  final validManifest = jsonEncode(_manifest());
  QuranLayoutPackageValidator.validateManifest(
    validManifest,
    expectedRiwayahId: 'hafs',
    expectedDatabaseSha256: _hashA,
  );

  _rejects(
    () => QuranLayoutPackageValidator.validateManifest(
      validManifest,
      expectedRiwayahId: 'warsh',
      expectedDatabaseSha256: _hashA,
    ),
    'A manifest for another riwayah must be rejected.',
  );
  _rejects(
    () => QuranLayoutPackageValidator.validateManifest(
      jsonEncode(_manifest(databaseHash: _hashC)),
      expectedRiwayahId: 'hafs',
      expectedDatabaseSha256: _hashA,
    ),
    'A layout built from another database must be rejected.',
  );
  _rejects(
    () => QuranLayoutPackageValidator.validateManifest(
      jsonEncode({..._manifest(), 'total_pages': 603}),
      expectedRiwayahId: 'hafs',
      expectedDatabaseSha256: _hashA,
    ),
    'Unexpected page counts must be rejected.',
  );

  final validPage = QuranLayoutPackageValidator.validatePage(
    jsonEncode(_page()),
    expectedPage: 1,
  );
  QuranLayoutPackageValidator.validatePageAgainstWordCounts(
    validPage,
    wordCountsByAyah: {'1_1': 4},
  );

  _rejects(
    () => QuranLayoutPackageValidator.validatePage(
      jsonEncode(_page(page: 2)),
      expectedPage: 1,
    ),
    'A page file with a different page number must be rejected.',
  );
  _rejects(
    () => QuranLayoutPackageValidator.validatePage(
      jsonEncode(_page(start: {
        'type': 'word',
        'surah': 1,
        'ayah': 1,
        'wordIndex': 0,
      })),
      expectedPage: 1,
    ),
    'A zero word index must be rejected.',
  );
  _rejects(
    () => QuranLayoutPackageValidator.validatePage(
      jsonEncode(_page(end: {
        'type': 'ayah_marker',
        'surah': 1,
        'ayah': 1,
        'number': 2,
      })),
      expectedPage: 1,
    ),
    'An inconsistent ayah marker must be rejected.',
  );
  _rejects(
    () => QuranLayoutPackageValidator.validatePage(
      jsonEncode(_page(end: {
        'type': 'word',
        'surah': 1,
        'ayah': 1,
        'wordIndex': 0,
      })),
      expectedPage: 1,
    ),
    'Malformed end boundaries must be rejected.',
  );
  _rejects(
    () => QuranLayoutPackageValidator.validatePage(
      jsonEncode(_page(start: {
        'type': 'ayah_marker',
        'surah': 1,
        'ayah': 1,
        'number': 1,
      })),
      expectedPage: 1,
    ),
    'A line cannot start at an ayah marker.',
  );
  _rejects(
    () => QuranLayoutPackageValidator.validatePage(
      jsonEncode(_page(
        start: {
          'type': 'word',
          'surah': 1,
          'ayah': 2,
          'wordIndex': 1,
        },
        end: {
          'type': 'word',
          'surah': 1,
          'ayah': 1,
          'wordIndex': 1,
        },
      )),
      expectedPage: 1,
    ),
    'A line ending before its start must be rejected.',
  );
  _rejects(
    () => QuranLayoutPackageValidator.validatePageAgainstWordCounts(
      validPage,
      wordCountsByAyah: {'1_1': 0},
    ),
    'Word indexes beyond the active text must be rejected.',
  );

  print('Quran layout package contract checks passed.');
}
