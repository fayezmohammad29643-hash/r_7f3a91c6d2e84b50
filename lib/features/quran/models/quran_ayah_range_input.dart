import '../../../core/services/number_formatter_service.dart';

/// Parses and formats verse numbers entered in the recitation range controls.
class QuranAyahRangeInput {
  const QuranAyahRangeInput._();

  static int? tryParse(String value) {
    final westernDigits = NumberFormatterService.format(
      value.trim(),
      isArabicDigits: false,
    );
    return int.tryParse(westernDigits);
  }

  static int normalize(
    String value, {
    required int fallback,
    required int maximum,
  }) {
    if (maximum < 1) {
      throw ArgumentError.value(maximum, 'maximum', 'Must be at least one.');
    }
    return (tryParse(value) ?? fallback).clamp(1, maximum).toInt();
  }

  static String format(
    int value, {
    required bool isArabicDigits,
  }) {
    return NumberFormatterService.format(
      value.toString(),
      isArabicDigits: isArabicDigits,
    );
  }
}
