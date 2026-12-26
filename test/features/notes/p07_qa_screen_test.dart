import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/dev/p07_qa_screen.dart';

void main() {
  testWidgets(
    'P07 QA launcher exposes repository and WebView renderer suites only',
    (tester) async {
      await tester.pumpWidget(const MaterialApp(home: P07QaHomeScreen()));

      expect(find.text('Observant P07 QA'), findsOneWidget);
      expect(find.text('تشغيل اختبارات SQLite وAutosave'), findsOneWidget);
      expect(find.text('اختبار تعطل WebView Renderer'), findsOneWidget);
      expect(find.text('اختبار تحطم العملية (Instrumentation)'), findsNothing);
      expect(find.textContaining('Force Stop'), findsNothing);
      expect(find.textContaining('Crash قبل Commit'), findsNothing);
      expect(find.textContaining('Crash بعد Commit'), findsNothing);
    },
  );
}
