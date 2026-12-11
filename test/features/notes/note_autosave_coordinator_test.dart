import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/data/note_autosave_coordinator.dart';
import 'package:observant/features/notes/models/note_block.dart';

void main() {
  group('NoteAutosaveJournalStore', () {
    late Directory temporaryDirectory;
    late NoteAutosaveJournalStore store;

    setUp(() async {
      temporaryDirectory = await Directory.systemTemp.createTemp(
        'observant-note-autosave-journal-',
      );
      store = NoteAutosaveJournalStore(
        rootDirectoryProvider: () async => temporaryDirectory,
      );
    });

    tearDown(() async {
      if (await temporaryDirectory.exists()) {
        await temporaryDirectory.delete(recursive: true);
      }
    });

    test('atomically replaces a journal and reads the newest snapshot', () async {
      final first = _snapshot(title: 'First');
      final second = _snapshot(title: 'Second');

      await store.write(first, generation: 1);
      await store.write(second, generation: 2);

      expect((await store.read(first.pageId))?.title, 'Second');
      expect((await store.readAll()).map((item) => item.pageId), [first.pageId]);
      await store.remove(first.pageId);
      expect(await store.read(first.pageId), isNull);
    });
  });

  group('NoteAutosaveCoordinator', () {
    late Directory temporaryDirectory;
    late NoteAutosaveJournalStore store;

    setUp(() async {
      temporaryDirectory = await Directory.systemTemp.createTemp(
        'observant-note-autosave-coordinator-',
      );
      store = NoteAutosaveJournalStore(
        rootDirectoryProvider: () async => temporaryDirectory,
      );
    });

    tearDown(() async {
      if (await temporaryDirectory.exists()) {
        await temporaryDirectory.delete(recursive: true);
      }
    });

    test('emits ordered trace events for journal and SQLite persistence', () async {
      final events = <String>[];
      final coordinator = NoteAutosaveCoordinator(
        journalStore: store,
        debounce: const Duration(hours: 1),
        maxWait: const Duration(hours: 1),
        captureSnapshot: () async => _snapshot(title: 'Trace test'),
        persistSnapshot: (snapshot) async {},
        onTrace: (event, metadata) {
          events.add(event);
        },
      );
      addTearDown(coordinator.dispose);

      coordinator.markDirty();
      expect(await coordinator.flush(), isTrue);

      expect(events, contains('autosave_dirty_marked'));
      expect(events, contains('journal_write_started'));
      expect(events, contains('journal_write_completed'));
      expect(events, contains('sqlite_persistence_started'));
      expect(events, contains('sqlite_persistence_completed'));
      expect(events, contains('autosave_drain_completed'));
      expect(
        events.indexOf('journal_write_completed'),
        lessThan(events.indexOf('sqlite_persistence_started')),
      );
      expect(await store.read('page_autosave_test'), isNull);
    });

    test('max wait flushes during continuous edits and writes the latest state', () async {
      var title = 'Initial';
      final persisted = <String>[];
      final coordinator = NoteAutosaveCoordinator(
        journalStore: store,
        debounce: const Duration(milliseconds: 120),
        maxWait: const Duration(milliseconds: 70),
        retryBase: const Duration(milliseconds: 10),
        captureSnapshot: () async => _snapshot(title: title),
        persistSnapshot: (snapshot) async {
          persisted.add(snapshot.title);
        },
      );
      addTearDown(coordinator.dispose);

      coordinator.markDirty();
      await Future<void>.delayed(const Duration(milliseconds: 25));
      title = 'Edit 1';
      coordinator.markDirty();
      await Future<void>.delayed(const Duration(milliseconds: 25));
      title = 'Edit 2';
      coordinator.markDirty();
      // Timer delivery can be delayed by a busy CI runner. Wait for the
      // max-wait callback with a bounded deadline rather than asserting at a
      // single wall-clock instant.
      final deadline = DateTime.now().add(const Duration(seconds: 1));
      while (persisted.isEmpty && DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }

      expect(persisted, isNotEmpty,
          reason: 'maxWait must fire even while the debounce keeps resetting.');
      expect(await coordinator.flush(), isTrue);
      expect(persisted.last, 'Edit 2');
      expect(await store.read('page_autosave_test'), isNull);
    });

    test('flushJournal bypasses an in-flight SQLite write and preserves the latest draft on exit', () async {
      final firstPersistStarted = Completer<void>();
      final releaseFirstPersist = Completer<void>();
      var title = 'First generation';

      final coordinator = NoteAutosaveCoordinator(
        journalStore: store,
        debounce: const Duration(hours: 1),
        maxWait: const Duration(hours: 1),
        captureSnapshot: () async => _snapshot(title: title),
        persistSnapshot: (snapshot) async {
          if (snapshot.title == 'First generation') {
            if (!firstPersistStarted.isCompleted) firstPersistStarted.complete();
            await releaseFirstPersist.future;
          }
        },
      );
      addTearDown(coordinator.dispose);

      coordinator.markDirty();
      final firstFlush = coordinator.flush();
      await firstPersistStarted.future.timeout(const Duration(seconds: 2));

      title = 'Latest exit generation';
      coordinator.markDirty();
      final checkpoint = coordinator.flushJournal();
      expect(await checkpoint.timeout(const Duration(seconds: 2)), isTrue,
          reason: 'the recovery checkpoint must not wait behind SQLite.');
      expect(releaseFirstPersist.isCompleted, isFalse);
      expect(
        (await store.read('page_autosave_test'))?.title,
        'Latest exit generation',
        reason: 'the journal must contain the newest editor state, not the in-flight older snapshot.',
      );

      // Simulate the editor leaving and disposing its coordinator while SQLite
      // still owns the older write. The latest local recovery snapshot survives.
      coordinator.dispose();
      releaseFirstPersist.complete();
      await firstFlush.timeout(const Duration(seconds: 2));
      expect(
        (await store.read('page_autosave_test'))?.title,
        'Latest exit generation',
      );
      await store.remove('page_autosave_test');
    });

    test('serializes writes and retries a failed persistence silently', () async {
      var title = 'Latest';
      var failuresRemaining = 1;
      var activeWrites = 0;
      var maximumConcurrentWrites = 0;
      final persisted = <String>[];
      final coordinator = NoteAutosaveCoordinator(
        journalStore: store,
        debounce: const Duration(milliseconds: 10),
        maxWait: const Duration(milliseconds: 40),
        retryBase: const Duration(milliseconds: 10),
        retryMaximum: const Duration(milliseconds: 30),
        captureSnapshot: () async => _snapshot(title: title),
        persistSnapshot: (snapshot) async {
          activeWrites++;
          maximumConcurrentWrites = activeWrites > maximumConcurrentWrites
              ? activeWrites
              : maximumConcurrentWrites;
          await Future<void>.delayed(const Duration(milliseconds: 12));
          activeWrites--;
          if (failuresRemaining > 0) {
            failuresRemaining--;
            throw StateError('simulated local database failure');
          }
          persisted.add(snapshot.title);
        },
      );
      addTearDown(coordinator.dispose);

      coordinator.markDirty();
      title = 'Latest after another keystroke';
      coordinator.markDirty();

      expect(await coordinator.flush(), isFalse);
      expect(await store.read('page_autosave_test'), isNotNull,
          reason: 'the journal must survive a failed SQLite persistence.');
      await Future<void>.delayed(const Duration(milliseconds: 80));

      expect(persisted, ['Latest after another keystroke']);
      expect(maximumConcurrentWrites, 1);
      expect(await store.read('page_autosave_test'), isNull,
          reason: 'successful retry removes the recovered journal.');
    });
  });
}

NoteAutosaveSnapshot _snapshot({required String title}) {
  final now = DateTime.utc(2026, 12, 6);
  return NoteAutosaveSnapshot(
    pageId: 'page_autosave_test',
    categoryId: 'category_test',
    title: title,
    blocks: [
      NoteBlock(
        id: 'block_autosave_test',
        pageId: 'page_autosave_test',
        type: 'paragraph',
        data: {'text': title},
        orderIndex: 0,
        createdAt: now,
        updatedAt: now,
      ),
    ],
  );
}
