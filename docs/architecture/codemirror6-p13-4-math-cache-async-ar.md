# P13.4 — Math Cache & Asynchronous Rendering

**الحالة:** Implemented in the isolated CodeMirror runtime; production cutover remains deferred.
**التاريخ:** 30 ديسمبر 2026
**الاعتماد:** P13.1 syntax contract، P13.2 KaTeX 0.19.4، P13.3 Math Widget.

## القرار التنفيذي

KaTeX exposes a synchronous renderToString API. A Web Worker was not introduced in this unit: the current WebView CSP intentionally denies workers, the Android asset/navigation boundary has a fixed local-resource allowlist, and moving the renderer into a worker would expand the security and packaging surface before device measurements justify that cost.

Instead, Math rendering is asynchronously scheduled outside WidgetType.toDOM. One formula is processed per idle callback (with a timer fallback on WebViews without requestIdleCallback). This gives CodeMirror and browser input an opportunity to process events between formulas. The individual KaTeX call remains synchronous on the main thread; a single unusually expensive formula can still occupy one task. P15 device measurements determine whether a dedicated worker is warranted.

## Cache contract

- LRU is scoped to one live-preview ViewPlugin / document session and is destroyed with that plugin.
- Key fields: deterministic TeX source hash + source length, exact KaTeX renderer version, normalized light/dark theme, and inline/display mode.
- Cache entries retain the exact source beside the hash to guard against collisions.
- Bounds: 96 entries, approximately 1 MiB of source/output strings, 16,384 UTF-16 source units, and 256 KiB output per formula.
- Both successful output and safe failure outcomes are cacheable. Renderer exception text is never exposed.
- A cache hit is delivered asynchronously and does not invoke KaTeX again.
- In-flight identical requests are coalesced. Cancelling one widget removes only its subscription; work is dropped when the last subscriber leaves.
- clear() and dispose() cancel scheduled work and release cached TeX/HTML. Plugin destruction calls dispose().

## Revision and lifecycle safety

- Each render request captures documentId, sessionId, the CodeMirror document object and a monotonic document revision StateField.
- A completion is applied only if the DOM widget is still connected, the same immutable document object and local document revision are current, and document/session identity still matches.
- Any document edit increments the revision field; setState for a new document replaces the plugin and disposes its pending work/cache.
- Widget destroy() cancels its own subscription. A stale completion cannot replace newer source or another session's DOM.
- Theme changes rebuild the visible preview decorations; theme is also part of the cache key.
- Cache contains rendered strings only. No EditorView, Widget DOM, FocusNode, selection, clipboard, controller or IME state is cached.

## Failure behaviour

Pending widgets keep the original Markdown source visible as inert text. Successful rendering replaces it only after the revision/session guard passes. Invalid TeX, oversized source/output, or renderer exceptions leave the full raw Markdown source visible with a bounded invalid marker. No exception detail or untrusted HTML is inserted.

## Automated coverage

- Cache hit and LRU reuse; renderer-version/source/theme/display-mode invalidation.
- In-flight request coalescing; per-subscriber cancellation; last-subscriber cancellation.
- Session clear/dispose, bounded entry/byte counts and safe error caching.
- Inline and display widget async rendering; copy remains raw TeX.
- Stale document revision and stale session completion rejection.
- Widget destruction cancellation and theme-sensitive widget identity.
- KaTeX synchronous baseline benchmark: two warm-ups and nine measured samples for small, medium, large and 100-formula fixtures. CI reports p50/p95/max; these Node numbers are not Android WebView performance claims.

## Boundaries and acceptance

No Bridge protocol, Flutter Reader, flutter_math_fork, NotesRepository, SQLite schema, content_md, production routing, or TextField fallback changes. No CDN, worker, remote resource, or CSP expansion is introduced.

P13.4 automated implementation does not close P13.5 fallback acceptance or the P13 device-performance gate. The benchmark is a Node renderer baseline only. Actual WebView frame latency, input responsiveness, cache memory behaviour and long-document performance still require the same Android device and fixtures used by the P15 performance matrix.
