import 'package:observant/core/database/ayah_mapping_result.dart';

void _expect(bool condition, String message) {
  if (!condition) throw StateError(message);
}

void _expectMappingFailure(
  AyahMappingResult result,
  AyahMappingStatus expected,
) {
  try {
    result.requireHafsAyahs();
  } on AyahMappingException catch (error) {
    _expect(
      error.status == expected,
      'Expected ' + expected.name + ', got ' + error.status.name + '.',
    );
    return;
  }
  throw StateError('Expected AyahMappingException(' + expected.name + ').');
}

void main() {
  final identity = AyahMappingResult.exactIdentity(
    hafsAyah: 7,
    cacheToken: 'v1|hafs',
  );
  _expect(identity.status == AyahMappingStatus.exactIdentity, 'Identity status.');
  _expect(identity.isResolved, 'Identity must be resolved.');
  _expect(identity.requireHafsAyahs().length == 1, 'Identity has one target.');
  _expect(identity.requireHafsAyahs().single == 7, 'Identity target preserved.');

  final mapped = AyahMappingResult.mapped(
    hafsAyahs: [10, 11],
    cacheToken: 'v1|warsh',
  );
  _expect(mapped.status == AyahMappingStatus.mapped, 'Mapped status.');
  _expect(mapped.requireHafsAyahs().join(',') == '10,11', 'All targets preserved.');
  try {
    mapped.hafsAyahs.add(12);
    throw StateError('Resolved target list must be immutable.');
  } on UnsupportedError {
    // Expected: callers cannot mutate the mapping contract result.
  }

  final noMapping = AyahMappingResult.noMapping(cacheToken: 'v1|warsh');
  _expect(noMapping.status == AyahMappingStatus.noMapping, 'NoMapping status.');
  _expect(!noMapping.isResolved, 'NoMapping must not resolve.');
  _expect(noMapping.hafsAyahs.isEmpty, 'NoMapping has no guessed target.');
  _expectMappingFailure(noMapping, AyahMappingStatus.noMapping);

  const failures = [
    AyahMappingStatus.unsupportedRiwayah,
    AyahMappingStatus.databaseUnavailable,
    AyahMappingStatus.invalidMappingData,
    AyahMappingStatus.mappingVersionMismatch,
    AyahMappingStatus.invalidCoordinates,
  ];
  for (final status in failures) {
    final result = AyahMappingResult.failure(status);
    _expect(result.status == status, 'Failure status ' + status.name + ' preserved.');
    _expect(!result.isResolved, 'Failure ' + status.name + ' must fail closed.');
    _expectMappingFailure(result, status);
  }

  try {
    AyahMappingResult.failure(AyahMappingStatus.mapped);
    throw StateError('Failure factory must reject a success state.');
  } on ArgumentError {
    // Expected.
  }
  try {
    AyahMappingResult.exactIdentity(hafsAyah: 0, cacheToken: 'v1');
    throw StateError('Identity factory must reject non-positive targets.');
  } on ArgumentError {
    // Expected.
  }
  try {
    AyahMappingResult.mapped(hafsAyahs: [], cacheToken: 'v1');
    throw StateError('Mapped factory must reject an empty target list.');
  } on ArgumentError {
    // Expected.
  }
  try {
    AyahMappingResult.mapped(hafsAyahs: [4, 4], cacheToken: 'v1');
    throw StateError('Mapped factory must reject duplicate targets.');
  } on ArgumentError {
    // Expected.
  }
  print('AyahMappingResult contract checks passed.');
}
