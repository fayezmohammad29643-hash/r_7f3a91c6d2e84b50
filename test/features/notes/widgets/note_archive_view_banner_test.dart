import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/widgets/note_archive_view_banner.dart';

Widget _host({
  required VoidCallback onClose,
  bool isArabic = false,
}) {
  return MaterialApp(
    home: Scaffold(
      body: Align(
        alignment: Alignment.topCenter,
        child: NoteArchiveViewBanner(
          isArabic: isArabic,
          label: isArabic ? 'الأقسام المؤرشفة' : 'Archived sections',
          onClose: onClose,
        ),
      ),
    ),
  );
}

void main() {
  group('NoteArchiveViewBanner', () {
    testWidgets('an upward swipe hides the archive', (tester) async {
      var closeCount = 0;
      await tester.pumpWidget(_host(onClose: () => closeCount++));

      await tester.drag(
        find.byType(NoteArchiveViewBanner),
        const Offset(0, -48),
      );
      await tester.pumpAndSettle();

      expect(closeCount, 1);
    });

    testWidgets('a downward swipe keeps the archive visible', (tester) async {
      var closeCount = 0;
      await tester.pumpWidget(_host(onClose: () => closeCount++));

      await tester.drag(
        find.byType(NoteArchiveViewBanner),
        const Offset(0, 48),
      );
      await tester.pumpAndSettle();

      expect(closeCount, 0);
    });

    testWidgets('a horizontal swipe does not dismiss the archive', (tester) async {
      var closeCount = 0;
      await tester.pumpWidget(_host(onClose: () => closeCount++));

      await tester.drag(
        find.byType(NoteArchiveViewBanner),
        const Offset(80, 0),
      );
      await tester.pumpAndSettle();

      expect(closeCount, 0);
    });

    testWidgets('the archive header does not display an archive icon', (tester) async {
      await tester.pumpWidget(_host(onClose: () {}));

      expect(find.byIcon(Icons.archive_outlined), findsNothing);
      expect(find.byIcon(Icons.keyboard_arrow_up_rounded), findsOneWidget);
    });

  });
}
