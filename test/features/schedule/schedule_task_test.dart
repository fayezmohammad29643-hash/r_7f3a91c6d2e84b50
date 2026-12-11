import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/schedule/models/schedule_task.dart';

void main() {
  group('ScheduleTask', () {
    const task = ScheduleTask(
      id: 'task-1',
      dateKey: '2026-10-28',
      title: 'Planning',
      details: 'Review milestones',
      startMinutes: 9 * 60 + 15,
      endMinutes: 10 * 60 + 15,
    );

    test('round-trips through a map', () {
      expect(ScheduleTask.fromMap(task.toMap()).toMap(), task.toMap());
    });

    test('round-trips custom recurrence, Eisenhower priority, attachment, and reminder', () {
      const extendedTask = ScheduleTask(
        id: 'task-extended',
        dateKey: '2026-10-29',
        title: 'Prepare notes',
        details: 'Review the outline',
        startMinutes: 8 * 60,
        endMinutes: 9 * 60,
        repeat: 'custom',
        repeatWeekdays: [1, 3, 5],
        priority: 2,
        attachmentPath: '/documents/notes.pdf',
        attachmentName: 'notes.pdf',
        reminderAtMinutes: 7 * 60 + 45,
      );

      expect(
        ScheduleTask.fromMap(extendedTask.toMap()).toMap(),
        extendedTask.toMap(),
      );
    });

    test('reads tasks saved before recurrence and reminder fields existed', () {
      final legacy = ScheduleTask.fromMap({
        'id': 'old-task',
        'dateKey': '2026-10-28',
        'title': 'Planning',
        'details': '',
        'startMinutes': 540,
        'endMinutes': 600,
      });

      expect(legacy.repeat, 'none');
      expect(legacy.repeatWeekdays, isEmpty);
      expect(legacy.priority, 1);
      expect(legacy.attachmentPath, isNull);
      expect(legacy.reminderMinutesBefore, isNull);
      expect(legacy.reminderAtMinutes, isNull);
    });

    test('preserves unversioned Eisenhower priorities when adding the scheme marker', () {
      final unversioned = task.toMap()..remove('priorityScheme');
      for (final priority in [0, 1, 2, 3]) {
        final restored = ScheduleTask.fromMap({...unversioned, 'priority': priority});
        expect(restored.priority, priority);
        expect(restored.toMap()['priorityScheme'], 'eisenhower-v1');
      }
    });

    test('rejects invalid recurrence, weekdays, priority, or reminder settings', () {
      expect(
        () => ScheduleTask.fromMap({...task.toMap(), 'repeat': 'every-hour'}),
        throwsFormatException,
      );
      expect(
        () => ScheduleTask.fromMap({
          ...task.toMap(),
          'repeat': 'custom',
          'repeatWeekdays': [],
        }),
        throwsFormatException,
      );
      expect(
        () => ScheduleTask.fromMap({
          ...task.toMap(),
          'repeatWeekdays': [1, 8],
        }),
        throwsFormatException,
      );
      expect(
        () => ScheduleTask.fromMap({
          ...task.toMap(),
          'repeat': 'custom',
          'repeatWeekdays': [1, 1],
        }),
        throwsFormatException,
      );
      expect(
        () => ScheduleTask.fromMap({...task.toMap(), 'priority': 4}),
        throwsFormatException,
      );
      expect(
        () => ScheduleTask.fromMap({...task.toMap(), 'priorityScheme': 'unknown'}),
        throwsFormatException,
      );
      expect(
        () => ScheduleTask.fromMap({...task.toMap(), 'reminderMinutesBefore': 7}),
        throwsFormatException,
      );
      expect(
        () => ScheduleTask.fromMap({...task.toMap(), 'reminderAtMinutes': 1440}),
        throwsFormatException,
      );
      expect(
        () => ScheduleTask.fromMap({
          ...task.toMap(),
          'reminderMinutesBefore': 5,
          'reminderAtMinutes': 480,
        }),
        throwsFormatException,
      );
    });

    test('rejects an end time that is not after the start time', () {
      expect(
        () => ScheduleTask.fromMap({
          ...task.toMap(),
          'endMinutes': task.startMinutes,
        }),
        throwsFormatException,
      );
    });
  });
}
