import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/markdown/interactive/code/note_markdown_code_block_model.dart';
import 'package:observant/features/notes/markdown/interactive/code/note_markdown_editable_code_block.dart';
import 'package:observant/features/notes/markdown/note_markdown_ast.dart';

void main() {
  testWidgets('preview is read-only and delegates body editing', (
    tester,
  ) async {
    var bodyRequested = false;
    String? selectedLanguage;
    final model = NoteMarkdownCodeBlockModel.fromSourceMap(
      revision: 1,
      nodeStableId: 'code-1',
      nodeRange: const NoteMarkdownSourceRange(0, 25),
      blockRange: const NoteMarkdownSourceRange(0, 25),
      openingFenceLineRange: const NoteMarkdownSourceRange(0, 7),
      openingFenceTokenRange: const NoteMarkdownSourceRange(0, 3),
      infoStringRange: const NoteMarkdownSourceRange(3, 7),
      languageTokenRange: const NoteMarkdownSourceRange(3, 7),
      languageInsertionOffset: 3,
      contentRange: const NoteMarkdownSourceRange(8, 17),
      closingFenceLineRange: const NoteMarkdownSourceRange(18, 21),
      closingFenceTokenRange: const NoteMarkdownSourceRange(18, 21),
      fenceCharacter: '`',
      fenceLength: 3,
      openingIndentation: '',
      rawInfoString: 'dart',
      language: 'dart',
      sourceSnapshot: '```dart\nprint(1);\n```',
      contentSnapshot: 'print(1);\n',
      lineEnding: '\n',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NoteMarkdownEditableCodeBlock(
            model: model,
            onEditBody: () => bodyRequested = true,
            onChangeLanguage: (value) => selectedLanguage = value,
          ),
        ),
      ),
    );

    expect(find.byType(TextField), findsNothing);
    expect(find.byType(SelectableText), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('edit-code-block')));
    await tester.tap(find.byKey(const ValueKey('edit-code-language')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Python'));
    expect(bodyRequested, isTrue);
    expect(selectedLanguage, 'python');
  });

  testWidgets('copy action copies only the exact code body', (tester) async {
    String? copied;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String;
          }
          return null;
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    final model = NoteMarkdownCodeBlockModel.fromSourceMap(
      revision: 1,
      nodeStableId: 'copy-test',
      nodeRange: const NoteMarkdownSourceRange(0, 23),
      blockRange: const NoteMarkdownSourceRange(0, 23),
      openingFenceLineRange: const NoteMarkdownSourceRange(0, 7),
      openingFenceTokenRange: const NoteMarkdownSourceRange(0, 3),
      infoStringRange: const NoteMarkdownSourceRange(3, 7),
      languageTokenRange: const NoteMarkdownSourceRange(3, 7),
      languageInsertionOffset: 3,
      contentRange: const NoteMarkdownSourceRange(8, 15),
      closingFenceLineRange: const NoteMarkdownSourceRange(16, 19),
      closingFenceTokenRange: const NoteMarkdownSourceRange(16, 19),
      fenceCharacter: '`',
      fenceLength: 3,
      openingIndentation: '',
      rawInfoString: 'dart',
      language: 'dart',
      sourceSnapshot: '```dart\nabc\n```',
      contentSnapshot: 'abc\n',
      lineEnding: '\n',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NoteMarkdownEditableCodeBlock(
            model: model,
            onEditBody: () {},
            onChangeLanguage: (_) {},
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('copy-code-block')));
    await tester.pump();
    expect(copied, 'abc\n');
  });
}
