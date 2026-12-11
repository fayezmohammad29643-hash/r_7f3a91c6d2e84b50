import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/editor/note_quill_document_codec.dart';
import 'package:observant/features/notes/widgets/note_unified_editor.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('pastes a Markdown table as an editable table embed', (tester) async {
    const clipboardText = '''
| الوقت | النشاط |
|-------|--------|
| 07:30 | الإفطار |
| 08:00 | الرياضة |
| 09:00 | الدراسة |
''';
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const nativeClipboardChannel = MethodChannel('observant/notes_clipboard');
    messenger.setMockMethodCallHandler(nativeClipboardChannel, (call) async {
      if (call.method == 'readClipboard') {
        return {
          'text': clipboardText,
          'html': null,
          'hasUri': false,
        };
      }
      return null;
    });
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.getData') return {'text': clipboardText};
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(nativeClipboardChannel, null);
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    });

    final editorKey = GlobalKey<NoteUnifiedEditorState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 600,
            child: NoteUnifiedEditor(
              key: editorKey,
              pageId: 'clipboard-page',
              blocks: const [],
              textDirection: TextDirection.rtl,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await editorKey.currentState!.pasteAtSelection();
    await tester.pumpAndSettle();

    final blocks = NoteQuillDocumentCodec.toNoteBlocks(
      editorKey.currentState!.controller.document,
      fallbackPageId: 'clipboard-page',
    );
    final table = blocks.singleWhere((block) => block.type == 'table');
    expect(table.data['table_rows'], [
      ['الوقت', 'النشاط'],
      ['07:30', 'الإفطار'],
      ['08:00', 'الرياضة'],
      ['09:00', 'الدراسة'],
    ]);
    expect(table.data['table_has_header'], isTrue);
  });
}
