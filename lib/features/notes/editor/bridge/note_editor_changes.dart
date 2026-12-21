import 'dart:convert';

import 'package:crypto/crypto.dart';

/// One CodeMirror change whose offsets are UTF-16 code units in the same
/// immutable base document. [to] is exclusive.
class NoteEditorChange {
  const NoteEditorChange({
    required this.from,
    required this.to,
    required this.insert,
  });

  final int from;
  final int to;
  final String insert;
}

/// The completely applied result and synchronization metadata for one batch.
class NoteEditorChangeApplication {
  const NoteEditorChangeApplication({
    required this.document,
    required this.utf16Length,
    required this.utf8ByteLength,
    required this.sha256,
  });

  final String document;
  final int utf16Length;
  final int utf8ByteLength;

  /// Lowercase SHA-256 of the resulting document's exact UTF-8 bytes.
  final String sha256;
}

/// A fail-closed ChangeSet validation or application error.
class NoteEditorChangeException implements Exception {
  const NoteEditorChangeException(this.code);

  final String code;

  @override
  String toString() => 'NoteEditorChangeException($code)';
}

/// Applies a ChangeSet atomically against one immutable base document.
///
/// Every range in a batch uses UTF-16 code-unit offsets into [baseDocument].
/// Ranges must be sorted, disjoint, and unambiguous. The implementation
/// reconstructs the result from the original source rather than mutating it
/// incrementally, so an earlier replacement can never shift a later range.
///
/// The source and inserted text are never Unicode-normalized. Combining marks,
/// Arabic tashkeel, newlines, and all other valid scalar sequences are copied
/// byte-for-byte at the UTF-8 boundary.
class NoteEditorChangeSet {
  NoteEditorChangeSet._();

  static const maxChangesPerBatch = 256;
  static const defaultMaxDocumentBytes = 2 * 1024 * 1024;
  static const maxSafeJavaScriptInteger = 9007199254740991;


  /// Validates and fingerprints an immutable document without applying edits.
  ///
  /// The checksum covers the exact UTF-8 bytes. Unicode normalization is never
  /// performed, so composed and decomposed strings retain distinct hashes.
  static NoteEditorChangeApplication inspectDocument({
    required String document,
    int maxDocumentBytes = defaultMaxDocumentBytes,
  }) {
    if (maxDocumentBytes < 0) {
      throw ArgumentError.value(maxDocumentBytes, 'maxDocumentBytes');
    }
    if (!_isWellFormedUtf16(document)) _fail('malformed_utf16');
    final bytes = utf8.encode(document);
    if (bytes.length > maxDocumentBytes) _fail('document_too_large');
    if (document.length > maxSafeJavaScriptInteger) {
      _fail('document_length_out_of_range');
    }
    return NoteEditorChangeApplication(
      document: document,
      utf16Length: document.length,
      utf8ByteLength: bytes.length,
      sha256: sha256.convert(bytes).toString(),
    );
  }

  static NoteEditorChangeApplication apply({
    required String baseDocument,
    required List<NoteEditorChange> changes,
    int maxDocumentBytes = defaultMaxDocumentBytes,
  }) {
    if (maxDocumentBytes < 0) {
      throw ArgumentError.value(maxDocumentBytes, 'maxDocumentBytes');
    }

    if (!_isWellFormedUtf16(baseDocument)) {
      _fail('malformed_utf16');
    }
    final baseByteLength = utf8.encode(baseDocument).length;
    if (baseByteLength > maxDocumentBytes) {
      _fail('document_too_large');
    }
    if (changes.isEmpty) _fail('empty_changes');
    if (changes.length > maxChangesPerBatch) _fail('too_many_changes');

    var previousFrom = -1;
    var previousTo = -1;
    var resultUtf16Length = baseDocument.length;
    var deletedByteLength = 0;
    var insertedByteLength = 0;

    for (var index = 0; index < changes.length; index += 1) {
      final change = changes[index];
      final from = change.from;
      final to = change.to;

      if (from < 0 ||
          to < 0 ||
          from > maxSafeJavaScriptInteger ||
          to > maxSafeJavaScriptInteger ||
          to < from) {
        _fail('invalid_change_range');
      }
      if (to > baseDocument.length) _fail('change_out_of_bounds');

      if (index > 0) {
        if (from < previousFrom) _fail('changes_not_sorted');
        if (from == previousFrom) {
          _fail('ambiguous_same_position_changes');
        }
        if (from < previousTo) _fail('overlapping_changes');
      }
      if (from == to && change.insert.isEmpty) _fail('empty_change');

      if (_splitsSurrogatePair(baseDocument, from) ||
          _splitsSurrogatePair(baseDocument, to)) {
        _fail('split_surrogate_pair');
      }
      if (!_isWellFormedUtf16(change.insert)) _fail('malformed_utf16');

      final removedBytes = utf8.encode(baseDocument.substring(from, to)).length;
      final insertedBytes = utf8.encode(change.insert).length;
      deletedByteLength += removedBytes;
      insertedByteLength += insertedBytes;
      resultUtf16Length += change.insert.length - (to - from);

      previousFrom = from;
      previousTo = to;
    }

    final resultByteLength =
        baseByteLength - deletedByteLength + insertedByteLength;
    if (resultByteLength < 0 || resultByteLength > maxDocumentBytes) {
      _fail('result_too_large');
    }
    if (resultUtf16Length < 0 || resultUtf16Length > maxSafeJavaScriptInteger) {
      _fail('result_length_out_of_range');
    }

    // All ranges refer to the unmodified base. Forward reconstruction is
    // equivalent to descending in-place application without offset shifting.
    final output = StringBuffer();
    var cursor = 0;
    for (final change in changes) {
      output.write(baseDocument.substring(cursor, change.from));
      output.write(change.insert);
      cursor = change.to;
    }
    output.write(baseDocument.substring(cursor));
    final resultDocument = output.toString();

    final actualUtf8ByteLength = utf8.encode(resultDocument).length;
    if (resultDocument.length != resultUtf16Length ||
        actualUtf8ByteLength != resultByteLength) {
      _fail('result_length_mismatch');
    }

    return NoteEditorChangeApplication(
      document: resultDocument,
      utf16Length: resultDocument.length,
      utf8ByteLength: actualUtf8ByteLength,
      sha256: sha256.convert(utf8.encode(resultDocument)).toString(),
    );
  }

  static bool _isWellFormedUtf16(String value) {
    var index = 0;
    while (index < value.length) {
      final unit = value.codeUnitAt(index);
      if (_isHighSurrogate(unit)) {
        if (index + 1 >= value.length ||
            !_isLowSurrogate(value.codeUnitAt(index + 1))) {
          return false;
        }
        index += 2;
        continue;
      }
      if (_isLowSurrogate(unit)) return false;
      index += 1;
    }
    return true;
  }

  static bool _splitsSurrogatePair(String value, int offset) =>
      offset > 0 &&
      offset < value.length &&
      _isHighSurrogate(value.codeUnitAt(offset - 1)) &&
      _isLowSurrogate(value.codeUnitAt(offset));

  static bool _isHighSurrogate(int unit) => unit >= 0xd800 && unit <= 0xdbff;

  static bool _isLowSurrogate(int unit) => unit >= 0xdc00 && unit <= 0xdfff;

  static Never _fail(String code) => throw NoteEditorChangeException(code);
}
