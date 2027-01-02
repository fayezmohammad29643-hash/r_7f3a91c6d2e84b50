import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/quran/widgets/quran_repeat_stepper.dart';

void main() {
  Widget buildHarness({
    required int value,
    required bool isArabicDigits,
    required ValueChanged<int> onChanged,
    bool labelAbove = false,
    bool compact = false,
    bool labelOnDarkBackground = false,
  }) {
    var currentValue = value;

    return MaterialApp(
      home: Scaffold(
        body: Center(
          child: StatefulBuilder(
            builder: (context, setState) => QuranRepeatStepper(
              label: 'Verse repeat',
              value: currentValue,
              isArabicDigits: isArabicDigits,
              labelAbove: labelAbove,
              compact: compact,
              labelOnDarkBackground: labelOnDarkBackground,
              onChanged: (nextValue) {
                onChanged(nextValue);
                setState(() => currentValue = nextValue);
              },
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('repeat value can be edited with the numeric keyboard', (tester) async {
    final values = <int>[];
    await tester.pumpWidget(buildHarness(
      value: 2,
      isArabicDigits: false,
      onChanged: values.add,
    ));

    await tester.tap(find.byType(TextField));
    await tester.enterText(find.byType(TextField), '7');
    await tester.pump();

    expect(values, contains(7));
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, '7');
  });

  testWidgets('compact range label is stacked above its numeric control', (tester) async {
    await tester.pumpWidget(buildHarness(
      value: 3,
      isArabicDigits: false,
      labelAbove: true,
      compact: true,
      onChanged: (_) {},
    ));

    final label = tester.getTopLeft(find.text('Verse repeat'));
    final field = tester.getTopLeft(find.byType(TextField));
    expect(label.dy, lessThan(field.dy));
    expect(find.byTooltip('Increase repeat'), findsOneWidget);
    expect(find.byTooltip('Decrease repeat'), findsOneWidget);
  });

  testWidgets('compact labels stay above the controls on a light range surface', (tester) async {
    await tester.pumpWidget(buildHarness(
      value: 3,
      isArabicDigits: false,
      labelAbove: true,
      compact: true,
      onChanged: (_) {},
    ));

    final label = tester.getTopLeft(find.text('Verse repeat'));
    final decreaseButton = find.byTooltip('Decrease repeat');
    final increaseButton = find.byTooltip('Increase repeat');
    final control = tester.getTopLeft(decreaseButton);
    expect(label.dy, lessThan(control.dy));
    expect(
      tester.widget<Text>(find.text('Verse repeat')).style?.fontSize,
      10.5,
    );
    expect(tester.getSize(decreaseButton).width, 40);
    expect(tester.getSize(increaseButton).width, 40);
  });

  testWidgets('inverse label colors can be enabled for the dark capsule', (tester) async {
    await tester.pumpWidget(buildHarness(
      value: 3,
      isArabicDigits: false,
      labelAbove: true,
      compact: true,
      labelOnDarkBackground: true,
      onChanged: (_) {},
    ));

    final label = tester.widget<Text>(find.text('Verse repeat'));
    expect(label.style?.color, Colors.white);
  });

  testWidgets('repeat value is clamped to the supported maximum', (tester) async {
    final values = <int>[];
    await tester.pumpWidget(buildHarness(
      value: 2,
      isArabicDigits: false,
      onChanged: values.add,
    ));

    await tester.tap(find.byType(TextField));
    await tester.enterText(find.byType(TextField), '35');
    await tester.pump();

    expect(values.last, 20);
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, '20');
  });

  testWidgets('Arabic-Indic digits are accepted and parsed', (tester) async {
    final values = <int>[];
    await tester.pumpWidget(buildHarness(
      value: 2,
      isArabicDigits: true,
      onChanged: values.add,
    ));

    await tester.tap(find.byType(TextField));
    await tester.enterText(find.byType(TextField), '٧');
    await tester.pump();

    expect(values, contains(7));
  });

  testWidgets('increment and decrement controls preserve their bounds', (tester) async {
    final values = <int>[];
    await tester.pumpWidget(buildHarness(
      value: 2,
      isArabicDigits: false,
      onChanged: values.add,
    ));

    await tester.tap(find.byTooltip('Increase repeat'));
    await tester.pump();
    expect(values.last, 3);

    await tester.tap(find.byTooltip('Decrease repeat'));
    await tester.pump();
    expect(values.last, 2);
  });
}
