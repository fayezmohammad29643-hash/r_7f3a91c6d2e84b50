import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/editor/host/fake_note_editor_host.dart';
import 'package:observant/features/notes/editor/host/note_editor_host.dart';
import 'package:observant/features/notes/editor/host/note_editor_host_security.dart';
import 'package:observant/features/notes/editor/host/note_editor_host_view.dart';

void main() {
  group('FakeNoteEditorHost', () {
    late FakeNoteEditorHost host;
    setUp(() => host = FakeNoteEditorHost());
    tearDown(() => host.dispose());
    test('opens a document and returns an exact snapshot', () async {
      await host.initialize();
      await host.openDocument(
        documentId: 'note-1',
        sessionId: 'session-1',
        markdown: '# مرحباً\n\nHello 🙂',
      );
      final s = await host.requestSnapshot();
      expect(s.documentId, 'note-1');
      expect(s.sessionId, 'session-1');
      expect(s.revision, 0);
      expect(s.document, '# مرحباً\n\nHello 🙂');
    });
    test('emits document changes and increments revision', () async {
      await host.initialize();
      await host.openDocument(
        documentId: 'note-1',
        sessionId: 'session-1',
        markdown: 'before',
      );
      final events = <NoteEditorHostEvent>[];
      final sub = host.events.listen(events.add);
      host.emitDocumentChange('after');
      expect(events.single.type, NoteEditorHostEventType.documentChanged);
      expect(events.single.revision, 1);
      expect(events.single.payload?['document'], 'after');
      await sub.cancel();
    });
    test('rejects commands before ready and after close', () async {
      await host.initialize();
      expect(
        host.executeCommand(NoteEditorCommand.focus),
        throwsA(isA<StateError>()),
      );
      await host.openDocument(
        documentId: 'note-1',
        sessionId: 'session-1',
        markdown: 'source',
      );
      await host.closeDocument();
      expect(
        host.executeCommand(NoteEditorCommand.focus),
        throwsA(isA<StateError>()),
      );
    });
    testWidgets('renders through host abstraction without a PlatformView', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: NoteEditorHostView(host: host)),
        ),
      );
      await tester.pump();
      expect(find.text('Fake editor idle'), findsOneWidget);
      expect(find.byType(NoteEditorHostView), findsOneWidget);
    });
  });
  group('NoteEditorHostSecurity', () {
    test('allows only local asset origins', () {
      expect(
        NoteEditorHostSecurity.allowsNavigation(
          'https://flutter-asset/assets/editor.html',
        ),
        isTrue,
      );
      expect(
        NoteEditorHostSecurity.allowsNavigation(
          'file:///app/assets/editor.html',
        ),
        isTrue,
      );
      expect(
        NoteEditorHostSecurity.allowsNavigation('https://example.com'),
        isFalse,
      );
      expect(
        NoteEditorHostSecurity.allowsNavigation('javascript:alert(1)'),
        isFalse,
      );
      expect(
        NoteEditorHostSecurity.allowsNavigation('data:text/html,hello'),
        isFalse,
      );
    });
    test('enforces message allowlist and payload bounds', () {
      expect(NoteEditorHostSecurity.isAllowedMessageType('ready'), isTrue);
      expect(NoteEditorHostSecurity.isAllowedMessageType('change'), isTrue);
      expect(
        NoteEditorHostSecurity.isAllowedMessageType('nativeCall'),
        isFalse,
      );
      expect(NoteEditorHostSecurity.maxBridgeMessageBytes, 1024 * 1024);
      expect(NoteEditorHostSecurity.maxDocumentBytes, 2 * 1024 * 1024);
    });
  });
}
