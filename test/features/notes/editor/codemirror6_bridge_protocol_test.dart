import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/dev/codemirror6_bridge_protocol.dart';

void main() {
  group('CodeMirrorChangeBatch', () {
    test('applies a UTF-16 range around an emoji', () {
      const source = 'A🙂ب';
      final batch = CodeMirrorChangeBatch(
        editorId: 'test-editor',
        sequence: 1,
        baseRevision: 0,
        changes: const [
          CodeMirrorSourceChange(from: 1, to: 3, insert: 'X'),
        ],
      );

      expect(batch.applyTo(source), 'AXB');
    });

    test('applies multiple pre-transaction ranges from right to left', () {
      const source = 'abcdef';
      final batch = CodeMirrorChangeBatch(
        editorId: 'test-editor',
        sequence: 1,
        baseRevision: 0,
        changes: const [
          CodeMirrorSourceChange(from: 1, to: 2, insert: 'BC'),
          CodeMirrorSourceChange(from: 4, to: 5, insert: 'E'),
        ],
      );

      expect(batch.applyTo(source), 'aBCcdEf');
    });

    test('decodes the versioned bridge message', () {
      final batch = CodeMirrorChangeBatch.decode(jsonEncode({
        'protocolVersion': 1,
        'type': 'change',
        'editorId': 'editor-1',
        'sequence': 2,
        'baseRevision': 1,
        'changes': [
          {'from': 0, 'to': 1, 'insert': '#'},
        ],
      }));

      expect(batch.editorId, 'editor-1');
      expect(batch.sequence, 2);
      expect(batch.baseRevision, 1);
      expect(batch.applyTo('title'), '#itle');
    });

    test('rejects overlapping or out-of-range edits', () {
      final overlapping = CodeMirrorChangeBatch(
        editorId: 'test-editor',
        sequence: 1,
        baseRevision: 0,
        changes: const [
          CodeMirrorSourceChange(from: 1, to: 4, insert: 'x'),
          CodeMirrorSourceChange(from: 3, to: 5, insert: 'y'),
        ],
      );

      expect(
        () => overlapping.applyTo('abcdef'),
        throwsFormatException,
      );
    });

    test('rejects an invalid message shape', () {
      expect(
        () => CodeMirrorChangeBatch.decode('{"type":"change"}'),
        throwsFormatException,
      );
    });
  });
}
