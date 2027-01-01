import { EditorView } from '@codemirror/view';

const DEFAULT_SETTLE_DELAY_MS = 300;
const DEFAULT_POLL_INTERVAL_MS = 16;

/**
 * Tracks the browser's real IME composition lifecycle without changing
 * CodeMirror's composing range or intercepting native input events.
 *
 * compositionend is followed by a quiet window so the final platform input
 * event can reach CodeMirror. The final insertFromComposition InputEvent also
 * restarts that window if it arrives after compositionend. If CodeMirror still
 * reports a composing change, the fence remains closed and is checked again
 * on the next frame interval.
 */
export class ImeCompositionFence {
  constructor({
    onChange = () => {},
    setTimer = (callback, delay) => setTimeout(callback, delay),
    clearTimer = timer => clearTimeout(timer),
    settleDelayMs = DEFAULT_SETTLE_DELAY_MS,
    pollIntervalMs = DEFAULT_POLL_INTERVAL_MS,
  } = {}) {
    if (typeof onChange !== 'function' ||
        typeof setTimer !== 'function' ||
        typeof clearTimer !== 'function' ||
        !Number.isSafeInteger(settleDelayMs) ||
        settleDelayMs < 0 ||
        !Number.isSafeInteger(pollIntervalMs) ||
        pollIntervalMs < 1) {
      throw new TypeError('invalid_ime_composition_fence_configuration');
    }

    this._onChange = onChange;
    this._setTimer = setTimer;
    this._clearTimer = clearTimer;
    this._settleDelayMs = settleDelayMs;
    this._pollIntervalMs = pollIntervalMs;
    this._active = false;
    this._ending = false;
    this._pendingView = null;
    this._timer = null;
    this._generation = 0;
    this._disposed = false;
    this._waiters = new Set();
  }

  get active() {
    return this._active;
  }

  start(view = null) {
    if (this._disposed) return;
    this._generation += 1;
    this._cancelTimer();
    this._ending = false;
    this._pendingView = view;
    this._setActive(true);
  }

  update(view = null) {
    if (!this._active) {
      this.start(view);
      return;
    }
    if (this._ending) {
      this._pendingView = view;
      this._scheduleSettle(this._settleDelayMs);
    }
  }

  observe(view) {
    if (view?.composing && !this._active) {
      this.start(view);
    } else if (view?.composing && this._ending) {
      this._pendingView = view;
      this._scheduleSettle(this._pollIntervalMs);
    }
  }

  observeInput(event, view) {
    if (event?.isComposing || event?.inputType === 'insertCompositionText') {
      // The InputEvent is authoritative even when CodeMirror's composing
      // flag has already flipped during a delayed WebView event sequence.
      if (!this._active || this._ending) {
        this.start(view);
      } else {
        this._pendingView = view;
      }
      return;
    }

    // Chromium may dispatch the final composition transaction after
    // compositionend. Android autocorrect may also report a replacement
    // transaction as insertReplacementText. Both restart the quiet window.
    if (event?.inputType === 'insertFromComposition' ||
        event?.inputType === 'insertReplacementText') {
      this.finalInput(view);
    }
  }

  finalInput(view = null) {
    if (this._disposed) return;
    if (!this._active) this.start(view);
    this._ending = true;
    this._pendingView = view;
    this._scheduleSettle(this._settleDelayMs);
  }

  end(view = null) {
    if (!this._active && view?.composing) this.start(view);
    if (!this._active || this._disposed) return;
    this._ending = true;
    this._pendingView = view;
    this._scheduleSettle(this._settleDelayMs);
  }

  /**
   * Native blur is a second signal that the platform is ending composition.
   * Some Android WebViews omit compositionend after focus leaves contentDOM.
   * Keep the fence active until CodeMirror reports that its composing range
   * has settled; never clear it merely because blur was requested.
   */
  blur(view = null) {
    if (this._disposed) return;
    this.observe(view);
    if (!this._active) return;
    this.end(view);
  }

  documentChanged(view) {
    if (view?.composing && !this._active) this.start(view);
    if (this._active && this._ending) {
      this._pendingView = view;
      this._scheduleSettle(this._settleDelayMs);
    }
  }

  whenSettled() {
    if (!this._active) return Promise.resolve();
    return new Promise(resolve => this._waiters.add(resolve));
  }

  reset() {
    this._generation += 1;
    this._cancelTimer();
    this._ending = false;
    this._pendingView = null;
    this._setActive(false);
  }

  dispose() {
    if (this._disposed) return;
    this.reset();
    this._disposed = true;
  }

  _setActive(active) {
    if (this._active === active) return;
    this._active = active;
    this._onChange(active);
    if (!active) {
      const waiters = [...this._waiters];
      this._waiters.clear();
      for (const resolve of waiters) resolve();
    }
  }

  _cancelTimer() {
    if (this._timer === null) return;
    this._clearTimer(this._timer);
    this._timer = null;
  }

  _scheduleSettle(delay) {
    this._cancelTimer();
    const generation = this._generation;
    this._timer = this._setTimer(() => {
      this._timer = null;
      if (this._disposed ||
          generation !== this._generation ||
          !this._active ||
          !this._ending) {
        return;
      }

      if (this._pendingView?.composing) {
        this._scheduleSettle(this._pollIntervalMs);
        return;
      }

      this._ending = false;
      this._pendingView = null;
      this._setActive(false);
    }, delay);
  }
}

/**
 * Observe composition events alongside CodeMirror's own handlers. These
 * observers never claim the event, call preventDefault, or mutate the editor.
 */
export function createImeCompositionExtension(fence) {
  if (!fence ||
      typeof fence.start !== 'function' ||
      typeof fence.update !== 'function' ||
      typeof fence.end !== 'function' ||
      typeof fence.observeInput !== 'function') {
    throw new TypeError('ime_composition_fence_required');
  }

  return EditorView.domEventObservers({
    compositionstart(_event, view) {
      fence.start(view);
    },
    compositionupdate(_event, view) {
      fence.update(view);
    },
    compositionend(_event, view) {
      fence.end(view);
    },
    // Android WebView may omit compositionend when focus moves to a
    // Flutter-owned toolbar. Blur is an additional end signal; the fence
    // still waits until CodeMirror clears its composing range.
    blur(_event, view) {
      fence.blur(view);
    },
    input(event, view) {
      fence.observeInput(event, view);
    },
  });
}

/**
 * Shared fail-closed guard for commands that replace document text or move
 * the selection. It also recovers a missed compositionstart from CodeMirror's
 * own composing state without consulting compositionStarted (which may be
 * true for long stretches on Android while the cursor is on a word).
 */
export function compositionGuardResult(fence, view) {
  if (!fence || typeof fence.observe !== 'function') {
    throw new TypeError('ime_composition_fence_required');
  }
  fence.observe(view);
  return fence.active ? 'composition_active' : null;
}
