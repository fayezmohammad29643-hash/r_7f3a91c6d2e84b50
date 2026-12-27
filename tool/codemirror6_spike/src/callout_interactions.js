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
    this.destroyed = false;
    this.initializeVisibleCallouts(view);
  }

  update(update) {
    if (update.docChanged) {
      const mapped = new Map();
      for (const previous of this.initializedCallouts.values()) {
        const from = update.changes.mapPos(previous.from, -1);
        const to = update.changes.mapPos(previous.to, 1);
        if (to > from) mapped.set(from + ':' + to, { ...previous, from, to });
      }
      this.initializedCallouts = mapped;
      this.closeTypePicker();
    }
    if (update.docChanged || update.viewportChanged) this.initializeVisibleCallouts(update.view);
  }

  initializeVisibleCallouts(view) {
    const { callouts } = collectCalloutsInRanges(view.state, view.visibleRanges, syntaxTree(view.state));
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
        if (!this.destroyed && view.state.doc === expectedDoc) view.dispatch({ effects });
      });
    }
  }

  handleClick(event, view) {
    const target = event.target instanceof Element ? event.target : event.target?.parentElement;
    if (!target) return false;
    if (this.typePicker?.contains(target)) return false;
    if (this.typePicker) this.closeTypePicker();

    const action = target.closest('[data-callout-action]');
    if (action && view.dom.contains(action)) {
      event.preventDefault();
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
    if (event.key === 'Escape' && this.typePicker) {
      event.preventDefault();
      this.closeTypePicker();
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
    this.closeTypePicker();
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
  }),
];
