import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/utils/note_mode_scroll_progress.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('restores the same normalized position in a differently sized view', (tester) async {
    final sourceController = ScrollController();
    final targetController = ScrollController();

    await tester.pumpWidget(MaterialApp(
      home: SizedBox(
        height: 220,
        child: ListView.builder(
          controller: sourceController,
          itemExtent: 24,
          itemCount: 80,
          itemBuilder: (_, index) => Text('Source $index'),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    sourceController.jumpTo(sourceController.position.maxScrollExtent * .4);

    final progress = NoteModeScrollProgress.capture(sourceController);
    expect(progress, isNotNull);
    expect(progress!.fraction, closeTo(.4, .01));

    await tester.pumpWidget(MaterialApp(
      home: SizedBox(
        height: 320,
        child: ListView.builder(
          controller: targetController,
          itemExtent: 42,
          itemCount: 120,
          itemBuilder: (_, index) => Text('Target $index'),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    progress.restore(targetController);

    final restoredFraction = targetController.offset /
        targetController.position.maxScrollExtent;
    expect(restoredFraction, closeTo(.4, .01));

    await tester.pumpWidget(const SizedBox.shrink());
    sourceController.dispose();
    targetController.dispose();
  });

  testWidgets('captures zero progress for a non-scrollable view', (tester) async {
    final controller = ScrollController();
    await tester.pumpWidget(MaterialApp(
      home: SizedBox(
        height: 300,
        child: ListView(
          controller: controller,
          children: const [Text('One item')],
        ),
      ),
    ));
    await tester.pumpAndSettle();

    final progress = NoteModeScrollProgress.capture(controller);
    expect(progress, isNotNull);
    expect(progress!.fraction, 0);

    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
  });
}
