import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/markdown/editor/note_markdown_decorations.dart';
import 'package:observant/features/notes/markdown/note_markdown_engine.dart';
import 'package:observant/features/notes/widgets/note_markdown_live_editor.dart';

void main() {
  testWidgets(
    'one persistent editing field edits the complete source document',
    (tester) async {
      const source = '# العنوان\n\nStart English مرحبا\n\nSecond paragraph';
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
      expect(find.byType(TextField), findsOneWidget);
      final controller = tester.widget<TextField>(field).controller!;
      expect(controller.text, source);
      expect(controller.selection.extentOffset, source.indexOf('English'));

      const updated = '# العنوان\n\nUpdated English مرحبا\n\nSecond paragraph';
      await tester.enterText(field, updated);
      await tester.pump();

      expect(emitted, isNotNull);
      expect(emitted!.text, updated);
      expect(emitted!.selection.extentOffset, updated.length);
      expect(tester.widget<TextField>(field).controller, same(controller));
      expect(undoCalls, 0);
      expect(redoCalls, 0);
    },
  );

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
    final controller = tester.widget<TextField>(field).controller!;
    final originalText = controller.text;

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyZ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyZ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();

    expect(undoCalls, 1);
    expect(controller.text, originalText);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyZ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyZ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();

    expect(redoCalls, 1);
    expect(controller.text, originalText);
  });

  testWidgets('external document replacement keeps the editing controller', (
    tester,
  ) async {
    const original = '# Original\n\nFirst\n\nSecond';
    const replacement = '# Restored\n\nOne\n\nTwo';
    final focusNode = FocusNode();
    var source = original;
    var selection = TextSelection.collapsed(offset: original.length);

    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      focusNode.dispose();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) => Scaffold(
            body: NoteMarkdownLiveEditor(
              source: source,
              selection: selection,
              focusNode: focusNode,
              inputFormatters: const [],
              onUndo: () {},
              onRedo: () {},
              onChanged: (_) {},
            ),
            floatingActionButton: FloatingActionButton(
              onPressed: () => setState(() {
                source = replacement;
                selection = TextSelection.collapsed(offset: replacement.length);
              }),
              child: const Icon(Icons.restore),
            ),
          ),
        ),
      ),
    );

    final field = find.byKey(
      const ValueKey<String>('note-markdown-content-field'),
    );
    final controller = tester.widget<TextField>(field).controller!;
    expect(controller.text, original);

    await tester.tap(find.byIcon(Icons.restore));
    await tester.pump();

    expect(controller.text, replacement);
    expect(tester.widget<TextField>(field).controller, same(controller));
    expect(controller.selection.extentOffset, replacement.length);
  });

  testWidgets(
    'maps Arabic selection and IME composition through the live TextField',
    (tester) async {
      const source = '**مرحبا** mixed English\nsecond *سطر*';
      final document = const NoteMarkdownEngine().parse(source);
      final decorations = NoteMarkdownDecorations.fromDocument(document);
      final sourceCaret = source.indexOf('mixed') + 2;
      final focusNode = FocusNode();
      TextEditingValue? emitted;

      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        focusNode.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: NoteMarkdownLiveEditor(
              source: source,
              selection: TextSelection.collapsed(offset: sourceCaret),
              focusNode: focusNode,
              inputFormatters: const [],
              document: document,
              decorations: decorations,
              onUndo: () {},
              onRedo: () {},
              onChanged: (value) => emitted = value,
            ),
          ),
        ),
      );

      final field = find.byKey(
        const ValueKey<String>('note-markdown-content-field'),
      );
      final controller = tester.widget<TextField>(field).controller!;
      expect(
        tester.widget<TextField>(field).textDirection,
        TextDirection.rtl,
      );
      expect(tester.widget<TextField>(field).autocorrect, isTrue);
      expect(controller.text, 'مرحبا mixed English\nsecond سطر');

      final displayStart = controller.text.indexOf('mixed');
      final nextDisplayText = controller.text.replaceRange(
        displayStart,
        displayStart + 'mixed'.length,
        'مرحبا',
      );
      controller.value = TextEditingValue(
        text: nextDisplayText,
        selection: TextSelection.collapsed(
          offset: displayStart + 'مرحبا'.length,
        ),
        composing: TextRange(
          start: displayStart,
          end: displayStart + 'مرحبا'.length,
        ),
      );
      await tester.pump();

      const expectedSource = '**مرحبا** مرحبا English\nsecond *سطر*';
      final composedWordStart = expectedSource.indexOf('مرحبا', 3);
      expect(emitted, isNotNull);
      expect(emitted!.text, expectedSource);
      expect(
        emitted!.selection.extentOffset,
        composedWordStart + 'مرحبا'.length,
      );
      expect(
        emitted!.composing,
        TextRange(
          start: composedWordStart,
          end: composedWordStart + 'مرحبا'.length,
        ),
      );
    },
  );

  testWidgets(
    'keeps the source caret stable when Decorations hide and reveal syntax',
    (tester) async {
      const source = 'A **bold** word';
      final document = const NoteMarkdownEngine().parse(source);
      final decorations = NoteMarkdownDecorations.fromDocument(document);
      final focusNode = FocusNode();
      var selection = const TextSelection.collapsed(offset: 0);

      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        focusNode.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) => Scaffold(
              body: Column(
                children: [
                  Expanded(
                    child: NoteMarkdownLiveEditor(
                      source: source,
                      selection: selection,
                      focusNode: focusNode,
                      inputFormatters: const [],
                      document: document,
                      decorations: decorations,
                      onUndo: () {},
                      onRedo: () {},
                      onChanged: (_) {},
                    ),
                  ),
                  TextButton(
                    key: const ValueKey<String>('move-caret-inside-format'),
                    onPressed: () => setState(() {
                      selection = TextSelection.collapsed(
                        offset: source.indexOf('bold') + 2,
                      );
                    }),
                    child: const Text('Inside'),
                  ),
                  TextButton(
                    key: const ValueKey<String>('move-caret-outside-format'),
                    onPressed: () => setState(() {
                      selection = TextSelection.collapsed(
                        offset: source.indexOf('word'),
                      );
                    }),
                    child: const Text('Outside'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      final field = find.byKey(
        const ValueKey<String>('note-markdown-content-field'),
      );
      final controller = tester.widget<TextField>(field).controller!;
      expect(controller.text, 'A bold word');
      expect(controller.selection.extentOffset, 0);

      await tester.tap(
        find.byKey(const ValueKey<String>('move-caret-inside-format')),
      );
      await tester.pump();

      expect(tester.widget<TextField>(field).controller, same(controller));
      expect(controller.text, source);
      expect(controller.selection.extentOffset, source.indexOf('bold') + 2);

      await tester.tap(
        find.byKey(const ValueKey<String>('move-caret-outside-format')),
      );
      await tester.pump();

      expect(tester.widget<TextField>(field).controller, same(controller));
      expect(controller.text, 'A bold word');
      expect(
        controller.selection.extentOffset,
        source.indexOf('word') - 4,
      );
    },
  );
}
