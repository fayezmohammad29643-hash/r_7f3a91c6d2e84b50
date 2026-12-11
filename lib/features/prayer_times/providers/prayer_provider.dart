import 'dart:async';
import 'package:flutter/material.dart';
import 'package:adhan/adhan.dart';
import 'package:hijri/hijri_calendar.dart';
import '../models/app_settings.dart';
import '../../settings/providers/settings_provider.dart';

enum PrayerPhase {
  countingToIqamah,    // العد التنازلي لإقامة الصلاة الحالية
  countingToNextPrayer // العد التنازلي لأذان الصلاة القادمة
}

class PrayerProvider extends ChangeNotifier {
  SettingsProvider? _settingsProvider;
  VoidCallback? _settingsListener;
  Timer? _tickerTimer;

  DateTime _selectedDate = DateTime.now();
  PrayerTimes? _todayPrayerTimes;
  PrayerTimes? _selectedDayPrayerTimes;

  Prayer _currentPrayer = Prayer.none;
  Prayer _nextPrayer = Prayer.none;
  DateTime? _nextPrayerTime;
  DateTime? _currentPrayerTime;
  Duration _timeRemaining = Duration.zero;
  PrayerPhase _currentPhase = PrayerPhase.countingToNextPrayer;

  bool _isRecalculating = false;
  DateTime? _calculatedToday;
  String? _lastCalculationSettingsKey;

  DateTime get selectedDate => _selectedDate;
  PrayerTimes? get selectedDayPrayerTimes => _selectedDayPrayerTimes;
  PrayerTimes? get todayPrayerTimes => _todayPrayerTimes;
  Prayer get currentPrayer => _currentPrayer;
  Prayer get nextPrayer => _nextPrayer;
  DateTime? get nextPrayerTime => _nextPrayerTime;
  DateTime? get currentPrayerTime => _currentPrayerTime;
  Duration get timeRemaining => _timeRemaining;
  PrayerPhase get currentPhase => _currentPhase;

  bool get isViewingToday {
    final now = DateTime.now();
    return _selectedDate.year == now.year &&
        _selectedDate.month == now.month &&
        _selectedDate.day == now.day;
  }

  PrayerProvider() {
    _startTicker();
  }

  /// ربط مزود الإعدادات بمزود الصلاة. لا يعاد الحساب إلا عند تغير ما يؤثر فيه.
  void updateSettings(SettingsProvider settingsProvider) {
    if (_settingsProvider == settingsProvider) return;

    if (_settingsProvider != null && _settingsListener != null) {
      _settingsProvider!.removeListener(_settingsListener!);
    }

    _settingsProvider = settingsProvider;
    _lastCalculationSettingsKey = settingsProvider.isLoading
        ? null
        : _calculationSettingsKey(settingsProvider.settings);
    _settingsListener = () {
      final provider = _settingsProvider;
      if (provider == null || provider.isLoading) return;

      final key = _calculationSettingsKey(provider.settings);
      if (key != _lastCalculationSettingsKey || _todayPrayerTimes == null) {
        _lastCalculationSettingsKey = key;
        recalculateAll();
      }
    };
    settingsProvider.addListener(_settingsListener!);

    if (!settingsProvider.isLoading) recalculateAll();
  }

  String _calculationSettingsKey(AppSettings s) {
    final offsets = s.manualPrayerOffsets.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    return '${s.latitude}|${s.longitude}|${s.calculationMethod.name}|'
        '${s.madhab.name}|${offsets.map((e) => '${e.key}:${e.value}').join(',')}';
  }

