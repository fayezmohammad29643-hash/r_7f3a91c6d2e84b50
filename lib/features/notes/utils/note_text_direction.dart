import 'package:flutter/material.dart';

/// The base direction policy saved with a text block.
///
/// `automatic` follows the first strong character. Explicit directions are
/// useful for short fragments such as URLs, identifiers, and mixed-script
/// headings whose intended visual order is not obvious from their first word.
enum NoteTextDirectionPreference {
  automatic,
  leftToRight,
  rightToLeft,
}

NoteTextDirectionPreference noteTextDirectionPreferenceFromValue(Object? value) {
  return switch (value?.toString().toLowerCase()) {
    'ltr' || 'left_to_right' => NoteTextDirectionPreference.leftToRight,
    'rtl' || 'right_to_left' => NoteTextDirectionPreference.rightToLeft,
    _ => NoteTextDirectionPreference.automatic,
  };
}

String noteTextDirectionPreferenceToValue(NoteTextDirectionPreference value) {
  return switch (value) {
    NoteTextDirectionPreference.automatic => 'auto',
    NoteTextDirectionPreference.leftToRight => 'ltr',
    NoteTextDirectionPreference.rightToLeft => 'rtl',
  };
}

/// Resolves a block's base direction using its first strong script character.
///
/// Digits, whitespace, punctuation, emoji, and bidi formatting controls are
/// neutral for this purpose. Mixed Arabic/Latin content is still laid out by
/// Flutter's Unicode bidirectional algorithm after the base direction is set.
TextDirection resolveNoteTextDirection(
  String text, {
  TextDirection fallback = TextDirection.ltr,
  NoteTextDirectionPreference preference = NoteTextDirectionPreference.automatic,
}) {
  switch (preference) {
    case NoteTextDirectionPreference.leftToRight:
      return TextDirection.ltr;
    case NoteTextDirectionPreference.rightToLeft:
      return TextDirection.rtl;
    case NoteTextDirectionPreference.automatic:
      break;
  }

  for (final rune in text.runes) {
    if (_isNeutralNumberOrControl(rune)) continue;
    if (_isRightToLeftStrong(rune)) return TextDirection.rtl;
    if (_isLeftToRightStrong(rune)) return TextDirection.ltr;
  }
  return fallback;
}

bool _isRightToLeftStrong(int rune) {
  return (rune >= 0x0590 && rune <= 0x05FF) || // Hebrew
      (rune >= 0x0600 && rune <= 0x08FF) || // Arabic and related scripts
      (rune >= 0xFB1D && rune <= 0xFDFF) || // Hebrew/Arabic presentation forms
      (rune >= 0xFE70 && rune <= 0xFEFF) || // Arabic presentation forms
      (rune >= 0x10800 && rune <= 0x10FFF) || // Historic RTL scripts
      (rune >= 0x1E800 && rune <= 0x1EEFF); // Historic/extended Arabic scripts
}

bool _isLeftToRightStrong(int rune) {
  return (rune >= 0x0041 && rune <= 0x005A) || // Latin uppercase
      (rune >= 0x0061 && rune <= 0x007A) || // Latin lowercase
      (rune >= 0x00C0 && rune <= 0x02E4) || // Latin extensions/IPA
      (rune >= 0x0370 && rune <= 0x052F) || // Greek and Cyrillic
      (rune >= 0x0531 && rune <= 0x0588) || // Armenian
      (rune >= 0x0900 && rune <= 0x1FFF) || // Indic and southeast Asian scripts
      (rune >= 0x2C00 && rune <= 0xD7FF) || // Historic, CJK, Hangul
      (rune >= 0xF900 && rune <= 0xFAFF) || // CJK compatibility ideographs
      (rune >= 0x20000 && rune <= 0x3134F); // CJK extensions
}

bool _isNeutralNumberOrControl(int rune) {
  return (rune >= 0x0030 && rune <= 0x0039) || // ASCII digits
      (rune >= 0x0660 && rune <= 0x0669) || // Arabic-Indic digits
      (rune >= 0x06F0 && rune <= 0x06F9) || // Eastern Arabic-Indic digits
      (rune >= 0x0966 && rune <= 0x096F) || // Devanagari digits
      (rune >= 0x0600 && rune <= 0x0605) || // Arabic number signs and format marks
      (rune >= 0x0609 && rune <= 0x060D) || // Arabic punctuation and separators
      (rune >= 0x061B && rune <= 0x061F) || // Arabic semicolon, question mark, and marks
      (rune >= 0x066A && rune <= 0x066D) || // Arabic percent and numeric separators
      (rune >= 0x05F3 && rune <= 0x05F4) || // Hebrew punctuation
      (rune >= 0x09E6 && rune <= 0x09EF) ||
      (rune >= 0x0A66 && rune <= 0x0A6F) ||
      (rune >= 0x0AE6 && rune <= 0x0AEF) ||
      (rune >= 0x0B66 && rune <= 0x0B6F) ||
      (rune >= 0x0BE6 && rune <= 0x0BEF) ||
      (rune >= 0x0C66 && rune <= 0x0C6F) ||
      (rune >= 0x0CE6 && rune <= 0x0CEF) ||
      (rune >= 0x0D66 && rune <= 0x0D6F) ||
      (rune >= 0x2000 && rune <= 0x206F) || // General punctuation and bidi controls
      (rune >= 0x20A0 && rune <= 0x20CF) || // Currency symbols
      (rune >= 0x1F000 && rune <= 0x1FAFF) || // Emoji and pictographs
      rune == 0x00D7 || rune == 0x00F7;
}
