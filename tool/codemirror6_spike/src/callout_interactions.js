import {
  codeFolding,
  foldEffect,
  foldedRanges,
  syntaxTree,
  unfoldEffect,
} from '@codemirror/language';
import { EditorView, ViewPlugin } from '@codemirror/view';

import {
  collectCalloutsInRanges,
  findCalloutAtPosition,
} from './callout_decorations.js';

export const CALLOUT_TYPE_OPTIONS = Object.freeze([
  { type: 'note', label: 'Note' },
  { type: 'warning', label: 'Warning' },
  { type: 'caution', label: 'Caution' },
  { type: 'danger', label: 'Danger' },
  { type: 'error', label: 'Error' },
  { type: 'tip', label: 'Tip' },
  { type: 'success', label: 'Success' },
  { type: 'question', label: 'Question' },
  { type: 'important', label: 'Important' },
  { type: 'abstract', label: 'Abstract' },
  { type: 'summary', label: 'Summary' },
  { type: 'example', label: 'Example' },
]);

function isBodyFolded(state, callout) {
  let found = false;
  foldedRanges(state).between(callout.bodyFrom, callout.to, (from, to) => {
    if (from <= callout.bodyFrom && to >= callout.to) found = true;
  });
  return found;
}

function readPosition(dataset, key, max) {
  const value = Number(dataset[key]);
  return Number.isSafeInteger(value) && value >= 0 && value <= max ? value : null;
}


export function getCalloutDeletionRange(state, callout) {
  if (!state?.doc || !callout ||
      !Number.isSafeInteger(callout.from) ||
      !Number.isSafeInteger(callout.to)) return null;
  const current = findCalloutAtPosition(state, callout.from);
  if (!current || current.from !== callout.from || current.to !== callout.to) return null;

  // Consume one line terminator following the blockquote, but preserve an
  // additional blank line that separates the next Markdown block.
  const following = state.doc.sliceString(
    current.to,
    Math.min(state.doc.length, current.to + 2),
  );
  const lineBreakLength = following.startsWith('\r\n')
    ? 2
    : following.startsWith('\n')
      ? 1
      : 0;
  return { from: current.from, to: current.to + lineBreakLength };
}

export function deleteSelectedCallout(view, expectedCallout) {
  if (!view?.state || view.state.readOnly || view.composing) return false;
  const selection = view.state.selection.main;
  if (selection.empty ||
      selection.from !== expectedCallout?.from ||
      selection.to !== expectedCallout?.to) return false;

  const range = getCalloutDeletionRange(view.state, expectedCallout);
  if (!range) return false;
  view.dispatch({
    changes: { from: range.from, to: range.to, insert: '' },
    selection: { anchor: range.from },
    userEvent: 'delete',
    scrollIntoView: true,
  });
  view.focus?.();
  return true;
}

export function calloutBackspaceCommand(view) {
  if (!view?.state || view.state.readOnly || view.composing) return false;
  const selection = view.state.selection.main;

  if (!selection.empty) {
    const callout = findCalloutAtPosition(view.state, selection.from);
    if (!callout ||
        selection.from !== callout.from ||
        selection.to !== callout.to) return false;
    return deleteSelectedCallout(view, callout);
  }

  const callout = findCalloutAtPosition(view.state, selection.head);
  if (!callout || selection.head !== callout.from) return false;

  // First Backspace only selects the exact Callout range.
  // A second Backspace deletes only while that same source range remains selected.
  view.dispatch({
    selection: { anchor: callout.from, head: callout.to },
    scrollIntoView: true,
  });
  return true;
}

export function shouldAcceptCalloutLongPress(candidate, {
  clientX,
  clientY,
  now,
  selection,
}) {
  if (!candidate ||
      !Number.isFinite(clientX) ||
      !Number.isFinite(clientY) ||
      !Number.isFinite(now) ||
      now < candidate.startedAt ||
      now - candidate.startedAt < 500 ||
      now - candidate.startedAt > 5000 ||
      Math.hypot(clientX - candidate.x, clientY - candidate.y) > 8 ||
      selection?.anchor !== candidate.selectionAnchor ||
      selection?.head !== candidate.selectionHead) return false;
  return true;
}

