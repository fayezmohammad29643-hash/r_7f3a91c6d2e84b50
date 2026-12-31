import { MERMAID_RUNTIME_VERSION } from './mermaid_runtime_version.js';
import { ensureMermaidRuntime } from './mermaid_runtime_loader.js';
const MAX_ENTRIES = 24;
const MAX_BYTES = 2 * 1024 * 1024;
const MAX_OUTPUT = 1_000_000;
const SAFE_RENDER_ERROR_CODES = new Set([
  'renderer_unavailable', 'renderer_id_invalid', 'renderer_output_invalid',
]);
let nextId = 0;

export function hashMermaidSource(source) {
  if (typeof source !== 'string') throw new TypeError('mermaid_source_must_be_string');
  let a = 2166136261, b = 5381;
  for (let i = 0; i < source.length; i += 1) {
    const c = source.charCodeAt(i);
    a = Math.imul(a ^ c, 16777619) >>> 0;
    b = (Math.imul(b, 33) ^ c) >>> 0;
  }
  return a.toString(16).padStart(8, '0') + b.toString(16).padStart(8, '0');
}

function schedule(callback) {
  if (typeof globalThis.requestIdleCallback === 'function') {
    const id = globalThis.requestIdleCallback(callback, { timeout: 80 });
    return () => globalThis.cancelIdleCallback?.(id);
  }
  const id = globalThis.setTimeout(callback, 0);
  return () => globalThis.clearTimeout(id);
}

async function defaultRender(source, theme) {
  const runtime = await ensureMermaidRuntime();
  const result = await runtime.render('observant-mermaid-cache-' + (++nextId).toString(36), source, theme);
  const svg = typeof result === 'string' ? result : result?.svg;
  if (typeof svg !== 'string') throw new Error('renderer_output_invalid');
  return svg;
}

function validIdentity(x) {
  return x && ['documentId', 'sessionId', 'blockIdentity'].every(k =>
    typeof x[k] === 'string' && x[k].length > 0 && x[k].length <= 256 &&
    !/[\x00-\x1f\x7f]/.test(x[k])) &&
    Number.isSafeInteger(x.revision) && x.revision >= 0 &&
    (x.theme === 'light' || x.theme === 'dark');
}

