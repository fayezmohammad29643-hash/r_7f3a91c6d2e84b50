import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:intl/intl.dart';
import 'package:adhan/adhan.dart';
import '../../../core/constants/app_colors.dart';
import '../../../core/services/number_formatter_service.dart';
import '../../../core/widgets/manual_location_dialog.dart';
import '../../settings/providers/settings_provider.dart';
import '../../settings/screens/settings_screen.dart';
import '../../settings/widgets/settings_text_size_limit.dart';
import '../../qibla/screens/qibla_screen.dart';
import '../../quran/screens/quran_index_screen.dart';
import '../../worship/screens/muslim_life_categories_screen.dart';
import '../providers/prayer_provider.dart';

class HomePrayerScreen extends StatelessWidget {
  const HomePrayerScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final settingsProvider = context.watch<SettingsProvider>();
    final prayerProvider = context.watch<PrayerProvider>();
    final palette = settingsProvider.currentPalette;
    final isAr = settingsProvider.languageCode == 'ar';
    final isArabicDigits = settingsProvider.settings.isArabicDigits;

    final hijri = prayerProvider.getHijriDate(prayerProvider.selectedDate);
    final hijriMonthName = _getHijriMonthName(hijri.hMonth, isAr);
    final hijriStr = isAr
        ? '${hijri.hDay} $hijriMonthName ${hijri.hYear} هـ'
        : '${hijri.hDay} $hijriMonthName ${hijri.hYear} AH';