export function setCalloutType(view, callout, nextType) {
  if (!view || !callout || !/^[A-Za-z][A-Za-z0-9_-]*$/.test(String(nextType))) return false;
  const current = findCalloutAtPosition(view.state, callout.typeFrom);
  if (!current || current.from !== callout.from) return false;
  const normalized = String(nextType).toLowerCase();
  if (normalized === current.type) return false;
  view.dispatch({
    changes: { from: current.typeFrom, to: current.typeTo, insert: normalized },
  });
  return true;
}

export function focusCalloutTitle(view, callout) {
  if (!view || !callout) return false;
  if (callout.titleFrom === callout.titleTo && !callout.titleHasSeparator) {
    view.dispatch({
      changes: { from: callout.titleFrom, insert: ' ' },
      selection: { anchor: callout.titleFrom + 1 },
    });
  } else {
    view.dispatch({ selection: { anchor: callout.titleFrom } });
  }
  view.focus?.();
  return true;
}

export function initialCalloutFoldEffect(callout, previousFold = null) {
  if (!callout || callout.bodyFrom >= callout.to) return null;
  if (callout.fold === '-') return foldEffect.of({ from: callout.bodyFrom, to: callout.to });
  if (previousFold === '-') {
    return unfoldEffect.of({ from: callout.bodyFrom, to: callout.to });
  }
  return null;
}

export function toggleCalloutFold(view, callout) {
  if (!view || !callout || !['+', '-'].includes(callout.fold) || callout.bodyFrom >= callout.to) return false;
  const effect = isBodyFolded(view.state, callout)
    ? unfoldEffect.of({ from: callout.bodyFrom, to: callout.to })
    : foldEffect.of({ from: callout.bodyFrom, to: callout.to });
  view.dispatch({ effects: effect });
  return true;
}

export function calloutEnterCommand(view) {
  if (!view || !view.state || view.state.readOnly) return false;
  const selection = view.state.selection.main;
  const callout = findCalloutAtPosition(view.state, selection.head);
  if (!callout) return false;

  const line = view.state.doc.lineAt(selection.head);
  const beforeCursor = line.text.slice(0, Math.max(0, selection.head - line.from));
  const quotePrefix = beforeCursor.match(/^([ \t]*(?:>[ \t]?)+)/)?.[1] || '> ';
  const afterQuote = beforeCursor.slice(quotePrefix.length);
  const list = afterQuote.match(/^([ \t]*(?:[-+*]|\d+[.)])[ \t]+)/);
  const continuation = list && afterQuote.slice(list[0].length).trim().length > 0
    ? quotePrefix + list[0]
    : quotePrefix;
  const insert = '\n' + continuation;
  view.dispatch({
    changes: { from: selection.from, to: selection.to, insert },
    selection: { anchor: selection.from + insert.length },
  });
  return true;
}

class CalloutInteractionView {
  constructor(view) {
    this.initializedCallouts = new Map();
    this.typePicker = null;
    this.deleteAction = null;
    this.selectedCallout = null;
    this.pendingTouch = null;
    this.longPressTimer = null;
    this.handledContextMenu = null;
    this.disabled = false;
    this.destroyed = false;
    this.dom = view.dom;
    this.scrollDOM = view.scrollDOM;
    this.scrollHandler = () => {
      this.cancelLongPress();
      this.closeDeleteAction();
    };
    this.scrollDOM?.addEventListener('scroll', this.scrollHandler, { passive: true });
    this.initializeVisibleCallouts(view);
  }

  update(update) {
    if (this.disabled) return;
    try {
      if (update.docChanged) {
        const mapped = new Map();
        for (const previous of this.initializedCallouts.values()) {
          const from = update.changes.mapPos(previous.from, -1);
          const to = update.changes.mapPos(previous.to, 1);
          if (to > from) mapped.set(from + ':' + to, { ...previous, from, to });
        }
        this.initializedCallouts = mapped;
        this.cancelLongPress();
        this.closeTypePicker();
        this.closeDeleteAction();
      } else if (update.selectionSet || update.viewportChanged) {
        this.cancelLongPress();
        this.closeTypePicker();
        this.closeDeleteAction();
      }
      if (update.docChanged || update.viewportChanged) {
        this.initializeVisibleCallouts(update.view);
      }
    } catch {
      this.disable();
    }
  }

