/// Compact, localized last-modified date labels for the notes list.
class NotePageDateFormatter {
  NotePageDateFormatter._();

  static const _arabicWeekdays = <String>[
    'الاثنين',
    'الثلاثاء',
    'الأربعاء',
    'الخميس',
    'الجمعة',
    'السبت',
    'الأحد',
  ];

  static const _englishWeekdays = <String>[
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
    'Sunday',
  ];

  static const _arabicMonths = <String>[
    'يناير',
    'فبراير',
    'مارس',
    'أبريل',
    'مايو',
    'يونيو',
    'يوليو',
    'أغسطس',
    'سبتمبر',
    'أكتوبر',
    'نوفمبر',
    'ديسمبر',
  ];

  static const _englishMonths = <String>[
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];

  /// Shows weekday + day in the current month; adds month for another month,
  /// and adds year whenever the edit belongs to another year.
  static String format({
    required DateTime updatedAt,
    required DateTime now,
    required bool isArabic,
  }) {
    final date = updatedAt.toLocal();
    final current = now.toLocal();
    final weekday =
        (isArabic ? _arabicWeekdays : _englishWeekdays)[date.weekday - 1];
    final parts = <String>['$weekday ${date.day}'];

    if (date.year != current.year || date.month != current.month) {
      final month =
          (isArabic ? _arabicMonths : _englishMonths)[date.month - 1];
      parts.add(month);
    }
    if (date.year != current.year) {
      parts.add(date.year.toString());
    }
    return parts.join(' ');
  }
}
