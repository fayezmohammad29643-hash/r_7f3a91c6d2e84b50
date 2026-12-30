import { LanguageDescription, LanguageSupport, StreamLanguage } from '@codemirror/language';
import { markdown } from '@codemirror/lang-markdown';
import { GFM } from '@lezer/markdown';

import { observantMathSyntax } from './math_syntax.js';

/**
 * Adapter used by CodeMirror's official language-data registry for legacy
 * StreamParser modes. Keep it local because @codemirror/language deliberately
 * exposes the lower-level StreamLanguage API, not a generic legacy helper.
 */
function streamLanguageSupport(parser) {
  return new LanguageSupport(StreamLanguage.define(parser));
}

/**
 * Only languages confirmed by Observant's Markdown fixtures are registered.
 * A CodeFence language is a nested syntax highlighter, not another editor or
 * a semantic parser for application services.
 *
 * The official CodeMirror language-data registry uses this same Dart
 * compatibility mode. Its module is a real async chunk so ordinary notes do
 * not download or initialize the Dart highlighter.
 */
export const DART_CODE_LANGUAGE = LanguageDescription.of({
  name: 'Dart',
  alias: ['dart'],
  extensions: ['dart'],
  load: async () => {
    const { dart } = await import('@codemirror/legacy-modes/mode/clike');
    return streamLanguageSupport(dart);
  },
});

export const OBSERVANT_CODE_LANGUAGES = Object.freeze([
  DART_CODE_LANGUAGE,
]);

/**
 * The editor's syntax-only Markdown profile.
 *
 * Lezer owns the incremental Markdown syntax tree. GFM is enabled to match
 * the standard Markdown surface accepted by NoteMarkdownEngine. Observant-
 * specific constructs remain source text here until their dedicated editor
 * packages; semantic references and application services stay in Dart.
 *
 * Dart is resolved lazily through LanguageDescription only for a matching
 * fenced code block. Unknown language tags have no default parser and remain
 * plain, selectable source. Math and Mermaid fences belong to their dedicated
 * render phases and are deliberately not aliases for a programming language.
 *
 * Keep the Markdown keymap disabled because core_editor.js installs the
 * explicitly ordered keymap used by the mobile editor.
 */
export const observantMarkdownSupport = markdown({
  addKeymap: false,
  extensions: [GFM, observantMathSyntax],
  codeLanguages: OBSERVANT_CODE_LANGUAGES,
});