  disable() {
    this.disabled = true;
    this.cancelLongPress();
    this.closeTypePicker();
    this.closeDeleteAction();
  }

  initializeVisibleCallouts(view) {
    if (this.disabled) return;
    try {
      const { callouts } = collectCalloutsInRanges(
        view.state,
        view.visibleRanges,
        syntaxTree(view.state),
      );
      const effects = [];
      for (const callout of callouts) {
        const key = callout.from + ':' + callout.to;
        const previous = this.initializedCallouts.get(key);
        if (!previous || previous.fold !== callout.fold) {
          const effect = initialCalloutFoldEffect(callout, previous?.fold ?? null);
          if (effect) effects.push(effect);
        }
        this.initializedCallouts.set(key, {
          from: callout.from,
          to: callout.to,
          fold: callout.fold,
        });
      }
      if (effects.length) {
        const expectedDoc = view.state.doc;
        Promise.resolve().then(() => {
          if (!this.destroyed && !this.disabled && view.state.doc === expectedDoc) {
            view.dispatch({ effects });
          }
        });
      }
    } catch {
      // Keep the source visible when the optional Callout extension fails.
      this.disable();
    }
  }

  handleClick(event, view) {
    if (this.disabled) return false;
    try { return this.handleClickSafely(event, view); } catch { this.disable(); return false; }
  }

  handleClickSafely(event, view) {
    const target = event.target instanceof Element ? event.target : event.target?.parentElement;
    if (!target) return false;
    if (this.typePicker?.contains(target)) return false;
    const isDeleteAction = this.deleteAction?.contains(target) ?? false;
    if (!isDeleteAction && this.typePicker) this.closeTypePicker();
    if (!isDeleteAction && this.deleteAction) this.closeDeleteAction();

    const action = target.closest('[data-callout-action]');
    if (action && view.dom.contains(action)) {
      event.preventDefault();
      if (action.dataset.calloutAction === 'delete') {
        const selected = this.selectedCallout;
        this.closeDeleteAction();
        if (selected) deleteSelectedCallout(view, selected);
        return true;
      }
      if (action.dataset.calloutAction === 'type') {
        this.openTypePicker(view, action);
        return true;
      }
      if (action.dataset.calloutAction === 'fold') {
        const bodyFrom = readPosition(action.dataset, 'calloutBodyFrom', view.state.doc.length);
        if (bodyFrom !== null) {
          const callout = findCalloutAtPosition(view.state, bodyFrom);
          if (callout) toggleCalloutFold(view, callout);
        }
        return true;
      }
      if (action.dataset.calloutAction === 'title') {
        const position = readPosition(action.dataset, 'calloutTitlePosition', view.state.doc.length);
        const callout = position === null ? null : findCalloutAtPosition(view.state, position);
        if (callout) focusCalloutTitle(view, callout);
        return true;
      }
    }

    if (target.closest('.cm-observant-callout-title')) {
      const position = view.posAtCoords({ x: event.clientX, y: event.clientY });
      if (position !== null) {
        view.dispatch({ selection: { anchor: position } });
        view.focus();
        event.preventDefault();
        return true;
      }
    }
    return false;
  }

  handleKeyDown(event, view) {
    if (this.disabled) return false;
    try { return this.handleKeyDownSafely(event, view); } catch { this.disable(); return false; }
  }

  handleKeyDownSafely(event, view) {
    if (event.key === 'Escape' && (this.typePicker || this.deleteAction)) {
      event.preventDefault();
      this.closeTypePicker();
      this.closeDeleteAction();
      view.focus();
      return true;
    }
    const target = event.target instanceof Element ? event.target : event.target?.parentElement;
    if (target?.closest('.cm-observant-callout-title-placeholder') &&
        ['Enter', ' '].includes(event.key)) {
      event.preventDefault();
      const position = readPosition(target.dataset, 'calloutTitlePosition', view.state.doc.length);
      const callout = position === null ? null : findCalloutAtPosition(view.state, position);
      if (callout) focusCalloutTitle(view, callout);
      return true;
    }
    return false;
  }


