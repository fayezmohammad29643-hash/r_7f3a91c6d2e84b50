import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/data/note_markdown_autosave_coordinator.dart';
import 'package:observant/features/notes/data/notes_repository.dart';

void main() {
  group('NoteMarkdownAutosaveCoordinator', () {
    test('debounces edits and persists only the latest source', () async {
      var source = 'first';
      final persisted = <String>[];
      final coordinator = NoteMarkdownAutosaveCoordinator<String>(
        captureSnapshot: () => source,
        persistSnapshot: (snapshot) async => persisted.add(snapshot),
        debounce: const Duration(milliseconds: 35),
        maxWait: const Duration(milliseconds: 150),
      );
      addTearDown(coordinator.dispose);

      coordinator.markDirty();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      source = 'latest';
      coordinator.markDirty();
      await Future<void>.delayed(const Duration(milliseconds: 70));

      expect(persisted, ['latest']);
      expect(coordinator.isDirty, isFalse);
    });

    test('max wait persists during continuous edits', () async {
      var source = 'initial';
      final persisted = <String>[];
      final coordinator = NoteMarkdownAutosaveCoordinator<String>(
        captureSnapshot: () => source,
        persistSnapshot: (snapshot) async => persisted.add(snapshot),
        debounce: const Duration(milliseconds: 100),
        maxWait: const Duration(milliseconds: 55),
      );
      addTearDown(coordinator.dispose);

      coordinator.markDirty();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      source = 'edit 1';
      coordinator.markDirty();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      source = 'edit 2';
      coordinator.markDirty();
      await Future<void>.delayed(const Duration(milliseconds: 60));

      expect(persisted, contains('edit 2'));
      expect(coordinator.isDirty, isFalse);
    });

    test(
      'serializes an in-flight write and drains a newer generation afterward',
      () async {
        final firstStarted = Completer<void>();
        final releaseFirst = Completer<void>();
        var source = 'first';
        var activeWrites = 0;
        var maxConcurrent = 0;
        final persisted = <String>[];
        final coordinator = NoteMarkdownAutosaveCoordinator<String>(
          captureSnapshot: () => source,
          debounce: const Duration(hours: 1),
          maxWait: const Duration(hours: 1),
          persistSnapshot: (snapshot) async {
            activeWrites++;
            if (activeWrites > maxConcurrent) maxConcurrent = activeWrites;
            if (snapshot == 'first') {
              firstStarted.complete();
              await releaseFirst.future;
            }
            persisted.add(snapshot);
            activeWrites--;
          },
        );
        addTearDown(coordinator.dispose);

        coordinator.markDirty();
        final flush = coordinator.flush();
        await firstStarted.future.timeout(const Duration(seconds: 2));
        source = 'second';
        coordinator.markDirty();
        source = 'latest';
        coordinator.markDirty();
        releaseFirst.complete();
        await flush.timeout(const Duration(seconds: 2));

        expect(persisted, ['first', 'latest']);
        expect(maxConcurrent, 1);
        expect(coordinator.isDirty, isFalse);
      },
    );

    test(
      'serializes saves for the same note across coordinator instances',
      () async {
        final firstStarted = Completer<void>();
        final secondStarted = Completer<void>();
        final releaseFirst = Completer<void>();
        var activeWrites = 0;
        var maximumConcurrentWrites = 0;
        final persisted = <String>[];

        Future<void> persist(String snapshot) async {
          activeWrites++;
          if (activeWrites > maximumConcurrentWrites) {
            maximumConcurrentWrites = activeWrites;
          }
          if (snapshot == 'first') {
            firstStarted.complete();
            await releaseFirst.future;
          } else {
            secondStarted.complete();
          }
          persisted.add(snapshot);
          activeWrites--;
        }

        final first = NoteMarkdownAutosaveCoordinator<String>(
          captureSnapshot: () => 'first',
          persistSnapshot: persist,
          serializationKey: (_) => 'notes:shared-page',
          debounce: const Duration(hours: 1),
          maxWait: const Duration(hours: 1),
        );
        final second = NoteMarkdownAutosaveCoordinator<String>(
          captureSnapshot: () => 'second',
          persistSnapshot: persist,
          serializationKey: (_) => 'notes:shared-page',
          debounce: const Duration(hours: 1),
          maxWait: const Duration(hours: 1),
        );
        addTearDown(first.dispose);
        addTearDown(second.dispose);

        first.markDirty();
        final firstFlush = first.flush();
        await firstStarted.future.timeout(const Duration(seconds: 2));

        second.markDirty();
        final secondFlush = second.flush();
        await Future<void>.delayed(Duration.zero);
        expect(secondStarted.isCompleted, isFalse);
        expect(maximumConcurrentWrites, 1);

        releaseFirst.complete();
        await Future.wait([
          firstFlush.timeout(const Duration(seconds: 2)),
          secondFlush.timeout(const Duration(seconds: 2)),
        ]);

        expect(secondStarted.isCompleted, isTrue);
        expect(persisted, ['first', 'second']);
        expect(maximumConcurrentWrites, 1);
        expect(first.isDirty, isFalse);
        expect(second.isDirty, isFalse);
      },
    );

    test(
      'releases the shared note lane after a failed save',
      () async {
        final first = NoteMarkdownAutosaveCoordinator<String>(
          captureSnapshot: () => 'failed',
          persistSnapshot: (_) async => throw StateError('save failed'),
          serializationKey: (_) => 'notes:recoverable-page',
          shouldRetry: (_) => false,
          debounce: const Duration(hours: 1),
          maxWait: const Duration(hours: 1),
        );
        final second = NoteMarkdownAutosaveCoordinator<String>(
          captureSnapshot: () => 'latest',
          persistSnapshot: (_) async {},
          serializationKey: (_) => 'notes:recoverable-page',
          debounce: const Duration(hours: 1),
          maxWait: const Duration(hours: 1),
        );
        addTearDown(first.dispose);
        addTearDown(second.dispose);

        first.markDirty();
        await expectLater(first.flush(), throwsA(isA<StateError>()));
        expect(first.isDirty, isTrue);

        second.markDirty();
        await second.flush().timeout(const Duration(seconds: 2));
        expect(second.isDirty, isFalse);
      },
    );

    test('keeps failed source dirty and retries transient failures', () async {
      var attempts = 0;
      final persisted = <String>[];
      final coordinator = NoteMarkdownAutosaveCoordinator<String>(
        captureSnapshot: () => 'source retained in controller',
        debounce: const Duration(hours: 1),
        maxWait: const Duration(hours: 1),
        retryBase: const Duration(milliseconds: 10),
        retryMaximum: const Duration(milliseconds: 20),
        persistSnapshot: (snapshot) async {
          attempts++;
          if (attempts == 1) throw StateError('transient SQLite failure');
          persisted.add(snapshot);
        },
      );
      addTearDown(coordinator.dispose);

      coordinator.markDirty();
      await expectLater(coordinator.flush(), throwsA(isA<StateError>()));
      expect(coordinator.isDirty, isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(attempts, 2);
      expect(persisted, ['source retained in controller']);
      expect(coordinator.isDirty, isFalse);
    });

    test(
      'retains a newer generation when an older write hits a content conflict',
      () async {
        final firstWriteStarted = Completer<void>();
        final releaseFirstWrite = Completer<void>();
        var source = 'older generation';
        var firstAttempt = true;
        final persisted = <String>[];
        final coordinator = NoteMarkdownAutosaveCoordinator<String>(
          captureSnapshot: () => source,
          debounce: const Duration(hours: 1),
          maxWait: const Duration(hours: 1),
          shouldRetry: (error) => error is! NoteContentConflictException,
          persistSnapshot: (snapshot) async {
            if (firstAttempt) {
              firstAttempt = false;
              firstWriteStarted.complete();
              await releaseFirstWrite.future;
              throw const NoteContentConflictException(
                expectedVersion: 1,
                actualVersion: 2,
              );
            }
            persisted.add(snapshot);
          },
        );
        addTearDown(coordinator.dispose);

        coordinator.markDirty();
        final firstFlush = coordinator.flush();
        await firstWriteStarted.future.timeout(const Duration(seconds: 2));

        source = 'newest pending generation';
        coordinator.markDirty();
        releaseFirstWrite.complete();

        await expectLater(
          firstFlush,
          throwsA(isA<NoteContentConflictException>()),
        );
        expect(coordinator.isDirty, isTrue);
        expect(persisted, isEmpty);

        // A conflict blocks automatic retries, but must not acknowledge or
        // discard the generation that arrived while the older write waited.
        // An explicit subsequent flush retries the current source, not the
        // stale snapshot that encountered the conflict.
        await coordinator.flush().timeout(const Duration(seconds: 2));

        expect(persisted, ['newest pending generation']);
        expect(coordinator.isDirty, isFalse);
      },
    );

    test('reports bounded retry attempts and backoff delay', () async {
      final retries = <(int, Duration)>[];
      var attempts = 0;
      final coordinator = NoteMarkdownAutosaveCoordinator<String>(
        captureSnapshot: () => 'retained source',
        debounce: const Duration(hours: 1),
        maxWait: const Duration(hours: 1),
        retryBase: const Duration(milliseconds: 12),
        retryMaximum: const Duration(milliseconds: 30),
        onRetryScheduled: (attempt, delay) => retries.add((attempt, delay)),
        persistSnapshot: (snapshot) async {
          attempts++;
          if (attempts == 1) throw StateError('transient failure');
        },
      );
      addTearDown(coordinator.dispose);

      coordinator.markDirty();
      await expectLater(coordinator.flush(), throwsA(isA<StateError>()));
      expect(retries, [(1, const Duration(milliseconds: 12))]);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(coordinator.isDirty, isFalse);
      expect(attempts, 2);
    });

    test('captures snapshot failures through the same error and retry path', () async {
      var captures = 0;
      var errors = 0;
      final retries = <int>[];
      final coordinator = NoteMarkdownAutosaveCoordinator<String>(
        captureSnapshot: () {
          captures++;
          if (captures == 1) throw StateError('snapshot capture failed');
          return 'safe snapshot';
        },
        debounce: const Duration(hours: 1),
        maxWait: const Duration(hours: 1),
        retryBase: const Duration(milliseconds: 10),
        retryMaximum: const Duration(milliseconds: 10),
        onError: (error, stackTrace) => errors++,
        onRetryScheduled: (attempt, delay) => retries.add(attempt),
        persistSnapshot: (_) async {},
      );
      addTearDown(coordinator.dispose);

      coordinator.markDirty();
      await expectLater(coordinator.flush(), throwsA(isA<StateError>()));
      expect(errors, 1);
      expect(retries, [1]);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(captures, 2);
      expect(coordinator.isDirty, isFalse);
    });

    test(
      'does not auto-retry a non-retriable content-version conflict',
      () async {
        var attempts = 0;
        final coordinator = NoteMarkdownAutosaveCoordinator<String>(
          captureSnapshot: () => 'local source',
          debounce: const Duration(hours: 1),
          maxWait: const Duration(hours: 1),
          shouldRetry: (_) => false,
          persistSnapshot: (snapshot) async {
            attempts++;
            throw StateError('version conflict');
          },
        );
        addTearDown(coordinator.dispose);

        coordinator.markDirty();
        await expectLater(coordinator.flush(), throwsA(isA<StateError>()));
        await Future<void>.delayed(const Duration(milliseconds: 40));
        expect(attempts, 1);
        expect(coordinator.isDirty, isTrue);
      },
    );
  });
}
