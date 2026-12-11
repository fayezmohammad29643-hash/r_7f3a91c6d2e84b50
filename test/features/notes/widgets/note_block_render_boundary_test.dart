import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/widgets/note_quill_embed_builders.dart';

void main() {
  testWidgets('uses the persistent block ID as its render key', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: NoteBlockRenderBoundary(
          key: ValueKey<String>('note-block-render-image-block-1'),
          blockId: 'image-block-1',
          isolatePaint: true,
          child: Center(
            child: SizedBox(
              key: ValueKey<String>('geometry-probe'),
              width: 80,
              height: 40,
            ),
          ),
        ),
      ),
    );

    final boundary = find.byKey(
      const ValueKey<String>('note-block-render-image-block-1'),
    );
    expect(boundary, findsOneWidget);
    expect(
      find.descendant(
        of: boundary,
        matching: find.byType(RepaintBoundary),
      ),
      findsOneWidget,
    );
    expect(
      tester.getSize(find.byKey(const ValueKey<String>('geometry-probe'))),
      const Size(80, 40),
    );
  });

  testWidgets('does not add a repaint layer for lightweight embeds', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: NoteBlockRenderBoundary(
          key: ValueKey<String>('note-block-render-link-block-1'),
          blockId: 'link-block-1',
          child: SizedBox(width: 64, height: 24),
        ),
      ),
    );

    final boundary = find.byKey(
      const ValueKey<String>('note-block-render-link-block-1'),
    );
    expect(boundary, findsOneWidget);
    expect(
      find.descendant(
        of: boundary,
        matching: find.byType(RepaintBoundary),
      ),
      findsNothing,
    );
  });

  testWidgets('keeps state attached to a block when sibling order changes',
      (tester) async {
    await tester.pumpWidget(const _BoundaryOrderHarness());

    await tester.tap(find.text('A:0'));
    await tester.pump();
    expect(find.text('A:1'), findsOneWidget);

    await tester.tap(find.text('Reverse'));
    await tester.pump();

    expect(find.text('A:1'), findsOneWidget);
    expect(find.text('B:0'), findsOneWidget);
  });
}

class _BoundaryOrderHarness extends StatefulWidget {
  const _BoundaryOrderHarness();

  @override
  State<_BoundaryOrderHarness> createState() => _BoundaryOrderHarnessState();
}

class _BoundaryOrderHarnessState extends State<_BoundaryOrderHarness> {
  bool _reversed = false;

  @override
  Widget build(BuildContext context) {
    final ids = _reversed ? const ['B', 'A'] : const ['A', 'B'];
    return MaterialApp(
      home: Scaffold(
        body: Column(
          children: [
            TextButton(
              onPressed: () => setState(() => _reversed = !_reversed),
              child: const Text('Reverse'),
            ),
            for (final id in ids)
              NoteBlockRenderBoundary(
                key: ValueKey<String>('note-block-render-block-$id'),
                blockId: 'block-$id',
                child: _StatefulBlockProbe(label: id),
              ),
          ],
        ),
      ),
    );
  }
}

class _StatefulBlockProbe extends StatefulWidget {
  const _StatefulBlockProbe({required this.label});

  final String label;

  @override
  State<_StatefulBlockProbe> createState() => _StatefulBlockProbeState();
}

class _StatefulBlockProbeState extends State<_StatefulBlockProbe> {
  int _count = 0;

  @override
  Widget build(BuildContext context) {
    return TextButton(
      onPressed: () => setState(() => _count++),
      child: Text('${widget.label}:$_count'),
    );
  }
}