  handlePointerDown(event, view) {
    this.cancelLongPress();
    this.handledContextMenu = null;
    if (this.disabled || event.pointerType !== 'touch' || event.button !== 0) return false;
    const target = event.target instanceof Element
      ? event.target
      : event.target?.parentElement;
    if (!target?.closest('.cm-observant-callout-line') ||
        target.closest('[data-callout-action]')) return false;
    const position = view.posAtCoords({ x: event.clientX, y: event.clientY });
    const callout = position === null ? null : findCalloutAtPosition(view.state, position);
    if (!callout) return false;
    const selection = view.state.selection.main;
    const candidate = {
      pointerId: event.pointerId,
      x: event.clientX,
      y: event.clientY,
      startedAt: Date.now(),
      selectionAnchor: selection.anchor,
      selectionHead: selection.head,
      calloutFrom: callout.from,
      calloutTo: callout.to,
    };
    this.pendingTouch = candidate;
    this.longPressTimer = window.setTimeout(() => {
      this.longPressTimer = null;
      if (this.pendingTouch !== candidate || this.destroyed || this.disabled) return;
      if (!shouldAcceptCalloutLongPress(candidate, {
        clientX: candidate.x,
        clientY: candidate.y,
        now: Date.now(),
        selection: view.state.selection.main,
      })) {
        this.pendingTouch = null;
        return;
      }
      const current = findCalloutAtPosition(view.state, candidate.calloutFrom);
      if (!current ||
          current.from !== candidate.calloutFrom ||
          current.to !== candidate.calloutTo) {
        this.pendingTouch = null;
        return;
      }
      this.handledContextMenu = {
        pointerId: candidate.pointerId,
        x: candidate.x,
        y: candidate.y,
        expiresAt: Date.now() + 1200,
      };
      this.openDeleteAction(view, current, candidate.x, candidate.y);
    }, 550);
    return false;
  }

  handlePointerMove(event) {
    const candidate = this.pendingTouch;
    if (!candidate) return false;
    if (candidate.pointerId !== event.pointerId ||
        Math.hypot(event.clientX - candidate.x, event.clientY - candidate.y) > 8) {
      this.cancelLongPress();
      this.closeDeleteAction();
    }
    return false;
  }

  handlePointerUp(event) {
    const candidate = this.pendingTouch;
    if (!candidate || candidate.pointerId !== event.pointerId) return false;
    if (this.longPressTimer !== null) {
      window.clearTimeout(this.longPressTimer);
      this.longPressTimer = null;
      this.pendingTouch = null;
    }
    return false;
  }

  handleContextMenu(event, view) {
    if (this.disabled) return false;
    const handled = this.handledContextMenu;
    if (handled && Date.now() <= handled.expiresAt &&
        Math.hypot(event.clientX - handled.x, event.clientY - handled.y) <= 16) {
      event.preventDefault();
      this.handledContextMenu = null;
      return true;
    }
    const candidate = this.pendingTouch;
    if (!candidate) return false;
    if (!shouldAcceptCalloutLongPress(candidate, {
      clientX: event.clientX,
      clientY: event.clientY,
      now: Date.now(),
      selection: view.state.selection.main,
    })) {
      this.cancelLongPress();
      return false;
    }
    const position = view.posAtCoords({ x: event.clientX, y: event.clientY });
    const callout = position === null ? null : findCalloutAtPosition(view.state, position);
    if (!callout ||
        callout.from !== candidate.calloutFrom ||
        callout.to !== candidate.calloutTo) {
      this.cancelLongPress();
      return false;
    }
    this.cancelLongPress();
    this.handledContextMenu = {
      pointerId: candidate.pointerId,
      x: candidate.x,
      y: candidate.y,
      expiresAt: Date.now() + 1200,
    };
    event.preventDefault();
    this.openDeleteAction(view, callout, event.clientX, event.clientY);
    return true;
  }

