import { ensureSyntaxTree } from '@codemirror/language';
import { EditorState } from '@codemirror/state';

const ROW_NAMES = new Set(['TableHeader', 'TableRow']);

function children(node) {
  const result = [];
  for (let child = node?.firstChild; child; child = child.nextSibling) result.push(child);
  return result;
}

function ancestor(node, name) {
  for (let current = node; current; current = current.parent) {
    if (current.name === name) return current;
  }
  return null;
}

function splitCells(text) {
  const pipes = [];
  let escaped = false;
  for (let index = 0; index < text.length; index += 1) {
    const character = text[index];
    if (character === '|' && !escaped) pipes.push(index);
    if (character === '\\') escaped = !escaped;
    else escaped = false;
  }
  if (!pipes.length) return null;
  const first = text.search(/\\S/);
  let last = text.length - 1;
  while (last >= 0 && /\\s/.test(text[last])) last -= 1;
  const leadingPipe = first >= 0 && pipes[0] === first;
  const trailingPipe = last >= 0 && pipes[pipes.length - 1] === last;
  const inner = pipes.slice(leadingPipe ? 1 : 0, trailingPipe ? -1 : undefined);
  const cells = [];
  let from = leadingPipe ? pipes[0] + 1 : 0;
  for (const pipe of inner) {
    cells.push({ from, to: pipe });
    from = pipe + 1;
  }
  const end = trailingPipe ? pipes[pipes.length - 1] : text.length;
  if (from <= end) cells.push({ from, to: end });
  return { cells, leadingPipe, trailingPipe };
}

function cellText(lineText, cell) {
  return lineText.slice(cell.from, cell.to);
}

function renderCells(lineText, split, cells) {
  const body = cells.join('|');
  return (split.leadingPipe ? '|' : '') + body + (split.trailingPipe ? '|' : '');
}

function activeColumn(line, position, cells) {
  const offset = position - line.from;
  const index = cells.findIndex((cell, i) =>
    offset >= cell.from && (offset < cell.to || (i === cells.length - 1 && offset <= cell.to)),
  );
  if (index >= 0) return index;
  return offset <= (cells[0]?.from ?? 0) ? 0 : -1;
}

function blocked(view) {
  return view.state.facet(EditorState.readOnly) || view.composing === true;
}

/**
 * Structural commands require a fully parsed GFM table and a rectangular
 * source representation. If Lezer is incomplete or any row is irregular,
 * return false without dispatching a transaction: raw Markdown stays intact.
 */
function tableContext(view) {
  if (!view?.state || blocked(view) || !view.state.selection.main.empty) return null;
  const state = view.state;
  const position = state.selection.main.head;
  const line = state.doc.lineAt(position);
  const tree = ensureSyntaxTree(state, state.doc.length, 500);
  if (!tree || tree.length !== state.doc.length) return null;

  let table = null;
  for (const bias of [-1, 1]) {
    table = ancestor(tree.resolveInner(position, bias), 'Table');
    if (table) break;
  }
  if (!table) return null;

  const nodes = children(table);
  const delimiter = nodes.find(node => node.name === 'TableDelimiter');
  const rowNodes = nodes.filter(node => ROW_NAMES.has(node.name));
  if (!delimiter || rowNodes.length < 1 || rowNodes[0].name !== 'TableHeader') return null;

  const delimiterLine = state.doc.lineAt(delimiter.from);
  const delimiterSplit = splitCells(delimiterLine.text);
  if (!delimiterSplit || !delimiterSplit.cells.length) return null;
  const columns = delimiterSplit.cells.length;
  const delimiterCells = delimiterSplit.cells.map(cell => cellText(delimiterLine.text, cell));
  if (delimiterCells.some(cell => !/^\\s*:?-{3,}:?\\s*$/.test(cell))) return null;

  const rows = rowNodes.map(node => {
    const rowLine = state.doc.lineAt(node.from);
    const split = splitCells(rowLine.text);
    if (!split || split.cells.length !== columns) return null;
    return { node, line: rowLine, split, cells: split.cells.map(cell => cellText(rowLine.text, cell)) };
  });
  if (rows.some(row => row === null)) return null;
  const header = rows[0];
  if (delimiterLine.number !== header.line.number + 1) return null;
  const current = rows.find(row => row.line.number === line.number);
  if (!current) return null;
  const column = activeColumn(current.line, position, current.split.cells);
  if (column < 0 || column >= columns) return null;

  return { state, rows, delimiterLine, delimiterSplit, delimiterCells, columns, current, column };
}

