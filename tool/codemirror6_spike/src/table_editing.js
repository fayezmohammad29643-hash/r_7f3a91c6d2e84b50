import { ensureSyntaxTree } from '@codemirror/language';
import { EditorState } from '@codemirror/state';

const ROW_NAMES = new Set(['TableHeader', 'TableRow']);

function children(node) {
  const result = [];
  for (let child = node?.firstChild; child; child = child.nextSibling) {
    result.push(child);
  }
  return result;
}

function ancestor(node, name) {
  for (let current = node; current; current = current.parent) {
    if (current.name === name) return current;
  }
  return null;
}

/**
 * Split a GFM table line using unescaped pipe delimiters. Empty cells are
 * represented as source ranges too, even though Lezer intentionally omits
 * empty TableCell nodes. Ranges include cell padding so cursor mapping is
 * stable for both empty and non-empty cells.
 */
function splitTableCells(lineText) {
  const pipes = [];
  let escaped = false;
  for (let index = 0; index < lineText.length; index += 1) {
    const character = lineText[index];
    if (character === '|' && !escaped) pipes.push(index);
    if (character === '\\') escaped = !escaped;
    else escaped = false;
  }
  if (pipes.length === 0) return null;

  const firstContent = lineText.search(/\S/);
  let lastContent = lineText.length - 1;
  while (lastContent >= 0 && /\s/.test(lineText[lastContent])) lastContent -= 1;
  const leadingPipe = firstContent >= 0 && pipes[0] === firstContent;
  const trailingPipe = lastContent >= 0 && pipes[pipes.length - 1] === lastContent;
  const innerPipes = pipes.slice(leadingPipe ? 1 : 0, trailingPipe ? -1 : undefined);

  const cells = [];
  let from = leadingPipe ? pipes[0] + 1 : 0;
  for (const pipe of innerPipes) {
    cells.push({ from, to: pipe });
    from = pipe + 1;
  }
  const end = trailingPipe ? pipes[pipes.length - 1] : lineText.length;
  if (from <= end) cells.push({ from, to: end });
  return { cells, leadingPipe, trailingPipe };
}

function cellAtPosition(line, position, cells) {
  const offset = position - line.from;
  const index = cells.findIndex((cell, cellIndex) =>
    offset >= cell.from &&
    (offset < cell.to || (cellIndex === cells.length - 1 && offset <= cell.to)),
  );
  if (index >= 0) return index;
  if (cells.length > 0 && offset <= cells[0].from) return 0;
  return -1;
}

function cellCursor(lineStart, cell) {
  let position = cell.from;
  while (position < cell.to && /\s/.test(lineStart[position])) position += 1;
  return position;
}

function findTableContext(state, position) {
  const line = state.doc.lineAt(position);
  // Parse through the current line and enough following source to let GFM
  // establish the header/delimiter relationship before exposing a Table node.
  const parseThroughLine = Math.min(state.doc.lines, line.number + 2);
  const parseTo = Math.min(
    state.doc.length,
    state.doc.line(parseThroughLine).to + 1,
  );
  const tree = ensureSyntaxTree(state, parseTo, 250);
  if (!tree) return null;

  for (const bias of [-1, 1]) {
    const table = ancestor(tree.resolveInner(position, bias), 'Table');
    if (!table) continue;
    const directChildren = children(table);
    const delimiter = directChildren.find(child => child.name === 'TableDelimiter');
    const rows = directChildren.filter(child => ROW_NAMES.has(child.name));
    // Lezer row nodes may begin at the first cell (after a leading pipe),
    // not at the physical line start. Match source-line overlap, not equality
    // with line.from, so body rows and empty first cells remain addressable.
    const row = rows.find(candidate =>
      candidate.from <= line.to && candidate.to >= line.from,
    );
    if (!delimiter || !row) continue;
    const delimiterLine = state.doc.lineAt(delimiter.from);
    const delimiterCells = splitTableCells(delimiterLine.text);
    const rowCells = splitTableCells(line.text);
    if (!delimiterCells || !rowCells || delimiterCells.cells.length < 1) continue;
    return {
      table,
      row,
      rows,
      rowIndex: rows.indexOf(row),
      line,
      delimiterLine,
      columns: delimiterCells.cells.length,
      cells: rowCells.cells,
    };
  }
  return null;
}

