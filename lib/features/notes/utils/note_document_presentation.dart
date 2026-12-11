import 'package:flutter/material.dart';

/// Shared typography and inline-format values for note views.
///
/// Quill Live Preview and Reading View use different renderers. Keeping their
/// visual tokens together prevents a formatting change in one mode from
/// silently drifting away from the other.
class NoteDocumentPresentation {
  NoteDocumentPresentation._();

  static const List<double> headingFontSizes = <double>[
    34,
    30,
    24,
    20,
    18,
    16,
  ];

  static const double headingLineHeight = 1.25;
  static const double bodyLineHeight = 1.65;
  static const Color highlightColor = Color(0xFFFFF2A8);

  static double headingFontSize(int level) =>
      headingFontSizes[(level.clamp(1, 6)).toInt() - 1];
}
