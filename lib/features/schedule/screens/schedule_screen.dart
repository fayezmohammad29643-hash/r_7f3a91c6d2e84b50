import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:adhan/adhan.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:hijri/hijri_calendar.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/theme/app_text_scaler.dart';
import '../../../core/services/notification_service.dart';
import '../../settings/providers/settings_provider.dart';
import '../models/schedule_task.dart';
import '../../notes/services/note_context_launcher.dart';
import '../../notes/services/note_link_navigation.dart';
import '../../notes/services/note_link_reference_codec.dart';
import '../widgets/swipe_action_card.dart';

class ScheduleScreen extends StatefulWidget {
  const ScheduleScreen({super.key, this.onEditorVisibilityChanged});

  final ValueChanged<bool>? onEditorVisibilityChanged;

  @override
  State<ScheduleScreen> createState() => ScheduleScreenState();
}

class ScheduleScreenState extends State<ScheduleScreen>
    with TickerProviderStateMixin {
  static const _storageKey = ScheduleTask.storageKey;

  /// عرض عمود أرقام الساعات وارتفاع الرقم المكتوب فوق كل خط.
  static const double _hourLabelColumnWidth = 68;
  static const double _hourLabelHeight = 17;

  /// لون تحديد اليوم يظل مميزًا عن لون السمة، مع تبديل اللونين الأزرق والصنوبري.
  static const _heritageBlue = Color(0xFF2B4C6F);
  static const _pineGreen = Color(0xFF1B4332);

  Color _selectedPenColor(AppPalette palette) =>
      palette.id == 1 ? _pineGreen : _heritageBlue;

  DateTime _selectedDate = DateUtils.dateOnly(DateTime.now());
  List<ScheduleTask> _tasks = const [];
  bool _isLoading = true;
  bool _isSaving = false;
  bool _isSavingEditor = false;
  bool _isEditorVisible = false;
  ScheduleTask? _editingTask;
  bool _isCalendarExpanded = false;
  bool _showHijriDate = true;
  double _calendarDragDistance = 0;
  double _editorDragDistance = 0;
  String? _loadError;
  late final AnimationController _penController;
  late final AnimationController _todayPenController;
  late final AnimationController _editorSlideController;
  final int _todaySeed = math.Random().nextInt(1000000);
  int _selectedSeed = math.Random().nextInt(1000000);

  bool get _isArabic => context.read<SettingsProvider>().languageCode == 'ar';

  @override
  void initState() {
    super.initState();
    _penController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 650),
    )..value = 1;
    _todayPenController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 800),
    )..forward();
    _editorSlideController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
    );
    _loadTasks();
  }

  @override
  void dispose() {
    _penController.dispose();
    _todayPenController.dispose();
    _editorSlideController.dispose();
    super.dispose();
  }

  Future<void> _loadTasks() async {
    if (mounted && !_isLoading) {
      setState(() {
        _isLoading = true;
        _loadError = null;
      });
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_storageKey);
      final decoded = raw == null
          ? <dynamic>[]
          : jsonDecode(raw) as List<dynamic>;
      final tasks =
          decoded
              .map(
                (item) => ScheduleTask.fromMap(
                  Map<String, dynamic>.from(item as Map),
                ),
              )
              .toList()
            ..sort((a, b) {
              final dateComparison = a.dateKey.compareTo(b.dateKey);
              return dateComparison != 0
                  ? dateComparison
                  : a.startMinutes.compareTo(b.startMinutes);
            });
      if (!mounted) return;
      setState(() {
        _tasks = tasks;
        _isLoading = false;
        _loadError = null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _loadError = _isArabic
            ? 'تعذّر تحميل بعض المهام المحفوظة. أعد المحاولة.'
            : 'Some saved tasks could not be loaded. Please retry.';
      });
    }
  }

  Future<bool> _persistTasks(List<ScheduleTask> nextTasks) async {
    if (_isSaving) return false;
    setState(() => _isSaving = true);
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = await prefs.setString(
        _storageKey,
        jsonEncode(nextTasks.map((task) => task.toMap()).toList()),
      );
      if (!saved) throw StateError('Preferences write failed.');
      if (!mounted) return false;
      setState(() {
        _tasks = nextTasks;
        _isSaving = false;
        _loadError = null;
      });
      return true;
    } catch (_) {
      if (mounted) {
        setState(() => _isSaving = false);
        _showMessage(
          _isArabic
              ? 'لم يتم حفظ التغييرات. حاول مرة أخرى.'
              : 'Changes were not saved. Please try again.',
        );
      }
      return false;
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  String _priorityLabel(int priority, bool isArabic) => switch (priority) {
    0 => isArabic ? 'مهم وعاجل' : 'Urgent + important',
    1 => isArabic ? 'مهم وغير عاجل' : 'Important, not urgent',
    2 => isArabic ? 'عاجل وغير مهم' : 'Urgent, not important',
    _ => isArabic ? 'غير عاجل وغير مهم' : 'Neither urgent nor important',
  };

  Color _priorityColor(int priority) => switch (priority) {
    0 => AppColors.errorRed,
    1 => const Color(0xFF2B6F59),
    2 => const Color(0xFF7651B5),
    _ => const Color(0xFF52677D),
  };

  String _dateKey(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';

  DateTime get _weekStart {
    final day = DateUtils.dateOnly(_selectedDate);
    return DateTime(
      day.year,
      day.month,
      day.day - (day.weekday - DateTime.monday),
    );
  }

  List<DateTime> get _weekDays {
    final start = _weekStart;
    return List.generate(
      7,
      (index) => DateTime(start.year, start.month, start.day + index),
    );
  }

  HijriCalendar _hijriDateFor(DateTime date, SettingsProvider settings) {
    HijriCalendar.setLocal(settings.languageCode == 'ar' ? 'ar' : 'en');
    return HijriCalendar.fromDate(
      DateTime(
        date.year,
        date.month,
        date.day + settings.settings.hijriOffsetDays,
      ),
    );
  }

  DateTime _gregorianDateForHijri(
    int year,
    int month,
    int day,
    SettingsProvider settings,
  ) {
    HijriCalendar.setLocal(settings.languageCode == 'ar' ? 'ar' : 'en');
    final converted = HijriCalendar().hijriToGregorian(year, month, day);
    return DateTime(
      converted.year,
      converted.month,
      converted.day - settings.settings.hijriOffsetDays,
    );
  }

  List<DateTime?> _monthDays(SettingsProvider settings) {
    if (!_showHijriDate) {
      final first = DateTime(_selectedDate.year, _selectedDate.month, 1);
      final leadingDays = first.weekday - DateTime.monday;
      final daysInMonth = DateUtils.getDaysInMonth(
        _selectedDate.year,
        _selectedDate.month,
      );
      final cellCount = ((leadingDays + daysInMonth + 6) ~/ 7) * 7;
      return List.generate(cellCount, (index) {
        final day = index - leadingDays + 1;
        return day < 1 || day > daysInMonth
            ? null
            : DateTime(_selectedDate.year, _selectedDate.month, day);
      });
    }

    final selectedHijri = _hijriDateFor(_selectedDate, settings);
    final first = _gregorianDateForHijri(
      selectedHijri.hYear,
      selectedHijri.hMonth,
      1,
      settings,
    );
    final leadingDays = first.weekday - DateTime.monday;
    final daysInMonth = selectedHijri.lengthOfMonth;
    final cellCount = ((leadingDays + daysInMonth + 6) ~/ 7) * 7;
    return List.generate(cellCount, (index) {
      final day = index - leadingDays + 1;
      return day < 1 || day > daysInMonth
          ? null
          : DateTime(first.year, first.month, first.day + day - 1);
    });
  }

  List<ScheduleTask> get _selectedTasks =>
      _tasks.where((task) => _taskOccursOnDate(task, _selectedDate)).toList()
        ..sort((a, b) => a.startMinutes.compareTo(b.startMinutes));

  bool _taskOccursOnDate(ScheduleTask task, DateTime date) {
    final start = DateTime.tryParse(task.dateKey);
    if (start == null) return false;
    final selected = DateUtils.dateOnly(date);
    final first = DateUtils.dateOnly(start);
    if (selected.isBefore(first)) return false;
    switch (task.repeat) {
      case 'daily':
        return true;
      case 'weekly':
        return selected.weekday == first.weekday;
      case 'monthly':
        return selected.day == first.day;
      case 'custom':
        // The chosen start date is always the first occurrence; selected weekdays
        // define the repeating occurrences after that date.
        return DateUtils.isSameDay(selected, first) ||
            task.repeatWeekdays.contains(selected.weekday);
      default:
        // A task without repetition occurs only on its start date.
        return DateUtils.isSameDay(selected, first);
    }
  }

  void _changeCalendarPeriod(int offset, SettingsProvider settings) {
    setState(() {
      if (_isCalendarExpanded && _showHijriDate) {
        final current = _hijriDateFor(_selectedDate, settings);
        final monthIndex = current.hYear * 12 + current.hMonth - 1 + offset;
        final targetYear = monthIndex ~/ 12;
        final targetMonth = monthIndex % 12 + 1;
        final firstTargetDay = _gregorianDateForHijri(
          targetYear,
          targetMonth,
          1,
          settings,
        );
        final targetMonthLength = _hijriDateFor(
          firstTargetDay,
          settings,
        ).lengthOfMonth;
        final targetDay = current.hDay.clamp(1, targetMonthLength).toInt();
        _selectedDate = _gregorianDateForHijri(
          targetYear,
          targetMonth,
          targetDay,
          settings,
        );
      } else if (_isCalendarExpanded) {
        final nextMonth = DateTime(
          _selectedDate.year,
          _selectedDate.month + offset,
          1,
        );
        final lastDay = DateUtils.getDaysInMonth(
          nextMonth.year,
          nextMonth.month,
        );
        _selectedDate = DateTime(
          nextMonth.year,
          nextMonth.month,
          _selectedDate.day.clamp(1, lastDay).toInt(),
        );
      } else {
        _selectedDate = DateTime(
          _selectedDate.year,
          _selectedDate.month,
          _selectedDate.day + 7 * offset,
        );
      }
    });
    if (!DateUtils.isSameDay(_selectedDate, DateTime.now())) {
      setState(() => _selectedSeed = math.Random().nextInt(1000000));
      _penController.forward(from: 0);
    }
  }

  /// يستدعيه زر الإضافة الأوسط في شريط التنقل السفلي.
  void createTask() {
    if (_isEditorVisible ||
        _isSaving ||
        _isSavingEditor ||
        _isLoading ||
        _loadError != null)
      return;
    setState(() {
      _editingTask = null;
      _isEditorVisible = true;
    });
    _editorSlideController.forward(from: 0);
    widget.onEditorVisibilityChanged?.call(true);
  }

  Future<void> _closeEditor() async {
    if (!_isEditorVisible || _isSavingEditor || _isSaving) return;
    await _editorSlideController.reverse();
    if (!mounted) return;
    setState(() {
      _isEditorVisible = false;
      _editingTask = null;
    });
    widget.onEditorVisibilityChanged?.call(false);
  }

  void _editTask(ScheduleTask task) {
    if (_isSaving || _isSavingEditor || _isLoading || _loadError != null)
      return;
    setState(() {
      _editingTask = task;
      _isEditorVisible = true;
    });
    _editorSlideController.forward(from: 0);
    widget.onEditorVisibilityChanged?.call(true);
  }

  Future<(List<String>, List<String>)> _storeAttachments(
    _TaskDraft draft, {
    required String taskId,
    ScheduleTask? existingTask,
  }) async {
    if (draft.attachmentPaths.isEmpty) return (<String>[], <String>[]);
    final documents = await getApplicationDocumentsDirectory();
    final directory = Directory(p.join(documents.path, 'schedule_attachments'));
    await directory.create(recursive: true);
    final paths = <String>[];
    final names = <String>[];
    for (var i = 0; i < draft.attachmentPaths.length; i++) {
      final sourcePath = draft.attachmentPaths[i];
      final existingIndex =
          existingTask?.attachmentPaths.indexOf(sourcePath) ?? -1;
      if (existingIndex >= 0) {
        paths.add(sourcePath);
        names.add(
          i < draft.attachmentNames.length
              ? draft.attachmentNames[i]
              : p.basename(sourcePath),
        );
        continue;
      }
      final source = File(sourcePath);
      if (!await source.exists())
        throw const FileSystemException('Attachment source is unavailable.');
      final extension = p.extension(sourcePath);
      final target = p.join(
        directory.path,
        'task_${taskId}_${DateTime.now().microsecondsSinceEpoch}_$i$extension',
      );
      await source.copy(target);
      paths.add(target);
      names.add(
        i < draft.attachmentNames.length
            ? draft.attachmentNames[i]
            : p.basename(sourcePath),
      );
    }
    return (paths, names);
  }

  DateTime _reminderForTaskDate(ScheduleTask task, DateTime date) {
    if (task.reminderAtMinutes != null) {
      return DateTime(
        date.year,
        date.month,
        date.day,
        task.reminderAtMinutes! ~/ 60,
        task.reminderAtMinutes! % 60,
      );
    }
    return DateTime(
      date.year,
      date.month,
      date.day,
      task.startMinutes ~/ 60,
      task.startMinutes % 60,
    ).subtract(Duration(minutes: task.reminderMinutesBefore ?? 0));
  }

  DateTime _taskReminderTime(ScheduleTask task) {
    final parts = task.dateKey.split('-').map(int.parse).toList();
    final firstDate = DateTime(parts[0], parts[1], parts[2]);
    if (task.repeat == 'none') return _reminderForTaskDate(task, firstDate);

    // Find the next real task occurrence first, then derive its reminder time.
    // This keeps monthly reminders aligned with months that have fewer days.
    final now = DateTime.now();
    var occurrence = firstDate;
    while (true) {
      if (_taskOccursOnDate(task, occurrence)) {
        final reminder = _reminderForTaskDate(task, occurrence);
        if (reminder.isAfter(now)) return reminder;
      }
      occurrence = occurrence.add(const Duration(days: 1));
    }
  }

  Future<void> _syncTaskReminder(ScheduleTask task) async {
    final service = NotificationService.instance;
    if (task.reminderMinutesBefore == null && task.reminderAtMinutes == null) {
      await service.cancelTaskReminder(task.id);
      return;
    }
    await service.scheduleTaskReminder(
      taskId: task.id,
      title: task.title,
      body: task.details.isEmpty
          ? (_isArabic
                ? 'حان وقت المهمة التي حددتها.'
                : 'Your scheduled task is due.')
          : task.details,
      scheduledDate: _taskReminderTime(task),
      repeat: task.repeat,
      repeatWeekdays: task.repeatWeekdays,
    );
  }

  Future<void> _saveTaskDraft(_TaskDraft draft) async {
    if (_isSaving || _isSavingEditor) return;
    setState(() => _isSavingEditor = true);
    final existingTask = _editingTask;
    final taskId =
        existingTask?.id ?? DateTime.now().microsecondsSinceEpoch.toString();
    try {
      final attachments = await _storeAttachments(
        draft,
        taskId: taskId,
        existingTask: existingTask,
      );
      final task = ScheduleTask(
        id: taskId,
        dateKey: _dateKey(draft.date),
        title: draft.title,
        details: draft.details,
        startMinutes: draft.startMinutes,
        endMinutes: draft.endMinutes,
        repeat: draft.repeat,
        repeatWeekdays: draft.repeatWeekdays,
        priority: draft.priority,
        attachmentPath: attachments.$1.isEmpty ? null : attachments.$1.first,
        attachmentName: attachments.$2.isEmpty ? null : attachments.$2.first,
        attachmentPaths: attachments.$1,
        attachmentNames: attachments.$2,
        reminderMinutesBefore: draft.reminderMinutesBefore,
        reminderAtMinutes: draft.reminderAtMinutes,
      );
      final nextTasks = existingTask == null
          ? [..._tasks, task]
          : _tasks
                .map(
                  (current) => current.id == existingTask.id ? task : current,
                )
                .toList();
      if (!await _persistTasks(nextTasks) || !mounted) return;
      await _syncTaskReminder(task);
      if (!mounted) return;
      await _editorSlideController.reverse();
      if (!mounted) return;
      setState(() {
        _selectedDate = DateUtils.dateOnly(draft.date);
        _isEditorVisible = false;
        _editingTask = null;
      });
      widget.onEditorVisibilityChanged?.call(false);
      _showMessage(
        _isArabic
            ? (existingTask == null ? 'تمت إضافة المهمة.' : 'تم تحديث المهمة.')
            : (existingTask == null ? 'Task added.' : 'Task updated.'),
      );
    } catch (_) {
      if (mounted) {
        _showMessage(
          _isArabic
              ? 'تعذّر إرفاق الملف أو حفظ المهمة. تحقق من الملف وحاول مجددًا.'
              : 'Could not attach the file or save the task. Check the file and try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _isSavingEditor = false);
    }
  }

  String _dateCornerLabel(bool isArabic, SettingsProvider settings) {
    final locale = isArabic ? 'ar' : 'en';
    final weekday = DateFormat('EEEE', locale).format(_selectedDate);
    if (!_showHijriDate) {
      final month = DateFormat('MMMM', locale).format(_selectedDate);
      return isArabic ? '$weekday، $month' : '$weekday, $month';
    }

    HijriCalendar.setLocal(locale);
    final hijriDate = HijriCalendar.fromDate(
      DateTime(
        _selectedDate.year,
        _selectedDate.month,
        _selectedDate.day + settings.settings.hijriOffsetDays,
      ),
    );
    return isArabic
        ? '$weekday، ${hijriDate.longMonthName}'
        : '$weekday, ${hijriDate.longMonthName}';
  }

  String _formatTime(int minutes) => MaterialLocalizations.of(context)
      .formatTimeOfDay(
        TimeOfDay(hour: (minutes ~/ 60) % 24, minute: minutes % 60),
      );

  List<_ScheduleEntry> _selectedEntries(
    SettingsProvider settings,
    bool isArabic,
  ) {
    final entries = _selectedTasks
        .map(
          (task) => _ScheduleEntry(
            title: task.title,
            details: task.details,
            startMinutes: task.startMinutes,
            endMinutes: task.endMinutes,
            task: task,
          ),
        )
        .toList();

    final appSettings = settings.settings;
    final params = appSettings.calculationMethod.getParameters()
      ..madhab = appSettings.madhab;
    final offsets = appSettings.manualPrayerOffsets;
    params.adjustments.fajr = offsets['fajr'] ?? 0;
    params.adjustments.sunrise = offsets['sunrise'] ?? 0;
    params.adjustments.dhuhr = offsets['dhuhr'] ?? 0;
    params.adjustments.asr = offsets['asr'] ?? 0;
    params.adjustments.maghrib = offsets['maghrib'] ?? 0;
    params.adjustments.isha = offsets['isha'] ?? 0;

    final prayerTimes = PrayerTimes(
      Coordinates(appSettings.latitude, appSettings.longitude),
      DateComponents.from(_selectedDate),
      params,
    );
    final prayerDefinitions = <_PrayerDefinition>[
      _PrayerDefinition('صلاة الفجر', 'Fajr prayer', prayerTimes.fajr),
      _PrayerDefinition('صلاة الظهر', 'Dhuhr prayer', prayerTimes.dhuhr),
      _PrayerDefinition('صلاة العصر', 'Asr prayer', prayerTimes.asr),
      _PrayerDefinition('صلاة المغرب', 'Maghrib prayer', prayerTimes.maghrib),
      _PrayerDefinition('صلاة العشاء', 'Isha prayer', prayerTimes.isha),
    ];

    for (final prayer in prayerDefinitions) {
      final startMinutes = prayer.time.hour * 60 + prayer.time.minute;
      entries.add(
        _ScheduleEntry(
          title: isArabic ? prayer.titleArabic : prayer.titleEnglish,
          details: isArabic ? '20 دقيقة' : '20 minutes',
          startMinutes: startMinutes,
          endMinutes: startMinutes + 20,
        ),
      );
    }

    entries.sort((a, b) => a.startMinutes.compareTo(b.startMinutes));
    return entries;
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsProvider>();
    final isArabic = settings.languageCode == 'ar';
    final palette = settings.currentPalette;

    final keyboardInset = MediaQuery.viewInsetsOf(context).bottom;
    final keyboardVisible = keyboardInset > 0;

    return PopScope(
      canPop: !_isEditorVisible,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop || !_isEditorVisible) return;
        await _closeEditor();
      },
      child: Scaffold(
        resizeToAvoidBottomInset: false,
        backgroundColor: Colors.transparent,
        body: Container(
          color: Colors.transparent,
          child: Stack(
            children: [
              SafeArea(
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    SingleChildScrollView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      child: Column(
                        children: [
                          // ٢) اسم اليوم والشهر مع أيقونة تبديل أقرب إلى النص.
                          Padding(
                            padding: const EdgeInsetsDirectional.fromSTEB(
                              16,
                              0,
                              10,
                              0,
                            ),
                            child: Align(
                              alignment: AlignmentDirectional.centerStart,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Flexible(
                                    child: Text(
                                      _dateCornerLabel(isArabic, settings),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: settings
                                            .appBackgroundSecondaryTextColor,
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w400,
                                      ),
                                    ),
                                  ),
                                  IconButton(
                                    constraints: const BoxConstraints.tightFor(
                                      width: 23,
                                      height: 24,
                                    ),
                                    padding: EdgeInsets.zero,
                                    visualDensity: VisualDensity.compact,
                                    tooltip: isArabic
                                        ? 'التبديل بين الهجري والميلادي'
                                        : 'Switch Hijri/Gregorian date',
                                    onPressed: () => setState(
                                      () => _showHijriDate = !_showHijriDate,
                                    ),
                                    icon: CustomPaint(
                                      size: const Size(16, 16),
                                      painter: _DateSystemTogglePainter(
                                        settings
                                            .appBackgroundSecondaryTextColor,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          // ٣) أرقام أيام الأسبوع (أو الشهر عند التوسيع)
                          Padding(
                            padding: const EdgeInsetsDirectional.fromSTEB(
                              10,
                              0,
                              10,
                              0,
                            ),
                            child: _buildCalendar(settings, isArabic, palette),
                          ),
                          // ٤) المهام والساعات
                          _buildTimeline(settings, isArabic, palette),
                        ],
                      ),
                    ),
                    if (_isEditorVisible)
                      PositionedDirectional(
                        start: 0,
                        end: 0,
                        top: 0,
                        bottom: keyboardVisible ? keyboardInset : 0,
                        child: GestureDetector(
                          behavior: HitTestBehavior.translucent,
                          onHorizontalDragStart: (_) => _editorDragDistance = 0,
                          onHorizontalDragUpdate: (details) =>
                              _editorDragDistance += details.delta.dx,
                          onHorizontalDragEnd: (details) {
                            final velocity = details.primaryVelocity ?? 0;
                            if (velocity < -500 || _editorDragDistance < -100)
                              _closeEditor();
                            _editorDragDistance = 0;
                          },
                          child: SlideTransition(
                            position:
                                Tween<Offset>(
                                  begin: Offset(isArabic ? 1 : -1, 0),
                                  end: Offset.zero,
                                ).animate(
                                  CurvedAnimation(
                                    parent: _editorSlideController,
                                    curve: Curves.easeOutCubic,
                                  ),
                                ),
                            child: _TaskEditor(
                              key: ValueKey(_editingTask?.id ?? 'new-task'),
                              isArabic: isArabic,
                              palette: palette,
                              initialTask: _editingTask,
                              initialDate: _editingTask == null
                                  ? DateUtils.dateOnly(DateTime.now())
                                  : DateTime.parse(_editingTask!.dateKey),
                              isSaving: _isSavingEditor || _isSaving,
                              backgroundImagePath:
                                  settings.hasScheduleBackgroundImage
                                  ? settings.scheduleBackgroundImagePath
                                  : null,
                              backgroundColor: settings.appBackgroundColor,
                              taskTextScale: settings.taskTextScale,
                              onSave: _saveTaskDraft,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCalendar(
    SettingsProvider settings,
    bool isArabic,
    AppPalette palette,
  ) {
    final monthDays = _isCalendarExpanded
        ? _monthDays(settings)
        : const <DateTime?>[];
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragEnd: (details) {
        final velocity = details.primaryVelocity ?? 0;
        if (velocity.abs() < 180) return;
        final isRtl = isArabic;
        final offset = velocity > 0 ? (isRtl ? 1 : -1) : (isRtl ? -1 : 1);
        _changeCalendarPeriod(offset, settings);
      },
      onVerticalDragStart: (_) => _calendarDragDistance = 0,
      onVerticalDragUpdate: (details) {
        _calendarDragDistance += details.delta.dy;
        if (!_isCalendarExpanded && _calendarDragDistance > 24) {
          setState(() => _isCalendarExpanded = true);
          _calendarDragDistance = 0;
        } else if (_isCalendarExpanded && _calendarDragDistance < -24) {
          setState(() => _isCalendarExpanded = false);
          _calendarDragDistance = 0;
        }
      },
      onVerticalDragEnd: (_) => _calendarDragDistance = 0,
      child: AnimatedSize(
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeInOut,
        alignment: Alignment.topCenter,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_isCalendarExpanded) ...[
              const SizedBox(height: 2),
              Row(
                children: List.generate(7, (index) {
                  final date = DateTime(2024, 1, 1 + index);
                  return Expanded(
                    child: Center(
                      child: Text(
                        _weekdayLabel(date, isArabic),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: settings.appBackgroundSecondaryTextColor,
                          fontSize: 9.5,
                          fontWeight: FontWeight.w400,
                        ),
                      ),
                    ),
                  );
                }),
              ),
              const SizedBox(height: 3),
              ...List.generate((monthDays.length / 7).ceil(), (row) {
                return Row(
                  children: List.generate(7, (column) {
                    final day = monthDays[row * 7 + column];
                    return _buildDayCell(
                      day,
                      settings,
                      palette,
                      expanded: true,
                    );
                  }),
                );
              }),
            ] else
              Row(
                children: _weekDays
                    .map(
                      (day) => _buildDayCell(
                        day,
                        settings,
                        palette,
                        expanded: false,
                      ),
                    )
                    .toList(),
              ),
            // سهم التوسيع: مساحته أقل من حجم الأيقونة (يُسمح لها بالتجاوز قليلاً)
            // ليقترب السهم والخط الفاصل من أرقام الأيام.
            SizedBox(
              height: 20,
              child: Center(
                child: InkWell(
                  onTap: () => setState(
                    () => _isCalendarExpanded = !_isCalendarExpanded,
                  ),
                  borderRadius: BorderRadius.circular(12),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 1,
                    ),
                    child: Icon(
                      _isCalendarExpanded
                          ? Icons.expand_less_rounded
                          : Icons.expand_more_rounded,
                      size: 16,
                      color: AppColors.textMuted,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _weekdayLabel(DateTime day, bool isArabic) {
    if (!isArabic) return DateFormat('EEE', 'en').format(day);
    const labels = ['إثن', 'ثلا', 'أرب', 'خمي', 'جمع', 'سبت', 'أحد'];
    return labels[day.weekday - 1];
  }

  Widget _buildDayCell(
    DateTime? day,
    SettingsProvider settings,
    AppPalette palette, {
    required bool expanded,
  }) {
    final cellHeight = expanded ? 35.0 : 40.0;
    if (day == null) {
      return Expanded(child: SizedBox(height: cellHeight));
    }

    final now = DateTime.now();
    final isToday = DateUtils.isSameDay(day, now);
    final isSelected = DateUtils.isSameDay(day, _selectedDate);
    // دائرة اليوم المحدد تظهر فقط إذا كان مختلفاً عن اليوم الحالي
    final isPickedOther = isSelected && !isToday;
    final dayNumber = _showHijriDate
        ? _hijriDateFor(day, settings).hDay
        : day.day;
    final side = expanded ? 31.0 : 36.0;
    final seed = isToday ? _todaySeed : _selectedSeed;

    final selectedPenColor = _selectedPenColor(palette);
    final textColor = isToday
        ? palette.primary
        : isPickedOther
        ? selectedPenColor
        : settings.appBackgroundTextColor;

    return Expanded(
      child: SizedBox(
        height: cellHeight,
        child: InkWell(
          splashFactory: NoSplash.splashFactory,
          splashColor: Colors.transparent,
          highlightColor: Colors.transparent,
          hoverColor: Colors.transparent,
          focusColor: Colors.transparent,
          enableFeedback: false,
          onTap: () {
            final target = DateUtils.dateOnly(day);
            final changed = !DateUtils.isSameDay(target, _selectedDate);
            setState(() {
              _selectedDate = target;
              if (changed) _selectedSeed = math.Random().nextInt(1000000);
            });
            // الدائرة حول اليوم الحالي تبقى كما هي، ويُرسم قلم جديد للمحدد فقط
            if (changed && !isToday) _penController.forward(from: 0);
          },
          customBorder: const CircleBorder(),
          child: Center(
            child: SizedBox(
              width: side,
              height: side,
              child: Stack(
                clipBehavior: Clip.none,
                alignment: Alignment.center,
                children: [
                  if (isToday || isPickedOther)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: AnimatedBuilder(
                          animation: isToday
                              ? _todayPenController
                              : _penController,
                          builder: (context, _) => CustomPaint(
                            painter: _HandDrawnCirclePainter(
                              color: isToday
                                  ? palette.primary
                                  : selectedPenColor,
                              seed: seed,
                              progress: Curves.easeOutCubic.transform(
                                (isToday ? _todayPenController : _penController)
                                    .value,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  Text(
                    '$dayNumber',
                    style: TextStyle(
                      color: textColor,
                      fontSize: expanded ? 12 : 14,
                      fontWeight: (isToday || isSelected)
                          ? FontWeight.w500
                          : FontWeight.w400,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTimeline(
    SettingsProvider settings,
    bool isArabic,
    AppPalette palette,
  ) {
    if (_isLoading) {
      return _withSchedulePattern(
        SizedBox(
          width: double.infinity,
          height: 220,
          child: Center(
            child: CircularProgressIndicator(color: palette.primary),
          ),
        ),
      );
    }

    final entries = _selectedEntries(settings, isArabic);
    if (entries.isEmpty) {
      return _withSchedulePattern(
        SizedBox(
          width: double.infinity,
          height: 220,
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                isArabic
                    ? 'لا توجد مهام لهذا اليوم'
                    : 'Nothing planned for this day',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: AppColors.textSecondary,
                  fontSize: 14,
                  fontWeight: FontWeight.w400,
                ),
              ),
            ),
          ),
        ),
      );
    }

    final tasksByHour = <int, List<_ScheduleEntry>>{};
    for (final entry in entries) {
      (tasksByHour[entry.startMinutes ~/ 60] ??= []).add(entry);
    }
    final firstHour = entries.first.startMinutes ~/ 60;
    final lastHour = entries.last.startMinutes ~/ 60;
    final hasLoadError = _loadError != null;

    return _withSchedulePattern(
      SizedBox(
        width: double.infinity,
        child: Padding(
          padding: EdgeInsets.only(
            top: settings.showScheduleHours ? _hourLabelHeight : 0,
            bottom: 92,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (hasLoadError)
                Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(14, 8, 14, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          _loadError!,
                          style: const TextStyle(
                            color: AppColors.errorRed,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w400,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: _loadTasks,
                        child: Text(isArabic ? 'إعادة المحاولة' : 'Retry'),
                      ),
                    ],
                  ),
                ),
              for (var hour = firstHour; hour <= lastHour; hour++)
                Builder(
                  builder: (context) {
                    final hourEntries =
                        tasksByHour[hour] ?? const <_ScheduleEntry>[];
                    final label = MaterialLocalizations.of(context)
                        .formatTimeOfDay(TimeOfDay(hour: hour % 24, minute: 0));
                    return Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Padding(
                          padding: EdgeInsetsDirectional.fromSTEB(
                            (settings.showScheduleHours
                                    ? _hourLabelColumnWidth
                                    : 0) +
                                14,
                            0,
                            14,
                            0,
                          ),
                          child: hourEntries.isEmpty
                              ? const SizedBox(height: 24)
                              : Column(
                                  children: hourEntries
                                      .map(
                                        (entry) => Padding(
                                          padding: const EdgeInsets.only(
                                            top: 5,
                                            bottom: 5,
                                          ),
                                          child: _taskCard(
                                            entry,
                                            isArabic,
                                            palette,
                                          ),
                                        ),
                                      )
                                      .toList(),
                                ),
                        ),
                        if (settings.showScheduleHours)
                          PositionedDirectional(
                            start: 14,
                            top: -1.5,
                            child: Baseline(
                              baseline: 0,
                              baselineType: TextBaseline.alphabetic,
                              child: Text(
                                label,
                                maxLines: 1,
                                softWrap: false,
                                textScaler: MediaQuery.textScalerOf(context)
                                    .clamp(maxScaleFactor: 1.1),
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w400,
                                  color:
                                      settings.appBackgroundSecondaryTextColor,
                                ),
                              ),
                            ),
                          ),
                      ],
                    );
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  // أزيلت زخارف الخطوط والمربعات والنقاط من شاشة الجدول، مع إبقاء محتوى الجدول كما هو.
  Widget _withSchedulePattern(Widget child) => child;

  Widget _taskCard(_ScheduleEntry entry, bool isArabic, AppPalette palette) {
    final today = DateUtils.isSameDay(_selectedDate, DateTime.now());
    final nowMinutes = TimeOfDay.now().hour * 60 + TimeOfDay.now().minute;
    final isPastDate = DateUtils.dateOnly(_selectedDate)
        .isBefore(DateUtils.dateOnly(DateTime.now()));
    final status =
        today &&
            nowMinutes >= entry.startMinutes &&
            nowMinutes < entry.endMinutes
        ? (isArabic ? 'جارٍ الآن' : 'In progress')
        : (isPastDate || (today && nowMinutes >= entry.endMinutes)
              ? (isArabic ? 'منتهية' : 'Completed')
              : (isArabic ? 'قادمة' : 'Upcoming'));

    final task = entry.task;
    final settings = context.read<SettingsProvider>();
    final hasBackgroundImage = settings.hasScheduleBackgroundImage;
    final radius = settings.taskCornerRadius;
    final cardContent = InkWell(
      onTap: task == null ? null : () => _editTask(task),
      borderRadius: BorderRadius.circular(radius),
      child: Container(
        decoration: BoxDecoration(
          color: hasBackgroundImage
              ? Colors.white.withValues(alpha: .80)
              : Colors.white,
          borderRadius: BorderRadius.circular(radius),
          border: Border.all(color: AppColors.borderLight),
        ),
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsetsDirectional.only(
                  start: 4,
                  end: 1,
                  top: 4,
                  bottom: 4,
                ),
                child: Container(
                  width: 3,
                  decoration: BoxDecoration(
                    color: palette.primary,
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(9, 9, 8, 9),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Text(
                              entry.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13.5 * settings.taskTextScale,
                                fontWeight: FontWeight.w500,
                                color: AppColors.textPrimary,
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (entry.details.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          entry.details,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5 * settings.taskTextScale,
                            fontWeight: FontWeight.w400,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                      const SizedBox(height: 5),
                      Wrap(
                        spacing: 8,
                        runSpacing: 3,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            '${_formatTime(entry.startMinutes)} – ${_formatTime(entry.endMinutes)}',
                            style: TextStyle(
                              fontSize: 11 * settings.taskTextScale,
                              fontWeight: FontWeight.w400,
                              color: AppColors.textSecondary,
                            ),
                          ),
                          Text(
                            status,
                            style: TextStyle(
                              fontSize: 10.5 * settings.taskTextScale,
                              fontWeight: FontWeight.w400,
                              color: palette.primary,
                            ),
                          ),
                          if (task != null)
                            Text(
                              _priorityLabel(task.priority, isArabic),
                              style: TextStyle(
                                fontSize: 10 * settings.taskTextScale,
                                color: _priorityColor(task.priority),
                              ),
                            ),
                          if (task?.repeat != null && task!.repeat != 'none')
                            Icon(
                              Icons.repeat_rounded,
                              size: 13,
                              color: AppColors.textMuted,
                              semanticLabel: isArabic
                                  ? 'مهمة متكررة'
                                  : 'Repeating task',
                            ),
                          if (task?.hasAttachments == true)
                            Icon(
                              Icons.attach_file_rounded,
                              size: 13,
                              color: AppColors.textMuted,
                              semanticLabel: isArabic ? 'مرفق' : 'Attachment',
                            ),
                          if (task?.reminderMinutesBefore != null ||
                              task?.reminderAtMinutes != null)
                            Icon(
                              Icons.notifications_active_outlined,
                              size: 13,
                              color: AppColors.textMuted,
                              semanticLabel: isArabic
                                  ? 'تذكير مفعّل'
                                  : 'Reminder enabled',
                            ),
                        ],
                      ),
                      if (task != null) ...[
                        const SizedBox(height: 5),
                        Wrap(
                          spacing: 5,
                          runSpacing: 0,
                          children: [
                            TextButton.icon(
                              onPressed: () =>
                                  NoteContextLauncher.createLinkedNote(
                                    context,
                                    targetType:
                                        NoteLinkReferenceCodec.scheduleTask,
                                    targetId: task.id,
                                    metadata: {
                                      'title': task.title,
                                      'date_key': task.dateKey,
                                      'start_minutes': task.startMinutes,
                                      'end_minutes': task.endMinutes,
                                      'label': task.title,
                                    },
                                    suggestedTitle: isArabic
                                        ? 'ملاحظات حول: ${task.title}'
                                        : 'Notes on: ${task.title}',
                                    isArabic: isArabic,
                                  ),
                              icon: Icon(
                                Icons.note_add_outlined,
                                size: 14,
                                color: palette.primary,
                              ),
                              label: Text(
                                isArabic ? 'ملاحظة مرتبطة' : 'Linked note',
                              ),
                              style: TextButton.styleFrom(
                                foregroundColor: palette.primary,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                minimumSize: const Size(0, 28),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                textStyle: const TextStyle(fontSize: 10.5),
                              ),
                            ),
                            TextButton.icon(
                              onPressed: () =>
                                  NoteLinkNavigation.showLinkedNotes(
                                    context,
                                    targetType:
                                        NoteLinkReferenceCodec.scheduleTask,
                                    targetId: task.id,
                                    isArabic: isArabic,
                                  ),
                              icon: const Icon(
                                Icons.sticky_note_2_outlined,
                                size: 14,
                              ),
                              label: Text(
                                isArabic ? 'ملاحظاته' : 'Linked notes',
                              ),
                              style: TextButton.styleFrom(
                                foregroundColor: AppColors.textSecondary,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                minimumSize: const Size(0, 28),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                textStyle: const TextStyle(fontSize: 10.5),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    final Widget taskCard;
    if (task == null) {
      taskCard = cardContent;
    } else {
      taskCard = SwipeActionCard(
        key: ValueKey('task-${task.id}'),
        isArabic: isArabic,
        borderRadius: radius,
        // لا سحب أثناء الحفظ أو بينما المحرر مفتوح فوق القائمة.
        enabled: !_isSaving && !_isSavingEditor && !_isEditorVisible,
        rightAction: settings.swipeRightAction,
        leftAction: settings.swipeLeftAction,
        onAction: (action) async {
          if (_isSaving || _isSavingEditor) return false;
          if (action == 'edit') {
            _editTask(task);
            return true;
          }
          await _deleteTaskWithUndo(task);
          return true;
        },
        child: cardContent,
      );
    }

    // بطاقة المهمة هي الاستثناء الوحيد في واجهة الجدول؛ حجمها يظل خاضعاً
    // لإعداد taskTextScale ولمنحنى تكبير النظام، دون سقف الواجهات العام.
    return MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(textScaler: AppTextScalerScope.platformOf(context)),
      child: taskCard,
    );
  }

  Future<void> _deleteTaskWithUndo(ScheduleTask task) async {
    if (_isSaving || _isSavingEditor) return;
    final previous = List<ScheduleTask>.from(_tasks);
    final next = previous.where((item) => item.id != task.id).toList();
    setState(() {
      _isSaving = true;
      _tasks = next;
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = await prefs.setString(
        _storageKey,
        jsonEncode(next.map((item) => item.toMap()).toList()),
      );
      if (!saved) throw StateError('Could not save task deletion.');
      if (!mounted) return;
      setState(() => _isSaving = false);
    } catch (_) {
      if (mounted) {
        setState(() {
          _tasks = previous;
          _isSaving = false;
        });
        _showMessage(
          _isArabic
              ? 'تعذّر حذف المهمة. أُعيدت إلى الجدول.'
              : 'Could not delete task. The task was restored.',
        );
      }
      return;
    }

    try {
      await NotificationService.instance.cancelTaskReminder(task.id);
    } catch (_) {}
    if (!mounted) return;
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(_isArabic ? 'تم حذف المهمة.' : 'Task deleted.'),
        action: SnackBarAction(
          label: _isArabic ? 'تراجع' : 'Undo',
          onPressed: () async {
            final restored = [..._tasks, task]
              ..sort((a, b) {
                final dateOrder = a.dateKey.compareTo(b.dateKey);
                return dateOrder != 0
                    ? dateOrder
                    : a.startMinutes.compareTo(b.startMinutes);
              });
            if (await _persistTasks(restored)) await _syncTaskReminder(task);
          },
        ),
      ),
    );
  }
}

class _PrayerDefinition {
  const _PrayerDefinition(this.titleArabic, this.titleEnglish, this.time);
  final String titleArabic;
  final String titleEnglish;
  final DateTime time;
}

class _ScheduleEntry {
  const _ScheduleEntry({
    required this.title,
    required this.details,
    required this.startMinutes,
    required this.endMinutes,
    this.task,
  });

  final String title;
  final String details;
  final int startMinutes;
  final int endMinutes;
  final ScheduleTask? task;
}

class _DateSystemTogglePainter extends CustomPainter {
  const _DateSystemTogglePainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.width / 24;
    canvas.save();
    canvas.scale(scale, size.height / 24);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final down = Path()
      ..moveTo(7, 15)
      ..lineTo(12, 20)
      ..lineTo(17, 15);
    final up = Path()
      ..moveTo(7, 9)
      ..lineTo(12, 4)
      ..lineTo(17, 9);
    canvas.drawPath(down, paint);
    canvas.drawPath(up, paint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _DateSystemTogglePainter oldDelegate) =>
      oldDelegate.color != color;
}

class _HandDrawnCirclePainter extends CustomPainter {
  const _HandDrawnCirclePainter({
    required this.color,
    required this.seed,
    required this.progress,
  });

  final Color color;
  final int seed;
  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    if (progress <= 0 || size.isEmpty) return;

    final random = math.Random(seed);
    double randomBetween(double min, double max) =>
        min + random.nextDouble() * (max - min);

    final center = Offset(size.width / 2, size.height / 2);
    final radiusX = size.width * 0.47;
    final radiusY = size.height * 0.41;
    final tilt = randomBetween(-0.2, 0.2);
    final start = randomBetween(0, math.pi * 2);
    final direction = random.nextBool() ? 1.0 : -1.0;
    // أكثر من دورة بقليل، مع نصف قطر يكبر تدريجياً فتتجاوز النهاية البداية
    final sweep = math.pi * 2 * randomBetween(1.08, 1.14);
    final phase = randomBetween(0, math.pi * 2);
    const pointCount = 60;
    final cosTilt = math.cos(tilt);
    final sinTilt = math.sin(tilt);
    final points = <Offset>[];

    for (var i = 0; i <= pointCount; i++) {
      final t = i / pointCount;
      final angle = start + direction * sweep * t;
      final radiusFactor =
          0.92 +
          0.13 * t +
          0.03 * math.sin(t * math.pi * 4 + phase) +
          randomBetween(-0.008, 0.008);
      final dx = radiusX * radiusFactor * math.cos(angle);
      final dy = radiusY * radiusFactor * math.sin(angle);
      points.add(
        Offset(
          center.dx + dx * cosTilt - dy * sinTilt,
          center.dy + dx * sinTilt + dy * cosTilt,
        ),
      );
    }

    final path = Path()..moveTo(points.first.dx, points.first.dy);
    for (var i = 1; i < points.length - 1; i++) {
      final midpoint = Offset(
        (points[i].dx + points[i + 1].dx) / 2,
        (points[i].dy + points[i + 1].dy) / 2,
      );
      path.quadraticBezierTo(
        points[i].dx,
        points[i].dy,
        midpoint.dx,
        midpoint.dy,
      );
    }

    final metrics = path.computeMetrics().toList();
    if (metrics.isEmpty) return;
    final metric = metrics.first;
    final visiblePath = metric.extractPath(
      0,
      metric.length * progress.clamp(0.0, 1.0).toDouble(),
    );
    canvas.drawPath(
      visiblePath,
      Paint()
        ..color = color.withValues(alpha: 0.92)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(covariant _HandDrawnCirclePainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.seed != seed ||
      oldDelegate.progress != progress;
}

class _TaskDraft {
  const _TaskDraft({
    required this.title,
    required this.details,
    required this.date,
    required this.startMinutes,
    required this.endMinutes,
    required this.repeat,
    required this.repeatWeekdays,
    required this.priority,
    required this.attachmentPaths,
    required this.attachmentNames,
    required this.reminderMinutesBefore,
    required this.reminderAtMinutes,
  });

  final String title;
  final String details;
  final DateTime date;
  final int startMinutes;
  final int endMinutes;
  final String repeat;
  final List<int> repeatWeekdays;
  final int priority;
  final List<String> attachmentPaths;
  final List<String> attachmentNames;
  final int? reminderMinutesBefore;
  final int? reminderAtMinutes;
}

class _TaskEditor extends StatefulWidget {
  const _TaskEditor({
    super.key,
    required this.isArabic,
    required this.palette,
    required this.initialDate,
    required this.isSaving,
    this.backgroundImagePath,
    this.backgroundColor = const Color(0xFFF6F8F6),
    this.taskTextScale = 1,
    required this.onSave,
    this.initialTask,
  });

  final bool isArabic;
  final AppPalette palette;
  final DateTime initialDate;
  final bool isSaving;
  final String? backgroundImagePath;
  final Color backgroundColor;
  final double taskTextScale;
  final ValueChanged<_TaskDraft> onSave;
  final ScheduleTask? initialTask;

  @override
  State<_TaskEditor> createState() => _TaskEditorState();
}

class _TaskEditorState extends State<_TaskEditor> {
  late final TextEditingController _titleController;
  late final TextEditingController _detailsController;
  late DateTime _date;
  late DateTime _calendarMonth;
  String? _activePanel;
  late int _startMinutes;
  late int _endMinutes;
  late String _repeat;
  late List<int> _repeatWeekdays;
  late int _priority;
  late int _reminderChoice;
  int? _customReminderMinutes;
  List<String> _attachmentPaths = <String>[];
  List<String> _attachmentNames = <String>[];
  String? _validationError;
  bool _isPickingAttachment = false;

  @override
  void initState() {
    super.initState();
    final task = widget.initialTask;
    _titleController = TextEditingController(text: task?.title ?? '');
    _detailsController = TextEditingController(text: task?.details ?? '');
    _date = DateUtils.dateOnly(widget.initialDate);
    _calendarMonth = DateTime(_date.year, _date.month);
    const defaultStart = 9 * 60;
    _startMinutes = task?.startMinutes ?? defaultStart;
    _endMinutes = task?.endMinutes ?? defaultStart + 60;
    _repeat = task?.repeat ?? 'none';
    _repeatWeekdays = List<int>.from(task?.repeatWeekdays ?? const <int>[]);
    _priority = task?.priority ?? 1;
    _customReminderMinutes = task?.reminderAtMinutes;
    _reminderChoice = task?.reminderAtMinutes != null
        ? -2
        : (task?.reminderMinutesBefore ?? -1);
    _attachmentPaths = List<String>.from(
      task?.attachmentPaths ??
          (task?.attachmentPath == null
              ? const <String>[]
              : <String>[task!.attachmentPath!]),
    );
    _attachmentNames = List<String>.from(
      task?.attachmentNames ??
          (task?.attachmentName == null
              ? const <String>[]
              : <String>[task!.attachmentName!]),
    );
    while (_attachmentNames.length < _attachmentPaths.length) {
      _attachmentNames.add(
        p.basename(_attachmentPaths[_attachmentNames.length]),
      );
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    _detailsController.dispose();
    super.dispose();
  }

  String _formatTime(int minutes) => MaterialLocalizations.of(context)
      .formatTimeOfDay(
        TimeOfDay(hour: (minutes ~/ 60) % 24, minute: minutes % 60),
      );

  String _formatDate(DateTime date) =>
      MaterialLocalizations.of(context).formatMediumDate(date);

  void _togglePanel(String panel) {
    if (widget.isSaving) return;
    setState(() => _activePanel = _activePanel == panel ? null : panel);
  }

  void _pickDate() {
    if (widget.isSaving) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _calendarMonth = DateTime(_date.year, _date.month);
      _activePanel = _activePanel == 'date' ? null : 'date';
    });
  }

  String _weekdayLabel(int weekday, {bool short = false}) {
    const arabic = [
      'الاثنين',
      'الثلاثاء',
      'الأربعاء',
      'الخميس',
      'الجمعة',
      'السبت',
      'الأحد',
    ];
    const arabicShort = ['اثن', 'ثلا', 'أرب', 'خمي', 'جمع', 'سبت', 'أحد'];
    const english = [
      'Monday',
      'Tuesday',
      'Wednesday',
      'Thursday',
      'Friday',
      'Saturday',
      'Sunday',
    ];
    const englishShort = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    final index = weekday - 1;
    if (widget.isArabic) return (short ? arabicShort : arabic)[index];
    return (short ? englishShort : english)[index];
  }

  String _repeatWeekdaysSummary() => _repeatWeekdays
      .map((day) => _weekdayLabel(day, short: true))
      .join(widget.isArabic ? '، ' : ', ');

  void _pickCustomRepeatDays() {
    if (widget.isSaving) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _repeat = 'custom';
      if (_repeatWeekdays.isEmpty) _repeatWeekdays = [_date.weekday];
      _activePanel = _activePanel == 'repeat' ? null : 'repeat';
      _validationError = null;
    });
  }

  void _onRepeatChanged(String? value) {
    if (value == null || widget.isSaving) return;
    FocusManager.instance.primaryFocus?.unfocus();
    if (value == 'custom') {
      setState(() {
        _repeat = 'custom';
        if (_repeatWeekdays.isEmpty) _repeatWeekdays = [_date.weekday];
        _activePanel = 'repeat';
        _validationError = null;
      });
      return;
    }
    setState(() {
      _repeat = value;
      _repeatWeekdays = const [];
      _activePanel = null;
      _validationError = null;
    });
  }

  void _pickCustomReminderTime() {
    if (widget.isSaving) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _reminderChoice = -2;
      _customReminderMinutes ??= _startMinutes;
      _activePanel = _activePanel == 'reminder' ? null : 'reminder';
      _validationError = null;
    });
  }

  void _onReminderChanged(int? value) {
    if (value == null || widget.isSaving) return;
    FocusManager.instance.primaryFocus?.unfocus();
    if (value == -2) {
      setState(() {
        _reminderChoice = -2;
        _customReminderMinutes ??= _startMinutes;
        _activePanel = 'reminder';
        _validationError = null;
      });
      return;
    }
    setState(() {
      _reminderChoice = value;
      _customReminderMinutes = null;
      _activePanel = null;
      _validationError = null;
    });
  }

  void _pickTime({required bool isStart}) {
    FocusManager.instance.primaryFocus?.unfocus();
    _togglePanel(isStart ? 'startTime' : 'endTime');
  }

  Widget _buildInlineCalendar() {
    final firstDay = DateTime(_calendarMonth.year, _calendarMonth.month, 1);
    final dayCount = DateUtils.getDaysInMonth(
      _calendarMonth.year,
      _calendarMonth.month,
    );
    final leadingDays = firstDay.weekday - 1;
    final today = DateUtils.dateOnly(DateTime.now());
    final localizations = MaterialLocalizations.of(context);

    return _inlinePanel(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              IconButton(
                tooltip: widget.isArabic ? 'الشهر السابق' : 'Previous month',
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints.tightFor(
                  width: 32,
                  height: 32,
                ),
                padding: EdgeInsets.zero,
                onPressed: () => setState(
                  () => _calendarMonth = DateTime(
                    _calendarMonth.year,
                    _calendarMonth.month - 1,
                  ),
                ),
                icon: const Icon(Icons.chevron_left_rounded, size: 19),
              ),
              Expanded(
                child: Center(
                  child: Text(
                    localizations.formatMonthYear(_calendarMonth),
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w400,
                      color: AppColors.textPrimary,
                    ),
                  ),
                ),
              ),
              IconButton(
                tooltip: widget.isArabic ? 'الشهر التالي' : 'Next month',
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints.tightFor(
                  width: 32,
                  height: 32,
                ),
                padding: EdgeInsets.zero,
                onPressed: () => setState(
                  () => _calendarMonth = DateTime(
                    _calendarMonth.year,
                    _calendarMonth.month + 1,
                  ),
                ),
                icon: const Icon(Icons.chevron_right_rounded, size: 19),
              ),
            ],
          ),
          Row(
            children: List.generate(
              7,
              (index) => Expanded(
                child: Center(
                  child: Text(
                    _weekdayLabel(index + 1, short: true),
                    style: const TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 9.5,
                      fontWeight: FontWeight.w400,
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 3),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 7,
              mainAxisExtent: 31,
            ),
            itemCount: leadingDays + dayCount,
            itemBuilder: (context, index) {
              if (index < leadingDays) return const SizedBox.shrink();
              final day = index - leadingDays + 1;
              final date = DateTime(
                _calendarMonth.year,
                _calendarMonth.month,
                day,
              );
              final selected = DateUtils.isSameDay(date, _date);
              final isToday = DateUtils.isSameDay(date, today);
              final filled = selected && !isToday;
              return Center(
                child: SizedBox(
                  width: 29,
                  height: 29,
                  child: Material(
                    color: filled
                        ? widget.palette.primary
                        : (selected
                              ? widget.palette.lightContainer
                              : Colors.transparent),
                    shape: CircleBorder(
                      side: selected || isToday
                          ? BorderSide(
                              color: widget.palette.primary,
                              width: 1.2,
                            )
                          : BorderSide.none,
                    ),
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: widget.isSaving
                          ? null
                          : () => setState(() {
                              _date = date;
                              _calendarMonth = DateTime(date.year, date.month);
                              _activePanel = null;
                              _validationError = null;
                            }),
                      child: Center(
                        child: Text(
                          '$day',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w400,
                            color: filled
                                ? Colors.white
                                : (selected || isToday
                                      ? widget.palette.primary
                                      : AppColors.textPrimary),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildInlineRepeatDays() => _inlinePanel(
    child: Wrap(
      spacing: 5,
      runSpacing: 2,
      children: List.generate(7, (index) {
        final weekday = index + 1;
        final selected = _repeatWeekdays.contains(weekday);
        return FilterChip(
          label: Text(
            _weekdayLabel(weekday, short: true),
            style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w400),
          ),
          selected: selected,
          showCheckmark: false,
          visualDensity: VisualDensity.compact,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          padding: const EdgeInsets.symmetric(horizontal: 3),
          selectedColor: widget.palette.lightContainer,
          side: BorderSide(
            color: selected ? widget.palette.primary : AppColors.borderLight,
          ),
          onSelected: widget.isSaving
              ? null
              : (value) => setState(() {
                  if (value) {
                    _repeatWeekdays = [..._repeatWeekdays, weekday]..sort();
                  } else {
                    _repeatWeekdays = _repeatWeekdays
                        .where((day) => day != weekday)
                        .toList();
                  }
                  _validationError = null;
                }),
        );
      }),
    ),
  );

  Widget _buildInlineTimePicker({
    required int minutes,
    required ValueChanged<int> onChanged,
    required String title,
  }) {
    final hour = (minutes ~/ 60).clamp(0, 23).toInt();
    final minute = minutes % 60;
    final labelStyle = TextStyle(
      color: _editorSecondaryTextColor,
      fontSize: 11,
      fontWeight: FontWeight.w400,
    );
    final valueStyle = TextStyle(
      color: widget.palette.primary,
      fontSize: 13,
      fontWeight: FontWeight.w400,
    );

    return _inlinePanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(title, style: labelStyle),
          const SizedBox(height: 2),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(widget.isArabic ? 'الساعة' : 'Hour', style: labelStyle),
                  const SizedBox(width: 4),
                  DropdownButtonHideUnderline(
                    child: DropdownButton<int>(
                      value: hour,
                      isDense: true,
                      menuMaxHeight: 260,
                      style: valueStyle,
                      items: List.generate(
                        24,
                        (value) => DropdownMenuItem(
                          value: value,
                          child: Text(
                            value.toString().padLeft(2, '0'),
                            style: valueStyle,
                          ),
                        ),
                      ),
                      onChanged: widget.isSaving
                          ? null
                          : (value) {
                              if (value != null) onChanged(value * 60 + minute);
                            },
                    ),
                  ),
                ],
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    widget.isArabic ? 'الدقيقة' : 'Minute',
                    style: labelStyle,
                  ),
                  const SizedBox(width: 4),
                  DropdownButtonHideUnderline(
                    child: DropdownButton<int>(
                      value: minute,
                      isDense: true,
                      menuMaxHeight: 260,
                      style: valueStyle,
                      items: List.generate(
                        60,
                        (value) => DropdownMenuItem(
                          value: value,
                          child: Text(
                            value.toString().padLeft(2, '0'),
                            style: valueStyle,
                          ),
                        ),
                      ),
                      onChanged: widget.isSaving
                          ? null
                          : (value) {
                              if (value != null) onChanged(hour * 60 + value);
                            },
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _inlinePanel({required Widget child}) => Container(
    width: double.infinity,
    margin: const EdgeInsets.only(top: 4, bottom: 6),
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
    decoration: BoxDecoration(
      color: const Color(0xFFF8FAF9),
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: AppColors.borderLight),
    ),
    child: child,
  );

  Future<void> _pickAttachment() async {
    if (_isPickingAttachment) return;
    setState(() => _isPickingAttachment = true);
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.any,
        allowMultiple: true,
      );
      if (!mounted || result == null || result.files.isEmpty) return;
      final selected = result.files
          .where((file) => file.path != null && file.path!.isNotEmpty)
          .toList();
      if (selected.isEmpty) {
        setState(
          () => _validationError = widget.isArabic
              ? 'تعذّر الوصول إلى الملفات المحددة.'
              : 'The selected files could not be accessed.',
        );
        return;
      }
      setState(() {
        for (final file in selected) {
          if (!_attachmentPaths.contains(file.path!)) {
            _attachmentPaths.add(file.path!);
            _attachmentNames.add(file.name);
          }
        }
        _validationError = null;
      });
    } catch (_) {
      if (mounted)
        setState(
          () => _validationError = widget.isArabic
              ? 'تعذّر إرفاق الملفات. حاول مجددًا.'
              : 'Could not attach files. Please try again.',
        );
    } finally {
      if (mounted) setState(() => _isPickingAttachment = false);
    }
  }

  void _submit() {
    final title = _titleController.text.trim();
    if (title.isEmpty) {
      setState(
        () => _validationError = widget.isArabic
            ? 'اكتب اسم المهمة أولًا.'
            : 'Enter a task name first.',
      );
      return;
    }
    if (_endMinutes <= _startMinutes) {
      setState(
        () => _validationError = widget.isArabic
            ? 'يجب أن يكون وقت النهاية بعد وقت البداية.'
            : 'End time must be after start time.',
      );
      return;
    }
    if (_repeat == 'custom' && _repeatWeekdays.isEmpty) {
      setState(
        () => _validationError = widget.isArabic
            ? 'اختر يومًا واحدًا على الأقل للتكرار المخصص.'
            : 'Choose at least one day for custom recurrence.',
      );
      return;
    }
    if (_reminderChoice == -2 && _customReminderMinutes == null) {
      setState(
        () => _validationError = widget.isArabic
            ? 'اختر وقت التذكير من أيقونة الساعة.'
            : 'Choose a reminder time using the clock icon.',
      );
      return;
    }
    widget.onSave(
      _TaskDraft(
        title: title,
        details: _detailsController.text.trim(),
        date: _date,
        startMinutes: _startMinutes,
        endMinutes: _endMinutes,
        repeat: _repeat,
        repeatWeekdays: _repeat == 'custom'
            ? List<int>.from(_repeatWeekdays)
            : const <int>[],
        priority: _priority,
        attachmentPaths: List<String>.from(_attachmentPaths),
        attachmentNames: List<String>.from(_attachmentNames),
        reminderMinutesBefore: _reminderChoice < 0 ? null : _reminderChoice,
        reminderAtMinutes: _reminderChoice == -2
            ? _customReminderMinutes
            : null,
      ),
    );
  }

  Color get _editorTextColor => widget.backgroundColor.computeLuminance() < 0.45
      ? Colors.white
      : AppColors.textPrimary;

  Color get _editorSecondaryTextColor =>
      widget.backgroundColor.computeLuminance() < 0.45
      ? Colors.white70
      : AppColors.textSecondary;

  Widget _editorDivider() => const SizedBox.shrink();

  Widget _sectionLabel(String arabic, String english) => Padding(
    padding: const EdgeInsets.only(top: 12, bottom: 4),
    child: Text(
      widget.isArabic ? arabic : english,
      style: TextStyle(
        color: _editorSecondaryTextColor,
        fontSize: 11.5,
        fontWeight: FontWeight.w500,
      ),
    ),
  );

  Widget _buildChoiceRow({required String label, required Widget child}) =>
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w400,
                  color: _editorTextColor,
                ),
              ),
            ),
            child,
          ],
        ),
      );

  Widget _buildPriorityMatrix() => Column(
    children: [
      Row(
        children: [
          Expanded(
            child: _priorityOption(
              0,
              'مهم وعاجل',
              'نفّذه الآن',
              'Urgent + important',
              'Do now',
            ),
          ),
          const SizedBox(width: 7),
          Expanded(
            child: _priorityOption(
              1,
              'مهم وغير عاجل',
              'جدوله',
              'Important, not urgent',
              'Schedule',
            ),
          ),
        ],
      ),
      const SizedBox(height: 7),
      Row(
        children: [
          Expanded(
            child: _priorityOption(
              2,
              'عاجل وغير مهم',
              'فوّضه',
              'Urgent, not important',
              'Delegate',
            ),
          ),
          const SizedBox(width: 7),
          Expanded(
            child: _priorityOption(
              3,
              'غير عاجل وغير مهم',
              'قلّل منه',
              'Neither urgent nor important',
              'Reduce',
            ),
          ),
        ],
      ),
    ],
  );

  Widget _priorityOption(
    int value,
    String titleAr,
    String subtitleAr,
    String titleEn,
    String subtitleEn,
  ) {
    final selected = _priority == value;
    final title = widget.isArabic ? titleAr : titleEn;
    final subtitle = widget.isArabic ? subtitleAr : subtitleEn;
    final color = switch (value) {
      0 => AppColors.errorRed,
      1 => const Color(0xFF2B6F59),
      2 => const Color(0xFF7651B5),
      _ => const Color(0xFF52677D),
    };
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: widget.isSaving ? null : () => setState(() => _priority = value),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        constraints: const BoxConstraints(minHeight: 62),
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? widget.palette.lightContainer : Colors.white,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: selected ? widget.palette.primary : AppColors.borderLight,
            width: selected ? 1.5 : 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: color,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (selected)
                  Icon(
                    Icons.check_circle_rounded,
                    size: 14,
                    color: widget.palette.primary,
                  ),
              ],
            ),
            const SizedBox(height: 3),
            Text(
              subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: AppColors.textSecondary,
                fontSize: 10,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isArabic = widget.isArabic;
    final isEditing = widget.initialTask != null;
    final palette = widget.palette;

    return Material(
      color: widget.backgroundImagePath == null
          ? widget.backgroundColor
          : widget.backgroundColor.withValues(alpha: .72),
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(16, 13, 16, 12),
        child: Column(
          children: [
            Row(
              children: [
                Icon(Icons.edit_note_rounded, color: palette.primary, size: 23),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    isArabic
                        ? (isEditing ? 'تعديل المهمة' : 'مهمة جديدة')
                        : (isEditing ? 'Edit task' : 'New task'),
                    style: TextStyle(
                      color: _editorTextColor,
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: isArabic ? 'حفظ المهمة' : 'Save task',
                  onPressed: widget.isSaving ? null : _submit,
                  visualDensity: VisualDensity.compact,
                  icon: widget.isSaving
                      ? SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: palette.primary,
                          ),
                        )
                      : Icon(
                          Icons.check_rounded,
                          color: palette.primary,
                          size: 25,
                        ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Expanded(
              child: SingleChildScrollView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: const EdgeInsetsDirectional.only(
                  end: 3,
                  start: 1,
                  bottom: 10,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _TaskTextField(
                      controller: _titleController,
                      hintText: isArabic ? 'اسم المهمة' : 'Task name',
                      maxLength: 100,
                      minLines: 1,
                      fontSize: 15.5 * widget.taskTextScale,
                      textColor: _editorTextColor,
                      hintColor: _editorSecondaryTextColor,
                      lineHeight: 1.7,
                      textCapitalization: TextCapitalization.sentences,
                    ),
                    _TaskTextField(
                      controller: _detailsController,
                      hintText: isArabic ? 'التفاصيل...' : 'Details...',
                      maxLength: 500,
                      minLines: 2,
                      fontSize: 13.5 * widget.taskTextScale,
                      textColor: _editorTextColor,
                      hintColor: _editorSecondaryTextColor,
                      lineHeight: 1.8,
                    ),
                    _editorDivider(),
                    _sectionLabel('التاريخ والوقت', 'Date & time'),
                    _buildChoiceRow(
                      label: isArabic ? 'تاريخ المهمة' : 'Task date',
                      child: TextButton.icon(
                        onPressed: _pickDate,
                        icon: const Icon(
                          Icons.calendar_today_outlined,
                          size: 15,
                        ),
                        label: Text(
                          _formatDate(_date),
                          style: const TextStyle(
                            fontWeight: FontWeight.w400,
                            fontSize: 12.5,
                          ),
                        ),
                        style: TextButton.styleFrom(
                          foregroundColor: palette.primary,
                        ),
                      ),
                    ),
                    if (_activePanel == 'date') _buildInlineCalendar(),
                    Row(
                      children: [
                        Expanded(
                          child: _timeButton(
                            label: isArabic ? 'البداية' : 'Start',
                            value: _formatTime(_startMinutes),
                            onPressed: () => _pickTime(isStart: true),
                            palette: palette,
                            selected: _activePanel == 'startTime',
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _timeButton(
                            label: isArabic ? 'النهاية' : 'End',
                            value: _formatTime(_endMinutes),
                            onPressed: () => _pickTime(isStart: false),
                            palette: palette,
                            selected: _activePanel == 'endTime',
                          ),
                        ),
                      ],
                    ),
                    if (_activePanel == 'startTime')
                      _buildInlineTimePicker(
                        minutes: _startMinutes,
                        title: isArabic ? 'وقت البداية' : 'Start time',
                        onChanged: (value) => setState(() {
                          _startMinutes = value;
                          _validationError = null;
                        }),
                      ),
                    if (_activePanel == 'endTime')
                      _buildInlineTimePicker(
                        minutes: _endMinutes,
                        title: isArabic ? 'وقت النهاية' : 'End time',
                        onChanged: (value) => setState(() {
                          _endMinutes = value;
                          _validationError = null;
                        }),
                      ),
                    _editorDivider(),
                    _sectionLabel('التكرار', 'Repeat'),
                    _buildChoiceRow(
                      label: isArabic ? 'التكرار' : 'Repeat',
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          DropdownButtonHideUnderline(
                            child: DropdownButton<String>(
                              value: _repeat,
                              isDense: true,
                              borderRadius: BorderRadius.circular(12),
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w400,
                                color: _editorTextColor,
                              ),
                              items: [
                                DropdownMenuItem(
                                  value: 'none',
                                  child: Text(
                                    isArabic ? 'بدون تكرار' : 'None',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w400,
                                    ),
                                  ),
                                ),
                                DropdownMenuItem(
                                  value: 'daily',
                                  child: Text(
                                    isArabic ? 'يومي' : 'Daily',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w400,
                                    ),
                                  ),
                                ),
                                DropdownMenuItem(
                                  value: 'weekly',
                                  child: Text(
                                    isArabic ? 'أسبوعي' : 'Weekly',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w400,
                                    ),
                                  ),
                                ),
                                DropdownMenuItem(
                                  value: 'monthly',
                                  child: Text(
                                    isArabic ? 'شهري' : 'Monthly',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w400,
                                    ),
                                  ),
                                ),
                                DropdownMenuItem(
                                  value: 'custom',
                                  child: Text(
                                    isArabic ? 'مخصص' : 'Custom',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w400,
                                    ),
                                  ),
                                ),
                              ],
                              onChanged: widget.isSaving
                                  ? null
                                  : _onRepeatChanged,
                            ),
                          ),
                          if (_repeat == 'custom')
                            IconButton(
                              tooltip: isArabic
                                  ? 'اختيار أيام التكرار'
                                  : 'Choose repeat days',
                              visualDensity: VisualDensity.compact,
                              constraints: const BoxConstraints.tightFor(
                                width: 36,
                                height: 36,
                              ),
                              padding: EdgeInsets.zero,
                              onPressed: widget.isSaving
                                  ? null
                                  : _pickCustomRepeatDays,
                              icon: Icon(
                                Icons.calendar_month_outlined,
                                size: 20,
                                color: palette.primary,
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (_repeat == 'custom')
                      Padding(
                        padding: const EdgeInsetsDirectional.only(
                          start: 2,
                          top: 1,
                          bottom: 4,
                        ),
                        child: Text(
                          _repeatWeekdays.isEmpty
                              ? (isArabic
                                    ? 'اختر يومًا واحدًا على الأقل'
                                    : 'Choose at least one day')
                              : _repeatWeekdaysSummary(),
                          style: TextStyle(
                            color: palette.primary,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w400,
                          ),
                        ),
                      ),
                    if (_activePanel == 'repeat') _buildInlineRepeatDays(),
                    _sectionLabel(
                      'الأولوية — مصفوفة إيزنهاور',
                      'Priority — Eisenhower matrix',
                    ),
                    _buildPriorityMatrix(),
                    _editorDivider(),
                    _sectionLabel('المرفقات والتذكير', 'Attachment & reminder'),
                    OutlinedButton.icon(
                      onPressed: widget.isSaving || _isPickingAttachment
                          ? null
                          : _pickAttachment,
                      icon: _isPickingAttachment
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.attach_file_rounded, size: 18),
                      label: Text(isArabic ? 'إرفاق ملفات' : 'Attach files'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: palette.primary,
                        side: const BorderSide(color: AppColors.borderLight),
                      ),
                    ),
                    if (_attachmentPaths.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: List.generate(
                            _attachmentPaths.length,
                            (index) => InputChip(
                              label: Text(
                                _attachmentNames[index],
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              onDeleted: widget.isSaving
                                  ? null
                                  : () => setState(() {
                                      _attachmentPaths.removeAt(index);
                                      _attachmentNames.removeAt(index);
                                    }),
                            ),
                          ),
                        ),
                      ),
                    _buildChoiceRow(
                      label: isArabic ? 'التذكير' : 'Reminder',
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          DropdownButtonHideUnderline(
                            child: DropdownButton<int>(
                              value: _reminderChoice,
                              isDense: true,
                              borderRadius: BorderRadius.circular(12),
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w400,
                                color: _editorTextColor,
                              ),
                              items: [
                                DropdownMenuItem(
                                  value: -1,
                                  child: Text(
                                    isArabic ? 'بدون' : 'Off',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w400,
                                    ),
                                  ),
                                ),
                                DropdownMenuItem(
                                  value: 0,
                                  child: Text(
                                    isArabic ? 'وقت البداية' : 'At start',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w400,
                                    ),
                                  ),
                                ),
                                DropdownMenuItem(
                                  value: 5,
                                  child: Text(
                                    isArabic ? 'قبل 5 دقائق' : '5 min before',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w400,
                                    ),
                                  ),
                                ),
                                DropdownMenuItem(
                                  value: 15,
                                  child: Text(
                                    isArabic ? 'قبل 15 دقيقة' : '15 min before',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w400,
                                    ),
                                  ),
                                ),
                                DropdownMenuItem(
                                  value: -2,
                                  child: Text(
                                    isArabic ? 'مخصص' : 'Custom',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w400,
                                    ),
                                  ),
                                ),
                              ],
                              onChanged: widget.isSaving
                                  ? null
                                  : _onReminderChanged,
                            ),
                          ),
                          if (_reminderChoice == -2)
                            IconButton(
                              tooltip: isArabic
                                  ? 'تحديد وقت التذكير'
                                  : 'Choose reminder time',
                              visualDensity: VisualDensity.compact,
                              constraints: const BoxConstraints.tightFor(
                                width: 36,
                                height: 36,
                              ),
                              padding: EdgeInsets.zero,
                              onPressed: widget.isSaving
                                  ? null
                                  : _pickCustomReminderTime,
                              icon: Icon(
                                Icons.access_time_rounded,
                                size: 20,
                                color: palette.primary,
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (_reminderChoice == -2 && _customReminderMinutes != null)
                      Padding(
                        padding: const EdgeInsetsDirectional.only(
                          start: 2,
                          top: 1,
                          bottom: 4,
                        ),
                        child: Text(
                          '${isArabic ? 'وقت التذكير:' : 'Reminder time:'} ${_formatTime(_customReminderMinutes!)}',
                          style: TextStyle(
                            color: palette.primary,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w400,
                          ),
                        ),
                      ),
                    if (_activePanel == 'reminder')
                      _buildInlineTimePicker(
                        minutes: _customReminderMinutes ?? _startMinutes,
                        title: isArabic
                            ? 'وقت التذكير المخصص'
                            : 'Custom reminder time',
                        onChanged: (value) => setState(() {
                          _reminderChoice = -2;
                          _customReminderMinutes = value;
                          _validationError = null;
                        }),
                      ),
                    if (_validationError != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        _validationError!,
                        style: const TextStyle(
                          color: AppColors.errorRed,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _timeButton({
    required String label,
    required String value,
    required VoidCallback onPressed,
    required AppPalette palette,
    bool selected = false,
  }) => OutlinedButton(
    onPressed: widget.isSaving ? null : onPressed,
    style: OutlinedButton.styleFrom(
      foregroundColor: palette.primary,
      backgroundColor: selected ? palette.lightContainer : Colors.white,
      side: BorderSide(
        color: selected ? palette.primary : AppColors.borderLight,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
    ),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: const TextStyle(
                  fontSize: 10.5,
                  color: AppColors.textSecondary,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                value,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w400,
                ),
              ),
            ],
          ),
        ),
        const Icon(Icons.schedule_rounded, size: 16),
      ],
    ),
  );
}

class _TaskTextField extends StatelessWidget {
  const _TaskTextField({
    required this.controller,
    required this.hintText,
    required this.maxLength,
    required this.minLines,
    required this.fontSize,
    required this.lineHeight,
    this.textCapitalization = TextCapitalization.none,
    this.textColor = AppColors.textPrimary,
    this.hintColor = AppColors.textMuted,
  });

  final TextEditingController controller;
  final String hintText;
  final int maxLength;
  final int minLines;
  final double fontSize;
  final double lineHeight;
  final TextCapitalization textCapitalization;
  final Color textColor;
  final Color hintColor;

  @override
  Widget build(BuildContext context) => TextField(
    controller: controller,
    textCapitalization: textCapitalization,
    maxLines: null,
    minLines: minLines,
    maxLength: maxLength,
    style: TextStyle(
      fontSize: fontSize,
      height: lineHeight,
      fontWeight: FontWeight.w400,
      color: textColor,
    ),
    decoration: InputDecoration(
      hintText: hintText,
      hintStyle: TextStyle(color: hintColor, fontWeight: FontWeight.w400),
      counterText: '',
      isDense: true,
      contentPadding: const EdgeInsets.only(top: 4, bottom: 6),
      border: InputBorder.none,
      enabledBorder: InputBorder.none,
      focusedBorder: InputBorder.none,
    ),
  );
}
