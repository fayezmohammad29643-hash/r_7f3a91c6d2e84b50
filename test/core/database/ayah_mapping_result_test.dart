import 'package:flutter_test/flutter_test.dart';
import 'package:observant/core/database/ayah_mapping_result.dart';

void main() {
  group('AyahMappingResult', () {
    test('ExactIdentity carries one proven Hafs coordinate', () {
      final result = AyahMappingResult.exactIdentity(
        hafsAyah: 7,
        cacheToken: 'v1|1',
      );
      expect(result.status, AyahMappingStatus.exactIdentity);
      expect(result.isResolved, isTrue);
      expect(result.requireHafsAyahs(), [7]);
    });

    test('Mapped preserves every target and exposes an immutable list', () {
      final result = AyahMappingResult.mapped(
        hafsAyahs: [10, 11],
        cacheToken: 'v1|2',
      );
      expect(result.status, AyahMappingStatus.mapped);
      expect(result.requireHafsAyahs(), [10, 11]);
      expect(() => result.hafsAyahs.add(12), throwsUnsupportedError);
    });

    test('NoMapping cannot be consumed as an identity mapping', () {
      final result = AyahMappingResult.noMapping(cacheToken: 'v1|2');
      expect(result.status, AyahMappingStatus.noMapping);
      expect(result.isResolved, isFalse);
      expect(result.hafsAyahs, isEmpty);
      expect(
        () => result.requireHafsAyahs(),
        throwsA(isA<AyahMappingException>().having(
          (error) => error.status,
          'status',
          AyahMappingStatus.noMapping,
        )),
      );
    });

    test('all failure states remain distinct and fail closed', () {
      const statuses = [
        AyahMappingStatus.unsupportedRiwayah,
        AyahMappingStatus.databaseUnavailable,
        AyahMappingStatus.invalidMappingData,
        AyahMappingStatus.mappingVersionMismatch,
        AyahMappingStatus.invalidCoordinates,
      ];
      for (final status in statuses) {
        final result = AyahMappingResult.failure(status);
        expect(result.status, status);
        expect(result.isResolved, isFalse);
        expect(
          () => result.requireHafsAyahs(),
          throwsA(isA<AyahMappingException>().having(
            (error) => error.status,
            'status',
            status,
          )),
        );
      }
    });

    test('failure factory rejects success states', () {
      expect(
        () => AyahMappingResult.failure(AyahMappingStatus.mapped),
        throwsArgumentError,
      );
    });
  });
}
