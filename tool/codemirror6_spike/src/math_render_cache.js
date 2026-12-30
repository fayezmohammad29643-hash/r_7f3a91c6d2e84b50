import katex from 'katex';

const DEFAULT_MAX_ENTRIES = 96;
const DEFAULT_MAX_BYTES = 1024 * 1024;
const DEFAULT_MAX_SOURCE_LENGTH = 16_384;
const DEFAULT_MAX_OUTPUT_LENGTH = 256 * 1024;

export function hashMathSource(source) {
  if (typeof source !== 'string') throw new TypeError('math_source_must_be_string');
  let first = 2166136261;
  let second = 5381;
  for (let index = 0; index < source.length; index += 1) {
    const code = source.charCodeAt(index);
    first = Math.imul(first ^ code, 16777619) >>> 0;
    second = (Math.imul(second, 33) ^ code) >>> 0;
  }
  return first.toString(16).padStart(8, '0') +
    second.toString(16).padStart(8, '0');
}

function defaultSchedule(callback) {
  const host = globalThis;
  if (typeof host.requestIdleCallback === 'function') {
    const handle = host.requestIdleCallback(callback, { timeout: 80 });
    return () => host.cancelIdleCallback?.(handle);
  }
  const handle = host.setTimeout(() => callback({
    didTimeout: true,
    timeRemaining: () => 0,
  }), 0);
  return () => host.clearTimeout(handle);
}

function defaultRender(source, displayMode) {
  return katex.renderToString(source, {
    displayMode,
    output: 'htmlAndMathml',
    throwOnError: true,
    trust: false,
    maxExpand: 1000,
    maxSize: 20,
    strict: 'warn',
  });
}

/**
 * Session-scoped, bounded LRU for inert KaTeX output.
 *
 * Rendering is deliberately scheduled outside WidgetType.toDOM. One formula
 * is rendered per idle/timer turn; CodeMirror and browser input can run between
 * jobs. KaTeX itself remains synchronous, so a single expensive formula can
 * still consume one main-thread slice.
 */
export class MathRenderCache {
  constructor({
    render = defaultRender,
    rendererVersion = katex.version ?? 'unknown',
    schedule = defaultSchedule,
    maxEntries = DEFAULT_MAX_ENTRIES,
    maxBytes = DEFAULT_MAX_BYTES,
    maxSourceLength = DEFAULT_MAX_SOURCE_LENGTH,
    maxOutputLength = DEFAULT_MAX_OUTPUT_LENGTH,
  } = {}) {
    if (typeof render !== 'function' || typeof schedule !== 'function' ||
        typeof rendererVersion !== 'string' || rendererVersion.length === 0 ||
        !Number.isSafeInteger(maxEntries) || maxEntries < 1 ||
        !Number.isSafeInteger(maxBytes) || maxBytes < 1 ||
        !Number.isSafeInteger(maxSourceLength) || maxSourceLength < 1 ||
        !Number.isSafeInteger(maxOutputLength) || maxOutputLength < 1) {
      throw new TypeError('invalid_math_render_cache_configuration');
    }
    this.render = render;
    this.rendererVersion = rendererVersion;
    this.schedule = schedule;
    this.maxEntries = maxEntries;
    this.maxBytes = maxBytes;
    this.maxSourceLength = maxSourceLength;
    this.maxOutputLength = maxOutputLength;
    this.cache = new Map();
    this.pending = new Map();
    this.queue = [];
    this.scheduledCancel = null;
    this.cacheBytes = 0;
    this.generation = 0;
    this.disposed = false;
  }

  _key(source, displayMode, theme) {
    return [
      hashMathSource(source),
      source.length,
      this.rendererVersion,
      theme,
      displayMode ? 'display' : 'inline',
    ].join(':');
  }

  _read(key, source) {
    const entry = this.cache.get(key);
    if (!entry || entry.source !== source) return null;
    this.cache.delete(key);
    this.cache.set(key, entry);
    return entry.result;
  }

