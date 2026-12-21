import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/editor/host/fake_note_editor_host.dart';
import 'package:observant/features/notes/editor/host/note_editor_host.dart';
import 'package:observant/features/notes/editor/host/note_editor_host_security.dart';
import 'package:observant/features/notes/editor/host/note_editor_host_view.dart';

class _FailingNoteEditorHost extends FakeNoteEditorHost {
  @override
  Future<void> initialize() async {
    throw StateError('host_initialization_failed');
  }
}

void main() {
  group('FakeNoteEditorHost', () {
    late FakeNoteEditorHost host;

    setUp(() => host = FakeNoteEditorHost());
    tearDown(() => host.dispose());

    test(
      'does not report document ready before a document is opened',
      () async {
        final events = <NoteEditorHostEvent>[];
        final subscription = host.events.listen(events.add);

        await host.initialize();

        expect(host.isReady, isFalse);
        expect(
          events.where((event) => event.type == NoteEditorHostEventType.ready),
          isEmpty,
        );

        await host.openDocument(
          documentId: 'note-1',
          sessionId: 'session-1',
          markdown: '# مرحباً\n\nHello 🙂',
        );

        expect(host.isReady, isTrue);
        final readyEvents = events
            .where((event) => event.type == NoteEditorHostEventType.ready)
            .toList();
        expect(readyEvents, hasLength(1));
        expect(readyEvents.single.documentId, 'note-1');
        expect(readyEvents.single.sessionId, 'session-1');
        await subscription.cancel();
      },
    );

    test('opens a document and returns an exact snapshot', () async {
      await host.initialize();
      await host.openDocument(
        documentId: 'note-1',
        sessionId: 'session-1',
        markdown: '# مرحباً\n\nHello 🙂',
      );

      final snapshot = await host.requestSnapshot();

      expect(snapshot.documentId, 'note-1');
      expect(snapshot.sessionId, 'session-1');
      expect(snapshot.revision, 0);
      expect(snapshot.document, '# مرحباً\n\nHello 🙂');
    });

    test('emits document changes and increments revision', () async {
      await host.initialize();
      await host.openDocument(
        documentId: 'note-1',
        sessionId: 'session-1',
        markdown: 'before',
      );

      final events = <NoteEditorHostEvent>[];
      final subscription = host.events.listen(events.add);
      host.emitDocumentChange('after');

      expect(events.single.type, NoteEditorHostEventType.documentChanged);
      expect(events.single.revision, 1);
      expect(events.single.changes, hasLength(1));
      expect(events.single.changes!.single.insert, 'after');
      await subscription.cancel();
    });

    test(
      'replaceDocument updates the current document through a change event',
      () async {
        await host.initialize();
        await host.openDocument(
          documentId: 'note-1',
          sessionId: 'session-1',
          markdown: 'before',
        );

        final events = <NoteEditorHostEvent>[];
        final subscription = host.events.listen(events.add);
        await host.replaceDocument(
          markdown: 'after 🙂',
          selectionAnchor: 2,
          selectionHead: 5,
        );
        final snapshot = await host.requestSnapshot();

        final change = events.firstWhere(
          (event) => event.type == NoteEditorHostEventType.documentChanged,
        );
        expect(change.revision, 1);
        expect(change.changes, hasLength(1));
        expect(change.changes!.single.from, 0);
        expect(change.changes!.single.to, 6);
        expect(change.changes!.single.insert, 'after 🙂');
        expect(snapshot.document, 'after 🙂');
        expect(snapshot.revision, 1);
        expect(host.replaceDocumentRequests, 1);
        await subscription.cancel();
      },
    );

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

      expect(host.isReady, isFalse);
      expect(
        host.executeCommand(NoteEditorCommand.focus),
        throwsA(isA<StateError>()),
      );
    });

    test(
      'rejects empty or oversized document and session identifiers',
      () async {
        await host.initialize();

        expect(
          host.openDocument(
            documentId: '',
            sessionId: 'session-1',
            markdown: '',
          ),
          throwsA(isA<ArgumentError>()),
        );
        expect(
          host.openDocument(
            documentId: 'note-1',
            sessionId: 's' * 257,
            markdown: '',
          ),
          throwsA(isA<ArgumentError>()),
        );
        expect(
          host.openDocument(
            documentId: 'note-1',
            sessionId: 'session-1',
            markdown: 'x' * (2 * 1024 * 1024 + 1),
          ),
          throwsA(isA<ArgumentError>()),
        );
      },
    );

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

    testWidgets(
      'recovers when the host is replaced after initialization failure',
      (tester) async {
        final failingHost = _FailingNoteEditorHost();
        final replacementHost = FakeNoteEditorHost();

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(body: NoteEditorHostView(host: failingHost)),
          ),
        );
        await tester.pump();
        await tester.pump();

        expect(find.text('تعذر تشغيل محرر الملاحظات.'), findsOneWidget);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(body: NoteEditorHostView(host: replacementHost)),
          ),
        );
        await tester.pump();
        await tester.pump();

        expect(find.text('تعذر تشغيل محرر الملاحظات.'), findsNothing);
        expect(find.text('Fake editor idle'), findsOneWidget);

        await failingHost.dispose();
        await replacementHost.dispose();
      },
    );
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
