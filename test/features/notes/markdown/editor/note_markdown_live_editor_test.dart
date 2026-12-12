import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/widgets/note_markdown_live_editor.dart';

void main() {
  testWidgets('active block edits are emitted in complete source coordinates', (
    tester,
  ) async {
    const source = 'العنوان\n\nStart English مرحبا';
    final focusNode = FocusNode();
    TextEditingValue? emitted;
    var undoCalls = 0;
    var redoCalls = 0;

    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      focusNode.dispose();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NoteMarkdownLiveEditor(
            source: source,
            selection: TextSelection.collapsed(
              offset: source.indexOf('English'),
            ),
            focusNode: focusNode,
            inputFormatters: const [],
            onUndo: () => undoCalls++,
            onRedo: () => redoCalls++,
            onChanged: (value) => emitted = value,
          ),
        ),
      ),
    );

    final field = find.byKey(
      const ValueKey<String>('note-markdown-content-field'),
    );
    expect(field, findsOneWidget);
    expect(
      tester.widget<TextField>(field).controller!.text,
      'Start English مرحبا',
    );

    await tester.enterText(field, 'Updated English مرحبا');
    await tester.pump();

    const updated = 'العنوان\n\nUpdated English مرحبا';
    expect(emitted, isNotNull);
    expect(emitted!.text, updated);
    expect(emitted!.selection.extentOffset, updated.length);
    expect(undoCalls, 0);
    expect(redoCalls, 0);
  });

  testWidgets('keyboard undo and redo use the document history callbacks', (
    tester,
  ) async {
    const source = '# Title\n\nBody';
    final focusNode = FocusNode();
    var undoCalls = 0;
    var redoCalls = 0;

    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      focusNode.dispose();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NoteMarkdownLiveEditor(
            source: source,
            selection: TextSelection.collapsed(offset: source.length),
            focusNode: focusNode,
            inputFormatters: const [],
            onUndo: () => undoCalls++,
            onRedo: () => redoCalls++,
            onChanged: (_) {},
          ),
        ),
      ),
    );

    final field = find.byKey(
      const ValueKey<String>('note-markdown-content-field'),
    );
    await tester.tap(field);
    await tester.pump();
    final localController = tester.widget<TextField>(field).controller!;
    final originalText = localController.text;

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyZ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyZ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();

    expect(undoCalls, 1);
    expect(localController.text, originalText);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyZ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyZ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();

    expect(redoCalls, 1);
    expect(localController.text, originalText);
  });
}
