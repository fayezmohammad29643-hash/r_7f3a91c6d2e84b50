/// Nearest-rank percentile for small, deterministic benchmark samples.
///
/// The p95 index is ceil(0.95 * n) - 1. This avoids interpolation that would
/// imply more precision than the measured sample count supports.
int percentileNearestRank(List<int> samples, double percentile) {
  if (samples.isEmpty) {
    throw ArgumentError.value(samples, 'samples', 'must not be empty');
  }
  if (percentile <= 0 || percentile > 1) {
    throw ArgumentError.value(percentile, 'percentile', 'must be in (0, 1]');
  }

  final sorted = List<int>.of(samples)..sort();
  final rank = (percentile * sorted.length).ceil();
  return sorted[rank - 1];
}

Map<String, Object> summarizeMicroseconds(List<int> samples) {
  if (samples.isEmpty) {
    throw ArgumentError.value(samples, 'samples', 'must not be empty');
  }
  final sorted = List<int>.of(samples)..sort();
  return <String, Object>{
    'count': sorted.length,
    'p50_us': percentileNearestRank(sorted, 0.50),
    'p95_us': percentileNearestRank(sorted, 0.95),
    'min_us': sorted.first,
    'max_us': sorted.last,
  };
}

Map<String, Object> summarizeBytes(List<int> samples) {
  if (samples.isEmpty) {
    throw ArgumentError.value(samples, 'samples', 'must not be empty');
  }
  final sorted = List<int>.of(samples)..sort();
  return <String, Object>{
    'count': sorted.length,
    'p50_bytes': percentileNearestRank(sorted, 0.50),
    'p95_bytes': percentileNearestRank(sorted, 0.95),
    'min_bytes': sorted.first,
    'max_bytes': sorted.last,
  };
}
