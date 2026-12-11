import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:adhan/adhan.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest.dart' as tz;
import 'package:timezone/timezone.dart' as tz;

import '../../features/prayer_times/models/app_settings.dart';
import '../../features/settings/providers/settings_provider.dart';

class NotificationService {
  NotificationService._();
  static final NotificationService instance = NotificationService._();

  final FlutterLocalNotificationsPlugin _notificationsPlugin =
      FlutterLocalNotificationsPlugin();
  final AudioPlayer _adhanPlayer = AudioPlayer();
  static const MethodChannel _notificationSoundChannel =
      MethodChannel('observant/notification_sounds');
  final Map<String, String> _androidNotificationSoundUris = {};
  bool _isInitialized = false;
  String? _lastScheduleKey;
  Future<void> _scheduleQueue = Future<void>.value();
  Timer? _rollingScheduleTimer;
  AppSettings? _latestSettings;
  Map<String, bool> _latestPrayerNotifs = const {};
  Map<String, bool> _latestIqamahNotifs = const {};
  Map<String, int> _latestIqamahDelays = const {};
  SettingsProvider? _latestSettingsProvider;

  static const String _adhanChannelId = 'observant_adhan_channel_v2';
  static const String _adhanChannelName = 'تنبيهات الأذان ومواقيت الصلاة';
  static const String _adhanChannelDescription =
      'إشعارات وتنبيهات صوتية فور دخول وقت الصلاة';
  static const String _iqamahChannelId = 'observant_iqamah_channel_v2';
  static const String _iqamahChannelName = 'تنبيهات إقامة الصلاة';
  static const String _iqamahChannelDescription =
      'تذكير عند حان وقت إقامة الصلاة في المسجد';
  static const String _taskChannelId = 'observant_task_reminders_v1';
  static const String _taskChannelName = 'تذكيرات المهام';
  static const String _taskChannelDescription = 'تذكير بالمهمات التي حددها المستخدم';

  Future<void> init() async {
    if (_isInitialized) return;

    try {
      tz.initializeTimeZones();
      const androidSettings = AndroidInitializationSettings('@mipmap/ic_launcher');
      const iosSettings = DarwinInitializationSettings(
        requestAlertPermission: true,
        requestBadgePermission: true,
        requestSoundPermission: true,
      );
      const initSettings = InitializationSettings(
        android: androidSettings,
        iOS: iosSettings,
      );

      await _notificationsPlugin.initialize(
        initSettings,
        onDidReceiveNotificationResponse: (NotificationResponse response) async {
          final path = response.payload;
          if (path != null && path.isNotEmpty) await playAdhanFile(path);
        },
      );

      if (Platform.isAndroid) {
        final android = _notificationsPlugin.resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>();
        await android?.requestNotificationsPermission();
        await android?.requestExactAlarmsPermission();
      }
      _isInitialized = true;
    } catch (e, st) {
      debugPrint('NotificationService init error: $e\n$st');
    }
  }

  Future<void> playAdhanFile(String filePath) async {
    try {
      final file = File(filePath);
      if (!await file.exists()) return;
      await _adhanPlayer.stop();
      await _adhanPlayer.play(DeviceFileSource(filePath));
    } catch (e) {
      debugPrint('Error playing adhan audio: $e');
    }
  }

  Future<void> stopAdhanAudio() async {
    try {
      await _adhanPlayer.stop();
    } catch (_) {}
  }

  int _taskNotificationId(String taskId, int occurrenceIndex) {
    var hash = 17;
    for (final unit in taskId.codeUnits) {
      hash = (hash * 31 + unit) & 0x3fffffff;
    }
    return 0x40000000 | ((hash + occurrenceIndex) & 0x3fffffff);
  }

  Future<void> cancelTaskReminder(String taskId) async {
    await init();
    try {
      // Keep a small deterministic ID window so resaving/deleting a task removes
      // every pending occurrence without touching prayer notifications.
      for (var index = 0; index < 8; index++) {
        await _notificationsPlugin.cancel(_taskNotificationId(taskId, index));
      }
    } catch (e) {
      debugPrint('Failed to cancel task reminder: $e');
    }
  }