  openDeleteAction(view, callout, clientX, clientY) {
    this.closeDeleteAction();
    const current = findCalloutAtPosition(view.state, callout.from);
    if (!current || current.from !== callout.from || current.to !== callout.to) return false;

    // Select the whole source range before showing the explicit delete action.
    view.dispatch({
      selection: { anchor: current.from, head: current.to },
      scrollIntoView: true,
    });
    this.selectedCallout = { from: current.from, to: current.to };

    const button = document.createElement('button');
    button.type = 'button';
    button.className = 'cm-observant-callout-delete-action';
    button.dataset.calloutAction = 'delete';
    button.textContent = 'Delete callout';
    button.setAttribute('aria-label', 'Delete selected callout');
    button.setAttribute('title', 'Delete callout');
    button.setAttribute('contenteditable', 'false');

    const editorRect = view.dom.getBoundingClientRect();
    const x = Math.max(4, Math.min(clientX - editorRect.left, editorRect.width - 148));
    const y = Math.max(4, clientY - editorRect.top - 44);
    button.style.left = x + 'px';
    button.style.top = y + 'px';
    view.dom.append(button);
    this.deleteAction = button;
    return true;
  }

  cancelLongPress() {
    this.pendingTouch = null;
    if (this.longPressTimer !== null) {
      window.clearTimeout(this.longPressTimer);
      this.longPressTimer = null;
    }
  }

  closeDeleteAction() {
    this.deleteAction?.remove();
    this.deleteAction = null;
    this.selectedCallout = null;
  }

  openTypePicker(view, trigger) {
    this.closeTypePicker();
    const typeFrom = readPosition(trigger.dataset, 'calloutTypeFrom', view.state.doc.length);
    const typeTo = readPosition(trigger.dataset, 'calloutTypeTo', view.state.doc.length);
    if (typeFrom === null || typeTo === null || typeTo <= typeFrom) return;

    const picker = document.createElement('div');
    picker.className = 'cm-observant-callout-type-picker';
    picker.setAttribute('role', 'menu');
    picker.setAttribute('aria-label', 'Callout type');
    for (const option of CALLOUT_TYPE_OPTIONS) {
      const button = document.createElement('button');
      button.type = 'button';
      button.className = 'cm-observant-callout-type-option';
      button.setAttribute('role', 'menuitem');
      button.textContent = option.label;
      button.addEventListener('click', event => {
        event.preventDefault();
        const current = findCalloutAtPosition(view.state, typeFrom);
        if (current && current.typeFrom === typeFrom) setCalloutType(view, current, option.type);
        this.closeTypePicker();
        view.focus();
      });
      picker.append(button);
    }
    const triggerRect = trigger.getBoundingClientRect();
    const editorRect = view.dom.getBoundingClientRect();
    picker.style.left = Math.max(0, triggerRect.left - editorRect.left) + 'px';
    picker.style.top = Math.max(0, triggerRect.bottom - editorRect.top) + 'px';
    view.dom.append(picker);
    this.typePicker = picker;
    picker.querySelector('button')?.focus();
  }

  closeTypePicker() {
    this.typePicker?.remove();
    this.typePicker = null;
  }

  destroy() {
    this.destroyed = true;
    this.cancelLongPress();
    this.scrollDOM?.removeEventListener('scroll', this.scrollHandler);
    this.closeTypePicker();
    this.closeDeleteAction();
  }
}

const calloutInteractionPlugin = ViewPlugin.fromClass(CalloutInteractionView);
export const calloutInteractionExtension = [
  codeFolding(),
  calloutInteractionPlugin,
  EditorView.domEventHandlers({
    click(event, view) {
      return view.plugin(calloutInteractionPlugin)?.handleClick(event, view) ?? false;
    },
    keydown(event, view) {
      return view.plugin(calloutInteractionPlugin)?.handleKeyDown(event, view) ?? false;
    },
    pointerdown(event, view) {
      return view.plugin(calloutInteractionPlugin)?.handlePointerDown(event, view) ?? false;
    },
    pointermove(event, view) {
      return view.plugin(calloutInteractionPlugin)?.handlePointerMove(event, view) ?? false;
    },
    pointerup(event, view) {
      return view.plugin(calloutInteractionPlugin)?.handlePointerUp(event, view) ?? false;
    },
    pointercancel(event, view) {
      view.plugin(calloutInteractionPlugin)?.cancelLongPress();
      return false;
    },
    contextmenu(event, view) {
      return view.plugin(calloutInteractionPlugin)?.handleContextMenu(event, view) ?? false;
    },
    wheel(event, view) {
      const plugin = view.plugin(calloutInteractionPlugin);
      if (plugin) {
        plugin.cancelLongPress();
        plugin.closeDeleteAction();
      }
      return false;
    },
  }),
];