function isBlocked(view) {
  return view.state.facet(EditorState.readOnly) || view.composing === true;
}

function moveCell(view, direction) {
  if (!view?.state || isBlocked(view)) return false;
  const selection = view.state.selection.main;
  if (!selection.empty) return false;

  const context = findTableContext(view.state, selection.head);
  if (!context) return false;
  if (context.cells.length !== context.columns) return true;

  let targetRowIndex = context.rowIndex;
  let targetColumn = cellAtPosition(context.line, selection.head, context.cells);
  if (targetColumn < 0) return true;

  targetColumn += direction;
  if (targetColumn < 0 || targetColumn >= context.columns) {
    targetRowIndex += direction;
    if (targetRowIndex < 0 || targetRowIndex >= context.rows.length) {
      // Consume Tab at table edges rather than falling through to indentation.
      return true;
    }
    targetColumn = direction > 0 ? 0 : context.columns - 1;
  }

  const targetNode = context.rows[targetRowIndex];
  const targetLine = view.state.doc.lineAt(targetNode.from);
  const targetCells = splitTableCells(targetLine.text);
  if (!targetCells || targetCells.cells.length !== context.columns) return true;
  const target = targetLine.from + cellCursor(targetLine.text, targetCells.cells[targetColumn]);
  view.dispatch({
    selection: { anchor: target, head: target },
    scrollIntoView: true,
    userEvent: 'select',
  });
  return true;
}

/** Move to the next source cell without changing document text. */
export function tableNextCellCommand(view) {
  return moveCell(view, 1);
}

/** Move to the previous source cell without changing document text. */
export function tablePreviousCellCommand(view) {
  return moveCell(view, -1);
}

/**
 * Insert one empty body row after the active row (or after the delimiter when
 * invoked from the header). The complete edit and cursor move are one
 * CodeMirror transaction, preserving source and history semantics.
 */
export function tableInsertRowCommand(view) {
  if (!view?.state || isBlocked(view)) return false;
  const selection = view.state.selection.main;
  if (!selection.empty) return false;

  const context = findTableContext(view.state, selection.head);
  if (!context) return false;
  if (context.cells.length !== context.columns) return true;

  const currentColumn = cellAtPosition(context.line, selection.head, context.cells);
  if (currentColumn < 0) return true;

  const insertionLine = context.row.name === 'TableHeader'
    ? context.delimiterLine
    : context.line;
  const delimiterText = context.delimiterLine.text;
  const prefix = delimiterText.match(/^\s*/)?.[0] ?? '';
  const delimiterBody = delimiterText.slice(prefix.length).trimEnd();
  const leadingPipe = delimiterBody.startsWith('|');
  const trailingPipe = delimiterBody.endsWith('|');
  const emptyCells = Array.from({ length: context.columns }, () => ' ').join('|');
  const newRow = prefix +
    (leadingPipe ? '|' : '') +
    emptyCells +
    (trailingPipe ? '|' : '');
  const insertion = insertionLine.to;
  const newRowStart = insertion + 1;
  const newCells = splitTableCells(newRow);
  if (!newCells || newCells.cells.length !== context.columns) return true;

  const target = newRowStart + cellCursor(newRow, newCells.cells[currentColumn]);
  view.dispatch({
    changes: { from: insertion, insert: '\n' + newRow },
    selection: { anchor: target, head: target },
    scrollIntoView: true,
    userEvent: 'input',
  });
  view.focus?.();
  return true;
}

export const TABLE_KEYMAP = Object.freeze([
  { key: 'Tab', run: tableNextCellCommand },
  { key: 'Shift-Tab', run: tablePreviousCellCommand },
  { key: 'Enter', run: tableInsertRowCommand },
]);
