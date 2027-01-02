import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/editor/bridge/note_editor_changes.dart';
import 'package:observant/features/notes/editor/bridge/note_editor_document_mirror.dart';

void main() {
  group('NoteEditorDocumentMirror', () {
    test('owns one document/session snapshot with exact Unicode metrics', () {
      const document = 'سَلَامٌ 😀\n\ne\u0301';
      final mirror = NoteEditorDocumentMirror.open(
        documentId: 'note-1',
        sessionId: 'session-1',
        document: document,
      );

      expect(mirror.documentId, 'note-1');
      expect(mirror.sessionId, 'session-1');
      expect(mirror.revision, 0);
      expect(mirror.document, document);
      expect(mirror.snapshot.utf16Length, document.length);
      expect(mirror.snapshot.utf8ByteLength, utf8.encode(document).length);
      expect(mirror.snapshot.sha256, matches(RegExp(r'^[a-f0-9]{64}$')));
    });

    test('applies a complete multi-range batch before advancing revision', () {
      final mirror = NoteEditorDocumentMirror.open(
        documentId: 'note-1',
        sessionId: 'session-1',
        document: 'A😀B\nC🚀D',
      );
      final result = mirror.applyChangeBatch(
        batchId: 'batch-1',
        baseRevision: 0,
        revision: 1,
        changes: const [
          NoteEditorChange(from: 1, to: 3, insert: '🙂'),
          NoteEditorChange(from: 6, to: 8, insert: '🛸'),
        ],
      );

      expect(result.disposition, NoteEditorDocumentMirrorDisposition.applied);
      expect(result.accepted, isTrue);
      expect(result.snapshot.document, 'A🙂B\nC🛸D');
      expect(result.snapshot.revision, 1);
      expect(mirror.document, result.snapshot.document);
      expect(mirror.revision, 1);
    });

    test('a rejected range leaves both document and revision untouched', () {
      final mirror = NoteEditorDocumentMirror.open(
        documentId: 'note-1',
        sessionId: 'session-1',
        document: 'abcdef',
      );
      final result = mirror.applyChangeBatch(
        batchId: 'batch-overlap',
        baseRevision: 0,
        revision: 1,
        changes: const [
          NoteEditorChange(from: 1, to: 4, insert: 'first'),
          NoteEditorChange(from: 3, to: 5, insert: 'second'),
        ],
      );

      expect(result.disposition, NoteEditorDocumentMirrorDisposition.rejected);
      expect(result.reasonCode, 'overlapping_changes');
      expect(result.requiresResync, isTrue);
      expect(mirror.document, 'abcdef');
      expect(mirror.revision, 0);
    });

    test('distinguishes duplicate, stale and gap transitions', () {
      final mirror = NoteEditorDocumentMirror.open(
        documentId: 'note-1',
        sessionId: 'session-1',
        document: 'a',
      );
      expect(
        mirror
            .applyChangeBatch(
              batchId: 'batch-1',
              baseRevision: 0,
              revision: 1,
              changes: const [NoteEditorChange(from: 1, to: 1, insert: 'b')],
            )
            .disposition,
        NoteEditorDocumentMirrorDisposition.applied,
      );
      expect(
        mirror
            .applyChangeBatch(
              batchId: 'batch-1',
              baseRevision: 0,
              revision: 1,
              changes: const [NoteEditorChange(from: 1, to: 1, insert: 'b')],
            )
            .disposition,
        NoteEditorDocumentMirrorDisposition.duplicate,
      );
      expect(
        mirror
            .applyChangeBatch(
              batchId: 'batch-late',
              baseRevision: 0,
              revision: 1,
              changes: const [NoteEditorChange(from: 0, to: 0, insert: '!')],
            )
            .disposition,
        NoteEditorDocumentMirrorDisposition.stale,
      );
      final gap = mirror.applyChangeBatch(
        batchId: 'batch-gap',
        baseRevision: 3,
        revision: 4,
        changes: const [NoteEditorChange(from: 0, to: 0, insert: '!')],
      );
      expect(gap.disposition, NoteEditorDocumentMirrorDisposition.gap);
      expect(gap.requiresResync, isTrue);
      expect(mirror.document, 'ab');
      expect(mirror.revision, 1);
    });

    test('rejects reused batch IDs for a different transition', () {
      final mirror = NoteEditorDocumentMirror.open(
        documentId: 'note-1',
        sessionId: 'session-1',
        document: 'a',
      );
      mirror.applyChangeBatch(
        batchId: 'stable-id',
        baseRevision: 0,
        revision: 1,
        changes: const [NoteEditorChange(from: 1, to: 1, insert: 'b')],
      );
      final result = mirror.applyChangeBatch(
        batchId: 'stable-id',
        baseRevision: 1,
        revision: 2,
        changes: const [NoteEditorChange(from: 2, to: 2, insert: 'c')],
      );
      expect(result.disposition, NoteEditorDocumentMirrorDisposition.rejected);
      expect(result.reasonCode, 'batch_id_reused');
      expect(mirror.document, 'ab');
      expect(mirror.revision, 1);
    });

    test('reconciles a newer snapshot and makes skipped revisions stale', () {
      final mirror = NoteEditorDocumentMirror.open(
        documentId: 'note-1',
        sessionId: 'session-1',
        document: 'initial',
      );
      final result = mirror.reconcileSnapshot(
        documentId: 'note-1',
        sessionId: 'session-1',
        revision: 7,
        document: 'complete editor snapshot',
        checksum: NoteEditorChangeSet.inspectDocument(
          document: 'complete editor snapshot',
        ).sha256,
      );
      expect(
        result.disposition,
        NoteEditorDocumentMirrorDisposition.snapshotReconciled,
      );
      expect(mirror.revision, 7);
      expect(mirror.document, 'complete editor snapshot');

      final late = mirror.applyChangeBatch(
        batchId: 'late-batch',
        baseRevision: 1,
        revision: 2,
        changes: const [NoteEditorChange(from: 0, to: 0, insert: 'late')],
      );
      expect(late.disposition, NoteEditorDocumentMirrorDisposition.stale);
      expect(mirror.revision, 7);
      expect(mirror.document, 'complete editor snapshot');
    });

    test('rejects snapshots from another session or an older revision', () {
      final mirror = NoteEditorDocumentMirror.open(
        documentId: 'note-1',
        sessionId: 'session-1',
        document: 'accepted',
      );
      final wrongSession = mirror.reconcileSnapshot(
        documentId: 'note-1',
        sessionId: 'session-2',
        revision: 3,
        document: 'wrong session',
        checksum: NoteEditorChangeSet.inspectDocument(document: 'wrong session')
            .sha256,
      );
      expect(wrongSession.reasonCode, 'snapshot_identity_mismatch');

      mirror.applyChangeBatch(
        batchId: 'advance-before-stale-snapshot',
        baseRevision: 0,
        revision: 1,
        changes: const [NoteEditorChange(from: 8, to: 8, insert: '!')],
      );
      final stale = mirror.reconcileSnapshot(
        documentId: 'note-1',
        sessionId: 'session-1',
        revision: 0,
        document: 'stale document',
        checksum: NoteEditorChangeSet.inspectDocument(
          document: 'stale document',
        ).sha256,
      );
      expect(stale.reasonCode, 'stale_snapshot');
      expect(mirror.document, 'accepted!');
      expect(mirror.revision, 1);
    });

    test('validates document size, malformed UTF-16 and required checksum', () {
      expect(
        () => NoteEditorDocumentMirror.open(
          documentId: 'note-1',
          sessionId: 'session-1',
          document: '😀',
          maxDocumentBytes: 3,
        ),
        throwsA(
          isA<NoteEditorChangeException>().having(
            (error) => error.code,
            'code',
            'document_too_large',
          ),
        ),
      );
      expect(
        () => NoteEditorDocumentMirror.open(
          documentId: 'note-1',
          sessionId: 'session-1',
          document: String.fromCharCode(0xd800),
        ),
        throwsA(
          isA<NoteEditorChangeException>().having(
            (error) => error.code,
            'code',
            'malformed_utf16',
          ),
        ),
      );

      final mirror = NoteEditorDocumentMirror.open(
        documentId: 'note-1',
        sessionId: 'session-1',
        document: 'safe',
      );
      final mismatch = mirror.reconcileSnapshot(
        documentId: 'note-1',
        sessionId: 'session-1',
        revision: 1,
        document: 'different',
        checksum: List.filled(64, '0').join(),
      );
      expect(mismatch.reasonCode, 'snapshot_checksum_mismatch');
      expect(mirror.document, 'safe');
      expect(mirror.revision, 0);
    });

    test(
      'retains accepted batch history while moving forward from a snapshot',
      () {
        final mirror = NoteEditorDocumentMirror.open(
          documentId: 'note-1',
          sessionId: 'session-1',
          document: 'a',
        );
        mirror.applyChangeBatch(
          batchId: 'prior-id',
          baseRevision: 0,
          revision: 1,
          changes: const [NoteEditorChange(from: 1, to: 1, insert: 'b')],
        );
        mirror.reconcileSnapshot(
          documentId: 'note-1',
          sessionId: 'session-1',
          revision: 5,
          document: 'snapshot',
          checksum: NoteEditorChangeSet.inspectDocument(document: 'snapshot')
              .sha256,
        );
        final reused = mirror.applyChangeBatch(
          batchId: 'prior-id',
          baseRevision: 5,
          revision: 6,
          changes: const [NoteEditorChange(from: 8, to: 8, insert: '!')],
        );
        expect(reused.reasonCode, 'batch_id_reused');
        expect(mirror.revision, 5);
        expect(mirror.document, 'snapshot');
      },
    );

    test('creates an independent revision ledger for a new session', () {
      final first = NoteEditorDocumentMirror.open(
        documentId: 'note-1',
        sessionId: 'session-1',
        document: 'saved-v1',
      );
      first.applyChangeBatch(
        batchId: 'session-one-batch',
        baseRevision: 0,
        revision: 1,
        changes: const [NoteEditorChange(from: 7, to: 7, insert: '!')],
      );
      final second = NoteEditorDocumentMirror.open(
        documentId: 'note-1',
        sessionId: 'session-2',
        document: 'saved-v2',
      );
      expect(first.revision, 1);
      expect(second.revision, 0);
      expect(second.document, 'saved-v2');
    });
  });
}