  Future<void> scheduleTaskReminder({
    required String taskId,
    required String title,
    required String body,
    required DateTime scheduledDate,
    required String repeat,
    required List<int> repeatWeekdays,
  }) async {
    await init();
    await cancelTaskReminder(taskId);
    var occurrence = scheduledDate;
    final count = repeat == 'none' ? 1 : (Platform.isIOS ? 2 : 8);
    for (var index = 0; index < count; index++) {
      if (!occurrence.isAfter(DateTime.now())) {
        final next = _nextTaskReminderOccurrence(occurrence, repeat, repeatWeekdays);
        if (next == null) break;
        occurrence = next;
        continue;
      }
      await _scheduleSingleNotification(
        id: _taskNotificationId(taskId, index),
        title: 'تذكير: $title',
        body: body,
        scheduledDate: occurrence,
        channelId: _taskChannelId,
        channelName: _taskChannelName,
        channelDescription: _taskChannelDescription,
      );
      final next = _nextTaskReminderOccurrence(occurrence, repeat, repeatWeekdays);
      if (next == null) break;
      occurrence = next;
    }
  }

  DateTime? _nextTaskReminderOccurrence(
    DateTime current,
    String repeat,
    List<int> repeatWeekdays,
  ) {
    switch (repeat) {
      case 'daily':
        return current.add(const Duration(days: 1));
      case 'weekly':
        return current.add(const Duration(days: 7));
      case 'monthly':
        final month = DateTime(current.year, current.month + 1, 1);
        final lastDay = DateTime(month.year, month.month + 1, 0).day;
        return DateTime(
          month.year,
          month.month,
          current.day.clamp(1, lastDay).toInt(),
          current.hour,
          current.minute,
        );
      case 'custom':
        if (repeatWeekdays.isEmpty) return null;
        for (var offset = 1; offset <= 7; offset++) {
          final candidate = current.add(Duration(days: offset));
          if (repeatWeekdays.contains(candidate.weekday)) return candidate;
        }
        return null;
      default:
        return null;
    }
  }

  Future<void> _cancelPrayerWindowNotifications() async {
    for (var dayOffset = 0; dayOffset < 7; dayOffset++) {
      for (var prayerId = 1; prayerId <= 6; prayerId++) {
        await _notificationsPlugin.cancel(dayOffset * 1000 + prayerId);
        await _notificationsPlugin.cancel(dayOffset * 1000 + prayerId + 100);
      }
    }
  }

  Future<void> cancelAllNotifications() async {
    try {
      await _notificationsPlugin.cancelAll();
    } catch (e) {
      debugPrint('Error canceling notifications: $e');
    }
  }

