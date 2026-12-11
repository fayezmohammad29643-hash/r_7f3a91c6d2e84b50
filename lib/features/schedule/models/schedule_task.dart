class ScheduleTask {
  static const String storageKey = 'schedule_tasks_v1';
  static const String _priorityScheme = 'eisenhower-v1';

  const ScheduleTask({
    required this.id,
    required this.dateKey,
    required this.title,
    required this.details,
    required this.startMinutes,
    required this.endMinutes,
    this.repeat = 'none',
    this.repeatWeekdays = const <int>[],
    this.priority = 1,
    this.attachmentPath,
    this.attachmentName,
    this.attachmentPaths = const <String>[],
    this.attachmentNames = const <String>[],
    this.reminderMinutesBefore,
    this.reminderAtMinutes,
  });

  final String id;
  final String dateKey;
  final String title;
  final String details;
  final int startMinutes;
  final int endMinutes;
  final String repeat;
  final List<int> repeatWeekdays;
  final int priority;
  final String? attachmentPath;
  final String? attachmentName;
  final List<String> attachmentPaths;
  final List<String> attachmentNames;
  bool get hasAttachments => attachmentPaths.isNotEmpty || attachmentPath != null;
  final int? reminderMinutesBefore;
  final int? reminderAtMinutes;

  Map<String, dynamic> toMap() => {
        'id': id,
        'dateKey': dateKey,
        'title': title,
        'details': details,
        'startMinutes': startMinutes,
        'endMinutes': endMinutes,
        'repeat': repeat,
        'repeatWeekdays': repeatWeekdays,
        'priority': priority,
        'priorityScheme': _priorityScheme,
        'attachmentPath': attachmentPath,
        'attachmentName': attachmentName,
        'attachmentPaths': attachmentPaths,
        'attachmentNames': attachmentNames,
        'reminderMinutesBefore': reminderMinutesBefore,
        'reminderAtMinutes': reminderAtMinutes,
      };

  factory ScheduleTask.fromMap(Map<String, dynamic> map) {
    final id = map['id'];
    final dateKey = map['dateKey'];
    final title = map['title'];
    final details = map['details'];
    final startMinutes = map['startMinutes'];
    final endMinutes = map['endMinutes'];
    final repeat = map['repeat'] ?? 'none';
    final rawWeekdays = map['repeatWeekdays'] ?? const <dynamic>[];
    final rawPriority = map['priority'] ?? 1;
    final priorityScheme = map['priorityScheme'];
    final attachmentPath = map['attachmentPath'];
    final attachmentName = map['attachmentName'];
    final rawAttachmentPaths = map['attachmentPaths'] ?? (attachmentPath is String ? <String>[attachmentPath] : <String>[]);
    final rawAttachmentNames = map['attachmentNames'] ?? (attachmentName is String ? <String>[attachmentName] : <String>[]);
    final reminderMinutesBefore = map['reminderMinutesBefore'];
    final reminderAtMinutes = map['reminderAtMinutes'];

    if (id is! String || id.isEmpty ||
        dateKey is! String ||
        !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(dateKey) ||
        title is! String || title.trim().isEmpty ||
        details is! String ||
        startMinutes is! int || endMinutes is! int ||
        startMinutes < 0 || startMinutes >= 24 * 60 ||
        endMinutes <= startMinutes || endMinutes >= 24 * 60 ||
        repeat is! String || !const {'none', 'daily', 'weekly', 'monthly', 'custom'}.contains(repeat) ||
        rawWeekdays is! List ||
        rawWeekdays.any((day) => day is! int || day < 1 || day > 7) ||
        rawWeekdays.toSet().length != rawWeekdays.length ||
        (repeat == 'custom' && rawWeekdays.isEmpty) ||
        rawPriority is! int || rawPriority < 0 || rawPriority > 3 ||
        (priorityScheme != null && priorityScheme != _priorityScheme) ||
        (attachmentPath != null && attachmentPath is! String) ||
        (attachmentName != null && attachmentName is! String) ||
        rawAttachmentPaths is! List || rawAttachmentPaths.any((path) => path is! String) ||
        rawAttachmentNames is! List || rawAttachmentNames.any((name) => name is! String) ||
        (reminderMinutesBefore != null &&
            (reminderMinutesBefore is! int ||
                !const {0, 5, 15}.contains(reminderMinutesBefore))) ||
        (reminderAtMinutes != null &&
            (reminderAtMinutes is! int || reminderAtMinutes < 0 || reminderAtMinutes >= 24 * 60)) ||
        (reminderMinutesBefore != null && reminderAtMinutes != null)) {
      throw const FormatException('Invalid schedule task data.');
    }

    // The active app has historically persisted the four Eisenhower
    // quadrant values directly (0..3). Older records do not carry a scheme
    // marker, so their values must be preserved: guessing that they came from
    // a three-level scale would silently change existing users' priorities.
    // New writes include the marker to make this interpretation explicit.
    final priority = rawPriority;

    return ScheduleTask(
      id: id,
      dateKey: dateKey,
      title: title,
      details: details,
      startMinutes: startMinutes,
      endMinutes: endMinutes,
      repeat: repeat,
      repeatWeekdays: List<int>.unmodifiable(rawWeekdays.cast<int>()),
      priority: priority,
      attachmentPath: attachmentPath as String?,
      attachmentName: attachmentName as String?,
      attachmentPaths: List<String>.unmodifiable(rawAttachmentPaths.cast<String>()),
      attachmentNames: List<String>.unmodifiable(rawAttachmentNames.cast<String>()),
      reminderMinutesBefore: reminderMinutesBefore as int?,
      reminderAtMinutes: reminderAtMinutes as int?,
    );
  }
}
