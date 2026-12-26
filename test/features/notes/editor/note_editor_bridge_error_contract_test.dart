import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/editor/bridge/note_editor_bridge_error_contract.dart';
import 'package:observant/features/notes/editor/bridge/note_editor_protocol.dart';

void main() {
  final fixture = jsonDecode(
    File('tool/codemirror6_spike/protocol/v2/errors.json').readAsStringSync(),
  ) as Map<String, dynamic>;
  final entries = fixture['errors'] as List<dynamic>;

  group('NoteEditorBridgeErrorContract', () {
    test('Dart policy matches all shared catalog entries', () {
      expect(fixture['schemaVersion'], 1);
      for (final raw in entries) {
        final entry = raw as Map<String, dynamic>;
        final decision = NoteEditorBridgeErrorContract.resolve(entry['code']);
        expect(NoteEditorBridgeErrorContract.isKnownCode(entry['code']), isTrue);
        expect(decision.canonicalCode, entry['canonicalCode']);
        expect(decision.category.name, entry['category']);
        expect(decision.action.name, entry['action']);
      }
    });

    test('unknown errors fail closed without reflecting untrusted input', () {
      final decision = NoteEditorBridgeErrorContract.resolve('raw user text');
      expect(decision.canonicalCode, 'protocol_mismatch');
      expect(decision.category, NoteEditorBridgeErrorCategory.protocolMismatch);
      expect(decision.action, NoteEditorBridgeErrorAction.recreatePage);
      expect(NoteEditorBridgeErrorContract.isKnownCode('raw user text'), isFalse);
    });

    test('Protocol v2 validation errors expose a typed recovery decision', () {
      expect(
        () => NoteEditorProtocol.decode(
          '{"protocolVersion":1}',
          direction: NoteEditorProtocolDirection.editorToHost,
        ),
        throwsA(
          isA<NoteEditorProtocolException>()
              .having((error) => error.code, 'code', 'invalid_envelope_shape')
              .having((error) => error.decision.category, 'category', NoteEditorBridgeErrorCategory.protocolMismatch)
              .having((error) => error.decision.action, 'action', NoteEditorBridgeErrorAction.recreatePage),
        ),
      );
    });
  });
}
