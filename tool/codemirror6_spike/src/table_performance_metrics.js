/**
 * Nearest-rank percentile summary for repeated measurements of one fixture.
 * Inputs must never combine different fixture sizes or device configurations.
 */
export function summarizeSamples(values) {
  const sorted = values.filter(Number.isFinite).slice().sort((a, b) => a - b);
  if (sorted.length === 0) {
    return { sampleCount: 0, p50: null, p95: null, max: null };
  }
  const nearestRank = fraction =>
    sorted[Math.max(0, Math.ceil(sorted.length * fraction) - 1)];
  return {
    sampleCount: sorted.length,
    p50: Number(nearestRank(0.50).toFixed(3)),
    p95: Number(nearestRank(0.95).toFixed(3)),
    max: Number(sorted[sorted.length - 1].toFixed(3)),
  };
}

function summarizeFrame(samples, key) {
  const frame = summarizeSamples(samples.map(sample => sample[key]?.frameMs));
  const layout = summarizeSamples(samples.map(sample => sample[key]?.layoutReadMs));
  const mutations = summarizeSamples(samples.map(sample => sample[key]?.mutationRecords));
  const mutatedNodes = summarizeSamples(samples.map(sample => sample[key]?.mutatedNodes));
  return {
    frameMs: frame.p50,
    frameMsP50: frame.p50,
    frameMsP95: frame.p95,
    frameMsMax: frame.max,
    layoutReadMsP50: layout.p50,
    layoutReadMsP95: layout.p95,
    mutationRecordsP50: mutations.p50,
    mutationRecordsP95: mutations.p95,
    mutatedNodesP50: mutatedNodes.p50,
    mutatedNodesP95: mutatedNodes.p95,
  };
}

export function summarizeDeviceProbes(samples) {
  const heapUsed = summarizeSamples(samples.map(sample => sample.jsHeapUsedBytes));
  const heapTotal = summarizeSamples(samples.map(sample => sample.jsHeapTotalBytes));
  const domNodes = summarizeSamples(samples.map(sample => sample.domNodeCount));
  return {
    sampleCount: samples.length,
    preview: summarizeFrame(samples, 'preview'),
    sourceReveal: summarizeFrame(samples, 'sourceReveal'),
    domNodeCountP50: domNodes.p50,
    domNodeCountP95: domNodes.p95,
    jsHeapUsedBytesP50: heapUsed.p50,
    jsHeapUsedBytesP95: heapUsed.p95,
    jsHeapTotalBytesP50: heapTotal.p50,
    jsHeapTotalBytesP95: heapTotal.p95,
    jsHeapMeasurementSupported: samples.some(sample => sample.jsHeapMeasurementSupported === true),
  };
}
