import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/data/note_markdown_autosave_snapshot_adapter.dart';
import 'package:observant/features/notes/editor/host/fake_note_editor_host.dart';

void main() {
  group('NoteMarkdownAutosaveSnapshotAdapter', () {
    late FakeNoteEditorHost host;
    late NoteMarkdownAutosaveSnapshotAdapter adapter;

    setUp(() {
      host = FakeNoteEditorHost();
      adapter = NoteMarkdownAutosaveSnapshotAdapter(
        host: host,
        documentId: 'note-1',
        sessionId: 'session-1',
      );
    });

    tearDown(() async {
      await host.dispose();
    });

    test(
      'captures the latest accepted source without requesting a WebView snapshot',
      () async {
        await host.initialize();
        await host.openDocument(
          documentId: 'note-1',
          sessionId: 'session-1',
          markdown: 'initial',
        );
        host.emitDocumentChange('accepted Markdown 🙂');

        final captured = adapter.capture();

        expect(captured.documentId, 'note-1');
        expect(captured.sessionId, 'session-1');
        expect(captured.revision, 1);
        expect(captured.document, 'accepted Markdown 🙂');
        expect(host.snapshotRequests, 0);
      },
    );

    test(
      'fails closed when no mirror or the wrong session is active',
      () async {
        await host.initialize();
        expect(
          () => adapter.capture(),
          throwsA(
            isA<NoteMarkdownAutosaveSnapshotException>().having(
              (error) => error.code,
              'code',
              'mirror_unavailable',
            ),
          ),
        );

        await host.openDocument(
          documentId: 'another-note',
          sessionId: 'another-session',
          markdown: 'must not be persisted',
        );
        expect(
          () => adapter.capture(),
          throwsA(
            isA<NoteMarkdownAutosaveSnapshotException>().having(
              (error) => error.code,
              'code',
              'mirror_identity_mismatch',
            ),
          ),
        );
        expect(host.snapshotRequests, 0);
      },
    );

    test(
      'rejects a revision regression within the same adapter session',
      () async {
        await host.initialize();
        await host.openDocument(
          documentId: 'note-1',
          sessionId: 'session-1',
          markdown: 'initial',
        );
        host.emitDocumentChange('newer source');
        expect(adapter.capture().revision, 1);

        // Simulate a host reset that incorrectly reopens the same identity at
        // an older revision. A stale source must not enter the autosave path.
        await host.openDocument(
          documentId: 'note-1',
          sessionId: 'session-1',
          markdown: 'older source',
        );
        expect(
          () => adapter.capture(),
          throwsA(
            isA<NoteMarkdownAutosaveSnapshotException>().having(
              (error) => error.code,
              'code',
              'mirror_revision_regressed',
            ),
          ),
        );
        expect(host.snapshotRequests, 0);
      },
    );
  });
}
