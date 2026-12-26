import { markdown } from '@codemirror/lang-markdown';
import { GFM } from '@lezer/markdown';

/**
 * The editor's syntax-only Markdown profile.
 *
 * Lezer owns the incremental editor syntax tree. GFM is enabled to match the
 * standard Markdown surface accepted by NoteMarkdownEngine. Observant-specific
 * constructs remain source text here until their dedicated editor packages;
 * semantic references and application services stay in Dart.
 *
 * Keep the Markdown keymap disabled because core_editor.js installs the
 * explicitly ordered keymap used by the mobile editor.
 */
export const observantMarkdownSupport = markdown({
  addKeymap: false,
  extensions: [GFM],
});