  _write(key, source, result) {
    if (result.html !== null && result.html.length > this.maxOutputLength) {
      result = { html: null, error: 'render_output_too_large' };
    }
    const bytes = (source.length + (result.html?.length ?? 0)) * 2 + 64;
    if (bytes > this.maxBytes) return result;
    const previous = this.cache.get(key);
    if (previous) {
      this.cacheBytes -= previous.bytes;
      this.cache.delete(key);
    }
    this.cache.set(key, { source, result, bytes });
    this.cacheBytes += bytes;
    while (this.cache.size > this.maxEntries || this.cacheBytes > this.maxBytes) {
      const oldestKey = this.cache.keys().next().value;
      const oldest = this.cache.get(oldestKey);
      this.cache.delete(oldestKey);
      this.cacheBytes -= oldest.bytes;
    }
    return result;
  }

  request({ source, displayMode, theme = 'light', onComplete }) {
    if (this.disposed) throw new Error('math_render_cache_disposed');
    if (typeof source !== 'string' || source.length > this.maxSourceLength ||
        typeof displayMode !== 'boolean' || typeof theme !== 'string' ||
        theme.length === 0 || theme.length > 32 ||
        typeof onComplete !== 'function') {
      throw new TypeError('invalid_math_render_request');
    }

    const baseKey = this._key(source, displayMode, theme);
    let key = baseKey;
    let collision = 0;
    while ((this.cache.has(key) && this.cache.get(key).source !== source) ||
        (this.pending.has(key) && this.pending.get(key).source !== source)) {
      collision += 1;
      key = baseKey + ':collision:' + collision;
    }
    const generation = this.generation;
    const cached = this._read(key, source);
    let active = true;
    const deliver = result => {
      if (!active || this.disposed || generation !== this.generation) return;
      active = false;
      try { onComplete({ ...result }); } catch { /* Subscriber teardown is isolated. */ }
    };
    if (cached) {
      Promise.resolve().then(() => deliver(cached));
      return () => { active = false; };
    }

    let job = this.pending.get(key);
    if (!job || job.source !== source) {
      job = { key, source, displayMode, theme, subscribers: new Set(), cancelled: false };
      this.pending.set(key, job);
      this.queue.push(job);
    }
    const subscriber = result => deliver(result);
    job.subscribers.add(subscriber);
    this._scheduleNext();

    return () => {
      if (!active) return;
      active = false;
      job.subscribers.delete(subscriber);
      if (job.subscribers.size === 0) {
        job.cancelled = true;
        if (this.pending.get(key) === job) this.pending.delete(key);
      }
    };
  }

  _scheduleNext() {
    if (this.disposed || this.scheduledCancel || this.queue.length === 0) return;
    this.scheduledCancel = this.schedule(() => {
      this.scheduledCancel = null;
      this._renderNext();
    });
  }

  _renderNext() {
    if (this.disposed) return;
    const job = this.queue.shift();
    if (job && !job.cancelled && this.pending.get(job.key) === job) {
      let result;
      try {
        const html = this.render(job.source, job.displayMode);
        if (typeof html !== 'string') throw new TypeError('invalid_math_render_output');
        result = { html, error: null };
      } catch {
        result = { html: null, error: 'math_render_failed' };
      }
      if (!job.cancelled && this.pending.get(job.key) === job) {
        this.pending.delete(job.key);
        result = this._write(job.key, job.source, result);
        for (const subscriber of [...job.subscribers]) subscriber(result);
        job.subscribers.clear();
      }
    }
    this._scheduleNext();
  }

  clear() {
    this.generation += 1;
    if (this.scheduledCancel) {
      this.scheduledCancel();
      this.scheduledCancel = null;
    }
    for (const job of this.pending.values()) {
      job.cancelled = true;
      job.subscribers.clear();
    }
    this.pending.clear();
    this.queue = [];
    this.cache.clear();
    this.cacheBytes = 0;
  }

  dispose() {
    if (this.disposed) return;
    this.clear();
    this.disposed = true;
  }

  getStats() {
    return Object.freeze({
      entries: this.cache.size,
      bytes: this.cacheBytes,
      pending: this.pending.size,
      queued: this.queue.filter(job => !job.cancelled).length,
      disposed: this.disposed,
    });
  }
}
