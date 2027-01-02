export function createSelectionMessage({
  anchor,
  head,
  hasFocus,
  revision,
  selectionSequence,
}) {
  if (!Number.isSafeInteger(anchor) || anchor < 0 ||
      !Number.isSafeInteger(head) || head < 0 ||
      typeof hasFocus !== 'boolean' ||
      !Number.isSafeInteger(revision) || revision < 0 ||
      !Number.isSafeInteger(selectionSequence) || selectionSequence < 1) {
    throw new TypeError('selection_message_invalid');
  }

  return {
    type: 'selection',
    revision,
    selectionSequence,
    anchor,
    head,
    hasFocus,
  };
}
