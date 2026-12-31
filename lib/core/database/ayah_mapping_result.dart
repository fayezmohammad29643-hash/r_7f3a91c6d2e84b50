enum AyahMappingStatus {
  exactIdentity,
  mapped,
  noMapping,
  unsupportedRiwayah,
  databaseUnavailable,
  invalidMappingData,
  mappingVersionMismatch,
  invalidCoordinates,
}

/// Immutable result. Only exactIdentity and mapped carry usable coordinates.
class AyahMappingResult {
  AyahMappingResult._({
    required this.status,
    required List<int> hafsAyahs,
    this.cacheToken,
    this.details,
  }) : hafsAyahs = List<int>.unmodifiable(hafsAyahs);

  final AyahMappingStatus status;
  final List<int> hafsAyahs;
  final String? cacheToken;
  final String? details;

  bool get isResolved =>
      status == AyahMappingStatus.exactIdentity ||
      status == AyahMappingStatus.mapped;

  factory AyahMappingResult.exactIdentity({
    required int hafsAyah,
    required String cacheToken,
  }) {
    if (hafsAyah < 1) {
      throw ArgumentError.value(hafsAyah, 'hafsAyah', 'Must be positive.');
    }
    return AyahMappingResult._(
      status: AyahMappingStatus.exactIdentity,
      hafsAyahs: [hafsAyah],
      cacheToken: cacheToken,
    );
  }

  factory AyahMappingResult.mapped({
    required Iterable<int> hafsAyahs,
    required String cacheToken,
  }) {
    final targets = hafsAyahs.toList(growable: false);
    if (targets.isEmpty ||
        targets.any((target) => target < 1) ||
        targets.toSet().length != targets.length) {
      throw ArgumentError.value(
        targets,
        'hafsAyahs',
        'Targets must be non-empty, positive, and unique.',
      );
    }
    return AyahMappingResult._(
      status: AyahMappingStatus.mapped,
      hafsAyahs: targets,
      cacheToken: cacheToken,
    );
  }

  factory AyahMappingResult.noMapping({required String cacheToken}) =>
      AyahMappingResult._(
        status: AyahMappingStatus.noMapping,
        hafsAyahs: const [],
        cacheToken: cacheToken,
      );

  factory AyahMappingResult.failure(
    AyahMappingStatus status, {
    String? details,
  }) {
    if (status == AyahMappingStatus.exactIdentity ||
        status == AyahMappingStatus.mapped ||
        status == AyahMappingStatus.noMapping) {
      throw ArgumentError.value(status, 'status', 'A failure status is required.');
    }
    return AyahMappingResult._(
      status: status,
      hafsAyahs: const [],
      details: details,
    );
  }

  List<int> requireHafsAyahs() {
    if (!isResolved) {
      throw AyahMappingException(status, details: details);
    }
    return hafsAyahs;
  }
}

class AyahMappingException implements Exception {
  const AyahMappingException(this.status, {this.details});

  final AyahMappingStatus status;
  final String? details;

  @override
  String toString() =>
      'AyahMappingException(' +
      status.name +
      (details == null ? '' : ': $details') +
      ')';
}

class AyahMappingCoordinatesResult {
  AyahMappingCoordinatesResult._(this.status, this.ayahs, {this.cacheToken,this.details});
  final AyahMappingStatus status;
  final List<int> ayahs;
  final String? cacheToken;
  final String? details;
  bool get isResolved => status == AyahMappingStatus.exactIdentity || status == AyahMappingStatus.mapped;
  factory AyahMappingCoordinatesResult.resolved({required Iterable<int> ayahs,required String cacheToken,bool identity=false}) {
    final values=ayahs.toList()..sort();
    if(values.isEmpty||values.any((v)=>v<1)||values.toSet().length!=values.length) throw ArgumentError.value(values,'ayahs');
    return AyahMappingCoordinatesResult._(identity?AyahMappingStatus.exactIdentity:AyahMappingStatus.mapped,List.unmodifiable(values),cacheToken:cacheToken);
  }
  factory AyahMappingCoordinatesResult.noMapping({required String cacheToken}) => AyahMappingCoordinatesResult._(AyahMappingStatus.noMapping,const [],cacheToken:cacheToken);
  factory AyahMappingCoordinatesResult.failure(AyahMappingStatus status,{String? details}) {
    if(status==AyahMappingStatus.exactIdentity||status==AyahMappingStatus.mapped||status==AyahMappingStatus.noMapping) throw ArgumentError.value(status,'status');
    return AyahMappingCoordinatesResult._(status,const [],details:details);
  }
}
