import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:observant/features/notes/editor/host/note_editor_presentation.dart';

void main() {
  testWidgets(
    'maps Flutter theme, locale, text scale, safe area and IME metrics',
    (tester) async {
      late NoteEditorPresentation presentation;

      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('ar'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          theme: ThemeData.dark(),
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(380, 820),
              devicePixelRatio: 2.5,
              textScaler: TextScaler.linear(1.5),
              viewPadding: EdgeInsets.only(top: 24, bottom: 30),
              viewInsets: EdgeInsets.only(bottom: 276),
            ),
            child: const Directionality(
              textDirection: TextDirection.rtl,
              child: _PresentationCapture(),
            ),
          ),
        ),
      );
      await tester.pump();

      presentation = _PresentationCapture.latest!;
      expect(presentation.isValid, isTrue);
      expect(presentation.brightness, 'dark');
      expect(presentation.languageTag, 'ar');
      expect(presentation.fallbackDirection, 'rtl');
      expect(presentation.fontSize, 24);
      expect(presentation.viewportWidth, 380);
      expect(presentation.viewportHeight, 820);
      expect(presentation.devicePixelRatio, 2.5);
      expect(presentation.safeAreaTop, 24);
      expect(presentation.safeAreaBottom, 30);
      expect(presentation.keyboardInsetBottom, 276);
      expect(presentation.keyboardVisible, isTrue);

      final json = presentation.toJson();
      expect(
        json.keys,
        containsAll([
          'brightness',
          'languageTag',
          'fallbackDirection',
          'fontSize',
          'surface',
          'foreground',
          'viewportWidth',
          'viewportHeight',
          'keyboardInsetBottom',
          'keyboardVisible',
        ]),
      );
      expect(json.length, 23);
      expect(json['surface'], matches(RegExp(r'^#[0-9A-Fa-f]{6}$')));
    },
  );

  testWidgets('clamps presentation inputs to the documented UI bounds', (
    tester,
  ) async {
    late NoteEditorPresentation presentation;
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(6000, 9000),
            devicePixelRatio: 12,
            textScaler: TextScaler.linear(4),
          ),
          child: Builder(
            builder: (context) {
              presentation = NoteEditorPresentation.fromContext(
                context,
                viewportWidth: 6000,
                viewportHeight: 9000,
              );
              return const SizedBox.shrink();
            },
          ),
        ),
      ),
    );

    expect(presentation.viewportWidth, 4096);
    expect(presentation.viewportHeight, 8192);
    expect(presentation.devicePixelRatio, 8);
    expect(presentation.fontSize, 64);
    expect(presentation.isValid, isTrue);
  });
}

class _PresentationCapture extends StatelessWidget {
  const _PresentationCapture();

  static NoteEditorPresentation? latest;

  @override
  Widget build(BuildContext context) {
    latest = NoteEditorPresentation.fromContext(context);
    return const SizedBox.shrink();
  }
}
