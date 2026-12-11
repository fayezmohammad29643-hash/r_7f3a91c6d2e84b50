import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/widgets/note_page_list_metadata.dart';

Future<void> _pumpMetadata(
  WidgetTester tester, {
  required TextDirection direction,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(
            key: const ValueKey('metadata-bounds'),
            width: 280,
            height: 54,
            child: Directionality(
              textDirection: direction,
              child: NotePageListMetadata(
                isPinned: true,
                dateLabel: 'Sunday 6',
                isArabic: direction == TextDirection.rtl,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  group('NotePageListMetadata', () {
    testWidgets('positions the pin and date at the trailing edge in LTR', (tester) async {
      await _pumpMetadata(tester, direction: TextDirection.ltr);

      final bounds = tester.getRect(find.byKey(const ValueKey('metadata-bounds')));
      final pin = tester.getCenter(find.byIcon(Icons.push_pin_rounded));
      final date = tester.getCenter(find.text('Sunday 6'));

      expect(pin.dx, greaterThan(bounds.center.dx));
      expect(date.dx, greaterThan(bounds.center.dx));
      expect(tester.widget<Icon>(find.byIcon(Icons.push_pin_rounded)).size, 10);
      expect(tester.widget<Text>(find.text('Sunday 6')).style?.fontSize, 9);
    });

    testWidgets('positions the pin and date at the trailing edge in RTL', (tester) async {
      await _pumpMetadata(tester, direction: TextDirection.rtl);

      final bounds = tester.getRect(find.byKey(const ValueKey('metadata-bounds')));
      final pin = tester.getCenter(find.byIcon(Icons.push_pin_rounded));
      final date = tester.getCenter(find.text('Sunday 6'));

      expect(pin.dx, lessThan(bounds.center.dx));
      expect(date.dx, lessThan(bounds.center.dx));
      expect(tester.widget<Icon>(find.byIcon(Icons.push_pin_rounded)).size, 10);
      expect(tester.widget<Text>(find.text('Sunday 6')).style?.fontSize, 9);
    });

    testWidgets('does not render a pin for an unpinned note', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 280,
              height: 54,
              child: NotePageListMetadata(
                isPinned: false,
                dateLabel: 'Sunday 6',
                isArabic: false,
              ),
            ),
          ),
        ),
      );

      expect(find.byIcon(Icons.push_pin_rounded), findsNothing);
      expect(find.text('Sunday 6'), findsOneWidget);
    });
  });
}
