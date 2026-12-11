import 'package:adhan/adhan.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/widgets/manual_location_dialog.dart';
import '../providers/settings_provider.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  int? _expandedIndex;

  void _toggleSection(int index) {
    setState(() {
      _expandedIndex = (_expandedIndex == index) ? null : index;
    });
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsProvider>();
    final palette = settings.currentPalette;
    final isAr = settings.languageCode == 'ar';

    final locationSubtitle = settings.countryName.isNotEmpty
        ? '${settings.cityName}، ${settings.countryName}'
        : (settings.cityName.isNotEmpty ? settings.cityName : (isAr ? 'غير محدد' : 'Not set'));

    final methodSubtitle = _getCalculationMethodTitle(settings.calculationMethod, isAr);
    final madhabSubtitle = settings.madhab == Madhab.shafi
        ? (isAr ? 'شافعي / مالكي / حنبلي' : 'Shafi / Maliki / Hanbali')
        : (isAr ? 'حنفي' : 'Hanafi');

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: settings.appBackgroundTextColor,
        elevation: 0,
        centerTitle: true,
        title: Text(
          isAr ? 'أوقات الصلاة' : 'Prayer Times',
          style: TextStyle(
            color: settings.appBackgroundTextColor,
            fontSize: 15,
            fontWeight: FontWeight.w600,
          ),
        ),
        leading: IconButton(
          icon: Icon(Icons.arrow_back, color: settings.appBackgroundTextColor),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      body: settings.isLoading
          ? Center(child: CircularProgressIndicator(color: AppColors.textSecondary))
          : ListView(
              padding: const EdgeInsets.symmetric(horizontal: 18.0, vertical: 10.0),
              children: [
                // -------------------------------------------------------------
                // 1. الموقع الجغرافي
                // -------------------------------------------------------------
                _buildSectionHeader(isAr ? 'الموقع' : 'Location'),
                const SizedBox(height: 6),
                _buildFlatExpandableTile(
                  index: 0,
                  title: isAr ? 'الموقع' : 'Location',
                  subtitle: locationSubtitle,
                  icon: Icons.location_on_outlined,
                  isExpanded: _expandedIndex == 0,
                  onTap: () => _toggleSection(0),
                  primaryColor: palette.primary,
                  content: Row(
                    children: [
                      Expanded(
                        child: ElevatedButton.icon(
                          onPressed: () async {
                            final messenger = ScaffoldMessenger.of(context);
                            final success = await settings.fetchAndSetAutoLocation();
                            messenger.showSnackBar(
                              SnackBar(
                                content: Text(
                                  success
                                      ? (isAr ? 'تم تحديث الموقع عبر GPS' : 'Location updated via GPS')
                                      : (isAr ? 'تعذر جلب الموقع التلقائي' : 'Failed to get GPS location'),
                                ),
                              ),
                            );
                          },
                          style: ElevatedButton.styleFrom(
                            backgroundColor: settings.isAutoLocation ? AppColors.borderLight : Colors.white,
                            foregroundColor: AppColors.textPrimary,
                            elevation: 0,
                            padding: const EdgeInsets.symmetric(vertical: 10),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                          icon: Icon(Icons.gps_fixed, size: 17, color: palette.primary),
                          label: Text(isAr ? 'تلقائي (GPS)' : 'Auto GPS'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: ElevatedButton.icon(
                          onPressed: () => ManualLocationDialog.show(context),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: !settings.isAutoLocation ? AppColors.borderLight : Colors.white,
                            foregroundColor: AppColors.textPrimary,
                            elevation: 0,
                            padding: const EdgeInsets.symmetric(vertical: 10),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                          icon: Icon(Icons.edit_location_alt, size: 17, color: palette.primary),
                          label: Text(isAr ? 'اختيار مدينة' : 'Choose City'),
                        ),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 16),

                // -------------------------------------------------------------
                // 2. الوقت والمواقيت
                // -------------------------------------------------------------
                _buildSectionHeader(isAr ? 'المواقيت' : 'Prayer Times'),
                const SizedBox(height: 6),

                // أ. طريقة الحساب
                _buildFlatExpandableTile(
                  index: 1,
                  title: isAr ? 'الحساب' : 'Calculation',
                  subtitle: methodSubtitle,
                  icon: Icons.calculate_outlined,
                  isExpanded: _expandedIndex == 1,
                  onTap: () => _toggleSection(1),
                  primaryColor: palette.primary,
                  content: RadioGroup<CalculationMethod>(
                    groupValue: settings.calculationMethod,
                    onChanged: (val) {
                      if (val != null) settings.setCalculationMethod(val);
                    },
                    child: Column(
                      children: _calculationMethodsList.map((m) {
                        return RadioListTile<CalculationMethod>(
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          activeColor: AppColors.textPrimary,
                          title: Text(
                            _getCalculationMethodTitle(m, isAr),
                            style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500, color: AppColors.textPrimary),
                          ),
                          value: m,
                        );
                      }).toList(),
                    ),
                  ),
                ),
                const Divider(height: 1, color: AppColors.borderLight),

                // ب. حساب وقت العصر
                _buildFlatExpandableTile(
                  index: 2,
                  title: isAr ? 'المذهب' : 'Madhab',
                  subtitle: madhabSubtitle,
                  icon: Icons.mosque_outlined,
                  isExpanded: _expandedIndex == 2,
                  onTap: () => _toggleSection(2),
                  primaryColor: palette.primary,
                  content: RadioGroup<Madhab>(
                    groupValue: settings.madhab,
                    onChanged: (val) {
                      if (val != null) settings.setMadhab(val);
                    },
                    child: Column(
                      children: [
                        RadioListTile<Madhab>(
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          activeColor: AppColors.textPrimary,
                          title: Text(
                            isAr ? 'الشافعي / المالكي / الحنبلي' : 'Shafi / Maliki / Hanbali',
                            style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500, color: AppColors.textPrimary),
                          ),
                          subtitle: Text(
                            isAr ? 'الظل مثل واحد' : 'Shadow equals object length',
                            style: const TextStyle(fontSize: 11, color: AppColors.textSecondary),
                          ),
                          value: Madhab.shafi,
                        ),
                        RadioListTile<Madhab>(
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          activeColor: AppColors.textPrimary,
                          title: Text(
                            isAr ? 'الحنفي' : 'Hanafi',
                            style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500, color: AppColors.textPrimary),
                          ),
                          subtitle: Text(
                            isAr ? 'الظل مثلين' : 'Shadow equals twice object length',
                            style: const TextStyle(fontSize: 11, color: AppColors.textSecondary),
                          ),
                          value: Madhab.hanafi,
                        ),
                      ],
                    ),
                  ),
                ),
                const Divider(height: 1, color: AppColors.borderLight),

                // ج. تعديل مواقيت الصلاة بالدقائق
                _buildFlatExpandableTile(
                  index: 3,
                  title: isAr ? 'تعديل المواقيت' : 'Prayer Adjustments',
                  subtitle: isAr ? 'تقديم أو تأخير بالدقائق' : 'Adjust minutes',
                  icon: Icons.tune_rounded,
                  isExpanded: _expandedIndex == 3,
                  onTap: () => _toggleSection(3),
                  primaryColor: palette.primary,
                  content: Column(
                    children: [
                      _buildMinuteStepperRow(settings.prayerOffsets['fajr'] ?? 0, isAr ? 'صلاة الفجر' : 'Fajr', palette.primary,
                          (v) => settings.setPrayerOffset('fajr', v)),
                      _buildMinuteStepperRow(settings.prayerOffsets['sunrise'] ?? 0, isAr ? 'الشروق' : 'Sunrise', palette.primary,
                          (v) => settings.setPrayerOffset('sunrise', v)),
                      _buildMinuteStepperRow(settings.prayerOffsets['dhuhr'] ?? 0, isAr ? 'صلاة الظهر' : 'Dhuhr', palette.primary,
                          (v) => settings.setPrayerOffset('dhuhr', v)),
                      _buildMinuteStepperRow(settings.prayerOffsets['asr'] ?? 0, isAr ? 'صلاة العصر' : 'Asr', palette.primary,
                          (v) => settings.setPrayerOffset('asr', v)),
                      _buildMinuteStepperRow(settings.prayerOffsets['maghrib'] ?? 0, isAr ? 'صلاة المغرب' : 'Maghrib', palette.primary,
                          (v) => settings.setPrayerOffset('maghrib', v)),
                      _buildMinuteStepperRow(settings.prayerOffsets['isha'] ?? 0, isAr ? 'صلاة العشاء' : 'Isha', palette.primary,
                          (v) => settings.setPrayerOffset('isha', v)),
                    ],
                  ),
                ),
                const Divider(height: 1, color: AppColors.borderLight),

                // د. وقت الإقامة
                _buildFlatExpandableTile(
                  index: 4,
                  title: isAr ? 'الإقامة' : 'Iqamah',
                  subtitle: isAr ? 'مدة الانتظار لكل صلاة' : 'Waiting time per prayer',
                  icon: Icons.hourglass_top_rounded,
                  isExpanded: _expandedIndex == 4,
                  onTap: () => _toggleSection(4),
                  primaryColor: palette.primary,
                  content: Column(
                    children: [
                      _buildMinuteStepperRow(settings.iqamahOffsets['fajr'] ?? 20, isAr ? 'إقامة الفجر' : 'Fajr Iqamah', palette.primary,
                          (v) => settings.setIqamahOffset('fajr', v), min: 5, max: 60),
                      _buildMinuteStepperRow(settings.iqamahOffsets['dhuhr'] ?? 15, isAr ? 'إقامة الظهر' : 'Dhuhr Iqamah', palette.primary,
                          (v) => settings.setIqamahOffset('dhuhr', v), min: 5, max: 60),
                      _buildMinuteStepperRow(settings.iqamahOffsets['asr'] ?? 15, isAr ? 'إقامة العصر' : 'Asr Iqamah', palette.primary,
                          (v) => settings.setIqamahOffset('asr', v), min: 5, max: 60),
                      _buildMinuteStepperRow(settings.iqamahOffsets['maghrib'] ?? 10, isAr ? 'إقامة المغرب' : 'Maghrib Iqamah', palette.primary,
                          (v) => settings.setIqamahOffset('maghrib', v), min: 5, max: 60),
                      _buildMinuteStepperRow(settings.iqamahOffsets['isha'] ?? 15, isAr ? 'إقامة العشاء' : 'Isha Iqamah', palette.primary,
                          (v) => settings.setIqamahOffset('isha', v), min: 5, max: 60),
                    ],
                  ),
                ),
                const Divider(height: 1, color: AppColors.borderLight),

                // هـ. تعديل التاريخ الهجري
                _buildFlatExpandableTile(
                  index: 5,
                  title: isAr ? 'التاريخ الهجري' : 'Hijri Date',
                  subtitle: settings.hijriAdjustment == 0
                      ? (isAr ? 'بدون تعديل' : 'No adjustment')
                      : '${settings.hijriAdjustment > 0 ? "+" : ""}${settings.hijriAdjustment} ${isAr ? "يوم" : "days"}',
                  icon: Icons.calendar_month_outlined,
                  isExpanded: _expandedIndex == 5,
                  onTap: () => _toggleSection(5),
                  primaryColor: palette.primary,
                  content: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        isAr ? 'تقديم / تأخير الأيام:' : 'Offset days:',
                        style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500, color: AppColors.textPrimary),
                      ),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            icon: const Icon(Icons.remove_circle_outline, color: AppColors.textSecondary),
                            onPressed: settings.hijriAdjustment > -2
                                ? () => settings.setHijriAdjustment(settings.hijriAdjustment - 1)
                                : null,
                          ),
                          Text(
                            '${settings.hijriAdjustment}',
                            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15, color: AppColors.textPrimary),
                          ),
                          IconButton(
                            icon: Icon(Icons.add_circle_outline, color: palette.primary),
                            onPressed: settings.hijriAdjustment < 2
                                ? () => settings.setHijriAdjustment(settings.hijriAdjustment + 1)
                                : null,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 16),

                // -------------------------------------------------------------
                // 3. التنبيهات وأصوات الأذان والتكبيرات
                // -------------------------------------------------------------
                _buildSectionHeader(isAr ? 'التنبيهات' : 'Notifications'),
                const SizedBox(height: 6),

                // أ. تخصيص صوت الأذان / التكبيرات لكل صلاة
                _buildFlatExpandableTile(
                  index: 6,
                  title: isAr ? 'صوت الأذان' : 'Adhan Sound',
                  subtitle: isAr ? 'اختيار صوت لكل صلاة' : 'Choose a sound per prayer',
                  icon: Icons.music_note_rounded,
                  isExpanded: _expandedIndex == 6,
                  onTap: () => _toggleSection(6),
                  primaryColor: palette.primary,
                  content: Column(
                    children: [
                      _buildPrayerSoundRow(context, settings, 'fajr', isAr ? 'صلاة الفجر' : 'Fajr', palette, isAr),
                      _buildPrayerSoundRow(context, settings, 'dhuhr', isAr ? 'صلاة الظهر' : 'Dhuhr', palette, isAr),
                      _buildPrayerSoundRow(context, settings, 'asr', isAr ? 'صلاة العصر' : 'Asr', palette, isAr),
                      _buildPrayerSoundRow(context, settings, 'maghrib', isAr ? 'صلاة المغرب' : 'Maghrib', palette, isAr),
                      _buildPrayerSoundRow(context, settings, 'isha', isAr ? 'صلاة العشاء' : 'Isha', palette, isAr),
                    ],
                  ),
                ),
                const Divider(height: 1, color: AppColors.borderLight),

                // ب. تنبيهات وقت الأذان (تفعيل / كتم)
                _buildFlatExpandableTile(
                  index: 7,
                  title: isAr ? 'تنبيه الأذان' : 'Prayer Alerts',
                  subtitle: isAr ? 'تشغيل التنبيه أو إيقافه' : 'Turn alerts on or off',
                  icon: Icons.notifications_active_outlined,
                  isExpanded: _expandedIndex == 7,
                  onTap: () => _toggleSection(7),
                  primaryColor: palette.primary,
                  content: Column(
                    children: [
                      _buildNotificationToggleRow(
                          isAr ? 'أذان الفجر' : 'Fajr Adhan', settings.prayerNotifications['fajr'] ?? true,
                          (v) => settings.togglePrayerNotification('fajr', v)),
                      _buildNotificationToggleRow(
                          isAr ? 'تنبيه الشروق' : 'Sunrise Reminder', settings.prayerNotifications['sunrise'] ?? false,
                          (v) => settings.togglePrayerNotification('sunrise', v)),
                      _buildNotificationToggleRow(
                          isAr ? 'أذان الظهر' : 'Dhuhr Adhan', settings.prayerNotifications['dhuhr'] ?? true,
                          (v) => settings.togglePrayerNotification('dhuhr', v)),
                      _buildNotificationToggleRow(
                          isAr ? 'أذان العصر' : 'Asr Adhan', settings.prayerNotifications['asr'] ?? true,
                          (v) => settings.togglePrayerNotification('asr', v)),
                      _buildNotificationToggleRow(
                          isAr ? 'أذان المغرب' : 'Maghrib Adhan', settings.prayerNotifications['maghrib'] ?? true,
                          (v) => settings.togglePrayerNotification('maghrib', v)),
                      _buildNotificationToggleRow(
                          isAr ? 'أذان العشاء' : 'Isha Adhan', settings.prayerNotifications['isha'] ?? true,
                          (v) => settings.togglePrayerNotification('isha', v)),
                    ],
                  ),
                ),
                const Divider(height: 1, color: AppColors.borderLight),

                // ج. تنبيهات موعد الإقامة
                _buildFlatExpandableTile(
                  index: 8,
                  title: isAr ? 'تنبيه الإقامة' : 'Iqamah Alerts',
                  subtitle: isAr ? 'تذكير بوقت الإقامة' : 'Reminder at Iqamah time',
                  icon: Icons.notification_important_outlined,
                  isExpanded: _expandedIndex == 8,
                  onTap: () => _toggleSection(8),
                  primaryColor: palette.primary,
                  content: Column(
                    children: [
                      _buildNotificationToggleRow(
                          isAr ? 'إشعار إقامة الفجر' : 'Fajr Iqamah Reminder', settings.iqamahNotifications['fajr'] ?? true,
                          (v) => settings.toggleIqamahNotification('fajr', v)),
                      _buildNotificationToggleRow(
                          isAr ? 'إشعار إقامة الظهر' : 'Dhuhr Iqamah Reminder', settings.iqamahNotifications['dhuhr'] ?? true,
                          (v) => settings.toggleIqamahNotification('dhuhr', v)),
                      _buildNotificationToggleRow(
                          isAr ? 'إشعار إقامة العصر' : 'Asr Iqamah Reminder', settings.iqamahNotifications['asr'] ?? true,
                          (v) => settings.toggleIqamahNotification('asr', v)),
                      _buildNotificationToggleRow(
                          isAr ? 'إشعار إقامة المغرب' : 'Maghrib Iqamah Reminder', settings.iqamahNotifications['maghrib'] ?? true,
                          (v) => settings.toggleIqamahNotification('maghrib', v)),
                      _buildNotificationToggleRow(
                          isAr ? 'إشعار إقامة العشاء' : 'Isha Iqamah Reminder', settings.iqamahNotifications['isha'] ?? true,
                          (v) => settings.toggleIqamahNotification('isha', v)),
                    ],
                  ),
                ),

                const SizedBox(height: 16),

                const SizedBox(height: 36),
              ],
            ),
    );
  }

  Widget _buildPrayerSoundRow(
    BuildContext context,
    SettingsProvider settings,
    String prayerKey,
    String prayerTitle,
    AppPalette palette,
    bool isAr,
  ) {
    final currentSoundId = settings.selectedPrayerAdhans[prayerKey] ?? 'qattami_takbirat';
    final currentSound = settings.availableAdhans.firstWhere(
      (a) => a.id == currentSoundId,
      orElse: () => settings.availableAdhans.first,
    );

    return InkWell(
      onTap: () => _showAdhanPickerSheet(context, settings, prayerKey, prayerTitle, palette, isAr),
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8.0, horizontal: 4.0),
        child: Row(
          children: [
            Text(prayerTitle, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: AppColors.textPrimary)),
            const Spacer(),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 180),
              child: Text(
                isAr ? currentSound.nameAr : currentSound.nameEn,
                style: const TextStyle(fontSize: 12.5, color: AppColors.textSecondary, fontWeight: FontWeight.w500),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 6),
            Icon(Icons.chevron_left_rounded, color: AppColors.textSecondary, size: 20),
          ],
        ),
      ),
    );
  }

  void _showAdhanPickerSheet(
    BuildContext context,
    SettingsProvider settings,
    String prayerKey,
    String prayerTitle,
    AppPalette palette,
    bool isAr,
  ) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            final currentSelected = settings.selectedPrayerAdhans[prayerKey];

            return Container(
              height: MediaQuery.of(context).size.height * 0.80,
              padding: const EdgeInsets.all(18.0),
              decoration: const BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 36,
                      height: 4,
                      margin: const EdgeInsets.only(bottom: 12),
                      decoration: BoxDecoration(color: AppColors.borderLight, borderRadius: BorderRadius.circular(2)),
                    ),
                  ),
                  Text(
                    '${isAr ? "اختيار صوت" : "Select sound for"} $prayerTitle',
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 12),

                  // زر إضافة ملف صوتي محلي من ذاكرة الهاتف
                  ElevatedButton.icon(
                    onPressed: () async {
                      final success = await settings.pickAndAddCustomAudio();
                      if (success) {
                        setSheetState(() {});
                      }
                    },
                    icon: Icon(Icons.add_rounded, size: 18, color: palette.primary),
                    label: Text(isAr ? 'إضافة ملف صوتي من الهاتف' : 'Add Audio File'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.borderLight,
                      foregroundColor: AppColors.textPrimary,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                  ),

                  const SizedBox(height: 10),
                  const Divider(height: 1, color: AppColors.borderLight),

                  // القائمة الموحدة لجميع الأصوات
                  Expanded(
                    child: RadioGroup<String>(
                      groupValue: currentSelected,
                      onChanged: (value) {
                        if (value != null) {
                          settings.setSelectedAdhanForPrayer(prayerKey, value);
                          Navigator.pop(ctx);
                        }
                      },
                      child: ListView(
                        children: settings.availableAdhans.map((adhan) {
                          final isDownloaded = settings.downloadedAdhans.contains(adhan.id) || adhan.isCustom;
                          final isSelected = currentSelected == adhan.id;
                          final isPlaying = settings.playingAdhanId == adhan.id;
                          final isDownloading = settings.isDownloading(adhan.id);

                          return ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: Radio<String>(
                              value: adhan.id,
                              enabled: isDownloaded,
                              activeColor: AppColors.textPrimary,
                            ),
                          title: Text(
                            isAr ? adhan.nameAr : adhan.nameEn,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                              color: isDownloaded ? AppColors.textPrimary : AppColors.textSecondary,
                            ),
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (adhan.isCustom)
                                IconButton(
                                  icon: const Icon(Icons.delete_outline_rounded, color: AppColors.errorRed, size: 20),
                                  tooltip: isAr ? 'حذف' : 'Delete',
                                  onPressed: () async {
                                    await settings.removeCustomAudio(adhan.id);
                                    setSheetState(() {});
                                  },
                                ),

                              // زر المعاينة الفوري المضمون
                              IconButton(
                                icon: Icon(
                                  isPlaying ? Icons.stop_circle_rounded : Icons.play_circle_fill_rounded,
                                  color: isPlaying ? Colors.redAccent : palette.primary,
                                  size: 26,
                                ),
                                onPressed: () async {
                                  setSheetState(() {});
                                  final ok = await settings.togglePlayAdhanPreview(adhan.id);
                                  setSheetState(() {});
                                  if (!ok && context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(content: Text(isAr ? 'تعذر تشغيل الصوت، يرجى التأكد من الاتصال' : 'Playback failed')),
                                    );
                                  }
                                },
                              ),

                              // زر التحميل والإلغاء إذا لم يكن محملاً
                              if (!isDownloaded)
                                (isDownloading
                                    ? Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.textSecondary)),
                                          IconButton(
                                            icon: const Icon(Icons.close_rounded, color: Colors.redAccent, size: 18),
                                            onPressed: () async {
                                              await settings.cancelDownload(adhan.id);
                                              setSheetState(() {});
                                            },
                                          ),
                                        ],
                                      )
                                    : IconButton(
                                        icon: const Icon(Icons.cloud_download_outlined, size: 20),
                                        color: palette.primary,
                                        tooltip: isAr ? 'تحميل' : 'Download',
                                        onPressed: () async {
                                          setSheetState(() {});
                                          final success = await settings.downloadAdhanSound(adhan.id);
                                          setSheetState(() {});
                                          if (context.mounted) {
                                            ScaffoldMessenger.of(context).showSnackBar(
                                              SnackBar(
                                                content: Text(success
                                                    ? (isAr ? 'تم تحميل ${adhan.nameAr} بنجاح' : '${adhan.nameEn} downloaded')
                                                    : (isAr ? 'تعذر تنزيل الصوت، تحقق من الإنترنت' : 'Download failed')),
                                              ),
                                            );
                                          }
                                        },
                                      )),
                            ],
                          ),
                        );
                        }).toList(),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildSectionHeader(String title) {
    return Text(
      title,
      style: TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w600,
        color: AppColors.textPrimary,
        letterSpacing: 0.5,
      ),
    );
  }

  Widget _buildFlatExpandableTile({
    required int index,
    required String title,
    required String subtitle,
    required IconData icon,
    required bool isExpanded,
    required VoidCallback onTap,
    required Color primaryColor,
    required Widget content,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10.0),
            child: Row(
              children: [
                Icon(icon, color: primaryColor, size: 22),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w500,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w400,
                          color: AppColors.textSecondary,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                Icon(
                  isExpanded ? Icons.keyboard_arrow_up : Icons.keyboard_arrow_down,
                  color: AppColors.textSecondary,
                  size: 20,
                ),
              ],
            ),
          ),
        ),
        if (isExpanded)
          Padding(
            padding: const EdgeInsets.only(bottom: 10.0, top: 4.0),
            child: content,
          ),
      ],
    );
  }

  Widget _buildMinuteStepperRow(
    int value,
    String label,
    Color primaryColor,
    ValueChanged<int> onChanged, {
    int min = -60,
    int max = 60,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2.0),
      child: Row(
        children: [
          Text(label, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500, color: AppColors.textPrimary)),
          const Spacer(),
          IconButton(
            icon: const Icon(Icons.remove_circle_outline, color: AppColors.textSecondary, size: 20),
            onPressed: value > min ? () => onChanged(value - 1) : null,
          ),
          Container(
            constraints: const BoxConstraints(minWidth: 36),
            alignment: Alignment.center,
            child: Text(
              value >= 0 ? '+$value د' : '$value د',
              style: TextStyle(
                fontWeight: FontWeight.w600,
                fontSize: 13.5,
                color: AppColors.textPrimary,
              ),
            ),
          ),
          IconButton(
            icon: Icon(Icons.add_circle_outline, color: primaryColor, size: 20),
            onPressed: value < max ? () => onChanged(value + 1) : null,
          ),
        ],
      ),
    );
  }

  Widget _buildNotificationToggleRow(
    String label,
    bool isEnabled,
    ValueChanged<bool> onToggle,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2.0),
      child: Row(
        children: [
          Text(label, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500, color: AppColors.textPrimary)),
          const Spacer(),
          Switch(
            value: isEnabled,
            activeThumbColor: AppColors.textPrimary,
            onChanged: onToggle,
          ),
        ],
      ),
    );
  }

  static const List<CalculationMethod> _calculationMethodsList = [
    CalculationMethod.muslim_world_league,
    CalculationMethod.umm_al_qura,
    CalculationMethod.egyptian,
    CalculationMethod.dubai,
    CalculationMethod.kuwait,
    CalculationMethod.qatar,
    CalculationMethod.karachi,
    CalculationMethod.north_america,
    CalculationMethod.singapore,
    CalculationMethod.moon_sighting_committee,
    CalculationMethod.tehran,
    CalculationMethod.turkey,
  ];

  static String _getCalculationMethodTitle(CalculationMethod method, bool isAr) {
    switch (method) {
      case CalculationMethod.muslim_world_league:
        return isAr ? 'رابطة العالم الإسلامي' : 'Muslim World League';
      case CalculationMethod.egyptian:
        return isAr ? 'الهيئة المصرية العامة للمساحة' : 'Egyptian General Authority';
      case CalculationMethod.umm_al_qura:
        return isAr ? 'أم القرى - مكة المكرمة' : 'Umm Al-Qura (Makkah)';
      case CalculationMethod.dubai:
        return isAr ? 'دبي (الشؤون الإسلامية)' : 'Dubai';
      case CalculationMethod.kuwait:
        return isAr ? 'الكويت' : 'Kuwait';
      case CalculationMethod.qatar:
        return isAr ? 'قطر' : 'Qatar';
      case CalculationMethod.north_america:
        return isAr ? 'أمريكا الشمالية (ISNA)' : 'ISNA (North America)';
      case CalculationMethod.karachi:
        return isAr ? 'جامعة العلوم الإسلامية بكراتشي' : 'University of Islamic Sciences, Karachi';
      case CalculationMethod.singapore:
        return isAr ? 'سنغافورة (MUIS)' : 'Singapore (MUIS)';
      case CalculationMethod.moon_sighting_committee:
        return isAr ? 'لجنة رؤية الهلال' : 'Moonsighting Committee';
      case CalculationMethod.tehran:
        return isAr ? 'طهران' : 'Tehran';
      case CalculationMethod.turkey:
        return isAr ? 'تركيا (ديانت)' : 'Turkey (Diyanet)';
      case CalculationMethod.other:
        return isAr ? 'طريقة غير مدعومة' : 'Unsupported method';
    }
  }
}
