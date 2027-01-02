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

    test('FakeNoteEditorHost refuses external edits, selection and snapshots during composition', () async {
      await host.initialize();
      await host.openDocument(
        documentId: 'fake-ime-note',
        sessionId: 'fake-ime-session',
        markdown: 'source',
      );
      host.setCompositionActiveForTesting(true);

      expect(host.isComposing, isTrue);
      await expectLater(
        host.replaceDocument(
          expectedDocumentId: 'fake-ime-note',
          expectedSessionId: 'fake-ime-session',
          expectedRevision: 0,
          markdown: 'external overwrite',
          selectionAnchor: 0,
          selectionHead: 3,
        ),
        throwsA(isA<StateError>()),
      );
      await expectLater(
        host.executeCommand(NoteEditorCommand.selectAll),
        throwsA(isA<StateError>()),
      );
      await expectLater(
        host.executeCommand(NoteEditorCommand.undo),
        throwsA(isA<StateError>()),
      );
      await expectLater(
        host.setReadOnly(readOnly: true),
        throwsA(isA<StateError>()),
      );
      await expectLater(host.requestSnapshot(), throwsA(isA<StateError>()));
      await expectLater(host.closeDocument(), throwsA(isA<StateError>()));

      expect(host.isReady, isTrue);
      expect(host.currentMarkdown, 'source');
      expect(host.isComposing, isTrue);

      host.setCompositionActiveForTesting(false);
      expect(host.isComposing, isFalse);
      await host.replaceDocument(
        expectedDocumentId: 'fake-ime-note',
        expectedSessionId: 'fake-ime-session',
        expectedRevision: 0,
        markdown: 'accepted after composition',
        selectionAnchor: 0,
        selectionHead: 8,
      );
      expect(host.currentMarkdown, 'accepted after composition');
    });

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
          expectedDocumentId: 'note-1',
          expectedSessionId: 'session-1',
          expectedRevision: 0,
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

    test(
      'history command results distinguish no-op, application and mirrored completion',
      () async {
        await host.initialize();
        await host.openDocument(
          documentId: 'fake-history-result-note',
          sessionId: 'fake-history-result-session',
          markdown: 'before',
        );

        final noOp = await host.executeCommand(NoteEditorCommand.undo);
        expect(noOp.applied, isFalse);
        expect(
          noOp.synchronization,
          NoteEditorCommandSynchronization.notRequired,
        );
        expect(noOp.commandRevision, 0);
        expect(noOp.mirroredRevision, 0);

        host.emitDocumentChange('after');
        final undo = await host.executeCommand(NoteEditorCommand.undo);
        expect(undo.applied, isTrue);
        expect(
          undo.synchronization,
          NoteEditorCommandSynchronization.complete,
        );
        expect(undo.commandRevision, 2);
        expect(undo.mirroredRevision, 2);
        expect(host.acceptedSnapshot!.document, 'before');

        final redo = await host.executeCommand(NoteEditorCommand.redo);
        expect(redo.applied, isTrue);
        expect(
          redo.synchronization,
          NoteEditorCommandSynchronization.complete,
        );
        expect(redo.commandRevision, 3);
        expect(redo.mirroredRevision, 3);
        expect(host.acceptedSnapshot!.document, 'after');
      },
    );

    test('semantic toolbar command applies to the current selection as one revision', () async {
      await host.initialize();
      await host.openDocument(
        documentId: 'toolbar-note',
        sessionId: 'toolbar-session',
        markdown: 'hello world',
      );
      host.emitSelectionChange(6, 11, hasFocus: true);
      await host.executeToolbarCommand(
        command: NoteEditorToolbarCommand.bold,
        expectedRevision: 0,
      );

      expect(host.currentMarkdown, 'hello **world**');
      expect(host.toolbarCommands, [NoteEditorToolbarCommand.bold]);
      expect(host.replaceDocumentRequests, 0);
      expect((await host.requestSnapshot()).revision, 1);
      expect(host.currentSelectionAnchor, 8);
      expect(host.currentSelectionHead, 13);
    });

    test(
      'semantic toolbar commands reject stale revisions and active IME',
      () async {
        await host.initialize();
        await host.openDocument(
          documentId: 'toolbar-fence-note',
          sessionId: 'toolbar-fence-session',
          markdown: 'source',
        );
        host.emitDocumentChange('new source');
        await expectLater(
          host.executeToolbarCommand(
            command: NoteEditorToolbarCommand.italic,
            expectedRevision: 0,
          ),
          throwsA(
            isA<StateError>().having(
              (error) => error.message,
              'message',
              'stale_editor_revision',
            ),
          ),
        );
        host.setCompositionActiveForTesting(true);
        await expectLater(
          host.executeToolbarCommand(
            command: NoteEditorToolbarCommand.italic,
            expectedRevision: 1,
          ),
          throwsA(isA<StateError>()),
        );
        expect(host.currentMarkdown, 'new source');
        expect(host.toolbarCommands, isEmpty);
        expect(host.replaceDocumentRequests, 0);
      },
    );

    test(
      'read-only mode blocks user edits but allows explicit host replacement',
      () async {
        await host.initialize();
        await host.openDocument(
          documentId: 'readonly-note',
          sessionId: 'readonly-session',
          markdown: 'source',
        );

        await host.setReadOnly(readOnly: true);
        expect(host.isReadOnly, isTrue);
        expect(
          () => host.emitDocumentChange('user edit'),
          throwsA(isA<StateError>()),
        );

        await host.replaceDocument(
          expectedDocumentId: 'readonly-note',
          expectedSessionId: 'readonly-session',
          expectedRevision: 0,
          markdown: 'restored source',
          selectionAnchor: 0,
          selectionHead: 4,
        );
        expect(host.currentMarkdown, 'restored source');
        expect(host.isReadOnly, isTrue);

        await host.setReadOnly(readOnly: false);
        expect(host.isReadOnly, isFalse);
        host.emitDocumentChange('user edit accepted');
        expect(host.currentMarkdown, 'user edit accepted');

        await host.setReadOnly(readOnly: true);
        await host.closeDocument();
        expect(host.isReadOnly, isFalse);
      },
    );

    test(
      'replaceDocument rejects stale revisions without mutating the mirror',
      () async {
        await host.initialize();
        await host.openDocument(
          documentId: 'cas-note',
          sessionId: 'cas-session',
          markdown: 'accepted source',
        );

        await expectLater(
          host.replaceDocument(
            expectedDocumentId: 'cas-note',
            expectedSessionId: 'cas-session',
            expectedRevision: 1,
            markdown: 'stale overwrite',
            selectionAnchor: 0,
            selectionHead: 5,
          ),
          throwsA(
            isA<StateError>().having(
              (error) => error.message,
              'message',
              'stale_editor_revision',
            ),
          ),
        );
        expect(host.currentMarkdown, 'accepted source');
        expect(host.replaceDocumentRequests, 0);
        expect((await host.requestSnapshot()).revision, 0);
      },
    );

    test(
      'replaceDocument rejects a retired document or session identity',
      () async {
        await host.initialize();
        await host.openDocument(
          documentId: 'identity-note',
          sessionId: 'identity-session',
          markdown: 'accepted source',
        );

        await expectLater(
          host.replaceDocument(
            expectedDocumentId: 'previous-note',
            expectedSessionId: 'previous-session',
            expectedRevision: 0,
            markdown: 'stale session overwrite',
            selectionAnchor: 0,
            selectionHead: 5,
          ),
          throwsA(
            isA<StateError>().having(
              (error) => error.message,
              'message',
              'stale_editor_session',
            ),
          ),
        );
        expect(host.currentMarkdown, 'accepted source');
        expect(host.replaceDocumentRequests, 0);
      },
    );

    test(
      'selection-only replacement does not consume a document revision',
      () async {
        await host.initialize();
        await host.openDocument(
          documentId: 'selection-only-note',
          sessionId: 'selection-only-session',
          markdown: 'unchanged source',
        );
        final events = <NoteEditorHostEvent>[];
        final subscription = host.events.listen(events.add);

        await host.replaceDocument(
          expectedDocumentId: 'selection-only-note',
          expectedSessionId: 'selection-only-session',
          expectedRevision: 0,
          markdown: 'unchanged source',
          selectionAnchor: 0,
          selectionHead: 4,
        );

        expect((await host.requestSnapshot()).revision, 0);
        expect(
          events.where(
            (event) => event.type == NoteEditorHostEventType.documentChanged,
          ),
          isEmpty,
        );
        expect(
          events.where(
            (event) => event.type == NoteEditorHostEventType.selectionChanged,
          ),
          hasLength(1),
        );
        await subscription.cancel();
      },
    );

    test('rejects malformed UTF-16 documents and selections that split a surrogate pair', () async {
      await host.initialize();
      final malformed = String.fromCharCode(0xd800);
      await expectLater(
        host.openDocument(
          documentId: 'malformed-note',
          sessionId: 'malformed-session',
          markdown: malformed,
        ),
        throwsA(isA<ArgumentError>()),
      );

      await host.openDocument(
        documentId: 'utf16-note',
        sessionId: 'utf16-session',
        markdown: 'A🙂B',
      );
      await expectLater(
        host.replaceDocument(
          expectedDocumentId: 'utf16-note',
          expectedSessionId: 'utf16-session',
          expectedRevision: 0,
          markdown: 'A🙂B',
          selectionAnchor: 2,
          selectionHead: 2,
        ),
        throwsA(isA<RangeError>()),
      );
      expect(host.currentMarkdown, 'A🙂B');
      expect(
        () => host.emitSelectionChange(2, 2, hasFocus: true),
        throwsA(isA<RangeError>()),
      );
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
    test(
      'finds literal text in the live document without changing its revision',
      () async {
        await host.initialize();
        await host.openDocument(
          documentId: 'find-note',
          sessionId: 'find-session',
          markdown: 'Alpha [x] alpha',
        );

        expect(
          await host.findInDocument(query: '[x]', expectedRevision: 0),
          isTrue,
        );
        expect(host.currentSelectionAnchor, 6);
        expect(host.currentSelectionHead, 9);
        expect(host.requestSnapshot(), completes);
        expect(
          await host.findInDocument(query: 'ALPHA', expectedRevision: 0),
          isTrue,
        );
        expect(host.currentSelectionAnchor, 10);
        expect(host.currentSelectionHead, 15);
        expect(
          await host.findInDocument(query: 'ALPHA', expectedRevision: 0),
          isTrue,
        );
        expect(host.currentSelectionAnchor, 0);
        expect(host.currentSelectionHead, 5);
        expect(
          await host.findInDocument(query: 'missing', expectedRevision: 0),
          isFalse,
        );
      },
    );

    test('replaces only the next match in the fake host', () async {
      await host.initialize();
      await host.openDocument(
        documentId: 'replace-next-note',
        sessionId: 'replace-next-session',
        markdown: 'cat cat',
      );
      host.emitSelectionChange(0, 3, hasFocus: true);

      expect(
        await host.replaceNextInDocument(
          query: 'cat',
          replacement: 'fox',
          expectedRevision: 0,
        ),
        isTrue,
      );
      expect(host.currentMarkdown, 'fox cat');
      expect((await host.requestSnapshot()).revision, 1);

      await host.openDocument(
        documentId: 'replace-noop-note',
        sessionId: 'replace-noop-session',
        markdown: 'cat',
      );
      expect(
        await host.replaceNextInDocument(
          query: 'cat',
          replacement: 'cat',
          expectedRevision: 0,
        ),
        isTrue,
      );
      expect((await host.requestSnapshot()).revision, 0);
    });

    test(
      'replaces all literal matches as one revision and rejects stale callers',
      () async {
        await host.initialize();
        await host.openDocument(
          documentId: 'replace-note',
          sessionId: 'replace-session',
          markdown: 'cat cat 🐈 cat',
        );

        final count = await host.replaceAllInDocument(
          query: 'cat',
          replacement: 'kitten',
          expectedRevision: 0,
        );

        expect(count, 3);
        expect(host.currentMarkdown, 'kitten kitten 🐈 kitten');
        expect((await host.requestSnapshot()).revision, 1);
        await expectLater(
          host.replaceAllInDocument(
            query: 'kitten',
            replacement: 'cat',
            expectedRevision: 0,
          ),
          throwsA(isA<StateError>()),
        );
      },
    );

    test(
      'source navigation validates revision, bounds and UTF-16 boundaries',
      () async {
        await host.initialize();
        await host.openDocument(
          documentId: 'range-note',
          sessionId: 'range-session',
          markdown: 'A🙂BC',
        );

        await host.goToSourceRange(from: 3, to: 5, expectedRevision: 0);
        expect(host.currentSelectionAnchor, 3);
        expect(host.currentSelectionHead, 5);
        await expectLater(
          host.goToSourceRange(from: 2, to: 4, expectedRevision: 0),
          throwsA(isA<RangeError>()),
        );
        await expectLater(
          host.goToSourceRange(from: 3, to: 5, expectedRevision: 1),
          throwsA(isA<StateError>()),
        );
      },
    );
  });

  group('NoteEditorHostSecurity', () {
    test('allows only the exact bundled editor entrypoint', () {
      const entry =
          'https://flutter-asset/assets/notes_editor/codemirror6/index.html';
      expect(NoteEditorHostSecurity.allowsNavigation(entry), isTrue);
      expect(
        NoteEditorHostSecurity.allowsNavigation(
          'file:///app/flutter_assets/assets/notes_editor/codemirror6/index.html',
        ),
        isTrue,
      );

      for (final blocked in [
        'https://example.com/editor.html',
        'https://flutter-asset/assets/editor.html',
        'https://flutter-asset/assets/notes_editor/codemirror6/generated/editor.bundle.js',
        'https://user@flutter-asset/assets/notes_editor/codemirror6/index.html',
        'https://flutter-asset:443/assets/notes_editor/codemirror6/index.html',
        '$entry?redirect=https://example.com',
        '$entry#external',
        'file:///app/assets/editor.html',
        'file:///etc/passwd',
        'file://localhost/app/flutter_assets/assets/notes_editor/codemirror6/index.html',
        'javascript:alert(1)',
        'data:text/html,hello',
      ]) {
        expect(
          NoteEditorHostSecurity.allowsNavigation(blocked),
          isFalse,
          reason: 'Unexpectedly allowed navigation: $blocked',
        );
      }
    });

    test('enforces message allowlist, exact keys and size bounds', () {
      expect(NoteEditorHostSecurity.isAllowedMessageType('ready'), isTrue);
      expect(NoteEditorHostSecurity.isAllowedMessageType('change'), isTrue);

      expect(
        NoteEditorHostSecurity.isAllowedMessageType('composition'),
        isTrue,
      );
      expect(
        NoteEditorHostSecurity.isAllowedMessageType('nativeCall'),
        isFalse,
      );
      expect(
        NoteEditorHostSecurity.hasOnlyKeys(
          {'protocolVersion': 1, 'type': 'ready'},
          {'protocolVersion', 'type'},
        ),
        isTrue,
      );
      expect(
        NoteEditorHostSecurity.hasOnlyKeys(
          {'protocolVersion': 1, 'type': 'ready', 'extra': true},
          {'protocolVersion', 'type'},
        ),
        isFalse,
      );
      expect(NoteEditorHostSecurity.maxEventMessageBytes, 1024 * 1024);
      expect(
        NoteEditorHostSecurity.maxBridgeMessageBytes,
        2 * 1024 * 1024 * 6 + 64 * 1024,
      );
      expect(NoteEditorHostSecurity.maxDocumentBytes, 2 * 1024 * 1024);
      expect(
        NoteEditorHostSecurity.isSafeJavaScriptInteger(9007199254740991),
        isTrue,
      );
      expect(
        NoteEditorHostSecurity.isSafeJavaScriptInteger(9007199254740992),
        isFalse,
      );
    });

    test('accepts only bounded safe error codes and snapshot IDs', () {
      expect(
        NoteEditorHostSecurity.isSafeErrorCode('bridge_message_rejected'),
        isTrue,
      );
      expect(
        NoteEditorHostSecurity.isSafeErrorCode('<script>alert(1)</script>'),
        isFalse,
      );
      expect(NoteEditorHostSecurity.isSafeErrorCode('invalid code'), isFalse);
      expect(
        NoteEditorHostSecurity.isSafeSnapshotRequestId('host-snapshot-1'),
        isTrue,
      );
      expect(
        NoteEditorHostSecurity.isSafeSnapshotRequestId('host-snapshot-0'),
        isFalse,
      );
      expect(
        NoteEditorHostSecurity.isSafeSnapshotRequestId('snapshot-other'),
        isFalse,
      );
    });
  });
}