  /// Schedules a rolling seven-day window. Calls from unrelated settings changes
  /// are skipped, and changed schedules are serialized to prevent cancel/reschedule races.
  Future<void> schedulePrayerNotifications({
    required AppSettings settings,
    required Map<String, bool> prayerNotifs,
    required Map<String, bool> iqamahNotifs,
    required Map<String, int> iqamahDelays,
    SettingsProvider? settingsProvider,
  }) async {
    _latestSettings = settings;
    _latestPrayerNotifs = Map<String, bool>.from(prayerNotifs);
    _latestIqamahNotifs = Map<String, bool>.from(iqamahNotifs);
    _latestIqamahDelays = Map<String, int>.from(iqamahDelays);
    _latestSettingsProvider = settingsProvider;
    _rollingScheduleTimer ??= Timer.periodic(const Duration(hours: 1), (_) {
      final latestSettings = _latestSettings;
      if (latestSettings == null) return;
      unawaited(schedulePrayerNotifications(
        settings: latestSettings,
        prayerNotifs: _latestPrayerNotifs,
        iqamahNotifs: _latestIqamahNotifs,
        iqamahDelays: _latestIqamahDelays,
        settingsProvider: _latestSettingsProvider,
      ));
    });

    final today = DateTime.now();
    final downloadedSounds = settingsProvider?.downloadedAdhans.toList() ?? <String>[];
    downloadedSounds.sort();
    final key = '${_scheduleSignature(
      today,
      settings,
      prayerNotifs,
      iqamahNotifs,
      iqamahDelays,
    )}|${jsonEncode(downloadedSounds)}';
    if (key == _lastScheduleKey) return;

    final previous = _scheduleQueue;
    final done = Completer<void>();
    _scheduleQueue = done.future;
    await previous;
    try {
      if (key == _lastScheduleKey) return;
      await _rescheduleWindow(
        today: today,
        settings: settings,
        prayerNotifs: prayerNotifs,
        iqamahNotifs: iqamahNotifs,
        iqamahDelays: iqamahDelays,
        settingsProvider: settingsProvider,
      );
      _lastScheduleKey = key;
    } catch (e, st) {
      debugPrint('Failed to refresh prayer notifications: $e\n$st');
    } finally {
      done.complete();
    }
  }

  String _scheduleSignature(
    DateTime now,
    AppSettings settings,
    Map<String, bool> prayerNotifs,
    Map<String, bool> iqamahNotifs,
    Map<String, int> iqamahDelays,
  ) {
    return jsonEncode({
      'date': '${now.year}-${now.month}-${now.day}',
      'lat': settings.latitude,
      'lng': settings.longitude,
      'city': settings.cityName,
      'method': settings.calculationMethod.name,
      'madhab': settings.madhab.name,
      'offsets': settings.manualPrayerOffsets,
      'adhans': settings.selectedPrayerAdhans,
      'prayerNotifs': prayerNotifs,
      'iqamahNotifs': iqamahNotifs,
      'iqamahDelays': iqamahDelays,
    });
  }

  Future<void> _rescheduleWindow({
    required DateTime today,
    required AppSettings settings,
    required Map<String, bool> prayerNotifs,
    required Map<String, bool> iqamahNotifs,
    required Map<String, int> iqamahDelays,
    SettingsProvider? settingsProvider,
  }) async {
    await _cancelPrayerWindowNotifications();
    final now = DateTime.now();
    final audioPaths = <String, String?>{};

    // iOS allows up to 64 pending local notifications; five days keep the
    // maximum below that limit (11 prayer/iqamah alerts per day).
    final daysToSchedule = Platform.isIOS ? 5 : 7;
    for (var dayOffset = 0; dayOffset < daysToSchedule; dayOffset++) {
      final date = DateTime(today.year, today.month, today.day + dayOffset);
      // Always calculate with the settings passed into this scheduling run.
      // The provider may still be refreshing its cached values when the
      // settings notification arrives.
      final dayTimes = _calculatePrayerTimes(settings, date);
      final prayers = <({int id, String key, String nameAr, DateTime time})>[
        (id: 1, key: 'fajr', nameAr: 'الفجر', time: dayTimes.fajr),
        (id: 2, key: 'sunrise', nameAr: 'الشروق', time: dayTimes.sunrise),
        (id: 3, key: 'dhuhr', nameAr: 'الظهر', time: dayTimes.dhuhr),
        (id: 4, key: 'asr', nameAr: 'العصر', time: dayTimes.asr),
        (id: 5, key: 'maghrib', nameAr: 'المغرب', time: dayTimes.maghrib),
        (id: 6, key: 'isha', nameAr: 'العشاء', time: dayTimes.isha),
      ];

      for (final prayer in prayers) {
        final enabled = prayerNotifs[prayer.key] ?? (prayer.key != 'sunrise');
        final notificationId = dayOffset * 1000 + prayer.id;
        if (enabled && prayer.time.isAfter(now)) {
          String? audioPath;
          String? selectedSoundId;
          String channelId = _adhanChannelId;
          var channelName = _adhanChannelName;
          if (prayer.key != 'sunrise' && settingsProvider != null) {
            final soundId = settings.selectedPrayerAdhans[prayer.key] ?? 'qattami_takbirat';
            selectedSoundId = soundId;
            if (!audioPaths.containsKey(soundId)) {
              final path = await settingsProvider.getAudioPathForId(soundId);
              if (await File(path).exists()) {
                audioPaths[soundId] = path;
              } else {
                audioPaths[soundId] = null;
                final selectedSound = settingsProvider.availableAdhans
                    .where((sound) => sound.id == soundId)
                    .firstOrNull;
                // The initial selected sound may not have been downloaded yet.
                // Start one background download so later schedules can use the adhan,
                // but don't hold up creation of today's notifications while it downloads.
                if (selectedSound != null &&
                    !selectedSound.isCustom &&
                    !settingsProvider.isDownloading(soundId)) {
                  unawaited(settingsProvider.downloadAdhanSound(soundId).then<void>((success) {
                    if (!success) {
                      // Permit the next rolling refresh to retry after a temporary
                      // network failure; avoid an immediate retry loop here.
                      _lastScheduleKey = null;
                      debugPrint('Selected adhan sound is not available: $soundId');
                    }
                  }).catchError((Object error) {
                    _lastScheduleKey = null;
                    debugPrint('Selected adhan download failed: $error');
                  }));
                }
              }
            }
            audioPath = audioPaths[soundId];
          }

          String? androidSoundUri;
          if (Platform.isAndroid && audioPath != null) {
            androidSoundUri = await _getAndroidNotificationSoundUri(
              audioPath,
              settings.selectedPrayerAdhans[prayer.key] ?? 'qattami_takbirat',
            );
          }
          if (audioPath != null && (!Platform.isAndroid || androidSoundUri != null)) {
            // Android channels are immutable; version the ID so a previously
            // created silent/default channel cannot override the selected adhan.
            final soundId = selectedSoundId ?? 'qattami_takbirat';
            channelId = 'observant_adhan_v3_${prayer.key}_$soundId';
            channelName = 'أذان ${prayer.nameAr}';
          }

          await _scheduleSingleNotification(
            id: notificationId,
            title: prayer.key == 'sunrise'
                ? 'موعد الشروق'
                : 'حان الآن موعد أذان صلاة ${prayer.nameAr}',
            body: prayer.key == 'sunrise'
                ? 'أشرقت الشمس لموقع ${settings.cityName}'
                : 'حي على الصلاة، حي على الفلاح - ${settings.cityName}',
            scheduledDate: prayer.time,
            channelId: channelId,
            channelName: channelName,
            channelDescription: _adhanChannelDescription,
            payload: audioPath,
            androidSoundUri: androidSoundUri,
          );
        }

        if (prayer.key == 'sunrise') continue;
        final iqamahTime = prayer.time.add(
          Duration(minutes: iqamahDelays[prayer.key] ?? 15),
        );
        if ((iqamahNotifs[prayer.key] ?? true) && iqamahTime.isAfter(now)) {
          await _scheduleSingleNotification(
            id: notificationId + 100,
            title: 'حان الآن وقت إقامة صلاة ${prayer.nameAr}',
            body: 'استعد لأداء صلاة ${prayer.nameAr} جماعة في المسجد (${settings.cityName})',
            scheduledDate: iqamahTime,
            channelId: _iqamahChannelId,
            channelName: _iqamahChannelName,
            channelDescription: _iqamahChannelDescription,
          );
        }
      }
    }
  }

  Future<String?> _getAndroidNotificationSoundUri(
    String audioPath,
    String soundId,
  ) async {
    try {
      final file = File(audioPath);
      if (!await file.exists() || await file.length() < 1024) return null;

      final cacheKey = '$soundId:${await file.length()}:${(await file.lastModified()).millisecondsSinceEpoch}';
      final cachedUri = _androidNotificationSoundUris[cacheKey];
      if (cachedUri != null) return cachedUri;

      final uri = await _notificationSoundChannel.invokeMethod<String>(
        'getNotificationSoundUri',
        {'path': file.path, 'soundId': soundId},
      );
      if (uri != null && uri.startsWith('content://')) {
        _androidNotificationSoundUris[cacheKey] = uri;
        return uri;
      }
    } catch (error) {
      debugPrint('Unable to prepare Android adhan sound: $error');
    }
    return null;
  }

  PrayerTimes _calculatePrayerTimes(AppSettings settings, DateTime date) {
    final params = settings.calculationMethod.getParameters()
      ..madhab = settings.madhab;
    final offsets = settings.manualPrayerOffsets;
    params.adjustments.fajr = offsets['fajr'] ?? 0;
    params.adjustments.sunrise = offsets['sunrise'] ?? 0;
    params.adjustments.dhuhr = offsets['dhuhr'] ?? 0;
    params.adjustments.asr = offsets['asr'] ?? 0;
    params.adjustments.maghrib = offsets['maghrib'] ?? 0;
    params.adjustments.isha = offsets['isha'] ?? 0;
    return PrayerTimes(
      Coordinates(settings.latitude, settings.longitude),
      DateComponents.from(date),
      params,
    );
  }

  Future<void> _scheduleSingleNotification({
    required int id,
    required String title,
    required String body,
    required DateTime scheduledDate,
    required String channelId,
    required String channelName,
    required String channelDescription,
    String? payload,
    String? androidSoundUri,
  }) async {
    try {
      final scheduled = tz.TZDateTime.from(scheduledDate, tz.local);
      final androidDetails = AndroidNotificationDetails(
        channelId,
        channelName,
        channelDescription: channelDescription,
        importance: Importance.max,
        priority: Priority.high,
        playSound: true,
        sound: androidSoundUri == null
            ? null
            : UriAndroidNotificationSound(androidSoundUri),
        enableVibration: true,
      );
      const iosDetails = DarwinNotificationDetails(
        presentAlert: true,
        presentBadge: true,
        presentSound: true,
      );
      await _notificationsPlugin.zonedSchedule(
        id,
        title,
        body,
        scheduled,
        NotificationDetails(android: androidDetails, iOS: iosDetails),
        payload: payload,
        androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
        uiLocalNotificationDateInterpretation:
            UILocalNotificationDateInterpretation.absoluteTime,
      );
    } catch (e) {
      debugPrint('Failed to schedule notification $id: $e');
    }
  }
}
