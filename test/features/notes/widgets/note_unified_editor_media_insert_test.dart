import 'dart:convert';

import 'package:dart_quill_delta/dart_quill_delta.dart' show Delta;
import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart' show ChangeSource, Document;
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/editor/note_quill_document_codec.dart';
import 'package:observant/features/notes/models/note_block.dart';
import 'package:observant/features/notes/models/note_attachment.dart';
import 'package:observant/features/notes/data/note_media_resolver.dart';
import 'package:observant/features/notes/widgets/note_unified_editor.dart';

void main() {
  final createdAt = DateTime.utc(2026, 11, 24, 12);

  NoteBlock paragraph(String text) => NoteBlock(
    id: 'paragraph-1',
    pageId: 'page-1',
    type: 'paragraph',
    data: {'text': text},
    orderIndex: 0,
    createdAt: createdAt,
    updatedAt: createdAt,
  );

  NoteBlock imageBlock(String id, String attachmentId, int order) => NoteBlock(
    id: id,
    pageId: 'page-1',
    type: 'image',
    data: {
      'attachment_id': attachmentId,
      'local_path': '/managed/$id.png',
      'file_name': '$id.png',
    },
    orderIndex: order,
    createdAt: createdAt,
    updatedAt: createdAt,
  );

  testWidgets('inserts a media embed atomically and preserves its identity', (
    tester,
  ) async {
    final key = GlobalKey<NoteUnifiedEditorState>();
    final mediaResolver = NoteMediaResolver(
      attachments: [
        NoteAttachment(
          id: 'attachment-1',
          pageId: 'page-1',
          fileName: 'image-block-1.png',
          mimeType: 'image/png',
          localPath: '/managed/image-block-1.png',
          createdAt: createdAt,
          updatedAt: createdAt,
        ),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: NoteUnifiedEditor(
              key: key,
              pageId: 'page-1',
              blocks: [paragraph('Before and after')],
              editable: true,
              minHeight: 300,
              mediaResolver: mediaResolver,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final state = key.currentState!;
    state.controller.updateSelection(
      const TextSelection.collapsed(offset: 7),
      ChangeSource.local,
    );
    final media = imageBlock('image-block-1', 'attachment-1', 1);

    expect(state.insertBlock(media), isTrue);
    expect(
      state.embeddedBlockById(media.id)?.data['attachment_id'],
      'attachment-1',
    );
    final caretOffset = state.controller.selection.extentOffset;
    final editorText = state.controller.document.toPlainText();
    expect(caretOffset, greaterThan(0));
    expect(
      editorText.codeUnitAt(caretOffset - 1),
      0x0A,
      reason: 'The caret should be positioned on a fresh line below the embed.',
    );

    final snapshot = state.snapshotBlocks();
    final restored = snapshot.singleWhere((block) => block.id == media.id);
    expect(restored.type, 'image');
    expect(restored.data['attachment_id'], 'attachment-1');
    expect(restored.data['local_path'], '/managed/image-block-1.png');
    expect(restored.data['file_name'], 'image-block-1.png');
    expect(snapshot.map((block) => block.id).toSet().length, snapshot.length);

    // Updating an embed is represented by delete+insert in Quill. It must
    // persist the new transform data instead of being mistaken for Backspace.
    state.replaceBlock(
      restored.copyWith(
        data: {
          ...restored.data,
          'canvas_width': 480.0,
          'canvas_rotation': 0.35,
        },
      ),
    );
    await tester.pump();
    expect(state.embeddedBlockById(media.id)?.data['canvas_width'], 480.0);
    expect(state.embeddedBlockById(media.id)?.data['canvas_rotation'], 0.35);
    expect(state.controller.selection.isCollapsed, isTrue);
    expect(state.embeddedBlockById(media.id), isNotNull);
  });

  testWidgets('inserts image and file into an empty note and snapshots both', (
    tester,
  ) async {
    final key = GlobalKey<NoteUnifiedEditorState>();
    final mediaResolver = NoteMediaResolver(
      attachments: [
        NoteAttachment(
          id: 'attachment-image',
          pageId: 'page-1',
          fileName: 'empty-image.png',
          mimeType: 'image/png',
          localPath: '/managed/empty-image.png',
          createdAt: createdAt,
          updatedAt: createdAt,
        ),
        NoteAttachment(
          id: 'attachment-file',
          pageId: 'page-1',
          fileName: 'report.pdf',
          mimeType: 'application/pdf',
          localPath: '/managed/report.pdf',
          createdAt: createdAt,
          updatedAt: createdAt,
        ),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: NoteUnifiedEditor(
              key: key,
              pageId: 'page-1',
              blocks: const [],
              editable: true,
              minHeight: 300,
              mediaResolver: mediaResolver,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final state = key.currentState!;
    final image = imageBlock('empty-image', 'attachment-image', 0);
    final file = NoteBlock(
      id: 'empty-file',
      pageId: 'page-1',
      type: 'file',
      data: const {
        'attachment_id': 'attachment-file',
        'local_path': '/managed/report.pdf',
        'file_name': 'report.pdf',
        'mime_type': 'application/pdf',
      },
      orderIndex: 1,
      createdAt: createdAt,
      updatedAt: createdAt,
    );

    expect(state.insertBlock(image), isTrue);
    expect(
      state.embeddedBlockById(image.id)?.data['local_path'],
      image.data['local_path'],
    );
    expect(state.insertBlock(file), isTrue);
    expect(
      state.embeddedBlockById(file.id)?.data['mime_type'],
      'application/pdf',
    );

    // Every embed inserted through QuillController.compose must remain a
    // JSON Delta map, not an Embeddable instance that only the live tree can
    // render. This is the regression that previously caused a false failure
    // and lost media after reopening the note.
    final deltaJson = state.controller.document.toDelta().toJson();
    final embedOperations = deltaJson
        .where((operation) => operation['insert'] is! String)
        .cast<Map>();
    expect(embedOperations, hasLength(2));
    expect(
      embedOperations.every(
        (operation) =>
            operation['insert'] is Map &&
            (operation['insert'] as Map).containsKey('custom'),
      ),
      isTrue,
    );
    expect(() => jsonEncode(deltaJson), returnsNormally);

    final snapshot = state.snapshotBlocks();
    expect(snapshot.map((block) => block.id), [image.id, file.id]);
    expect(snapshot.map((block) => block.type), ['image', 'file']);
    expect(snapshot.first.data['attachment_id'], 'attachment-image');
    expect(snapshot.last.data['attachment_id'], 'attachment-file');

    // Reconstruct the document the same way it is reconstructed on reopen.
    final reopened = NoteQuillDocumentCodec.toDocument(snapshot);
    final afterReopen = mediaResolver.hydrateBlocks(
      NoteQuillDocumentCodec.toNoteBlocks(
        reopened,
        fallbackPageId: 'page-1',
        previousBlocks: snapshot,
      ),
    );
    expect(afterReopen.map((block) => block.id), [image.id, file.id]);
    expect(afterReopen.map((block) => block.type), ['image', 'file']);
    expect(afterReopen.first.data['local_path'], image.data['local_path']);
    expect(afterReopen.last.data['local_path'], file.data['local_path']);
  });

  testWidgets(
    'inserts image and compact file inline without losing adjacent text',
    (tester) async {
      final key = GlobalKey<NoteUnifiedEditorState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: NoteUnifiedEditor(
                key: key,
                pageId: 'page-1',
                blocks: [paragraph('Before after')],
                editable: true,
                minHeight: 300,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final state = key.currentState!;
      state.controller.updateSelection(
        const TextSelection.collapsed(offset: 7),
        ChangeSource.local,
      );
      final image = imageBlock('inline-image', 'inline-image-attachment', 1);
      expect(state.insertInlineImageBlock(image), isTrue);
      await tester.pumpAndSettle();

      final file = NoteBlock(
        id: 'inline-file',
        pageId: 'page-1',
        type: 'file',
        data: const {
          'attachment_id': 'inline-file-attachment',
          'local_path': '/managed/inline-report.pdf',
          'file_name': 'inline-report.pdf',
          'mime_type': 'application/pdf',
        },
        orderIndex: 2,
        createdAt: createdAt,
        updatedAt: createdAt,
      );
      // The image insertion leaves the caret immediately after its one-unit
      // embed. Insert the file there so both occupy the same paragraph.
      expect(state.insertInlineFileBlock(file), isTrue);
      await tester.pumpAndSettle();

      var snapshot = state.snapshotBlocks();
      expect(snapshot, hasLength(1));
      expect(snapshot.single.type, 'paragraph');
      expect(snapshot.single.data['text'], 'Before \uFFFC\uFFFCafter');
      final inlineEntries = (snapshot.single.data['inline_embeds'] as List)
          .whereType<Map>()
          .toList(growable: false);
      expect(inlineEntries.map((entry) => entry['id']), [image.id, file.id]);
      expect(state.embeddedBlockById(image.id)?.type, 'image');
      expect(state.embeddedBlockById(file.id)?.type, 'file');

      // Image movement, size and rotation are persisted on the embed payload,
      // not on the original file. They must survive a complete document rebuild.
      final currentImage = state.embeddedBlockById(image.id)!;
      state.replaceBlock(
        currentImage.copyWith(
          data: {
            ...currentImage.data,
            'canvas_width': 410.0,
            'canvas_rotation': 0.3,
            'canvas_offset_x': -24.0,
            'canvas_offset_y': 38.0,
          },
        ),
      );
      await tester.pumpAndSettle();
      final transformedImage = state.embeddedBlockById(image.id)!;
      expect(transformedImage.data['canvas_width'], 410.0);
      expect(transformedImage.data['canvas_rotation'], 0.3);
      expect(transformedImage.data['canvas_offset_x'], -24.0);
      expect(transformedImage.data['canvas_offset_y'], 38.0);

      // Removing one inline item must keep its neighboring text and the other
      // attachment. Reopening from the saved NoteBlock snapshot must do the same.
      state.removeBlock(image.id);
      await tester.pumpAndSettle();
      snapshot = state.snapshotBlocks();
      expect(snapshot.single.data['text'], 'Before \uFFFCafter');
      final remaining = (snapshot.single.data['inline_embeds'] as List)
          .whereType<Map>()
          .toList(growable: false);
      expect(remaining.map((entry) => entry['id']), [file.id]);

      // The remaining file still round-trips, and the transformed image data
      // was checked before removal. Rebuild once more to verify inline payload
      // metadata and its U+FFFC marker stay aligned.
      final reopened = NoteQuillDocumentCodec.toDocument(snapshot);
      final afterReopen = NoteQuillDocumentCodec.toNoteBlocks(
        Document.fromJson(reopened.toDelta().toJson()),
        fallbackPageId: 'page-1',
        previousBlocks: snapshot,
      );
      expect(afterReopen.single.data['text'], 'Before \uFFFCafter');
      expect(
        (afterReopen.single.data['inline_embeds'] as List).whereType<Map>().map(
          (entry) => entry['id'],
        ),
        [file.id],
      );
    },
  );

  testWidgets('keeps multiple consecutive media embeds in document order', (
    tester,
  ) async {
    final key = GlobalKey<NoteUnifiedEditorState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: NoteUnifiedEditor(
              key: key,
              pageId: 'page-1',
              blocks: [paragraph('')],
              editable: true,
              minHeight: 300,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final state = key.currentState!;
    expect(state.insertBlock(imageBlock('image-1', 'attachment-1', 0)), isTrue);
    expect(state.insertBlock(imageBlock('image-2', 'attachment-2', 1)), isTrue);

    final media = state
        .snapshotBlocks()
        .where((block) => block.type == 'image')
        .toList(growable: false);
    expect(media.map((block) => block.id), ['image-1', 'image-2']);
    expect(media.map((block) => block.data['attachment_id']), [
      'attachment-1',
      'attachment-2',
    ]);
  });
  testWidgets(
    'soft-keyboard Backspace selects an embed first and deletes it second',
    (tester) async {
      final key = GlobalKey<NoteUnifiedEditorState>();
      var deleteCallbackCount = 0;
      var deleteCallbackSawLiveEmbed = false;
      var deleteCallbackSawAttachmentMetadata = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: NoteUnifiedEditor(
                key: key,
                pageId: 'page-1',
                blocks: [
                  imageBlock('image-block-1', 'attachment-1', 0),
                  paragraph('').copyWith(orderIndex: 1),
                ],
                editable: true,
                minHeight: 300,
                onDeleteBlock: (block, _) async {
                  deleteCallbackCount++;
                  final liveBlock = key.currentState?.embeddedBlockById(
                    block.id,
                  );
                  deleteCallbackSawLiveEmbed = liveBlock != null;
                  deleteCallbackSawAttachmentMetadata =
                      liveBlock?.data['attachment_id'] == 'attachment-1';
                  key.currentState?.removeBlock(block.id);
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final state = key.currentState!;
      // Quill represents a block embed followed by its line separator. The
      // Android/iOS soft keyboard reports Backspace as a document delta, not a
      // Flutter KeyEvent, so simulate deletion of that separator directly.
      state.controller.compose(
        Delta()
          ..retain(1)
          ..delete(1),
        const TextSelection.collapsed(offset: 1),
        ChangeSource.local,
      );
      await tester.pump();
      expect(
        state.controller.document.toPlainText(),
        '\uFFFC\n\n',
        reason: 'The first Backspace must leave an editable paragraph after the embed.',
      );
      final selectedEmbed = state.controller.selection;
      expect(selectedEmbed.isCollapsed, isFalse);
      expect(
        state.blockAtEmbedOffset(selectedEmbed.start)?.id,
        'image-block-1',
      );
      expect(
        state.snapshotBlocks().map((block) => block.id),
        contains('image-block-1'),
      );
      expect(
        state.embeddedBlockById('image-block-1')?.data['attachment_id'],
        'attachment-1',
      );

      // The embed is now selected at [0, 1]. A second Backspace deletes that
      // selected embed, so the raw IME Delta deletes from offset 0 (not offset 1,
      // which would repeat deletion of the line separator). The editor must
      // restore the live embed before handing deletion to the page owner.
      expect(selectedEmbed.start, 0);
      expect(selectedEmbed.end, 1);
      state.controller.compose(
        Delta()..delete(1),
        const TextSelection.collapsed(offset: 0),
        ChangeSource.local,
      );
      await tester.pumpAndSettle();
      expect(
        deleteCallbackCount,
        1,
        reason: 'The second Backspace must invoke the page owner exactly once.',
      );
      expect(
        deleteCallbackSawLiveEmbed,
        isTrue,
        reason: 'The page owner must see the live embed before updating attachment metadata.',
      );
      expect(
        deleteCallbackSawAttachmentMetadata,
        isTrue,
        reason: 'The live embed must retain its attachment ID until the owner handles deletion.',
      );
      expect(state.controller.selection.isCollapsed, isTrue);
      expect(state.embeddedBlockById('image-block-1'), isNull);
      expect(
        state.snapshotBlocks().map((block) => block.id),
        isNot(contains('image-block-1')),
      );
    },
  );
}
