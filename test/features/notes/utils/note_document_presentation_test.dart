import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/utils/note_document_presentation.dart';

void main() {
  group('NoteDocumentPresentation', () {
    test('provides the shared heading scale and line metrics', () {
      expect(
        NoteDocumentPresentation.headingFontSizes,
        const <double>[34, 30, 24, 20, 18, 16],
      );
      expect(NoteDocumentPresentation.headingFontSize(1), 34);
      expect(NoteDocumentPresentation.headingFontSize(6), 16);
      expect(NoteDocumentPresentation.headingFontSize(0), 34);
      expect(NoteDocumentPresentation.headingFontSize(99), 16);
      expect(NoteDocumentPresentation.headingLineHeight, 1.25);
      expect(NoteDocumentPresentation.bodyLineHeight, 1.65);
      expect(NoteDocumentPresentation.highlightColor.toARGB32(), 0xFFFFF2A8);
    });
  });
}