function isEmpty(value) {
  return value.trim().length === 0;
}

function mergeCell(left, right, separator) {
  if (isEmpty(left)) return right;
  if (isEmpty(right)) return left;
  return left + separator + right;
}

function dispatchLineChanges(view, changes, userEvent) {
  if (!changes.length) return false;
  view.dispatch({ changes, userEvent });
  return true;
}

/** Insert an empty column immediately after the active source cell. */
export function tableInsertColumnCommand(view) {
  const context = tableContext(view);
  if (!context) return false;
  const insertAt = context.column + 1;
  const changes = [];
  for (const row of context.rows) {
    const values = [...row.cells];
    values.splice(insertAt, 0, ' ');
    changes.push({
      from: row.line.from,
      to: row.line.to,
      insert: renderCells(row.line.text, row.split, values),
    });
  }
  const delimiterValues = [...context.delimiterCells];
  delimiterValues.splice(insertAt, 0, ' --- ');
  changes.push({
    from: context.delimiterLine.from,
    to: context.delimiterLine.to,
    insert: renderCells(context.delimiterLine.text, context.delimiterSplit, delimiterValues),
  });
  changes.sort((a, b) => a.from - b.from);
  return dispatchLineChanges(view, changes, 'input');
}

/**
 * Delete the active column while preserving its data. Each removed cell is
 * merged into the adjacent surviving cell; existing alignment markers in
 * all remaining columns are retained verbatim.
 */
export function tableDeleteColumnCommand(view) {
  const context = tableContext(view);
  if (!context || context.columns <= 1) return false;
  const removed = context.column;
  const neighbor = removed > 0 ? removed - 1 : 1;
  const changes = [];

  for (const row of context.rows) {
    const values = [...row.cells];
    values[neighbor] = removed > 0
      ? mergeCell(values[neighbor], values[removed], ' <br> ')
      : mergeCell(values[removed], values[neighbor], ' <br> ');
    values.splice(removed, 1);
    changes.push({
      from: row.line.from,
      to: row.line.to,
      insert: renderCells(row.line.text, row.split, values),
    });
  }

  const delimiterValues = [...context.delimiterCells];
  delimiterValues.splice(removed, 1);
  changes.push({
    from: context.delimiterLine.from,
    to: context.delimiterLine.to,
    insert: renderCells(context.delimiterLine.text, context.delimiterSplit, delimiterValues),
  });
  changes.sort((a, b) => a.from - b.from);
  return dispatchLineChanges(view, changes, 'delete');
}

/**
 * Delete a body row by merging each cell into the next body row (or previous
 * body row for the last row). A lone body row is intentionally not deletable:
 * refusing is safer than moving data into the header or discarding it.
 */
export function tableDeleteRowCommand(view) {
  const context = tableContext(view);
  if (!context) return false;
  const index = context.rows.indexOf(context.current);
  const bodyRows = context.rows.length - 1;
  if (index <= 0 || bodyRows < 2) return false;

  const targetIndex = index < context.rows.length - 1 ? index + 1 : index - 1;
  const target = context.rows[targetIndex];
  const removed = context.current;
  const merged = target.cells.map((value, column) =>
    targetIndex > index
      ? mergeCell(value, removed.cells[column], ' <br> ')
      : mergeCell(removed.cells[column], value, ' <br> '),
  );
  const replacement = renderCells(target.line.text, target.split, merged);
  const from = Math.min(removed.line.from, target.line.from);
  const to = Math.max(removed.line.to, target.line.to);
  const insert = targetIndex > index
    ? replacement
    : replacement;
  return dispatchLineChanges(view, [{ from, to, insert }], 'delete');
}
