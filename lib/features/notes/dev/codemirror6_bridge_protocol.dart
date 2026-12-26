import 'dart:convert';

/// A source edit expressed in UTF-16 code-unit offsets in the pre-change doc.
class CodeMirrorSourceChange {
  const CodeMirrorSourceChange({
    required this.from,
    required this.to,
    required this.insert,
  });

  final int from;
  final int to;
  final String insert;

  factory CodeMirrorSourceChange.fromJson(Map<String, dynamic> json) {
    final from = json['from'];
    final to = json['to'];
    final insert = json['insert'];
    if (from is! int || to is! int || insert is! String) {
      throw const FormatException('invalid_change');
    }
    return CodeMirrorSourceChange(from: from, to: to, insert: insert);
  }
}

/// One ordered CodeMirror document transaction batch.
class CodeMirrorChangeBatch {
  const CodeMirrorChangeBatch({
    required this.editorId,
    required this.sequence,
    required this.baseRevision,
    required this.changes,
  });

  final String editorId;
  final int sequence;
  final int baseRevision;
  final List<CodeMirrorSourceChange> changes;

  factory CodeMirrorChangeBatch.decode(String message) {
    final decoded = jsonDecode(message);
    if (decoded is! Map<String, dynamic> ||
        decoded['type'] != 'change' ||
        decoded['protocolVersion'] != 1 ||
        decoded['editorId'] is! String ||
        decoded['sequence'] is! int ||
        decoded['baseRevision'] is! int ||
        decoded['changes'] is! List) {
      throw const FormatException('invalid_change_batch');
    }

    return CodeMirrorChangeBatch(
      editorId: decoded['editorId'] as String,
      sequence: decoded['sequence'] as int,
      baseRevision: decoded['baseRevision'] as int,
      changes: (decoded['changes'] as List)
          .map((item) {
            if (item is! Map<String, dynamic>) {
              throw const FormatException('invalid_change');
            }
            return CodeMirrorSourceChange.fromJson(item);
          })
          .toList(growable: false),
    );
  }

  /// Applies pre-transaction offsets from right to left so earlier offsets
  /// remain valid while the source string is modified.
  String applyTo(String source) {
    final ordered = [...changes]..sort((a, b) => b.from.compareTo(a.from));

    var previousFrom = source.length + 1;
    var result = source;
    for (final change in ordered) {
      if (change.from < 0 ||
          change.to < change.from ||
          change.to > source.length ||
          change.to > previousFrom) {
        throw const FormatException('change_range_invalid_or_overlapping');
      }
      result = result.replaceRange(change.from, change.to, change.insert);
      previousFrom = change.from;
    }
    return result;
  }
}

/// Read-only selection/focus state reported by the isolated device-test editor.
class CodeMirrorSelectionSnapshot {
  const CodeMirrorSelectionSnapshot({
    required this.editorId,
    required this.anchor,
    required this.head,
    required this.hasFocus,
  });

  final String editorId;
  final int anchor;
  final int head;
  final bool hasFocus;

  int get selectedLength => (head - anchor).abs();

  factory CodeMirrorSelectionSnapshot.decode(String message) {
    final decoded = jsonDecode(message);
    if (decoded is! Map<String, dynamic> ||
        decoded['type'] != 'selection' ||
        decoded['protocolVersion'] != 1 ||
        decoded['editorId'] is! String ||
        decoded['anchor'] is! int ||
        decoded['head'] is! int ||
        decoded['hasFocus'] is! bool ||
        (decoded['anchor'] as int) < 0 ||
        (decoded['head'] as int) < 0) {
      throw const FormatException('invalid_selection_snapshot');
    }

    return CodeMirrorSelectionSnapshot(
      editorId: decoded['editorId'] as String,
      anchor: decoded['anchor'] as int,
      head: decoded['head'] as int,
      hasFocus: decoded['hasFocus'] as bool,
    );
  }
}
