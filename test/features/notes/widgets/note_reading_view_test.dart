import 'package:flutter/material.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/models/note_block.dart';
import 'package:observant/features/notes/widgets/note_reading_view.dart';

NoteBlock _block({
  required String id,
  required String type,
  Map<String, dynamic> data = const <String, dynamic>{},
  int order = 0,
}) {
  final now = DateTime(2026, 12, 1);
  return NoteBlock(
    id: id,
    pageId: 'page-1',
    type: type,
    data: data,
    orderIndex: order,
    createdAt: now,
    updatedAt: now,
  );
}

Widget _host(NoteReadingView child) => MaterialApp(
      theme: ThemeData(colorSchemeSeed: Colors.teal, useMaterial3: true),
      home: Scaffold(body: child),
    );

void main() {
  group('NoteReadingView', () {
    testWidgets('renders text, headings, tables, callouts and raw source independently of Quill', (tester) async {
      await tester.pumpWidget(_host(NoteReadingView(
        summary: 'A short note summary',
        blocks: [
          _block(id: 'heading', type: 'heading', data: const {'text': 'Reading title', 'level': 1}, order: 0),
          _block(id: 'paragraph', type: 'paragraph', data: const {'text': 'Readable content'}, order: 1),
          _block(id: 'table', type: 'table', data: const {'table_rows': [['Name', 'Value'], ['Alpha', '1']]}, order: 2),
          _block(id: 'callout', type: 'callout', data: const {'text': 'Important details', 'callout_type': 'warning'}, order: 3),
          _block(id: 'raw', type: 'markdown_source', data: const {'text': '**preserved raw**'}, order: 4),
        ],
      )));

      expect(find.text('A short note summary'), findsOneWidget);
      expect(find.text('Reading title'), findsOneWidget);
      expect(find.text('Readable content'), findsOneWidget);
      expect(find.text('Name'), findsOneWidget);
      expect(find.text('Value'), findsOneWidget);
      expect(find.text('Important details'), findsOneWidget);
      expect(find.text('**preserved raw**'), findsOneWidget);
    });


    testWidgets('preserves superscript, subscript, and combined strike/underline marks', (tester) async {
      await tester.pumpWidget(_host(NoteReadingView(
        blocks: [
          _block(
            id: 'inline-marks',
            type: 'paragraph',
            data: const {
              'text': 'x2 H2O mark',
              'marks': [
                {'start': 1, 'end': 2, 'script': 'super'},
                {'start': 4, 'end': 5, 'script': 'sub'},
                {'start': 7, 'end': 11, 'strikethrough': true, 'underline': true},
              ],
            },
          ),
        ],
      )));

      final richText = tester.widget<Text>(
        find.byKey(const ValueKey('note-reading-rich-text-inline-marks')),
      );
      final spans = (richText.textSpan as TextSpan).children!;
      expect(spans.whereType<WidgetSpan>(), hasLength(2));
      final markedSpan = spans.whereType<TextSpan>().firstWhere((span) => span.text == 'mark');
      final decoration = markedSpan.style?.decoration;
      expect(decoration?.contains(TextDecoration.lineThrough), isTrue);
      expect(decoration?.contains(TextDecoration.underline), isTrue);
    });

    testWidgets('uses the host scroll controller and Live Preview content insets', (tester) async {
      final scrollController = ScrollController();
      await tester.pumpWidget(_host(NoteReadingView(
        scrollController: scrollController,
        blocks: List.generate(
          36,
          (index) => _block(
            id: 'paragraph-$index',
            type: 'paragraph',
            order: index,
            data: {'text': 'A long note paragraph $index. ' * 8},
          ),
        ),
      )));
      await tester.pumpAndSettle();

      expect(scrollController.hasClients, isTrue);
      final listView = tester.widget<ListView>(find.byType(ListView).first);
      expect(
        listView.padding,
        const EdgeInsetsDirectional.fromSTEB(20, 20, 20, 32),
      );
      scrollController.jumpTo(180);
      expect(scrollController.offset, 180);

      await tester.pumpWidget(const SizedBox.shrink());
      scrollController.dispose();
    });

    testWidgets('keeps checklist controls disabled in read-only Preview', (tester) async {
      final task = _block(
        id: 'task-1',
        type: 'checklist',
        data: const {'text': 'Finish the reading view', 'checked': false},
      );

      await tester.pumpWidget(_host(NoteReadingView(blocks: [task])));

      final checkbox = tester.widget<Checkbox>(find.byType(Checkbox));
      expect(checkbox.value, isFalse);
      expect(checkbox.onChanged, isNull);
      await tester.tap(find.byType(Checkbox));
      await tester.pump();
      expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isFalse);
    });

    testWidgets('keeps footnote definitions in place and folds heading sections', (tester) async {
      await tester.pumpWidget(_host(NoteReadingView(
        blocks: [
          _block(id: 'h1', type: 'heading', data: const {'text': 'Main section', 'level': 1}, order: 0),
          _block(id: 'p1', type: 'paragraph', data: const {'text': 'Claim [^source] and inline ^[extra].'}, order: 1),
          _block(id: 'fn', type: 'footnote_definition', data: const {'footnote_id': 'source', 'text': 'Reference details'}, order: 2),
          _block(id: 'h2', type: 'heading', data: const {'text': 'Nested section', 'level': 2}, order: 3),
          _block(id: 'p2', type: 'paragraph', data: const {'text': 'Nested content'}, order: 4),
        ],
      )));

      expect(find.byType(ExpansionTile), findsAtLeastNWidgets(2));
      // Inline footnotes still use the compact footer; block definitions stay in flow.
      expect(find.text('Footnotes'), findsOneWidget);
      final reference = find.byKey(const ValueKey('note-reading-rich-text-fn'));
      final nested = find.byKey(const ValueKey('note-reading-rich-text-p2'));
      expect(reference, findsOneWidget);
      expect(nested, findsOneWidget);
      expect(tester.getTopLeft(reference).dy, lessThan(tester.getTopLeft(nested).dy));
      expect(find.text('extra'), findsOneWidget);
      expect(find.textContaining('Nested content'), findsOneWidget);
    });

    testWidgets('hides Obsidian comments in Reading View and warns on an unclosed comment', (tester) async {
      await tester.pumpWidget(_host(NoteReadingView(
        blocks: [
          _block(id: 'closed', type: 'markdown_source', data: const {'text': 'before %%secret%% after'}),
          _block(id: 'paragraph-comment', type: 'paragraph', data: const {'text': 'paragraph before %%private%% after'} , order: 1),
          _block(id: 'open', type: 'markdown_source', data: const {'text': 'visible %%hidden forever'}, order: 2),
        ],
      )));

      expect(find.textContaining('before'), findsWidgets);
      expect(find.textContaining('after'), findsWidgets);
      expect(find.textContaining('secret'), findsNothing);
      expect(find.textContaining('private'), findsNothing);
      expect(find.textContaining('paragraph before'), findsOneWidget);
      expect(find.textContaining('Unclosed Obsidian comment'), findsOneWidget);
      expect(find.textContaining('hidden forever'), findsNothing);
    });

    testWidgets('shows an unavailable-media placeholder instead of throwing', (tester) async {
      await tester.pumpWidget(_host(NoteReadingView(
        blocks: [
          _block(id: 'missing-image', type: 'image', data: const {'local_path': '/missing/photo.png'}),
          _block(id: 'missing-file', type: 'file', data: const {'local_path': '/missing/file.pdf', 'file_name': 'file.pdf'}, order: 1),
        ],
      )));
      await tester.pump();

      expect(find.textContaining('unavailable on this device'), findsWidgets);
    });

    testWidgets('keeps footnote definitions in document order with per-block direction', (tester) async {
      await tester.pumpWidget(_host(NoteReadingView(
        isArabic: true,
        blocks: [
          _block(id: 'intro', type: 'paragraph', data: const {'text': 'تمهيد[^source]'}, order: 0),
          _block(id: 'footnote-ar', type: 'footnote_definition', data: const {'footnote_id': 'source', 'text': 'نص الحاشية العربية'}, order: 1),
          _block(id: 'after', type: 'paragraph', data: const {'text': 'After the footnote'}, order: 2),
          _block(id: 'footnote-en', type: 'footnote_definition', data: const {'footnote_id': 'english', 'text': 'English footnote'}, order: 3),
        ],
      )));
      await tester.pumpAndSettle();

      final intro = find.byKey(const ValueKey('note-reading-rich-text-intro'));
      final arabic = find.byKey(const ValueKey('note-reading-rich-text-footnote-ar'));
      final after = find.byKey(const ValueKey('note-reading-rich-text-after'));
      final english = find.byKey(const ValueKey('note-reading-rich-text-footnote-en'));
      expect(intro, findsOneWidget);
      expect(arabic, findsOneWidget);
      expect(after, findsOneWidget);
      expect(english, findsOneWidget);
      expect(tester.getTopLeft(intro).dy, lessThan(tester.getTopLeft(arabic).dy));
      expect(tester.getTopLeft(arabic).dy, lessThan(tester.getTopLeft(after).dy));
      expect(tester.getTopLeft(after).dy, lessThan(tester.getTopLeft(english).dy));
      expect(tester.widget<Text>(arabic).textDirection, TextDirection.rtl);
      expect(tester.widget<Text>(english).textDirection, TextDirection.ltr);
    });

    testWidgets('renders callouts on a flat transparent surface with a semantic accent', (tester) async {
      await tester.pumpWidget(_host(NoteReadingView(
        blocks: [
          _block(
            id: 'flat-callout',
            type: 'callout',
            data: const {
              'text': 'Warning body',
              'callout_type': 'warning',
              'callout_title': 'Warning title',
            },
          ),
        ],
      )));
      await tester.pumpAndSettle();

      final title = find.text('Warning title');
      final root = find.ancestor(of: title, matching: find.byType(Container)).first;
      final decoration = tester.widget<Container>(root).decoration as BoxDecoration;
      expect(decoration.color, Colors.transparent);
      expect(decoration.border, isA<BorderDirectional>());
      expect(decoration.borderRadius, isNull);
      expect(find.byType(Card), findsNothing);
    });

    testWidgets('math uses normal text sizing rather than display sizing', (tester) async {
      await tester.pumpWidget(_host(NoteReadingView(
        blocks: [
          _block(
            id: 'math-body',
            type: 'math',
            data: const {'latex': r'\frac{a+b}{c}'},
          ),
        ],
      )));
      await tester.pumpAndSettle();

      final math = tester.widget<Math>(find.byType(Math).first);
      expect(math.mathStyle, MathStyle.text);
    });

  });
}