    final gregorianStr = DateFormat('EEEE، d MMMM yyyy', isAr ? 'ar' : 'en')
        .format(prayerProvider.selectedDate);

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18.0, vertical: 6.0),
          child: Column(
            children: [
              // 1. الشريط العلوي
              _buildTopBar(
                context,
                settingsProvider.cityName,
                isAr,
                palette,
              ),

              const SizedBox(height: 4),

              // 2. التاريخ الهجري والميلادي مع الأسهم
              _buildFlatDateHeader(
                prayerProvider,
                hijriStr,
                gregorianStr,
                isAr,
                isArabicDigits,
              ),

              // زر العودة لليوم الحالي إن لم نكن في اليوم الحالي
              if (!prayerProvider.isViewingToday) ...[
                const SizedBox(height: 3),
                InkWell(
                  onTap: () => prayerProvider.resetToToday(),
                  borderRadius: BorderRadius.circular(16),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2.5),
                    decoration: BoxDecoration(
                      color: AppColors.borderLight.withValues(alpha: 0.45),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: AppColors.borderLight),
                    ),
                    child: Text(
                      isAr ? 'العودة إلى اليوم الحالي' : 'Back to Today',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                ),
              ],

              const SizedBox(height: 6),

              // 3. بطاقة الصلاة القادمة المصغرة والرشيقة
              _buildMainPrayerCard(
                prayerProvider,
                isAr,
                isArabicDigits,
                palette,
              ),

              const SizedBox(height: 6),

              // 4. قائمة مواقيت الصلاة
              Expanded(
                child: _buildFlatPrayerTimesList(
                  prayerProvider,
                  isAr,
                  isArabicDigits,
                  palette,
                ),
              ),
              const SizedBox(height: 2),
              _buildWorshipShortcuts(context, isAr, palette),
              const SizedBox(height: 2),
            ],
          ),
        ),
      ),
    );
  }

  // مدخلان مباشران للقرآن الكريم وحياة المسلم أسفل مواقيت الصلاة.
  Widget _buildWorshipShortcuts(
    BuildContext context,
    bool isAr,
    AppPalette palette,
  ) {
    Widget shortcut({
      required IconData icon,
      required String label,
      required VoidCallback onTap,
    }) => Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 19, color: palette.primary),
              const SizedBox(width: 7),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    return Row(
      children: [
        shortcut(
          icon: Icons.menu_book_outlined,
          label: isAr ? 'القرآن الكريم' : 'Holy Quran',
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const QuranIndexScreen()),
          ),
        ),
        Container(width: 1, height: 24, color: AppColors.borderLight),
        shortcut(
          icon: Icons.spa_outlined,
          label: isAr ? 'حياة المسلم' : 'Muslim Life',
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const MuslimLifeCategoriesScreen()),
          ),
        ),
      ],
    );
  }

  // الشريط العلوي
  Widget _buildTopBar(
    BuildContext context,
    String cityName,
    bool isAr,
    AppPalette palette,
  ) {
    return Row(
      children: [
        // اسم المدينة؛ الضغط عليها يفتح اختيار الموقع
        InkWell(
          onTap: () => ManualLocationDialog.show(context),
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4.0, vertical: 4.0),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 180),
                  child: Text(
                    cityName.isNotEmpty ? cityName : (isAr ? 'مكة المكرمة' : 'Makkah'),
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                      color: AppColors.textPrimary,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ),
        const Spacer(),
        // أيقونة البوصلة
        IconButton(
          icon: Icon(Icons.explore_outlined, size: 22, color: palette.primary),
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(),
          splashRadius: 20,
          tooltip: isAr ? 'اتجاه القبلة' : 'Qibla',
          onPressed: () {
            Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const QiblaScreen()),
            );
          },
        ),
        const SizedBox(width: 14),
        // أيقونة الإعدادات
        IconButton(
          icon: Icon(Icons.settings_outlined, size: 22, color: palette.primary),
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(),
          splashRadius: 20,
          tooltip: isAr ? 'الإعدادات' : 'Settings',
          onPressed: () {
            Navigator.push(
              context,
              MaterialPageRoute(
                settings: const RouteSettings(name: '/prayer_settings'),
                builder: (_) => const SettingsTextSizeLimit(
                  child: SettingsScreen(),
                ),
              ),
            );
          },
        ),
      ],
    );
  }

  // شريط التاريخ بدون بطاقة
  Widget _buildFlatDateHeader(
    PrayerProvider prayerProvider,
    String hijriStr,
    String gregorianStr,
    bool isAr,
    bool isArabicDigits,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2.0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          IconButton(
            icon: const Icon(Icons.chevron_left_rounded, color: AppColors.textSecondary, size: 26),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(),
            splashRadius: 20,
            tooltip: isAr ? 'اليوم السابق' : 'Previous Day',
            onPressed: () => prayerProvider.changeDay(-1),
          ),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  NumberFormatterService.format(hijriStr, isArabicDigits: isArabicDigits),
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 14,
                    color: AppColors.textPrimary,
                  ),
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 1),
                Text(
                  NumberFormatterService.format(gregorianStr, isArabicDigits: isArabicDigits),
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                    color: AppColors.textMuted,
                  ),
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.chevron_right_rounded, color: AppColors.textSecondary, size: 26),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(),
            splashRadius: 20,
            tooltip: isAr ? 'اليوم التالي' : 'Next Day',
            onPressed: () => prayerProvider.changeDay(1),
          ),
        ],
      ),
    );
  }

  // بطاقة الصلاة القادمة بعد إعادة التصميم والتصغير
  Widget _buildMainPrayerCard(
    PrayerProvider pp,
    bool isAr,
    bool isArabicDigits,
    AppPalette palette,
  ) {
    final isIqamah = pp.currentPhase == PrayerPhase.countingToIqamah;
    final prayer = isIqamah ? pp.currentPrayer : pp.nextPrayer;
    final prayerName = _getLocalizedPrayerName(prayer, isAr);
    final formattedTime = NumberFormatterService.formatDuration(
      pp.timeRemaining,
      isArabicDigits: isArabicDigits,
    );

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 9.0),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: isIqamah
              ? [palette.dark, palette.primary]
              : palette.cardGradient,
          begin: Alignment.topRight,
          end: Alignment.bottomLeft,
        ),
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: AppColors.textPrimary.withValues(alpha: 0.08),
            blurRadius: 8,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // العبارة داخل الإطار المنحني في الأعلى
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 3.5),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.18),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.25),
                width: 0.8,
              ),
            ),
            child: Text(
              isIqamah
                  ? (isAr ? 'الوقت المتبقي على إقامة صلاة $prayerName' : 'Time for Iqamah: $prayerName')
                  : (isAr ? 'متبقي حتى موعد أذان $prayerName' : 'Time until $prayerName Adhan'),
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(height: 4),
          // المؤقت الرقمي أسفلها مباشرة
          Text(
            formattedTime,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 30,
              fontWeight: FontWeight.bold,
              letterSpacing: 2,
              fontFamily: 'monospace',
            ),
          ),
        ],
      ),
    );
  }

  // قائمة مواقيت الصلاة المسطحة
  Widget _buildFlatPrayerTimesList(
    PrayerProvider pp,
    bool isAr,
    bool isArabicDigits,
    AppPalette palette,
  ) {
    final times = pp.selectedDayPrayerTimes;
    if (times == null) {
      return Center(child: CircularProgressIndicator(color: AppColors.textSecondary));
    }

    final prayers = [
      {'nameAr': 'الفجر', 'nameEn': 'Fajr', 'time': times.fajr, 'type': Prayer.fajr, 'icon': Icons.nightlight_round},
      {'nameAr': 'الشروق', 'nameEn': 'Sunrise', 'time': times.sunrise, 'type': Prayer.sunrise, 'icon': Icons.wb_sunny_outlined},
      {'nameAr': 'الظهر', 'nameEn': 'Dhuhr', 'time': times.dhuhr, 'type': Prayer.dhuhr, 'icon': Icons.wb_sunny_rounded},
      {'nameAr': 'العصر', 'nameEn': 'Asr', 'time': times.asr, 'type': Prayer.asr, 'icon': Icons.wb_twilight_rounded},
      {'nameAr': 'المغرب', 'nameEn': 'Maghrib', 'time': times.maghrib, 'type': Prayer.maghrib, 'icon': Icons.nights_stay_outlined},
      {'nameAr': 'العشاء', 'nameEn': 'Isha', 'time': times.isha, 'type': Prayer.isha, 'icon': Icons.bedtime_rounded},
    ];

    return Column(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: prayers.map((p) {
        final isNext = pp.isViewingToday && pp.nextPrayer == p['type'];
        final isCurrent = pp.isViewingToday && pp.currentPrayer == p['type'];
        final isHighlighted = isNext || isCurrent;

        final time = p['time'] as DateTime;
        final timeFormatted = DateFormat('hh:mm a', isAr ? 'ar' : 'en').format(time);
        final prayerTitle = isAr ? (p['nameAr'] as String) : (p['nameEn'] as String);

        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 14.0, vertical: 7.0),
          decoration: BoxDecoration(
            color: isHighlighted ? AppColors.borderLight.withValues(alpha: 0.45) : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            children: [
              Icon(
                p['icon'] as IconData,
                size: 20,
                color: palette.primary,
              ),
              const SizedBox(width: 12),
              Text(
                prayerTitle,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: isHighlighted ? FontWeight.bold : FontWeight.w600,
                  color: AppColors.textPrimary,
                ),
              ),
              const Spacer(),
              Text(
                NumberFormatterService.format(timeFormatted, isArabicDigits: isArabicDigits),
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: isHighlighted ? FontWeight.bold : FontWeight.w600,
                  color: AppColors.textPrimary,
                ),
              ),
            ],
          ),
        );
      }).toList(),
    );
  }

  String _getLocalizedPrayerName(Prayer prayer, bool isAr) {
    switch (prayer) {
      case Prayer.fajr:
        return isAr ? 'الفجر' : 'Fajr';
      case Prayer.sunrise:
        return isAr ? 'الشروق' : 'Sunrise';
      case Prayer.dhuhr:
        return isAr ? 'الظهر' : 'Dhuhr';
      case Prayer.asr:
        return isAr ? 'العصر' : 'Asr';
      case Prayer.maghrib:
        return isAr ? 'المغرب' : 'Maghrib';
      case Prayer.isha:
        return isAr ? 'العشاء' : 'Isha';
      default:
        return isAr ? 'الفجر' : 'Fajr';
    }
  }

  String _getHijriMonthName(int month, bool isAr) {
    const arabicMonths = [
      '', 'محرم', 'صفر', 'ربيع الأول', 'ربيع الآخر', 'جمادى الأولى', 'جمادى الآخرة',
      'رجب', 'شعبان', 'رمضان', 'شوال', 'ذو القعدة', 'ذو الحجة'
    ];
    const englishMonths = [
      '', 'Muharram', 'Safar', 'Rabi\' al-Awwal', 'Rabi\' al-Thani', 'Jumada al-Ula', 'Jumada al-Akhirah',
      'Rajab', 'Sha\'ban', 'Ramadan', 'Shawwal', 'Dhu al-Qi\'dah', 'Dhu al-Hijjah'
    ];

    if (month >= 1 && month <= 12) {
      return isAr ? arabicMonths[month] : englishMonths[month];
    }
    return '';
  }
}
