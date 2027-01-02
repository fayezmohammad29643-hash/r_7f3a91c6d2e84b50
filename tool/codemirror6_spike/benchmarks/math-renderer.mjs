import { performance } from 'node:perf_hooks';
import katex from 'katex';

const fixtures = [
  { name: 'small-inline', expressions: ['x^2 + \\alpha'] },
  { name: 'medium-display', expressions: ['\\sum_{i=1}^{50} \\frac{i^2 + \\alpha_i}{i + 1}'] },
  { name: 'large-display', expressions: ['\\sum_{i=1}^{250} \\frac{i^2 + \\alpha_i + \\beta_i}{i + 1}'] },
  { name: 'many-inline', expressions: Array.from({ length: 100 }, (_, index) => 'x_{' + index + '}^2 + \\alpha') },
];

function percentile(values, fraction) {
  const sorted = [...values].sort((a, b) => a - b);
  return sorted[Math.max(0, Math.ceil(sorted.length * fraction) - 1)];
}

const results = [];
for (const fixture of fixtures) {
  const samples = [];
  const render = () => {
    for (const source of fixture.expressions) {
      katex.renderToString(source, {
        output: 'htmlAndMathml',
        throwOnError: true,
        trust: false,
        maxExpand: 1000,
        maxSize: 20,
        strict: 'warn',
      });
    }
  };
  render();
  render();
  for (let sample = 0; sample < 9; sample += 1) {
    const start = performance.now();
    render();
    samples.push(performance.now() - start);
  }
  results.push({
    fixture: fixture.name,
    expressionsPerSample: fixture.expressions.length,
    p50Ms: Number(percentile(samples, 0.50).toFixed(3)),
    p95Ms: Number(percentile(samples, 0.95).toFixed(3)),
    maxMs: Number(Math.max(...samples).toFixed(3)),
    samplesMs: samples.map(value => Number(value.toFixed(3))),
  });
}
console.log(JSON.stringify({
  benchmark: 'KaTeX synchronous render baseline; Node runner, not Android WebView',
  rendererVersion: katex.version ?? 'unknown',
  warmupSamples: 2,
  measuredSamples: 9,
  results,
}, null, 2));
