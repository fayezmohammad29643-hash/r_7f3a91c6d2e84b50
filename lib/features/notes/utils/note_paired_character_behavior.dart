/// Context-aware paired-character behavior shared by the note editor and
/// editable table cells.
///
/// This intentionally reacts only to a single-character insertion or the
/// deletion of one opener from an empty pair. Multi-character changes (IME
/// composition, paste, dictation, replacement) are left untouched so the
/// editor does not rewrite text the user did not type one character at a time.
class NotePairedCharacterBehavior {
  NotePairedCharacterBehavior._();

  static const Map<String, String> _openingToClosing = <String, String>{
    '(': ')',
    '[': ']',
    '{': '}',
    '"': '"',
    "'": "'",
    '«': '»',
    '“': '”',
    '‘': '’',
  };

  static const Set<String> _closingCharacters = <String>{
    ')',
    ']',
    '}',
    '"',
    "'",
    '»',
    '”',
    '’',
  };

  /// Finds the one contiguous edit between two document snapshots.
  ///
  /// A single replacement is represented by common prefix/suffix and the
  /// changed middle. This is enough to distinguish a typed opener from a
  /// selection replacement without depending on keyboard hardware events.
  static NoteTextEditDiff diff(String previousText, String currentText) {
    var prefix = 0;
    final maxPrefix = previousText.length < currentText.length
        ? previousText.length
        : currentText.length;
    while (prefix < maxPrefix &&
        previousText.codeUnitAt(prefix) == currentText.codeUnitAt(prefix)) {
      prefix++;
    }

    var suffix = 0;
    final previousRemaining = previousText.length - prefix;
    final currentRemaining = currentText.length - prefix;
    final maxSuffix = previousRemaining < currentRemaining
        ? previousRemaining
        : currentRemaining;
    while (suffix < maxSuffix &&
        previousText.codeUnitAt(previousText.length - suffix - 1) ==
            currentText.codeUnitAt(currentText.length - suffix - 1)) {
      suffix++;
    }

    return NoteTextEditDiff(
      start: prefix,
      deletedText: previousText.substring(prefix, previousText.length - suffix),
      insertedText: currentText.substring(prefix, currentText.length - suffix),
    );
  }

  /// Detects an auto-pair, selection-wrap, or skip-over operation.
  ///
  /// [caretOffset] is the collapsed caret after the character was inserted.
  /// Code blocks and inline-code runs opt out. A closing character is skipped
  /// only when the same closing character is already directly under the caret.
  static NotePairedCharacterEdit? detect({
    required String previousText,
    required String currentText,
    required int caretOffset,
    required bool isCodeContext,
  }) {
    if (isCodeContext || caretOffset < 0 || caretOffset > currentText.length) {
      return null;
    }

    var change = diff(previousText, currentText);

    // Backspace between an empty pair removes the matching closer as well.
    // The first deletion has already removed the opener, so remove only the
    // immediately following closer and keep the caret at the same position.
    if (change.insertedText.isEmpty &&
        change.deletedText.length == 1 &&
        caretOffset == change.start) {
      final matchingCloser = _openingToClosing[change.deletedText];
      if (matchingCloser != null &&
          change.start < currentText.length &&
          currentText.substring(change.start, change.start + 1) ==
              matchingCloser) {
        return NotePairedCharacterEdit(
          kind: NotePairedCharacterEditKind.deleteMatchingPair,
          editOffset: change.start,
          insertedText: '',
          selectionOffset: change.start,
        );
      }
    }

    // The common-prefix diff is ambiguous when a repeated character is typed
    // immediately before the same character (for example, typing ')' before
    // an auto-inserted ')'). Use the collapsed caret to disambiguate a pure
    // one-character insertion.
    if (currentText.length == previousText.length + 1) {
      final candidateStart = caretOffset - 1;
      if (candidateStart >= 0 && candidateStart < currentText.length) {
        final reconstructed = currentText.replaceRange(
          candidateStart,
          candidateStart + 1,
          '',
        );
        if (reconstructed == previousText) {
          change = NoteTextEditDiff(
            start: candidateStart,
            deletedText: '',
            insertedText: currentText.substring(candidateStart, candidateStart + 1),
          );
        }
      }
    }

    if (caretOffset < 1) return null;
    final inserted = change.insertedText;
    if (inserted.length != 1 || inserted.runes.length != 1) return null;
    if (change.start + 1 != caretOffset) return null;

    // Embeds are represented by an object-replacement character in plain text.
    // Do not wrap a selection that contains an embed placeholder.
    if (change.deletedText.contains('\uFFFC')) return null;

    final character = inserted;
    final closing = _openingToClosing[character];
    final hasSelection = change.deletedText.isNotEmpty;

    if (hasSelection && closing != null) {
      return NotePairedCharacterEdit(
        kind: NotePairedCharacterEditKind.wrapSelection,
        editOffset: caretOffset,
        insertedText: '${change.deletedText}$closing',
        selectionOffset: caretOffset + change.deletedText.length,
      );
    }

    // Typing the closing half of an existing pair moves over it instead of
    // inserting a duplicate. This also applies to straight and curly quotes.
    if (!hasSelection &&
        _closingCharacters.contains(character) &&
        caretOffset < currentText.length &&
        currentText.substring(caretOffset, caretOffset + 1) == character) {
      return NotePairedCharacterEdit(
        kind: NotePairedCharacterEditKind.skipExistingClosing,
        editOffset: change.start,
        insertedText: '',
        selectionOffset: change.start + 1,
      );
    }

    if (closing == null) return null;

    // A straight apostrophe typed after a word is normally punctuation (e.g.
    // don't), not the beginning of a quoted phrase. Leave it literal.
    if (character == "'" &&
        !hasSelection &&
        change.start > 0 &&
        _isWordCharacter(previousText.codeUnitAt(change.start - 1))) {
      return null;
    }

    return NotePairedCharacterEdit(
      kind: NotePairedCharacterEditKind.insertClosing,
      editOffset: caretOffset,
      insertedText: closing,
      selectionOffset: caretOffset,
    );
  }

  static bool _isWordCharacter(int codeUnit) {
    // Include Latin, Arabic, Arabic supplement, Persian/Urdu and digits. The
    // check is intentionally conservative: it only suppresses apostrophe
    // pairing when the preceding character is clearly part of a word.
    return (codeUnit >= 0x30 && codeUnit <= 0x39) ||
        (codeUnit >= 0x41 && codeUnit <= 0x5A) ||
        (codeUnit >= 0x61 && codeUnit <= 0x7A) ||
        (codeUnit >= 0x0600 && codeUnit <= 0x06FF) ||
        (codeUnit >= 0x0750 && codeUnit <= 0x077F) ||
        (codeUnit >= 0x08A0 && codeUnit <= 0x08FF) ||
        (codeUnit >= 0xFB50 && codeUnit <= 0xFDFF) ||
        (codeUnit >= 0xFE70 && codeUnit <= 0xFEFF);
  }
}

class NoteTextEditDiff {
  const NoteTextEditDiff({
    required this.start,
    required this.deletedText,
    required this.insertedText,
  });

  final int start;
  final String deletedText;
  final String insertedText;
}

enum NotePairedCharacterEditKind {
  insertClosing,
  wrapSelection,
  skipExistingClosing,
  deleteMatchingPair,
}

class NotePairedCharacterEdit {
  const NotePairedCharacterEdit({
    required this.kind,
    required this.editOffset,
    required this.insertedText,
    required this.selectionOffset,
  });

  final NotePairedCharacterEditKind kind;
  final int editOffset;
  final String insertedText;
  final int selectionOffset;
}
