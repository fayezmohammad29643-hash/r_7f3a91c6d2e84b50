/// خدمة وتنسيقات الأرقام الموحدة للتطبيق بالكامل
/// تضمن عرض الأرقام بتنسيق ثابت (عربي: ١٢٣ أو إنجليزي: 123) عبر كامل الشاشات والميزات
class NumberFormatterService {
  static const Map<String, String> _westernToArabicMap = {
    '0': '٠',
    '1': '١',
    '2': '٢',
    '3': '٣',
    '4': '٤',
    '5': '٥',
    '6': '٦',
    '7': '٧',
    '8': '٨',
    '9': '٩',
  };

  static const Map<String, String> _arabicToWesternMap = {
    '٠': '0',
    '١': '1',
    '٢': '2',
    '٣': '3',
    '٤': '4',
    '٥': '5',
    '٦': '6',
    '٧': '7',
    '٨': '8',
    '٩': '9',
  };

  /// تحويل أي نص أو رقم إلى النوع المختار (isArabicDigits = true للأرقام العربية المشرقية)
  static String format(dynamic input, {required bool isArabicDigits}) {
    if (input == null) return '';
    final String text = input.toString();

    if (isArabicDigits) {
      // تحويل إلى الأرقام العربية (١، ٢، ٣...)
      return text.split('').map((char) => _westernToArabicMap[char] ?? char).join();
    } else {
      // تحويل إلى الأرقام الإنجليزية/الغربية (1, 2, 3...)
      return text.split('').map((char) => _arabicToWesternMap[char] ?? char).join();
    }
  }

  /// تنسيق الوقت مع إضافة الصفر عند الحاجة (مثال: 05:04 أو ٠٥:٠٤)
  static String formatTwoDigits(int number, {required bool isArabicDigits}) {
    final String padded = number.toString().padLeft(2, '0');
    return format(padded, isArabicDigits: isArabicDigits);
  }

  /// تنسيق عداد الوقت بتنسيق دقيق HH:mm:ss أو mm:ss
  static String formatDuration(Duration duration, {required bool isArabicDigits}) {
    final int hours = duration.inHours;
    final int minutes = duration.inMinutes.remainder(60);
    final int seconds = duration.inSeconds.remainder(60);

    final String hStr = hours.toString().padLeft(2, '0');
    final String mStr = minutes.toString().padLeft(2, '0');
    final String sStr = seconds.toString().padLeft(2, '0');

    final String raw = hours > 0 ? '$hStr:$mStr:$sStr' : '$mStr:$sStr';
    return format(raw, isArabicDigits: isArabicDigits);
  }
}
