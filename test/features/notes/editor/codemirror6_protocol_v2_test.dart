import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/editor/bridge/note_editor_protocol.dart';

void main() {
  final fixtureFile = File(
    'tool/codemirror6_spike/protocol/v2/fixtures.json',
  );
  final corpus = jsonDecode(fixtureFile.readAsStringSync())
      as Map<String, dynamic>;
  final fixtures = corpus['fixtures'] as List<dynamic>;

  group('NoteEditorProtocol v2 shared fixtures', () {
    test('uses the same version and conformance corpus as JavaScript', () {
      expect(corpus['protocolVersion'], NoteEditorProtocol.protocolVersion);
      expect(fixtures.length, greaterThanOrEqualTo(20));
    });

    for (final rawFixture in fixtures) {
      final fixture = rawFixture as Map<String, dynamic>;
      final id = fixture['id'] as String;
      final direction = fixture['direction'] == 'editorToHost'
          ? NoteEditorProtocolDirection.editorToHost
          : NoteEditorProtocolDirection.hostToEditor;
      final rawMessage = jsonEncode(fixture['message']);

      test(id, () {
        if (fixture['valid'] == true) {
          final message = NoteEditorProtocol.decode(
            rawMessage,
            direction: direction,
          );
          expect(message.messageType, isNotEmpty);
          expect(jsonDecode(message.encode()), fixture['message']);
        } else {
          expect(
            () => NoteEditorProtocol.decode(
              rawMessage,
              direction: direction,
            ),
            throwsFormatException,
          );
        }
      });
    }
  });
}
