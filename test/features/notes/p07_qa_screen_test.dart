import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/dev/p07_qa_screen.dart';

void main() {
  testWidgets(
    'P07 QA launcher exposes isolated repository and renderer suites',
    (tester) async {
      await tester.pumpWidget(const MaterialApp(home: P07QaHomeScreen()));

      expect(find.text('Observant P07 QA'), findsOneWidget);
      expect(find.text('تشغيل اختبارات SQLite وAutosave'), findsOneWidget);
      expect(find.text('اختبار تعطل WebView Renderer'), findsOneWidget);
      expect(
        find.text('اختبار تحطم العملية (Instrumentation)'),
        findsOneWidget,
      );
      expect(
        find.textContaining('لا يمكن لتطبيق Android أن يفرض Force Stop'),
        findsOneWidget,
      );
    },
  );
}