/** Bounded LRU. Render inputs are cached separately from request identity. */
export class MermaidRenderCache {
  constructor({ render = defaultRender, rendererVersion = MERMAID_RUNTIME_VERSION,
    scheduler = schedule, maxEntries = MAX_ENTRIES, maxBytes = MAX_BYTES,
    maxOutputLength = MAX_OUTPUT } = {}) {
    if (typeof render !== 'function' || typeof scheduler !== 'function' ||
        typeof rendererVersion !== 'string' || !rendererVersion ||
        !Number.isSafeInteger(maxEntries) || maxEntries < 1 ||
        !Number.isSafeInteger(maxBytes) || maxBytes < 1 ||
        !Number.isSafeInteger(maxOutputLength) || maxOutputLength < 1) {
      throw new TypeError('invalid_mermaid_render_cache_configuration');
    }
    Object.assign(this, { render, rendererVersion, scheduler, maxEntries, maxBytes, maxOutputLength });
    this.cache = new Map(); this.pending = new Map(); this.queue = [];
    this.cancelSchedule = null; this.running = false; this.bytes = 0;
    this.generation = 0; this.disposed = false;
  }
  key(source, theme) {
    return [hashMermaidSource(source), source.length, this.rendererVersion, theme].join(':');
  }
  request({ source, theme = 'light', identity, onComplete, render = this.render }) {
    if (this.disposed) throw new Error('mermaid_render_cache_disposed');
    if (typeof source !== 'string' || !source.length || source.length > 16384 ||
        !['light', 'dark'].includes(theme) || !validIdentity({ ...identity, theme }) ||
        typeof onComplete !== 'function' || typeof render !== 'function') {
      throw new TypeError('invalid_mermaid_render_request');
    }
    const base = this.key(source, theme);
    let key = base, suffix = 0;
    while ((this.cache.has(key) && this.cache.get(key).source !== source) ||
      (this.pending.has(key) && this.pending.get(key).source !== source)) key = base + ':' + (++suffix);
    const generation = this.generation, requestIdentity = Object.freeze({ ...identity, theme });
    const cached = this.cache.get(key);
    let active = true;
    const deliver = result => {
      if (!active || this.disposed || generation !== this.generation) return;
      active = false;
      try { onComplete({ ...result, identity: requestIdentity }); } catch { /* isolate subscriber */ }
    };
    if (cached) {
      this.cache.delete(key); this.cache.set(key, cached);
      Promise.resolve().then(() => deliver(cached.result));
      return () => { active = false; };
    }
    let job = this.pending.get(key);
    if (!job) {
      job = { key, source, theme, render, subscribers: new Set(), cancelled: false };
      this.pending.set(key, job); this.queue.push(job);
    }
    const subscriber = result => deliver(result);
    job.subscribers.add(subscriber);
    this.scheduleNext();
    return () => {
      if (!active) return;
      active = false; job.subscribers.delete(subscriber);
      if (!job.subscribers.size) {
        job.cancelled = true;
        if (this.pending.get(key) === job) this.pending.delete(key);
      }
    };
  }
  scheduleNext() {
    if (this.disposed || this.running || this.cancelSchedule || !this.queue.length) return;
    try {
      this.cancelSchedule = this.scheduler(() => {
        this.cancelSchedule = null;
        void this.renderNext();
      });
    } catch {
      const jobs = this.queue.splice(0);
      for (const job of jobs) {
        if (this.pending.get(job.key) !== job) continue;
        this.pending.delete(job.key);
        for (const cb of job.subscribers) cb({ svg: null, error: 'scheduler_unavailable' });
      }
    }
  }
  async renderNext() {
    if (this.disposed || this.running) return;
    const job = this.queue.shift();
    if (!job) return;
    this.running = true;
    try {
      if (!job.cancelled && this.pending.get(job.key) === job) {
        let result;
        try {
          const svg = await job.render(job.source, job.theme);
          result = typeof svg === 'string' && svg.length <= this.maxOutputLength
            ? { svg, error: null }
            : { svg: null, error: 'output_too_large' };
        } catch (error) {
          const code = error instanceof Error ? error.message : '';
          result = {
            svg: null,
            error: SAFE_RENDER_ERROR_CODES.has(code) ? code : 'render_failed',
          };
        }
        if (!this.disposed && !job.cancelled && this.pending.get(job.key) === job) {
          this.pending.delete(job.key);
          if (result.svg !== null) {
            const bytes = (job.source.length + result.svg.length) * 2 + 96;
            if (bytes <= this.maxBytes) {
              this.cache.set(job.key, { source: job.source, result, bytes });
              this.bytes += bytes;
              while (this.cache.size > this.maxEntries || this.bytes > this.maxBytes) {
                const oldestKey = this.cache.keys().next().value;
                this.bytes -= this.cache.get(oldestKey).bytes;
                this.cache.delete(oldestKey);
              }
            }
          }
          for (const cb of job.subscribers) cb(result);
        }
      }
    } finally { this.running = false; this.scheduleNext(); }
  }
  clear() {
    this.generation += 1;
    this.cancelSchedule?.(); this.cancelSchedule = null;
    for (const job of this.pending.values()) { job.cancelled = true; job.subscribers.clear(); }
    this.pending.clear(); this.queue = []; this.cache.clear(); this.bytes = 0;
  }
  dispose() { if (!this.disposed) { this.clear(); this.disposed = true; } }
  getStats() {
    return Object.freeze({ entries: this.cache.size, bytes: this.bytes,
      pending: this.pending.size, queued: this.queue.filter(x => !x.cancelled).length,
      rendering: this.running, disposed: this.disposed });
  }
}
