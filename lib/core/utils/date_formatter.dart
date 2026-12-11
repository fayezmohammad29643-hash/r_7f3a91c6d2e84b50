import 'package:intl/intl.dart';
import 'package:hijri/hijri_calendar.dart';

/// دوال مساعدة لتنسيق الوقت والتقويم الهجري والميلادي
class DateFormatter {
  /// جلب التاريخ الهجري الحالي بتنسيق عربي كامل
  /// مثال: "15 رجب 1447 هـ"
  static String getFormattedHijriDate([DateTime? date]) {
    HijriCalendar.setLocal('ar');
    final targetDate = date ?? DateTime.now();
    final hijri = HijriCalendar.fromDate(targetDate);
    return '${hijri.hDay} ${hijri.longMonthName} ${hijri.hYear} هـ';
  }

  /// جلب التاريخ الميلادي بالعربية
  /// مثال: "الجمعة، 14 أغسطس 2026"
  static String getFormattedGregorianDate([DateTime? date]) {
    final targetDate = date ?? DateTime.now();
    final formatter = DateFormat('EEEE، d MMMM y', 'ar');
    return formatter.format(targetDate);
  }

  /// تنسيق وقت الصلاة بنظام 12 ساعة مع الإشارة (ص / م)
  /// مثال: "04:35 ص" أو "06:12 م"
  static String formatPrayerTime(DateTime time) {
    final formatter = DateFormat('hh:mm a', 'ar');
    return formatter.format(time);
  }

  /// تنسيق الفارق الزمني للعد التنازلي الحي (ساعات:دقائق:ثواني)
  /// مثال: "02:15:30"
  static String formatDurationToCountdown(Duration duration) {
    if (duration.isNegative) {
      return '00:00:00';
    }

    String twoDigits(int n) => n.toString().padLeft(2, '0');
    final hours = twoDigits(duration.inHours);
    final minutes = twoDigits(duration.inMinutes.remainder(60));
    final seconds = twoDigits(duration.inSeconds.remainder(60));

    return '$hours:$minutes:$seconds';
  }
}