  /// تشغيل المؤقت الدوري وتحديث العداد كل ثانية
  void _startTicker() {
    _tickerTimer?.cancel();
    _tickerTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      _updateLiveCountdown();
    });
  }

  /// التنقل للأيام القادمة أو السابقة
  void changeDay(int deltaDays) {
    _selectedDate = _selectedDate.add(Duration(days: deltaDays));
    _calculateSelectedDayPrayers();
    notifyListeners();
  }

  /// العودة إلى اليوم الحالي
  void resetToToday() {
    _selectedDate = DateTime.now();
    _calculateSelectedDayPrayers();
    notifyListeners();
  }

  /// إعادة حساب المواقيت وتحديث الشاشة فورياً
  /// يحمي ضد إعادة الدخول المتزامنة (re-entrancy)
  void recalculateAll() {
    if (_isRecalculating) return;
    _isRecalculating = true;
    try {
      _calculateTodayPrayers();
      _calculateSelectedDayPrayers();
      _updateLiveCountdown();
      notifyListeners();
    } finally {
      _isRecalculating = false;
    }
  }

  CalculationParameters _getParams(AppSettings s) {
    final params = s.calculationMethod.getParameters()..madhab = s.madhab;
    final offsets = s.manualPrayerOffsets;
    params.adjustments.fajr = offsets['fajr'] ?? 0;
    params.adjustments.sunrise = offsets['sunrise'] ?? 0;
    params.adjustments.dhuhr = offsets['dhuhr'] ?? 0;
    params.adjustments.asr = offsets['asr'] ?? 0;
    params.adjustments.maghrib = offsets['maghrib'] ?? 0;
    params.adjustments.isha = offsets['isha'] ?? 0;
    return params;
  }

  void _calculateTodayPrayers() {
    if (_settingsProvider == null) return;
    final s = _settingsProvider!.settings;
    final coordinates = Coordinates(s.latitude, s.longitude);
    final params = _getParams(s);
    final now = DateTime.now();
    final dateComponents = DateComponents.from(now);

    _todayPrayerTimes = PrayerTimes(coordinates, dateComponents, params);
    _calculatedToday = DateUtils.dateOnly(now);
  }

  void _calculateSelectedDayPrayers() {
    if (_settingsProvider == null) return;
    final s = _settingsProvider!.settings;
    final coordinates = Coordinates(s.latitude, s.longitude);
    final params = _getParams(s);
    final dateComponents = DateComponents.from(_selectedDate);

    _selectedDayPrayerTimes = PrayerTimes(coordinates, dateComponents, params);
  }

  int _getIqamahMinutes(Prayer prayer, AppSettings s) {
    switch (prayer) {
      case Prayer.fajr:
        return s.iqamahDurations['fajr'] ?? 25;
      case Prayer.dhuhr:
        return s.iqamahDurations['dhuhr'] ?? 20;
      case Prayer.asr:
        return s.iqamahDurations['asr'] ?? 20;
      case Prayer.maghrib:
        return s.iqamahDurations['maghrib'] ?? 10;
      case Prayer.isha:
        return s.iqamahDurations['isha'] ?? 20;
      default:
        return 0;
    }
  }

  void _updateLiveCountdown() {
    if (_settingsProvider == null) return;

    final now = DateTime.now();
    final currentDate = DateUtils.dateOnly(now);
    final previousCalculatedDate = _calculatedToday;
    if (_todayPrayerTimes == null || _calculatedToday != currentDate) {
      final wasViewingToday = previousCalculatedDate != null &&
          DateUtils.dateOnly(_selectedDate) == previousCalculatedDate;
      _calculateTodayPrayers();
      if (wasViewingToday || _selectedDayPrayerTimes == null) {
        _selectedDate = now;
        _calculateSelectedDayPrayers();
      }
    }
    if (_todayPrayerTimes == null) return;

    final s = _settingsProvider!.settings;

    _currentPrayer = _todayPrayerTimes!.currentPrayer();
    _nextPrayer = _todayPrayerTimes!.nextPrayer();

    _currentPrayerTime = _todayPrayerTimes!.timeForPrayer(_currentPrayer);
    _nextPrayerTime = _todayPrayerTimes!.timeForPrayer(_nextPrayer);

    // معالجة منتصف الليل والانتقال لفجر الغد
    if (_nextPrayer == Prayer.none) {
      final tomorrow = now.add(const Duration(days: 1));
      final coordinates = Coordinates(s.latitude, s.longitude);
      final params = _getParams(s);
      final tomorrowTimes = PrayerTimes(coordinates, DateComponents.from(tomorrow), params);
      _nextPrayer = Prayer.fajr;
      _nextPrayerTime = tomorrowTimes.fajr;
    }

    // التحقق من مرحلة الإقامة للصلاة الحالية
    if (_currentPrayer != Prayer.none && _currentPrayer != Prayer.sunrise && _currentPrayerTime != null) {
      final int iqamahDurationMinutes = _getIqamahMinutes(_currentPrayer, s);
      final DateTime iqamahEndTime = _currentPrayerTime!.add(Duration(minutes: iqamahDurationMinutes));

      if (now.isBefore(iqamahEndTime)) {
        _currentPhase = PrayerPhase.countingToIqamah;
        _timeRemaining = iqamahEndTime.difference(now);
        notifyListeners();
        return;
      }
    }

    // العد التنازلي للصلاة القادمة
    _currentPhase = PrayerPhase.countingToNextPrayer;
    if (_nextPrayerTime != null) {
      final diff = _nextPrayerTime!.difference(now);
      _timeRemaining = diff.isNegative ? Duration.zero : diff;
    }

    notifyListeners();
  }

  HijriCalendar getHijriDate(DateTime date) {
    final offset = _settingsProvider?.settings.hijriOffsetDays ?? 0;
    final adjustedDate = date.add(Duration(days: offset));
    return HijriCalendar.fromDate(adjustedDate);
  }

  static String getPrayerNameAr(Prayer prayer) {
    switch (prayer) {
      case Prayer.fajr:
        return 'الفجر';
      case Prayer.sunrise:
        return 'الشروق';
      case Prayer.dhuhr:
        return 'الظهر';
      case Prayer.asr:
        return 'العصر';
      case Prayer.maghrib:
        return 'المغرب';
      case Prayer.isha:
        return 'العشاء';
      case Prayer.none:
        return 'الفجر';
    }
  }

  @override
  void dispose() {
    _tickerTimer?.cancel();
    if (_settingsProvider != null && _settingsListener != null) {
      try {
        _settingsProvider!.removeListener(_settingsListener!);
      } catch (_) {}
      _settingsListener = null;
    }
    super.dispose();
  }
}
